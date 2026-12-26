import SwiftUI
import Combine

struct AssignmentInput:Identifiable {
    enum Intent:Equatable {case newRoll,placement,guided}
    let id=UUID()
    let origin:String
    let intent:Intent
    var preferredSpoolID:Int?=nil
    var poolProof:PoolClaimInput?=nil
    var intake:IntakeWizardInput?=nil
    var carrierSetup:CarrierSetupInput?=nil
    var labelServerID:String?=nil
}
private struct GuidedRoleInput {
    let origin:String,serverID:String,rowIdentity:String
    let spoolID:Int
}
private enum GuidedRoleAction {case label,carrier,placement,stock,pack,detail,refill,originalPending,aliasReplacement}
private struct SavedRoleContinuation:Equatable {let origin:String;let serverID:String;let rowIdentity:String;let spoolID:Int;let newRole:Bool;var claimedSetup:CarrierSetupInput?=nil}
private enum AssignmentStage {
    case savedRoleWait(SavedRoleContinuation), stockShelf(SavedRoleContinuation), scan, claim(PoolClaimInput), setup(CarrierSetupInput), location(Int), shelf(Int), intake(IntakeWizardInput), label(Int), pack(Int), guidedRole(GuidedRoleInput), guidedDetail(Int), guidedRefill(RefillSetupInput), guidedAliasReplacement(Int), preprintedAlias(AliasReplacementInput)
}
@MainActor struct NativeAssignmentWizard:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:AssignmentInput
    var onOpenPending:(()->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var stage:AssignmentStage = .scan
    @State private var started=false
    @State private var guidedServerID:String?
    @State private var savedRole:SavedRoleContinuation?
    @State private var continuationChecking=false
    @State private var continuationNote=""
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
        guard let expected=input.labelServerID ?? savedRole?.serverID ?? guidedServerID,let actual=model.verifiedServerID else{return false}
        return expected != actual || (savedRole.map{pin in model.freshPhysical && model.mobileRow(pin.spoolID).map{$0.rowIdentity != pin.rowIdentity}==true} ?? false)
    }
    @ViewBuilder private var stageContent:some View {
        if input.origin != model.origin || labelServerChanged {
            NavigationStack{Text("Server gewechselt. Vorgang neu starten.").toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}}
        }else{
            switch stage {
            case .savedRoleWait(let pin):
                NavigationStack{VStack(alignment:.leading,spacing:18){
                    Text("Rolle bereits gespeichert").font(.title2.bold())
                    Text("HL-"+String(format:"%06d",pin.spoolID)).font(.headline)
                    Text("Dieselbe Rolle bleibt erhalten. Der nächste Schritt wird erst nach genauer Serverprüfung geöffnet; keine zweite Rolle anlegen.")
                    if continuationChecking{ProgressView("Serverstand wird geprüft")}
                    if !continuationNote.isEmpty{Text(continuationNote).font(.caption)}
                    Button("Dieselbe Rolle weiterführen"){Task{await resumeSavedRole(pin)}}.buttonStyle(.borderedProminent).disabled(continuationChecking)
                    Button("Später fortsetzen"){dismiss()}.buttonStyle(.bordered)
                    Spacer()
                }.padding(20)}.task{await resumeSavedRole(pin)}
            case .stockShelf(let pin):
                NativePlacementPage(model:model,origin:pin.origin,spoolID:pin.spoolID,onRescan:{returnToRole(pin.spoolID)},initialShelf:true,stockPin:pin,onNextRoll:{
                    savedRole=nil;stage = .intake(IntakeWizardInput(origin:pin.origin))
                },onOptionalLabel:{resumeOptionalLabel(pin)})
            case .scan:
                AssignmentScanPage(model:model,nfc:nfc,intent:input.intent,onSpool:routeToSpool,onPool:{proof in
                    if input.intent == .guided{guard pinGuidedServer() else{return}}
                    stage = .claim(proof)
                },onNew:{
                    if input.intent == .guided{guard pinGuidedServer() else{return}}
                    stage = .intake(IntakeWizardInput(origin:input.origin))
                })
            case .claim(let proof):
                // Replaces the content of this one sheet rather than presenting another assignment sheet.
                NativePoolClaim(model:model,nfc:nfc,input:proof,onContinueCarrier:{value in routeCommittedClaim(value)},onExistingBound:{value in stage = .preprintedAlias(value)})
            case .setup(let carrier):
                GuidedCarrierFinish(model:model,nfc:nfc,input:carrier,onPlacement:{id in stage = .location(id)})
            case .guidedRole(let role):
                GuidedRolePage(model:model,role:role,onAction:{next in routeGuidedAction(role,next)},onBack:{nfc.cancel();returnToRole(role.spoolID)})
            case .guidedDetail(let id):NativeStockDetail(model:model,input:StockDetailInput(origin:input.origin,spoolID:id))
            case .guidedRefill(let refill):NativeRefillWorkflow(model:model,nfc:nfc,input:refill)
            case .guidedAliasReplacement(let id):AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:input.origin,spoolID:id)
            case .preprintedAlias(let pin):AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:pin.origin,spoolID:pin.spoolID,initialFreeQR:pin.scannedURL,expectedInputServerID:pin.serverID,expectedInputRowIdentity:pin.rowIdentity)
            case .location(let id):
                NativePlacementPage(model:model,origin:input.origin,spoolID:id,onRescan:{nfc.cancel();returnToRole(id)})
            case .shelf(let id):
                NativePlacementPage(model:model,origin:input.origin,spoolID:id,onRescan:{nfc.cancel();returnToRole(id)},initialShelf:true)
            case .intake(let intake):
                NativeIntakeWizard(model:model,input:intake,onVerified:{id in routeNewRoll(id)},onExisting:{id in routeExistingRoll(id)})
            case .pack(let id):
                NativePackSetup(model:model,input:PackSetupInput(origin:input.origin,spoolID:id),onComplete:{stage = .location(id)})
            case .label(let id):
                IntakeLabelPage(model:model,nfc:nfc,origin:input.origin,spoolID:id,onPool:{stage = .claim($0)},onSkip:{skipLabelToLocation(id)},onExisting:{other in if other==id || savedRole==nil{routeToSpool(other)}},onBack:{nfc.cancel();returnToRole(id)},preserveRole:savedRole?.spoolID==id)
            }
        }
    }
    private func hasPendingClaimForRole(_ id:Int)->Bool{
        model.onlinePoolEdits.contains(where:{$0.operation.action == .claimCarrier && $0.operation.fillID==id})
    }

    private func returnToRole(_ id:Int){
        if let pin=savedRole,pin.spoolID==id{stage = .savedRoleWait(pin)}
        else{stage = .scan}
    }
    private func routeExistingRoll(_ id:Int){
        guard input.origin==model.origin,let sid=model.verifiedServerID,!labelServerChanged,let row=model.mobileRow(id) else{return}
        let identity=model.savedEnrollmentContinuation(spoolID:id)?.rowIdentity ?? row.rowIdentity
        let pin=SavedRoleContinuation(origin:input.origin,serverID:sid,rowIdentity:identity,spoolID:id,newRole:false)
        savedRole=pin;stage = .savedRoleWait(pin)
    }
    private func routeNewRoll(_ id:Int){
        // Enrollment result already proves an irreversible, exact physical record. Never restart scanning.
        guard let result=model.verifiedEnrollmentResult,result.spoolID==id,result.origin==input.origin,let saved=model.savedEnrollmentContinuation(spoolID:id,draftID:result.draftID),saved.serverID==result.serverID else{return}
        let pin=SavedRoleContinuation(origin:result.origin,serverID:result.serverID,rowIdentity:saved.rowIdentity,spoolID:id,newRole:true)
        savedRole=pin;stage = .savedRoleWait(pin)
    }
    private func resumeSavedRole(_ pin:SavedRoleContinuation) async {
        guard savedRole==pin,!continuationChecking else{return};continuationChecking=true
        defer{continuationChecking=false}
        continuationNote=""
        for attempt in 0..<4 {
            guard savedRole==pin,model.origin==pin.origin,!Task.isCancelled else{return}
            if let sid=model.verifiedServerID,sid != pin.serverID{continuationNote="Server gewechselt. Keine neue Zuordnung.";return}
            if attempt>0{try? await Task.sleep(nanoseconds:500_000_000)}
            if !model.busy && !model.mutationBusy && !model.dataMutationBusy{await model.refresh(allowReplay:false)}
            guard savedRole==pin,model.origin==pin.origin,!Task.isCancelled else{return}
            guard model.verifiedServerID==pin.serverID,model.freshPhysical,!model.busy,!model.mutationBusy,!model.dataMutationBusy,
                  model.stock.filter({$0.id==pin.spoolID && $0.archived != true}).count==1,model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity,let state=model.carriers,
                  state.fixture==false,state.errors==[],state.carrierErrors==[] else{continue}
            let id=pin.spoolID
            if pin.claimedSetup != nil{stage = .stockShelf(pin);return}
            if hasPendingClaimForRole(id){stage = .label(id);return}
            if model.slots?.rows?.contains(where:{$0.id==id && ($0.rfidProtected || $0.nativeBambuTagged==true)})==true{stage = .guidedDetail(id);return}
            if model.aliasRequiresV2(id){stage = .guidedAliasReplacement(id);return}
            if stockShelfPermitted(pin) || exactPendingStockLocation(pin) || stockShelfUnassigned(pin){stage = .stockShelf(pin);return}
            if let c=state.carriers.first(where:{$0.currentFillID==id}){
                if c.active{
                    if !pin.newRole,let row=model.mobileRow(id){stage = .guidedRole(GuidedRoleInput(origin:pin.origin,serverID:pin.serverID,rowIdentity:row.rowIdentity,spoolID:id))}
                    else{stage = .location(id)}
                }
                else{stage = .setup(CarrierSetupInput(origin:pin.origin,spoolID:id,expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:pin.serverID))}
                return
            }
            if state.rows?.first(where:{$0.id==id})?.packageForm=="refill"{stage = .pack(id);return}
            if PlacementPolicy.offerExistingLabel(state:state,spoolID:id){stage = .label(id);return}
            continuationNote="Der nächste Schritt ist noch nicht sicher freigegeben. Dieselbe Rolle bleibt gespeichert.";return
        }
        continuationNote="Serverstand noch nicht sicher. Bitte dieselbe Rolle erneut prüfen."
    }
    private func routeCommittedClaim(_ value:CarrierSetupInput){
        guard value.origin==model.origin,value.origin==input.origin,let sid=value.expectedServerID,sid==model.verifiedServerID,
              let rowIdentity=value.expectedRowIdentity,model.mobileRow(value.spoolID)?.rowIdentity==rowIdentity,
              model.onlinePoolEdits.isEmpty, savedRole==nil || (savedRole?.spoolID==value.spoolID && savedRole?.rowIdentity==rowIdentity && savedRole?.serverID==sid) else{return}
        var pin=SavedRoleContinuation(origin:value.origin,serverID:sid,rowIdentity:rowIdentity,spoolID:value.spoolID,newRole:model.savedEnrollmentContinuation(spoolID:value.spoolID) != nil)
        pin.claimedSetup=value
        guard Self.claimMatches(pin,model:model) else{return}
        savedRole=pin;stage = .stockShelf(pin)
    }
    fileprivate static func claimMatches(_ pin:SavedRoleContinuation,model:Lager)->Bool {
        guard let setup=pin.claimedSetup else{return true}
        guard setup.expectedRowIdentity==pin.rowIdentity,setup.expectedServerID==pin.serverID,setup.origin==pin.origin,setup.spoolID==pin.spoolID,
              setup.expectedCarrierID != nil,model.onlinePoolEdits.isEmpty,let current=model.carriers?.carriers.first(where:{$0.currentFillID==pin.spoolID}) else{return false}
        return GuidedFinishPolicy.existingIdentityMatches(expectedServerID:setup.expectedServerID,expectedCarrierID:setup.expectedCarrierID,expectedEpoch:setup.expectedEpoch,expectedFillID:pin.spoolID,currentServerID:model.verifiedServerID,currentCarrier:current)
    }
    private func exactPendingStockLocation(_ pin:SavedRoleContinuation)->Bool {
        let jobs=model.queuedEdits.filter{$0.operation.spoolID==pin.spoolID}
        return jobs.count==1 && jobs.contains{$0.origin==pin.origin && $0.operation.serverID==pin.serverID && $0.operation.rowIdentity==pin.rowIdentity && Set($0.operation.changes.keys)==["location"]}
    }
    private func stockShelfUnassigned(_ pin:SavedRoleContinuation)->Bool {
        guard pin.origin==model.origin,pin.serverID==model.verifiedServerID,model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity,
              let row=model.slots?.rows?.first(where:{$0.id==pin.spoolID}),!row.archived,!row.rfidProtected,row.nativeBambuTagged != true else{return false}
        return row.localManualSlot==nil && row.manualBambuSlot==nil && model.slots?.slots.contains(where:{$0.spoolID==pin.spoolID})==false && model.currentBambuManual(pin.spoolID)==nil && model.currentBambuManualConflict(pin.spoolID)==nil
    }
    private func stockShelfPermitted(_ pin:SavedRoleContinuation)->Bool {
        guard pin.origin==model.origin,pin.serverID==model.verifiedServerID,model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity,
              !model.aliasRequiresV2(pin.spoolID),model.guidedShelfReady(spoolID:pin.spoolID),let row=model.slots?.rows?.first(where:{$0.id==pin.spoolID}) else{return false}
        let reported=model.slots?.slots.contains(where:{$0.spoolID==pin.spoolID})==true || row.manualBambuSlot != nil || model.currentBambuManual(pin.spoolID) != nil || model.currentBambuManualConflict(pin.spoolID) != nil
        return PlacementPolicy.shelfAllowed(row:row,mobile:model.mobileRow(pin.spoolID),reportedPlacement:reported,pending:model.hasShelfPendingWork(spoolID:pin.spoolID))
    }
    private func resumeOptionalLabel(_ pin:SavedRoleContinuation){
        guard savedRole==pin,stockShelfPermitted(pin),Self.claimMatches(pin,model:model) else{return}
        if let setup=pin.claimedSetup{stage = .setup(setup);return}
        let id=pin.spoolID
        if let c=model.carriers?.carriers.first(where:{$0.currentFillID==id}){
            if c.active{stage = .guidedRole(GuidedRoleInput(origin:pin.origin,serverID:pin.serverID,rowIdentity:pin.rowIdentity,spoolID:id))}
            else{stage = .setup(CarrierSetupInput(origin:pin.origin,spoolID:id,expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:pin.serverID))}
        }else if model.carriers?.rows?.first(where:{$0.id==id})?.packageForm=="refill"{stage = .pack(id)}
        else if PlacementPolicy.offerExistingLabel(state:model.carriers,spoolID:id){stage = .label(id)}
        else{stage = .guidedRole(GuidedRoleInput(origin:pin.origin,serverID:pin.serverID,rowIdentity:pin.rowIdentity,spoolID:id))}
    }
    private func pinGuidedServer()->Bool{
        guard input.origin==model.origin,model.freshPhysical,let sid=model.verifiedServerID,guidedServerID==nil || guidedServerID==sid else{return false}
        guidedServerID=sid;return true
    }
    private func routeGuidedRole(_ id:Int){
        guard pinGuidedServer(),let sid=guidedServerID,let row=model.mobileRow(id),model.stock.filter({$0.id==id && $0.archived != true}).count==1 else{return}
        let role=GuidedRoleInput(origin:input.origin,serverID:sid,rowIdentity:row.rowIdentity,spoolID:id)
        if model.aliasRequiresV2(id){
            stage = .guidedAliasReplacement(id);return
        }
        stage = .guidedRole(role)
        switch GuidedRolePage.route(model:model,role:role){
        case .pendingLabel:routeGuidedAction(role,.label)
        case .packagingFoil:break
        case .pendingCarrier:routeGuidedAction(role,.carrier)
        default:break
        }
    }
    private func routeGuidedAction(_ role:GuidedRoleInput,_ next:GuidedRoleAction){
        // Re-evaluate the exact physical role at the moment of navigation. The destination itself still validates before any write.
        guard role.origin==model.origin,role.serverID==model.verifiedServerID,model.freshPhysical,
              model.mobileRow(role.spoolID)?.rowIdentity==role.rowIdentity else{return}
        let plan=GuidedRolePage.route(model:model,role:role)
        let id=role.spoolID
        switch next{
        case .label:guard plan == .unbound || plan == .pendingLabel else{return};stage = .label(id)
        case .carrier:
            guard [.pendingCarrier,.packagingFoil,.inactiveCarrier].contains(plan) else{return}
            if let c=model.carriers?.carriers.first(where:{$0.currentFillID==id}){
                stage = .setup(CarrierSetupInput(origin:input.origin,spoolID:id,expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:role.serverID))
            }else if plan == .pendingCarrier{
                stage = .setup(CarrierSetupInput(origin:input.origin,spoolID:id))
            }
        case .stock:
            let pin=SavedRoleContinuation(origin:role.origin,serverID:role.serverID,rowIdentity:role.rowIdentity,spoolID:id,newRole:false)
            guard stockShelfUnassigned(pin) else{return}
            savedRole=pin;stage = .stockShelf(pin)
        case .placement:
            guard [.activeCarrier,.locationOnly].contains(plan) else{return};stage = .location(id)
        case .pack:guard plan == .refillPack else{return};stage = .pack(id)
        case .detail:guard plan == .protectedOriginal || plan == .activeCarrier || plan == .held else{return};stage = .guidedDetail(id)
        case .refill:
            guard plan == .activeCarrier,let c=model.carriers?.carriers.first(where:{$0.currentFillID==id && $0.active}),model.stock.first(where:{$0.id==id})?.remainingWeight==0 else{return}
            stage = .guidedRefill(RefillSetupInput(origin:input.origin,carrierID:c.id))
        case .aliasReplacement:
            guard [.activeCarrier,.packagingFoil,.inactiveCarrier].contains(plan) else{return};stage = .guidedAliasReplacement(id)
        case .originalPending:
            guard plan == .pendingOther || plan == .held else{return}
            if model.queuedEdits.contains(where:{$0.operation.spoolID==id && $0.status != .conflict}) || model.pending?.spoolID==id{stage = .location(id)}
            else{stage = .guidedRole(role)}
        }
    }
    private func routeToSpool(_ id:Int){
        if input.intent == .guided && savedRole==nil{routeGuidedRole(id);return}
        guard input.origin==model.origin,model.stock.contains(where:{$0.id==id && $0.archived != true}) else{returnToRole(id);return}
        nfc.cancel()
        if model.aliasRequiresV2(id){stage = .guidedAliasReplacement(id);return}
        if hasPendingClaimForRole(id){stage = .label(id);return}
        if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==id}) {
            if carrier.active {stage = .location(id)}
            else{stage = .setup(CarrierSetupInput(origin:input.origin,spoolID:id,expectedCarrierID:carrier.id,expectedEpoch:carrier.epoch,expectedServerID:model.verifiedServerID))}
        }else if PlacementPolicy.offerExistingLabel(state:model.carriers,spoolID:id){stage = .label(id)}
        else{stage = .location(id)}
    }
    private func skipLabelToLocation(_ id:Int){
        guard input.origin==model.origin,model.stock.contains(where:{$0.id==id && $0.archived != true}) else{returnToRole(id);return}
        nfc.cancel()
        if hasPendingClaimForRole(id){return}
        guard model.guidedShelfReady(spoolID:id,requiresNoCarrier:true) else{return}
        stage = .shelf(id)
    }
}

@MainActor private struct AssignmentScanPage:View {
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
    @State private var guidedChecking=false
    @State private var guidedRequest:UUID?
    @State private var guidedScanServer:String?
    @Environment(\.scenePhase) private var scenePhase
    private var guidedReady:Bool {
        intent != .guided || (model.freshPhysical && guidedScanServer != nil && model.verifiedServerID==guidedScanServer && !model.busy && !guidedChecking)
    }
    private var choices:[Spool] {
        model.stock.filter{spool in
            if let code=choiceCode,spool.filament?.articleNumber?.caseInsensitiveCompare(code) != .orderedSame{return false}
            return search.isEmpty || spool.hl.localizedCaseInsensitiveContains(search) || spool.title.localizedCaseInsensitiveContains(search)
        }
    }
    var body:some View {
        NavigationStack {
            List {
                if intent == .guided{
                    Section{
                        Text("Was liegt vor dir?").font(.title2.bold())
                        Text("Erst die physische Rolle erkennen. Die App prüft den aktuellen Serverstand und zeigt nur den passenden nächsten Schritt.").font(.caption)
                        if !guidedReady{Text("Serverstand wird geprüft. Keine Zuordnung gesendet.").font(.caption);Button("Serverstand prüfen"){Task{await refreshGuidedScan()}}.disabled(model.busy || guidedChecking)}
                        Button("Neue Rolle aufnehmen"){if guidedReady{onNew()}}.buttonStyle(.borderless).disabled(!guidedReady)
                    }
                }
                Section(intent == .newRoll ? "Freien HC-QR zuerst scannen":"Rolle erkennen"){
                    Button("QR / Barcode mit Kamera scannen"){awaitingNFC=false;nfc.cancel();cameraCode=nil;camera=true}.buttonStyle(.borderless).disabled(!guidedReady)
                    Button("NFC-Tag lesen"){nfc.cancel();awaitingNFC=true;nfc.read()} .buttonStyle(.borderless).disabled(!NFCController.available || !guidedReady)
                    TextField("HL- oder HC-ID eingeben",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Bekannte Rolle prüfen"){awaitingNFC=false;nfc.cancel();resolve(manual,cameraProof:false)}.buttonStyle(.borderless).disabled(!guidedReady)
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
            }.navigationTitle(intent == .guided ? "Geführter Assistent":(intent == .newRoll ? "Neue Rolle":"Rolle zuweisen / umsetzen"))
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){guidedRequest=nil;nfc.cancel();dismiss()}}}
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraCode{cameraCode=nil;resolve(raw,cameraProof:true)}}){CodeScanner{raw in cameraCode=raw;camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in guard awaitingNFC else{return};awaitingNFC=false;resolve(raw,cameraProof:false)}
        .task{if intent == .guided{await refreshGuidedScan()}}
        .onChange(of:scenePhase){phase in if intent == .guided,phase == .active{Task{await refreshGuidedScan()}}}
        .onChange(of:model.verifiedServerID){sid in
            guard intent == .guided,model.freshPhysical,let sid else{return}
            if guidedScanServer==nil{guidedScanServer=sid}
            else if guidedScanServer != sid{status="Serveridentität geändert. Assistent neu öffnen."}
        }
        .interactiveDismissDisabled(intent == .guided && guidedChecking)
        .onDisappear{guidedRequest=nil;if awaitingNFC{nfc.cancel()}}
    }
    private func spoolRow(_ spool:Spool)->some View {
        Button{if intent == .guided{resolveGuided(spool.hl,cameraProof:false)}else{onSpool(spool.id)}}label:{
            VStack(alignment:.leading,spacing:4){Text(spool.hl+" · "+spool.title).font(.headline);MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool));Text(spool.location ?? "Ort unbekannt").font(.caption)}
        }.buttonStyle(.borderless).disabled(!guidedReady)
    }
    private func refreshGuidedScan() async{
        guard !guidedChecking,!model.busy,let ep=model.endpoint else{return}
        let host=ep.origin.absoluteString
        guidedChecking=true;await model.refresh(allowReplay:false);guidedChecking=false
        guard host==model.origin,model.freshPhysical,let sid=model.verifiedServerID else{return}
        if guidedScanServer==nil{guidedScanServer=sid}
        else if guidedScanServer != sid{status="Serveridentität geändert. Assistent neu öffnen."}
    }
    private func resolveGuided(_ raw:String,cameraProof:Bool){
        guard guidedReady,let sid=guidedScanServer,let ep=model.endpoint else{status="Serverstand fehlt. Bitte zuerst prüfen.";return}
        let request=UUID(),host=model.origin
        guidedRequest=request;guidedChecking=true;choiceCode=nil;status=""
        Task{
            await model.refresh(allowReplay:false);guidedChecking=false
            guard guidedRequest==request,host==model.origin,model.verifiedServerID==sid,model.freshPhysical,let state=model.carriers else{status="Server oder Rolle nicht mehr eindeutig. Nichts geändert.";return}
            if model.aliasFresh,case .carrier(let ref)=ep.classify(raw){
                let alias=await model.aliasLookup(ref,host:host,serverID:sid)
                guard guidedRequest==request,host==model.origin,model.verifiedServerID==sid else{return}
                guard let alias=alias else{guidedRequest=nil;status="Alias-Serverbeleg fehlt. Keine alte Zuordnung verwenden.";return}
                if alias.status=="RETIRED"{guidedRequest=nil;status="Dieser QR wurde stillgelegt. Bitte den neuen aktuellen Aufkleber scannen.";return}
                if alias.status=="REPLACEMENT_PENDING" || (alias.status=="CURRENT" && (alias.generation ?? 0)>1){
                    guidedRequest=nil
                    guard let fill=alias.fillID,model.aliasCarrier(spoolID:fill)?.id==alias.stableCarrierID else{status="Rolle nicht eindeutig bestätigt.";return}
                    onSpool(fill);return
                }
                guard alias.status=="CURRENT" || alias.status=="RESERVED" else{guidedRequest=nil;status="QR nicht eindeutig oder frei.";return}
            }
            guidedRequest=nil
            let identity=RollInfoPolicy.resolve(raw,endpoint:ep,stock:model.stock,carriers:state)
            if cameraProof,case .carrier(let ref)=ep.classify(raw),let u=ep.carrierURL(ref),raw==u.absoluteString,
               let job=PlacementPolicy.exactPendingClaim(model.onlinePoolEdits,origin:host,serverID:sid,carrierID:ref,spoolID:nil),let fill=job.operation.fillID{
                onPool(PoolClaimInput(origin:host,hc:ref,scannedURL:u,preferredSpoolID:fill,expectedServerID:model.verifiedServerID));return
            }
            switch identity{
            case .spool(let id),.carrier(_,let id,_):onSpool(id)
            case .pack(_,let id,let consumed):
                if consumed{status="Dieses Refill wurde bereits übernommen. Bitte den aktuellen HC-QR der Rolle lesen."}else{onSpool(id)}
            case .freeCarrier(let ref):
                guard cameraProof,state.poolAvailable,let u=ep.carrierURL(ref),raw==u.absoluteString else{status="Ein freier QR muss mit der Kamera vom Aufkleber gelesen werden.";return}
                onPool(PoolClaimInput(origin:host,hc:ref,scannedURL:u,preferredSpoolID:nil,expectedServerID:model.verifiedServerID))
            case .unknown:
                if case .product(let code)=ep.classify(raw){choiceCode=code;showInventory=true;status="Artikel erkannt, noch keine physische Rolle. Passende vorhandene Rolle auswählen oder neu aufnehmen."}
                else{status="Keine eindeutige Rolle. Den genauen QR/HL-Code prüfen oder aus dem Bestand auswählen."}
            }
        }
    }
    private func resolve(_ raw:String,cameraProof:Bool){
        if intent == .guided{resolveGuided(raw,cameraProof:cameraProof);return}
        guard let ep=model.endpoint else{return}
        if model.aliasFresh,let sid=model.verifiedServerID,case .carrier(let ref)=ep.classify(raw){
            let host=model.origin,request=UUID()
            guidedRequest=request;guidedChecking=true
            Task{
                let a=await model.aliasLookup(ref,host:host,serverID:sid)
                guard guidedRequest==request,host==model.origin,model.verifiedServerID==sid else{return}
                guidedRequest=nil;guidedChecking=false
                guard let a=a else{status="Alias-Serverbeleg fehlt.";return}
                if a.status=="RETIRED"{status="Alter QR stillgelegt. Neuer QR erforderlich.";return}
                if a.status=="REPLACEMENT_PENDING" || (a.status=="CURRENT" && (a.generation ?? 0)>1){
                    guard let id=a.fillID,model.aliasCarrier(spoolID:id)?.id==a.stableCarrierID else{return};onSpool(id);return
                }
                resolveLegacy(raw,cameraProof:cameraProof)
            }
            return
        }
        resolveLegacy(raw,cameraProof:cameraProof)
    }
    private func resolveLegacy(_ raw:String,cameraProof:Bool){
        guard let ep=model.endpoint else{return}
        choiceCode=nil;let scan=ep.classify(raw)
        if cameraProof,case .carrier(let ref)=scan,let url=ep.carrierURL(ref),raw==url.absoluteString,
           let job=PlacementPolicy.exactPendingClaim(model.onlinePoolEdits,origin:model.origin,serverID:model.verifiedServerID,carrierID:ref,spoolID:nil),let fill=job.operation.fillID{
            onPool(PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:fill,expectedServerID:model.verifiedServerID));return
        }
        if let id=PlacementPolicy.resolvedSpool(scan,stock:model.stock,carriers:model.carriers){onSpool(id);return}
        switch scan {
        case .carrier(let ref):
            if let label=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=label.exactURL(ep),model.carriers?.poolAvailable==true {
                guard cameraProof,raw==url.absoluteString else{status="Freier HC-QR: bitte den aufgedruckten Code mit Kamera scannen.";return}
                // Do not infer this physical role from an unrelated earlier global scan.
                onPool(PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:nil,expectedServerID:model.verifiedServerID));return
            }
            status="Träger auf diesem Server nicht bekannt. Bestand aktualisieren."
        case .product(let code):choiceCode=code;showInventory=true;status="Artikelcode erkannt. Bitte die genaue physische Rolle auswählen."
        case .pack:status="Refill-Packung: zuerst über den wiederverwendbaren HC-Träger übernehmen."
        default:status="Keine eindeutige bekannte Rolle auf diesem Server."
        }
    }
}

@MainActor private struct GuidedRolePage:View {
    @ObservedObject var model:Lager
    let role:GuidedRoleInput
    let onAction:(GuidedRoleAction)->Void
    let onBack:()->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var kind:CarrierKindSnapshot?
    @MainActor static func route(model:Lager,role:GuidedRoleInput)->GuidedRoleRoute{
        guard role.origin==model.origin,role.serverID==model.verifiedServerID,model.mobileRow(role.spoolID)?.rowIdentity==role.rowIdentity,let ep=model.endpoint else{return .held}
        let pools=model.onlinePoolEdits.filter{$0.operation.fillID==role.spoolID}
        let attachments=model.onlineCarrierEdits.filter{$0.operation.fillID==role.spoolID}
        let pool=pools.count==1 && pools.first?.status == .uncertain && pools.first?.serverID==role.serverID
        let current=model.carriers?.carriers.first(where:{$0.currentFillID==role.spoolID})
        let attachment=attachments.count==1 && attachments.first.map{job in
            guard job.status == .uncertain,job.serverID==role.serverID else{return false}
            if job.operation.action == .issue{return current==nil || job.matchedReceipt?.carrierID==current?.id}
            return current?.id==job.operation.carrierRef && current?.epoch==job.operation.epoch
        }==true
        let other=(model.hasShelfPendingWork(spoolID:role.spoolID) && !pool && !attachment) || (pool && attachment) ||
            model.pending?.spoolID==role.spoolID || model.onlineBambuManualEdits.contains(where:{$0.spoolID==role.spoolID}) ||
            model.onlineRefillEdits.contains(where:{$0.operation.oldFillID==role.spoolID || $0.operation.newFillID==role.spoolID}) ||
            model.queuedEdits.contains(where:{$0.operation.spoolID==role.spoolID}) ||
            model.onlinePoolEdits.contains(where:{$0.operation.fillID != role.spoolID}) || model.onlineCarrierEdits.contains(where:{$0.operation.fillID != role.spoolID})
        return GuidedRolePolicy.classify(fresh:model.freshPhysical,stock:model.stock,spoolID:role.spoolID,endpoint:ep,slots:model.slots,carriers:model.carriers,pendingLabel:pool,pendingCarrier:attachment,pendingOther:other)
    }
    private var plan:GuidedRoleRoute{Self.route(model:model,role:role)}
    private var spool:Spool?{model.stock.first(where:{$0.id==role.spoolID && $0.archived != true})}
    private var ready:Bool{model.freshPhysical && role.serverID==model.verifiedServerID && !model.busy && !model.dataMutationBusy && !model.mutationBusy}
    var body:some View {
        NavigationStack{
            ScrollView{VStack(alignment:.leading,spacing:16){
                if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s));Text(RollInfoPolicy.weightDescription(s)).font(.caption)}
                if [.unbound,.inactiveCarrier,.packagingFoil,.activeCarrier,.refillPack].contains(plan), let row=model.slots?.rows?.first(where:{$0.id==role.spoolID}),row.localManualSlot==nil,row.manualBambuSlot==nil,model.slots?.slots.contains(where:{$0.spoolID==role.spoolID})==false,model.currentBambuManual(role.spoolID)==nil,model.currentBambuManualConflict(role.spoolID)==nil{
                    primary("Nur Bestand / Regal erfassen",.stock)
                }
                nextStep
                Button("Zurück zur Rollenauswahl",action:onBack).buttonStyle(.bordered)
            }.padding(20)}.navigationTitle("Nächster Schritt").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        }.task{await loadKind()}
         .onChange(of:scenePhase){phase in if phase == .active{Task{await model.refresh(allowReplay:false);await loadKind()}}}
    }
    private func loadKind() async{
        guard role.origin==model.origin,role.serverID==model.verifiedServerID else{return}
        let result=await model.readCarrierKind(spoolID:role.spoolID)
        guard role.origin==model.origin,role.serverID==model.verifiedServerID,result?.spoolID==role.spoolID,result?.rowIdentity==role.rowIdentity else{kind=nil;return}
        kind=result
    }
    private func primary(_ title:String,_ action:GuidedRoleAction)->some View {
        Button{onAction(action)}label:{Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large).disabled(!ready)
    }
    @ViewBuilder private var nextStep:some View{
        switch plan{
        case .pendingLabel:
            Text("QR-Zuordnung noch offen").font(.title2.bold());Text("Denselben vorgedruckten Aufkleber lesen. Keine neue ID.")
            primary("Denselben QR prüfen",.label)
        case .pendingCarrier:
            Text("Bestandsbestätigung steht aus").font(.title2.bold());Text("Der Originalvorgang wird geprüft. Keine zweite Anfrage.")
            primary("Vorgang fortsetzen",.carrier)
        case .pendingOther:
            Text("Ein Vorgang ist noch offen").font(.title2.bold());Text("Zuerst den bestehenden Vorgang klären, nicht erneut zuordnen.")
            if model.queuedEdits.contains(where:{$0.operation.spoolID==role.spoolID && $0.status != .conflict && $0.operation.changes["location"] != nil}) || model.pending?.spoolID==role.spoolID{primary("Denselben Ortsvorgang anzeigen",.originalPending)}else{Button("Serverbeleg erneut lesen"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.borderedProminent).disabled(model.busy || model.mutationBusy || model.dataMutationBusy);Text("Bei einem anderen offenen Vorgang erst dessen Original im Vorgangsbereich aufrufen; diese Rolle bleibt unverändert.").font(.caption)}
        case .protectedOriginal:
            Text("Original-Bambu-RFID geschützt").font(.title2.bold());Text("Keine manuelle RFID- oder Druckerzuordnung. Details und freigegebene Beschreibung ansehen.")
            primary("Rollen-Info / Spulentyp",.detail)
        case .unbound:
            Text("Rolle erfasst, QR noch nicht zugeordnet").font(.title2.bold());Text("Vorhandenen freien QR scannen oder exakten HC-Code eingeben. Danach Verpackungszustand und Lagerort.")
            primary("QR-Etikett zuordnen",.label)
        case .packagingFoil:
            Text("Noch eingeschweißt").font(.title2.bold());Text("Gleiche HC-ID, QR auf Folie. Erst nach Auspacken optional NFC und Aktivierung.")
            primary("Verpackung / Etikett fortsetzen",.carrier)
            Button("QR auf Folie ersetzen"){onAction(.aliasReplacement)}.buttonStyle(.bordered).disabled(!ready)
        case .inactiveCarrier:
            Text("Etikett bereits zugeordnet").font(.title2.bold());Text("Noch eingeschweißt oder ausgepackt? Den echten Zustand bestätigen; keine neue ID.")
            primary("Verpackungszustand wählen",.carrier)
        case .activeCarrier:
            Text("Träger aktiv").font(.title2.bold())
            if spool?.remainingWeight==0{
                Text("Rolle leer. Stilllegung ist derzeit nicht serverseitig freigegeben.")
                if let kind,kind.serverID==role.serverID,kind.spoolID==role.spoolID,kind.carrierKind == .reusable{
                    Button("Refill prüfen"){
                        Task{await loadKind();if self.kind?.carrierKind == .reusable,ready{onAction(.refill)}}
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!ready)
                }
            }
            primary("Lagerort / Drucker zuweisen oder freigeben",.placement)
            Button("QR/NFC fehlt oder beschädigt"){onAction(.detail)}.buttonStyle(.bordered).disabled(!ready)
            Button("Neuen QR verwenden / noch eingeschweißt"){onAction(.aliasReplacement)}.buttonStyle(.bordered).disabled(!ready)
            Text(model.aliasFresh && model.aliasCanBegin(spoolID:role.spoolID) ? "Neuer QR mit ausdrücklicher physischer Bestätigung möglich.":"QR-Wechsel noch nicht serverseitig freigegeben. Ein aktiver HC wird nicht automatisch auf Verpackungsfolie zurückgesetzt.").font(.caption).foregroundStyle(.secondary)
        case .refillPack:
            Text("Refill-Packung bereit").font(.title2.bold());Text("Nur vorhandener RP-QR, kein NFC. Die Packung bleibt dieselbe.")
            primary("Refill-Etikett / Lagerort",.pack)
        case .locationOnly:
            Text("Rolle hat einen gemeldeten Standort").font(.title2.bold());Text("Nur den aktuell freigegebenen Ort oder Druckerplatz prüfen.")
            primary("Ort / Freigabe prüfen",.placement)
        case .held:
            Text("Rolle derzeit nicht eindeutig freigegeben").font(.title2.bold())
            Text("Serverstand oder physische Zuordnung unklar. Keine neue ID oder Ortsänderung.")
            Button("Serverstand prüfen"){Task{await model.refresh(allowReplay:false);await loadKind()}}.buttonStyle(.borderedProminent).disabled(model.busy || model.mutationBusy || model.dataMutationBusy)
            if ready{Button("Rollen-Info ansehen"){onAction(.detail)}.buttonStyle(.bordered)}
        }
    }
}
private struct NativePlacementPage:View {
    @ObservedObject var model:Lager
    let origin:String
    let spoolID:Int
    let onRescan:()->Void
    var initialShelf=false
    var stockPin:SavedRoleContinuation?=nil
    var onNextRoll:(()->Void)?=nil
    var onOptionalLabel:(()->Void)?=nil
    private var requiresNoCarrier:Bool{initialShelf && stockPin==nil}
    private var stockPinMatches:Bool{
        guard let pin=stockPin else{return true}
        return pin.origin==model.origin && pin.serverID==model.verifiedServerID && pin.spoolID==spoolID && model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity && !model.aliasRequiresV2(spoolID) && NativeAssignmentWizard.claimMatches(pin,model:model)
    }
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
        origin==model.origin && stockPinMatches && !saving && !checkingLocation && model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:requiresNoCarrier)
    }
    private var hasReportedPlacement:Bool{model.slots?.slots.contains(where:{$0.spoolID==spoolID})==true || row?.manualBambuSlot != nil || model.currentBambuManual(spoolID) != nil || model.currentBambuManualConflict(spoolID) != nil}
    private var current:Slot?{guard let state=model.slots else{return nil};return PlacementPolicy.currentLocalSlot(state:state,spoolID:spoolID)}
    private var targets:[Slot]{guard fresh,let state=model.slots else{return []};return PlacementPolicy.eligibleTargets(state:state,spoolID:spoolID)}
    private var shelfAllowed:Bool{shelfFresh && PlacementPolicy.shelfAllowed(row:row,mobile:model.mobileRow(spoolID),reportedPlacement:hasReportedPlacement,pending:model.hasShelfPendingWork(spoolID:spoolID))}
    private var shelfChoices:[String]{Array(Set(["Regal","Lager"]+model.stock.compactMap(\.location))).filter(PlacementPolicy.ordinaryShelf).sorted()}
    private var hasOwnLocationPending:Bool {
        model.pending?.spoolID==spoolID || model.queuedEdits.contains(where:{$0.operation.spoolID==spoolID && $0.operation.changes["location"] != nil})
    }
    private var locationVerified:Bool {
        if let key=desiredSlot{return GuidedFinishPolicy.slotVerified(fresh:fresh,state:model.slots,spoolID:spoolID,slot:key)}
        if let value=desiredShelf{return GuidedFinishPolicy.shelfVerified(fresh:shelfFresh,reportedPlacement:hasReportedPlacement,eligible:row?.eligible==true,pending:model.hasShelfPendingWork(spoolID:spoolID),stockLocation:spool?.location,mobileLocation:model.mobileRow(spoolID)?.fields.location,expected:value)}
        return false
    }
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                identity
                if !stockPinMatches {shelfOnlyHoldPage}
                else if locationVerified {summary}
                else if desiredSlot != nil || desiredShelf != nil || hasOwnLocationPending {pendingPage}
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
        .task{
            if let job=model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.operation.serverID==model.verifiedServerID && $0.operation.changes.count==1 && $0.operation.changes["location"] != nil && (stockPin==nil || $0.operation.rowIdentity==stockPin?.rowIdentity)}),let value=job.operation.changes["location"]?.value{desiredShelf=value}
            if stockPin==nil,let job=model.pending,job.spoolID==spoolID,job.serverID==model.verifiedServerID,job.operation.action == .assign{desiredSlot=job.operation.slot}
            await refreshShelfOnly()
        }
    }
    private func refreshShelfOnly() async {
        if initialShelf{shelfConfirmed=false}
        await checkLocationReadOnly()
        if initialShelf {
            if shelfAllowed {if !showShelf && shelf.isEmpty{shelf=spool?.location ?? (stockPin==nil ? "":"Regal")};showShelf=true}
            else{showShelf=false;shelfConfirmed=false}
        }
    }
    private func checkLocationReadOnly() async {
        guard !checkingLocation,!saving,origin==model.origin else{return}
        guard GuidedIntakeRecoveryPolicy.needsLocationRead(shelfAllowed:shelfAllowed,reportedPlacement:hasReportedPlacement,verifiedFresh:model.freshPhysical && model.verifiedServerID != nil) else{return}
        checkingLocation=true
        defer{checkingLocation=false}
        if initialShelf && model.hasShelfPendingWork(spoolID:spoolID){await model.refresh(allowReplay:false);return}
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
            if model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:requiresNoCarrier),PlacementPolicy.shelfAllowed(row:row,mobile:model.mobileRow(spoolID),reportedPlacement:hasReportedPlacement,pending:model.hasShelfPendingWork(spoolID:spoolID)){return}
            if hasReportedPlacement && model.freshPhysical && model.verifiedServerID != nil{return}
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
                guard stockPinMatches else{return};saving=true;Task{await model.retryGuidedLocation(job);saving=false;await refreshShelfOnly()}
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
        guard shelfAllowed,model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:requiresNoCarrier),shelfConfirmed,PlacementPolicy.ordinaryShelf(shelf),let spool=spool,model.mobileRow(spoolID)==mobile,mobile.allows(.location),current==nil,!hasReportedPlacement,row?.eligible==true else{message="Lagerfreigabe geändert. Kein Standort gespeichert.";return}
        let value=shelf
        if mobile.fields.location==value && spool.location==value{desiredShelf=value;return}
        saving=true;let input=model.editInput(spool),fields=MobileFields(location:value,comment:mobile.fields.comment,lotNumber:mobile.fields.lotNumber)
        desiredShelf=value;message=""
        Task{guard stockPinMatches else{saving=false;desiredShelf=nil;return};let ok=await model.queueEdit(input,proposed:fields,guidedOnly:true,requiresNoCarrier:requiresNoCarrier);saving=false;if !ok{desiredShelf=nil;message="Lagerort nicht gespeichert. Serverstand prüfen."}}
    }
    private var readonlyPage:some View {
        NativeBambuManualPage(model:model,origin:origin,spoolID:spoolID,onRelease:{showReadOnly=false},onBack:{showReadOnly=false})
    }
    private var pendingPage:some View {VStack(alignment:.leading,spacing:16){
        Text("Standort wird geprüft").font(.title2.bold());Text("Erst nach exakter Serverbestätigung ist die Zuordnung fertig.")
        if requiresNoCarrier,!model.guidedShelfReady(spoolID:spoolID,excludingQueuedID:model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.requiresNoCarrier==true})?.id,requiresNoCarrier:true){
            Text("QR- oder Rollenfreigabe nicht mehr eindeutig. Der Regalvorgang bleibt offen; kein Druckerplatz wird angeboten.").font(.caption).foregroundStyle(.orange)
        }
        big("Serverstand erneut prüfen"){Task{await model.refresh(allowReplay:false)}}.disabled(saving)
        if let job=model.queuedEdits.first(where:{$0.operation.spoolID==spoolID && $0.status != .conflict && $0.operation.changes.count==1 && $0.operation.changes["location"] != nil && (stockPin==nil || $0.operation.rowIdentity==stockPin?.rowIdentity)}),desiredShelf != nil{
            Button("Denselben Lagerort-Vorgang prüfen"){guard stockPinMatches else{return};saving=true;Task{guard stockPinMatches else{saving=false;return};await model.retryGuidedLocation(job);saving=false}}.buttonStyle(.bordered).disabled(saving || (requiresNoCarrier && job.requiresNoCarrier != true) || !model.guidedShelfReady(spoolID:spoolID,excludingQueuedID:job.id,requiresNoCarrier:requiresNoCarrier || job.requiresNoCarrier==true))
        }
        if stockPin==nil,let original=model.pending,original.spoolID==spoolID,original.serverID==model.verifiedServerID{
            Button("Denselben Vorgang prüfen"){guard model.pending?.operation.operationID==original.operation.operationID,!saving else{return};saving=true;Task{await model.retryPending();saving=false}}.buttonStyle(.bordered).disabled(saving || model.busy || model.mutationBusy || model.dataMutationBusy)
        }
        if model.pending==nil && !model.queuedEdits.contains(where:{$0.operation.spoolID==spoolID}){Button(initialShelf ? "Zurück zur Rollenauswahl":"Zurück zur Ortswahl"){desiredSlot=nil;desiredShelf=nil;showShelf=false;if initialShelf{onRescan()}}.buttonStyle(.bordered)}
    }}
    private var summary:some View {VStack(alignment:.leading,spacing:15){
        Label(stockPin==nil ? "Standort zentral bestätigt":"Im Bestand / Lagerort bestätigt",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
        if let slot=desiredSlot,let c=current,c.slot==slot{Text(c.display).font(.headline);Text("Native Spoolman-Projektion: "+(c.nativeDBProjectionStatus ?? "unbekannt")).font(.caption)}
        if let value=desiredShelf{Text(value).font(.headline)}
        if let s=spool,let grams=s.remainingWeight {Text((s.extra?.decodedRemainingProvenance=="user_estimate" ? "Geschätzter Rest: ":"Erfasster Rest: ")+String(format:"%.0f g",grams))}
        Text("Keine Druckerbefehle gesendet.").font(.caption)
        big(stockPin==nil ? "Fertig":"Nächste Rolle"){
            guard locationVerified,!saving else{return};saving=true
            Task{await model.finishGuidedEvidenceForCompletedRole(spoolID);saving=false
                guard locationVerified,stockPinMatches else{return}
                model.finishEnrollmentContinuation(spoolID:spoolID)
                if let onNextRoll=onNextRoll{onNextRoll()}else{dismiss()}
            }
        }.disabled(saving)
        if stockPin != nil,let onOptionalLabel=onOptionalLabel{
            Text("QR und NFC sind freiwillig. Dieselbe Rolle bleibt gespeichert.").font(.caption)
            Button("QR/NFC jetzt fertigstellen",action:onOptionalLabel).buttonStyle(.bordered).disabled(saving || !locationVerified)
        }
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
    var preserveRole=false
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
                        if preserveRole{Text("Die aktuell gespeicherte Rolle bleibt ausgewählt. Bitte ihren eigenen Aufkleber prüfen.").font(.caption)}else{Button("Zu dieser vorhandenen Rolle wechseln"){openConflictingRole(conflict)}.buttonStyle(.borderedProminent).disabled(checking || model.busy || !model.onlinePoolEdits.isEmpty)}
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
        guard !preserveRole,activePage,!checking,!model.busy,!hasRolePendingClaim,model.onlinePoolEdits.isEmpty,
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
            activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID,manualEntry:true,manualBinding:binding,expectedServerID:model.verifiedServerID))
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
                activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID,expectedServerID:model.verifiedServerID))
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
            activePage=false;onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:canonical,preferredSpoolID:spoolID,expectedServerID:model.verifiedServerID))
        }
    }
}
