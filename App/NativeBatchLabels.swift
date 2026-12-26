import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import Combine

struct NativeBatchLabels:View {
    @ObservedObject var model:Lager
    let replacementMode:Bool
    let replacementSeed:String?
    let seedOrigin:String?
    init(model:Lager,replacementMode:Bool=false,replacementSeed:String?=nil){
        self.model=model;self.replacementMode=replacementMode;self.replacementSeed=replacementSeed
        self.seedOrigin=replacementSeed==nil ? nil:model.origin
    }
    @Environment(\.dismiss) private var dismiss
    @State private var selected:[String]=[]
    @State private var printed:[String]=[]
    @State private var reprint=false
    @State private var existingMode=false
    @State private var confirmPrinted=false
    @State private var selectionKey:String?
    @State private var file:URL?
    @State private var fingerprint:[BatchLabel]=[]
    @State private var preparedReplacementKeys:[String]=[]
    @State private var replacementSeedApplied=false
    @State private var preparedRevision:Int?
    @State private var outputPresented=false
    @State private var printing=false
    @State private var reserving=false
    @State private var shareItem:BatchShareItem?
    @State private var status=""
    @State private var confirmPartial=false
    @State private var now=Date()
    private let tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var currentKey:String? {
        guard let sid=model.verifiedServerID else{return nil}
        return (replacementMode ? "label-foil-v1:":"label-batch-v1:")+"\(model.origin):\(sid)"
    }
    private var replacementReady:Bool {
        currentKey != nil && model.carriers?.canPilot==true && !model.busy && !model.dataMutationBusy && !model.mutationBusy
    }
    private var replacements:[FoilReplacement] {
        guard replacementReady,let state=model.carriers,let ep=model.endpoint else{return []}
        return FoilReplacementPolicy.replacements(state:state,endpoint:ep).filter{candidate in
            (replacementSeed==nil || (seedOrigin==model.origin && candidate.id==replacementSeed)) &&
            !model.onlineCarrierEdits.contains(where:{$0.operation.fillID==candidate.label.spoolID})
        }
    }
    private var printedLabelIDs:[String] {
        replacementMode ? FoilReplacementPolicy.printedIDs(replacements,receipts:printed):printed
    }
    private func replacementKeys(_ labels:[BatchLabel])->[String]? {
        FoilReplacementPolicy.keys(for:labels,available:replacements)
    }
    private var available:[BatchLabel] {
        guard currentKey != nil,let state=model.carriers,let ep=model.endpoint,!model.busy,!model.dataMutationBusy,!model.mutationBusy else{return []}
        if replacementMode{return replacements.map(\.label)}
        let issued=FoilReplacementPolicy.ordinaryIssued(state:state,endpoint:ep)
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
    private var currentExactLabels:Bool {chosen==fingerprint && !fingerprint.isEmpty && now.timeIntervalSince(model.lastSync ?? .distantPast)<=45 && (!replacementMode || replacementKeys(fingerprint)==preparedReplacementKeys)}
    private var canShare:Bool {file != nil && currentExactLabels && preparedRevision != nil && preparedRevision==model.carriers?.revision}
    private var canConfirmPrinted:Bool {outputPresented && currentExactLabels}
    var body:some View {outputView}
    private var baseView:AnyView {
        AnyView(NavigationStack {
            List {
                batchControls
                Section(replacementMode ? "Rollen auf Verpackungsfolie":"Vom Server ausgegebene Etiketten"){
                    ForEach(replacementMode || reprint ? available:available.filter{selected.contains($0.id)}){label in labelRow(label)}
                    if available.isEmpty{
                        Text(replacementMode && replacementReady ? "Keine bestätigte Rolle auf Verpackungsfolie mit druckbarem Ersatzetikett.":"Keine sicher bestätigten Etiketten. Serverstand prüfen.").font(.caption)
                    }
                }
            }.navigationTitle(replacementMode ? "Ersatzetiketten":"A4 Etikettenbogen")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        })
    }
    private var observedView:AnyView {
        AnyView(baseView.task{await model.refresh(allowReplay:false);loadSelection()}.onReceive(tick){value in now=value;loadSelection()})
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
            if replacementMode {
                Text("Gesonderter Bogen für Rollen auf Verpackungsfolie: derselbe bestätigte HC-QR, keine neue ID. Ausdruck nur nach Bedarf, 4×6 bei 100 %. Druckstatus lokal auf diesem Gerät.").font(.caption)
                Text("Beim Auspacken vorhandenen Sticker auf die Rolle übertragen oder diesen Ersatz verwenden. Alte Folie mit QR entsorgen; die Rolle bleibt bis zur ausdrücklichen Aktivierung inaktiv.").font(.caption)
            }else{
                Text("Vorgedruckte HC-QRs werden erst nach dem Aufkleben einer Rolle zugeordnet. 4×6, Originalgröße 100 %. Druckstatus wird lokal gespeichert.").font(.caption)
            }
            if !replacementMode && model.carriers?.poolAvailable==true && !existingMode {
                Button("Bogen erstellen · 24 freie HC-Etiketten"){guard !reserving,model.canReservePool else{return};reserving=true;Task{await model.reservePool(confirmed:true);loadSelection();reserving=false}}.buttonStyle(.borderless).disabled(reserving || !model.canReservePool)
                if reserving{ProgressView("Etiketten werden reserviert")}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            }
            if !replacementMode{Toggle("Vorhandene zugeordnete HC/RP-Etiketten",isOn:$existingMode).onChange(of:existingMode){_ in invalidateFile();selected=[];loadSelection()}}
            if currentKey != selectionKey || currentKey==nil{Text("Serverstand nicht frisch. Auswahl bleibt gespeichert; Ausgabe gesperrt.").font(.caption).foregroundStyle(.orange)}
            Button("Server aktualisieren"){Task{await model.refresh(allowReplay:false);loadSelection()}}.buttonStyle(.borderless).disabled(model.busy)
            Toggle("Bereits gedruckte Etiketten erneut auswählen",isOn:$reprint).onChange(of:reprint){enabled in
                invalidateFile();selected=[]
                if !enabled{loadSelection()}
            }
            if reprint{Text(replacementMode ? "Gezielt denselben Ersatz erneut auswählen. Druckbestätigung bleibt lokal.":"Nach Bedarf bekannte Etiketten auswählen. Normales Sammeln bleibt gespeichert.").font(.caption)}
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
                VStack(alignment:.leading){Text(label.id).font(.caption);Text(label.spoolID==0 ? "Freier HC-QR": "\(label.kind) · Spule #\(label.spoolID)").font(.caption2);if printedLabelIDs.contains(label.id){Text(replacementMode ? "Ausdruck lokal bestätigt":"Gedruckt").font(.caption2)}}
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
        if replacementMode {
            guard replacementReady else{return}
            if replacementSeed != nil && seedOrigin != model.origin{return}
            if !replacementSeedApplied,let seed=replacementSeed,seedOrigin==model.origin {
                guard let exact=replacements.first(where:{$0.id==seed}) else{return}
                replacementSeedApplied=true;reprint=true;selected=[exact.label.id];invalidateFile();return
            }
        }
        guard !reprint,file==nil,(!available.isEmpty || replacementMode) else{return}
        let next=BatchLabelPolicy.automatic(available:available,printed:printedLabelIDs,saved:selected)
        if next != selected{selected=next;saveSelection()}
    }
    private func invalidateFile(){if let file=file{try? FileManager.default.removeItem(at:file)};file=nil;fingerprint=[];preparedReplacementKeys=[];preparedRevision=nil;outputPresented=false;shareItem=nil}
    private func saveSelection(){
        guard let key=selectionKey,key==currentKey else{return}
        invalidateFile();if !reprint{UserDefaults.standard.set(selected,forKey:key)}
    }
    private func markPrinted(){
        guard canConfirmPrinted,let key=selectionKey,key==currentKey else{status="Ausdruck nicht eindeutig; Server prüfen.";return}
        if replacementMode {
            guard let keys=replacementKeys(fingerprint),keys==preparedReplacementKeys else{status="Ersatzetiketten nicht eindeutig; keine Druckbestätigung.";return}
            for identity in keys where !printed.contains(identity){printed.append(identity)}
        }else{for label in fingerprint where !printed.contains(label.id){printed.append(label.id)}}
        UserDefaults.standard.set(printed,forKey:key+":printed")
        invalidateFile();reprint=false;selected=[];loadSelection()
        status=replacementMode ? "Ersatz gedruckt (lokal bestätigt). Die Rolle bleibt inaktiv, bis das Etikett dauerhaft angebracht und gelesen wurde.":"Ausdruck lokal bestätigt; nächste Etiketten werden automatisch gesammelt."
    }
    private func prepare(){
        guard let labels=chosen,let revision=model.carriers?.revision else{status="Auswahl nicht mehr aktuell; Server erneut bestätigen.";return}
        let keys=replacementMode ? replacementKeys(labels):[]
        guard let keys=keys else{status="Ersatzetiketten nicht eindeutig.";return}
        invalidateFile()
        do{file=try BatchPDF.render(labels,replacement:replacementMode);fingerprint=labels;preparedReplacementKeys=keys;preparedRevision=revision;status="\(labels.count) Etiketten vorbereitet. Papier A4, Originalgröße 100 % wählen."}
        catch{status="PDF konnte nicht erstellt werden."}
    }
    private func sharePrepared(_ url:URL){
        guard canShare,file==url else{status="Serverstand veraltet; PDF erneut vorbereiten.";return}
        outputPresented=true;shareItem=BatchShareItem(url:url)
    }
    private func printPrepared(_ url:URL){
        guard !printing,canShare,file==url,UIPrintInteractionController.isPrintingAvailable else{status="Druck nicht verfügbar oder Serverstand veraltet.";return}
        let printer=UIPrintInteractionController.shared
        let info=UIPrintInfo(dictionary:nil);info.outputType = .general;info.jobName=replacementMode ? "Filamentlager Ersatzetiketten":"Filamentlager A4"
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
enum BatchPDF {
    private static let mm:CGFloat=72.0/25.4
    static func render(_ labels:[BatchLabel],replacement:Bool=false) throws->URL {
        guard !labels.isEmpty,labels.count<=24 else{throw CocoaError(.fileWriteUnknown)}
        let page=CGRect(x:0,y:0,width:210*mm,height:297*mm)
        let renderer=UIGraphicsPDFRenderer(bounds:page)
        let url=FileManager.default.temporaryDirectory.appendingPathComponent((replacement ? "Filamentlager-Ersatzetiketten-":"Filamentlager-A4-")+UUID().uuidString+".pdf")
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
                drawRoundLabel(label,code:codes[index],x:x,y:y,graphics:graphics)
            }
        }
        return url
    }
    private static func drawRoundLabel(_ label:BatchLabel,code:CGImage,x:CGFloat,y:CGFloat,graphics:CGContext){
        let circle=CGRect(x:x,y:y,width:40*mm,height:40*mm)
        UIColor.white.setFill();graphics.fillEllipse(in:circle)
        let circleInset=CGFloat(BatchLabelPolicy.ringInsetMM)*mm
        let petrol=UIColor(red:0.035,green:0.43,blue:0.42,alpha:1)
        petrol.setStroke();graphics.setLineWidth(0.65);graphics.strokeEllipse(in:circle.insetBy(dx:circleInset,dy:circleInset))
        drawHeading(center:CGPoint(x:x+20*mm,y:y+20*mm),graphics:graphics,color:petrol)
        drawSpoolSymbol(center:CGPoint(x:x+4.0*mm,y:y+20*mm),graphics:graphics,color:petrol)
        // Four clear modules on all four sides; curved title remains above the entire quiet square.
        let image=UIImage(cgImage:code),modules=CGFloat(code.width)/12
        let size=CGFloat(BatchLabelPolicy.qrSizeMM)*mm,quietCount=CGFloat(BatchLabelPolicy.quietModules)
        let quiet=size*quietCount/(modules+2*quietCount)
        let left=x+CGFloat(BatchLabelPolicy.qrLeftMM)*mm,top=y+CGFloat(BatchLabelPolicy.qrTopMM)*mm
        UIColor.white.setFill();graphics.fill(CGRect(x:left,y:top,width:size,height:size))
        let qr=CGRect(x:left+quiet,y:top+quiet,width:size-2*quiet,height:size-2*quiet)
        image.draw(in:qr)
        let lines=BatchLabelPolicy.labelIDLines(label.id)
        let style=NSMutableParagraphStyle();style.alignment = .center
        let attrs:[NSAttributedString.Key:Any]=[.font:UIFont.monospacedSystemFont(ofSize:6.1,weight:.medium),.foregroundColor:UIColor.black,.paragraphStyle:style]
        for (i,line) in lines.enumerated(){
            let rowY=y+CGFloat(lines.count==1 ? 31.0:30.0+3.0*Double(i))*mm
            let width=CGFloat(i==0 ? 31:28)*mm
            (line as NSString).draw(in:CGRect(x:x+(40*mm-width)/2,y:rowY,width:width,height:3.0*mm),withAttributes:attrs)
        }
    }
    private static func drawHeading(center:CGPoint,graphics:CGContext,color:UIColor){
        let characters=Array("FILAMENTLAGER")
        let radius=CGFloat(BatchLabelPolicy.headingRadiusMM)*mm
        let half=CGFloat(BatchLabelPolicy.headingHalfArc)
        let font=UIFont.monospacedSystemFont(ofSize:6.2,weight:.semibold)
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color]
        for (i,char) in characters.enumerated(){
            let angle = -half+2*half*CGFloat(i)/CGFloat(max(1,characters.count-1))
            let pos=CGPoint(x:center.x+sin(angle)*radius,y:center.y-cos(angle)*radius)
            let glyph=String(char) as NSString;let extent=glyph.size(withAttributes:attrs)
            graphics.saveGState();graphics.translateBy(x:pos.x,y:pos.y);graphics.rotate(by:angle)
            glyph.draw(at:CGPoint(x:-extent.width/2,y:-extent.height/2),withAttributes:attrs)
            graphics.restoreGState()
        }
    }

    private static func drawSpoolSymbol(center:CGPoint,graphics:CGContext,color:UIColor){
        graphics.saveGState();color.setStroke();graphics.setLineWidth(0.55)
        for radius in [1.65,0.95,0.35] {
            let r=CGFloat(radius)*mm
            graphics.strokeEllipse(in:CGRect(x:center.x-r,y:center.y-r,width:2*r,height:2*r))
        }
        graphics.move(to:CGPoint(x:center.x+1.4*mm,y:center.y+0.9*mm));graphics.addLine(to:CGPoint(x:center.x+2.2*mm,y:center.y+1.4*mm));graphics.strokePath();graphics.restoreGState()
    }

}
