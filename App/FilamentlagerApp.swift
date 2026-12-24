import SwiftUI
import PhotosUI
import Combine

@main struct FilamentlagerApp: App {
    var body: some Scene { WindowGroup { MainView() } }
}

@MainActor final class Lager: ObservableObject {
    @Published private(set) var serverNames:[String:String] = UserDefaults.standard.dictionary(forKey:"serverNames") as? [String:String] ?? [:]
    @Published var servers: [String] = UserDefaults.standard.stringArray(forKey: "servers") ?? []
    @Published var origin: String = UserDefaults.standard.string(forKey: "server") ?? ""
    @Published var stock: [Spool] = []
    @Published var slots: SlotState?
    @Published var carriers: CarrierState?
    @Published var scan: ScanValue?
    @Published var raw = ""
    @Published var status = "Noch nicht geladen"
    @Published var busy = false
    @Published var lastSync: Date?
    @Published var suggestions: [CatalogSuggestion] = []
    private var generation = UUID()

    @Published private(set) var offline=OfflineData()
    @Published private(set) var offlineError=""
    @Published private(set) var dataMutationBusy=false
    @Published private(set) var mobileStatus=""
    @Published private(set) var cachedAt:Date?
    private let disk=OfflineDisk(file:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("FilamentlagerOffline/v1.json"))
    private var storageReady=true
    private var foreground=true
    private var networkReachable:Bool?
    var freshPhysical:Bool {if let stamp=lastSync{return foreground && networkReachable != false && Date().timeIntervalSince(stamp)<=45};return false}
    var queuedEdits:[MobileQueuedEdit] {offline.queued(origin:origin)}
    var baseline:CachedMobileBaseline? {offline.baselines[origin]}
    init(){
        do {offline=try disk.load()} catch {storageReady=false;offlineError="Lokaler Speicher konnte nicht gelesen werden; keine Offlineänderungen werden gesendet."}
        restoreVisibleCache()
    }
    private func persist(_ candidate:OfflineData)->Bool {
        guard storageReady else{return false}
        do {try disk.save(candidate);offline=candidate;return true}
        catch{storageReady=false;offlineError="Lokaler Speicher nicht sicher beschreibbar. Keine neuen Vorgänge werden gesendet.";return false}
    }
    private func restoreVisibleCache(){
        if let snapshot=offline.snapshots[origin] {
            stock=snapshot.stock;slots=snapshot.slots;carriers=snapshot.carriers;cachedAt=snapshot.fetchedAt
            status="Gespeicherter Bestand · Verbindung wird geprüft"
        } else {stock=[];slots=nil;carriers=nil;cachedAt=nil}
        lastSync=nil
    }
    func setForeground(_ active:Bool){foreground=active;if !active{markStale()}}
    func setNetworkReachable(_ connected:Bool){networkReachable=connected;if !connected{markStale()}}
    func markStale(){lastSync=nil;if !origin.isEmpty{status="Gespeicherter Bestand – Verbindung erneut prüfen"}}
    func mobileRow(_ spoolID:Int)->MobileRow? {guard let base=baseline?.inventory,offline.snapshots[origin]?.serverID==base.serverID else{return nil};return base.rows.first(where:{$0.spoolID==spoolID})}
    func editInput(_ spool:Spool)->MobileEditorInput {
        MobileEditorInput(origin:origin,spool:spool,row:mobileRow(spool.id),baselineAt:baseline?.fetchedAt)
    }
    func queueEdit(_ input:MobileEditorInput,proposed:MobileFields) async -> Bool {
        guard storageReady,!dataMutationBusy,!mutationBusy,input.origin==origin,let row=input.row else{return false}
        var next=offline
        guard next.enqueue(origin:origin,row:row,proposed:proposed) else{mobileStatus="Änderung nicht eindeutig oder Vorgang bereits offen. Aktuellen Stand prüfen.";return false}
        guard persist(next) else{return false}
        mobileStatus="Änderung sicher vorgemerkt. Sie wird mit exakt derselben Vorgangs-ID abgeglichen."
        if !busy {Task{await refresh()}}
        return true
    }
    func discardEdit(_ job:MobileQueuedEdit) {
        guard !dataMutationBusy,job.origin==origin else{return}
        var next=offline
        if next.discardUnsentOrConflict(id:job.id,origin:origin) {if persist(next){mobileStatus="Vorgemerkte Änderung verworfen; keine Serveränderung."}}
    }
    func autoRefreshIfNeeded() async {
        guard foreground,networkReachable != false,!busy,!mutationBusy,!dataMutationBusy,endpoint != nil else{return}
        if !freshPhysical || queuedEdits.contains(where:{$0.status != .conflict}) {await refresh()}
    }
    private func replayEdits(ep:ServerEndpoint,serverID:String,g:UUID) async {
        guard foreground,networkReachable != false,storageReady,!mutationBusy,!dataMutationBusy,origin==ep.origin.absoluteString,generation==g else{return}
        let jobs=offline.replayable(origin:origin,serverID:serverID)
        guard !jobs.isEmpty else{return}
        dataMutationBusy=true
        defer{dataMutationBusy=false}
        let api=LANClient(ep)
        var changed=false
        for job in jobs {
            guard foreground,networkReachable != false,generation==g,origin==job.origin else{return}
            var before=offline
            guard before.markAttempt(id:job.id,origin:job.origin,serverID:serverID),persist(before) else{return}
            mobileStatus="Vorgemerkte Änderung \(job.operation.spoolID) wird mit Original-ID geprüft …"
            do{
                let receipt=try await api.mobileEdit(job.operation)
                guard foreground,networkReachable != false,generation==g,origin==job.origin else{return}
                var after=offline
                guard after.acceptReceipt(receipt,id:job.id,origin:job.origin),persist(after) else{
                    mobileStatus="Antwort uneindeutig – keine neue Änderung erzeugt.";break
                }
                changed=true
                mobileStatus=receipt.status=="APPLIED" ? "Änderung bestätigt – Bestandsdaten werden neu geladen.":"Konflikt: "+(receipt.reason ?? "Bitte aktuellen Stand prüfen.")
            }catch{
                mobileStatus="Änderung noch unbestätigt – erneuter Abgleich nutzt exakt dieselbe ID.";break
            }
        }
        if changed{let feedback=mobileStatus;await refresh(allowReplay:false);mobileStatus=feedback}
    }



    var onlineProductEdits:[PendingProductEdit] {(offline.productEdits ?? []).filter{$0.origin==origin}}
    var onlineCarrierEdits:[PendingCarrierEdit] {(offline.carrierEdits ?? []).filter{$0.origin==origin}}
    var verifiedServerID:String? {
        guard freshPhysical,let b=baseline,Date().timeIntervalSince(b.fetchedAt)<=45,offline.snapshots[origin]?.serverID==b.inventory.serverID else{return nil}
        return b.inventory.serverID
    }
    func loadProduct(_ id:Int,spoolID:Int) async ->ProductRow? {
        guard let sid=verifiedServerID,!busy,!mutationBusy,!dataMutationBusy,let ep=endpoint else{return nil}
        let g=generation
        do{
            let row=try await LANClient(ep).product(id)
            guard generation==g,origin==ep.origin.absoluteString,row.serverID==sid,row.affectedSpoolIDs.contains(spoolID) else{return nil}
            return row
        }catch{mobileStatus="Produktdaten nicht online verfügbar: "+error.localizedDescription;return nil}
    }
    func saveProduct(row:ProductRow,spoolID:Int,proposed:[String:ProductValue],confirmed:Bool) async {
        guard storageReady,let sid=verifiedServerID,sid==row.serverID,row.affectedSpoolIDs.contains(spoolID),!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,!queuedEdits.contains(where:{row.affectedSpoolIDs.contains($0.operation.spoolID)}),
              !(offline.productEdits ?? []).contains(where:{$0.operation.serverID==sid && $0.operation.productID==row.productID}),
              let op=ProductEditOperation.make(row:row,proposed:proposed,confirmed:confirmed) else{mobileStatus="Produktzuordnung nicht aktuell oder nicht eindeutig.";return}
        let job=PendingProductEdit(origin:origin,operation:op,status:.uncertain,message:"Noch nicht bestätigt; dieselbe ID bleibt gespeichert.")
        var next=offline;next.productEdits=(next.productEdits ?? [])+[job]
        guard persist(next) else{return}
        await submitProduct(job)
    }
    func retryProduct(_ job:PendingProductEdit) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return}
        await submitProduct(job)
    }
    private func submitProduct(_ job:PendingProductEdit) async {
        guard foreground,job.origin==origin,verifiedServerID==job.operation.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mobileStatus="Produktvorgang bleibt offen. Erst denselben Server online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do {
            let receipt=try await LANClient(ep).editProduct(job.operation)
            guard generation==g else{return}
            var next=offline
            var jobs=next.productEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.origin==job.origin}) else{return}
            if receipt.matches(job.operation) {
                jobs.remove(at:idx);next.productEdits=jobs
                if persist(next){await refresh(allowReplay:false);mobileStatus="Gemeinsame Produktdaten bestätigt für \(job.operation.expectedAffectedCount) Rollen."}
            } else if receipt.operationID==job.id,receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hat Produktänderung abgelehnt."
                next.productEdits=jobs;_ = persist(next)
                mobileStatus="Produktkonflikt. Erneut online prüfen."
            } else {mobileStatus="Produktantwort uneindeutig – keine neue ID."}
        }catch{mobileStatus="Produktantwort ungeklärt – nur Originalvorgang erneut prüfen."}
    }
    func discardProductConflict(_ job:PendingProductEdit) {
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.productEdits=(next.productEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    func canStartCarrier(spoolID:Int)->Bool {
        guard verifiedServerID != nil,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,
              !queuedEdits.contains(where:{$0.operation.spoolID==spoolID}),let state=carriers else{return false}
        if let carrier=state.carriers.first(where:{$0.currentFillID==spoolID}),!carrier.active,let ep=endpoint {
            return state.pilotURL(endpoint:ep,carrier:carrier) != nil
        }
        guard let row=state.rows?.first(where:{$0.id==spoolID}) else{return false}
        return state.canIssue(row)
    }
    func pilotURL(_ carrier:Carrier)->URL? {
        guard verifiedServerID != nil,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,!queuedEdits.contains(where:{$0.operation.spoolID==carrier.currentFillID}),let ep=endpoint else{return nil}
        return carriers?.pilotURL(endpoint:ep,carrier:carrier)
    }
    func issueCarrier(spoolID:Int,confirmed:Bool) async {
        guard let sid=verifiedServerID,storageReady,canStartCarrier(spoolID:spoolID),let state=carriers,let row=state.rows?.first(where:{$0.id==spoolID}),
              let op=CarrierOperation.makeIssue(state:state,row:row,confirmed:confirmed) else{mutationStatus="Träger-Pilot nicht freigegeben oder Füllung nicht eindeutig.";return}
        let job=PendingCarrierEdit(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.carrierEdits=(data.carrierEdits ?? [])+[job]
        guard persist(data) else{return}
        await submitCarrier(job)
    }
    func activateCarrier(_ carrier:Carrier,verified:URL?,confirmed:Bool) async {
        guard let sid=verifiedServerID,storageReady,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,verified != nil,pilotURL(carrier)==verified,let state=carriers,let ep=endpoint,
              let op=CarrierOperation.makeActivate(state:state,carrier:carrier,endpoint:ep,verified:verified,confirmed:confirmed) else{mutationStatus="Träger, Etikett und aktueller Serverstand nicht eindeutig.";return}
        let job=PendingCarrierEdit(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.carrierEdits=(data.carrierEdits ?? [])+[job]
        guard persist(data) else{return}
        await submitCarrier(job)
    }
    func retryCarrier(_ job:PendingCarrierEdit) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return}
        await submitCarrier(job)
    }
    private func submitCarrier(_ job:PendingCarrierEdit) async {
        guard foreground,job.origin==origin,verifiedServerID==job.serverID,let ep=endpoint,!dataMutationBusy,!mutationBusy else{mutationStatus="Trägervorgang bleibt offen. Denselben Server zuerst aktuell online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do {
            let receipt=try await LANClient(ep).editCarrier(job.operation)
            guard generation==g else{return}
            var next=offline;var jobs=next.carrierEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.origin==origin}) else{return}
            if receipt.status=="HOLD" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hält den Carrier-Pilot."
                next.carrierEdits=jobs;_ = persist(next);mutationStatus=jobs[idx].message ?? "Vorgang gehalten"
            }else if receipt.matches(job.operation,endpoint:ep) {
                await refresh(allowReplay:false)
                guard let state=carriers,lastSync != nil,receipt.readback(state,endpoint:ep) else{mutationStatus="Trägerantwort bestätigt, aber erneuter Readback ist nicht eindeutig. Original-ID bleibt offen.";return}
                // The refresh may have updated the persisted inventory; preserve it.
                var readback=offline
                readback.carrierEdits=(readback.carrierEdits ?? []).filter{$0.id != job.id}
                if persist(readback){mutationStatus=job.operation.action == .issue ? "HC-Träger ausgegeben. Eigenen NFC-Aufkleber beschreiben, anbringen und erneut lesen.": "Träger aktiviert und zentral zurückgelesen."}
            }else{mutationStatus="Carrier-Antwort uneindeutig – keine neue ID."}
        }catch{mutationStatus="Carrier-Antwort ungeklärt – nur denselben Vorgang online erneut prüfen."}
    }
    func discardCarrierConflict(_ job:PendingCarrierEdit){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.carrierEdits=(next.carrierEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }

    @Published private(set) var mutationBusy=false
    @Published private(set) var pendingByOrigin:[String:PendingSlot] = {
        guard let data=UserDefaults.standard.data(forKey:"pendingCentralSlots"),
              let values=try? JSONDecoder().decode([String:PendingSlot].self,from:data) else{return [:]}
        return values
    }()
    @Published private(set) var mutationStatus=""
    var pending:PendingSlot? {pendingByOrigin[origin]}
    private func persistPending(_ value:PendingSlot?,host:String) {
        pendingByOrigin[host]=value
        if let data=try? JSONEncoder().encode(pendingByOrigin){UserDefaults.standard.set(data,forKey:"pendingCentralSlots")}
    }
    func openEditor(_ slot:Slot)->SlotEditorInput? {
        guard !busy,!mutationBusy,!dataMutationBusy,pending==nil,freshPhysical,let st=slots,st.canSave,
              let token=st.snapshotToken,slot.printerID==1,slot.protected==false else{return nil}
        guard slot.spoolID==nil || slot.status=="LOCAL_CONFIRMED" else{return nil}
        return SlotEditorInput(slot:slot,origin:origin,revision:st.revision,snapshotToken:token)
    }
    func saveSlot(input:SlotEditorInput,spoolID:Int,confirmed:Bool) async {
        guard confirmed,!busy,!mutationBusy,!dataMutationBusy,pending==nil,input.origin==origin,freshPhysical,
              let state=slots,state.revision==input.revision,state.snapshotToken==input.snapshotToken,
              let row=state.rows?.first(where:{$0.id==spoolID}),
              let op=SlotOperation.make(state:state,reference:row.reference,spoolID:spoolID,slot:input.slot.slot,action:input.slot.spoolID==nil ? .assign:.release) else{
            mutationStatus="Zuordnung nicht mehr eindeutig. Aktualisieren und erneut prüfen.";return
        }
        let job=PendingSlot(origin:origin,spoolID:spoolID,operation:op)
        persistPending(job,host:origin)
        await submitPending(job)
    }
    func retryPending() async {
        guard !busy,!mutationBusy,!dataMutationBusy,freshPhysical,let job=pending,job.origin==origin else{return}
        await submitPending(job)
    }
    private func submitPending(_ job:PendingSlot) async {
        guard !mutationBusy,!dataMutationBusy,job.origin==origin,let ep=endpoint,ep.origin.absoluteString==job.origin else{return}
        let g=generation
        mutationBusy=true;mutationStatus="Zentrale Zuordnung wird gespeichert …"
        do {
            let receipt=try await LANClient(ep).saveCentral(job.operation)
            guard generation==g else{return}
            if receipt.status=="HOLD" {
                persistPending(nil,host:job.origin)
                await refresh()
                mutationStatus="Nicht gespeichert: "+(receipt.reason ?? "Server hat die Zuordnung abgelehnt.")
            } else if receipt.matches(job.operation,expectedSpool:job.spoolID) {
                await refresh()
                if let state=slots,lastSync != nil,job.operation.readback(state,expectedSpool:job.spoolID) {
                    persistPending(nil,host:job.origin)
                    mutationStatus="Zentral gespeichert und geprüft. "+state.writerDisplay.text+" · Druckerlaufzeit ungeprüft · Verbrauch AUS."
                } else {
                    mutationStatus="Server hat den Vorgang bestätigt, aber der aktuelle Bestand ist nicht eindeutig. Bitte denselben Vorgang nach Aktualisierung prüfen."
                }
            } else {
                await refresh()
                mutationStatus="Unklare Serverantwort. Bestand prüfen; keine neue Zuordnung senden."
            }
        } catch {
            await refresh()
            mutationStatus="Antwort unklar: "+error.localizedDescription+". Bestand prüfen; Wiederholung verwendet exakt dieselbe Vorgangs-ID."
        }
        if generation==g {mutationBusy=false}
    }

    var endpoint: ServerEndpoint? { ServerEndpoint(origin) }
    func select(_ server: String) {
        guard !mutationBusy,!dataMutationBusy,servers.contains(server), ServerEndpoint(server) != nil else { return }
        mutationStatus=""
        generation = UUID(); origin = server; UserDefaults.standard.set(server, forKey:"server")
        scan=nil;raw="";suggestions=[];busy=false;mobileStatus="";status="Server gewechselt";restoreVisibleCache()
    }
    func add(_ s: String) -> Bool {
        guard !mutationBusy,!dataMutationBusy,let ep = ServerEndpoint(s) else { status = "Nur eine HTTPS-Serveradresse ohne Pfad oder Zugangsdaten eingeben."; return false }
        let v = ep.origin.absoluteString
        if !servers.contains(v) { servers.append(v); UserDefaults.standard.set(servers, forKey:"servers") }
        select(v); return true
    }
    func importPairing(_ profile:ServerPairing)->Bool {
        guard !mutationBusy,!dataMutationBusy,add(profile.origin) else{return false}
        serverNames[profile.origin]=profile.name; UserDefaults.standard.set(serverNames,forKey:"serverNames")
        return true
    }
    func remove(_ v: String) {
        guard !mutationBusy,!dataMutationBusy,pendingByOrigin[v]==nil,offline.queued(origin:v).isEmpty,!(offline.productEdits ?? []).contains(where:{$0.origin==v}),!(offline.carrierEdits ?? []).contains(where:{$0.origin==v}) else{mutationStatus="Offenen Vorgang zuerst auflösen.";return}
        var next=offline;next.snapshots.removeValue(forKey:v);next.baselines.removeValue(forKey:v)
        guard persist(next) else{mutationStatus="Lokalen Servercache nicht sicher entfernbar.";return}
        servers.removeAll{$0 == v}; UserDefaults.standard.set(servers, forKey:"servers"); serverNames.removeValue(forKey:v); UserDefaults.standard.set(serverNames,forKey:"serverNames")
        if origin == v { if let first = servers.first { select(first) } else { generation = UUID(); origin = ""; UserDefaults.standard.set("",forKey:"server"); stock=[]; slots=nil; carriers=nil; scan=nil; raw=""; suggestions=[]; lastSync=nil; busy=false; cachedAt=nil;status="Kein Server eingerichtet" } }
    }
    func refresh(allowReplay:Bool=true) async {
        guard !busy,(!dataMutationBusy || !allowReplay),let ep=endpoint else{return}
        let g=generation;let host=origin;busy=true;status="Daten werden gelesen …";lastSync=nil
        let api=LANClient(ep)
        var readOK=false
        var mobile:MobileInventory?
        do {
            async let spools=api.stock()
            async let slotState=api.slots()
            async let carrierState=api.carriers()
            let (newStock,newSlots,newCarriers)=try await (spools,slotState,carrierState)
            guard generation==g else{return}
            stock=newStock.filter{$0.archived != true};slots=newSlots;carriers=newCarriers
            cachedAt=Date();readOK=true
            if let date=cachedAt {
                var next=offline
                next.snapshots[host]=CachedInventory(stock:stock,slots:newSlots,carriers:newCarriers,fetchedAt:date)
                _=persist(next)
            }
        } catch {
            guard generation==g else{return}
            restoreVisibleCache()
            status=cachedAt == nil ? "Server nicht erreichbar – noch kein lokaler Bestand":"Offline · letzter gespeicherter Bestand"
        }
        if readOK {
            do {
                let fresh=try await api.mobileState()
                guard generation==g else{return}
                var next=offline
                next.holdChangedServer(origin:host,serverID:fresh.serverID)
                next.baselines[host]=CachedMobileBaseline(inventory:fresh,fetchedAt:Date())
                if let old=next.snapshots[host]{next.snapshots[host]=CachedInventory(stock:old.stock,slots:old.slots,carriers:old.carriers,fetchedAt:old.fetchedAt,serverID:fresh.serverID)}
                if persist(next){mobile=fresh;mobileStatus="Mobile Bearbeitung verbunden"}
            } catch {
                guard generation==g else{return}
                mobileStatus="Mobile Bearbeitung derzeit nicht verbunden – vorgemerkte Änderungen bleiben erhalten."
            }
        }
        guard generation==g else{return}
        busy=false
        if readOK {lastSync=(foreground && networkReachable != false) ? Date():nil;status="Bestand synchronisiert"}
        if allowReplay,let mobile=mobile,readOK,storageReady,!mutationBusy {
            await replayEdits(ep:ep,serverID:mobile.serverID,g:g)
        }
    }

    func accept(_ s:String) {
        raw=s; scan=endpoint?.classify(s)
    }
    func catalog(_ facts:LabelFacts) async {
        guard let ep=endpoint else{return}; let g=generation
        suggestions=[]
        do { let result=try await LANClient(ep).catalog(facts); guard generation == g else{return}; suggestions=result; status=result.isEmpty ? "Kein exakter Katalogtreffer" : "\(result.count) Katalogvorschläge – bitte prüfen" }
        catch { guard generation == g else{return}; status=error.localizedDescription }
    }
    func canWriteNFC(_ url:URL)->Bool {carriers?.carriers.contains(where:{ownNFC($0)==url}) == true}
    func nfcRequiresRefresh(){mutationStatus="NFC-Schreibschutz: Träger zuerst aktuell online bestätigen."}
    func ownNFC(_ c:Carrier) -> URL? {
        guard let ep=endpoint else{return nil}
        return CarrierNFCPolicy.verifiedURL(endpoint:ep,carrier:c,fresh:freshPhysical,busy:busy || mutationBusy || dataMutationBusy)
    }
}

struct PendingSlot:Codable {
    let origin:String
    let spoolID:Int
    let operation:SlotOperation
}
struct SlotEditorInput:Identifiable {
    let id=UUID()
    let slot:Slot
    let origin:String
    let revision:Int
    let snapshotToken:String
}

struct MainView: View {
    @StateObject private var model = Lager()
    @StateObject private var nfc = NFCController()
    @StateObject private var connectivity=ConnectivityObserver()
    @Environment(\.scenePhase) private var scenePhase
    @State private var mobileEditor:MobileEditorInput?
    @State private var carrierSetup:CarrierSetupInput?
    @State private var productRetry:PendingProductEdit?
    @State private var carrierRetry:PendingCarrierEdit?
    @State private var confirmOnlineRetry=false
    @State private var discardJob:MobileQueuedEdit?
    @State private var confirmDiscard=false
    private let syncClock=Timer.publish(every:30,on:.main,in:.common).autoconnect()
    @State private var camera=false
    @State private var pairingSheet:ServerPairing?
    @State private var pendingPairing:ServerPairing?
    @State private var pairingError=""
    @State private var manualPairing=""
    @State private var slotEditor:SlotEditorInput?
    @State private var confirmRetry=false
    @State private var selectedTab=0
    @State private var newServer=""
    @State private var query=""
    @State private var manual=""
    @State private var pendingURL:URL?
    @State private var confirmWrite=false
    @State private var photo:PhotosPickerItem?
    @State private var facts=LabelFacts()
    @State private var labelText=""
    @State private var ocrStatus=""
    var body: some View {
        onlineRetryDialog
    }
    private var onlineRetryDialog:some View {
        dialogView.confirmationDialog("Originalen Online-Vorgang erneut prüfen?",isPresented:$confirmOnlineRetry,titleVisibility:.visible){
            Button("Gleichen Vorgang senden"){
                let prod=productRetry;let car=carrierRetry;productRetry=nil;carrierRetry=nil
                if let prod=prod{Task{await model.retryProduct(prod)}}
                if let car=car{Task{await model.retryCarrier(car)}}
            }
            Button("Abbrechen",role:.cancel){productRetry=nil;carrierRetry=nil}
        }message:{Text("Nur bestätigen, wenn die ursprüngliche Produktänderung bzw. der physische Zustand weiterhin zutrifft. Exakt dieselbe Vorgangs-ID; kein neuer Vorgang.")}
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            inventoryTab.tabItem { Label("Bestand", systemImage: "shippingbox") }.tag(0)
            scanTab.tabItem { Label("Scannen", systemImage: "barcode.viewfinder") }.tag(1)
            printerTab.tabItem { Label("Drucker", systemImage: "printer") }.tag(2)
            serverTab.tabItem { Label("Server", systemImage: "server.rack") }.tag(3)
        }
    }

    private var sheetView: some View {
        tabs
            .sheet(isPresented: $camera, onDismiss: cameraDismissed) {
                CodeScanner { code in
                    handleScanned(code, deferPairing: true, configOnly: selectedTab == 3)
                    camera = false
                }
            }
            .sheet(item: $pairingSheet) { profile in pairingView(profile) }
    }
    private var editorSheetView:some View {
        sheetView
            .sheet(item: $slotEditor) { input in NativeSlotEditor(model: model, input: input) }
            .sheet(item:$mobileEditor){input in NativeMobileEditor(model:model,input:input)}
            .sheet(item:$carrierSetup){input in NativeCarrierSetup(model:model,nfc:nfc,input:input)}
    }

    private var basicObservedView: some View {
        editorSheetView
            .task {
                if model.endpoint == nil { selectedTab = 3 }
                await model.refresh()
            }
            .onReceive(nfc.$result.compactMap { $0 }) { value in
                if carrierSetup == nil { selectedTab = 1; handleScanned(value) }
            }
            .onChange(of: photo, perform: photoChanged)
    }

    private var observedView:some View {
        basicObservedView
            .onChange(of:scenePhase){phase in
                model.setForeground(phase == .active)
                if phase == .active {Task{await model.autoRefreshIfNeeded()}}
                else if phase == .background {model.markStale();nfc.cancel()}
            }
            .onChange(of:connectivity.reachable){connected in
                model.setNetworkReachable(connected)
                if connected && scenePhase == .active{Task{await model.autoRefreshIfNeeded()}}
                if !connected{model.markStale();nfc.cancel()}
            }
            .onReceive(syncClock){_ in if scenePhase == .active{Task{await model.autoRefreshIfNeeded()}}}
    }

    private var dialogView: some View {
        observedView
            .confirmationDialog("Vorgemerkte Änderung verwerfen?",isPresented:$confirmDiscard,titleVisibility:.visible){
                Button("Änderung verwerfen",role:.destructive){if let job=discardJob{model.discardEdit(job)};discardJob=nil}
                Button("Abbrechen",role:.cancel){discardJob=nil}
            }message:{Text("Es wird keine neue Änderung an den Server geschickt. Bei einem Konflikt kannst du danach den aktuellen Stand erneut bearbeiten.")}
            .confirmationDialog("Denselben Vorgang erneut prüfen?", isPresented: $confirmRetry, titleVisibility: .visible) {
                Button("Originalen Vorgang senden") { Task { await model.retryPending() } }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Nur wenn der physische Zustand weiterhin bestätigt ist. Die bisherige Vorgangs-ID und exakt dieselben Daten werden erneut gesendet. Kein neuer Vorgang.")
            }
            .confirmationDialog("Eigenen leeren NFC-Aufkleber beschreiben?", isPresented: $confirmWrite, titleVisibility: .visible) {
                Button("Eigenen Aufkleber beschreiben", action: writeConfirmedNFC)
                Button("Abbrechen", role: .cancel) { pendingURL = nil }
            } message: {
                Text("Nur eigene leere Aufkleber, keine Bambu-Originaltags. Diese Träger-ID bleibt bestehen, auch wenn das Filament gewechselt wird.")
            }
    }

    private var filteredStock: [Spool] {
        model.stock.filter { spool in
            let searchText = spool.hl + " " + spool.title + " " + (spool.filament?.material ?? "")
            return query.isEmpty || searchText.localizedCaseInsensitiveContains(query)
        }
    }

    private var inventoryTab: some View {
        NavigationStack {
            List {
                inventorySummary
                if !model.queuedEdits.isEmpty{pendingDataSection}
                if !model.onlineProductEdits.isEmpty || !model.onlineCarrierEdits.isEmpty {pendingOnlineSection}
                Section("Filamente (\(model.stock.count))") {
                    ForEach(filteredStock) { spool in spoolRow(spool) }
                }
            }
            .searchable(text: $query)
            .refreshable { await model.refresh() }
            .navigationTitle("Bestand")
        }
    }

    private var inventorySummary: some View {
        Section {
            Text(model.origin.isEmpty ? "Kein Server ausgewählt" : model.origin).font(.caption)
            Text(model.status)
            if let date = model.cachedAt { Text("Bestandsstand: "+date.formatted()).font(.caption) }
            if !model.freshPhysical && model.cachedAt != nil {Text("Offline / noch nicht bestätigt – physische Zuordnungen gesperrt").font(.caption).foregroundStyle(.orange)}
            if !model.mobileStatus.isEmpty {Text(model.mobileStatus).font(.caption)}
            if !model.offlineError.isEmpty {Text(model.offlineError).font(.caption).foregroundStyle(.red)}
            Text("Offene Datenänderungen: \(model.queuedEdits.count)").font(.caption)
            if !model.onlineProductEdits.isEmpty || !model.onlineCarrierEdits.isEmpty {Text("Offene Online-Vorgänge: \(model.onlineProductEdits.count + model.onlineCarrierEdits.count)").font(.caption)}
            Button("Jetzt synchronisieren") { Task { await model.refresh() } }
                .disabled(model.busy || model.endpoint == nil)
        }
    }

    private var pendingDataSection:some View {
        Section("Vorgemerkte Datenänderungen (\(model.queuedEdits.count))"){
            ForEach(model.queuedEdits){job in pendingEditRow(job)}
            Button("Jetzt abgleichen"){Task{await model.refresh()}}.disabled(model.busy || model.dataMutationBusy || model.mutationBusy)
        }
    }
    private func pendingFieldText(_ field: String, _ change: MobileFieldChange) -> Text {
        let oldValue: String = change.expected ?? "-"
        let newValue: String = change.value ?? "-"
        return Text("\(field): \(oldValue) → \(newValue)")
    }
    private func pendingEditRow(_ job:MobileQueuedEdit)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Spule #\(job.operation.spoolID)").font(.headline)
            Text(job.status == .conflict ? "Konflikt – nicht erneut automatisch senden" : job.status == .uncertain ? "Antwort ungeklärt – Original-ID bleibt erhalten" : "Vorgemerkt")
                .font(.caption).foregroundStyle(job.status == .conflict ? Color.orange:Color.secondary)
            if let message=job.message{Text(message).font(.caption)}
            ForEach(job.operation.changes.keys.sorted(),id:\.self){field in
                if let change=job.operation.changes[field]{
                    pendingFieldText(field, change).font(.caption)
                }
            }
            if job.status != .uncertain{
                Button("Änderung verwerfen",role:.destructive){discardJob=job;confirmDiscard=true}
                    .disabled(model.dataMutationBusy)
            }
        }
    }

    private var pendingOnlineSection:some View {
        Section("Offene Online-Vorgänge · keine automatische Wiederholung"){
            ForEach(model.onlineProductEdits){job in
                VStack(alignment:.leading,spacing:4){
                    Text("Produkt #\(job.operation.productID) · \(job.operation.expectedAffectedCount) Rollen").font(.headline)
                    Text(job.message ?? "Originalvorgang offen").font(.caption)
                    if job.status == .uncertain{Button("Originalen Produktvorgang prüfen"){productRetry=job;confirmOnlineRetry=true}.disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy)}
                    else{Button("Konflikt verwerfen",role:.destructive){model.discardProductConflict(job)}.disabled(model.dataMutationBusy)}
                }
            }
            ForEach(model.onlineCarrierEdits){job in
                VStack(alignment:.leading,spacing:4){
                    Text("HC-Träger Spule #\(job.operation.fillID) · "+(job.operation.action == .issue ? "Ausgabe":"Aktivierung")).font(.headline)
                    Text(job.message ?? "Originalvorgang offen").font(.caption)
                    if job.status == .uncertain{Button("Originalen Trägervorgang prüfen"){carrierRetry=job;confirmOnlineRetry=true}.disabled(model.verifiedServerID != job.serverID || model.dataMutationBusy)}
                    else{Button("Konflikt verwerfen",role:.destructive){model.discardCarrierConflict(job)}.disabled(model.dataMutationBusy)}
                }
            }
        }
    }

    private var scanTab: some View {
        NavigationStack {
            List {
                scannerSection
                if let scan = model.scan {
                    Section("Scanergebnis") {
                        Text(model.raw).font(.caption)
                        result(scan)
                    }
                }
                photoSection
            }
            .navigationTitle("Scannen")
        }
    }

    private var scannerSection: some View {
        Section("Lesen") {
            Button("NFC-Tag lesen") { nfc.read() }.disabled(!NFCController.available)
            Button("Barcode / QR scannen") { camera = true }
            TextField("HL-ID, Artikelcode oder Einrichtungs-QR-Text", text: $manual)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Code prüfen") { handleScanned(manual) }
            Text(nfc.status).font(.caption)
            pairingErrorView
        }
    }

    @ViewBuilder private var pairingErrorView: some View {
        if !pairingError.isEmpty {
            Text(pairingError).font(.caption).foregroundStyle(.red)
        }
    }

    private var photoSection: some View {
        Section("Etikett vom Foto") {
            PhotosPicker("Foto auswählen", selection: $photo, matching: .images)
            if !ocrStatus.isEmpty { Text(ocrStatus).font(.caption) }
            if !labelText.isEmpty { ocrFields }
            Text("Neue Artikel und Nachfüllpackungen: erweiterte Verwaltung unter Server.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var ocrFields: some View {
        TextEditor(text: $labelText).frame(minHeight: 120)
        Button("Text erneut auswerten") {
            facts = LabelFacts.parse(labelText)
            model.suggestions = []
        }
        factFields
        Button("Exakte Katalogvorschläge suchen") { Task { await model.catalog(facts) } }
            .disabled(facts.catalogKey == nil || model.endpoint == nil)
        Text(model.status).font(.caption)
        ForEach(model.suggestions) { item in suggestionRow(item) }
    }

    private func suggestionRow(_ item: CatalogSuggestion) -> some View {
        let density = item.row.density.map { String($0) } ?? "unbekannt"
        let form = item.row.isRefill == true ? "Refill" : "Kaufform prüfen"
        return VStack(alignment: .leading) {
            Text(item.maker + " · " + (item.row.name ?? ""))
            Text("Dichte: " + density + " · " + form).font(.caption)
        }
    }

    private var printerTab: some View {
        NavigationStack {
            List {
                printerSection
                carrierSection
                refillSection
            }
            .navigationTitle("Drucker & Träger")
            .refreshable { await model.refresh() }
        }
    }

    private var printerSection: some View {
        Section("Druckerplätze") {
            if !model.mutationStatus.isEmpty { Text(model.mutationStatus).font(.caption) }
            if let pending = model.pending { pendingOperationRows(pending) }
            if let state = model.slots {
                Text(state.writerDisplay.text).font(.caption)
                Text("Druckerlaufzeit ungeprüft · Verbrauch: " + (state.usageSync ?? "?")).font(.caption)
                ForEach(state.slots) { slot in printerSlotRow(slot) }
            } else {
                Text("Keine bestätigten Daten")
            }

        }
    }

    @ViewBuilder private func pendingOperationRows(_ pending: PendingSlot) -> some View {
        Text("Offener Vorgang: " + pending.operation.spoolRef + " · " + pending.operation.slot).font(.caption)
        Button("Bestand neu ablesen") { Task { await model.refresh() } }
            .disabled(model.busy || model.mutationBusy)
        Button("Denselben Vorgang prüfen / wiederholen") { confirmRetry = true }
            .disabled(model.busy || model.mutationBusy || model.lastSync == nil)
    }

    private func printerSlotRow(_ slot: Slot) -> some View {
        VStack(alignment: .leading) {
            Text(slot.display)
            Text(slot.status ?? "Unbekannt").font(.caption)
            if let id = slot.spoolID {
                if let spool=model.stock.first(where:{$0.id==id}) {
                    Text(spool.title)
                    MaterialColorSwatches(colors:spool.filament?.colors ?? [])
                } else {Text("#\(id)");MaterialColorSwatches(colors:[])}
                if let projection=slot.nativeDBProjectionStatus ?? model.slots?.rows?.first(where:{$0.id==id})?.nativeDBProjectionStatus {
                    if projection=="VERIFIED"{Text("Spoolman-Datenbank: Zuordnung verifiziert").font(.caption)}
                    else if projection=="ASSIGN_PENDING"{Text("Spoolman-Datenbank: Zuordnung ausstehend").font(.caption)}
                    else if projection=="RELEASE_PENDING"{Text("Spoolman-Datenbank: Freigabe ausstehend").font(.caption)}
                }
            }
            if slot.protected == true { Text("Original geschützt").font(.caption) }
            if let input = model.openEditor(slot) {
                Button(slot.spoolID == nil ? "Rolle zuordnen" : "Rolle entnommen - freigeben") {
                    slotEditor = input
                }
            }
        }
    }

    private var carrierSection: some View {
        Section("Wiederverwendbare Träger") {
            ForEach(model.carriers?.carriers ?? []) { carrier in carrierRow(carrier) }

        }
    }

    private var refillSection: some View {
        Section("Refill-Packungen · nur QR") {
            ForEach(model.carriers?.packs ?? []) { pack in refillRow(pack) }
        }
    }

    private func refillRow(_ pack: RefillPack) -> some View {
        VStack(alignment: .leading) {
            Text(pack.id)
            Text(pack.state).font(.caption)
            if let spool=model.stock.first(where:{$0.id==pack.fillID}) {
                MaterialColorSwatches(colors:spool.filament?.colors ?? [])
            }
            Text("Nachfüllung wird über die erweiterte Verwaltung zugeordnet.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var serverTab: some View {
        NavigationStack {
            Form {
                savedServersSection
                addServerSection
                advancedWebSection
                Section("Sicherheit") {
                    Text("Die App liest den ausgewählten Server und speichert bestätigte WonderMaker-Kopfzuordnungen zentral. Gemeinsame Produktdaten und der einzelne HC-Pilot werden online in der App eingerichtet. Neue Artikel und Nachfüllpackungen bleiben optional im Browser verfügbar. Nur vertrauenswürdige HTTPS-Zertifikate; Original-Tags bleiben geschützt.")
                }
            }
            .navigationTitle("Server")
        }
    }

    private var advancedWebSection:some View {
        Section {
            DisclosureGroup("Erweiterte Verwaltung im Browser") {
                Text("Optional, nur für Funktionen, die noch nicht nativ verfügbar sind. Die App synchronisiert den Bestand direkt.").font(.caption).foregroundStyle(.secondary)
                if let ep=model.endpoint {
                    Link("Neuen Artikel erfassen",destination:ep.url("/wiegung/scannen/"))
                    Link("Erweiterte Träger-/Refill-Verwaltung",destination:ep.url("/slots/carriers/"))
                    Link("Druckerplätze im Browser",destination:ep.url("/slots/"))
                } else {Text("Zuerst einen Server einrichten.").font(.caption)}
            }
        }
    }

    private var savedServersSection: some View {
        Section("Gespeicherte Server") {
            ForEach(model.servers, id: \.self) { server in savedServerRow(server) }
                .onDelete(perform: deleteServers)
                .disabled(model.mutationBusy || model.dataMutationBusy)
        }
    }

    private func savedServerRow(_ server: String) -> some View {
        Button {
            nfc.cancel()
            model.select(server)
            resetScan()
            Task { await model.refresh() }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(model.serverNames[server] ?? server)
                    if model.serverNames[server] != nil { Text(server).font(.caption) }
                }
                Spacer()
                if model.origin == server { Image(systemName: "checkmark") }
            }
        }
    }

    private var addServerSection: some View {
        Section("Server hinzufügen") {
            Button("Einrichtungs-QR vom Filament Manager scannen") {
                pairingError = ""
                camera = true
            }.disabled(model.mutationBusy || model.dataMutationBusy)
            TextField("Einrichtungs-QR-Text einfügen", text: $manualPairing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("QR-Text prüfen") { handleScanned(manualPairing, configOnly: true) }
                .disabled(model.mutationBusy || model.dataMutationBusy)
            pairingErrorView
            TextField("https://filament.example.lan", text: $newServer)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Speichern und testen", action: addManualServer)
            Text(model.status).font(.caption)
        }
    }

    private func pairingView(_ profile: ServerPairing) -> some View {
        NavigationStack {
            Form {
                Section("Serverprofil") {
                    Text(profile.name).font(.headline)
                    Text(profile.origin).textSelection(.enabled)
                    Text("Die Einrichtung speichert nur den Namen und die HTTPS-Adresse. Es werden keine Kennwörter oder Zugriffstoken importiert. Erst nach deiner Bestätigung werden die Bestands-, Druckerplatz- und Träger-APIs dieses Servers gelesen.").font(.caption)
                }
                Section {
                    Button("Server speichern und verbinden") { connectProfile(profile) }
                        .disabled(model.mutationBusy || model.dataMutationBusy)
                }
            }
            .navigationTitle("Server einrichten")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { pairingSheet = nil } } }
        }
    }

    private func cameraDismissed() {
        if let profile = pendingPairing {
            pendingPairing = nil
            pairingSheet = profile
        }
    }

    private func deleteServers(_ offsets: IndexSet) {
        let values = offsets.map { model.servers[$0] }
        nfc.cancel()
        for value in values { model.remove(value) }
        resetScan()
    }

    private func addManualServer() {
        nfc.cancel()
        if model.add(newServer) {
            resetScan()
            newServer = ""
            Task { await model.refresh() }
        }
    }

    private func connectProfile(_ profile: ServerPairing) {
        if model.importPairing(profile) {
            nfc.cancel()
            resetScan()
            manualPairing = ""
            pairingSheet = nil
            selectedTab = 0
            Task { await model.refresh() }
        }
    }

    private func writeConfirmedNFC() {
        if let url=pendingURL,model.canWriteNFC(url){nfc.write(url)}
        else{model.nfcRequiresRefresh()}
        pendingURL = nil
    }

    private func photoChanged(_ value: PhotosPickerItem?) {
        guard let value = value else { return }
        let host = model.origin
        Task {
            ocrStatus = "Foto wird lokal gelesen …"
            do {
                guard let data = try await value.loadTransferable(type: Data.self) else { return }
                let text = try await LabelOCR.read(data)
                guard model.origin == host, photo == value else { return }
                labelText = text
                facts = LabelFacts.parse(text)
                model.suggestions = []
                ocrStatus = "Erkannt - Angaben bitte prüfen"
            } catch {
                guard model.origin == host, photo == value else { return }
                ocrStatus = error.localizedDescription
            }
        }
    }

    private func handleScanned(_ raw:String,deferPairing:Bool=false,configOnly:Bool=false) {
        pairingError=""
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if let profile=ServerPairing.parse(value) {
            guard !model.mutationBusy else{pairingError="Laufenden Speichervorgang zuerst abschließen.";return}
            model.scan=nil;model.raw="";manual=""
            if deferPairing{pendingPairing=profile}else{pairingSheet=profile}
            return
        }
        if configOnly || value.hasPrefix("{") || value.hasPrefix("[") {
            model.scan=nil;model.raw="";manual="";manualPairing=""
            pairingError="Kein gültiger Filamentlager-Einrichtungscode (Version 1). Keine Verbindung hergestellt."
            return
        }
        model.accept(value)
    }
    private func resetScan(){ pairingError="";pendingPairing=nil;manual="";pendingURL=nil;confirmWrite=false;photo=nil;labelText="";facts=LabelFacts();ocrStatus="";query="" }
    private func spoolRow(_ s:Spool)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(s.title.isEmpty ? s.hl:s.title).font(.headline)
            Text(s.hl+" · "+(s.filament?.material ?? "Material unbekannt"))
            MaterialColorSwatches(colors:s.filament?.colors ?? [])
            Text((s.remainingWeight.map{String(format:"%.0f g",$0)} ?? "Menge unbekannt")+" · "+(s.location ?? "Ort unbekannt")).font(.caption)
            Button("Daten & Lagerort"){mobileEditor=model.editInput(s)}.font(.caption)
            if model.canStartCarrier(spoolID:s.id){Button("NFC-Träger einrichten"){carrierSetup=CarrierSetupInput(origin:model.origin,spoolID:s.id)}.font(.caption)}

        }
    }
    @ViewBuilder private func carrierRow(_ c:Carrier)->some View {
        VStack(alignment:.leading,spacing:6){Text(c.id).font(.headline);Text("Füllung #\(c.currentFillID) · Generation \(c.epoch)").font(.caption)
            if let spool=model.stock.first(where:{$0.id==c.currentFillID}) {
                Text(spool.title)
                MaterialColorSwatches(colors:spool.filament?.colors ?? [])
            } else {MaterialColorSwatches(colors:[])}
            if c.active {Button("Druckerplatz auswählen"){model.accept(c.id);selectedTab=2}}
            else if model.canStartCarrier(spoolID:c.currentFillID){Button("NFC-Träger fertig einrichten"){carrierSetup=CarrierSetupInput(origin:model.origin,spoolID:c.currentFillID)}}
            if let u=model.ownNFC(c){Button("Eigenen leeren NFC beschreiben"){pendingURL=u;confirmWrite=true}.disabled(!NFCController.available)}
        }
    }
    @ViewBuilder private func result(_ r:ScanValue)->some View {
        switch r {
        case .spool(let i): if let s=model.stock.first(where:{$0.id==i}){spoolRow(s);Button("Druckerplatz auswählen"){selectedTab=2}} else {Text("Spule nicht im geladenen Bestand")}
        case .carrier(let i): if let c=model.carriers?.carriers.first(where:{$0.id==i}){carrierRow(c)} else{Text("Träger nicht auf diesem Server bekannt")}
        case .pack(let i): if let p=model.carriers?.packs.first(where:{$0.id==i}){refillRow(p)}else{Text("Packung nicht auf diesem Server bekannt")}
        case .product(let code): let matches=model.stock.filter{$0.filament?.articleNumber==code};if matches.isEmpty{Text("Kein exakter Bestandstreffer. Foto des Produktetiketts auswählen.")}else{ForEach(matches){spoolRow($0)}}
        case .unrecognized:Text("Nicht erkannt oder fremder Server – kein Zugriff")
        }
    }
    @ViewBuilder private var factFields:some View {
        TextField("Material",text:Binding(get:{facts.material ?? ""},set:{facts.material=$0;model.suggestions=[]}))
        TextField("Name / Farbe",text:Binding(get:{facts.name ?? ""},set:{facts.name=$0;model.suggestions=[]}))
        TextField("Artikelcode",text:Binding(get:{facts.articleCode ?? ""},set:{facts.articleCode=$0}))
        Text("Durchmesser: "+(facts.diameter.map{String($0)+" mm"} ?? "offen"))
        Text("Nennfüllung: "+(facts.netGrams.map{String($0)+" g"} ?? "offen"))
        if let min=facts.nozzleMin,let max=facts.nozzleMax {Text("Düse: \(min)–\(max) °C")}
        if let min=facts.bedMin,let max=facts.bedMax {Text("Bett: \(min)–\(max) °C")}
    }
}

struct NativeSlotEditor:View {
    @ObservedObject var model:Lager
    let input:SlotEditorInput
    @Environment(\.dismiss) private var dismiss
    @State private var choice:Int?
    @State private var confirmed=false
    @State private var search=""
    var release:Bool {input.slot.spoolID != nil}
    var choices:[SlotRow] {
        let rows=model.slots?.rows ?? []
        if release{return rows.filter{$0.id==input.slot.spoolID && $0.eligible}}
        return rows.filter{$0.assignable}
    }
    func title(_ row:SlotRow)->String {
        let name=model.stock.first(where:{$0.id==row.id})?.title ?? ""
        return row.reference+" · "+name
    }
    var body:some View {
        NavigationStack { Form {
            Section(input.slot.display) {
                Text(release ? "Rolle entnommen?":"Welche Rolle ist jetzt eingelegt?")
                if !release {TextField("Nach Rolle, Material oder ID suchen",text:$search)}
                ForEach(choices.filter{search.isEmpty || title($0).localizedCaseInsensitiveContains(search) || $0.hlID.localizedCaseInsensitiveContains(search)}) { row in
                    Button {choice=row.id;confirmed=false} label:{HStack{Text(title(row));Spacer();if choice==row.id{Image(systemName:"checkmark")}}}
                }
            }
            if let sid=choice,let row=choices.first(where:{$0.id==sid}) {
                Section("Physische Bestätigung") {
                    Text(title(row))
                    Toggle(release ? "Genau diese Rolle wurde aus dem Kopf entnommen":"Genau diese Rolle liegt physisch in diesem Kopf",isOn:$confirmed)
                    Button(release ? "Freigabe speichern":"Zuordnung speichern") {Task{await model.saveSlot(input:input,spoolID:sid,confirmed:confirmed);dismiss()}}.disabled(!confirmed || model.mutationBusy || model.busy)
                    Text("Speichert nur zentral im Filamentlager. Keine Druckerbefehle und keine Verbrauchsbuchung.").font(.caption)
                }
            }
        }.navigationTitle(release ? "Kopf freigeben":"Rolle zuordnen").toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(model.mutationBusy || model.dataMutationBusy)}}
        }.onAppear {
            if let id=input.slot.spoolID{choice=id}
            else if case .spool(let id)?=model.scan,choices.contains(where:{$0.id==id}){choice=id}
            else if case .carrier(let ref)?=model.scan,let row=choices.first(where:{$0.reference==ref}){choice=row.id}
        }.interactiveDismissDisabled(model.mutationBusy)
    }
}

struct MaterialColorSwatches:View {
    let colors:[FilamentColor]
    var body:some View {
        if colors.isEmpty {
            Label("Farbe unbekannt",systemImage:"questionmark.circle").font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment:.leading,spacing:4) {
                ForEach(0..<((colors.count+7)/8),id:\.self) { row in
                    HStack(spacing:4) {
                        ForEach((row*8)..<min((row+1)*8,colors.count),id:\.self) { i in swatch(colors[i]) }
                    }
                }
                Text(colors.count==1 ? "#"+colors[0].hex : "Mehrfarbig · "+colors.map{"#"+$0.hex}.joined(separator:" / "))
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            .accessibilityElement(children:.combine)
            .accessibilityLabel("Filamentfarbe "+colors.map{"#"+$0.hex}.joined(separator:", "))
        }
    }
    private func swatch(_ value:FilamentColor)->some View {
        let color=Color(.sRGB,red:Double(value.red)/255,green:Double(value.green)/255,blue:Double(value.blue)/255,opacity:Double(value.alpha)/255)
        return RoundedRectangle(cornerRadius:5)
            .fill(Color.secondary.opacity(0.22))
            .overlay(RoundedRectangle(cornerRadius:5).fill(color))
            .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(Color.primary.opacity(0.42),lineWidth:1))
            .frame(width:22,height:20)
            .accessibilityHidden(true)
    }
}
