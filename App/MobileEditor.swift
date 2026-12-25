import SwiftUI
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
    case product(Int),carrier,pack,activeTag(URL),activeQR(URL)
    var id:String {
        switch self {case .product(let id):return "product-\(id)";case .carrier:return "carrier";case .pack:return "pack";case .activeTag(let url):return "tag-"+url.absoluteString;case .activeQR(let url):return "qr-"+url.absoluteString}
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
                            saving=true
                            Task {
                                let ok=await model.queueEdit(input,proposed:proposed)
                                saving=false
                                if ok{dismiss()}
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
            .navigationTitle("Spulendetails")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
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
                    Button("NFC-Sticker erneuern"){detailSheet = .activeTag(url)}.buttonStyle(.borderless).disabled(saving || !NFCController.available)
                    Button("QR-Sticker nachdrucken"){detailSheet = .activeQR(url)}.buttonStyle(.borderless).disabled(saving)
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
        case .product(let productID):NativeProductEditor(model:model,productID:productID,spoolID:input.spool.id)
        case .carrier:NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:CarrierSetupInput(origin:input.origin,spoolID:input.spool.id)))
        case .pack:NativePackSetup(model:model,input:PackSetupInput(origin:input.origin,spoolID:input.spool.id))
        case .activeTag(let url):DetailNFCWriter(model:model,nfc:nfc,origin:input.origin,url:url)
        case .activeQR(let url):DetailQRReprint(model:model,origin:input.origin,url:url)
        }
    }

}


struct DetailQRReprint:View {
    @ObservedObject var model:Lager
    @Environment(\.dismiss) private var dismiss
    let origin:String
    let url:URL
    var body:some View {
        NavigationStack {
            Form {
                Section("Gleiche permanente HC-ID"){
                    if origin==model.origin && model.canWriteNFC(url){NativeQRLabel(url:url)}
                    else{Text("Serverstand nicht mehr frisch. Bitte synchronisieren.").font(.caption)}
                    Text("Beschädigten alten QR-Sticker entfernen und den neuen an derselben Rolle anbringen. Es wird keine neue ID reserviert. Für A4-Nachdruck: Scannen → Etikettenbogen → vorhandene Etiketten.").font(.caption)
                }
            }.navigationTitle("QR-Sticker nachdrucken")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        }
    }
}

struct DetailNFCWriter:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    @Environment(\.dismiss) private var dismiss
    let origin:String
    let url:URL
    @State private var confirmed=false
    var body:some View {
        NavigationStack {
            Form {
                Section("Permanenter HC-QR & NFC"){
                    if origin==model.origin && model.canWriteNFC(url){NativeQRLabel(url:url)}
                    Text(url.absoluteString).font(.caption).textSelection(.enabled)
                    Toggle("Alter beschädigter Sticker entfernt oder derselbe eigene Sticker. Kein Bambu-Originaltag.",isOn:$confirmed)
                    Button("Permanente NFC-URL schreiben"){
                        if confirmed && origin==model.origin && model.canWriteNFC(url){confirmed=false;nfc.write(url)}
                        else{model.nfcRequiresRefresh()}
                    }.buttonStyle(.borderless).disabled(!confirmed || origin != model.origin || !model.canWriteNFC(url) || !NFCController.available)
                    Button("Eigenen exakt passenden Tag erneut beschreiben"){
                        if confirmed && origin==model.origin && model.canWriteNFC(url){confirmed=false;nfc.write(url,rewriteOwnMatching:true)}
                        else{model.nfcRequiresRefresh()}
                    }.buttonStyle(.borderless).disabled(!confirmed || origin != model.origin || !model.canWriteNFC(url) || !NFCController.available)
                    Text("Die HC-ID bleibt gleich. Ersetzten Sticker entfernen, damit nicht zwei Tags dieselbe Rolle markieren. Nur den eigenen leeren oder exakt passenden Sticker prüfen.").font(.caption)
                    Text(nfc.status).font(.caption)
                    if nfc.verifiedWriteURL==url{Text("Exakt zurückgelesen.").foregroundStyle(.green).font(.caption)}
                }
            }.navigationTitle("NFC beschreiben")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}}}
        }.onAppear{nfc.cancel()}.onDisappear{nfc.cancel()}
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
                pendingPoolScan=PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:selectedID);status="Freier HC-QR erkannt. Jetzt bekannte Rolle zuordnen.";return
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
            }.searchable(text:$search).navigationTitle("NFC & Etikett")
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
