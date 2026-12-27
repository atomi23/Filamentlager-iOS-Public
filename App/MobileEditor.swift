import SwiftUI
import UIKit
import Network
import Combine

struct MobileEditorInput:Identifiable {
    let id=UUID()
    let origin:String
    let spool:Spool
    let row:MobileRow?
    let baselineAt:Date?
}

final class ConnectivityObserver:ObservableObject {
    @Published private(set) var reachable:Bool?=nil
    private let monitor=NWPathMonitor()
    init(){
        monitor.pathUpdateHandler={[weak self] path in
            DispatchQueue.main.async{self?.reachable=(path.status == .satisfied)}
        }
        monitor.start(queue:DispatchQueue(label:"Filamentlager.NetworkObserver"))
    }
    deinit{monitor.cancel()}
}

private enum MobileDetailSheet:Identifiable {
    case product(Int),carrier,pack,activeTag(GuidedActiveNFCIdentity),activeQR(ExactExistingLabelReprint),spoolDesign(String)
    var id:String {
        switch self {case .product(let id):return "product-\(id)";case .carrier:return "carrier";case .pack:return "pack";case .activeTag(let identity):return "tag-"+identity.url.absoluteString;case .activeQR(let pin):return "qr-"+pin.label.id;case .spoolDesign:return "spool-design"}
    }
}

struct NativeMobileEditor:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:MobileEditorInput
    @Environment(\.dismiss) private var dismiss
    @State private var location:String
    @State private var comment:String
    @State private var lot:String
    @State private var saving=false
    @State private var detailSheet:MobileDetailSheet?
    init(model:Lager,nfc:NFCController,input:MobileEditorInput){
        self.model=model;self.nfc=nfc;self.input=input
        _location=State(initialValue:input.row?.fields.location ?? "")
        _comment=State(initialValue:input.row?.fields.comment ?? "")
        _lot=State(initialValue:input.row?.fields.lotNumber ?? "")
    }
    private func revised(_ text:String,original:String?)->String? {
        text == (original ?? "") ? original : (text.isEmpty ? nil:text)
    }
    private var proposed:MobileFields {
        MobileFields(location:revised(location,original:input.row?.fields.location),comment:revised(comment,original:input.row?.fields.comment),lotNumber:revised(lot,original:input.row?.fields.lotNumber))
    }
    private var canSave:Bool {
        guard let row=input.row,let base=model.baseline?.inventory,
              base.rows.contains(row),model.origin==input.origin,!saving,!model.dataMutationBusy,!model.mutationBusy,
              !model.queuedEdits.contains(where:{$0.operation.spoolID==input.spool.id}) else{return false}
        return MobileEditOperation.make(serverID:base.serverID,row:row,proposed:proposed) != nil
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Spule") {
                    Text(input.spool.title).font(.headline)
                    Text(input.spool.hl)
                    Text(input.spool.filament?.material ?? "Material unbekannt")
                    MaterialColorSwatches(colors:input.spool.filament?.colors ?? [],vendor:input.spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:input.spool))
                    if input.origin==model.origin,let sid=model.verifiedServerID {
                        Button("Spulendesign auswählen"){detailSheet = .spoolDesign(sid)}.buttonStyle(.borderless).disabled(saving)
                        Text("Deine noch nicht gespeicherten Angaben bleiben erhalten.").font(.caption)
                    }
                    Text(input.spool.remainingWeight.map{String(format:"%.0f g Restbestand",$0)} ?? "Restbestand unbekannt")
                    Text(input.spool.location ?? "Lagerort unbekannt")
                    if let date=input.baselineAt{Text("Bearbeitungsstand: "+date.formatted()).font(.caption)}
                }
                labelActions
                if let row=input.row {
                    Section("Daten bearbeiten") {
                        TextField("Lagerort (Regal / Fach)",text:$location).disabled(!row.allows(.location))
                        if row.allows(.location){locationSuggestions}
                        TextField("Chargennummer",text:$lot).disabled(!row.allows(.lotNumber))
                        Text("Notiz")
                        TextEditor(text:$comment).frame(minHeight:100).disabled(!row.allows(.comment))
                        if !row.editable {Text(row.reason ?? "Diese Spule ist geschützt oder einem Drucker zugeordnet.").font(.caption)}
                        if let pending=model.queuedEdits.first(where:{$0.operation.spoolID==input.spool.id}) {
                            Text("Ein Vorgang für diese Spule ist bereits offen: "+pending.status.rawValue).font(.caption)
                        }
                        Button(model.lastSync == nil ? "Offline vormerken":"Änderungen speichern"){
                            let values=proposed;saving=true
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                            Task {
                                let ok=await model.queueEdit(input,proposed:values)
                                saving=false
                                if ok && !model.queuedEdits.contains(where:{$0.operation.spoolID==input.spool.id}){dismiss()}
                            }
                        }.disabled(!canSave)
                        Text("Nur freigegebene Spulendaten, keine geschützten Bambu-Tags, kein Verbrauch und keine Druckerbefehle. Offline vorgemerkte Änderungen werden mit der ursprünglichen Vorgangs-ID und exakt den alten Feldwerten synchronisiert.").font(.caption)
                    }
                } else {
                    Section("Bearbeitung") {Text("Noch kein bestätigter Bearbeitungsstand. Zuerst einmal online synchronisieren.")}
                }
                if let productID=input.spool.filament?.id,productID>0 {
                    Section("Gemeinsames Produkt") {
                        Button("Produktdaten online bearbeiten"){detailSheet = .product(productID)}.buttonStyle(.borderless)
                            .disabled(model.verifiedServerID==nil || model.dataMutationBusy || model.mutationBusy)
                    }
                }
                if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                if !model.offlineError.isEmpty{Text(model.offlineError).font(.caption).foregroundStyle(.red)}
            }
            .disabled(saving)
            .formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Spulendetails")
            .toolbar{ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}};ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }.sheet(item:$detailSheet,onDismiss:{nfc.cancel()}){sheet in detailContent(sheet)}.interactiveDismissDisabled(saving)
    }
    private var locationSuggestions:some View {
        let values=Array(Set(["Regal","Lager"]+model.stock.compactMap(\.location))).filter{MobileEditOperation.validValue($0,field:.location) && !$0.localizedCaseInsensitiveContains("Externe Zufuhr") && !$0.localizedCaseInsensitiveContains("External") && !["A1","A2","A3","A4"].contains($0.uppercased())}.sorted()
        return Menu("Lagerort auswählen"){
            ForEach(values,id:\.self){value in Button(value){location=value}}
        }.disabled(saving)
    }
    private var canShowPack:Bool {
        model.canIssuePack(input.spool.id) || model.carriers?.packs.contains(where:{$0.fillID==input.spool.id && $0.state=="ready"})==true
    }
    private var existingTagURL:URL? {
        guard let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==input.spool.id && $0.active}) else{return nil}
        return model.ownNFC(carrier)
    }
    private var labelActions:some View {
        Section("NFC & QR"){
            if input.origin==model.origin {
                if model.canStartCarrier(spoolID:input.spool.id) {
                    Button("NFC-Träger einrichten"){detailSheet = .carrier}.buttonStyle(.borderless).disabled(saving)
                }
                if let url=existingTagURL {
                    Button("Eigenen NFC beschreiben / erneuern"){if let identity=model.guidedActiveNFCIdentity(url),identity.spoolID==input.spool.id{detailSheet = .activeTag(identity)}}.buttonStyle(.borderless).disabled(saving || !NFCController.available || model.guidedActiveNFCIdentity(url)==nil)
                }
                if let pin=model.existingLabelForReprint(spoolID:input.spool.id){
                    Button("QR-Sticker nachdrucken"){detailSheet = .activeQR(pin)}.buttonStyle(.borderless).disabled(saving)
                }
                if canShowPack {
                    Button("Refill-QR einrichten / anzeigen"){detailSheet = .pack}.buttonStyle(.borderless).disabled(saving)
                }
                if !model.canStartCarrier(spoolID:input.spool.id) && existingTagURL==nil && !canShowPack {
                    Text("Keine freigegebene Etikettaktion für diese Spule. Geschützte Originaltags bleiben unverändert; zur Einrichtung muss der Server aktuell verbunden sein.").font(.caption)
                }
            }else{Text("Server gewechselt. Details neu öffnen.").font(.caption)}
            Text("Deine noch nicht gespeicherten Angaben bleiben beim Öffnen einer Etikettaktion erhalten.").font(.caption)
        }
    }
    @ViewBuilder private func detailContent(_ sheet:MobileDetailSheet)->some View {
        switch sheet {
        case .spoolDesign(let sid):
            if input.origin==model.origin,model.verifiedServerID==sid{NativeSpoolDesignChoice(model:model,origin:input.origin,spoolID:input.spool.id,expectedServerID:sid)}
            else{Text("Server gewechselt. Design nicht geändert.")}
        case .product(let productID):NativeProductEditor(model:model,productID:productID,spoolID:input.spool.id)
        case .carrier:NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:CarrierSetupInput(origin:input.origin,spoolID:input.spool.id)))
        case .pack:NativePackSetup(model:model,input:PackSetupInput(origin:input.origin,spoolID:input.spool.id))
        case .activeTag(let identity):DetailNFCWriter(model:model,nfc:nfc,origin:input.origin,url:identity.url,expectedIdentity:identity)
        case .activeQR(let pin):DetailQRReprint(model:model,origin:input.origin,pin:pin)
        }
    }

}


struct DetailQRReprint:View {
    @ObservedObject var model:Lager
    @Environment(\.dismiss) private var dismiss
    let origin:String
    let pin:ExactExistingLabelReprint
    var expectedAliasDetail:AliasDetailLabelPin?=nil
    @State private var file:URL?
    @State private var preparedRevision:Int?
    @State private var printing=false
    @State private var status=""
    @State private var now=Date()
    private let tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var current:Bool {
        guard origin==model.origin,now.timeIntervalSince(model.lastSync ?? .distantPast)<=45,
              model.existingLabelForReprint(spoolID:pin.label.spoolID)==pin else{return false}
        // A detail entry for an explicitly aliased generation-one role is not a legacy fallback.
        if let expected=expectedAliasDetail {
            return AliasDetailLabelPolicy.permitsSameIDActions(pin:expected,current:model.aliasDetailRequest(origin:origin,spoolID:pin.label.spoolID)?.scope,reprint:pin)
        }
        return true
    }
    private var canShare:Bool {current && file != nil && preparedRevision != nil && preparedRevision==model.carriers?.revision}
    var body:some View {
        NavigationStack {
            Form {
                Section("Gleiche permanente "+pin.label.kind+"-ID"){
                    if current{NativeQRLabel(url:pin.label.url);Text(pin.label.id).font(.caption.monospaced()).textSelection(.enabled)}
                    else{Text("Server oder Etikett nicht mehr exakt bestätigt. Bitte dieselbe Rolle neu öffnen.").font(.caption)}
                    Text("Nur denselben Code anzeigen oder optional nachdrucken. Keine Rollen-, NFC-, Aktivierungs- oder ID-Änderung.").font(.caption)
                }
                Section("Ersatz auf A4 (40 mm)"){
                    Button("PDF mit derselben ID vorbereiten"){prepare()}.disabled(!current || printing)
                    if let file=file,canShare{
                        ShareLink(item:file){Text("A4-PDF teilen / speichern")}
                        Button("Mit AirPrint drucken"){printPDF(file)}.disabled(printing)
                    }
                    Text("A4, 100 % Originalgröße. Ein Ersatzetikett an erster Bogenposition, vorhandenen beschädigten Sticker entfernen.").font(.caption)
                    if !status.isEmpty{Text(status).font(.caption)}
                }
            }.navigationTitle("QR-Sticker fehlt / beschädigt")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(printing)}}
        }.onReceive(tick){now=$0}.interactiveDismissDisabled(printing)
    }
    private func prepare(){
        guard current,let revision=model.carriers?.revision else{return}
        if let previous=file{try? FileManager.default.removeItem(at:previous)}
        file=nil;preparedRevision=nil
        do{file=try BatchPDF.render([pin.label],replacement:true);preparedRevision=revision;status="Ersatz-PDF vorbereitet; noch nicht gedruckt."}
        catch{status="PDF konnte nicht erstellt werden."}
    }
    private func printPDF(_ url:URL){
        guard canShare,file==url,!printing,UIPrintInteractionController.isPrintingAvailable else{return}
        let printer=UIPrintInteractionController.shared
        let info=UIPrintInfo(dictionary:nil);info.outputType = .general;info.jobName="Filamentlager Ersatzetikett"
        printer.printInfo=info;printer.printingItem=url;printing=true
        let shown=printer.present(animated:true){_,completed,_ in DispatchQueue.main.async{printing=false;status=completed ? "Druckauftrag abgeschlossen; den echten Ausdruck bitte prüfen.":"Druckdialog beendet."}}
        if !shown{printing=false;status="Druckdialog konnte nicht geöffnet werden."}
    }
}

struct DetailNFCWriter:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    @Environment(\.dismiss) private var dismiss
    let origin:String
    let url:URL
    let expectedIdentity:GuidedActiveNFCIdentity
    var onFinished:(()->Void)?=nil
    @State private var identity:GuidedActiveNFCIdentity?
    @State private var confirmed=false
    @Environment(\.scenePhase) private var phase
    private var exact:Bool{guard let identity else{return false};return origin==model.origin && identity==model.guidedActiveNFCIdentity(url)}
    private func close(){nfc.cancel();if let onFinished{onFinished()}else{dismiss()}}
    private func beginGuardedWrite(rewrite:Bool=false){
        guard confirmed,exact,phase == .active else{model.nfcRequiresRefresh();return}
        confirmed=false;let pin=expectedIdentity
        nfc.writeGuarded(pin.url,rewriteOwnMatching:rewrite){[weak model] in
            guard let model,UIApplication.shared.applicationState != .background else{return false}
            return model.guidedActiveNFCIdentity(pin.url)==pin
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("NFC für dieselbe Rolle"){
                    Text("Neuer leerer NFC? Wähle die normale Funktion. Ein bereits exakt passender eigener NFC wird dabei geprüft, ohne unnötig neu zu schreiben.")
                    Toggle("Das ist mein leerer oder bereits passender eigener NFC. Falls ersetzt: alter Sticker entfernt. Kein Bambu-Originaltag.",isOn:$confirmed)
                    Button("Eigenen leeren NFC beschreiben / vorhandenen prüfen"){
                        beginGuardedWrite()
                    }.buttonStyle(.borderedProminent).disabled(!confirmed || !exact || phase != .active || !NFCController.available)
                    DisclosureGroup("Erweitert: vorhandenen NFC erneut beschreiben"){
                        Button("Nur vorhandenen exakt passenden NFC erneut beschreiben"){
                            beginGuardedWrite(rewrite:true)
                        }.buttonStyle(.borderless).disabled(!confirmed || !exact || phase != .active || !NFCController.available)
                    }
                    Text("Die HC-ID bleibt gleich. Halte den NFC erst an, wenn das iPhone die NFC-Anzeige öffnet. Fremde Tags werden niemals überschrieben.").font(.caption)
                    if exact{DisclosureGroup("Denselben QR anzeigen"){NativeQRLabel(url:url)}}
                    Text(nfc.status).font(.caption)
                    if exact,nfc.verifiedWriteURL==url{Text("Eigener NFC exakt zurückgelesen. Dieselbe Rolle bleibt gespeichert.").foregroundStyle(.green).font(.caption);Button("Fertig"){close()}.buttonStyle(.borderedProminent)}
                    if !exact{Text("Rollenidentität aktuell nicht bestätigt. Nichts beschreiben; zurück und Serverstand prüfen.").foregroundStyle(.orange).font(.caption)}
                }
            }.navigationTitle("NFC beschreiben")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){close()}}}
        }.onAppear{nfc.cancel();identity=expectedIdentity}.onDisappear{nfc.cancel()}
        .onChange(of:exact){value in if !value{confirmed=false;nfc.invalidateGuardedWrite()}}
        .onChange(of:phase){next in if next == .background{confirmed=false;nfc.cancel()}}
    }
}


struct LabelInventoryChooser:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    @Environment(\.dismiss) private var dismiss
    @State private var search=""
    @State private var camera=false
    @State private var selectedID:Int?
    @State private var detail:MobileEditorInput?
    @State private var pendingPoolScan:PoolClaimInput?
    @State private var poolClaim:PoolClaimInput?
    @State private var status="Bekannte Rolle auswählen oder ihren QR scannen. Keine automatische Etikettausgabe."
    private var selected:Spool?{model.stock.first(where:{$0.id==selectedID})}
    private var candidates:[Spool] {
        model.stock.filter{spool in
            search.isEmpty || spool.hl.localizedCaseInsensitiveContains(search) || spool.title.localizedCaseInsensitiveContains(search)
        }
    }
    private func actionTitle(_ spool:Spool)->String? {
        if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==spool.id && $0.active}),model.ownNFC(carrier) != nil{return "HC-QR / eigener NFC"}
        if model.canStartCarrier(spoolID:spool.id){return "HC-QR / NFC einrichten"}
        if model.canIssuePack(spool.id) || model.carriers?.packs.contains(where:{$0.fillID==spool.id && $0.state=="ready"})==true{return "Refill: nur RP-QR"}
        return nil
    }
    private func selectScan(_ raw:String){
        guard let ep=model.endpoint else{return}
        let id:Int?
        switch ep.classify(raw){
        case .spool(let sid):id=sid
        case .carrier(let ref):
            if let row=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=row.exactURL(ep),raw==url.absoluteString,model.carriers?.poolAvailable==true {
                pendingPoolScan=PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:nil,expectedServerID:model.verifiedServerID);status="Freier HC-QR erkannt. Jetzt bekannte Rolle zuordnen.";return
            }
            id=model.carriers?.carriers.first(where:{$0.id==ref})?.currentFillID
        case .pack(let ref):id=model.carriers?.packs.first(where:{$0.id==ref && $0.state=="ready"})?.fillID
        default:id=nil
        }
        guard let id=id,let spool=model.stock.first(where:{$0.id==id}) else{selectedID=nil;status="Keine eindeutige bekannte physische Rolle auf diesem Server.";return}
        selectedID=id;search="";status=actionTitle(spool) ?? "Diese Rolle ist aktuell nicht für eigene Etiketten freigegeben."
    }
    var body:some View {
        NavigationStack {
            List {
                Section("Bekannte Rolle"){
                    Button("Vorgedruckten HC-QR / Rollen-QR scannen"){camera=true}.buttonStyle(.borderless)
                    Text(status).font(.caption)
                    if let spool=selected,let action=actionTitle(spool){
                        Text(spool.hl+" · "+spool.title).font(.headline)
                        Button(action){detail=model.editInput(spool)}.buttonStyle(.borderless)
                    }
                }
                Section("Bestand") { ForEach(candidates){spool in chooserRow(spool)} }
            }.searchable(text:$search).formKeyboard().navigationTitle("NFC & Etikett")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        }
        .sheet(isPresented:$camera,onDismiss:{if let next=pendingPoolScan{pendingPoolScan=nil;poolClaim=next}}){CodeScanner{raw in selectScan(raw);camera=false}}
        .sheet(item:$poolClaim){input in NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,poolProof:input))}
        .sheet(item:$detail){value in NativeMobileEditor(model:model,nfc:nfc,input:value)}
        .onAppear{if case .spool(let sid)?=model.scan,model.stock.contains(where:{$0.id==sid}){selectedID=sid}}
    }
    private func chooserRow(_ spool:Spool)->some View {
        let action=actionTitle(spool)
        return Button {
            selectedID=spool.id;status=action ?? "Nicht freigegeben."
        }label:{
            VStack(alignment:.leading,spacing:4){
                Text(spool.hl+" · "+spool.title)
                Text(action ?? "Nicht freigegeben / offline").font(.caption)
            }
        }.buttonStyle(.borderless).disabled(action==nil)
    }
}
