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
    var onComplete:(()->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var busy=false
    @State private var camera=false
    @State private var raw:String?
    @State private var message=""
    @State private var verifiedURL:URL?
    @State private var showQR=false
    private var pack:RefillPack? {model.carriers?.packs.first(where:{$0.fillID==input.spoolID})}
    private var exactURL:URL? {
        guard model.freshPhysical,input.origin==model.origin,let p=pack,p.state=="ready",let ep=model.endpoint,
              let url=ep.packURL(p.id),p.label?.kind=="pack",p.label?.labelID==p.id,p.label?.url==url.absoluteString,p.label?.nfcURL==nil else{return nil}
        return url
    }
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:16){
                if let s=model.stock.first(where:{$0.id==input.spoolID}){Text(s.hl+" · "+s.title).font(.headline); MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
                if let p=pack{Text(p.id).font(.caption.monospaced())}
                if pack==nil {
                    Text("Nachfüllpackung kennzeichnen?").font(.largeTitle.bold())
                    Text("Nur die tatsächliche, unverwendete Nachfüllpackung. QR auf die Packung, kein NFC und keine HC-ID.")
                    big("Ja, genau diese Packung – RP ausgeben"){guard !busy else{return};busy=true;Task{await model.issueRefillPack(input.spoolID,confirmed:true);busy=false}}.disabled(busy || input.origin != model.origin || !model.canIssuePack(input.spoolID))
                }else if verifiedURL != nil && verifiedURL==exactURL {
                    Text("RP-QR exakt gelesen").font(.title2.bold());Text("Die Packung ist zentral registriert. Keine Zuordnung zum Drucker, bis sie in einen freigegebenen HC-Träger übernommen wurde.")
                    big("Weiter zum Lagerort"){finish()}
                }else if let url=exactURL {
                    Text("RP-Etikett anbringen").font(.title2.bold())
                    if showQR{NativeQRLabel(url:url)}else{big("QR anzeigen / drucken"){showQR=true}}
                    big("Aufgeklebten RP-QR prüfen"){raw=nil;camera=true}
                    Button("Später etikettieren"){finish()}.buttonStyle(.bordered)
                }else{Text("Packung verbraucht oder Stand nicht frisch. Bitte online aktualisieren.").font(.caption);Button("Aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)}
                if busy{ProgressView()}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !message.isEmpty{Text(message).font(.caption)}
                Spacer(minLength:0)
            }.padding(20).formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Refill-QR").navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                    ToolbarItem(placement:.cancellationAction){Button("Schließen"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}.disabled(busy)}
                }
        }.sheet(isPresented:$camera,onDismiss:{if let v=raw{raw=nil;if let u=exactURL,v==u.absoluteString{verifiedURL=u;message=""}else{verifiedURL=nil;message="Nicht der erwartete RP-QR."}}}){CodeScanner{value in raw=value;camera=false}}
        .interactiveDismissDisabled(busy)
    }
    private func big(_ title:String,action:@escaping()->Void)->some View{Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func finish(){if let onComplete=onComplete{onComplete()}else{dismiss()}}
}
struct NativeQRLabel:View {
    let url:URL
    @State private var label:UIImage?
    @State private var shareFile:URL?
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            if let img=label {
                Image(uiImage:img).interpolation(.none).resizable().scaledToFit().frame(width:190,height:190)
                    .padding(12).background(Color.white).accessibilityLabel("Permanenter Filament-QR")
                Button("QR-Datei für Drucken / Teilen vorbereiten"){
                    if let bytes=img.pngData(){
                        let file=FileManager.default.temporaryDirectory.appendingPathComponent("Filament-QR-"+UUID().uuidString+".png")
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
    @State private var carrierProof:RefillProofIdentity?
    @State private var selectedPackFillID:Int?
    @State private var packScan=""
    @State private var manual=""
    @State private var status=""
    @State private var awaitingHCNFC=false
    @State private var scanPack=false
    @State private var camera=false
    @State private var emptyReleased=false
    @State private var physicallySwapped=false
    @State private var busy=false
    @State private var completedFillID:Int?
    @State private var completedPackID:String?
    private var current:Carrier?{model.carriers?.carriers.first(where:{$0.id==input.carrierID})}
    private var currentProofIdentity:RefillProofIdentity? {
        guard input.origin==model.origin,let c=current else{return nil}
        return RefillProofIdentity(origin:input.origin,serverID:model.verifiedServerID,carrierID:c.id,epoch:c.epoch,fillID:c.currentFillID)
    }
    private var proofCurrent:Bool {carrierProof != nil && carrierProof==currentProofIdentity}
    private func clearPhysicalProof(){
        carrierProof=nil;carrierScan="";packScan="";selectedPackFillID=nil;emptyReleased=false;physicallySwapped=false
    }
    private var readyPack:RefillPack? {
        guard proofCurrent,let ep=model.endpoint,case .pack(let id) = ep.classify(packScan) else{return nil}
        return model.carriers?.packs.first(where:{$0.id==id && $0.state=="ready" && $0.fillID==selectedPackFillID})
    }
    var body:some View {
        NavigationStack {
            Form {
                if busy{ProgressView("Refill wird geprüft …")}
                if let c=current {
                    if let id=completedFillID,let ref=completedPackID,model.verifiedServerID != nil,model.onlineRefillEdits.isEmpty,c.currentFillID==id,model.carriers?.packs.contains(where:{$0.id==ref && $0.state=="consumed" && $0.consumedCarrier==c.id && $0.consumedEpoch==c.epoch})==true {
                        Section("Refill zentral bestätigt"){Text(c.id).font(.headline);if let s=model.stock.first(where:{$0.id==id}){Text(s.hl+" · "+s.title);Text(RollInfoPolicy.weightDescription(s))};Button("Fertig"){dismiss()}.buttonStyle(.borderedProminent)}
                    }else if !proofCurrent || carrierScan.isEmpty {carrierDetails(c);scanSection(c)}
                    else if c.release?.matches(carrier:c) != true{releaseSection(c)}
                    else{swapSection(c)}
                } else {Text("Träger auf diesem Server nicht verfügbar.")}
                if !status.isEmpty{Text(status).font(.caption)}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !model.onlineRefillEdits.isEmpty{Text("Offener Vorgang: unter Bestand den Originalvorgang ausdrücklich prüfen.").font(.caption)}
            }
            .formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Träger nachfüllen")
            .toolbar{
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}.disabled(busy)}
            }
        }
        .sheet(isPresented:$camera){CodeScanner{code in accept(code,pack:scanPack);camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingHCNFC else{return};awaitingHCNFC=false;accept(raw,pack:false)
        }
        .onChange(of:currentProofIdentity){identity in
            if let proof=carrierProof,proof != identity{clearPhysicalProof();status="Füllung oder Server geändert. Denselben Träger erneut lesen und physisch prüfen."}
        }
        .interactiveDismissDisabled(busy)
    }
    private func carrierDetails(_ c:Carrier)->some View {
        Section("Aktueller Träger"){
            Text(c.id).font(.headline)
            Text("Füllung #\(c.currentFillID) · Generation \(c.epoch)")
            if let s=model.stock.first(where:{$0.id==c.currentFillID}){
                Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
                Text(RollInfoPolicy.weightDescription(s))
            }
            if let row=model.carriers?.rows?.first(where:{$0.id==c.currentFillID}),row.localManualSlot != nil || row.nativePrinterID != nil {Text("Träger erst physisch aus dem Drucker entnehmen und im Druckerplatz freigeben.").font(.caption).foregroundStyle(.orange)}
            Text("Die HC-ID bleibt gleich. Keine automatische Gewichtsänderung und keine Druckerbefehle.").font(.caption)
        }
    }
    private func scanSection(_ c:Carrier)->some View {
        Section("1 · Trägeridentität prüfen"){
            Button("HC-QR scannen"){awaitingHCNFC=false;nfc.cancel();scanPack=false;camera=true}.disabled(busy)
            Button("HC-NFC lesen"){nfc.cancel();clearPhysicalProof();awaitingHCNFC=true;nfc.read(requireURI:true)}.disabled(!NFCController.available || busy || !model.freshPhysical)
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
                guard proofCurrent,emptyReleased,let proof=carrierProof else{return}
                guard !busy else{return};busy=true;Task{
                    guard proof==currentProofIdentity,emptyReleased else{busy=false;clearPhysicalProof();return}
                    await model.confirmRefillRelease(c,scan:carrierScan,confirmed:true);busy=false;emptyReleased=false
                }
            }.disabled(!proofCurrent || !emptyReleased || busy || input.origin != model.origin || !model.canReleaseForRefill(c,scan:carrierScan))
        }
    }
    private func swapSection(_ c:Carrier)->some View {
        Section("3 · Neue Packung scannen und physisch tauschen"){
            if readyPack==nil {
                Button("Refill-Packungs-QR scannen"){scanPack=true;camera=true}.disabled(busy)
                TextField("Exakte RP-ID / QR-Text",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Getippten RP-Code physisch abgleichen"){accept(manual,pack:true)}
            }
            if let pack=readyPack{
                Text("Packung: "+pack.id).font(.caption)
                if let s=model.stock.first(where:{$0.id==pack.fillID}){
                    Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
                    Text(s.remainingWeight.map{String(format:"%.2f g", $0)} ?? "Gewicht unbekannt")
                }
                Button("Andere Packung prüfen"){packScan="";selectedPackFillID=nil;physicallySwapped=false}.buttonStyle(.borderless)
                Toggle("Ich habe genau diese Nachfüllpackung auf genau diesen leeren HC-Träger montiert.",isOn:$physicallySwapped)
                Button("Refill zentral übernehmen"){
                    guard proofCurrent,physicallySwapped,let proof=carrierProof,selectedPackFillID==pack.fillID else{return}
                    guard !busy else{return};busy=true;Task{
                        guard proof==currentProofIdentity,physicallySwapped,selectedPackFillID==pack.fillID else{busy=false;clearPhysicalProof();return}
                        await model.completeRefill(c,pack:pack,carrierScan:carrierScan,packScan:packScan,confirmed:true)
                        busy=false;physicallySwapped=false
                        if model.carriers?.carriers.first(where:{$0.id==c.id})?.currentFillID==pack.fillID{completedFillID=pack.fillID;completedPackID=pack.id;packScan="";carrierScan=""}
                    }
                }.disabled(!proofCurrent || !physicallySwapped || busy || input.origin != model.origin || !model.canCompleteRefill(c,pack:pack,carrierScan:carrierScan,packScan:packScan))
            }
        }
    }
    private func accept(_ raw:String,pack:Bool){
        guard let ep=model.endpoint,input.origin==model.origin else{return}
        if pack {
            if proofCurrent,case .pack(let id)=ep.classify(raw),let p=model.carriers?.packs.first(where:{$0.id==id && $0.state=="ready"}),RefillPolicy.packScanMatches(endpoint:ep,pack:p,raw:raw){
                packScan=raw;selectedPackFillID=p.fillID;status="Exakte, bereitstehende RP-Packung gelesen."
            }else{packScan="";selectedPackFillID=nil;status="Keine passende RP-Packung oder Träger neu lesen."}
            physicallySwapped=false
        }else {
            clearPhysicalProof()
            if let c=current,let proof=currentProofIdentity,model.freshPhysical,RefillPolicy.carrierScanMatches(endpoint:ep,carrier:c,raw:raw){carrierProof=proof;carrierScan=raw;status="Exakter HC-Träger mit aktueller Füllung gelesen."}
            else{status="Fremder, nicht passender oder nicht frisch geprüfter HC/NFC-Code."}
            emptyReleased=false;physicallySwapped=false
        }
        manual=""
    }
}
