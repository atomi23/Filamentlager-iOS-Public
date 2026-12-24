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
        guard !busy,!mutationBusy,pending==nil,lastSync != nil,let st=slots,st.canSave,
              let token=st.snapshotToken,slot.printerID==1,slot.protected==false else{return nil}
        guard slot.spoolID==nil || slot.status=="LOCAL_CONFIRMED" else{return nil}
        return SlotEditorInput(slot:slot,origin:origin,revision:st.revision,snapshotToken:token)
    }
    func saveSlot(input:SlotEditorInput,spoolID:Int,confirmed:Bool) async {
        guard confirmed,!busy,!mutationBusy,pending==nil,input.origin==origin,lastSync != nil,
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
        guard !busy,!mutationBusy,lastSync != nil,let job=pending,job.origin==origin else{return}
        await submitPending(job)
    }
    private func submitPending(_ job:PendingSlot) async {
        guard !mutationBusy,job.origin==origin,let ep=endpoint,ep.origin.absoluteString==job.origin else{return}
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
        guard !mutationBusy,servers.contains(server), ServerEndpoint(server) != nil else { return }
        mutationStatus=""
        generation = UUID(); origin = server; UserDefaults.standard.set(server, forKey:"server")
        stock = []; slots = nil; carriers = nil; scan = nil; raw = ""; suggestions = []; lastSync = nil; busy = false; status = "Server gewechselt"
    }
    func add(_ s: String) -> Bool {
        guard !mutationBusy,let ep = ServerEndpoint(s) else { status = "Nur eine HTTPS-Serveradresse ohne Pfad oder Zugangsdaten eingeben."; return false }
        let v = ep.origin.absoluteString
        if !servers.contains(v) { servers.append(v); UserDefaults.standard.set(servers, forKey:"servers") }
        select(v); return true
    }
    func importPairing(_ profile:ServerPairing)->Bool {
        guard !mutationBusy,add(profile.origin) else{return false}
        serverNames[profile.origin]=profile.name; UserDefaults.standard.set(serverNames,forKey:"serverNames")
        return true
    }
    func remove(_ v: String) {
        guard !mutationBusy,pendingByOrigin[v]==nil else{mutationStatus="Offenen Vorgang zuerst auflösen.";return}
        servers.removeAll{$0 == v}; UserDefaults.standard.set(servers, forKey:"servers"); serverNames.removeValue(forKey:v); UserDefaults.standard.set(serverNames,forKey:"serverNames")
        if origin == v { if let first = servers.first { select(first) } else { generation = UUID(); origin = ""; UserDefaults.standard.set("",forKey:"server"); stock=[]; slots=nil; carriers=nil; scan=nil; raw=""; suggestions=[]; lastSync=nil; busy=false; status="Kein Server eingerichtet" } }
    }
    func refresh() async {
        guard !busy, let ep = endpoint else { return }
        let g = generation; busy = true; status = "Daten werden gelesen …"; lastSync=nil
        let api = LANClient(ep)
        var errors:[String] = []
        do { let v = try await api.stock(); guard generation == g else { return }; stock = v.filter{$0.archived != true} }
        catch { guard generation == g else {return}; stock=[]; errors.append("Bestand: "+error.localizedDescription) }
        do { let v = try await api.slots(); guard generation == g else {return}; slots=v }
        catch { guard generation == g else {return}; slots=nil; errors.append("Druckerplätze: "+error.localizedDescription) }
        do { let v = try await api.carriers(); guard generation == g else {return}; carriers=v }
        catch { guard generation == g else {return}; carriers=nil; errors.append("Träger: "+error.localizedDescription) }
        guard generation == g else { return }; busy=false
        if errors.isEmpty { lastSync=Date(); status="Bestand synchronisiert (lesend)" } else { status=errors.joined(separator:"\n") }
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
    func ownNFC(_ c:Carrier) -> URL? {
        guard lastSync != nil, let ep=endpoint, c.active, let u=ep.carrierURL(c.id),
              c.label?.url == u.absoluteString, c.label?.nfcURL == u.absoluteString else{return nil}
        return u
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
        dialogView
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
            .sheet(item: $slotEditor) { input in NativeSlotEditor(model: model, input: input) }
    }

    private var observedView: some View {
        sheetView
            .task {
                if model.endpoint == nil { selectedTab = 3 }
                await model.refresh()
            }
            .onReceive(nfc.$result.compactMap { $0 }) { value in
                selectedTab = 1
                handleScanned(value)
            }
            .onChange(of: photo, perform: photoChanged)
    }

    private var dialogView: some View {
        observedView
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
            if let date = model.lastSync { Text(date.formatted()).font(.caption) }
            Button("Jetzt synchronisieren") { Task { await model.refresh() } }
                .disabled(model.busy || model.endpoint == nil)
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
                    Text("Die App liest den ausgewählten Server und speichert bestätigte WonderMaker-Kopfzuordnungen zentral. Neue Artikel, Refills und Träger werden im Web verwaltet. Nur vertrauenswürdige HTTPS-Zertifikate; Original-Tags bleiben geschützt.")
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
                    Link("Träger und Refills verwalten",destination:ep.url("/slots/carriers/"))
                    Link("Druckerplätze im Browser",destination:ep.url("/slots/"))
                } else {Text("Zuerst einen Server einrichten.").font(.caption)}
            }
        }
    }

    private var savedServersSection: some View {
        Section("Gespeicherte Server") {
            ForEach(model.servers, id: \.self) { server in savedServerRow(server) }
                .onDelete(perform: deleteServers)
                .disabled(model.mutationBusy)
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
            }.disabled(model.mutationBusy)
            TextField("Einrichtungs-QR-Text einfügen", text: $manualPairing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("QR-Text prüfen") { handleScanned(manualPairing, configOnly: true) }
                .disabled(model.mutationBusy)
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
                        .disabled(model.mutationBusy)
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
        if let url = pendingURL, model.endpoint?.owns(url) == true { nfc.write(url) }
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

        }
    }
    @ViewBuilder private func carrierRow(_ c:Carrier)->some View {
        VStack(alignment:.leading,spacing:6){Text(c.id).font(.headline);Text("Füllung #\(c.currentFillID) · Generation \(c.epoch)").font(.caption)
            if let spool=model.stock.first(where:{$0.id==c.currentFillID}) {
                Text(spool.title)
                MaterialColorSwatches(colors:spool.filament?.colors ?? [])
            } else {MaterialColorSwatches(colors:[])}
            if c.active {Button("Druckerplatz auswählen"){model.accept(c.id);selectedTab=2}}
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
        }.navigationTitle(release ? "Kopf freigeben":"Rolle zuordnen").toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(model.mutationBusy)}}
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
