import SwiftUI
import Combine
import CoreImage.CIFilterBuiltins
import UIKit

struct RefillSetupInput:Identifiable {
    let id=UUID()
    let origin:String
    let carrierID:String
}
struct PackSetupInput:Identifiable {
    let id=UUID()
    let origin:String
    let spoolID:Int
}
struct NativePackSetup:View {
    @ObservedObject var model:Lager
    let input:PackSetupInput
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed=false
    @State private var busy=false
    private var pack:RefillPack? {model.carriers?.packs.first(where:{$0.fillID==input.spoolID})}
    private var exactURL:URL? {
        guard model.freshPhysical,input.origin==model.origin,let p=pack,p.state=="ready",let ep=model.endpoint,
              let url=ep.packURL(p.id),p.label?.kind=="pack",p.label?.labelID==p.id,p.label?.url==url.absoluteString,p.label?.nfcURL==nil else{return nil}
        return url
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Nachfüllpackung"){
                    Text("Spule #\(input.spoolID)").font(.headline)
                    if let s=model.stock.first(where:{$0.id==input.spoolID}){Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [])}
                    if let p=pack{Text(p.id);Text(p.state=="ready" ? "Bereit":"Verbraucht").font(.caption)}
                }
                if pack==nil {
                    Section("QR-Etikett ausgeben"){
                        Toggle("Ich habe genau diese unverwendete Nachfüllpackung physisch vor mir.",isOn:$confirmed)
                        Button("Permanenten Packungs-QR ausgeben"){
                            busy=true;Task{await model.issueRefillPack(input.spoolID,confirmed:confirmed);busy=false;confirmed=false}
                        }.disabled(!confirmed || busy || input.origin != model.origin || !model.canIssuePack(input.spoolID))
                    }
                } else if let url=exactURL {
                    Section("Packungs-QR · ohne NFC"){
                        NativeQRLabel(url:url)
                        Text("QR auf die Packung kleben. Die NFC-ID gehört ausschließlich zum wiederverwendbaren HC-Träger.").font(.caption)
                    }
                } else {Text("Packung verbraucht oder Stand nicht frisch. Bitte online aktualisieren.").font(.caption)}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            }
            .navigationTitle("Refill-QR")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(busy)}}
        }.interactiveDismissDisabled(busy)
    }
}
private struct NativeQRLabel:View {
    let url:URL
    @State private var label:UIImage?
    @State private var shareFile:URL?
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            if let img=label {
                Image(uiImage:img).interpolation(.none).resizable().scaledToFit().frame(width:190,height:190)
                    .padding(12).background(Color.white).accessibilityLabel("QR für Nachfüllpackung")
                Button("QR-Datei für Drucken / Teilen vorbereiten"){
                    if let bytes=img.pngData(){
                        let file=FileManager.default.temporaryDirectory.appendingPathComponent("Refill-"+UUID().uuidString+".png")
                        if (try? bytes.write(to:file,options:.atomic)) != nil {shareFile=file}
                    }
                }
                if let shareFile=shareFile{ShareLink(item:shareFile){Label("QR als PNG teilen / drucken",systemImage:"square.and.arrow.up")}}
            }
            Text(url.absoluteString).font(.caption).textSelection(.enabled)
        }.onAppear{
            let filter=CIFilter.qrCodeGenerator()
            filter.message=Data(url.absoluteString.utf8);filter.correctionLevel="M"
            if let output=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)),
               let cg=CIContext().createCGImage(output,from:output.extent){
                let qr=UIImage(cgImage:cg)
                let size=CGSize(width:qr.size.width+64,height:qr.size.height+64)
                let format=UIGraphicsImageRendererFormat();format.opaque=true;format.scale=1
                label=UIGraphicsImageRenderer(size:size,format:format).image{ctx in
                    UIColor.white.setFill();ctx.fill(CGRect(origin:.zero,size:size))
                    ctx.cgContext.interpolationQuality = .none
                    qr.draw(at:CGPoint(x:32,y:32))
                }
            }
        }
        .onDisappear{if let file=shareFile{try? FileManager.default.removeItem(at:file)}}
    }
}
struct NativeRefillWorkflow:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:RefillSetupInput
    @Environment(\.dismiss) private var dismiss
    @State private var carrierScan=""
    @State private var packScan=""
    @State private var manual=""
    @State private var status=""
    @State private var awaitingHCNFC=false
    @State private var scanPack=false
    @State private var camera=false
    @State private var emptyReleased=false
    @State private var physicallySwapped=false
    @State private var busy=false
    private var current:Carrier?{model.carriers?.carriers.first(where:{$0.id==input.carrierID})}
    private var readyPack:RefillPack? {
        guard let ep=model.endpoint,case .pack(let id)? = ep.classify(packScan) else{return nil}
        return model.carriers?.packs.first(where:{$0.id==id && $0.state=="ready"})
    }
    var body:some View {
        NavigationStack {
            Form {
                if let c=current {
                    carrierDetails(c)
                    scanSection(c)
                    releaseSection(c)
                    swapSection(c)
                } else {Text("Träger auf diesem Server nicht verfügbar.")}
                if !status.isEmpty{Text(status).font(.caption)}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !model.onlineRefillEdits.isEmpty{Text("Offener Vorgang: unter Bestand den Originalvorgang ausdrücklich prüfen.").font(.caption)}
            }
            .navigationTitle("Träger nachfüllen")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(busy)}}
        }
        .sheet(isPresented:$camera){CodeScanner{code in accept(code,pack:scanPack);camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingHCNFC else{return};awaitingHCNFC=false;accept(raw,pack:false)
        }
        .interactiveDismissDisabled(busy)
    }
    private func carrierDetails(_ c:Carrier)->some View {
        Section("Aktueller Träger"){
            Text(c.id).font(.headline)
            Text("Füllung #\(c.currentFillID) · Generation \(c.epoch)")
            if let s=model.stock.first(where:{$0.id==c.currentFillID}){
                Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [])
                Text(s.remainingWeight.map{String(format:"%.2f g tatsächlicher Bestand",$0)} ?? "Restgewicht unbekannt")
            }
            if let row=model.carriers?.rows?.first(where:{$0.id==c.currentFillID}),row.localManualSlot != nil || row.nativePrinterID != nil {Text("Träger erst physisch aus dem Drucker entnehmen und im Druckerplatz freigeben.").font(.caption).foregroundStyle(.orange)}
            Text("Die HC-ID bleibt gleich. Keine automatische Gewichtsänderung und keine Druckerbefehle.").font(.caption)
        }
    }
    private func scanSection(_ c:Carrier)->some View {
        Section("1 · Trägeridentität prüfen"){
            Button("HC-NFC lesen"){nfc.cancel();awaitingHCNFC=true;carrierScan="";emptyReleased=false;physicallySwapped=false;nfc.read()}.disabled(!NFCController.available || busy || !model.freshPhysical)
            Button("HC-QR scannen"){awaitingHCNFC=false;nfc.cancel();scanPack=false;camera=true}.disabled(busy)
            TextField("Exakte HC-ID / QR-Text",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Getippten HC-Code physisch abgleichen"){awaitingHCNFC=false;nfc.cancel();accept(manual,pack:false)}
            if !carrierScan.isEmpty{Text("Exakt bestätigter HC: "+c.id).font(.caption).foregroundStyle(.green)}
        }
    }
    private func releaseSection(_ c:Carrier)->some View {
        Section("2 · Alte Füllung tatsächlich leer und entnommen"){
            if let proof=c.release,proof.matches(carrier:c){Text("Freigabebeleg liegt vor.").font(.caption).foregroundStyle(.green)}
            Text("Der echte Bestand muss genau 0 g ausweisen. Bei unbekannter oder höherer Menge zuerst den Bestand sachgerecht prüfen; die App setzt nichts auf 0.").font(.caption)
            Toggle("Altes Filament ist leer; genau dieser HC-Träger ist aus dem Drucker entnommen.",isOn:$emptyReleased)
            Button("Entnahme des leeren Trägers bestätigen"){
                busy=true;Task{await model.confirmRefillRelease(c,scan:carrierScan,confirmed:emptyReleased);busy=false;emptyReleased=false}
            }.disabled(!emptyReleased || busy || input.origin != model.origin || !model.canReleaseForRefill(c,scan:carrierScan))
        }
    }
    private func swapSection(_ c:Carrier)->some View {
        Section("3 · Neue Packung scannen und physisch tauschen"){
            Button("Refill-Packungs-QR scannen"){scanPack=true;camera=true}.disabled(busy)
            TextField("Exakte RP-ID / QR-Text",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Getippten RP-Code physisch abgleichen"){accept(manual,pack:true)}
            if let pack=readyPack{
                Text("Packung: "+pack.id).font(.caption)
                if let s=model.stock.first(where:{$0.id==pack.fillID}){
                    Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [])
                    Text(s.remainingWeight.map{String(format:"%.2f g", $0)} ?? "Gewicht unbekannt")
                }
                Toggle("Ich habe genau diese Nachfüllpackung auf genau diesen leeren HC-Träger montiert.",isOn:$physicallySwapped)
                Button("Refill zentral übernehmen"){
                    busy=true;Task{
                        await model.completeRefill(c,pack:pack,carrierScan:carrierScan,packScan:packScan,confirmed:physicallySwapped)
                        busy=false;physicallySwapped=false
                        if model.carriers?.carriers.first(where:{$0.id==c.id})?.currentFillID==pack.fillID{packScan="";carrierScan=""}
                    }
                }.disabled(!physicallySwapped || busy || input.origin != model.origin || !model.canCompleteRefill(c,pack:pack,carrierScan:carrierScan,packScan:packScan))
            }
        }
    }
    private func accept(_ raw:String,pack:Bool){
        guard let ep=model.endpoint,input.origin==model.origin else{return}
        if pack {
            if case .pack(let id)=ep.classify(raw),let p=model.carriers?.packs.first(where:{$0.id==id && $0.state=="ready"}),RefillPolicy.packScanMatches(endpoint:ep,pack:p,raw:raw){
                packScan=raw;status="Exakte, bereitstehende RP-Packung gelesen."
            }else{packScan="";status="Keine passende RP-Packung. HC und RP nicht verwechseln."}
            physicallySwapped=false
        }else {
            if let c=current,RefillPolicy.carrierScanMatches(endpoint:ep,carrier:c,raw:raw){carrierScan=raw;status="Exakter HC-Träger gelesen."}
            else{carrierScan="";status="Fremder oder nicht passender HC/NFC-Code."}
            emptyReleased=false;physicallySwapped=false
        }
        manual=""
    }
}
