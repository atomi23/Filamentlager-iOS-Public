import SwiftUI
import Combine

struct AssignmentInput:Identifiable {
    enum Intent:Equatable {case newRoll,placement}
    let id=UUID()
    let origin:String
    let intent:Intent
    var preferredSpoolID:Int?=nil
    var poolProof:PoolClaimInput?=nil
    var intake:IntakeWizardInput?=nil
    var carrierSetup:CarrierSetupInput?=nil
    var labelServerID:String?=nil
}
private enum AssignmentStage {
    case scan, claim(PoolClaimInput), setup(CarrierSetupInput), location(Int), shelf(Int), intake(IntakeWizardInput), label(Int), pack(Int)
}
struct NativeAssignmentWizard:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:AssignmentInput
    @Environment(\.dismiss) private var dismiss
    @State private var stage:AssignmentStage = .scan
    @State private var started=false
    var body:some View {
        stageContent.onAppear {
            guard !started else{return};started=true
            if let proof=input.poolProof,proof.origin==model.origin{stage = .claim(proof)}
            else if let setup=input.carrierSetup{stage = .setup(setup)}
            else if let id=input.preferredSpoolID,input.labelServerID != nil{stage = .label(id)}
            else if let id=input.preferredSpoolID{routeToSpool(id)}
            else if let intake=input.intake{stage = .intake(intake)}
            else if input.intent == .newRoll{stage = .intake(IntakeWizardInput(origin:input.origin))}
        }
    }
    private var labelServerChanged:Bool {
        guard let expected=input.labelServerID,let actual=model.verifiedServerID else{return false}
        return expected != actual
    }
    @ViewBuilder private var stageContent:some View {
        if input.origin != model.origin || labelServerChanged {
            NavigationStack{Text("Server gewechselt. Vorgang neu starten.").toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}}
        }else{
            switch stage {
            case .scan:
                AssignmentScanPage(model:model,nfc:nfc,intent:input.intent,onSpool:routeToSpool,onPool:{stage = .claim($0)},onNew:{stage = .intake(IntakeWizardInput(origin:input.origin))})
            case .claim(let proof):
                // Replaces the content of this one sheet rather than presenting another assignment sheet.
                NativePoolClaim(model:model,nfc:nfc,input:proof,onContinueCarrier:{value in stage = .setup(value)})
            case .setup(let carrier):
                GuidedCarrierFinish(model:model,nfc:nfc,input:carrier,onPlacement:{id in stage = .location(id)})
            case .location(let id):
                NativePlacementPage(model:model,origin:input.origin,spoolID:id,onRescan:{nfc.cancel();stage = .scan})
            case .shelf(let id):
                NativePlacementPage(model:model,origin:input.origin,spoolID:id,onRescan:{nfc.cancel();stage = .scan},initialShelf:true)
            case .intake(let intake):
                NativeIntakeWizard(model:model,input:intake,onVerified:{id in routeNewRoll(id)})
            case .pack(let id):
                NativePackSetup(model:model,input:PackSetupInput(origin:input.origin,spoolID:id),onComplete:{stage = .location(id)})
            case .label(let id):
                IntakeLabelPage(model:model,nfc:nfc,origin:input.origin,spoolID:id,onPool:{stage = .claim($0)},onSkip:{skipLabelToLocation(id)},onExisting:{routeToSpool($0)},onBack:{nfc.cancel();stage = .scan})
            }
        }
    }
    private func hasPendingClaimForRole(_ id:Int)->Bool{
        model.onlinePoolEdits.contains(where:{$0.operation.action == .claimCarrier && $0.operation.fillID==id})
    }
    private func routeNewRoll(_ id:Int){
        guard model.origin==input.origin,model.verifiedServerID != nil else{stage = .scan;return}
        if hasPendingClaimForRole(id){stage = .label(id);return}
        if model.carriers?.carriers.contains(where:{$0.currentFillID==id})==true{routeToSpool(id)}
        else if model.carriers?.rows?.first(where:{$0.id==id})?.packageForm=="refill"{stage = .pack(id)}
        else{stage = .label(id)}
    }
    private func routeToSpool(_ id:Int){
        guard input.origin==model.origin,model.stock.contains(where:{$0.id==id && $0.archived != true}) else{stage = .scan;return}
        nfc.cancel()
        if hasPendingClaimForRole(id){stage = .label(id);return}
        if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==id}) {
            if carrier.active {stage = .location(id)}
            else{stage = .setup(CarrierSetupInput(origin:input.origin,spoolID:id))}
        }else if PlacementPolicy.offerExistingLabel(state:model.carriers,spoolID:id){stage = .label(id)}
        else{stage = .location(id)}
    }
    private func skipLabelToLocation(_ id:Int){
        guard input.origin==model.origin,model.stock.contains(where:{$0.id==id && $0.archived != true}) else{stage = .scan;return}
        nfc.cancel()
        if hasPendingClaimForRole(id){return}
        guard model.guidedShelfReady(spoolID:id,requiresNoCarrier:true) else{return}
        stage = .shelf(id)
    }
}

private struct AssignmentScanPage:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let intent:AssignmentInput.Intent
    let onSpool:(Int)->Void
    let onPool:(PoolClaimInput)->Void
    let onNew:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera=false
    @State private var cameraCode:String?
    @State private var awaitingNFC=false
    @State private var manual=""
    @State private var status=""
    @State private var choiceCode:String?
    @State private var search=""
    @State private var showInventory=false
    private var choices:[Spool] {
        model.stock.filter{spool in
            if let code=choiceCode,spool.filament?.articleNumber?.caseInsensitiveCompare(code) != .orderedSame{return false}
            return search.isEmpty || spool.hl.localizedCaseInsensitiveContains(search) || spool.title.localizedCaseInsensitiveContains(search)
        }
    }
    var body:some View {
        NavigationStack {
            List {
                Section(intent == .newRoll ? "Freien HC-QR zuerst scannen":"Rolle erkennen"){
                    Button("QR / Barcode mit Kamera scannen"){awaitingNFC=false;nfc.cancel();cameraCode=nil;camera=true}.buttonStyle(.borderless)
                    Button("NFC-Tag lesen"){nfc.cancel();awaitingNFC=true;nfc.read()}.buttonStyle(.borderless).disabled(!NFCController.available)
                    TextField("HL- oder HC-ID eingeben",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Bekannte Rolle prüfen"){awaitingNFC=false;nfc.cancel();resolve(manual,cameraProof:false)}.buttonStyle(.borderless)
                    Text(nfc.status).font(.caption)
                    if !status.isEmpty{Text(status).font(.caption)}
                }
                if intent == .newRoll {
                    Section{Button("Neue Rolle ohne HC-QR aufnehmen",action:onNew).buttonStyle(.borderless)}
                }
                Section("Oder bekannte Rolle auswählen"){
                    Button(showInventory ? "Bestand zuklappen":"Bestand öffnen"){showInventory.toggle()}.buttonStyle(.borderless)
                    if showInventory{
                    if choiceCode != nil{Button("Alle Rollen anzeigen"){choiceCode=nil}}
                    TextField("HL, Material, Farbe",text:$search)
                    ForEach(choices){spool in spoolRow(spool)}
                    }
                }
            }.navigationTitle(intent == .newRoll ? "Neue Rolle":"Rolle zuweisen / umsetzen")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}}}
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraCode{cameraCode=nil;resolve(raw,cameraProof:true)}}){CodeScanner{raw in cameraCode=raw;camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in guard awaitingNFC else{return};awaitingNFC=false;resolve(raw,cameraProof:false)}
        .onDisappear{if awaitingNFC{nfc.cancel()}}
    }
    private func spoolRow(_ spool:Spool)->some View {
        Button{onSpool(spool.id)}label:{
            VStack(alignment:.leading,spacing:4){Text(spool.hl+" · "+spool.title).font(.headline);MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool));Text(spool.location ?? "Ort unbekannt").font(.caption)}
        }.buttonStyle(.borderless)
    }
    private func resolve(_ raw:String,cameraProof:Bool){
        guard let ep=model.endpoint else{return}
        choiceCode=nil;let scan=ep.classify(raw)
        if cameraProof,case .carrier(let ref)=scan,let url=ep.carrierURL(ref),raw==url.absoluteString,
           let job=PlacementPolicy.exactPendingClaim(model.onlinePoolEdits,origin:model.origin,serverID:model.verifiedServerID,carrierID:ref,spoolID:nil),let fill=job.operation.fillID{
            onPool(PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:fill));return
        }
        if let id=PlacementPolicy.resolvedSpool(scan,stock:model.stock,carriers:model.carriers){onSpool(id);return}
        switch scan {
        case .carrier(let ref):
            if let label=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=label.exactURL(ep),model.carriers?.poolAvailable==true {
                guard cameraProof,raw==url.absoluteString else{status="Freier HC-QR: bitte den aufgedruckten Code mit Kamera scannen.";return}
                var preferred:Int?;if case .spool(let sid)?=model.scan,model.eligiblePoolSpool(sid){preferred=sid}
                onPool(PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:preferred));return
            }
            status="Träger auf diesem Server nicht bekannt. Bestand aktualisieren."
        case .product(let code):choiceCode=code;showInventory=true;status="Artikelcode erkannt. Bitte die genaue physische Rolle auswählen."
        case .pack:status="Refill-Packung: zuerst über den wiederverwendbaren HC-Träger übernehmen."
        default:status="Keine eindeutige bekannte Rolle auf diesem Server."
        }
    }
}

private struct NativePlacementPage:View {
    @ObservedObject var model:Lager
    let origin:String
    let spoolID:Int
    let onRescan:()->Void
    var initialShelf=false
    @Environment(\.dismiss) private var dismiss
    @State private var target:SlotEditorInput?
    @State private var shelf=""
    @State private var shelfConfirmed=false
    @State private var saving=false
    @State private var message=""
    @State private var desiredSlot:String?
    @State private var desiredShelf:String?
    @State private var showShelf=false
    @State private var showReadOnly=false
    private var spool:Spool?{model.stock.first(where:{$0.id==spoolID})}
    private var row:SlotRow?{model.slots?.rows?.first(where:{$0.id==spoolID})}
    @State private var checkingLocation=false
    private var fresh:Bool{origin==model.origin && model.verifiedServerID != nil && model.pending==nil && model.onlineBambuManualEdits.isEmpty && !model.busy && !model.mutationBusy && !model.dataMutationBusy && !saving}
    private var shelfFresh:Bool{
        origin==model.origin && !saving && !checkingLocation && model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:initialShelf)
    }
    private var hasReportedPlacement:Bool{model.slots?.slots.contains(where:{$0.spoolID==spoolID})==true || row?.manualBambuSlot != nil || model.currentBambuManual(spoolID) != nil || model.currentBambuManualConflict(spoolID) != nil}
    private var current:Slot?{guard let state=model.slots else{return nil};return PlacementPolicy.currentLocalSlot(state:state,spoolID:spoolID)}
    private var targets:[Slot]{guard fresh,let state=model.slots else{return []};return PlacementPolicy.eligibleTargets(state:state,spoolID:spoolID)}
    private var shelfAllowed:Bool{shelfFresh && PlacementPolicy.shelfAllowed(row:row,mobile:model.mobileRow(spoolID),reportedPlacement:hasReportedPlacement,pending:model.hasShelfPendingWork(spoolID:spoolID))}
    private var shelfChoices:[String]{Array(Set(["Regal","Lager"]+model.stock.compactMap(\.location))).filter(PlacementPolicy.ordinaryShelf).sorted()}
    private var locationVerified:Bool {
        if let key=desiredSlot{return GuidedFinishPolicy.slotVerified(fresh:fresh,state:model.slots,spoolID:spoolID,slot:key)}
        if let value=desiredShelf{return GuidedFinishPolicy.shelfVerified(fresh:shelfFresh,reportedPlacement:hasReportedPlacement,eligible:row?.eligible==true,pending:model.hasShelfPendingWork(spoolID:spoolID),stockLocation:spool?.location,mobileLocation:model.mobileRow(spoolID)?.fields.location,expected:value)}
        return false
    }
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                identity
                if locationVerified {summary}
                else if desiredSlot != nil || desiredShelf != nil {pendingPage}
                else if initialShelf {
                    if shelfAllowed && showShelf {shelfPage}
                    else {shelfOnlyHoldPage}
                }
                else if let t=target {slotConfirmation(t)}
                else if showShelf {shelfPage}
                else if showReadOnly {readonlyPage}
                else {destinationPage}
                if saving || checkingLocation{ProgressView(saving ? "Lagerort wird gespeichert und geprüft …":"Lagerfreigabe wird geprüft …")}
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
            }.padding(20)}.navigationTitle("Rolle zuweisen").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }.interactiveDismissDisabled(saving)
        .task{await refreshShelfOnly()}
    }
    private func refreshShelfOnly() async {
        if initialShelf{shelfConfirmed=false}
        await checkLocationReadOnly()
        if initialShelf {
            if shelfAllowed {if !showShelf && shelf.isEmpty{shelf=spool?.location ?? ""};showShelf=true}
            else{showShelf=false;shelfConfirmed=false}
        }
    }
    private func checkLocationReadOnly() async {
        guard !checkingLocation,!saving,origin==model.origin else{return}
        if shelfAllowed || hasReportedPlacement{return}
        if initialShelf && model.hasShelfPendingWork(spoolID:spoolID){await model.refresh(allowReplay:false);return}
        checkingLocation=true
        defer{checkingLocation=false}
        for attempt in 0..<3 {
            guard origin==model.origin,!Task.isCancelled else{return}
            if attempt>0{try? await Task.sleep(nanoseconds:500_000_000)}
            for _ in 0..<40 {
                guard origin==model.origin,!Task.isCancelled else{return}
                if !model.busy && !model.dataMutationBusy && !model.mutationBusy{break}
                try? await Task.sleep(nanoseconds:100_000_000)
            }
            guard !model.busy,!model.dataMutationBusy,!model.mutationBusy else{continue}
            // Close only our pending carrier's exact readback, never submit a write here.
            if let job=model.onlineCarrierEdits.first(where:{$0.operation.fillID==spoolID && $0.status == .uncertain}){
                await model.recheckCarrierReadOnly(job)
            }else{await model.refresh(allowReplay:false)}
            if model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:initialShelf),PlacementPolicy.shelfAllowed(row:row,mobile:model.mobileRow(spoolID),reportedPlacement:hasReportedPlacement,pending:model.hasShelfPendingWork(spoolID:spoolID)){return}
            if hasReportedPlacement{return}
        }
    }
    private var identity:some View {VStack(alignment:.leading,spacing:5){
        if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
        if let c=model.carriers?.carriers.first(where:{$0.currentFillID==spoolID}){Text(c.id+" · "+c.attachmentText).font(.caption.monospaced())}
    }}
    private func big(_ title:String,action:@escaping()->Void)->some View {Button(action:action){Text(title).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private var destinationPage:some View {VStack(alignment:.leading,spacing:12){
        Text("Wo befindet sich die Rolle?").font(.largeTitle.bold())
        if model.verifiedServerID==nil && !checkingLocation{Text("Serverstand wird noch benötigt.").foregroundStyle(.orange);Button("Serverstand prüfen"){Task{await checkLocationReadOnly()}}.buttonStyle(.bordered)}
        if let slot=current {
            Text("Aktuell: "+slot.display).font(.headline)
            big("Sie bleibt in diesem Kopf"){desiredSlot=slot.slot}.disabled(!fresh)
            Button("Rolle entnommen – Platz freigeben"){select(slot)}.buttonStyle(.bordered).disabled(!fresh)
        }else if let conflict=model.currentBambuManualConflict(spoolID){
            Text("Aktuell: "+conflict.display+" · Wechselkonflikt").font(.headline).foregroundStyle(.orange)
            big("Erkanntes Original / eigene Rolle prüfen"){showReadOnly=true}
        }else if let manual=model.currentBambuManual(spoolID){
            Text("Aktuell: "+manual.display+" · manuell zentral").font(.headline)
            big("Manuelle Bambu-Zuordnung prüfen / freigeben"){showReadOnly=true}
        }else if row?.localManualSlot != nil || hasReportedPlacement {
            Text("Der bestehende Druckerplatz ist geschützt oder nicht eindeutig. Erst prüfen; kein Überschreiben.").foregroundStyle(.orange)
        }else{
            ForEach(targets){slot in big(slot.display){select(slot)}}
            if targets.isEmpty{Text("Kein sicher freier WonderMaker-Kopf.").font(.caption)}
            big("Regal / Lager"){shelf=spool?.location ?? "";showShelf=true}.disabled(!shelfAllowed)
            if model.carriers?.carriers.contains(where:{$0.currentFillID==spoolID && !$0.active})==true{Text("Regal/Lager ist unabhängig von der Aktivierung. Druckerplätze erst mit bestätigt dauerhaft angebrachtem Etikett.").font(.caption)}
            if !shelfAllowed && !checkingLocation{
                Text("Lagerfreigabe noch offen oder geschützt. Es wird kein unbestätigter Standort geschrieben.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Lagerfreigabe prüfen"){Task{await checkLocationReadOnly()}}.buttonStyle(.bordered)
            }
        }
        Button("Bambu AMS / externe Zufuhr"){showReadOnly=true}.buttonStyle(.bordered)
        Button("Andere Rolle scannen",action:onRescan).buttonStyle(.bordered)
    }}
    private func select(_ slot:Slot){
        guard let editor=model.openEditor(slot) else{message="Platz nicht sicher freigegeben.";return}
        target=SlotEditorInput(slot:editor.slot,origin:editor.origin,serverID:editor.serverID,revision:editor.revision,snapshotToken:editor.snapshotToken,preferredSpoolID:spoolID)
    }
    private func slotConfirmation(_ t:SlotEditorInput)->some View {VStack(alignment:.leading,spacing:16){
        Text(t.slot.spoolID==nil ? "Rolle eingelegt?":"Rolle entnommen?").font(.largeTitle.bold())
        Text(t.slot.display).font(.headline)
        Text(t.slot.spoolID==nil ? "Genau diese Rolle liegt physisch in diesem Kopf.":"Genau diese Rolle wurde physisch aus diesem Kopf entnommen.")
        big(t.slot.spoolID==nil ? "Ja, Zuweisung speichern":"Ja, Platz freigeben"){
            guard fresh,target?.revision==model.slots?.revision,target?.snapshotToken==model.slots?.snapshotToken else{return};saving=true
            let release=t.slot.spoolID != nil
            Task{await model.saveSlot(input:t,spoolID:spoolID,confirmed:true);saving=false;target=nil
                if !release {desiredSlot=t.slot.slot};message=model.mutationStatus}
        }.disabled(!fresh || t.revision != model.slots?.revision || t.snapshotToken != model.slots?.snapshotToken)
        Button("Zurück"){target=nil}.buttonStyle(.bordered).disabled(saving)
    }}
    private var shelfOnlyHoldPage:some View {VStack(alignment:.leading,spacing:16){
        Text("Regal / Lager noch nicht freigegeben").font(.title2.bold())
        Text("Der aktuelle Rollenstand oder ein offener Vorgang ist nicht eindeutig. Kein Lagerort und kein Druckerplatz werden geändert. Denselben Serverstand prüfen.").foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
        big("Serverstand prüfen"){Task{await refreshShelfOnly()}}.disabled(saving || checkingLocation || model.busy || model.mutationBusy || model.dataMutationBusy)
        if let job=model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.requiresNoCarrier==true && $0.status != .conflict}){
            Button("Denselben Lagerort-Vorgang prüfen"){
                saving=true;Task{await model.retryGuidedLocation(job);saving=false;await refreshShelfOnly()}
            }.buttonStyle(.bordered).disabled(saving || !model.guidedShelfReady(spoolID:spoolID,excludingQueuedID:job.id,requiresNoCarrier:true))
        }
        Button("Zurück zur Rollenauswahl",action:onRescan).buttonStyle(.bordered).disabled(saving)
    }}
    private var shelfPage:some View {VStack(alignment:.leading,spacing:16){
        if !shelfConfirmed {Text("Welcher Lagerort?").font(.largeTitle.bold())
        Menu("Lagerort auswählen"){ForEach(shelfChoices,id:\.self){value in Button(value){shelf=value;shelfConfirmed=false}}}.buttonStyle(.bordered)
        TextField("Lagerort",text:$shelf).textFieldStyle(.roundedBorder).onChange(of:shelf){_ in shelfConfirmed=false}
        big("Weiter"){shelfConfirmed=true}.disabled(!PlacementPolicy.ordinaryShelf(shelf))}
        else {Text("Liegt die Rolle tatsächlich hier?").font(.largeTitle.bold());Text(shelf).font(.headline);big("Ja, Lagerort speichern"){if let mobile=model.mobileRow(spoolID){saveShelf(mobile)}}.disabled(!shelfAllowed || !PlacementPolicy.ordinaryShelf(shelf))}
        if !shelfAllowed && !saving && !checkingLocation{Text("Lagerfreigabe nicht mehr aktuell. Keine unbestätigte Änderung.").font(.caption).foregroundStyle(.orange);Button("Lagerfreigabe prüfen"){Task{await refreshShelfOnly()}}.buttonStyle(.bordered)}
        Button("Zurück"){if shelfConfirmed{shelfConfirmed=false}else if initialShelf{onRescan()}else{showShelf=false}}.buttonStyle(.bordered).disabled(saving)
    }}
    private func saveShelf(_ mobile:MobileRow){
        guard shelfAllowed,model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:initialShelf),shelfConfirmed,PlacementPolicy.ordinaryShelf(shelf),let spool=spool,model.mobileRow(spoolID)==mobile,mobile.allows(.location),current==nil,!hasReportedPlacement,row?.eligible==true else{message="Lagerfreigabe geändert. Kein Standort gespeichert.";return}
        let value=shelf
        if mobile.fields.location==value && spool.location==value{desiredShelf=value;return}
        saving=true;let input=model.editInput(spool),fields=MobileFields(location:value,comment:mobile.fields.comment,lotNumber:mobile.fields.lotNumber)
        desiredShelf=value;message=""
        Task{let ok=await model.queueEdit(input,proposed:fields,guidedOnly:true,requiresNoCarrier:initialShelf);saving=false;if !ok{desiredShelf=nil;message="Lagerort nicht gespeichert. Serverstand prüfen."}}
    }
    private var readonlyPage:some View {
        NativeBambuManualPage(model:model,origin:origin,spoolID:spoolID,onRelease:{showReadOnly=false},onBack:{showReadOnly=false})
    }
    private var pendingPage:some View {VStack(alignment:.leading,spacing:16){
        Text("Standort wird geprüft").font(.title2.bold());Text("Erst nach exakter Serverbestätigung ist die Zuordnung fertig.")
        if initialShelf,!model.guidedShelfReady(spoolID:spoolID,excludingQueuedID:model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.requiresNoCarrier==true})?.id,requiresNoCarrier:true){
            Text("QR- oder Rollenfreigabe nicht mehr eindeutig. Der Regalvorgang bleibt offen; kein Druckerplatz wird angeboten.").font(.caption).foregroundStyle(.orange)
        }
        big("Serverstand erneut prüfen"){Task{await model.refresh(allowReplay:false)}}.disabled(saving)
        if let job=model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.status != .conflict}),desiredShelf != nil{
            Button("Denselben Lagerort-Vorgang prüfen"){saving=true;Task{await model.retryGuidedLocation(job);saving=false}}.buttonStyle(.bordered).disabled(saving || (initialShelf && job.requiresNoCarrier != true) || !model.guidedShelfReady(spoolID:spoolID,excludingQueuedID:job.id,requiresNoCarrier:initialShelf || job.requiresNoCarrier==true))
        }
        if model.pending?.spoolID==spoolID,desiredSlot != nil{Button("Denselben Vorgang prüfen"){Task{await model.retryPending()}}.buttonStyle(.bordered).disabled(saving)}
        if model.pending==nil && !model.queuedEdits.contains(where:{$0.operation.spoolID==spoolID}){Button(initialShelf ? "Zurück zur Rollenauswahl":"Zurück zur Ortswahl"){desiredSlot=nil;desiredShelf=nil;showShelf=false;if initialShelf{onRescan()}}.buttonStyle(.bordered)}
    }}
    private var summary:some View {VStack(alignment:.leading,spacing:15){
        Label("Standort zentral bestätigt",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
        if let slot=desiredSlot,let c=current,c.slot==slot{Text(c.display).font(.headline);Text("Native Spoolman-Projektion: "+(c.nativeDBProjectionStatus ?? "unbekannt")).font(.caption)}
        if let value=desiredShelf{Text(value).font(.headline)}
        if let s=spool,let grams=s.remainingWeight {Text((s.extra?.decodedRemainingProvenance=="user_estimate" ? "Geschätzter Rest: ":"Erfasster Rest: ")+String(format:"%.0f g",grams))}
        Text("Keine Druckerbefehle gesendet.").font(.caption)
        big("Fertig"){dismiss()}
    }}
}

private struct IntakeLabelPage:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let origin:String
    let spoolID:Int
    let onPool:(PoolClaimInput)->Void
    let onSkip:()->Void
    let onExisting:(Int)->Void
    let onBack:()->Void
    @State private var camera=false
    @State private var pending:String?
    @State private var note=""
    @State private var checking=false
    @State private var lastScanned:String?
    @State private var manualHC=""
    @State private var conflictingLabel:ExistingBoundLabel?
    @State private var conflictingServerID:String?
    @State private var activePage=true
    private var canContinueWithoutLabel:Bool {
        !checking && !hasRolePendingClaim && origin==model.origin && model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:true)
    }
    private var hasRolePendingClaim:Bool {
        model.onlinePoolEdits.contains(where:{$0.operation.action == .claimCarrier && $0.operation.fillID==spoolID})
    }
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:18){
                Text("QR-Code fehlt oder ist noch nicht zugeordnet").font(.largeTitle.bold())
                if let spool=model.stock.first(where:{$0.id==spoolID}){Text(spool.hl+" · "+spool.title).font(.headline)}
                Text("1. Vorhandenes freies Etikett scannen oder Code eingeben. 2. Verpackungszustand wählen. 3. Lagerort bestätigen. Dieselbe gespeicherte Rolle bleibt erhalten. Wenn schon der passende QR klebt: Kein neuer Aufkleber nötig.")
                if hasRolePendingClaim{Text("Zuordnung noch offen. Denselben aufgeklebten QR scannen, um genau den bisherigen Vorgang wieder zu prüfen.").foregroundStyle(.orange)}
                Button("Vorhandenen QR-Code scannen"){pending=nil;camera=true}.buttonStyle(.borderedProminent).controlSize(.large).disabled(checking || model.busy || origin != model.origin)
                TextField("HC-Code eingeben",text:$manualHC).textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Button("Eingegebenen HC-Code prüfen"){resolveManual(manualHC)}.buttonStyle(.bordered).disabled(checking || model.busy || manualHC.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Text("Nur einen bereits vorgedruckten freien HC-Code eingeben. Kein neuer Code; der QR auf der Folie wird danach mit der Kamera geprüft.").font(.caption)
                if checking || model.busy{ProgressView("Serverstand wird geprüft")}
                if let code=lastScanned,!checking,!note.isEmpty{Button("Diesen QR erneut prüfen"){resolve(code)}.buttonStyle(.bordered).disabled(model.busy)}
                else if model.verifiedServerID==nil && !checking{Button("Serverstand prüfen"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy)}
                if let conflict=conflictingLabel,let other=model.stock.first(where:{$0.id==conflict.spoolID && $0.archived != true}){
                    VStack(alignment:.leading,spacing:6){
                        Text("Der gescannte QR gehört bereits zu:").font(.caption)
                        Text(other.hl+" · "+other.title).font(.headline)
                        Text(conflict.active ? "Etikett bereits aktiv":"Etikett bereits zugeordnet, noch inaktiv").font(.caption)
                        Text("Die ausgewählte Rolle bleibt unverändert. Nur wenn du genau die andere physische Rolle vor dir hast, dorthin wechseln.").font(.caption)
                        Button("Zu dieser vorhandenen Rolle wechseln"){openConflictingRole(conflict)}.buttonStyle(.borderedProminent).disabled(checking || model.busy || !model.onlinePoolEdits.isEmpty)
                    }.padding(10).background(Color.orange.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
                }
                Button("Ohne Etikett ins Regal / Lager",action:onSkip).buttonStyle(.bordered).controlSize(.large).disabled(!canContinueWithoutLabel)
                if let job=model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.requiresNoCarrier==true && $0.status != .conflict}){
                    Button("Offenen Lagerort-Vorgang prüfen"){
                        checking=true;Task{await model.refresh(allowReplay:false);await model.retryGuidedLocation(job);checking=false}
                    }.buttonStyle(.bordered).disabled(checking || model.busy || model.dataMutationBusy || model.mutationBusy)
                }
                if !canContinueWithoutLabel && !hasRolePendingClaim && !checking{Text("Ohne Etikett nur mit sicher bestätigter, freier Rolle. Serverstand bei Bedarf erneut prüfen.").font(.caption)}
                if !model.freshPhysical && !checking && !model.busy{Button("Serverstand prüfen"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)}
                Button("Zurück zur Rollenauswahl"){activePage=false;nfc.cancel();onBack()}.buttonStyle(.bordered)
                if !note.isEmpty{Text(note).font(.caption)}
                Spacer()
            }.padding(20).navigationTitle("Rolle erfassen").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){activePage=false;nfc.cancel();dismiss()}}}
        }.sheet(isPresented:$camera,onDismiss:{if let raw=pending{pending=nil;resolve(raw)}}){CodeScanner{raw in pending=raw;camera=false}}
        .task{await model.refresh(allowReplay:false)}
        .onDisappear{nfc.cancel()}
        .interactiveDismissDisabled(checking)
    }
    private func openConflictingRole(_ proof:ExistingBoundLabel){
        guard activePage,!checking,!model.busy,!hasRolePendingClaim,model.onlinePoolEdits.isEmpty,
              origin==model.origin,let sid=conflictingServerID,model.verifiedServerID==sid else{return}
        checking=true
        Task{
            await model.refresh(allowReplay:false);checking=false
            guard activePage,origin==model.origin,model.verifiedServerID==sid,model.freshPhysical,model.onlinePoolEdits.isEmpty,
                  let ep=model.endpoint,let state=model.carriers,
                  PlacementPolicy.exactBoundLabel(raw:proof.canonicalURL,endpoint:ep,stock:model.stock,state:state)==proof,
                  proof.spoolID != spoolID else{note="Die andere Rolle nicht mehr exakt bestätigt. Nichts geändert; denselben QR prüfen.";return}
            activePage=false;onExisting(proof.spoolID)
        }
    }
    private func resolveManual(_ typed:String){
        guard activePage,!checking,!model.busy,origin==model.origin,let sid=model.verifiedServerID,let ep=model.endpoint,let originalRow=model.mobileRow(spoolID) else{return}
        conflictingLabel=nil;conflictingServerID=nil;lastScanned=nil;checking=true;note=""
        Task{
            await model.refresh(allowReplay:false);checking=false
            guard activePage,origin==model.origin,model.verifiedServerID==sid,model.freshPhysical,let state=model.carriers,
                  model.onlinePoolEdits.isEmpty,model.eligiblePoolSpool(spoolID),
                  let canonical=PlacementPolicy.manualReservedLabel(typed,endpoint:ep,state:state),
                  model.mobileRow(spoolID)?.rowIdentity==originalRow.rowIdentity,
                  let binding=ManualPoolClaimBinding.make(serverID:sid,spoolID:spoolID,rowIdentity:originalRow.rowIdentity,raw:typed,endpoint:ep,state:state),
                  case .carrier(let ref)=ep.classify(canonical.absoluteString) else{
                note="Code oder Rolle nicht eindeutig frei. Bereits zugeordnete oder offene Vorgänge bitte mit demselben QR scannen. Nichts geändert.";return
            }
            activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID,manualEntry:true,manualBinding:binding))
        }
    }
    private func resolve(_ raw:String){
        guard activePage,!checking else{return}
        conflictingLabel=nil;conflictingServerID=nil;lastScanned=nil
        guard origin==model.origin,let ep=model.endpoint,case .carrier(let ref)=ep.classify(raw),
              let canonical=ep.carrierURL(ref),raw==canonical.absoluteString else{note="Kein exakter HC-QR dieses Servers. Vorhandenen Aufkleber prüfen.";return}
        lastScanned=raw
        guard let sid=model.verifiedServerID,!model.busy else{note="Serverstand fehlt. Diesen QR erneut prüfen; keinen neuen Aufkleber verwenden.";return}
        checking=true;note=""
        Task {
            await model.refresh(allowReplay:false)
            checking=false
            guard activePage,origin==model.origin,model.verifiedServerID==sid,model.freshPhysical,let state=model.carriers else{
                note="Serverstand nicht sicher lesbar. Derselbe QR bleibt erhalten.";return
            }
            if !model.onlinePoolEdits.isEmpty{
                guard PlacementPolicy.exactPendingClaim(model.onlinePoolEdits,origin:origin,serverID:sid,carrierID:ref,spoolID:spoolID) != nil else{
                    note="Ein anderer Etikettvorgang ist offen. Keine neue Zuordnung; denselben QR und dieselbe Rolle prüfen.";return
                }
                activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID))
                return
            }
            guard state.poolAvailable else{note="Etikettverwaltung derzeit nicht freigegeben. Keine Zuordnung gesendet.";return}
            if state.carriers.contains(where:{$0.id==ref}){
                guard let bound=PlacementPolicy.exactBoundLabel(raw:raw,endpoint:ep,stock:model.stock,state:state) else{
                    note="Bestehender QR nicht eindeutig zurückgelesen. Bitte denselben QR prüfen.";return
                }
                if bound.spoolID==spoolID{activePage=false;onExisting(spoolID);return}
                conflictingLabel=bound;conflictingServerID=sid
                note="Dieser QR ist bereits einer anderen Rolle zugeordnet. Keine Zuordnung geändert."
                return
            }
            guard model.eligiblePoolSpool(spoolID),let row=state.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),row.exactURL(ep)==canonical else{
                note="Rolle oder QR derzeit nicht freigegeben. Keine Zuordnung gesendet; denselben QR prüfen.";return
            }
            activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID))
        }
    }
}
