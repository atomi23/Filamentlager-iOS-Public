import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import Combine

struct NativeBatchLabels:View {
    @ObservedObject var model:Lager
    @Environment(\.dismiss) private var dismiss
    @State private var selected:[String]=[]
    @State private var printed:[String]=[]
    @State private var reprint=false
    @State private var existingMode=false
    @State private var confirmPrinted=false
    @State private var selectionKey:String?
    @State private var file:URL?
    @State private var fingerprint:[BatchLabel]=[]
    @State private var preparedRevision:Int?
    @State private var outputPresented=false
    @State private var printing=false
    @State private var shareItem:BatchShareItem?
    @State private var status=""
    @State private var confirmPartial=false
    @State private var now=Date()
    private let tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var currentKey:String? {
        guard let sid=model.verifiedServerID else{return nil}
        return "label-batch-v1:\(model.origin):\(sid)"
    }
    private var available:[BatchLabel] {
        guard currentKey != nil,let state=model.carriers,let ep=model.endpoint,!model.busy,!model.dataMutationBusy,!model.mutationBusy else{return []}
        let issued=BatchLabelPolicy.issued(state:state,endpoint:ep)
        if state.poolAvailable && !existingMode {
            let reserved=BatchLabelPolicy.reserved(state:state,endpoint:ep)
            if reprint{return reserved+issued}
            return reserved
        }
        return issued
    }
    private var chosen:[BatchLabel]? {
        guard currentKey==selectionKey,currentKey != nil else{return nil}
        return BatchLabelPolicy.selected(selected,available:available)
    }
    private var currentExactLabels:Bool {chosen==fingerprint && !fingerprint.isEmpty && now.timeIntervalSince(model.lastSync ?? .distantPast)<=45}
    private var canShare:Bool {file != nil && currentExactLabels && preparedRevision != nil && preparedRevision==model.carriers?.revision}
    private var canConfirmPrinted:Bool {outputPresented && currentExactLabels}
    var body:some View {outputView}
    private var baseView:AnyView {
        AnyView(NavigationStack {
            List {
                batchControls
                Section("Vom Server ausgegebene Etiketten"){
                    ForEach(reprint ? available:available.filter{selected.contains($0.id)}){label in labelRow(label)}
                    if available.isEmpty{Text("Keine sicher bestätigten HC- oder RP-Etiketten. Zuerst online aktualisieren.").font(.caption)}
                }
            }.navigationTitle("A4 Etikettenbogen")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        })
    }
    private var observedView:AnyView {
        AnyView(baseView.task{await model.refresh();loadSelection()}.onReceive(tick){value in now=value;loadSelection()})
    }
    private var partialView:AnyView {
        AnyView(observedView.confirmationDialog("Teilbogen ausgeben?",isPresented:$confirmPartial,titleVisibility:.visible){
            Button("Teilbogen als PDF vorbereiten"){prepare()}
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Nicht belegte Positionen bleiben leer. Tatsächliche Größe 100 %, keine Skalierung.")})
    }
    private var outputView:AnyView {
        AnyView(partialView.confirmationDialog("Etiketten wirklich gedruckt?",isPresented:$confirmPrinted,titleVisibility:.visible){
            Button("Ausdruck bestätigen"){markPrinted()}
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Nur nach erfolgreichem physischem Ausdruck bestätigen. Wird lokal auf diesem iPhone gespeichert, nicht auf dem Server.")}
        .sheet(item:$shareItem){item in BatchShareSheet(url:item.url)}
        .onDisappear{if shareItem==nil && !printing,let file=file{try? FileManager.default.removeItem(at:file)}})
    }
    private var batchControls:some View {
        Section("\(selected.count)/24 · A4 rund 40 mm"){
            Text("Vorgedruckte HC-QRs werden erst nach dem Aufkleben einer Rolle zugeordnet. 4×6, Originalgröße 100 %. Druckstatus wird lokal gespeichert.").font(.caption)
            if model.carriers?.poolAvailable==true && !existingMode {
                Button("Bogen erstellen · 24 freie HC-Etiketten"){Task{await model.reservePool(confirmed:true);loadSelection()}}.buttonStyle(.borderless).disabled(!model.canReservePool)
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            }
            Toggle("Vorhandene zugeordnete HC/RP-Etiketten",isOn:$existingMode).onChange(of:existingMode){_ in invalidateFile();selected=[];loadSelection()}
            if currentKey != selectionKey || currentKey==nil{Text("Serverstand nicht frisch. Auswahl bleibt gespeichert; Ausgabe gesperrt.").font(.caption).foregroundStyle(.orange)}
            Button("Server aktualisieren"){Task{await model.refresh();loadSelection()}}.buttonStyle(.borderless).disabled(model.busy)
            Toggle("Bereits gedruckte Etiketten erneut auswählen",isOn:$reprint).onChange(of:reprint){enabled in
                invalidateFile();selected=[]
                if !enabled{loadSelection()}
            }
            if reprint{Text("Nach Bedarf bekannte Etiketten auswählen. Normales Sammeln bleibt gespeichert.").font(.caption)}
            else if selected.isEmpty && !available.isEmpty {Text("Alle derzeit gültigen Etiketten lokal als gedruckt bestätigt.").font(.caption)}
            if chosen != nil {
                Button(selected.count==24 ? "Vollen Bogen vorbereiten":"Teilbogen vorbereiten"){
                    if selected.count==24{prepare()}else{confirmPartial=true}
                }.buttonStyle(.borderless)
            }else if !selected.isEmpty {Text("Mindestens ein gespeichertes Etikett ist derzeit nicht mehr gültig. Auswahl prüfen.").font(.caption).foregroundStyle(.orange)}
            if canShare,let file=file {
                Button("A4-PDF teilen / speichern"){sharePrepared(file)}.buttonStyle(.borderless)
                Button("Bogen drucken (AirPrint)"){printPrepared(file)}.buttonStyle(.borderless)
            }
            if canConfirmPrinted {Button("Ausdruck erfolgreich bestätigen"){confirmPrinted=true}.buttonStyle(.borderless)}
            if file != nil {
                if !canShare{Text("Serverstand oder Etikettenrevision hat sich geändert. Für weitere Ausgabe PDF erneut vorbereiten.").font(.caption).foregroundStyle(.orange)}
                Button("PDF verwerfen und neue Etiketten sammeln"){invalidateFile();loadSelection()}.buttonStyle(.borderless)
            }
            if !status.isEmpty{Text(status).font(.caption)}
        }
    }
    private func labelRow(_ label:BatchLabel)->some View {
        Button {
            if selected.contains(label.id){selected.removeAll{$0==label.id}}
            else if selected.count<24{selected.append(label.id)}
            saveSelection()
        }label:{
            HStack {
                VStack(alignment:.leading){Text(label.id).font(.caption);Text(label.spoolID==0 ? "Freier HC-QR": "\(label.kind) · Spule #\(label.spoolID)").font(.caption2);if printed.contains(label.id){Text("Gedruckt").font(.caption2)}}
                Spacer();Image(systemName:selected.contains(label.id) ? "checkmark.circle.fill":"circle")
            }
        }.buttonStyle(.borderless).disabled(!reprint || currentKey==nil || currentKey != selectionKey || (selected.count>=24 && !selected.contains(label.id)))
    }
    private func loadSelection(){
        guard let key=currentKey else{return}
        if key != selectionKey {
            invalidateFile();selectionKey=key;reprint=false
            printed=UserDefaults.standard.stringArray(forKey:key+":printed") ?? []
            selected=UserDefaults.standard.stringArray(forKey:key) ?? []
        }
        guard !reprint,!available.isEmpty,file==nil else{return}
        let next=BatchLabelPolicy.automatic(available:available,printed:printed,saved:selected)
        if next != selected{selected=next;saveSelection()}
    }
    private func invalidateFile(){if let file=file{try? FileManager.default.removeItem(at:file)};file=nil;fingerprint=[];preparedRevision=nil;outputPresented=false;shareItem=nil}
    private func saveSelection(){
        guard let key=selectionKey,key==currentKey else{return}
        invalidateFile();if !reprint{UserDefaults.standard.set(selected,forKey:key)}
    }
    private func markPrinted(){
        guard canConfirmPrinted,let key=selectionKey,key==currentKey else{status="Ausdruck nicht eindeutig; Server prüfen.";return}
        for label in fingerprint where !printed.contains(label.id){printed.append(label.id)}
        UserDefaults.standard.set(printed,forKey:key+":printed")
        invalidateFile();reprint=false;selected=[];loadSelection()
        status="Ausdruck lokal bestätigt; nächste Etiketten werden automatisch gesammelt."
    }
    private func prepare(){
        guard let labels=chosen,let revision=model.carriers?.revision else{status="Auswahl nicht mehr aktuell; Server erneut bestätigen.";return}
        invalidateFile()
        do{file=try BatchPDF.render(labels);fingerprint=labels;preparedRevision=revision;status="\(labels.count) Etiketten vorbereitet. Papier A4, Originalgröße 100 % wählen."}
        catch{status="PDF konnte nicht erstellt werden."}
    }
    private func sharePrepared(_ url:URL){
        guard canShare,file==url else{status="Serverstand veraltet; PDF erneut vorbereiten.";return}
        outputPresented=true;shareItem=BatchShareItem(url:url)
    }
    private func printPrepared(_ url:URL){
        guard !printing,canShare,file==url,UIPrintInteractionController.isPrintingAvailable else{status="Druck nicht verfügbar oder Serverstand veraltet.";return}
        let printer=UIPrintInteractionController.shared
        let info=UIPrintInfo(dictionary:nil);info.outputType = .general;info.jobName="Filamentlager A4"
        printer.printInfo=info;printer.printingItem=url;printing=true
        let presented=printer.present(animated:true){_,completed,_ in DispatchQueue.main.async{printing=false;if completed{outputPresented=true;confirmPrinted=true}}}
        if !presented{printing=false;status="Druckdialog konnte nicht geöffnet werden."}
    }
}

private struct BatchShareItem:Identifiable {let url:URL;var id:URL{url}}
private struct BatchShareSheet:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController {UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ controller:UIActivityViewController,context:Context){}
}
private enum BatchPDF {
    private static let mm:CGFloat=72.0/25.4
    static func render(_ labels:[BatchLabel]) throws->URL {
        guard !labels.isEmpty,labels.count<=24 else{throw CocoaError(.fileWriteUnknown)}
        let page=CGRect(x:0,y:0,width:210*mm,height:297*mm)
        let renderer=UIGraphicsPDFRenderer(bounds:page)
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("Filamentlager-A4-"+UUID().uuidString+".pdf")
        let context=CIContext()
        var codes:[CGImage]=[]
        for label in labels {
            let filter=CIFilter.qrCodeGenerator();filter.message=Data(label.url.absoluteString.utf8);filter.correctionLevel="M"
            guard let output=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:12,y:12)),let cg=context.createCGImage(output,from:output.extent) else{throw CocoaError(.fileWriteUnknown)}
            codes.append(cg)
        }
        try renderer.writePDF(to:url){pageContext in
            pageContext.beginPage()
            let graphics=pageContext.cgContext;graphics.interpolationQuality = .none
            UIColor.white.setFill();graphics.fill(page)
            for (index,label) in labels.enumerated(){
                guard let point=BatchLabelPolicy.position(index) else{continue}
                let x=CGFloat(point.x)*mm,y=CGFloat(point.y)*mm
                let circle=CGRect(x:x,y:y,width:40*mm,height:40*mm)
                UIColor.white.setFill();graphics.fillEllipse(in:circle)
                // 4 module quiet zone inside 24 mm square, centered within 40 mm disk.
                let code=UIImage(cgImage:codes[index]);let modules=CGFloat(codes[index].width)/12
                let size=24*mm;let quiet=size*4/(modules+8);let qr=CGRect(x:x+8*mm+quiet,y:y+4*mm+quiet,width:size-2*quiet,height:size-2*quiet)
                code.draw(in:qr)
                let first=String(label.id.prefix(19)),second=String(label.id.dropFirst(19))
                let style=NSMutableParagraphStyle();style.alignment = .center
                let attrs:[NSAttributedString.Key:Any]=[.font:UIFont.monospacedSystemFont(ofSize:6.4,weight:.medium),.foregroundColor:UIColor.black,.paragraphStyle:style]
                (first as NSString).draw(in:CGRect(x:x+4*mm,y:y+29*mm,width:32*mm,height:3.6*mm),withAttributes:attrs)
                if !second.isEmpty{(second as NSString).draw(in:CGRect(x:x+5*mm,y:y+33*mm,width:30*mm,height:3.6*mm),withAttributes:attrs)}
            }
        }
        return url
    }
}
