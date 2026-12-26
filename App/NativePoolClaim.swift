import SwiftUI
import PhotosUI
import UIKit

struct PoolClaimInput:Identifiable {
    let id=UUID()
    let origin:String
    let hc:String
    let scannedURL:URL
    let preferredSpoolID:Int?
    var manualEntry:Bool=false
    var manualBinding:ManualPoolClaimBinding?=nil
    var expectedServerID:String?=nil
    var reviewedLabelPin:ReviewedLabelPin?=nil
}
private struct PoolExistingReview:Identifiable {let id:Int;let rowIdentity:String;let serverID:String}
struct NativePoolClaim:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:PoolClaimInput
    var onContinueCarrier:((CarrierSetupInput)->Void)?=nil
    var onExistingBound:((AliasReplacementInput)->Void)?=nil
    var onStored:((Int)->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var chosenID:Int?
    @State private var physicalIntent:IntakePhysicalRoleIntent = .undecided
    @State private var selectedRowIdentity:String?
    @State private var existingReview:PoolExistingReview?
    @State private var reviewVerifiedID:Int?
    @State private var reviewResumePin:PoolExistingReview?
    @State private var existingAlias:AliasReplacementInput?
    @State private var confirming=false
    @State private var autoPoolAttempted:String?
    @State private var autoPoolChecking=false
    @State private var autoResumePool:PendingPool?
    @State private var busy=false
    @State private var setup:CarrierSetupInput?
    @State private var locationEditor:MobileEditorInput?
    @State private var search=""
    @State private var photo:PhotosPickerItem?
    @State private var poolPhotoTicket=UUID()
    @State private var poolPhotoTask:Task<Void,Never>?
    @State private var camera=false
    @State private var photoBytes:Data?
    @State private var readingPhoto=false
    @State private var photoStatus=""
    @State private var enrollment:IntakeWizardInput?
    @State private var linkedDraftID:UUID?
    @State private var wizardVerifiedID:Int?
    @State private var verifiedEnrollmentPin:VerifiedEnrollmentResult?
    @State private var checkingVerifiedEnrollment=false
    private var manualScopeMatches:Bool {
        guard let expected=input.expectedServerID ?? input.manualBinding?.serverID,model.verifiedServerID==expected else{return false}
        if let review=input.reviewedLabelPin {guard input.preferredSpoolID==review.spoolID,input.origin==review.origin,model.reviewedLabelIdentityMatches(review) else{return false}}
        guard input.manualEntry else{return true}
        guard let pin=input.manualBinding else{return false}
        return pin.serverID==model.verifiedServerID && pin.spoolID==input.preferredSpoolID && pin.carrierID==input.hc && pin.canonicalURL==input.scannedURL
    }
    private var manualBindingMatches:Bool {
        guard input.reviewedLabelPin==nil || manualScopeMatches else{return false}
        guard input.manualEntry else{return true}
        guard manualScopeMatches,let pin=input.manualBinding,let ep=model.endpoint,let state=model.carriers else{return false}
        return pin.matches(serverID:model.verifiedServerID,spoolID:pin.spoolID,rowIdentity:model.mobileRow(pin.spoolID)?.rowIdentity,endpoint:ep,state:state)
    }
    private var automaticPoolJob:PendingPool?{
        guard let id=input.preferredSpoolID ?? chosenID else{return nil}
        let jobs=model.onlinePoolEdits.filter{$0.origin==input.origin && $0.operation.action == .claimCarrier &&
            $0.operation.carrierRef==input.hc && $0.operation.fillID==id && $0.status == .uncertain && $0.matchedReceipt != nil &&
            (input.manualBinding==nil || input.manualBinding?.serverID==$0.serverID)}
        return jobs.count==1 ? jobs.first:nil
    }
    private var autoPoolRecoveryKey:String?{scenePhase == .active && !busy ? automaticPoolJob?.id:nil}
    private var bound:Carrier? {model.carriers?.carriers.first(where:{$0.id==input.hc})}
    private var boundConflict:Bool {
        guard let carrier=bound else{return false}
        return !PlacementPolicy.boundMatchesSelection(boundFillID:carrier.currentFillID,preferredSpoolID:input.preferredSpoolID,selectedSpoolID:chosenID)
    }
    private var pendingClaim:PendingPool? {
        guard let job=PlacementPolicy.exactPendingClaim(model.onlinePoolEdits,origin:input.origin,serverID:model.verifiedServerID,carrierID:input.hc,spoolID:input.preferredSpoolID ?? chosenID),
              let fill=job.operation.fillID,PlacementPolicy.boundMatchesSelection(boundFillID:fill,preferredSpoolID:input.preferredSpoolID,selectedSpoolID:chosenID) else{return nil}
        return job
    }
    private var available:[Spool] {
        let ids=PhysicalRoleIntakePolicy.visibleExistingIDs(stock:model.stock)
        return model.stock.filter{ids.contains($0.id) && (input.preferredSpoolID==nil || input.preferredSpoolID==$0.id) &&
            (search.isEmpty || $0.hl.localizedCaseInsensitiveContains(search) || $0.title.localizedCaseInsensitiveContains(search))}
    }
    private var selected:Spool? {
        guard physicalIntent == .existing,let id=chosenID,let pin=selectedRowIdentity,model.mobileRow(id)?.rowIdentity==pin,model.eligiblePoolSpool(id) else{return nil}
        return available.first(where:{$0.id==id}) ?? model.stock.first(where:{$0.id==id})
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(input.manualEntry ? "Eingegebener vorgedruckter HC-Code":"Gelesener vorgedruckter HC-QR") {Text(input.hc).font(.headline);Text(input.manualEntry ? "Noch keine Zuordnung. Gedruckten Aufkleber und Rolle physisch prüfen.":"Noch keine Zuordnung durch den Scan allein.").font(.caption)}
                if input.origin != model.origin || !manualScopeMatches{Text("Server oder eingegebener Code nicht mehr eindeutig. Denselben Code erneut prüfen.")}
                else if boundConflict{conflictSection}
                else if let job=pendingClaim{pendingSection(job)}
                else if !model.onlinePoolEdits.isEmpty{Text("Anderer Etikettvorgang offen. Kein neuer QR und keine zweite Zuordnung.")}
                else if input.manualEntry,!manualBindingMatches{Text("Eingegebener QR oder Rolle nicht mehr exakt frei. Falls der Code bereits an der Rolle ist, mit Kamera scannen. Nichts geändert.").foregroundStyle(.orange)}
                else if let carrier=bound{boundSection(carrier)}
                else if let pin=verifiedEnrollmentPin,selected==nil{
                    Section("Rolle bereits gespeichert"){Text("HL-"+String(format:"%06d",pin.spoolID));Text("Derselbe QR und dieselbe Rolle bleiben erhalten. Keine weitere Aufnahme beginnen.").font(.caption);Button("Dieselbe Rolle weiterführen"){Task{await resumeVerifiedEnrollment(pin)}}.buttonStyle(.borderedProminent).disabled(checkingVerifiedEnrollment || busy);if checkingVerifiedEnrollment{ProgressView("Rolle und QR werden geprüft")}}
                }
                else if selected != nil {stockSection}
                else if let id=input.preferredSpoolID{waitingSection(id)}
                else if physicalIntent == .existing{stockSection;Section{Button("Absicht erneut wählen"){physicalIntent = .undecided;chosenID=nil;selectedRowIdentity=nil}.buttonStyle(.borderless)}}
                else if physicalIntent == .additional{newRollSection;Section{Button("Es ist doch eine vorhandene Rolle"){chooseExisting()}.buttonStyle(.borderless)}}
                else{poolIntentQuestion}
                if autoPoolChecking{ProgressView("QR-Zuordnung wird automatisch gelesen")}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            }.formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Rolle zuordnen")
                .toolbar{
                    ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                    ToolbarItem(placement:.cancellationAction){Button("Schließen"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}.disabled(busy)}
                }
        }
        .onAppear{if let id=input.preferredSpoolID{physicalIntent = .existing;chosenID=id;selectedRowIdentity=input.reviewedLabelPin?.mobileRowIdentity ?? model.mobileRow(id)?.rowIdentity}}
        .task(id:model.verifiedServerID){
            guard verifiedEnrollmentPin==nil,input.preferredSpoolID==nil,manualScopeMatches,let key=draftLinkKey,
                  let linked=UserDefaults.standard.string(forKey:key),let draft=UUID(uuidString:linked),
                  let pin=model.savedEnrollmentContinuations.first(where:{$0.draftID==draft && $0.serverID==input.expectedServerID && $0.origin==input.origin}),
                  model.savedEnrollmentContinuations.filter({$0.draftID==draft}).count==1 else{return}
            linkedDraftID=pin.draftID;physicalIntent = .existing;chosenID=pin.spoolID
            let result=VerifiedEnrollmentResult(origin:pin.origin,serverID:pin.serverID,draftID:pin.draftID,spoolID:pin.spoolID)
            verifiedEnrollmentPin=result
            await resumeVerifiedEnrollment(result)
        }
        .task(id:autoPoolRecoveryKey){await autoRecoverPool()}
        .onChange(of:model.verifiedServerID){sid in
            if sid==input.expectedServerID,let id=input.preferredSpoolID,chosenID==id,selectedRowIdentity==nil{selectedRowIdentity=model.mobileRow(id)?.rowIdentity}
        }

        .onChange(of:scenePhase){phase in if phase != .active{autoPoolAttempted=nil}else{resumePoolIfReady()}}
        .onChange(of:automaticPoolJob?.id){id in
            if id != nil{autoResumePool=automaticPoolJob}
            else{resumePoolIfReady()}
        }
        .onChange(of:model.dataMutationBusy){_ in resumePoolIfReady()}
        .onChange(of:model.busy){_ in resumePoolIfReady()}
        .sheet(item:$existingAlias){value in AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:value.origin,spoolID:value.spoolID,initialFreeQR:value.scannedURL,expectedInputServerID:value.serverID,expectedInputRowIdentity:value.rowIdentity)}
        .sheet(item:$existingReview,onDismiss:resumeExistingReview){pin in
            NativeInventoryReview(model:model,origin:input.origin,initialSpoolID:pin.id,expectedServerID:pin.serverID,expectedRowIdentity:pin.rowIdentity,onConfirmedExisting:{id in
                guard id==pin.id,model.verifiedServerID==pin.serverID else{return};reviewResumePin=pin;reviewVerifiedID=id;existingReview=nil
            })
        }
        .sheet(item:$setup){value in NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:value.origin,intent:.placement,carrierSetup:value))}
        .sheet(item:$locationEditor){value in NativeMobileEditor(model:model,nfc:nfc,input:value)}
        .sheet(isPresented:$camera,onDismiss:{if let bytes=photoBytes{photoBytes=nil;processPhoto(bytes)}}){ManufacturerPhotoCamera{data in photoBytes=data;camera=false}}
        .sheet(item:$enrollment,onDismiss:resumeAfterEnrollment){value in NativeIntakeWizard(model:model,input:value,onVerified:{id in
            guard let result=model.verifiedEnrollmentResult,result.spoolID==id,result.draftID==linkedDraftID,result.origin==input.origin,result.serverID==input.expectedServerID else{return}
            wizardVerifiedID=id;verifiedEnrollmentPin=result;physicalIntent = .existing;chosenID=id;enrollment=nil
        },onExisting:{id in reviewVerifiedID=id;enrollment=nil},onDraftChoice:{draft in bindChosenDraft(draft)},acceptVerified:{result in
            result.draftID==linkedDraftID && result.origin==input.origin && result.serverID==input.expectedServerID && manualScopeMatches && draftLinkKey.flatMap{UserDefaults.standard.string(forKey:$0)}==result.draftID.uuidString
        })}
        .onChange(of:photo){item in
            invalidatePoolPhoto();guard let item=item,physicalIntent == .additional,manualScopeMatches,enrollment==nil else{return}
            let ticket=poolPhotoTicket;readingPhoto=true;photoStatus="Foto wird geladen"
            poolPhotoTask=Task{
                do{let data=try await item.loadTransferable(type:Data.self)
                    guard poolPhotoCurrent(ticket),photo==item else{return}
                    guard let data=data else{readingPhoto=false;photoStatus="Foto konnte nicht geladen werden. Erneut auswählen oder manuell fortfahren.";return}
                    await processPoolPhoto(data,ticket:ticket)
                }catch{guard poolPhotoCurrent(ticket) else{return};readingPhoto=false;photoStatus="Foto konnte nicht geladen werden. Erneut auswählen."}
            }
        }
        .onDisappear{invalidatePoolPhoto()}
        .confirmationDialog("Genau diese Rolle mit diesem QR verbinden?",isPresented:$confirming,titleVisibility:.visible){
            Button("Physische Zuordnung bestätigen"){
                guard !busy,physicalIntent == .existing,manualBindingMatches,let id=selected?.id,let rowPin=selectedRowIdentity,input.origin==model.origin,let sid=model.verifiedServerID,!boundConflict,
                      PlacementPolicy.boundMatchesSelection(boundFillID:id,preferredSpoolID:input.preferredSpoolID,selectedSpoolID:chosenID) else{return}
                busy=true
                Task{
                    await model.refresh(allowReplay:false)
                    guard scenePhase == .active,physicalIntent == .existing,manualBindingMatches,input.origin==model.origin,model.verifiedServerID==sid,model.mobileRow(id)?.rowIdentity==rowPin,model.freshPhysical,!boundConflict,model.onlinePoolEdits.isEmpty,currentDraftLinkMatchesRole(id,rowIdentity:rowPin) else{
                        busy=false;photoStatus="Serverstand oder Rolle geändert. Derselbe QR bleibt erhalten.";return
                    }
                    if input.manualEntry,bound==nil {
                        guard let ep=model.endpoint,let state=model.carriers,PlacementPolicy.manualReservedLabel(input.hc,endpoint:ep,state:state)==input.scannedURL else{
                            busy=false;photoStatus="Eingegebener HC-Code nicht mehr frei. Nichts geändert.";return
                        }
                    }
                    if bound==nil,let review=input.reviewedLabelPin,!model.reviewLabelAllowed(review){busy=false;photoStatus="Bestätigte Rolle nicht mehr frei. Keine Zuordnung gesendet.";return}
                    if bound==nil{await model.claimPool(hc:input.hc,spoolID:id,scan:input.scannedURL,confirmed:true,physicalIntent:physicalIntent,manualBinding:input.manualBinding)}
                    busy=false;continueExactClaim(id,serverID:sid)
                }
            }
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Ich habe genau diese eigene physische Rolle und diesen HC-Aufkleber vor mir. Keine geschützte Originalrolle oder Refill-Packung. Die Zuordnung bleibt bis zur Aktivierung inaktiv.")}
        .interactiveDismissDisabled(busy)
    }
    private func autoRecoverPool() async{
        guard let key=autoPoolRecoveryKey,autoPoolAttempted != key,let job=automaticPoolJob else{return}
        autoPoolAttempted=key;autoPoolChecking=true;autoResumePool=job
        defer{autoPoolChecking=false;resumePoolIfReady()}
        for _ in 0..<8{
            guard !Task.isCancelled,scenePhase == .active,input.origin==model.origin,automaticPoolJob?.id==job.id else{return}
            if !model.busy,!model.dataMutationBusy,!model.mutationBusy{
                await model.recheckPoolReadOnly(job);return
            }
            try? await Task.sleep(nanoseconds:500_000_000)
        }
        photoStatus="Bestandsprüfung wartet auf einen laufenden Vorgang. Keine neue Zuordnung gesendet."
    }
    private func resumePoolIfReady(){
        guard scenePhase == .active,!busy,!model.busy,!model.dataMutationBusy,let job=autoResumePool,
              !model.onlinePoolEdits.contains(where:{$0.id==job.id}),let id=job.operation.fillID,
              input.origin==model.origin,model.verifiedServerID==job.serverID else{return}
        autoResumePool=nil;continueExactClaim(id,serverID:job.serverID)
    }
    private func currentDraftLinkMatchesRole(_ id:Int,rowIdentity:String)->Bool {
        guard let key=draftLinkKey else{return false}
        guard let stored=UserDefaults.standard.string(forKey:key) else{return linkedDraftID==nil}
        guard let draft=linkedDraftID,UUID(uuidString:stored)==draft,chosenID==id,
              selectedRowIdentity==rowIdentity,model.mobileRow(id)?.rowIdentity==rowIdentity,
              !model.onlineEnrollments.contains(where:{$0.draftID==draft}),!model.onlineV5Edits.contains(where:{$0.draftID==draft}) else{return false}
        let pins=model.savedEnrollmentContinuations.filter{$0.draftID==draft}
        return pins.isEmpty || (pins.count==1 && pins.first?.spoolID==id && pins.first?.rowIdentity==rowIdentity)
    }
    private func continueExactClaim(_ id:Int,serverID:String){
        guard manualScopeMatches,input.origin==model.origin,model.verifiedServerID==serverID,model.freshPhysical,model.onlinePoolEdits.isEmpty,
              !boundConflict,bound?.currentFillID==id,let row=model.mobileRow(id),selectedRowIdentity==nil || selectedRowIdentity==row.rowIdentity else{return}
        if let c=bound,let ep=model.endpoint,let state=model.carriers,
           let exact=PlacementPolicy.exactBoundLabel(raw:input.scannedURL.absoluteString,endpoint:ep,stock:model.stock,state:state),
           exact.spoolID==id,exact.carrierID==c.id,exact.epoch==c.epoch {
            // The HC-to-draft key is the only durable association before this exact, committed claim.
            if let key=draftLinkKey,let raw=UserDefaults.standard.string(forKey:key){
                let persistent=linkedDraftID.flatMap{model.savedEnrollmentContinuation(spoolID:id,draftID:$0)}
                let expectedRow=persistent?.rowIdentity ?? selectedRowIdentity
                let expectedSpool=persistent?.spoolID ?? chosenID
                let pendingDraft=linkedDraftID.map{draft in model.onlineEnrollments.contains(where:{$0.draftID==draft}) || model.onlineV5Edits.contains(where:{$0.draftID==draft})} ?? true
                guard model.freshPhysical,GuidedIntakeRecoveryPolicy.clearClaimedDraftLink(stored:UUID(uuidString:raw),selected:linkedDraftID,expectedSpool:expectedSpool,actualSpool:id,expectedRow:expectedRow,actualRow:model.mobileRow(id)?.rowIdentity,expectedServer:input.expectedServerID,actualServer:model.verifiedServerID,canonicalBound:exact.carrierID==input.hc && exact.epoch==c.epoch,pending:!model.onlinePoolEdits.isEmpty || pendingDraft) else{photoStatus="Aufnahme und QR sind noch nicht exakt gemeinsam bestätigt. Denselben Code erneut prüfen; Verknüpfung bleibt erhalten.";return}
                UserDefaults.standard.removeObject(forKey:key)
            }
            let next=CarrierSetupInput(origin:input.origin,spoolID:id,expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:serverID,expectedRowIdentity:row.rowIdentity)
            if let onContinueCarrier{onContinueCarrier(next)}else{setup=next}
        }
    }
    private var conflictSection:some View {
        Section("QR-Konflikt"){
            Text("Dieser QR ist mit einer anderen Rolle verbunden. Keine Zuordnung oder Ortsänderung vorgenommen. Bitte denselben Aufkleber und die gewählte Rolle prüfen.").foregroundStyle(.orange)
            Button("Vorgang schließen"){dismiss()}.buttonStyle(.bordered)
        }
    }
    private func waitingSection(_ id:Int)->some View {
        Section("Vorhandene Rolle"){
            if let spool=model.stock.first(where:{$0.id==id}){Text(spool.hl+" "+spool.title).font(.headline)}
            Text("Rolle oder QR noch nicht freigegeben. Der Aufkleber bleibt derselbe; keine neue Rolle anlegen.")
            Button("Diesen QR und diese Rolle prüfen"){guard !busy else{return};busy=true;Task{await model.userRefresh();busy=false}}.buttonStyle(.borderedProminent).disabled(model.busy || busy)
        }
    }
    private func pendingSection(_ job:PendingPool)->some View {
        Section("Zuordnung noch nicht abgeschlossen"){
            Text("Derselbe QR und dieselbe Rolle bleiben vorgemerkt. Keine neue Zuordnung starten.")
            if let message=job.message{Text(message).font(.caption)}
            if job.status == .uncertain,job.matchedReceipt != nil{
                Button("Bestandsprüfung erneut lesen"){
                    guard !busy,!autoPoolChecking else{return};autoResumePool=job;busy=true
                    Task{await model.recheckPoolReadOnly(job);busy=false;resumePoolIfReady()}
                }.buttonStyle(.borderedProminent).disabled(busy || autoPoolChecking || model.busy)
            }else if job.status == .uncertain {
                Button("Denselben Vorgang online prüfen"){
                    guard !busy,input.origin==model.origin,model.verifiedServerID==job.serverID,!boundConflict else{return}
                    busy=true;Task{
                        await model.refresh(allowReplay:false)
                        if input.origin==model.origin,model.verifiedServerID==job.serverID,!boundConflict{await model.retryPool(job)}
                        busy=false
                        if let id=job.operation.fillID{continueExactClaim(id,serverID:job.serverID)}
                    }
                }.buttonStyle(.borderedProminent).disabled(busy || model.busy)
            }else{
                Button("Abgelehnten Vorgang abschließen"){
                    guard input.origin==model.origin,model.verifiedServerID==job.serverID,!boundConflict else{return}
                    model.discardPoolConflict(job);busy=true;Task{await model.refresh(allowReplay:false);busy=false}
                }.buttonStyle(.bordered).disabled(busy || model.busy)
            }
        }
    }
    private var draftLinkKey:String? {
        guard let sid=model.verifiedServerID,input.origin==model.origin else{return nil}
        return "preprint-draft-v1:\(sid):\(input.hc)"
    }

    private var poolIntentQuestion:some View {
        Section("Wofür soll dieser freie QR verwendet werden?"){
            Button("Vorhandene physische Rolle"){chooseExisting()}.buttonStyle(.borderedProminent).disabled(!manualScopeMatches || busy)
            Button("Weitere physische Rolle hinzufügen"){physicalIntent = .additional;chosenID=nil;selectedRowIdentity=nil;search=""}.buttonStyle(.bordered).disabled(!manualScopeMatches || busy)
            Text("Wenn ein Aufkleber fehlt oder ersetzt wird, bleibt die alte HL-Rolle bestehen. Eine neue Aufnahme ist nur für eine wirklich weitere physische Rolle.")
                .font(.caption)
        }
    }
    private func chooseExisting(){guard verifiedEnrollmentPin==nil else{return};invalidatePoolPhoto();physicalIntent = .existing;chosenID=nil;selectedRowIdentity=nil;search=""}
    private func routeExistingPhysicalRole(_ id:Int,reviewAlreadyConfirmed:Bool=false){
        guard !busy,input.origin==model.origin,manualScopeMatches,model.freshPhysical,model.reviewFresh,scenePhase == .active,
              let sid=model.verifiedServerID,let row=model.mobileRow(id),row.valid,
              available.contains(where:{$0.id==id}),let review=model.reviewState?.rows.first(where:{$0.id==id && !$0.archived}) else{
            photoStatus="Rolle und Serverstand zuerst aktuell prüfen. Keine neue Rolle anlegen.";return
        }
        let route=PhysicalRoleIntakePolicy.route(spoolID:id,stock:model.stock,review:model.reviewState,carriers:model.carriers,fresh:model.freshPhysical && model.reviewFresh,serverID:sid)
        physicalIntent = .existing
        switch route{
        case .review:
            guard !reviewAlreadyConfirmed else{photoStatus="Vorhandene Rolle noch nicht bestätigt.";return}
            existingReview=PoolExistingReview(id:id,rowIdentity:review.rowIdentity,serverID:sid)
        case .existingCarrier:
            guard !input.manualEntry,let ep=model.endpoint,model.aliasFresh,model.aliasCanBegin(spoolID:id),ep.carrierURL(input.hc)==input.scannedURL,
                  !boundConflict,model.onlinePoolEdits.isEmpty else{
                photoStatus="Diese HL-Rolle hat schon ein Etikett. Nichts neu anlegen. Verwende den QR-Wechsel im Assistenten bzw. prüfe zuerst Freigabe und Kamera-Scan.";return
            }
            // The original camera-scanned preprint is retained, but is re-verified in alias planning.
            let pin=AliasReplacementInput(origin:input.origin,serverID:sid,rowIdentity:row.rowIdentity,spoolID:id,scannedURL:input.scannedURL)
            if let next=onExistingBound{next(pin)}else{existingAlias=pin}
        case .unbound:
            guard model.eligiblePoolSpool(id) else{photoStatus="Vorhandene Rolle nicht für einen neuen HC freigegeben. Keine neue HL-Rolle anlegen.";return}
            chosenID=id;selectedRowIdentity=row.rowIdentity;search=""
        case .protectedOriginal:
            photoStatus="Geschützte Originalrolle. Kein eigener HC wird angelegt."
        case .hold:
            photoStatus="Vorhandene Identität ist nicht eindeutig. Erneut prüfen, nicht neu erfassen."
        }
    }
    private func resumeExistingReview(){
        guard let id=reviewVerifiedID,let pin=reviewResumePin,id==pin.id else{return}
        reviewVerifiedID=nil;reviewResumePin=nil
        guard model.verifiedServerID==pin.serverID,model.reviewState?.rows.contains(where:{$0.id==id && $0.rowIdentity==pin.rowIdentity && $0.reviewStatus=="CONFIRMED" && $0.markerValid})==true else{photoStatus="Vorhandene Rollenbestätigung ist nicht eindeutig.";return}
        routeExistingPhysicalRole(id,reviewAlreadyConfirmed:true)
    }
    private var newRollSection:some View {
        Section("Rolle nicht gefunden? Neue Rolle aufnehmen") {
            if UIImagePickerController.isSourceTypeAvailable(.camera){Button("Neue Rolle: Herstelleretikett fotografieren"){camera=true}.buttonStyle(.borderedProminent).disabled(readingPhoto || busy)}
            PhotosPicker("Vorhandenes Etikettfoto auswählen",selection:$photo,matching:.images).disabled(readingPhoto || busy)
            Button("Neue Rolle manuell aufnehmen"){openEnrollment(model.makeEnrollmentDraft())}.buttonStyle(.borderless).disabled(readingPhoto || busy)
            if let key=draftLinkKey,let saved=model.savedEnrollmentDraft,UserDefaults.standard.string(forKey:key)==saved.draftID.uuidString {
                Button("Verknüpften Entwurf fortsetzen"){openEnrollment(saved)}.buttonStyle(.borderless)
            }
            if readingPhoto{ProgressView("Etikett wird lokal gelesen …")}
            if !photoStatus.isEmpty{Text(photoStatus).font(.caption)}
            Text("Der vorgedruckte HC-QR bleibt vorgemerkt. Nur eine exakt bestätigte neu erfasste HL-Rolle wird vorausgewählt; Zuordnung erst nach deiner physischen Bestätigung. Ein neues Produkt kann nach vollständiger Bestätigung online angelegt werden. Offline oder ohne Freigabe bleibt ein Entwurf.").font(.caption)
        }
    }
    private func invalidatePoolPhoto(){poolPhotoTask?.cancel();poolPhotoTicket=UUID();readingPhoto=false}
    private func poolPhotoCurrent(_ ticket:UUID)->Bool {
        !Task.isCancelled && GuidedIntakeRecoveryPolicy.acceptsPhoto(ticket:ticket,current:poolPhotoTicket,additional:physicalIntent == .additional,scope:manualScopeMatches && input.origin==model.origin,sheetOpen:enrollment != nil,completed:verifiedEnrollmentPin != nil)
    }
    private func processPhoto(_ data:Data){
        invalidatePoolPhoto();guard physicalIntent == .additional,manualScopeMatches,enrollment==nil else{return}
        let ticket=poolPhotoTicket;readingPhoto=true;poolPhotoTask=Task{await processPoolPhoto(data,ticket:ticket)}
    }
    private func processPoolPhoto(_ data:Data,ticket:UUID) async {
        guard poolPhotoCurrent(ticket) else{return}
        do{let result=try await LabelOCR.recognize(data)
            guard poolPhotoCurrent(ticket) else{return}
            var draft=model.makeEnrollmentDraft(facts:result.facts);draft.form = .spool
            photoStatus="Etikett erkannt. Passendes Produkt wählen oder neues Produkt erfassen."
            readingPhoto=false;openEnrollment(draft,photoAlreadyCaptured:true,localLabelCapture:LocalLabelCapture.make(text:result.text,draft:draft,origin:input.origin,serverID:model.verifiedServerID))
        }catch{guard poolPhotoCurrent(ticket) else{return};readingPhoto=false;photoStatus="Etikett konnte nicht gelesen werden. Nochmals fotografieren oder Rolle auswählen."}
    }
    private func bindChosenDraft(_ draft:EnrollmentDraft)->Bool {
        guard physicalIntent == .additional,manualScopeMatches,input.origin==model.origin,draft.origin==input.origin,let sid=input.expectedServerID,let key=draftLinkKey,
              draft.serverID==nil || draft.serverID==sid else{return false}
        let value=draft.draftID.uuidString,prefix="preprint-draft-v1:\(sid):"
        let links=UserDefaults.standard.dictionaryRepresentation().filter{$0.key != key && $0.key.hasPrefix(prefix)}
        let other=Set(links.values.compactMap{($0 as? String).flatMap(UUID.init(uuidString:))})
        let prior=UserDefaults.standard.string(forKey:key).flatMap(UUID.init(uuidString:))
        let held=Set(model.onlineEnrollments.map(\.draftID)+model.onlineV5Edits.map(\.draftID)+model.savedEnrollmentContinuations.map(\.draftID))
        guard GuidedIntakeRecoveryPolicy.acceptsDraftLink(selected:draft.draftID,prior:prior,otherLinked:other,held:held) else{return false}
        linkedDraftID=draft.draftID;UserDefaults.standard.set(value,forKey:key);return true
    }
    private func openEnrollment(_ source:EnrollmentDraft,photoAlreadyCaptured:Bool=false,localLabelCapture:LocalLabelCapture?=nil){
        guard physicalIntent == .additional,manualScopeMatches,enrollment==nil,verifiedEnrollmentPin==nil else{return}
        invalidatePoolPhoto();var draft=source;draft.form = .spool
        // The child selects/resumes the actual draft before binding its identity to this HC.
        enrollment=IntakeWizardInput(origin:input.origin,draft:draft,photoAlreadyCaptured:photoAlreadyCaptured,forceSpool:true,preselectedAdditional:true,localLabelCapture:localLabelCapture)
    }
    private func resumeAfterEnrollment(){
        if let id=reviewVerifiedID{
            reviewVerifiedID=nil
            routeExistingPhysicalRole(id,reviewAlreadyConfirmed:true);return
        }
        guard let id=wizardVerifiedID,let pin=verifiedEnrollmentPin,pin.spoolID==id else{return};wizardVerifiedID=nil
        Task{await resumeVerifiedEnrollment(pin)}
    }
    private func resumeVerifiedEnrollment(_ result:VerifiedEnrollmentResult) async {
        guard !checkingVerifiedEnrollment,let expected=linkedDraftID,result.draftID==expected,
              result.origin==input.origin,result.serverID==input.expectedServerID,verifiedEnrollmentPin?.spoolID==result.spoolID else{return}
        checkingVerifiedEnrollment=true;defer{checkingVerifiedEnrollment=false}
        let id=result.spoolID
        for attempt in 0..<4{
            guard !Task.isCancelled,scenePhase == .active,input.origin==model.origin,verifiedEnrollmentPin?.spoolID==id else{return}
            if let sid=model.verifiedServerID,sid != result.serverID{return}
            if attempt>0{try? await Task.sleep(nanoseconds:500_000_000)}
            if !model.busy && !model.mutationBusy && !model.dataMutationBusy{await model.refresh(allowReplay:false)}
            guard !Task.isCancelled,scenePhase == .active,input.origin==model.origin,model.verifiedServerID==result.serverID,manualScopeMatches,model.freshPhysical,let persistentPin=model.savedEnrollmentContinuation(spoolID:id,draftID:result.draftID),model.enrollmentContinuationReady(persistentPin) else{continue}
            if bound?.currentFillID==id{selectedRowIdentity=persistentPin.rowIdentity;chosenID=id;continueExactClaim(id,serverID:result.serverID);return}
            guard let key=draftLinkKey,UserDefaults.standard.string(forKey:key)==result.draftID.uuidString,model.eligiblePoolSpool(id),let row=model.mobileRow(id) else{continue}
            physicalIntent = .existing;chosenID=id;selectedRowIdentity=row.rowIdentity;search=""
            photoStatus="Neue HL-Rolle exakt zurückgelesen. Bitte physische HC-Zuordnung bestätigen."
            return
        }
        photoStatus="Rolle bereits gespeichert. Derselbe QR und dieselbe Rolle bleiben erhalten; erneut prüfen."
    }
    private var stockSection:some View {
        Section("Welche Rolle ist es?"){
            if !photoStatus.isEmpty{Text(photoStatus).font(.caption).foregroundStyle(.secondary)}
            if let spool=selected {
                Text("Ausgewählt: "+spool.hl+" · "+spool.title).font(.headline)
                MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool))
                if let onStored=onStored,linkedDraftID==nil,draftLinkKey.map({UserDefaults.standard.string(forKey:$0)==nil})==true{
                    Button("Nur Bestand / Lagerort"){guard !busy,model.freshPhysical,manualScopeMatches,model.onlinePoolEdits.isEmpty,bound==nil,selected?.id==spool.id,model.mobileRow(spool.id)?.rowIdentity==selectedRowIdentity else{return};onStored(spool.id)}.buttonStyle(.borderedProminent)
                }
                Button("Diese Rolle mit HC verbinden"){confirming=true}.buttonStyle(.bordered).disabled(busy || input.origin != model.origin)
                if input.preferredSpoolID==nil && verifiedEnrollmentPin==nil{Button("Andere Rolle auswählen"){chooseExisting()}.buttonStyle(.borderless).disabled(busy)}
            }else{
                TextField("HL-ID, Material, Farbe",text:$search)
                ForEach(available){spool in
                    Button{routeExistingPhysicalRole(spool.id)}label:{
                        HStack {VStack(alignment:.leading){Text(spool.hl);Text(spool.title).font(.caption);if model.carriers?.carriers.contains(where:{$0.currentFillID==spool.id})==true{Text("Vorhandenes HC – Etikettwechsel").font(.caption)}};Spacer();Image(systemName:"chevron.right")}
                    }.buttonStyle(.borderless)
                }
                if available.isEmpty{Text("Keine vorhandene Rolle gefunden. Suche oder Bestandsprüfung aktualisieren. Nur eine wirklich weitere physische Rolle separat hinzufügen.").font(.caption)}
            }
        }
    }
    private func boundSection(_ carrier:Carrier)->some View {
        Section("Zugeordnete Rolle"){
            if let spool=model.stock.first(where:{$0.id==carrier.currentFillID}){Text(spool.hl+" · "+spool.title).font(.headline)}
            Text(carrier.attachmentText)
            Button(onContinueCarrier != nil || carrier.active ? "Weiter zum Lagerort":"Weiter: Verpackungszustand wählen"){
                guard let sid=model.verifiedServerID else{return};continueExactClaim(carrier.currentFillID,serverID:sid)
            }.buttonStyle(.borderless).disabled(input.origin != model.origin || (!carrier.active && !model.canStartCarrier(spoolID:carrier.currentFillID)))
            Text("Noch eingeschweißt: QR auf Folie wählen. Erst nach Auspacken optional NFC und Aktivierung.").font(.caption)
        }
    }
}


struct ManufacturerPhotoCamera:UIViewControllerRepresentable {
    let onPhoto:(Data?)->Void
    func makeCoordinator()->Coordinator{Coordinator(onPhoto:onPhoto)}
    func makeUIViewController(context:Context)->UIImagePickerController {
        let controller=UIImagePickerController();controller.sourceType = .camera;controller.delegate=context.coordinator;return controller
    }
    func updateUIViewController(_ controller:UIImagePickerController,context:Context){}
    final class Coordinator:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate {
        let onPhoto:(Data?)->Void
        init(onPhoto:@escaping(Data?)->Void){self.onPhoto=onPhoto}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){
            onPhoto((info[.originalImage] as? UIImage)?.jpegData(compressionQuality:0.9))
        }
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){onPhoto(nil)}
    }
}
