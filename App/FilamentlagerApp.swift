import SwiftUI
import PhotosUI
import Combine
import UIKit

// A tap outside this form ends editing without cancelling buttons, text selection or scrolling.
private struct EditingBoundary:UIViewRepresentable {
    final class Boundary:UIView,UIGestureRecognizerDelegate {
        private lazy var tap:UITapGestureRecognizer = {
            let g=UITapGestureRecognizer(target:self,action:#selector(endFormEditing))
            g.cancelsTouchesInView=false
            g.delegate=self
            return g
        }()
        override func didMoveToWindow(){
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            window?.addGestureRecognizer(tap)
        }
        func detach(){tap.view?.removeGestureRecognizer(tap)}
        @objc private func endFormEditing(){window?.endEditing(false)}
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool {
            guard window != nil,bounds.contains(touch.location(in:self)) else{return false}
            var candidate=touch.view
            while let view=candidate {
                if view is UITextField || view is UITextView || view is UISearchBar{return false}
                candidate=view.superview
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool{true}
    }
    func makeUIView(context:Context)->Boundary{let view=Boundary();view.isUserInteractionEnabled=false;return view}
    func updateUIView(_ uiView:Boundary,context:Context){}
    static func dismantleUIView(_ uiView:Boundary,coordinator:()){uiView.detach()}
}
extension View {
    func formEditingBoundary()->some View {
        background(EditingBoundary()).onSubmit{
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
        }
    }
    func formKeyboard()->some View {
        formEditingBoundary().scrollDismissesKeyboard(.interactively)
            .toolbar{ToolbarItemGroup(placement:.keyboard){
                Spacer()
                Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
            }}
    }
}

struct VisualColorProof:Equatable {
    let origin:String,generation:UUID,epoch:UUID,baselineAt:Date,fetchedAt:Date,carrierID:String
    let readToken:UUID,productFingerprint:Data
    let capability:VisualColorCapability,snapshot:VisualColorSnapshot
}

enum BambuPlacementSaveResult:Equatable { case confirmed,pending,rejected }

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
    @Published private(set) var usageEstimate:UsageEstimate?
    @Published private(set) var verifiedEnrollmentResult:VerifiedEnrollmentResult?
    /// The explicitly finished role may send its own previously confirmed, never-attempted label evidence once.
    /// A readback or unrelated sheet dismissal never calls this path; uncertain originals require explicit retry.
    func finishGuidedEvidenceForCompletedRole(_ spoolID:Int) async {
        guard let pin=savedEnrollmentContinuation(spoolID:spoolID),enrollmentContinuationReady(pin),
              !busy,!mutationBusy,!dataMutationBusy else{return}
        guard let job=GuidedIntakeRecoveryPolicy.firstEvidence(for:pin,jobs:onlineLabelEvidence) else{return}
        await retryLabelEvidence(job.id,onlyUnattempted:true)
    }
    @Published private(set) var reviewState:InventoryReviewState?
    @Published private(set) var reviewStatus=""
    @Published private(set) var bambuManual:BambuManualState?
    @Published private var bambuManualProjectionChecked=false
    @Published private(set) var bambuManualStatus=""
    private var bambuManualFetched:Date?
    private var bambuManualServerID:String?
    var onlineBambuManualEdits:[PendingBambuManual]{(offline.bambuManualEdits ?? []).filter{$0.origin==origin}}
    var bambuManualFresh:Bool{guard let fetched=bambuManualFetched,let state=bambuManual,let sid=verifiedServerID else{return false};return freshPhysical && Date().timeIntervalSince(fetched)<=45 && state.valid && bambuManualServerID==sid}
    func currentBambuManual(_ id:Int)->BambuManualSlot?{BambuManualPolicy.manualLocation(state:bambuManual,central:slots,spoolID:id)}
    func currentBambuManualConflict(_ id:Int)->BambuManualSlot?{BambuManualPolicy.manualConflict(state:bambuManual,central:slots,spoolID:id)}
    func currentObservedOriginal(_ id:Int)->BambuManualSlot?{BambuManualPolicy.observedOriginal(state:bambuManual,spoolID:id)}
    var dynamicBambuProjection:Bool{bambuManualProjectionChecked || bambuManual != nil}
    private var reviewFetched:Date?
    var onlineReviewEdits:[PendingReview]{(offline.reviewEdits ?? []).filter{$0.origin==origin}}
    var reviewFresh:Bool{guard let fetched=reviewFetched,let state=reviewState else{return false};return freshPhysical && Date().timeIntervalSince(fetched)<=45 && state.serverID==verifiedServerID}
    var reviewNeedsIDs:Set<Int>{Set(reviewState?.needsReviewIDs ?? [])}
    @Published var suggestions: [CatalogSuggestion] = []
    private var generation = UUID()
    var guidedReadGeneration:UUID{generation}

    @Published private(set) var offline=OfflineData()
    @Published private(set) var offlineError=""
    @Published private(set) var dataMutationBusy=false
    @Published private(set) var mobileStatus=""
    @Published private(set) var visualColorStatus=""
    @Published private var visualDisplayColors:[Int:VisualColorDisplayPin]=[:]
    @Published private var visualReadFence=VisualColorReadFence()
    private var visualInventoryReadID:UUID?
    private var visualInventoryCursor=0
    @Published private(set) var inventoryReadFailure:WorkflowFailure?
    var locationAuthorityHold:Bool {inventoryReadFailure == .unavailable || queuedEdits.contains(where:{$0.failure == .unavailable && !$0.hasExactLocationReceipt && $0.status != .conflict && Set($0.operation.changes.keys)==["location"]})}
    @Published private(set) var cachedAt:Date?
    @Published private(set) var appearanceState:SpoolDesignState?
    @Published private(set) var appearanceStatus="Lokale Darstellung – Server noch nicht geprüft"
    @Published private(set) var appearanceReadBusy=false
    @Published private(set) var appearanceMutationBusy=false
    private var appearanceOrigin:String?
    private var appearanceUnsupportedOrigin:String?
    private var appearanceReadID:UUID?
    private var appearanceReadOrigin:String?
    private var appearanceFetched:Date?
    private func appearanceKey(host:String,serverID:String)->String{"\(host)|\(serverID)"}
    var appearanceDisplayStatus:String {
        if !appearanceMutationBusy,let job=appearancePending,job.conflicted,let message=job.conflictMessage{return message}
        if appearanceReadBusy && appearanceReadOrigin==origin{return "Zentrale Designs werden geprüft …"}
        if appearanceOrigin==origin || appearanceUnsupportedOrigin==origin || appearanceReadOrigin==origin{return appearanceStatus}
        return "Lokale Darstellung – zentraler Serverstand noch nicht geprüft"
    }
    var spoolAppearance:SpoolDesignState? {
        guard appearanceOrigin==origin,let state=appearanceState,state.serverID==verifiedServerID else{return nil}
        return state
    }
    var appearancePending:PendingSpoolDesign? {
        guard let sid=verifiedServerID ?? baseline?.inventory.serverID else{return nil}
        return offline.spoolDesignPending?[appearanceKey(host:origin,serverID:sid)]
    }
    var spoolAppearanceReady:Bool {
        guard spoolAppearance != nil,let date=appearanceFetched else{return false}
        return foreground && !appearanceReadBusy && !appearanceMutationBusy && Date().timeIntervalSince(date)<=45 && appearancePending==nil
    }
    private func persistAppearancePending(_ value:PendingSpoolDesign?,host:String,serverID:String)->Bool {
        var next=offline;var jobs=next.spoolDesignPending ?? [:];let key=appearanceKey(host:host,serverID:serverID)
        jobs[key]=value;next.spoolDesignPending=jobs
        return persist(next)
    }
    func spoolDesignTarget(_ spool:Spool)->SpoolDesignTarget? {
        guard spoolAppearance != nil,stock.contains(where:{$0.id==spool.id && $0.archived != true}),
              let state=carriers,state.errors==[],state.carrierErrors==[],let ep=endpoint else{return nil}
        let current=state.carriers.filter{$0.currentFillID==spool.id}
        if current.count==1,let c=current.first,let u=ep.carrierURL(c.id),state.carriers.filter({$0.id==c.id}).count==1,
           c.label?.kind=="carrier",c.label?.labelID==c.id,c.label?.url==u.absoluteString,c.label?.nfcURL==u.absoluteString {
            return SpoolDesignTarget.carrier(id:c.id,epoch:c.epoch,fillID:c.currentFillID)
        }
        guard current.isEmpty,!state.packs.contains(where:{$0.fillID==spool.id}),
              !state.carriers.contains(where:{$0.history?.contains(where:{$0.fillID==spool.id})==true}),
              let row=mobileRow(spool.id),row.valid else{return nil}
        return SpoolDesignTarget.spool(id:spool.id,rowIdentity:row.rowIdentity)
    }
    private func spoolDesignVisual(_ profile:SpoolDesignProfile?,state:SpoolDesignState)->SpoolDesignVisual? {
        guard let profile=profile,let v=state.vendors.first(where:{$0.vendorID==profile.vendorID && $0.vendorIdentity==profile.vendorIdentity}) else{return nil}
        return SpoolDesignVisual(profile:profile,vendorName:v.name)
    }
    func spoolDesign(for spool:Spool)->SpoolDesignVisual? {
        guard let state=spoolAppearance else{return nil}
        let t=spoolDesignTarget(spool)
        return spoolDesignVisual(state.resolve(vendorID:spool.filament?.vendor?.id,carrierID:t?.carrierID,spoolID:t?.spoolID,rowIdentity:t?.rowIdentity),state:state)
    }
    func spoolDesignDefault(vendorID:Int?)->SpoolDesignVisual? {
        guard let state=spoolAppearance else{return nil}
        return spoolDesignVisual(state.defaultProfile(vendorID:vendorID),state:state)
    }
    func loadSpoolAppearance(force:Bool=false) async {
        guard foreground,let sid=verifiedServerID,let ep=endpoint else{return}
        if !force && appearanceUnsupportedOrigin==origin{return}
        if !force && appearanceReadBusy && appearanceReadOrigin==origin{return}
        if force && appearanceReadBusy && appearanceReadOrigin==origin{return}
        let host=origin,g=generation,epoch=lifecycle.epoch,ticket=UUID()
        appearanceReadID=ticket;appearanceReadOrigin=host;appearanceReadBusy=true
        defer{if appearanceReadID==ticket{appearanceReadID=nil;appearanceReadBusy=false}}
        func current()->Bool{appearanceReadID==ticket && origin==host && verifiedServerID==sid && auxReadCurrent(g:g,epoch:epoch)}
        do {
            let state=try await LANClient(ep).spoolAppearance()
            guard current(),state.serverID==sid else{return}
            appearanceOrigin=host;appearanceState=state;appearanceFetched=Date();appearanceUnsupportedOrigin=nil
            appearanceStatus="Zentrale Spulendesigns verbunden"
            if var job=appearancePending {
                if job.conflicted{appearanceStatus=job.conflictMessage ?? "Designkonflikt offen. Bewusst neu prüfen."}
                else if let receipt=job.receipt {
                    if receipt.matches(job.operation),let revision=receipt.revision,state.revision>=revision,state.matches(job.operation){
                        if persistAppearancePending(nil,host:host,serverID:sid){appearanceStatus="Design zentral bestätigt"}
                    }else if receipt.matches(job.operation),let revision=receipt.revision,state.revision>revision {
                        job.conflicted=true;job.conflictMessage="Der ursprüngliche Designvorgang wurde bestätigt, aber der zentrale Stand ist inzwischen neuer. Nur lokal abschließen; keinen anderen Stand überschreiben."
                        if persistAppearancePending(job,host:host,serverID:sid){appearanceStatus=job.conflictMessage ?? ""}
                    }else{appearanceStatus="Serverantwort erhalten, exakte Designbestätigung noch offen"}
                }else{appearanceStatus="Designvorgang noch offen. Nur denselben Originalvorgang prüfen."}
            }
        }catch SpoolDesignAPIError.unsupported {
            guard current() else{return}
            appearanceState=nil;appearanceFetched=nil;appearanceUnsupportedOrigin=host
            appearanceStatus="Dieser Server unterstützt zentrale Spulendesigns noch nicht – lokale Darstellung bleibt verfügbar"
        }catch{
            guard current(),!InventoryReadLifecycle.isCancellation(error) else{return}
            appearanceState=nil;appearanceFetched=nil;appearanceStatus="Zentrale Designs derzeit nicht bestätigt – lokale Darstellung"
        }
    }
    func saveSpoolAppearance(_ op:SpoolDesignOperation) async {
        guard storageReady,spoolAppearanceReady,let state=spoolAppearance,op.valid,op.serverID==state.serverID,op.expectedRevision==state.revision else{appearanceStatus="Designstand hat sich geändert. Neu laden und bewusst bestätigen.";return}
        let job=PendingSpoolDesign(operation:op)
        guard persistAppearancePending(job,host:origin,serverID:op.serverID) else{return}
        await submitSpoolAppearance(job)
    }
    func retrySpoolAppearance() async {
        guard let job=appearancePending,!job.conflicted,!appearanceMutationBusy else{return}
        if job.receipt != nil{await loadSpoolAppearance(force:true);return}
        await submitSpoolAppearance(job)
    }
    func discardSpoolAppearanceConflict() {
        guard let job=appearancePending,job.conflicted,!appearanceMutationBusy else{return}
        if persistAppearancePending(nil,host:origin,serverID:job.operation.serverID){appearanceStatus="Designvorgang lokal abgeschlossen. Neu laden und bewusst wählen."}
    }
    private func submitSpoolAppearance(_ job:PendingSpoolDesign) async {
        guard foreground,storageReady,!appearanceMutationBusy,job.receipt==nil,!job.conflicted,
              appearancePending?.operation==job.operation,verifiedServerID==job.operation.serverID,let ep=endpoint else{return}
        let op=job.operation,host=origin,g=generation,epoch=lifecycle.epoch
        appearanceMutationBusy=true;appearanceStatus="Design wird zentral gespeichert …"
        defer{appearanceMutationBusy=false}
        do {
            let receipt=try await LANClient(ep).editSpoolAppearance(op)
            guard generation==g,origin==host else{return}
            var updated=job
            if receipt.matches(op){
                updated.receipt=receipt
                guard persistAppearancePending(updated,host:host,serverID:op.serverID) else{return}
                if auxReadCurrent(g:g,epoch:epoch){await loadSpoolAppearance(force:true)}
                if appearancePending != nil{appearanceStatus="Designantwort erhalten; exakte Rückbestätigung offen."}
            }else{
                updated.conflicted=true;updated.conflictMessage=receipt.conflictDescription
                if persistAppearancePending(updated,host:host,serverID:op.serverID){appearanceStatus=receipt.conflictDescription}
            }
        }catch{
            if generation==g,origin==host{appearanceStatus="Designantwort offen. Nur denselben Originalvorgang erneut prüfen."}
        }
    }


    @Published private(set) var aliasProjection:AliasProjection?
    @Published private(set) var aliasCapability:AliasReplacementCapability?
    @Published private(set) var aliasStatus=""
    @Published private(set) var aliasBusy=false
    private var aliasFetched:Date?
    private var aliasOrigin:String?
    var aliasFresh:Bool{
        guard let sid=verifiedServerID,let t=aliasFetched,aliasOrigin==origin,let a=aliasProjection else{return false}
        return freshPhysical && Date().timeIntervalSince(t)<=45 && a.permits(sid)
    }
    func aliasCarrier(spoolID:Int)->Carrier? {
        guard aliasFresh else{return nil}
        return aliasProjection?.carrier(fill:spoolID)
    }

    var aliasPlacements:[AliasV2PlacementPending]{(offline.aliasPlacementPending ?? []).filter{$0.operation.pin.origin==origin}}
    func aliasPlacementJob(_ spoolID:Int)->AliasV2PlacementPending? {
        let found=aliasPlacements.filter{$0.operation.pin.fillID==spoolID || $0.operation.refill?.newFillID==spoolID}
        return found.count==1 ? found.first:nil
    }
    private func persistAliasPlacement(_ job:AliasV2PlacementPending,clear:Bool=false)->Bool {
        guard job.operation.pin.origin==origin,job.operation.pin.serverID==verifiedServerID else{return false}
        var next=offline,jobs=next.aliasPlacementPending ?? []
        let current=jobs.filter{$0.operation.pin.origin==origin}
        guard current.count<=1,current.allSatisfy({$0.operation==job.operation}) else{return false}
        jobs.removeAll{$0.operation.pin.origin==origin}
        if !clear{jobs.append(job)}else{
            guard job.matchedReceipt else{return false}
            var history=next.aliasPlacementCompleted ?? []
            history.removeAll{$0.operation.pin.origin==job.operation.pin.origin && $0.operation.pin.serverID==job.operation.pin.serverID && $0.operation.pin.fillID==job.operation.pin.fillID}
            history.append(job);next.aliasPlacementCompleted=Array(history.suffix(32))
        }
        next.aliasPlacementPending=jobs;return persist(next)
    }
    func aliasCurrentManualPlacement(spoolID:Int,expected:AliasReplacementIdentity?=nil)->AliasKnownPlacement? {
        guard aliasFresh,bambuManualFresh,let sid=verifiedServerID,let ep=endpoint,let cap=aliasCapability,let p=aliasProjection?.placement,let b=bambuManual,
              aliasJobs.isEmpty,aliasPlacements.isEmpty,!hasShelfPendingWork(spoolID:spoolID),stock.filter({$0.id==spoolID && $0.archived != true}).count==1,
              mobileRow(spoolID)?.valid==true else{return nil}
        return AliasKnownPlacementPolicy.current(projection:p,capability:cap,bambu:b,endpoint:ep,serverID:sid,fillID:spoolID,expected:expected,fresh:aliasFresh && bambuManualFresh,pending:aliasPendingForRole(spoolID))
    }
    func aliasVerifiedCompletedPlacement(spoolID:Int,known:AliasKnownPlacement) async->Bool {
        guard known.origin==origin,known.serverID==verifiedServerID,aliasCurrentManualPlacement(spoolID:spoolID)==known,let ep=endpoint,let sid=verifiedServerID,let cap=aliasCapability,
              let p=aliasProjection?.placement,let b=bambuManual else{return false}
        let matches=(offline.aliasPlacementCompleted ?? []).filter{$0.matchedReceipt && $0.operation.pin.origin==origin && $0.operation.pin.serverID==sid && $0.operation.pin.fillID==spoolID && $0.operation.pin.stableCarrierID==known.stableCarrierID && $0.operation.pin.labelID==known.labelID && $0.operation.pin.generation==known.generation && $0.operation.pin.epoch==known.epoch && (known.kind == .wonderMaker ? ($0.operation.route == .slot && $0.operation.slot?.action == .assign && $0.operation.slot?.slot==known.slot && $0.operation.slot?.printerID==1):($0.operation.route == .bambu && $0.operation.bambu?.action == .assign && $0.operation.bambu?.slot==known.slot))}
        guard matches.count==1,let job=matches.first else{return false}
        let g=generation,e=lifecycle.epoch
        guard let receipt=try? await LANClient(ep).aliasPlacementReceipt(job.operation),auxReadCurrent(g:g,epoch:e),aliasCurrentManualPlacement(spoolID:spoolID)==known,
              aliasProjection?.placement.slots.revision==p.slots.revision,bambuManual?.revision==b.revision else{return false}
        return receipt.confirmsCurrent(job.operation,projection:p,bambuState:b,endpoint:ep,capability:cap,fresh:aliasFresh && bambuManualFresh)
    }
    func aliasPlacementScanResult(spoolID:Int,raw:String) async->AliasPlacementScanResult {
        guard let ep=endpoint,let sid=verifiedServerID,aliasFresh else{return .serverUnavailable}
        guard case .carrier(let id)=ep.classify(raw),ep.carrierURL(id)?.absoluteString==raw else{return .wrongPhysicalCode}
        guard let info=await aliasLookup(id,host:origin,serverID:sid),aliasFresh,verifiedServerID==sid,let cap=aliasCapability,let p=aliasProjection?.placement else{return .serverUnavailable}
        let result=AliasPlacementScanResult.evaluate(projection:p,lookup:info,capability:cap,endpoint:ep,expectedServerID:sid,expectedFill:spoolID,verifiedPhysicalURI:raw,fresh:aliasFresh)
        if let pin=result.pin,aliasProjection?.placement.exact(pin,endpoint:ep) != true{return .projectionHold}
        return result
    }
    func aliasPlacementPin(spoolID:Int,raw:String) async->AliasV2PlacementPin? {
        let result=await aliasPlacementScanResult(spoolID:spoolID,raw:raw);return result.pin
    }
    func aliasPlacementReady(_ pin:AliasV2PlacementPin)->Bool {
        guard storageReady,foreground,aliasFresh,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy,aliasJobs.isEmpty,aliasPlacements.isEmpty,
              pin.origin==origin,pin.serverID==verifiedServerID,let cap=aliasCapability,let p=aliasProjection?.placement,let ep=endpoint,
              p.permits(cap,serverID:pin.serverID),p.exact(pin,endpoint:ep),!hasShelfPendingWork(spoolID:pin.fillID) else{return false}
        return true
    }
    func saveAliasPlacement(_ op:AliasV2PlacementOperation) async->Bool {
        guard aliasPlacementReady(op.pin),let p=aliasProjection?.placement,p.slots.revision==op.revision else{return false}
        let job=AliasV2PlacementPending(operation:op)
        guard persistAliasPlacement(job) else{return false}
        return await retryAliasPlacement(job,allowPost:true)
    }
    func retryAliasPlacement(_ requested:AliasV2PlacementPending,allowPost:Bool) async->Bool {
        let pin=requested.operation.pin
        guard foreground,storageReady,aliasFresh,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy,pin.origin==origin,pin.serverID==verifiedServerID,
              let ep=endpoint,let original=aliasPlacements.first(where:{$0.operation==requested.operation}),original.id==requested.id else{return false}
        aliasBusy=true;dataMutationBusy=true;let g=generation,e=lifecycle.epoch
        defer{aliasBusy=false;dataMutationBusy=false}
        var job=original
        let api=LANClient(ep)
        var read=try? await api.aliasPlacementReceipt(job.operation)
        guard auxReadCurrent(g:g,epoch:e),origin==pin.origin,verifiedServerID==pin.serverID,aliasPlacements.contains(where:{$0.operation==job.operation}) else{return false}
        if let receipt=read,job.record(receipt,endpoint:ep){
            guard persistAliasPlacement(job) else{return false}
        }
        // Once any exact receipt is matched, the original request is never posted again.
        if !job.matchedReceipt,allowPost{
            let cap=try? await api.aliasReplacementCapability()
            guard auxReadCurrent(g:g,epoch:e),origin==pin.origin,verifiedServerID==pin.serverID,aliasFresh,
                  let cap=cap,cap.permits(expectedServerID:pin.serverID),
                  let stored=aliasPlacements.first(where:{$0.operation==job.operation}),!stored.matchedReceipt,stored==job else{return false}
            if let receipt=try? await api.aliasPlacementSubmit(stored,cap:cap),job.record(receipt,endpoint:ep){
                guard auxReadCurrent(g:g,epoch:e),origin==pin.origin,verifiedServerID==pin.serverID,persistAliasPlacement(job) else{return false}
            }
        }
        for delay in [0,500,1250]{
            if delay>0{try? await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)}
            guard auxReadCurrent(g:g,epoch:e),origin==pin.origin else{return false}
            await refresh(allowReplay:false)
            guard auxReadCurrent(g:g,epoch:e),origin==pin.origin,verifiedServerID==pin.serverID,aliasFresh,let projection=aliasProjection?.placement,let cap=aliasCapability else{continue}
            read=try? await api.aliasPlacementReceipt(job.operation)
            guard auxReadCurrent(g:g,epoch:e),origin==pin.origin,verifiedServerID==pin.serverID,let receipt=read else{continue}
            if job.record(receipt,endpoint:ep){guard persistAliasPlacement(job) else{return false}}
            if receipt.confirmsCurrent(job.operation,projection:projection,bambuState:bambuManual,endpoint:ep,capability:cap,fresh:aliasFresh){
                guard persistAliasPlacement(job,clear:true) else{return false}
                aliasStatus="Zuordnung und Serverlesebestätigung verifiziert.";return true
            }
        }
        aliasStatus="Serverbeleg oder native Bestätigung offen. Derselbe Vorgang bleibt gespeichert."
        return false
    }

    var aliasJobs:[AliasDurableOperation]{(offline.aliasOperations ?? []).filter{$0.origin==origin}}
    func aliasPendingForRole(_ id:Int?)->Bool {
        guard let id=id else{return false}
        return aliasJobs.contains(where:{$0.fillID==id}) || aliasPlacementJob(id) != nil
    }
    func aliasRequiresV2(_ id:Int)->Bool{legacyAliasBlocked(id)}
    private func legacyAliasBlocked(_ id:Int?)->Bool {
        guard let id=id else{return false}
        return aliasPendingForRole(id) || carriers?.carriers.contains(where:{$0.currentFillID==id && $0.aliasUpgradeRequired==true}) == true ||
            aliasCarrier(spoolID:id)?.aliasStatus != nil
    }
    func aliasJob(_ spoolID:Int)->AliasDurableOperation? {
        let j=aliasJobs.filter{$0.fillID==spoolID}
        return j.count==1 ? j.first:nil
    }
    func aliasRoleMatches(origin host:String,serverID:String,spoolID:Int,rowIdentity:String)->Bool {
        guard host==origin,verifiedServerID==serverID,let row=mobileRow(spoolID),row.valid,row.rowIdentity==rowIdentity,
              stock.filter({$0.id==spoolID && $0.archived != true}).count==1,
              let slot=slots?.rows?.first(where:{$0.id==spoolID}),!slot.rfidProtected,slot.nativeBambuTagged != true else{return false}
        return aliasFresh
    }
    struct AliasDetailRequest:Equatable {
        let scope:AliasDetailLabelScope
        let fetchedAt:Date
    }
    func aliasDetailRequired(_ spoolID:Int)->Bool {
        if aliasRequiresV2(spoolID){return true}
        return [carriers,aliasProjection?.state].compactMap{$0}.contains{state in
            state.carriers.contains{c in
                guard c.currentFillID==spoolID else{return false}
                if c.aliasStatus != nil || c.aliasUpgradeRequired==true{return true}
                if let labelID=c.label?.labelID{return labelID != c.id}
                return false
            }
        }
    }
    func aliasDetailHasContinuation(_ spoolID:Int)->Bool {
        guard aliasFresh,let sid=verifiedServerID else{return false}
        if aliasJobs.contains(where:{$0.fillID==spoolID && $0.serverID==sid}){return true}
        guard let c=aliasCarrier(spoolID:spoolID) else{return false}
        return AliasUnpackCompletionPolicy.isPending(c) || (!c.active && c.attachmentStatus=="PACKAGING_FOIL" && (c.isPackagingFoil || c.aliasStatus=="CURRENT"))
    }
    func aliasDetailRequest(origin host:String,spoolID:Int)->AliasDetailRequest? {
        guard host==origin,foreground,aliasFresh,!busy,!aliasBusy,!mutationBusy,!dataMutationBusy,let sid=verifiedServerID,let row=mobileRow(spoolID),row.valid,
              let ep=endpoint,let p=aliasProjection,let at=aliasFetched,
              let scope=AliasDetailLabelPolicy.scope(projection:p,endpoint:ep,serverID:sid,rowIdentity:row.rowIdentity,spoolID:spoolID,stock:stock,fresh:aliasFresh,pending:aliasPendingForRole(spoolID)) else{return nil}
        return AliasDetailRequest(scope:scope,fetchedAt:at)
    }
    func readAliasDetail(_ request:AliasDetailRequest) async->AliasDetailLabelPin? {
        let s=request.scope
        guard aliasDetailRequest(origin:s.origin,spoolID:s.spoolID)==request,
              let lookup=await aliasLookup(s.labelID,host:s.origin,serverID:s.serverID),!Task.isCancelled,
              let current=aliasDetailRequest(origin:s.origin,spoolID:s.spoolID),current==request else{return nil}
        return AliasDetailLabelPolicy.confirms(scope:s,lookup:lookup,current:current.scope)
    }
    func aliasCanBegin(spoolID:Int)->Bool {
        guard foreground,storageReady,aliasFresh,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy,aliasJobs.isEmpty,aliasPlacements.isEmpty,
              !hasShelfPendingWork(spoolID:spoolID),onlineCarrierEdits.isEmpty,onlinePoolEdits.isEmpty,onlineRefillEdits.isEmpty,
              onlineBambuManualEdits.isEmpty,pending==nil,
              let row=slots?.rows?.first(where:{$0.id==spoolID}),row.eligible,row.localManualSlot==nil,row.manualBambuSlot==nil,
              !row.rfidProtected,row.nativeBambuTagged != true,
              let c=aliasCarrier(spoolID:spoolID),!AliasUnpackCompletionPolicy.isPending(c) else{return false}
        return c.currentFillID==spoolID
    }
    func aliasUnpackCompletionReady(_ i:AliasReplacementIdentity,host:String,rowIdentity:String)->Bool {
        guard aliasRoleMatches(origin:host,serverID:i.serverID,spoolID:i.fillID,rowIdentity:rowIdentity),
              aliasCanBegin(spoolID:i.fillID),let c=aliasCarrier(spoolID:i.fillID) else{return false}
        return AliasUnpackCompletionPolicy.canContinue(completed:i,serverID:verifiedServerID,carrier:c,slots:aliasProjection?.placement.slots,fresh:aliasFresh,pending:aliasPendingForRole(i.fillID))
    }
    func aliasUnpackInput(spoolID:Int)->AliasUnpackInput? {
        guard aliasCanBegin(spoolID:spoolID),let sid=verifiedServerID,let row=mobileRow(spoolID),row.valid,
              aliasCapability?.permits(mode:.unpackReplace,expectedServerID:sid)==true,
              let c=aliasCarrier(spoolID:spoolID),!c.active,c.attachmentStatus=="PACKAGING_FOIL",c.epoch>0,
              c.aliasStatus==nil || c.aliasStatus=="CURRENT" else{return nil}
        return AliasUnpackInput(origin:origin,serverID:sid,rowIdentity:row.rowIdentity,spoolID:spoolID,stableID:c.id,oldLabelID:c.aliasLabelID ?? c.id,epoch:c.epoch,generation:c.aliasGeneration ?? 1)
    }
    func aliasUnpackMatches(_ i:AliasReplacementIdentity,host:String,rowIdentity:String)->Bool {
        guard i.mode == .unpackReplace else{return true}
        guard let pin=aliasUnpackInput(spoolID:i.fillID) else{return false}
        return pin.origin==host && pin.serverID==i.serverID && pin.rowIdentity==rowIdentity && pin.stableID==i.stableCarrierID && pin.oldLabelID==i.oldLabelID && pin.epoch==i.epoch && pin.generation==i.generation
    }
    private func persistAlias(_ job:AliasDurableOperation,complete:Bool=false)->Bool{
        guard job.valid,job.origin==origin,job.serverID==verifiedServerID else{return false}
        var next=offline;var jobs=next.aliasOperations ?? []
        let existing=jobs.filter{$0.origin==job.origin}
        guard existing.count<=1,existing.allSatisfy({$0.fillID==job.fillID && $0.serverID==job.serverID && $0.rowIdentity==job.rowIdentity}) else{return false}
        jobs.removeAll{$0.origin==job.origin}
        if complete{
            var finished=next.aliasCompleted ?? []
            finished.removeAll{$0.origin==job.origin && $0.serverID==job.serverID && $0.fillID==job.fillID && $0.action==job.action}
            finished.append(job);next.aliasCompleted=finished
        }else{jobs.append(job)}
        next.aliasOperations=jobs;return persist(next)
    }
    func aliasCompletedReplacement(spoolID:Int,labelID:String,generation:Int)->AliasDurableOperation? {
        guard let sid=verifiedServerID else{return nil}
        let jobs=(offline.aliasCompleted ?? []).filter{$0.origin==origin && $0.serverID==sid && $0.fillID==spoolID && $0.action == .commit && $0.replacement?.newLabelID==labelID && $0.replacement.map{$0.generation+1}==generation}
        return jobs.count==1 ? jobs.first:nil
    }
    func aliasLookup(_ id:String,host:String,serverID:String) async->AliasReplacementLabel? {
        guard host==origin,serverID==verifiedServerID,aliasFresh,let ep=endpoint else{return nil}
        let g=generation,e=lifecycle.epoch
        guard let l=try? await LANClient(ep).aliasLookup(id),auxReadCurrent(g:g,epoch:e),host==origin,serverID==verifiedServerID,
              l.schema=="hc-label-replacement-core-v1",l.enabled==true,l.fixtureOnly==false,l.serverID==serverID,l.labelID==id else{return nil}
        return l
    }
    func aliasPlan(_ i:AliasReplacementIdentity,host:String,rowIdentity:String) async->AliasPlan? {
        guard aliasCanBegin(spoolID:i.fillID),aliasUnpackMatches(i,host:host,rowIdentity:rowIdentity),aliasRoleMatches(origin:host,serverID:i.serverID,spoolID:i.fillID,rowIdentity:rowIdentity),let ep=endpoint else{return nil}
        let g=generation,e=lifecycle.epoch
        guard let plan=try? await LANClient(ep).aliasPlan(i),auxReadCurrent(g:g,epoch:e),aliasRoleMatches(origin:host,serverID:i.serverID,spoolID:i.fillID,rowIdentity:rowIdentity),plan.matches(i),aliasUnpackMatches(i,host:host,rowIdentity:rowIdentity) else{return nil}
        return plan
    }
    func aliasReadback(_ job:AliasDurableOperation) async->AliasReplacementReadback? {
        guard job.origin==origin,job.serverID==verifiedServerID,job.valid,aliasFresh,let stage=job.stageID,let ep=endpoint else{return nil}
        let g=generation,e=lifecycle.epoch
        guard let result=try? await LANClient(ep).aliasReadback(stage),auxReadCurrent(g:g,epoch:e),job.origin==origin,job.serverID==verifiedServerID,
              result.enabled==true,result.fixtureOnly==false,result.serverID==job.serverID else{return nil}
        return result
    }
    func aliasProgress(_ job:AliasDurableOperation,_ result:AliasReplacementReadback)->AliasReplacementProgress {
        guard let i=job.replacement,let stage=job.stageID else{return .hold}
        return AliasReplacementProgress.evaluate(result,for:i,stage:stage,proof:job.proofID,commit:job.action == .commit ? job.id:nil)
    }
    func aliasActivationPlan(_ id:String,host:String,serverID:String) async->AliasActivationPlan? {
        guard host==origin,serverID==verifiedServerID,aliasFresh,let ep=endpoint else{return nil}
        let g=generation,e=lifecycle.epoch
        guard let p=try? await LANClient(ep).aliasActivationPlan(id),auxReadCurrent(g:g,epoch:e),host==origin,serverID==verifiedServerID,p.serverID==serverID,p.enabled else{return nil}
        return p
    }
    private func aliasReceiptKey(_ job:AliasDurableOperation)->String{job.origin+"|"+job.serverID+"|"+job.id}
    func aliasReceiptMatched(_ job:AliasDurableOperation)->Bool{(offline.aliasMatchedReceipts ?? []).contains(aliasReceiptKey(job))}
    private func recordAliasReceipt(_ job:AliasDurableOperation)->Bool {
        guard aliasJob(job.fillID)==job else{return false}
        if aliasReceiptMatched(job){return true}
        var next=offline,ids=next.aliasMatchedReceipts ?? []
        ids.append(aliasReceiptKey(job));next.aliasMatchedReceipts=ids
        return persist(next)
    }
    func aliasReadOnlyRecovery(_ job:AliasDurableOperation) async->AliasReplacementProgress {
        guard aliasJob(job.fillID)==job,job.origin==origin,job.serverID==verifiedServerID else{return .hold}
        if job.action == .activate{
            guard let ep=endpoint,aliasFresh else{return .hold}
            let g=generation,e=lifecycle.epoch
            guard let result=try? await LANClient(ep).aliasActivationReadback(job.id),auxReadCurrent(g:g,epoch:e),aliasJob(job.fillID)==job,
                  AliasHistoricalReceiptPolicy.provesActivation(job,receipt:result),recordAliasReceipt(job) else{return .hold}
            guard result.matches(job) else{return .hold}
            if persistAlias(job,complete:true){return .finished};return .hold
        }
        guard let result=await aliasReadback(job),aliasJob(job.fillID)==job else{return .hold}
        if AliasHistoricalReceiptPolicy.proves(job,readback:result){guard recordAliasReceipt(job) else{return .hold}}
        let progress=aliasProgress(job,result)
        if progress != .hold,!aliasReceiptMatched(job){return .hold}
        if progress == .finished{
            guard persistAlias(job,complete:true) else{return .hold}
        }
        return progress
    }
    func startAliasOperation(_ job:AliasDurableOperation) async->AliasReplacementProgress {
        guard job.valid,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy,storageReady,
              aliasRoleMatches(origin:job.origin,serverID:job.serverID,spoolID:job.fillID,rowIdentity:job.rowIdentity) else{return .hold}
        if let i=job.replacement,aliasCapability?.permits(mode:i.mode,expectedServerID:i.serverID) != true{return .hold}
        if job.action == .stage || job.action == .activate {
            if let i=job.replacement,!aliasUnpackMatches(i,host:job.origin,rowIdentity:job.rowIdentity){return .hold}
            guard aliasCanBegin(spoolID:job.fillID) else{return .hold}
        }else{
            guard let earlier=aliasJob(job.fillID),earlier.stageID==job.stageID,earlier.replacement==job.replacement,
                  let rb=await aliasReadback(earlier),aliasJob(job.fillID)==earlier,
                  !aliasBusy,!busy,!dataMutationBusy,!mutationBusy,
                  aliasRoleMatches(origin:job.origin,serverID:job.serverID,spoolID:job.fillID,rowIdentity:job.rowIdentity) else{return .hold}
            let p=aliasProgress(earlier,rb)
            guard (job.action == .proof && earlier.action == .stage && p == .needsPhysicalProof) ||
                  (job.action == .commit && earlier.action == .proof && p == .needsCommit) else{return .hold}
            // A newer snapshot after creating the payload must not silently change the original request.
            guard let wire=try? JSONSerialization.jsonObject(with:job.body) as? [String:Any],wire["snapshot_token"] as? String==rb.snapshotToken else{return .hold}
        }
        guard persistAlias(job) else{return .hold}
        return await submitAliasOperation(job)
    }
    func retryAliasOperation(_ job:AliasDurableOperation) async->AliasReplacementProgress {
        guard aliasJob(job.fillID)==job,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy else{return .hold}
        let status=await aliasReadOnlyRecovery(job)
        if status != .hold{return status}
        // No background retry. Same confirmed body/UUID only, after fresh read.
        guard aliasJob(job.fillID)==job,!aliasReceiptMatched(job) else{return .hold}
        return await submitAliasOperation(job)
    }
    private func submitAliasOperation(_ job:AliasDurableOperation) async->AliasReplacementProgress {
        guard foreground,storageReady,!aliasBusy,!busy,!mutationBusy,!dataMutationBusy,aliasJob(job.fillID)==job,
              aliasRoleMatches(origin:job.origin,serverID:job.serverID,spoolID:job.fillID,rowIdentity:job.rowIdentity),let ep=endpoint else{return .hold}
        aliasBusy=true;dataMutationBusy=true;let g=generation,e=lifecycle.epoch
        defer{aliasBusy=false;dataMutationBusy=false}
        aliasStatus="Bestätigung wird geprüft."
        let api=LANClient(ep)
        let cap=try? await api.aliasReplacementCapability()
        guard auxReadCurrent(g:g,epoch:e),aliasRoleMatches(origin:job.origin,serverID:job.serverID,spoolID:job.fillID,rowIdentity:job.rowIdentity),aliasJob(job.fillID)==job,!aliasReceiptMatched(job),
              let cap=cap,cap.permits(expectedServerID:job.serverID) else{return .hold}
        do{try await api.aliasSubmit(job,cap:cap)}catch{aliasStatus="Antwort offen. Derselbe Vorgang bleibt gespeichert."}
        guard auxReadCurrent(g:g,epoch:e),origin==job.origin,verifiedServerID==job.serverID,aliasJob(job.fillID)==job else{return .hold}
        // Always read current receipt, even if the POST reply was lost.
        for pause in [0,250,650]{
            if pause>0{try? await Task.sleep(nanoseconds:UInt64(pause)*1_000_000)}
            guard !Task.isCancelled,auxReadCurrent(g:g,epoch:e),aliasJob(job.fillID)==job else{return .hold}
            let checked=await aliasReadOnlyRecovery(job)
            if checked != .hold{aliasStatus="Serverbeleg verifiziert.";return checked}
        }
        aliasStatus="Serverlesebestätigung noch offen. Keine zweite Rolle anlegen."
        return .hold
    }

    private let disk=OfflineDisk(file:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("FilamentlagerOffline/v1.json"))
    private var storageReady=true
    private var lifecycle=InventoryReadLifecycle()
    private var activeReadID:UUID?
    private var deferredRead=false
    private var foreground:Bool{lifecycle.foreground}
    private var networkReachable:Bool?{lifecycle.networkReachable}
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
        usageEstimate=nil
        if let snapshot=offline.snapshots[origin] {
            stock=snapshot.stock;slots=snapshot.slots;carriers=snapshot.carriers;cachedAt=snapshot.fetchedAt
            status="Gespeicherter Bestand · Verbindung wird geprüft"
        } else {stock=[];slots=nil;carriers=nil;cachedAt=nil}
        lastSync=nil
    }
    func setForeground(_ active:Bool){
        guard lifecycle.setForeground(active) else{return}
        markStale()
        if active{deferredRead=true}
    }
    func setNetworkReachable(_ connected:Bool?){
        guard lifecycle.setNetworkReachable(connected) else{return}
        markStale()
        if connected == false,foreground,!origin.isEmpty {
            status=cachedAt == nil ? "Keine Netzwerkverbindung" : "Offline – letzter gespeicherter Bestand"
        } else if lifecycle.canRead {deferredRead=true}
    }
    func markStale(){
        lastSync=nil;usageEstimate=nil;reviewFetched=nil;bambuManualFetched=nil;aliasFetched=nil;aliasProjection=nil;aliasOrigin=nil;aliasCapability=nil
        if !origin.isEmpty{status="Verbindung wird geprüft"}
    }
    private var catalogReadID:UUID?
    private func auxReadCurrent(g:UUID,epoch:UUID)->Bool{
        generation==g && lifecycle.accepts(epoch,cancelled:Task.isCancelled)
    }
    private func readCurrent(g:UUID,host:String,epoch:UUID,id:UUID)->Bool{
        generation==g && origin==host && activeReadID==id && lifecycle.accepts(epoch,cancelled:Task.isCancelled)
    }
    private func finishRead(g:UUID,id:UUID){
        guard generation==g,activeReadID==id else{return}
        activeReadID=nil;busy=false
        if status=="Daten werden gelesen …"{markStale()}
        if deferredRead,lifecycle.canRead {
            deferredRead=false
            Task{await self.autoRefreshIfNeeded()}
        }
    }
    func mobileRow(_ spoolID:Int)->MobileRow? {guard let base=baseline?.inventory,offline.snapshots[origin]?.serverID==base.serverID else{return nil};return base.rows.first(where:{$0.spoolID==spoolID})}
    func editInput(_ spool:Spool)->MobileEditorInput {
        MobileEditorInput(origin:origin,spool:spool,row:mobileRow(spool.id),baselineAt:baseline?.fetchedAt)
    }
    func hasShelfPendingWork(spoolID:Int,excludingQueuedID:String?=nil)->Bool {
        aliasJobs.contains(where:{$0.fillID==spoolID}) || aliasPlacementJob(spoolID) != nil || pending?.spoolID==spoolID ||
        onlinePoolEdits.contains(where:{$0.operation.fillID==spoolID}) ||
        onlineCarrierEdits.contains(where:{$0.operation.fillID==spoolID}) ||
        onlineBambuManualEdits.contains(where:{$0.spoolID==spoolID}) ||
        onlineRefillEdits.contains(where:{$0.operation.oldFillID==spoolID || $0.operation.newFillID==spoolID}) ||
        queuedEdits.contains(where:{$0.operation.spoolID==spoolID && $0.id != excludingQueuedID})
    }
    func guidedShelfReady(spoolID:Int,excludingQueuedID:String?=nil,requiresNoCarrier:Bool=false)->Bool {
        guard storageReady,foreground,freshPhysical,verifiedServerID != nil,!busy,!mutationBusy,!dataMutationBusy,
              !hasShelfPendingWork(spoolID:spoolID,excludingQueuedID:excludingQueuedID) else{return false}
        if requiresNoCarrier{return PlacementPolicy.permitsNoCarrierShelf(fresh:freshPhysical,busy:busy || mutationBusy || dataMutationBusy,pending:hasShelfPendingWork(spoolID:spoolID,excludingQueuedID:excludingQueuedID),state:carriers,stock:stock,spoolID:spoolID)}
        return true
    }
    func queueEdit(_ input:MobileEditorInput,proposed:MobileFields,guidedOnly:Bool=false,requiresNoCarrier:Bool=false) async -> Bool {
        guard storageReady,!dataMutationBusy,!mutationBusy,input.origin==origin,let row=input.row,!onlineBambuManualEdits.contains(where:{$0.spoolID==row.spoolID}),!requiresNoCarrier || guidedOnly else{return false}
        if guidedOnly {
            guard guidedShelfReady(spoolID:row.spoolID,requiresNoCarrier:requiresNoCarrier),mobileRow(row.spoolID)==row,row.allows(.location),
                  proposed.comment==row.fields.comment,proposed.lotNumber==row.fields.lotNumber,
                  let location=proposed.location,PlacementPolicy.ordinaryShelf(location) else{return false}
        }
        var next=offline
        guard next.enqueue(origin:origin,row:row,proposed:proposed,requiresNoCarrier:requiresNoCarrier) else{mobileStatus="Änderung nicht eindeutig oder Vorgang bereits offen. Aktuellen Stand prüfen.";return false}
        guard persist(next) else{return false}
        mobileStatus="Änderung sicher vorgemerkt. Sie wird mit exakt derselben Vorgangs-ID abgeglichen."
        if guidedOnly {
            if let job=queuedEdits.first(where:{$0.operation.spoolID==row.spoolID}){await retryGuidedLocation(job)}
        }else if let job=queuedEdits.first(where:{$0.operation.spoolID==row.spoolID}){await retryMobileEdit(job)}
        return true
    }
    func discardEdit(_ job:MobileQueuedEdit) {
        guard !dataMutationBusy,job.origin==origin else{return}
        var next=offline
        if next.discardUnsentOrConflict(id:job.id,origin:origin) {if persist(next){mobileStatus="Vorgemerkte Änderung verworfen; keine Serveränderung."}}
    }
    func autoRefreshIfNeeded() async {
        guard lifecycle.canRead,endpoint != nil,!Task.isCancelled else{return}
        guard !freshPhysical else{deferredRead=false;return}
        guard !busy,!mutationBusy,!dataMutationBusy else{deferredRead=true;return}
        deferredRead=false
        await refresh(allowReplay:false)
    }
    func retryGuidedLocation(_ job:MobileQueuedEdit) async {
        guard guidedShelfReady(spoolID:job.operation.spoolID,excludingQueuedID:job.id,requiresNoCarrier:job.requiresNoCarrier==true),let ep=endpoint,let sid=verifiedServerID,sid==job.operation.serverID,
              job.origin==origin,queuedEdits.contains(where:{$0.id==job.id && $0.status != .conflict && $0.operation==job.operation && $0.requiresNoCarrier==job.requiresNoCarrier}),Set(job.operation.changes.keys)==["location"],
              let row=slots?.rows?.first(where:{$0.id==job.operation.spoolID}),row.eligible,row.localManualSlot==nil,row.manualBambuSlot==nil,
              slots?.slots.contains(where:{$0.spoolID==row.id})==false,currentBambuManual(row.id)==nil,currentBambuManualConflict(row.id)==nil,
              pending?.spoolID != row.id,!onlineCarrierEdits.contains(where:{$0.operation.fillID==row.id}),!onlineBambuManualEdits.contains(where:{$0.spoolID==row.id}),
              let mobile=mobileRow(row.id),mobile.allows(.location),mobile.rowIdentity==job.operation.rowIdentity else{mobileStatus="Lagerfreigabe nicht aktuell. Erst denselben Serverstand lesen.";return}
        await replayEdits(ep:ep,serverID:sid,g:generation,epoch:lifecycle.epoch,onlyID:job.id)
    }
    // Only read the exact pending role. No new operation and no implicit resend.
    func recheckGuidedLocationReadOnly(_ job:MobileQueuedEdit) async {
        let g=generation,epoch=lifecycle.epoch,host=origin,op=job.operation
        guard let cached=baseline?.inventory,job.exactLocationScope(origin:host,serverID:cached.serverID,spoolID:op.spoolID,rowIdentity:op.rowIdentity),
              cached.rows.contains(where:{$0.spoolID==op.spoolID && $0.rowIdentity==op.rowIdentity}) else{return}
        for attempt in 0..<3 {
            guard generation==g,origin==host,lifecycle.accepts(epoch,cancelled:Task.isCancelled),let current=queuedEdits.first(where:{$0.id==job.id && $0.operation==op && $0.status != .conflict}) else{return}
            if attempt>0 { do{try await Task.sleep(nanoseconds:UInt64(attempt)*2_000_000_000)}catch{return} }
            guard generation==g,origin==host,lifecycle.accepts(epoch,cancelled:Task.isCancelled),queuedEdits.contains(where:{$0.id==job.id && $0.operation==op && $0.status != .conflict}) else{return}
            if busy || mutationBusy || dataMutationBusy{continue}
            await refresh(allowReplay:false)
            guard generation==g,origin==host,lifecycle.accepts(epoch,cancelled:Task.isCancelled),let remaining=queuedEdits.first(where:{$0.id==job.id && $0.operation==op && $0.status != .conflict}) else{return}
            if let sid=verifiedServerID {
                guard remaining.exactLocationScope(origin:host,serverID:sid,spoolID:op.spoolID,rowIdentity:mobileRow(op.spoolID)?.rowIdentity ?? "") else{return}
                // Fresh values alone are not a receipt. A capability-gated GET may recover the original exact proof, without resending the edit.
                if !remaining.hasExactLocationReceipt {
                    if remaining.status == .uncertain {await recoverGuidedLocationReceipt(remaining,g:g,epoch:epoch,host:host)}
                    return
                }
            }
            if current.hasExactLocationReceipt && !remaining.hasExactLocationReceipt{return}
        }
    }
    // The future read-only endpoint is optional. Old/unarmed server or unmatched receipt leaves the original job unchanged.
    private func recoverGuidedLocationReceipt(_ job:MobileQueuedEdit,g:UUID,epoch:UUID,host:String) async {
        let op=job.operation
        guard storageReady,auxReadCurrent(g:g,epoch:epoch),origin==host,!busy,!mutationBusy,!dataMutationBusy,
              let ep=endpoint,let sid=verifiedServerID,job.exactLocationScope(origin:host,serverID:sid,spoolID:op.spoolID,rowIdentity:mobileRow(op.spoolID)?.rowIdentity ?? ""),
              queuedEdits.contains(where:{$0==job && $0.status == .uncertain && $0.matchedReceipt==nil}) else{return}
        dataMutationBusy=true;defer{dataMutationBusy=false}
        let api=LANClient(ep)
        func stillCurrent()->Bool {
            storageReady && auxReadCurrent(g:g,epoch:epoch) && origin==host && verifiedServerID==sid && !busy && !mutationBusy &&
            job.exactLocationScope(origin:host,serverID:sid,spoolID:op.spoolID,rowIdentity:mobileRow(op.spoolID)?.rowIdentity ?? "") &&
            queuedEdits.contains(where:{$0==job && $0.status == .uncertain && $0.matchedReceipt==nil})
        }
        do {
            let cap=try await api.mobileEditReceiptCapability()
            guard stillCurrent(),cap.permits(serverID:sid) else{return}
            guard let found=try await api.mobileEditReceiptReadback(op,capability:cap),stillCurrent(),found.proves(op) else{return}
            var next=offline
            guard let i=next.edits.firstIndex(where:{$0==job}) else{return}
            if found.originalHTTPStatus==200,found.receipt.matches(op) {
                // Persist even a historical exact receipt: subsequent retry must be GET-only, never another POST.
                next.edits[i].matchedReceipt=found.receipt;next.edits[i].failure=nil
                let stored=next.edits[i];guard persist(next),auxReadCurrent(g:g,epoch:epoch) else{return}
                await refresh(allowReplay:false)
                guard auxReadCurrent(g:g,epoch:epoch),origin==host,verifiedServerID==sid else{return}
                closeMobileReadback(stored)
            }else if found.originalHTTPStatus==409,next.acceptReceipt(found.receipt,id:job.id,origin:host),persist(next) {
                mobileStatus="Originalvorgang wurde abgelehnt. Aktuelle Rollenwerte pr\u{00fc}fen."
            }
        }catch {
            // No receipt, old route, capability HOLD or network failure is never proof of a mutation.
            // Keep the original queued operation and existing typed error; the explicit legacy same-ID retry remains available.
            return
        }
    }
    func retryMobileEdit(_ job:MobileQueuedEdit) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.origin==origin,job.status != .conflict,job.requiresNoCarrier != true,
              let ep=endpoint,let sid=verifiedServerID,sid==job.operation.serverID,queuedEdits.contains(where:{$0.id==job.id && $0.operation==job.operation && $0.status != .conflict}) else{mobileStatus="Vorgang bleibt gespeichert. Serverstand zuerst prüfen.";return}
        await replayEdits(ep:ep,serverID:sid,g:generation,epoch:lifecycle.epoch,onlyID:job.id)
    }
    private func replayEdits(ep:ServerEndpoint,serverID:String,g:UUID,epoch:UUID,onlyID:String) async {
        guard lifecycle.accepts(epoch,cancelled:Task.isCancelled),storageReady,!mutationBusy,!dataMutationBusy,origin==ep.origin.absoluteString,generation==g else{return}
        let jobs=offline.replayable(origin:origin,serverID:serverID).filter{!aliasPendingForRole($0.operation.spoolID) && ($0.id==onlyID) && ($0.requiresNoCarrier != true || onlyID==$0.id)}
        guard !jobs.isEmpty else{return}
        dataMutationBusy=true
        defer{dataMutationBusy=false}
        let api=LANClient(ep)
        guard let job=jobs.first,jobs.count==1,verifiedServerID==serverID else{return}
        if job.matchedReceipt != nil {
            await refresh(allowReplay:false)
            closeMobileReadback(job)
            return
        }
        if job.requiresNoCarrier==true {
            guard onlyID==job.id,verifiedServerID==serverID,
                  PlacementPolicy.permitsNoCarrierShelf(fresh:freshPhysical,busy:busy || mutationBusy,pending:hasShelfPendingWork(spoolID:job.operation.spoolID,excludingQueuedID:job.id),state:carriers,stock:stock,spoolID:job.operation.spoolID)
            else{mobileStatus="QR oder Rollenstand geändert. Lagerort bleibt offen. Bestand erneut lesen.";return}
        }
        var before=offline
        guard before.markAttempt(id:job.id,origin:job.origin,serverID:serverID),persist(before) else{return}
        mobileStatus="Vorgemerkte Änderung wird mit Original-ID geprüft …"
        do {
            guard lifecycle.accepts(epoch,cancelled:Task.isCancelled),verifiedServerID==serverID else{return}
            let receipt=try await api.mobileEdit(job.operation)
            guard generation==g,origin==job.origin else{return}
            var after=offline
            guard let i=after.edits.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation}) else{return}
            if receipt.matches(job.operation) {
                after.edits[i].matchedReceipt=receipt
                let stored=after.edits[i]
                guard persist(after),lifecycle.accepts(epoch,cancelled:Task.isCancelled) else{return}
                await refresh(allowReplay:false)
                closeMobileReadback(stored)
            }else if lifecycle.accepts(epoch,cancelled:Task.isCancelled),after.acceptReceipt(receipt,id:job.id,origin:job.origin),persist(after){
                mobileStatus="Änderung abgelehnt. Aktuelle Werte in der Rolleninfo prüfen."
            }else{mobileStatus="Beleg passt nicht zur Änderung. Originalvorgang prüfen."}
        }catch{
            if generation==g,origin==job.origin {
                let failure=WorkflowFailure.classify(error)
                var failed=offline
                if failed.recordFailure(failure,operation:job.operation,origin:job.origin){_ = persist(failed)}
                mobileStatus=WorkflowFailure.pending(failure)
                if failure == .unavailable {inventoryReadFailure=failure;markStale()}
            }
        }
    }
    private func closeMobileReadback(_ job:MobileQueuedEdit) {
        guard origin==job.origin,verifiedServerID==job.operation.serverID,
              let receipt=job.matchedReceipt,receipt.matches(job.operation),
              queuedEdits.contains(where:{$0.id==job.id && $0.matchedReceipt==receipt && $0.status == .uncertain}) else{return}
        guard let row=mobileRow(job.operation.spoolID),row.rowIdentity==job.operation.rowIdentity,
              row.revision==receipt.revision,row.fields==receipt.fields,
              let spool=stock.first(where:{$0.id==row.spoolID && $0.archived != true}),
              job.operation.changes["location"]==nil || spool.location==row.fields.location
        else{mobileStatus="Beleg gespeichert. Rollenwerte noch nicht bestätigt. Serverstand aktualisieren.";return}
        var next=offline
        if next.acceptReceipt(receipt,id:job.id,origin:origin),persist(next){mobileStatus="Änderung gespeichert und im Bestand geprüft."}
    }

    var onlineProductEdits:[PendingProductEdit] {(offline.productEdits ?? []).filter{$0.origin==origin}}
    var onlineCarrierEdits:[PendingCarrierEdit] {(offline.carrierEdits ?? []).filter{$0.origin==origin}}
    var verifiedServerID:String? {
        guard freshPhysical,let b=baseline,Date().timeIntervalSince(b.fetchedAt)<=45,offline.snapshots[origin]?.serverID==b.inventory.serverID else{return nil}
        return b.inventory.serverID
    }
    func loadProduct(_ id:Int,spoolID:Int) async ->ProductRow? {
        guard let sid=verifiedServerID,!busy,!mutationBusy,!dataMutationBusy,let ep=endpoint else{return nil}
        let g=generation;let epoch=lifecycle.epoch
        do{
            let row=try await LANClient(ep).product(id)
            guard auxReadCurrent(g:g,epoch:epoch),origin==ep.origin.absoluteString,row.serverID==sid,row.affectedSpoolIDs.contains(spoolID) else{return nil}
            return row
        }catch{guard auxReadCurrent(g:g,epoch:epoch),!InventoryReadLifecycle.isCancellation(error) else{return nil};mobileStatus="Produktdaten nicht online verfügbar: "+WorkflowFailure.classify(error).explanation;return nil}
    }
    func saveProduct(row:ProductRow,spoolID:Int,proposed:[String:ProductValue],confirmed:Bool) async->Bool {
        guard storageReady,let sid=verifiedServerID,sid==row.serverID,row.affectedSpoolIDs.contains(spoolID),!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,!queuedEdits.contains(where:{row.affectedSpoolIDs.contains($0.operation.spoolID)}),
              !(offline.productEdits ?? []).contains(where:{$0.operation.serverID==sid && $0.operation.productID==row.productID}),
              let op=ProductEditOperation.make(row:row,proposed:proposed,confirmed:confirmed) else{mobileStatus="Produktzuordnung nicht aktuell oder nicht eindeutig.";return false}
        let job=PendingProductEdit(origin:origin,operation:op,status:.uncertain,message:"Noch nicht bestätigt; dieselbe ID bleibt gespeichert.")
        var next=offline;next.productEdits=(next.productEdits ?? [])+[job]
        guard persist(next) else{return false}
        await submitProduct(job)
        guard origin==job.origin,verifiedServerID==sid,!onlineProductEdits.contains(where:{$0.id==job.id}),let actual=await loadProduct(row.productID,spoolID:spoolID),actual.serverID==sid,actual.fields==proposed else{return false}
        return true
    }
    func retryProduct(_ job:PendingProductEdit) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return}
        await submitProduct(job)
    }
    private func submitProduct(_ shown:PendingProductEdit) async {
        guard !busy,!Task.isCancelled,storageReady,let job=(offline.productEdits ?? []).first(where:{
            $0.id==shown.id && $0.origin==shown.origin && $0.operation==shown.operation && $0.status == .uncertain
        }) else{return}
        guard foreground,job.origin==origin,verifiedServerID==job.operation.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mobileStatus="Produktvorgang bleibt offen. Erst denselben Server online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do {
            let receipt:ProductReceipt
            if let stored=job.matchedReceipt {
                receipt=stored
                guard receipt.matches(job.operation) else{mobileStatus="Gespeicherter Beleg passt nicht. Serverstand prüfen, nichts erneut senden.";return}
            }else{
                receipt=try await LANClient(ep).editProduct(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation) {
                    var updated=offline
                    guard let i=updated.productEdits?.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation && $0.status == .uncertain}) else{return}
                    updated.productEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return}
                }
            }
            guard generation==g else{return}
            var next=offline
            var jobs=next.productEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.origin==job.origin}) else{return}
            if receipt.matches(job.operation) {
                let actual=try await LANClient(ep).product(job.operation.productID)
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,
                      actual.serverID==job.operation.serverID,actual.rowIdentity==job.operation.rowIdentity,
                      actual.fields==receipt.fields,actual.revision==receipt.revision,actual.affectedCount==job.operation.expectedAffectedCount
                else{mobileStatus="Produktbeleg gespeichert. Aktuelle Werte weichen ab. Produkt erneut lesen.";return}
                var completed=offline
                completed.productEdits=(completed.productEdits ?? []).filter{$0.id != job.id}
                if persist(completed){
                    mobileStatus="Gemeinsame Produktdaten für \(actual.affectedCount) Rollen bestätigt."
                    await refresh(allowReplay:false)
                }
            } else if receipt.operationID==job.id,receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hat Produktänderung abgelehnt."
                next.productEdits=jobs;_ = persist(next)
                mobileStatus="Produktkonflikt. Erneut online prüfen."
            } else {mobileStatus="Produktantwort uneindeutig – keine neue ID."}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    func discardProductConflict(_ job:PendingProductEdit) {
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.productEdits=(next.productEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    var onlinePoolEdits:[PendingPool] {(offline.poolEdits ?? []).filter{$0.origin==origin}}
    private var poolReady:Bool {
        refillReady && onlinePoolEdits.isEmpty && onlineEnrollments.isEmpty && onlineNewProductEdits.isEmpty && onlineV5Edits.isEmpty && carriers?.poolAvailable==true
    }
    var canReservePool:Bool {poolReady && carriers?.labelPoolCapability?.canReserve==true}
    func reviewedLabelIdentityMatches(_ pin:ReviewedLabelPin)->Bool {
        pin.matchesIdentity(origin:origin,serverID:verifiedServerID,state:reviewState,mobileRowIdentity:mobileRow(pin.spoolID)?.rowIdentity,fresh:freshPhysical && reviewFresh)
    }
    func reviewLabelAllowed(_ pin:ReviewedLabelPin)->Bool {
        guard reviewedLabelIdentityMatches(pin),!busy,!dataMutationBusy,!mutationBusy,onlineReviewEdits.isEmpty,!hasShelfPendingWork(spoolID:pin.spoolID),
              let row=slots?.rows?.first(where:{$0.id==pin.spoolID}),row.eligible,!row.archived,!row.rfidProtected,row.nativeBambuTagged != true,
              row.nativePrinterID==nil,row.possiblyDeviceLocation != true,row.localManualSlot==nil,row.manualBambuSlot==nil,
              slots?.slots.contains(where:{$0.spoolID==pin.spoolID})==false,currentBambuManual(pin.spoolID)==nil,currentBambuManualConflict(pin.spoolID)==nil else{return false}
        return pin.matches(origin:origin,serverID:verifiedServerID,state:reviewState,mobileRowIdentity:mobileRow(pin.spoolID)?.rowIdentity,fresh:freshPhysical && reviewFresh,
                           eligibleUnbound:PlacementPolicy.verifiedWithoutCarrier(state:carriers,stock:stock,spoolID:pin.spoolID) && eligiblePoolSpool(pin.spoolID))
    }
    func eligiblePoolSpool(_ id:Int)->Bool {
        guard !legacyAliasBlocked(id),poolReady,!queuedEdits.contains(where:{$0.operation.spoolID==id}),let state=carriers,let row=state.rows?.first(where:{$0.id==id}) else{return false}
        return state.poolClaimEligible(row)
    }
    func reservePool(confirmed:Bool) async {
        guard confirmed,canReservePool,let state=carriers,let sid=verifiedServerID,let op=PoolOperation.makeReserve(state:state) else{mutationStatus="Vordruck-Bogen aktuell nicht freigegeben.";return}
        await enqueuePool(op,serverID:sid)
    }
    func claimPool(hc:String,spoolID:Int,scan:URL,confirmed:Bool,physicalIntent:IntakePhysicalRoleIntent,manualBinding:ManualPoolClaimBinding?=nil) async {
        guard physicalIntent == .existing,confirmed,eligiblePoolSpool(spoolID),let sid=verifiedServerID,let ep=endpoint,let state=carriers,
              let label=state.labelPool?.first(where:{$0.id==hc}),let row=state.rows?.first(where:{$0.id==spoolID}),
              let op=PoolOperation.makeClaim(state:state,carrier:label,row:row,endpoint:ep,scan:scan,confirmed:confirmed) else{mutationStatus="HC-QR oder Rolle nicht genau freigegeben. Keine Zuordnung.";return}
        if let manualBinding {
            guard manualBinding.carrierID==hc,manualBinding.canonicalURL==scan,
                  manualBinding.matches(serverID:sid,spoolID:spoolID,rowIdentity:mobileRow(spoolID)?.rowIdentity,endpoint:ep,state:state) else{
                mutationStatus="Der eingegebene HC-Code oder die Rolle hat sich geändert. Keine Zuordnung gesendet.";return
            }
        }
        await enqueuePool(op,serverID:sid)
    }
    private func enqueuePool(_ op:PoolOperation,serverID:String) async {
        let job=PendingPool(origin:origin,serverID:serverID,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var next=offline;next.poolEdits=(next.poolEdits ?? [])+[job]
        guard persist(next) else{return};await submitPool(job)
    }
    func retryPool(_ job:PendingPool) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return};await submitPool(job)
    }
    private func submitPool(_ job:PendingPool) async {
        guard !legacyAliasBlocked(job.operation.fillID),foreground,job.origin==origin,verifiedServerID==job.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy,
              let original=onlinePoolEdits.first(where:{$0.id==job.id && $0.status == .uncertain && $0.operation==job.operation && $0.serverID==job.serverID}) else{mutationStatus="Offener Etikettvorgang: erst denselben Server bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        if original.matchedReceipt != nil{
            _ = await checkPoolReadback(original,endpoint:ep,generation:g,attempts:4)
            return
        }
        guard carriers?.poolAvailable==true else{mutationStatus="Etikettverwaltung derzeit nicht freigegeben.";return}
        do {
            let receipt=try await LANClient(ep).editPool(job.operation)
            guard generation==g,origin==job.origin else{return}
            var next=offline;var jobs=next.poolEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.operation==job.operation && $0.serverID==job.serverID}) else{return}
            if receipt.matches(job.operation,endpoint:ep){
                jobs[idx].matchedReceipt=receipt;next.poolEdits=jobs
                let stored=jobs[idx]
                guard persist(next) else{return}
                if await checkPoolReadback(stored,endpoint:ep,generation:g,attempts:3){return}
                mutationStatus="Etikett zugeordnet; Bestandsprüfung noch offen. Dieselbe ID bleibt erhalten."
            }else if receipt.status=="HOLD" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hält Etikettvorgang.";next.poolEdits=jobs;_ = persist(next);mutationStatus=jobs[idx].message ?? "Vorgang gehalten"
            }else{mutationStatus="Unklare Etikettantwort; keine neue Vorgangs-ID."}
        }catch{mutationStatus="Etikettantwort ungeklärt; nur denselben Originalvorgang prüfen."}
    }
    private func closePoolReadback(_ job:PendingPool,endpoint ep:ServerEndpoint,generation g:UUID)->Bool{
        guard generation==g,origin==job.origin,verifiedServerID==job.serverID,lastSync != nil,!busy,
              let stored=onlinePoolEdits.first(where:{$0.id==job.id && $0.operation==job.operation && $0.status == .uncertain && $0.serverID==job.serverID}),
              let receipt=stored.matchedReceipt,let state=carriers,receipt.readback(state,operation:stored.operation,endpoint:ep) else{return false}
        var next=offline;next.poolEdits=(next.poolEdits ?? []).filter{$0.id != job.id}
        guard persist(next) else{return false}
        mutationStatus=job.operation.action == .reserveBatch ? "24 dauerhafte HC-QRs reserviert; Bogen steht bereit.":"HC exakt zugeordnet; noch inaktiv."
        return true
    }
    private func checkPoolReadback(_ job:PendingPool,endpoint ep:ServerEndpoint,generation g:UUID,attempts:Int) async->Bool{
        for attempt in 0..<attempts{
            guard foreground,generation==g,origin==job.origin,!Task.isCancelled,
                  onlinePoolEdits.contains(where:{$0.id==job.id && $0.operation==job.operation && $0.status == .uncertain}) else{return false}
            if attempt>0{try? await Task.sleep(nanoseconds:UInt64(min(attempt,3))*500_000_000)}
            guard foreground,generation==g,origin==job.origin,!Task.isCancelled else{return false}
            await refresh(allowReplay:false)
            if closePoolReadback(job,endpoint:ep,generation:g){return true}
        }
        return false
    }
    func recheckPoolReadOnly(_ job:PendingPool) async{
        guard foreground,!busy,!mutationBusy,!dataMutationBusy,job.origin==origin,let ep=endpoint,
              let stored=onlinePoolEdits.first(where:{$0.id==job.id && $0.operation==job.operation && $0.serverID==job.serverID && $0.status == .uncertain}),stored.matchedReceipt != nil else{return}
        dataMutationBusy=true;let g=generation;defer{dataMutationBusy=false}
        if !(await checkPoolReadback(stored,endpoint:ep,generation:g,attempts:4)),foreground,generation==g,origin==job.origin,!Task.isCancelled{
            mutationStatus="Etikettvorgang bestätigt; Bestandsprüfung noch offen. Keine neue Zuordnung gesendet."
        }
    }
    func discardPoolConflict(_ job:PendingPool){
        guard job.origin==origin,job.status == .conflict,!dataMutationBusy else{return}
        var next=offline;next.poolEdits=(next.poolEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    // Navigation only: supports the existing exact inactive label and its durable mark recovery.
    func canOpenExistingCarrierAttachment(_ carrier:Carrier)->Bool {
        guard freshPhysical,!carrier.active,let sid=verifiedServerID,let ep=endpoint,
              let state=carriers,state.carriers.filter({$0.currentFillID==carrier.currentFillID}).count==1,
              let current=state.carriers.first(where:{$0.currentFillID==carrier.currentFillID}),
              current.id==carrier.id,current.epoch==carrier.epoch,!current.active,
              let u=ep.carrierURL(carrier.id),RollInfoPolicy.resolve(u.absoluteString,endpoint:ep,stock:stock,carriers:state) == .carrier(carrier.id,carrier.currentFillID,false) else{return false}
        if canStartCarrier(spoolID:carrier.currentFillID){return true}
        let jobs=onlineCarrierEdits.filter{$0.operation.fillID==carrier.currentFillID}
        return jobs.count==1 && jobs.contains{job in
            job.origin==origin && job.serverID==sid && job.operation.action == .markPackaging &&
            job.operation.carrierRef==carrier.id && job.operation.epoch==carrier.epoch
        }
    }
    func existingCarrierAttachmentInput(_ carrier:Carrier)->CarrierSetupInput? {
        guard canOpenExistingCarrierAttachment(carrier),let sid=verifiedServerID else{return nil}
        return CarrierSetupInput(origin:origin,spoolID:carrier.currentFillID,expectedCarrierID:carrier.id,expectedEpoch:carrier.epoch,expectedServerID:sid,expectedRowIdentity:mobileRow(carrier.currentFillID)?.rowIdentity)
    }
    func canStartCarrier(spoolID:Int)->Bool {
        guard !legacyAliasBlocked(spoolID),verifiedServerID != nil,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,
              !queuedEdits.contains(where:{$0.operation.spoolID==spoolID}),let state=carriers else{return false}
        if let carrier=state.carriers.first(where:{$0.currentFillID==spoolID}),!carrier.active,let ep=endpoint {
            return state.pilotURL(endpoint:ep,carrier:carrier) != nil
        }
        guard let row=state.rows?.first(where:{$0.id==spoolID}) else{return false}
        return state.canIssue(row)
    }
    func pilotURL(_ carrier:Carrier)->URL? {
        guard verifiedServerID != nil,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,!queuedEdits.contains(where:{$0.operation.spoolID==carrier.currentFillID}),let ep=endpoint else{return nil}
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
        guard !legacyAliasBlocked(carrier.currentFillID),let sid=verifiedServerID,storageReady,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,verified != nil,pilotURL(carrier)==verified,let state=carriers,let ep=endpoint,
              let op=CarrierOperation.makeActivate(state:state,carrier:carrier,endpoint:ep,verified:verified,confirmed:confirmed) else{mutationStatus="Träger, Etikett und aktueller Serverstand nicht eindeutig.";return}
        let job=PendingCarrierEdit(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.carrierEdits=(data.carrierEdits ?? [])+[job]
        guard persist(data) else{return}
        await submitCarrier(job)
    }
    func canMarkPackaging(_ carrier:Carrier)->Bool {
        guard !legacyAliasBlocked(carrier.currentFillID),storageReady,verifiedServerID != nil,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,onlineBambuManualEdits.isEmpty,let state=carriers,let ep=endpoint,pilotURL(carrier) != nil else{return false}
        return CarrierOperation.makeMarkPackaging(state:state,carrier:carrier,endpoint:ep,confirmed:true) != nil
    }
    @discardableResult func markPackaging(_ carrier:Carrier,confirmed:Bool) async -> String? {
        guard confirmed,canMarkPackaging(carrier),let sid=verifiedServerID,let state=carriers,let ep=endpoint,let op=CarrierOperation.makeMarkPackaging(state:state,carrier:carrier,endpoint:ep,confirmed:true) else{mutationStatus="Verpackungsstatus nicht sicher freigegeben.";return nil}
        let job=PendingCarrierEdit(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.carrierEdits=(data.carrierEdits ?? [])+[job];guard persist(data) else{return nil};await submitCarrier(job)
        guard verifiedServerID==sid,freshPhysical,onlineCarrierEdits.isEmpty,
              let current=carriers?.carriers.first(where:{$0.currentFillID==carrier.currentFillID && $0.id==carrier.id && $0.epoch==carrier.epoch}),
              current.isPackagingFoil,current.packagingFoil?.operationID==job.id else{return nil}
        return job.id
    }
    func activatePackaged(_ carrier:Carrier,qr:URL?,nfc:URL?,confirmed:Bool) async {
        guard !legacyAliasBlocked(carrier.currentFillID),let sid=verifiedServerID,storageReady,!busy,!dataMutationBusy,!mutationBusy,onlineCarrierEdits.isEmpty,onlineProductEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,onlineBambuManualEdits.isEmpty,pilotURL(carrier) != nil,let state=carriers,let ep=endpoint,let op=CarrierOperation.makeActivatePackaged(state:state,carrier:carrier,endpoint:ep,qr:qr,nfc:nfc,confirmed:confirmed) else{mutationStatus="Dauerhafte Anbringung und QR-/NFC-Readback nicht eindeutig.";return}
        let job=PendingCarrierEdit(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.carrierEdits=(data.carrierEdits ?? [])+[job];guard persist(data) else{return};await submitCarrier(job)
    }
    func recheckCarrierReadOnly(_ job:PendingCarrierEdit) async {
        guard foreground,!busy,!mutationBusy,!dataMutationBusy,job.origin==origin,let ep=endpoint,
              onlineCarrierEdits.contains(where:{$0.id==job.id && $0.status == .uncertain}) else{return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        let closed=await checkCarrierReadback(job,endpoint:ep,generation:g,attempts:4)
        if !closed,foreground,generation==g,origin==job.origin,!Task.isCancelled,
           onlineCarrierEdits.contains(where:{$0.id==job.id && $0.status == .uncertain}){
            mutationStatus="Bestandsprüfung nach mehreren Leseversuchen noch offen. Keine neue Anfrage gesendet. Denselben Vorgang online prüfen."
        }
    }
    func retryCarrier(_ job:PendingCarrierEdit) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain,
              let stored=onlineCarrierEdits.first(where:{$0.id==job.id && $0.status == .uncertain}) else{return}
        await submitCarrier(stored,isRetry:true)
    }
    private func closeCarrierReadback(_ job:PendingCarrierEdit,endpoint ep:ServerEndpoint,generation g:UUID)->Bool {
        guard generation==g,origin==job.origin,verifiedServerID==job.serverID,lastSync != nil,!busy,
              let state=carriers,let stored=onlineCarrierEdits.first(where:{$0.id==job.id && $0.status == .uncertain}) else{return false}
        let proven:Bool
        if let receipt=stored.matchedReceipt{proven=receipt.matches(stored.operation,endpoint:ep) && receipt.readback(state,endpoint:ep)}
        else{proven=state.confirmsPackagingOperation(stored.operation,endpoint:ep)}
        guard proven else{return false}
        var readback=offline
        readback.carrierEdits=(readback.carrierEdits ?? []).filter{$0.id != job.id}
        guard persist(readback) else{return false}
        switch job.operation.action {
        case .issue:mutationStatus="HC-Träger ausgegeben. Eigenen NFC-Aufkleber beschreiben, anbringen und erneut lesen."
        case .markPackaging:mutationStatus="Verpackungsfolie zentral bestätigt. HC bleibt inaktiv."
        case .activate,.activatePackaged:mutationStatus="Träger aktiviert und zentral zurückgelesen."
        }
        return true
    }
    private func checkCarrierReadback(_ job:PendingCarrierEdit,endpoint ep:ServerEndpoint,generation g:UUID,attempts:Int) async->Bool {
        for attempt in 0..<attempts {
            guard foreground,generation==g,origin==job.origin,!Task.isCancelled else{return false}
            if attempt>0{try? await Task.sleep(nanoseconds:UInt64(min(attempt,3))*500_000_000)}
            guard foreground,generation==g,origin==job.origin,!Task.isCancelled else{return false}
            await refresh(allowReplay:false)
            if closeCarrierReadback(job,endpoint:ep,generation:g){return true}
            guard onlineCarrierEdits.contains(where:{$0.id==job.id && $0.status == .uncertain}) else{return false}
        }
        return false
    }
    private func submitCarrier(_ job:PendingCarrierEdit,isRetry:Bool=false) async {
        guard !legacyAliasBlocked(job.operation.fillID),foreground,job.origin==origin,verifiedServerID==job.serverID,let ep=endpoint,!dataMutationBusy,!mutationBusy else{mutationStatus="Trägervorgang bleibt offen. Denselben Server zuerst aktuell online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        if isRetry {
            if await checkCarrierReadback(job,endpoint:ep,generation:g,attempts:2){return}
            // A matched response already proves the server accepted the write; never POST it again.
            guard let stored=onlineCarrierEdits.first(where:{$0.id==job.id && $0.status == .uncertain && $0.operation==job.operation && $0.serverID==job.serverID}) else{return}
            if job.matchedReceipt != nil || stored.matchedReceipt != nil{mutationStatus="Server hat diesen Vorgang bestätigt. Nur die erneute Bestandsprüfung ist noch offen.";return}
            guard foreground,generation==g,origin==job.origin,verifiedServerID==job.serverID,!Task.isCancelled else{return}
        }
        do {
            let receipt=try await LANClient(ep).editCarrier(job.operation)
            guard generation==g,origin==job.origin else{return}
            var next=offline;var jobs=next.carrierEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.origin==origin}) else{return}
            if receipt.status=="HOLD" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hält den Carrier-Pilot."
                next.carrierEdits=jobs;_ = persist(next);mutationStatus=jobs[idx].message ?? "Vorgang gehalten"
            }else if receipt.matches(job.operation,endpoint:ep) {
                jobs[idx].matchedReceipt=receipt;next.carrierEdits=jobs
                guard persist(next) else{return}
                if await checkCarrierReadback(job,endpoint:ep,generation:g,attempts:3){return}
                mutationStatus="Server hat diesen Vorgang bestätigt. Bestandsprüfung noch offen; dieselbe ID bleibt erhalten."
            }else{mutationStatus="Carrier-Antwort uneindeutig – keine neue ID."}
        }catch{mutationStatus="Carrier-Antwort ungeklärt – nur denselben Vorgang online erneut prüfen."}
    }
    func discardCarrierConflict(_ job:PendingCarrierEdit){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.carrierEdits=(next.carrierEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }


    var onlineRefillEdits:[PendingRefill] {(offline.refillEdits ?? []).filter{$0.origin==origin}}
    private var refillReady:Bool {
        storageReady && verifiedServerID != nil && !busy && !dataMutationBusy && !mutationBusy &&
        pending==nil && onlineRefillEdits.isEmpty && onlineCarrierEdits.isEmpty && onlineProductEdits.isEmpty && onlinePoolEdits.isEmpty
    }
    func canIssuePack(_ spoolID:Int)->Bool {
        guard !legacyAliasBlocked(spoolID),refillReady,!queuedEdits.contains(where:{$0.operation.spoolID==spoolID}),let state=carriers,let row=state.rows?.first(where:{$0.id==spoolID}) else{return false}
        return RefillPolicy.canIssuePack(state:state,row:row)
    }
    func canReleaseForRefill(_ carrier:Carrier,scan:String)->Bool {
        guard !legacyAliasBlocked(carrier.currentFillID),refillReady,!queuedEdits.contains(where:{$0.operation.spoolID==carrier.currentFillID}),let state=carriers,let ep=endpoint else{return false}
        return RefillPolicy.canRelease(state:state,carrier:carrier,endpoint:ep,scan:scan)
    }
    func canCompleteRefill(_ carrier:Carrier,pack:RefillPack,carrierScan:String,packScan:String)->Bool {
        guard !legacyAliasBlocked(carrier.currentFillID),!legacyAliasBlocked(pack.fillID),refillReady,!queuedEdits.contains(where:{$0.operation.spoolID==carrier.currentFillID || $0.operation.spoolID==pack.fillID}),
              let state=carriers,let ep=endpoint else{return false}
        return RefillPolicy.canRefill(state:state,carrier:carrier,pack:pack,endpoint:ep,carrierScan:carrierScan,packScan:packScan)
    }
    func issueRefillPack(_ spoolID:Int,confirmed:Bool) async {
        guard canIssuePack(spoolID),let state=carriers,let row=state.rows?.first(where:{$0.id==spoolID}),let op=RefillOperation.makeIssue(state:state,row:row,confirmed:confirmed) else{mutationStatus="Packung nicht eindeutig verfügbar oder nicht bestätigt.";return}
        await startRefill(op)
    }
    func confirmRefillRelease(_ carrier:Carrier,scan:String,confirmed:Bool) async {
        guard canReleaseForRefill(carrier,scan:scan),let state=carriers,let ep=endpoint,
              let op=RefillOperation.makeRelease(state:state,carrier:carrier,endpoint:ep,scan:scan,confirmed:confirmed) else{mutationStatus="Leere Rolle, physische Entnahme oder 0 g nicht bestätigt.";return}
        await startRefill(op)
    }
    func completeRefill(_ carrier:Carrier,pack:RefillPack,carrierScan:String,packScan:String,confirmed:Bool) async {
        guard canCompleteRefill(carrier,pack:pack,carrierScan:carrierScan,packScan:packScan),let state=carriers,let ep=endpoint,
              let op=RefillOperation.makeRefill(state:state,carrier:carrier,pack:pack,endpoint:ep,carrierScan:carrierScan,packScan:packScan,confirmed:confirmed) else{mutationStatus="Träger, Entnahmebeleg, Refill-Packung und physischer Tausch müssen eindeutig bestätigt sein.";return}
        await startRefill(op)
    }
    private func startRefill(_ op:RefillOperation) async {
        guard !legacyAliasBlocked(op.oldFillID),!legacyAliasBlocked(op.newFillID),refillReady,let sid=verifiedServerID else{return}
        let job=PendingRefill(origin:origin,serverID:sid,operation:op,status:.uncertain,message:"Antwort ausstehend")
        var data=offline;data.refillEdits=(data.refillEdits ?? [])+[job]
        guard persist(data) else{return};await submitRefill(job)
    }
    func retryRefill(_ job:PendingRefill) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return}
        await submitRefill(job)
    }
    private func submitRefill(_ shown:PendingRefill) async {
        guard !busy,!Task.isCancelled,storageReady,let job=(offline.refillEdits ?? []).first(where:{
            $0.id==shown.id && $0.origin==shown.origin && $0.operation==shown.operation && $0.status == .uncertain && $0.serverID==shown.serverID
        }) else{return}
        guard !legacyAliasBlocked(job.operation.oldFillID),!legacyAliasBlocked(job.operation.newFillID),foreground,job.origin==origin,verifiedServerID==job.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mutationStatus="Refill-Vorgang offen: erst denselben Server aktuell online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do{
            let receipt:RefillReceipt
            if let stored=job.matchedReceipt {
                receipt=stored
                guard receipt.matches(job.operation,endpoint:ep) else{mutationStatus="Gespeicherter Beleg passt nicht. Serverstand prüfen, nichts erneut senden.";return}
            }else{
                receipt=try await LANClient(ep).editRefill(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation,endpoint:ep) {
                    var updated=offline
                    guard let i=updated.refillEdits?.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation && $0.status == .uncertain}) else{return}
                    updated.refillEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return}
                }
            }
            guard generation==g else{return}
            var data=offline;var jobs=data.refillEdits ?? []
            guard let idx=jobs.firstIndex(where:{$0.id==job.id && $0.origin==origin}) else{return}
            if receipt.status=="HOLD" {
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hat den Refill-Vorgang gehalten."
                data.refillEdits=jobs;_ = persist(data);mutationStatus=jobs[idx].message ?? "Vorgang gehalten"
            }else if receipt.matches(job.operation,endpoint:ep) {
                await refresh(allowReplay:false)
                guard generation==g,origin==job.origin,verifiedServerID==job.serverID,let state=carriers,lastSync != nil,receipt.readback(state,operation:job.operation,endpoint:ep) else{mutationStatus="Refill-Antwort bestätigt, aber erneuter Readback nicht exakt. Original-ID bleibt offen.";return}
                var readback=offline;readback.refillEdits=(readback.refillEdits ?? []).filter{$0.id != job.id}
                if persist(readback){
                    switch job.operation.action {
                    case .issuePack:mutationStatus="Refill-Packung ausgegeben und zurückgelesen. Nur QR, kein NFC."
                    case .confirmRelease:mutationStatus="Leerer, entnommener Träger bestätigt. Refill-Packung scannen."
                    case .refill:mutationStatus="Refill übernommen und exakt zurückgelesen. HC-ID bleibt gleich; kein Gewicht verändert."
                    }
                }
            }else{mutationStatus="Refill-Antwort uneindeutig – keine neue ID."}
        }catch{if generation==g{mutationStatus=WorkflowFailure.pending(error)}}
    }
    func discardRefillConflict(_ job:PendingRefill) {
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.refillEdits=(next.refillEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }


    var onlineEnrollments:[PendingEnrollment] {(offline.enrollmentEdits ?? []).filter{$0.origin==origin}}
    var savedEnrollmentDraft:EnrollmentDraft? {
        guard let draft=offline.enrollmentDrafts?[origin] else{return nil}
        if let identifier=draft.serverID,let actual=baseline?.inventory.serverID,identifier != actual{return nil}
        return draft
    }
    func makeEnrollmentDraft(code:String="",facts:LabelFacts?=nil)->EnrollmentDraft {
        var draft=EnrollmentDraft(origin:origin,serverID:baseline?.inventory.serverID,code:code)
        if let facts=facts{draft.absorbLabel(facts)}
        return draft
    }
    var savedEnrollmentContinuations:[EnrollmentContinuation] {
        guard let sid=verifiedServerID else{return []}
        return offline.continuations(origin:origin,serverID:sid)
    }
    func savedEnrollmentContinuation(spoolID:Int,draftID:UUID?=nil)->EnrollmentContinuation? {
        let pins=savedEnrollmentContinuations.filter{$0.spoolID==spoolID && (draftID==nil || $0.draftID==draftID)}
        return pins.count==1 ? pins.first:nil
    }
    func enrollmentContinuationReady(_ pin:EnrollmentContinuation)->Bool {
        freshPhysical && savedEnrollmentContinuation(spoolID:pin.spoolID,draftID:pin.draftID)==pin && pin.matches(origin:origin,serverID:verifiedServerID,rowIdentity:mobileRow(pin.spoolID)?.rowIdentity,spoolID:pin.spoolID) && stock.filter{$0.id==pin.spoolID && $0.archived != true}.count==1
    }
    func finishEnrollmentContinuation(spoolID:Int){
        guard let pin=savedEnrollmentContinuation(spoolID:spoolID),enrollmentContinuationReady(pin) else{return}
        var next=offline;next.removeContinuation(pin);_ = persist(next)
    }
    private func captureEnrollmentContinuation(_ next:inout OfflineData,origin:String,serverID:String,rowIdentity:String?,operationID:String,draftID:UUID,spoolID:Int)->Bool{
        guard let row=rowIdentity else{return false}
        let pin=EnrollmentContinuation(origin:origin,serverID:serverID,rowIdentity:row,operationID:operationID,draftID:draftID,spoolID:spoolID)
        return next.recordContinuation(pin)
    }
    func saveEnrollmentDraft(_ draft:EnrollmentDraft,replacing:Bool=false)->Bool {
        guard storageReady,draft.origin==origin,!origin.isEmpty,
              draft.serverID==nil || draft.serverID==baseline?.inventory.serverID else{return false}
        var next=offline;var values=next.enrollmentDrafts ?? [:]
        if let prior=values[origin],prior.draftID != draft.draftID{
            guard replacing,!onlineEnrollments.contains(where:{$0.draftID==prior.draftID}),!onlineV5Edits.contains(where:{$0.draftID==prior.draftID}),!onlineNewProductEdits.contains(where:{$0.draftID==prior.draftID}) else{mobileStatus="Ein anderer Entwurf ist bereits gespeichert. Erst ausdrücklich ersetzen oder fortsetzen.";return false}
        }
        values[origin]=draft;next.enrollmentDrafts=values
        if persist(next){mobileStatus="Lokaler Artikelentwurf gespeichert. Kein Servereintrag und keine automatische Übernahme.";return true};return false
    }
    func dropEnrollmentDraft(_ draft:EnrollmentDraft) {
        guard draft.origin==origin else{return}
        var next=offline;var values=next.enrollmentDrafts ?? [:]
        if values[origin]?.draftID==draft.draftID{values.removeValue(forKey:origin);next.enrollmentDrafts=values;_ = persist(next)}
    }
    func enrollmentChoices(query:String="",code:String="")->[EnrollmentChoice] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        var unique:[Int:EnrollmentChoice]=[:]
        for spool in stock {
            guard let f=spool.filament,let id=f.id,id>0 else{continue}
            if !code.isEmpty && f.articleNumber?.caseInsensitiveCompare(code) != .orderedSame{continue}
            let title=spool.title+" · "+(f.material ?? "")
            if !q.isEmpty && !title.localizedCaseInsensitiveContains(q) && !(f.articleNumber ?? "").localizedCaseInsensitiveContains(q){continue}
            unique[id]=EnrollmentChoice(productID:id,title:title,article:f.articleNumber)
        }
        return unique.values.sorted{$0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending}
    }
    func enrollmentDraftChoices(_ draft:EnrollmentDraft)->[EnrollmentChoice] {
        let vendor=(draft.vendor ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let material=draft.material.trimmingCharacters(in:.whitespacesAndNewlines)
        let name=draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !vendor.isEmpty,!material.isEmpty else{return []}
        var choices:[Int:EnrollmentChoice]=[:]
        for spool in stock {
            guard let f=spool.filament,let id=f.id,id>0,f.vendor?.name?.caseInsensitiveCompare(vendor) == .orderedSame,f.material?.caseInsensitiveCompare(material) == .orderedSame else{continue}
            if !draft.code.isEmpty && f.articleNumber?.caseInsensitiveCompare(draft.code) != .orderedSame{continue}
            if let color=draft.color,color.exactHex && !color.matchesExact(f.colors){continue}
            if !name.isEmpty && f.name?.caseInsensitiveCompare(name) != .orderedSame{continue}
            choices[id]=EnrollmentChoice(productID:id,title:spool.title,article:f.articleNumber)
        }
        return choices.values.sorted{$0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending}
    }
    @Published private(set) var enrollmentLookupVerified=false
    func enrollmentMatches(code:String) async -> [EnrollmentChoice] {
        enrollmentLookupVerified=false
        let local=enrollmentChoices(code:code)
        if code.isEmpty || !local.isEmpty{enrollmentLookupVerified=true;return local}
        guard verifiedServerID != nil,let ep=endpoint else{return []}
        let g=generation;let epoch=lifecycle.epoch
        do {
            let id=try await LANClient(ep).packagingProductID(code)
            guard auxReadCurrent(g:g,epoch:epoch) else{return []};enrollmentLookupVerified=true
            if let id=id{
                return [EnrollmentChoice(productID:id,title:"Passender Produktcode im Server",article:code)]
            }
        }catch{guard auxReadCurrent(g:g,epoch:epoch),!InventoryReadLifecycle.isCancellation(error) else{return []};mobileStatus="Keine eindeutige serverseitige Artikelzuordnung."}
        return []
    }
    func loadKnownUsedEnrollmentProduct(_ id:Int) async->EnrollmentProduct? {
        guard foreground,freshPhysical,let ep=endpoint,let sid=verifiedServerID else{return nil}
        let g=generation,epoch=lifecycle.epoch
        do{let cap=try await LANClient(ep).knownUsedEnrollmentCapability()
            guard auxReadCurrent(g:g,epoch:epoch),cap.serverID==sid,verifiedServerID==sid else{return nil}
            let value=try await LANClient(ep).knownUsedEnrollmentProduct(id)
            guard auxReadCurrent(g:g,epoch:epoch),value.serverID==sid,verifiedServerID==sid else{return nil};return value
        }catch{return nil}
    }
    func loadEnrollmentProduct(_ id:Int) async->EnrollmentProduct? {
        guard let sid=verifiedServerID,!busy,!mutationBusy,!dataMutationBusy,let ep=endpoint else{return nil}
        let g=generation;let epoch=lifecycle.epoch
        do{
            let value=try await LANClient(ep).enrollmentProduct(id)
            guard auxReadCurrent(g:g,epoch:epoch),value.serverID==sid else{return nil};return value
        }catch{guard auxReadCurrent(g:g,epoch:epoch),!InventoryReadLifecycle.isCancellation(error) else{return nil};mobileStatus="Produktaufnahme nicht online verfügbar: "+WorkflowFailure.classify(error).explanation;return nil}
    }
    var onlineVisualColorEdits:[PendingVisualColor]{(offline.visualColorEdits ?? []).filter{$0.origin==origin}}
    // Read-only, last server-confirmed visual choice. It can remain visible during a
    // refresh, but only on the exact current/cached server, row, product and carrier.
    // The independently expiring editor proof below is still required for every edit.
    private func structuralVisualColorCarrier(spoolID:Int,productID:Int)->Carrier? {
        VisualColorStructuralScope.carrier(spoolID:spoolID,productID:productID,stock:stock,slots:slots,carriers:carriers,
            manualBlocked:currentBambuManual(spoolID) != nil || currentBambuManualConflict(spoolID) != nil,aliasBlocked:aliasRequiresV2(spoolID))
    }
    private func visualDisplayPinMatches(_ pin:VisualColorDisplayPin)->Bool {
        guard let base=baseline?.inventory,offline.snapshots[origin]?.serverID==base.serverID,
              let s=stock.first(where:{$0.id==pin.spoolID}),let product=s.filament,let pid=product.id,
              let fp=VisualColorStructuralScope.productFingerprint(product),let row=mobileRow(s.id),row.valid,
              let carrier=structuralVisualColorCarrier(spoolID:s.id,productID:pid) else{return false}
        return pin.matches(origin:origin,serverID:base.serverID,carrierID:carrier.id,productID:pid,spoolID:s.id,rowIdentity:row.rowIdentity,nativeColor:product.colorHex,nativeMulti:product.multiColorHexes,productFingerprint:fp)
    }
    func visualDisplayChoice(for s:Spool)->VisualColorChoice? {
        guard let pin=visualDisplayColors[s.id],let product=s.filament,
              VisualColorStructuralScope.productFingerprint(product)==pin.productFingerprint,visualDisplayPinMatches(pin) else{return nil}
        return pin.choice
    }
    // A confirmed new inventory snapshot may invalidate eligibility or product
    // identity without changing ids/native colors. Retire both the pin and its
    // outstanding tokens; a later return to eligible scope must read again.
    private func pruneVisualDisplay(){
        let invalid=visualDisplayColors.values.filter{!visualDisplayPinMatches($0)}.map{$0.spoolID}
        for id in invalid{visualDisplayColors.removeValue(forKey:id);visualReadFence.invalidate(spoolID:id)}
    }
    func displayColors(for s:Spool)->[FilamentColor] {
        visualDisplayChoice(for:s)?.displayHexes.compactMap{FilamentColor.parse($0)} ?? s.filament?.colors ?? []
    }
    private func reconcileVisualDisplay(_ snap:VisualColorSnapshot,cap:VisualColorCapability,host:String,serverID:String,token:UUID) {
        guard visualReadFence.accepts(spoolID:snap.spoolID,token:token),visualSnapshotMatchesLocal(snap,host:host,serverID:serverID),let carrier=localVisualColorCarrier(spoolID:snap.spoolID,productID:snap.productID),
              let row=mobileRow(snap.spoolID),row.valid,let product=stock.first(where:{$0.id==snap.spoolID && $0.archived != true})?.filament,let pid=product.id,pid==snap.productID,let fp=VisualColorStructuralScope.productFingerprint(product) else{return}
        visualDisplayColors[snap.spoolID]=VisualColorDisplayPin.make(origin:host,serverID:serverID,carrierID:carrier.id,productID:pid,spoolID:snap.spoolID,rowIdentity:row.rowIdentity,nativeColor:product.colorHex,nativeMulti:product.multiColorHexes,productFingerprint:fp,capability:cap,snapshot:snap)
        // Recover only an exact already-durable receipt. A matching displayed choice
        // without the original receipt is not evidence that this operation applied.
        if !busy,!mutationBusy,!dataMutationBusy,let job=onlineVisualColorEdits.first(where:{$0.status == .uncertain && $0.operation.spoolID==snap.spoolID && $0.operation.serverID==serverID}),
           let receipt=job.receipt,receipt.readback(snap,operation:job.operation){
            var next=offline;next.visualColorEdits=(next.visualColorEdits ?? []).filter{!($0.origin==host && $0.operation==job.operation)}
            if persist(next){visualColorStatus="Visuelle Näherung exakt bestätigt; native Farbe und Bestand unverändert."}
        }
    }
    func claimVisualDetailPriority(spoolID:Int,owner:UUID,host:String){
        guard origin==host,spoolID>0 else{return}
        visualReadFence.claimPriority(spoolID:spoolID,owner:owner)
    }
    func releaseVisualDetailPriority(spoolID:Int,owner:UUID,host:String){
        guard origin==host else{return}
        visualReadFence.releasePriority(spoolID:spoolID,owner:owner)
    }
    private func refreshVisualInventory() async {
        guard visualInventoryReadID==nil,!busy,!mutationBusy,!dataMutationBusy,let ep=endpoint,let sid=verifiedServerID,let at=baseline?.fetchedAt else{return}
        let g=generation,epoch=lifecycle.epoch,host=origin,id=UUID(),api=LANClient(ep)
        let candidates=stock.filter{s in guard !visualReadFence.hasPriority(spoolID:s.id),let pid=s.filament?.id else{return false};return localVisualColorCarrier(spoolID:s.id,productID:pid) != nil}
        let priority=onlineVisualColorEdits.map{$0.operation.spoolID}+candidates.filter{$0.filament?.colors.isEmpty != false && visualDisplayChoice(for:$0)==nil}.map{$0.id}
        let ids=VisualColorDisplayPin.batchIDs(eligible:candidates.map{$0.id},priority:priority,cursor:visualInventoryCursor)
        guard !ids.isEmpty else{return}
        visualInventoryReadID=id
        defer{if visualInventoryReadID==id{visualInventoryReadID=nil}}
        func current()->Bool{visualInventoryReadID==id && auxReadCurrent(g:g,epoch:epoch) && origin==host && verifiedServerID==sid && baseline?.fetchedAt==at && !busy && !mutationBusy && !dataMutationBusy}
        do {
            let cap=try await api.visualColorCapability()
            guard current(),cap.permits(serverID:sid) else{return}
            for spoolID in ids {
                if visualReadFence.hasPriority(spoolID:spoolID){continue}
                guard current(),let pid=stock.first(where:{$0.id==spoolID})?.filament?.id,localVisualColorCarrier(spoolID:spoolID,productID:pid) != nil else{return}
                let token=visualReadFence.begin(spoolID:spoolID)
                let snap=try await api.visualColorOverlay(productID:pid,spoolID:spoolID)
                guard current(),snap.serverID==sid,snap.spoolID==spoolID,snap.productID==pid else{return}
                guard visualReadFence.accepts(spoolID:spoolID,token:token) else{continue}
                // The exact role is no longer display-eligible, so retire its cached overlay.
                if !snap.eligibleValid{visualDisplayColors.removeValue(forKey:spoolID);visualReadFence.invalidate(spoolID:spoolID)}
                else{reconcileVisualDisplay(snap,cap:cap,host:host,serverID:sid,token:token)}
                visualInventoryCursor=(visualInventoryCursor+1)%max(1,candidates.count)
            }
        }catch{/* transient read only; no POST and no loop on authority failure */}
    }
    private func localVisualColorCarrier(spoolID:Int,productID:Int)->Carrier? {
        guard storageReady,foreground,freshPhysical,verifiedServerID != nil,
              !hasShelfPendingWork(spoolID:spoolID),!onlineProductEdits.contains(where:{$0.operation.productID==productID}),
              !onlineLabelEvidence.contains(where:{$0.productID==productID}),!onlineReviewEdits.contains(where:{$0.operation.spoolID==spoolID}) else{return nil}
        return structuralVisualColorCarrier(spoolID:spoolID,productID:productID)
    }
    private func visualSnapshotMatchesLocal(_ s:VisualColorSnapshot,host:String,serverID:String)->Bool {
        guard s.eligibleValid,s.serverID==serverID,origin==host,verifiedServerID==serverID,mobileRow(s.spoolID)?.rowIdentity==s.spoolRowIdentity,
              let native=stock.first(where:{$0.id==s.spoolID && $0.archived != true && $0.filament?.id==s.productID})?.filament,
              native.colorHex==s.nativeColorHex,native.multiColorHexes==s.nativeMultiColorHexes else{return false}
        return localVisualColorCarrier(spoolID:s.spoolID,productID:s.productID) != nil
    }
    private func currentVisualProductFingerprint(spoolID:Int)->Data? {
        guard let product=stock.first(where:{$0.id==spoolID})?.filament else{return nil}
        return VisualColorStructuralScope.productFingerprint(product)
    }
    func visualColorProofCurrent(_ proof:VisualColorProof)->Bool {
        proof.origin==origin && generation==proof.generation && visualReadFence.accepts(spoolID:proof.snapshot.spoolID,token:proof.readToken) && currentVisualProductFingerprint(spoolID:proof.snapshot.spoolID)==proof.productFingerprint && lifecycle.accepts(proof.epoch,cancelled:Task.isCancelled) && baseline?.fetchedAt==proof.baselineAt && Date().timeIntervalSince(proof.fetchedAt)<=45 && proof.capability.permits(serverID:proof.snapshot.serverID) && visualSnapshotMatchesLocal(proof.snapshot,host:proof.origin,serverID:proof.snapshot.serverID) && localVisualColorCarrier(spoolID:proof.snapshot.spoolID,productID:proof.snapshot.productID)?.id==proof.carrierID
    }
    func loadVisualColor(spoolID:Int) async->VisualColorProof? {
        guard !busy,!mutationBusy,!dataMutationBusy,let ep=endpoint,let sid=verifiedServerID,let at=baseline?.fetchedAt,
              let pid=stock.first(where:{$0.id==spoolID && $0.archived != true})?.filament?.id,
              let carrier=localVisualColorCarrier(spoolID:spoolID,productID:pid),let fp=currentVisualProductFingerprint(spoolID:spoolID) else{return nil}
        let g=generation,epoch=lifecycle.epoch,host=origin,started=Date(),api=LANClient(ep)
        do {
            let cap=try await api.visualColorCapability()
            guard auxReadCurrent(g:g,epoch:epoch),origin==host,baseline?.fetchedAt==at,verifiedServerID==sid,cap.permits(serverID:sid),!busy,!dataMutationBusy,!mutationBusy else{return nil}
            let token=visualReadFence.begin(spoolID:spoolID)
            let snap=try await api.visualColorOverlay(productID:pid,spoolID:spoolID)
            guard auxReadCurrent(g:g,epoch:epoch),origin==host,verifiedServerID==sid,baseline?.fetchedAt==at,!busy,!mutationBusy,!dataMutationBusy,
                  visualReadFence.accepts(spoolID:spoolID,token:token),snap.serverID==sid,snap.spoolID==spoolID,snap.productID==pid else{return nil}
            if !snap.eligibleValid{visualDisplayColors.removeValue(forKey:spoolID);visualReadFence.invalidate(spoolID:spoolID);return nil}
            let proof=VisualColorProof(origin:host,generation:g,epoch:epoch,baselineAt:at,fetchedAt:started,carrierID:carrier.id,readToken:token,productFingerprint:fp,capability:cap,snapshot:snap)
            guard visualColorProofCurrent(proof),!busy,!dataMutationBusy,!mutationBusy else{return nil}
            reconcileVisualDisplay(snap,cap:cap,host:host,serverID:sid,token:token)
            return proof
        }catch{return nil}
    }
    func saveVisualColor(_ proof:VisualColorProof,visual:VisualColorChoice,confirmed:Bool) async {
        guard !busy,!mutationBusy,!dataMutationBusy,visualColorProofCurrent(proof),
              !(offline.visualColorEdits ?? []).contains(where:{$0.operation.serverID==proof.snapshot.serverID && ($0.operation.spoolID==proof.snapshot.spoolID || $0.operation.productID==proof.snapshot.productID)}),
              let op=VisualColorOperation.make(snapshot:proof.snapshot,capability:proof.capability,visual:visual,confirmed:confirmed) else{visualColorStatus="Keine eindeutige neue Visualisierung freigegeben.";return}
        var next=offline;let job=PendingVisualColor(origin:origin,operation:op,status:.queued);next.visualColorEdits=(next.visualColorEdits ?? [])+[job]
        guard persist(next) else{return};await submitVisualColor(job)
    }
    func retryVisualColor(_ job:PendingVisualColor) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.origin==origin,onlineVisualColorEdits.contains(job),job.status != .conflict,verifiedServerID==job.operation.serverID else{visualColorStatus="Originalserver oder Rolle nicht frisch bestätigt; kein Schreibvorgang.";return}
        await submitVisualColor(job)
    }
    func dismissVisualColorConflict(_ job:PendingVisualColor){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict,onlineVisualColorEdits.contains(job) else{return}
        var next=offline;next.visualColorEdits=(next.visualColorEdits ?? []).filter{$0.id != job.id};if persist(next){visualColorStatus="Abgelehnter Farbwert abgeschlossen. Neu laden und bewusst wählen."}
    }
    private func submitVisualColor(_ job:PendingVisualColor) async {
        let op=job.operation
        guard storageReady,foreground,!busy,!mutationBusy,!dataMutationBusy,job.origin==origin,verifiedServerID==op.serverID,onlineVisualColorEdits.contains(job),job.status != .conflict,op.valid,
              localVisualColorCarrier(spoolID:op.spoolID,productID:op.productID) != nil,let ep=endpoint,let at=baseline?.fetchedAt else{return}
        let host=origin,g=generation,epoch=lifecycle.epoch,api=LANClient(ep)
        dataMutationBusy=true;defer{dataMutationBusy=false}
        visualReadFence.invalidate(spoolID:op.spoolID)
        let token=visualReadFence.begin(spoolID:op.spoolID)
        func current()->Bool{visualReadFence.accepts(spoolID:op.spoolID,token:token) && auxReadCurrent(g:g,epoch:epoch) && origin==host && verifiedServerID==op.serverID && baseline?.fetchedAt==at && localVisualColorCarrier(spoolID:op.spoolID,productID:op.productID) != nil}
        func retireIneligible(_ snap:VisualColorSnapshot){
            guard current(),snap.serverID==op.serverID,snap.spoolID==op.spoolID,snap.productID==op.productID,!snap.eligibleValid else{return}
            visualDisplayColors.removeValue(forKey:op.spoolID);visualReadFence.invalidate(spoolID:op.spoolID)
        }
        func store(_ status:MobileQueueStatus,receipt:VisualColorReceipt?)->Bool {
            var next=offline;guard let i=next.visualColorEdits?.firstIndex(where:{$0.origin==host && $0.operation==op && $0.status != .conflict}) else{return false};next.visualColorEdits?[i].status=status;next.visualColorEdits?[i].receipt=receipt;return persist(next)
        }
        func finish(){var next=offline;next.visualColorEdits=(next.visualColorEdits ?? []).filter{!($0.origin==host && $0.operation==op)};if persist(next){visualColorStatus="Visuelle Näherung exakt bestätigt; native Farbe und Bestand unverändert."}}
        do {
            let cap=try await api.visualColorCapability()
            guard current(),cap.permits(serverID:op.serverID) else{visualColorStatus="Visueller Farbserver nicht freigegeben; kein Schreibvorgang.";return}
            let state=try await api.visualColorOverlay(productID:op.productID,spoolID:op.spoolID)
            retireIneligible(state)
            guard current(),op.sameScope(state),visualSnapshotMatchesLocal(state,host:host,serverID:op.serverID) else{visualColorStatus="Rolle oder Farbstand nicht sicher freigegeben; Originalvorgang bleibt offen.";return}
            reconcileVisualDisplay(state,cap:cap,host:host,serverID:op.serverID,token:token)
            if let receipt=job.receipt {
                // A stored APPLIED receipt is GET-only recovery, even when current readback differs.
                if receipt.readback(state,operation:op){finish()}
                else{visualColorStatus="Serverbeleg vorhanden, aktueller Farbstand weicht ab. Kein erneut gesendeter Vorgang."}
                return
            }
            guard job.status != .queued || op.matchesExpected(state) else{
                if store(.conflict,receipt:nil){visualColorStatus="Farbstand vor Versand geändert. Nichts gesendet."};return
            }
            guard current(),onlineVisualColorEdits.contains(job),store(.uncertain,receipt:nil),current() else{return}
            // Exactly one explicit original UUID/payload. No loop, no automatic resend.
            let receipt=try await api.saveVisualColorOverlay(op,capability:cap)
            guard generation==g,origin==host else{return}
            if receipt.exactConflict(op){if store(.conflict,receipt:receipt){visualColorStatus="Farbkonflikt; vorhandener Stand bleibt unverändert."};return}
            guard receipt.matches(op),store(.uncertain,receipt:receipt) else{return}
            guard current() else{return}
            let afterCap=try await api.visualColorCapability();guard current(),afterCap.permits(serverID:op.serverID) else{return}
            let after=try await api.visualColorOverlay(productID:op.productID,spoolID:op.spoolID)
            retireIneligible(after)
            guard current(),visualSnapshotMatchesLocal(after,host:host,serverID:op.serverID),receipt.readback(after,operation:op) else{visualColorStatus="Farbbeleg gespeichert. Exakter aktueller Readback steht aus.";return}
            reconcileVisualDisplay(after,cap:afterCap,host:host,serverID:op.serverID,token:token)
            finish()
        }catch{
            guard generation==g,origin==host else{return}
            visualColorStatus=WorkflowFailure.pending(error)
            // A POST response or subsequent GET may fail after commit. Probe once via
            // GET only. Never infer the original receipt from coincidentally equal color.
            guard [WorkflowFailure.unavailable,.timedOut,.offline].contains(WorkflowFailure.classify(error)),current() else{return}
            do{
                let cap=try await api.visualColorCapability()
                guard current(),cap.permits(serverID:op.serverID) else{return}
                let snap=try await api.visualColorOverlay(productID:op.productID,spoolID:op.spoolID)
                retireIneligible(snap)
                guard current(),op.sameScope(snap),visualSnapshotMatchesLocal(snap,host:host,serverID:op.serverID) else{return}
                reconcileVisualDisplay(snap,cap:cap,host:host,serverID:op.serverID,token:token)
                if let stored=onlineVisualColorEdits.first(where:{$0.operation==op})?.receipt,stored.readback(snap,operation:op){finish()}
                else if snap.visual==op.visual{visualColorStatus="Deine Farbe ist im aktuellen Serverstand sichtbar. Originalbeleg fehlt noch; keine erneute Übertragung ohne deine Auswahl."}
            }catch{/* next ordinary read will retry display, never mutation */}
        }
    }
    var onlineLabelEvidence:[PendingLabelEvidence]{(offline.labelEvidenceEdits ?? []).filter{$0.origin==origin}}
    private func captureEvidence(_ next:inout OfflineData,draftID:UUID,serverID:String,productID:Int,spoolID:Int,rowIdentity:String?,host:String){
        guard let draft=next.enrollmentDrafts?[host],draft.draftID==draftID,let rowIdentity=rowIdentity,let evidence=ProductLabelEvidence.from(draft) else{return}
        var jobs=next.labelEvidenceEdits ?? []
        guard !jobs.contains(where:{$0.origin==host && $0.serverID==serverID && $0.spoolID==spoolID}) else{return}
        jobs.append(PendingLabelEvidence(origin:host,serverID:serverID,productID:productID,spoolID:spoolID,enrollmentRowIdentity:rowIdentity,evidence:evidence));next.labelEvidenceEdits=jobs
    }
    func readPrintedLabelSN(spoolID:Int) async->SpoolPrintedLabelSN? {
        guard freshPhysical,let sid=verifiedServerID,let ep=endpoint,stock.contains(where:{$0.id==spoolID}) else{return nil}
        let g=generation
        do{let result=try await LANClient(ep).printedLabelSN(spoolID:spoolID)
            guard generation==g,origin==ep.origin.absoluteString,result.serverID==sid,verifiedServerID==sid,foreground else{return nil}
            return result
        }catch{return nil}
    }
    func readLabelEvidence(spoolID:Int) async->LabelEvidenceSnapshot? {
        guard freshPhysical,let sid=verifiedServerID,let ep=endpoint,let pid=stock.first(where:{$0.id==spoolID})?.filament?.id else{return nil}
        let g=generation
        do{let result=try await LANClient(ep).labelEvidence(productID:pid,spoolID:spoolID);guard generation==g,origin==ep.origin.absoluteString,result.serverID==sid,verifiedServerID==sid else{return nil};return result}catch{return nil}
    }
    func retryLabelEvidence(_ id:UUID,onlyUnattempted:Bool=false) async {
        guard !busy,!dataMutationBusy,!mutationBusy,storageReady,let job=onlineLabelEvidence.first(where:{$0.id==id && !$0.conflict && (!onlyUnattempted || $0.operation==nil)}) else{return}
        dataMutationBusy=true;defer{dataMutationBusy=false};await submitLabelEvidence(job.id)
    }
    private func submitLabelEvidence(_ id:UUID) async {
        guard foreground,storageReady,let ep=endpoint,let sid=verifiedServerID,var job=onlineLabelEvidence.first(where:{$0.id==id && !$0.conflict && $0.serverID==sid}) else{return}
        let g=generation
        func sameServer()->Bool {generation==g && origin==job.origin && verifiedServerID==job.serverID}
        func setConflict(){var next=offline;guard let i=next.labelEvidenceEdits?.firstIndex(where:{$0.id==id}) else{return};next.labelEvidenceEdits?[i].conflict=true;_ = persist(next)}
        func finish(){var next=offline;next.labelEvidenceEdits=(next.labelEvidenceEdits ?? []).filter{$0.id != id};_ = persist(next)}
        do {
            if job.operation==nil {
                let snapshot=try await LANClient(ep).labelEvidence(productID:job.productID,spoolID:job.spoolID)
                guard sameServer(),snapshot.serverID==sid else{return}
                guard snapshot.spoolRowIdentity==job.enrollmentRowIdentity else{setConflict();return}
                if snapshot.evidence==job.evidence {finish();return}
                if snapshot.evidence != nil {setConflict();return}
                guard let op=LabelEvidenceOperation.make(snapshot:snapshot,evidence:job.evidence) else{return}
                job.operation=op;var next=offline;guard let i=next.labelEvidenceEdits?.firstIndex(where:{$0.id==id}) else{return};next.labelEvidenceEdits?[i]=job;guard persist(next) else{return}
            }
            guard sameServer(),let op=job.operation else{return}
            let receipt:LabelEvidenceReceipt
            if let stored=job.matchedReceipt {
                guard stored.matches(op) else{return}
                receipt=stored
            }else{
                receipt=try await LANClient(ep).saveLabelEvidence(op)
                if receipt.matches(op),generation==g,origin==job.origin {
                    var updated=offline
                    guard let i=updated.labelEvidenceEdits?.firstIndex(where:{$0.id==id && !$0.conflict && $0.operation==op}) else{return}
                    updated.labelEvidenceEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return}
                }
            }
            guard sameServer() else{return}
            if receipt.matches(op){let state=try await LANClient(ep).labelEvidence(productID:job.productID,spoolID:job.spoolID);guard sameServer(),state.serverID==sid,state.productIdentity==op.productIdentity,state.spoolRowIdentity==op.spoolRowIdentity,state.evidence==job.evidence else{return};finish()}
            else if receipt.status=="CONFLICT" || receipt.status=="INVALID"{setConflict()}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    var onlineV5Edits:[PendingV5] {(offline.v5Edits ?? []).filter{$0.origin==origin}}
    func loadV5Preflight(printedLabelSN:String?=nil,carrierKind:CarrierKind?=nil) async->V5Preflight? {
        guard newProductReady,onlineV5Edits.isEmpty,let sid=verifiedServerID,let ep=endpoint else{return nil}
        let g=generation;let epoch=lifecycle.epoch
        do{let result=try await LANClient(ep).intakeV5Preflight(repeatableSN:PrintedManufacturerLabelSN.clean(printedLabelSN) != nil,carrierKind:carrierKind != nil);guard auxReadCurrent(g:g,epoch:epoch),result.serverID==sid else{return nil};return result}
        catch{guard auxReadCurrent(g:g,epoch:epoch),!InventoryReadLifecycle.isCancellation(error) else{return nil};mobileStatus="Aufnahme mit Restmengen-/Dichteherkunft auf diesem Server noch nicht freigegeben.";return nil}
    }
    func saveV5(preflight:V5Preflight,draft:EnrollmentDraft,productConfirmed:Bool,physicalConfirmed:Bool,physicalIntent:IntakePhysicalRoleIntent,createVendor:Bool,deferEvidence:Bool=false) async {
        guard PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:physicalConfirmed),resolvedDuplicateRejection(draft:draft)==nil,newProductReady,onlineV5Edits.isEmpty,draft.origin==origin,verifiedServerID==preflight.serverID,
              let op=V5Operation.make(preflight:preflight,draft:draft,productConfirmed:productConfirmed,physicalConfirmed:physicalConfirmed,createVendor:createVendor) else{mobileStatus="Neue Rolle oder Herkunft der Angaben nicht vollständig bestätigt.";return}
        let job=PendingV5(origin:origin,draftID:draft.draftID,operation:op,status:.uncertain,message:"Aufnahme noch nicht bestätigt.")
        var next=offline;next.v5Edits=(next.v5Edits ?? [])+[job];var drafts=next.enrollmentDrafts ?? [:];drafts[origin]=draft;next.enrollmentDrafts=drafts
        guard persist(next) else{return};await submitV5(job,deferEvidence:deferEvidence)
    }
    func retryV5(_ job:PendingV5,deferEvidence:Bool=false) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain,onlineV5Edits.contains(where:{$0.id==job.id && $0.status == .uncertain}) else{return};await submitV5(job,deferEvidence:deferEvidence)
    }
    func acknowledgeV5KindSupersession(_ shown:PendingV5,deferEvidence:Bool=false) async {
        guard !busy,!mutationBusy,!dataMutationBusy,let proof=shown.kindSupersession,
              let job=onlineV5Edits.first(where:{$0.id==shown.id && $0.status == .uncertain && $0.operation==shown.operation && $0.kindSupersession==proof}) else{return}
        await submitV5(job,deferEvidence:deferEvidence,acknowledgedKind:proof)
    }
    private func submitV5(_ originalJob:PendingV5,deferEvidence:Bool=false,acknowledgedKind:EnrollmentKindSupersession?=nil) async {
        guard let job=onlineV5Edits.first(where:{$0.id==originalJob.id && $0.operation==originalJob.operation && $0.status == .uncertain}),
              foreground,job.origin==origin,verifiedServerID==job.operation.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mobileStatus="Aufnahme offen: erst denselben Server bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do {
            let receipt:V5Receipt
            if let matched=job.matchedReceipt{
                guard matched.matches(job.operation) else{mobileStatus="Gespeicherter Aufnahmebeleg widerspricht dem Original. Kein erneuter Versand.";return}
                receipt=matched
            }else{
                receipt=try await LANClient(ep).enrollV5(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation){
                    var received=offline
                    guard let index=received.v5Edits?.firstIndex(where:{$0.id==job.id && $0.operation==job.operation && $0.status == .uncertain && $0.matchedReceipt==nil}) else{return}
                    received.v5Edits?[index].matchedReceipt=receipt
                    guard persist(received) else{return}
                }
            }
            guard generation==g else{return}
            if receipt.matches(job.operation),let id=receipt.spoolID {
                await refresh(allowReplay:false)
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,lastSync != nil,v5Readback(receipt,operation:job.operation,id:id) else{mobileStatus="Aufnahme bestätigt, Herkunft oder Restmenge noch nicht exakt zurückgelesen. Original-ID bleibt offen.";return}
                guard await verifyPrintedLabelSN(job.operation.base.manufacturerLabelSN,id:id,rowIdentity:receipt.rowIdentity,serverID:job.operation.serverID,host:job.origin,g:g) else{mobileStatus="Gedrucktes S/N noch nicht genau zurueckgelesen; derselbe Vorgang bleibt offen.";return}
                if let kind=job.operation.base.carrierKind{
                    guard let identity=receipt.rowIdentity,let state=await enrollmentCarrierKindSnapshot(id:id,rowIdentity:identity,serverID:job.operation.serverID,host:job.origin,g:g) else{
                        mobileStatus="Trägertyp noch nicht exakt zurückgelesen. Originalvorgang bleibt offen.";return
                    }
                    if state.matches(serverID:job.operation.serverID,spoolID:id,rowIdentity:identity,kind:kind,revision:job.operation.operationID){
                        guard job.kindSupersession==nil else{mobileStatus="Der Typbeleg widerspricht dem zuvor neueren Serverstand. Originalvorgang bleibt offen.";return}
                    }else{
                        guard let proof=EnrollmentKindSupersession.make(receipt:receipt,op:job.operation,current:state) else{
                            mobileStatus="Trägertyp noch nicht exakt zurückgelesen. Originalvorgang bleibt offen.";return
                        }
                        if acknowledgedKind != proof || job.kindSupersession != proof{
                            var next=offline
                            if let index=next.v5Edits?.firstIndex(where:{$0.id==job.id}){
                                next.v5Edits?[index].kindSupersession=proof
                                next.v5Edits?[index].message="Rolle "+proof.spoolReference+" bereits gespeichert. Neuerer Typ: "+proof.currentKind.display+". Vorhandene Rolle ausdrücklich übernehmen."
                            }
                            guard persist(next) else{return}
                            mobileStatus="Vorhandene "+proof.spoolReference+"; neuerer Typ "+proof.currentKind.display+". Keine neue Rolle."
                            return
                        }
                    }
                }
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return}
                var next=offline;guard captureEnrollmentContinuation(&next,origin:job.origin,serverID:job.operation.serverID,rowIdentity:receipt.rowIdentity,operationID:job.id,draftID:job.draftID,spoolID:id) else{mobileStatus="Aufnahmebeleg lokal nicht eindeutig. Originalvorgang bleibt offen.";return};next.v5Edits=(next.v5Edits ?? []).filter{$0.id != job.id}
                if let pid=receipt.productID{captureEvidence(&next,draftID:job.draftID,serverID:job.operation.serverID,productID:pid,spoolID:id,rowIdentity:receipt.rowIdentity,host:job.origin)}
                if next.enrollmentDrafts?[job.origin]?.draftID==job.draftID{next.enrollmentDrafts?.removeValue(forKey:job.origin)}
                if persist(next){
                    guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return}
                    verifiedEnrollmentResult=VerifiedEnrollmentResult(origin:job.origin,serverID:job.operation.serverID,draftID:job.draftID,spoolID:id)
                    mobileStatus="Rolle und Herkunft exakt aufgenommen: "+(receipt.spoolReference ?? "#\(id)")+(onlineLabelEvidence.contains(where:{$0.spoolID==id}) ? " · Etikettwerte noch offen":"")
                }
            }else if receipt.operationID==job.id,receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                guard job.kindSupersession==nil else{mobileStatus="Widersprüchliche Antwort nach bestätigter Aufnahme. Nicht verwerfen oder neu anlegen.";return}
                var next=offline;var jobs=next.v5Edits ?? [];guard let index=jobs.firstIndex(where:{$0.id==job.id}) else{return}
                jobs[index].status = .conflict;jobs[index].message=receipt.reason ?? "Server hat Aufnahme abgelehnt."
                if receipt.exactDuplicateRejection(job.operation),jobs[index].matchedReceipt==nil {jobs[index].duplicateProductRejection=receipt}
                next.v5Edits=jobs;_ = persist(next);mobileStatus=jobs[index].message ?? "Aufnahme-Konflikt"
            }else{mobileStatus="Aufnahmeantwort ungeklärt; keine neue ID."}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    private func enrollmentCarrierKindSnapshot(id:Int,rowIdentity:String,serverID:String,host:String,g:UUID) async->CarrierKindSnapshot? {
        guard let ep=endpoint,generation==g,origin==host,verifiedServerID==serverID,foreground else{return nil}
        do{let result=try await LANClient(ep).carrierKind(spoolID:id)
            guard generation==g,origin==host,verifiedServerID==serverID,foreground,result.valid,
                  result.serverID==serverID,result.spoolID==id,result.rowIdentity==rowIdentity else{return nil}
            return result
        }catch{return nil}
    }
    func readCarrierKindCapability() async->CarrierKindCapability? {
        guard let sid=verifiedServerID,let ep=endpoint,foreground else{return nil}
        let g=generation
        do{let result=try await LANClient(ep).carrierKindCapability()
            guard generation==g,origin==ep.origin.absoluteString,result.serverID==sid,verifiedServerID==sid,foreground else{return nil};return result
        }catch{return nil}
    }
    func readCarrierKind(spoolID:Int) async->CarrierKindSnapshot? {
        guard freshPhysical,let sid=verifiedServerID,let ep=endpoint,stock.contains(where:{$0.id==spoolID}) else{return nil}
        let g=generation
        do{
            let api=LANClient(ep)
            let row=slots?.rows?.first(where:{$0.id==spoolID})
            let isProtected=row.map{$0.rfidProtected || $0.nativeBambuTagged==true}==true
            let result:CarrierKindSnapshot
            if isProtected,let original=try? await api.carrierKind(spoolID:spoolID,original:true){result=original}
            else{result=try await api.carrierKind(spoolID:spoolID)}
            guard generation==g,origin==ep.origin.absoluteString,result.serverID==sid,verifiedServerID==sid,foreground else{return nil};return result
        }catch{return nil}
    }
    var onlineCarrierKindEdits:[PendingCarrierKind]{(offline.carrierKindEdits ?? []).filter{$0.origin==origin}}
    func saveCarrierKind(_ state:CarrierKindSnapshot,kind:CarrierKind,confirmed:Bool,confirmedCompletePhysicalSpool:Bool=false) async {
        guard storageReady,freshPhysical,!busy,!dataMutationBusy,!mutationBusy,pending==nil,
              onlineCarrierKindEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,onlineBambuManualEdits.isEmpty,
              let sid=verifiedServerID,state.serverID==sid,
              (!state.isOriginalScope || (slots?.rows?.contains(where:{$0.id==state.spoolID && ($0.rfidProtected || $0.nativeBambuTagged==true)})==true &&
                  mobileRow(state.spoolID)?.rowIdentity==state.rowIdentity)),
              let op=CarrierKindOperation.make(state:state,kind:kind,confirmed:confirmed,confirmedCompletePhysicalSpool:confirmedCompletePhysicalSpool) else{mobileStatus="Trägertyp nicht eindeutig freigegeben.";return}
        let job=PendingCarrierKind(origin:origin,operation:op,status:.uncertain,message:nil)
        var next=offline;next.carrierKindEdits=(next.carrierKindEdits ?? [])+[job]
        guard persist(next) else{return};await submitCarrierKind(job)
    }
    func retryCarrierKind(_ job:PendingCarrierKind) async {
        guard job.status == .uncertain else{return};await submitCarrierKind(job)
    }
    func discardCarrierKindConflict(_ job:PendingCarrierKind) {
        guard !dataMutationBusy,job.origin==origin,job.operation.serverID==verifiedServerID,job.status == .conflict else{return}
        var next=offline;next.carrierKindEdits=(next.carrierKindEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    private func submitCarrierKind(_ shown:PendingCarrierKind) async {
        guard !busy,!Task.isCancelled,storageReady,let job=(offline.carrierKindEdits ?? []).first(where:{
            $0.id==shown.id && $0.origin==shown.origin && $0.operation==shown.operation && $0.status == .uncertain
        }) else{return}
        guard storageReady,foreground,!busy,!dataMutationBusy,!mutationBusy,pending==nil,
              onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,onlineBambuManualEdits.isEmpty,
              job.origin==origin,job.operation.serverID==verifiedServerID,let ep=endpoint,
              onlineCarrierKindEdits.contains(where:{$0.id==job.id && $0.status == .uncertain}) else{return}
        let g=generation;dataMutationBusy=true;defer{if generation==g{dataMutationBusy=false}}
        do {
            let receipt:CarrierKindReceipt
            if let stored=job.matchedReceipt {
                receipt=stored
                guard receipt.matches(job.operation) else{mobileStatus="Gespeicherter Beleg passt nicht. Serverstand prüfen, nichts erneut senden.";return}
            }else{
                receipt=try await LANClient(ep).editCarrierKind(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation) {
                    var updated=offline
                    guard let i=updated.carrierKindEdits?.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation && $0.status == .uncertain}) else{return}
                    updated.carrierKindEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return}
                }
            }
            guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return}
            if receipt.matches(job.operation){
                let result=try await LANClient(ep).carrierKind(spoolID:job.operation.spoolID,original:job.operation.isOriginalScope)
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,foreground else{return}
                if result.matches(serverID:job.operation.serverID,spoolID:job.operation.spoolID,rowIdentity:job.operation.rowIdentity,kind:job.operation.carrierKind,revision:job.operation.operationID){
                    var next=offline;next.carrierKindEdits=(next.carrierKindEdits ?? []).filter{$0.id != job.id}
                    if persist(next){mobileStatus="Trägertyp zentral bestätigt. Bestand und Zuordnung unverändert."}
                }else if result.supersedes(job.operation,receipt:receipt){
                    var next=offline
                    if let index=next.carrierKindEdits?.firstIndex(where:{$0.id==job.id}){
                        next.carrierKindEdits?[index].status = .conflict
                        next.carrierKindEdits?[index].message="Der Originalvorgang war gespeichert; danach wurde der Typ erneut bestätigt. Neuerer Serverwert bleibt bestehen."
                    }
                    if persist(next){mobileStatus="Neuere Typbestätigung auf demselben Server. Nichts erneut angewendet."}
                }else{mobileStatus="Trägertyp gespeichert, aber Readback nicht exakt. Originalvorgang bleibt offen."}
            }else if (receipt.status=="CONFLICT" || receipt.status=="INVALID"),(receipt.operationID==nil || receipt.operationID==job.id),(receipt.serverID==nil || receipt.serverID==job.operation.serverID){
                var next=offline;if let index=next.carrierKindEdits?.firstIndex(where:{$0.id==job.id}){next.carrierKindEdits?[index].status = .conflict;next.carrierKindEdits?[index].message=receipt.reason};_ = persist(next)
                mobileStatus="Trägertyp-Konflikt. Vorhandene Werte nicht überschrieben."
            }else{mobileStatus="Antwort offen. Nur denselben Originalvorgang erneut prüfen."}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    private func verifyPrintedLabelSN(_ raw:String?,id:Int,rowIdentity:String?,serverID:String,host:String,g:UUID) async->Bool {
        guard let raw else{return true}
        guard let identity=rowIdentity,let ep=endpoint,generation==g,origin==host,verifiedServerID==serverID,foreground else{return false}
        do{let result=try await LANClient(ep).printedLabelSN(spoolID:id)
            return generation==g && origin==host && verifiedServerID==serverID && foreground && result.matches(serverID:serverID,spoolID:id,rowIdentity:identity,raw:raw)
        }catch{return false}
    }
    private func v5Readback(_ receipt:V5Receipt,operation op:V5Operation,id:Int)->Bool {
        let base=op.base
        guard let spool=stock.first(where:{$0.id==id}),let f=spool.filament,f.id==receipt.productID,f.vendor?.id==receipt.vendorID,
              f.vendor?.name?.caseInsensitiveCompare(base.vendor) == .orderedSame,f.name?.caseInsensitiveCompare(base.name) == .orderedSame,
              f.material?.caseInsensitiveCompare(base.material) == .orderedSame,let d=f.diameter,let density=f.density,
              abs(d-base.diameter)<0.000001,abs(density-base.density)<0.000001 else{return false}
        guard let color=f.colors.first,f.colors.count==1,color.alpha==255,String(color.hex.prefix(6))==base.colorHex,
              f.articleNumber==base.articleNumber,spool.articleNumber==base.articleNumber,spool.extra?.decodedSerial==base.manufacturerSerial,
              spool.initialWeight==receipt.initialWeight,spool.remainingWeight==op.remainingGrams,let used=spool.usedWeight,abs(used-(base.confirmedLabelNetGrams-op.remainingGrams))<0.000001 else{return false}
        let expectedCondition=op.condition == .sealed ? "Neu":(op.remainingGrams==0 ? "Leer":"Angebrochen")
        guard f.extra?.decodedDensityProvenance==op.densityProvenance.rawValue,spool.extra?.decodedRemainingProvenance==op.remainingProvenance.rawValue,spool.extra?.decodedCondition==expectedCondition else{return false}
        let expectedForm=base.form == .spool ? "complete":"refill"
        return slots?.rows?.contains(where:{$0.id==id && $0.packageForm==expectedForm})==true && baseline?.inventory.rows.contains(where:{$0.spoolID==id && $0.rowIdentity==receipt.rowIdentity})==true
    }
    func resolvedDuplicateRejection(draft:EnrollmentDraft)->PendingV5? {
        let hits=(offline.resolvedV5Rejections ?? []).filter{$0.origin==origin && $0.draftID==draft.draftID && $0.exactDuplicateProductRejection && ExistingProductResolverQuery($0.operation)?.matches(draft)==true}
        return hits.count==1 ? hits[0]:nil
    }
    private func hasExactRejection(_ job:PendingV5,draft:EnrollmentDraft)->Bool {onlineV5Edits.contains(job) || resolvedDuplicateRejection(draft:draft)==job}
    // A resolver response identifies a product candidate only. It never authorizes registration or identifies a physical role.
    func readDuplicateProductCandidate(_ job:PendingV5,draft:EnrollmentDraft) async->ExistingProductResolverProof? {
        guard storageReady,foreground,!busy,!mutationBusy,!dataMutationBusy,job.origin==origin,hasExactRejection(job,draft:draft),job.exactDuplicateProductRejection,
              let ep=endpoint,let sid=verifiedServerID,sid==job.operation.serverID,let q=ExistingProductResolverQuery(job.operation),q.matches(draft),draft.draftID==job.draftID,draft.origin==origin else{return nil}
        let g=generation,epoch=lifecycle.epoch,host=origin,api=LANClient(ep)
        func current()->Bool {auxReadCurrent(g:g,epoch:epoch) && origin==host && verifiedServerID==sid && !busy && !mutationBusy && !dataMutationBusy && hasExactRejection(job,draft:draft)}
        do {
            let response=try await api.existingProductResolver(q)
            guard current(),response.proves(q),let candidate=response.candidate else{return nil}
            let cap=try await api.knownUsedEnrollmentCapability();guard current(),cap.serverID==sid,cap.valid else{return nil}
            let p=try await api.knownUsedEnrollmentProduct(candidate.productID)
            guard current(),response.matchesDetail(p,query:q) else{return nil}
            return ExistingProductResolverProof(origin:host,rejectedOperationID:job.id,draftID:draft.draftID,query:q,response:response,product:p)
        }catch{return nil}
    }
    func acknowledgeDuplicateProductCandidate(_ shown:ExistingProductResolverProof,job:PendingV5,draft:EnrollmentDraft) async->ExistingProductResolverProof? {
        let g=generation,epoch=lifecycle.epoch,host=origin
        guard shown.matches(job:job,draft:draft,serverID:verifiedServerID),let fresh=await readDuplicateProductCandidate(job,draft:draft),
              auxReadCurrent(g:g,epoch:epoch),origin==host,fresh.matches(job:job,draft:draft,serverID:verifiedServerID),fresh.product.productID==shown.product.productID,fresh.product.productRowIdentity==shown.product.productRowIdentity,
              !busy,!mutationBusy,!dataMutationBusy,hasExactRejection(job,draft:draft),savedEnrollmentDraft?.draftID==job.draftID else{return nil}
        if resolvedDuplicateRejection(draft:draft)==job{return fresh}
        // Explicit navigation only: retain exact rejected original request and receipt, remove it from active queue; no enrollment, archive or QR server call.
        var next=offline;var history=next.resolvedV5Rejections ?? []
        guard !history.contains(where:{$0.id==job.id}) else{return nil}
        history.append(job);next.resolvedV5Rejections=history;next.v5Edits=(next.v5Edits ?? []).filter{$0.id != job.id}
        guard persist(next) else{return nil};return fresh
    }
    func discardV5Conflict(_ job:PendingV5){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict,job.kindSupersession==nil,job.matchedReceipt==nil else{return}
        var next=offline;next.v5Edits=(next.v5Edits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    var onlineNewProductEdits:[PendingNewProduct] {(offline.newProductEdits ?? []).filter{$0.origin==origin}}
    private var newProductReady:Bool {
        storageReady && verifiedServerID != nil && !busy && !mutationBusy && !dataMutationBusy &&
        onlineEnrollmentJobsEmpty && onlineNewProductEdits.isEmpty && onlineV5Edits.isEmpty && onlineCarrierEdits.isEmpty && onlineRefillEdits.isEmpty && onlinePoolEdits.isEmpty && onlineProductEdits.isEmpty && pending==nil
    }
    private var onlineEnrollmentJobsEmpty:Bool {onlineEnrollments.isEmpty}
    func loadNewProductPreflight() async->NewProductPreflight? {
        guard newProductReady,let sid=verifiedServerID,let ep=endpoint else{return nil}
        let g=generation;let epoch=lifecycle.epoch
        do{let result=try await LANClient(ep).newProductPreflight();guard auxReadCurrent(g:g,epoch:epoch),result.serverID==sid else{return nil};return result}
        catch{guard auxReadCurrent(g:g,epoch:epoch),!InventoryReadLifecycle.isCancellation(error) else{return nil};mobileStatus="Neue Produktanlage auf diesem Server noch nicht freigegeben. Entwurf bleibt lokal.";return nil}
    }
    func saveNewProduct(preflight:NewProductPreflight,draft:EnrollmentDraft,productConfirmed:Bool,physicalConfirmed:Bool,physicalIntent:IntakePhysicalRoleIntent,createVendor:Bool) async {
        guard PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:physicalConfirmed),newProductReady,draft.origin==origin,verifiedServerID==preflight.serverID,
              let op=NewProductOperation.make(preflight:preflight,draft:draft,productConfirmed:productConfirmed,physicalConfirmed:physicalConfirmed,createVendor:createVendor) else{mobileStatus="Neue Produktdaten oder physische Rolle nicht vollständig bestätigt.";return}
        let job=PendingNewProduct(origin:origin,draftID:draft.draftID,operation:op,status:.uncertain,message:"Neue Produktaufnahme noch nicht bestätigt.")
        var next=offline;next.newProductEdits=(next.newProductEdits ?? [])+[job]
        var drafts=next.enrollmentDrafts ?? [:];drafts[origin]=draft;next.enrollmentDrafts=drafts
        guard persist(next) else{return};await submitNewProduct(job)
    }
    func retryNewProduct(_ job:PendingNewProduct) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain else{return};await submitNewProduct(job)
    }
    private func submitNewProduct(_ original:PendingNewProduct) async {
        guard let job=onlineNewProductEdits.first(where:{$0.id==original.id && $0.operation==original.operation && $0.status == .uncertain}) else{return}
        guard foreground,job.origin==origin,verifiedServerID==job.operation.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mobileStatus="Produktaufnahme bleibt offen: erst denselben Server bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do {
            let receipt:NewProductReceipt
            if let matched=job.matchedReceipt{
                guard matched.matches(job.operation) else{mobileStatus="Gespeicherter Aufnahmebeleg widerspricht dem Original. Kein erneuter Versand.";return}
                receipt=matched
            }else{
                receipt=try await LANClient(ep).enrollNewProduct(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation){
                    var received=offline
                    guard let index=received.newProductEdits?.firstIndex(where:{$0.id==job.id && $0.operation==job.operation && $0.status == .uncertain && $0.matchedReceipt==nil}) else{return}
                    received.newProductEdits?[index].matchedReceipt=receipt
                    guard persist(received) else{return}
                }
            }
            guard generation==g else{return}
            if receipt.matches(job.operation),let id=receipt.spoolID {
                await refresh(allowReplay:false)
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,lastSync != nil,newProductReadback(receipt,operation:job.operation,id:id) else{mobileStatus="Produktaufnahme bestätigt, Readback noch nicht exakt. Original-ID bleibt offen.";return}
                var next=offline;guard captureEnrollmentContinuation(&next,origin:job.origin,serverID:job.operation.serverID,rowIdentity:receipt.rowIdentity,operationID:job.id,draftID:job.draftID,spoolID:id) else{mobileStatus="Aufnahmebeleg lokal nicht eindeutig. Originalvorgang bleibt offen.";return};next.newProductEdits=(next.newProductEdits ?? []).filter{$0.id != job.id}
                if let pid=receipt.productID{captureEvidence(&next,draftID:job.draftID,serverID:job.operation.serverID,productID:pid,spoolID:id,rowIdentity:receipt.rowIdentity,host:job.origin)}
                if next.enrollmentDrafts?[job.origin]?.draftID==job.draftID{next.enrollmentDrafts?.removeValue(forKey:job.origin)}
                if persist(next){guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return};verifiedEnrollmentResult=VerifiedEnrollmentResult(origin:job.origin,serverID:job.operation.serverID,draftID:job.draftID,spoolID:id);mobileStatus="Neues Produkt und neue Rolle exakt aufgenommen: "+(receipt.spoolReference ?? "#\(id)")}
            }else if receipt.operationID==job.id,receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                var next=offline;var jobs=next.newProductEdits ?? []
                guard let idx=jobs.firstIndex(where:{$0.id==job.id}) else{return}
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hat Produktaufnahme abgelehnt.";next.newProductEdits=jobs;_ = persist(next);mobileStatus=jobs[idx].message ?? "Produktkonflikt"
            }else{mobileStatus="Produktantwort ungeklärt; keine neue ID."}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    private func newProductReadback(_ receipt:NewProductReceipt,operation op:NewProductOperation,id:Int)->Bool {
        guard let spool=stock.first(where:{$0.id==id}),let filament=spool.filament,
              filament.id==receipt.productID,filament.vendor?.id==receipt.vendorID,
              filament.vendor?.name?.caseInsensitiveCompare(op.vendor) == .orderedSame,
              filament.name?.caseInsensitiveCompare(op.name) == .orderedSame,filament.material?.caseInsensitiveCompare(op.material) == .orderedSame,
              let diameter=filament.diameter,let density=filament.density,abs(diameter-op.diameter)<0.000001,abs(density-op.density)<0.000001,
              let color=filament.colors.first,filament.colors.count==1,color.alpha==255,String(color.hex.prefix(6))==op.colorHex,
              filament.articleNumber==op.articleNumber,spool.articleNumber==op.articleNumber,spool.extra?.decodedSerial==op.manufacturerSerial,spool.usedWeight==0,spool.initialWeight==receipt.initialWeight,spool.remainingWeight==receipt.remainingWeight else{return false}
        let expectedForm=op.form == .spool ? "complete":"refill"
        return slots?.rows?.contains(where:{$0.id==id && $0.packageForm==expectedForm})==true && baseline?.inventory.rows.contains(where:{$0.spoolID==id && $0.rowIdentity==receipt.rowIdentity})==true
    }
    func discardNewProductConflict(_ job:PendingNewProduct){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return}
        var next=offline;next.newProductEdits=(next.newProductEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }
    func saveEnrollment(product:EnrollmentProduct,draft:EnrollmentDraft,confirmed:Bool,physicalIntent:IntakePhysicalRoleIntent,deferEvidence:Bool=false) async {
        let isUsed=draft.condition == .used
        let useV4=isUsed || (product.densityProvenance != nil && product.densityValue != nil)
        guard !useV4 || (KnownUsedEnrollmentCapability.densityValid(product.densityProvenance) && IntakeDraftPolicy.remainingValid(draft) && (!isUsed || draft.form == .spool)) else{mobileStatus="Gebrauchte Rolle: aktuelle Produktfreigabe und Restgewicht erforderlich. Entwurf bleibt erhalten.";return}

        guard PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:confirmed),storageReady,!busy,!mutationBusy,!dataMutationBusy,draft.origin==origin,verifiedServerID==product.serverID,
              onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlineProductEdits.isEmpty,onlineNewProductEdits.isEmpty,onlineV5Edits.isEmpty,
              !(offline.enrollmentEdits ?? []).contains(where:{$0.origin==origin && ($0.operation.productID==product.productID || $0.draftID==draft.draftID)}),
              let net=Double(draft.labelNet.replacingOccurrences(of:",",with:".")),let form=draft.form,
              let op=EnrollmentOperation.make(product:product,confirmed:confirmed,labelNet:net,form:form,article:draft.code.isEmpty ? nil:draft.code,serial:draft.serial.isEmpty ? nil:draft.serial,location:draft.location.isEmpty ? nil:draft.location,manufacturerLabelSN:PrintedManufacturerLabelSN.clean(draft.printedLabelSN),carrierKind:useV4 ? (draft.carrierKind ?? .unknown):draft.carrierKind,condition:useV4 ? draft.condition:nil,remainingGrams:useV4 ? IntakeDraftPolicy.number(draft.remainingText):nil,remainingProvenance:useV4 ? draft.remainingProvenance:nil,confirmedRemaining:useV4 ? draft.confirmedRemaining:nil) else{mobileStatus="Neue Rolle nicht eindeutig bestätigt. Produkt, Packungsart, Nettogewicht und bestehende Rollen prüfen.";return}
        if useV4 {
            guard let ep=endpoint,foreground else{return};let g=generation;let sid=op.serverID;let host=origin
            do{let cap=try await LANClient(ep).knownUsedEnrollmentCapability()
                guard generation==g,origin==host,verifiedServerID==sid,foreground,!busy,!mutationBusy,!dataMutationBusy,onlineEnrollments.isEmpty,onlineV5Edits.isEmpty,onlineNewProductEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlineProductEdits.isEmpty,cap.serverID==sid else{mobileStatus="Server oder Vorgang hat sich geändert. Entwurf bleibt erhalten.";return}
            }catch{mobileStatus="Gebrauchte Rollen sind auf diesem Server noch nicht freigegeben. Entwurf bleibt erhalten.";return}
        }else if op.carrierKind != nil {
            guard let ep=endpoint,foreground else{return};let g=generation;let sid=op.serverID;let host=origin
            do{let cap=try await LANClient(ep).carrierKindCapability()
                guard generation==g,origin==host,verifiedServerID==sid,foreground,!busy,!mutationBusy,!dataMutationBusy,onlineEnrollments.isEmpty,onlineV5Edits.isEmpty,onlineNewProductEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlineProductEdits.isEmpty,cap.serverID==sid else{mobileStatus="Server oder Vorgang hat sich geändert. Entwurf bleibt erhalten.";return}
            }catch{mobileStatus="Trägertyp auf diesem Server noch nicht speicherbar. Entwurf bleibt erhalten.";return}
        }else if op.manufacturerLabelSN != nil {
            guard let ep=endpoint,foreground else{return};let g=generation;let sid=op.serverID;let host=origin
            do{let cap=try await LANClient(ep).repeatableLabelSNCapability()
                guard generation==g,origin==host,verifiedServerID==sid,foreground,!busy,!mutationBusy,!dataMutationBusy,onlineEnrollments.isEmpty,onlineV5Edits.isEmpty,onlineNewProductEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlineProductEdits.isEmpty,cap.serverID==sid else{mobileStatus="Server oder Vorgang hat sich geaendert. Entwurf bleibt erhalten.";return}
            }catch{mobileStatus="Gedrucktes S/N auf diesem Server noch nicht speicherbar. Entwurf bleibt erhalten, keine Rolle angelegt.";return}
        }
        let job=PendingEnrollment(origin:origin,draftID:draft.draftID,operation:op,status:.uncertain,message:"Aufnahme noch nicht bestätigt.")
        var next=offline;next.enrollmentEdits=(next.enrollmentEdits ?? [])+[job];var drafts=next.enrollmentDrafts ?? [:];drafts[origin]=draft;next.enrollmentDrafts=drafts
        guard persist(next) else{return};await submitEnrollment(job,deferEvidence:deferEvidence)
    }
    func retryEnrollment(_ job:PendingEnrollment,deferEvidence:Bool=false) async {
        guard !busy,!mutationBusy,!dataMutationBusy,job.status == .uncertain,onlineEnrollments.contains(where:{$0.id==job.id && $0.status == .uncertain}) else{return}
        await submitEnrollment(job,deferEvidence:deferEvidence)
    }
    func acknowledgeEnrollmentKindSupersession(_ shown:PendingEnrollment,deferEvidence:Bool=false) async {
        guard !busy,!mutationBusy,!dataMutationBusy,let proof=shown.kindSupersession,
              let job=onlineEnrollments.first(where:{$0.id==shown.id && $0.status == .uncertain && $0.operation==shown.operation && $0.kindSupersession==proof}) else{return}
        await submitEnrollment(job,deferEvidence:deferEvidence,acknowledgedKind:proof)
    }
    private func submitEnrollment(_ originalJob:PendingEnrollment,deferEvidence:Bool=false,acknowledgedKind:EnrollmentKindSupersession?=nil) async {
        guard let job=onlineEnrollments.first(where:{$0.id==originalJob.id && $0.operation==originalJob.operation && $0.status == .uncertain}),
              foreground,job.origin==origin,verifiedServerID==job.operation.serverID,let ep=endpoint,!mutationBusy,!dataMutationBusy else{mobileStatus="Aufnahme bleibt offen. Erst denselben Server aktuell online bestätigen.";return}
        dataMutationBusy=true;let g=generation
        defer{dataMutationBusy=false}
        do{
            let receipt:EnrollmentReceipt
            if let matched=job.matchedReceipt{
                guard matched.matches(job.operation) else{mobileStatus="Gespeicherter Aufnahmebeleg widerspricht dem Original. Kein erneuter Versand.";return}
                receipt=matched
            }else{
                receipt=try await LANClient(ep).enroll(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation){
                    var received=offline
                    guard let index=received.enrollmentEdits?.firstIndex(where:{$0.id==job.id && $0.operation==job.operation && $0.status == .uncertain && $0.matchedReceipt==nil}) else{return}
                    received.enrollmentEdits?[index].matchedReceipt=receipt
                    guard persist(received) else{return}
                }
            }
            guard generation==g else{return}
            if receipt.matches(job.operation),let id=receipt.spoolID {
                await refresh(allowReplay:false)
                let expectedForm=job.operation.form == .spool ? "complete":"refill"
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,lastSync != nil,stock.contains(where:{$0.id==id && $0.filament?.id==job.operation.productID && $0.initialWeight==receipt.initialWeight && $0.remainingWeight==receipt.remainingWeight}),
                      slots?.rows?.contains(where:{$0.id==id && $0.packageForm==expectedForm})==true,
                      baseline?.inventory.rows.contains(where:{$0.spoolID==id && $0.rowIdentity==receipt.rowIdentity})==true else{mobileStatus="Neue Rolle serverseitig bestätigt, erneuter Bestandscheck noch uneindeutig; dieselbe ID bleibt offen.";return}
                if job.operation.condition != nil {
                    guard let native=stock.first(where:{$0.id==id}),let nominal=receipt.initialWeight,let rest=receipt.remainingWeight,
                          KnownUsedEnrollmentCapability.usedWeightMatches(nominal:nominal,remaining:rest,used:native.usedWeight),native.filament?.density==receipt.densityValue,native.extra?.decodedRemainingProvenance==job.operation.remainingProvenance?.rawValue,
                          native.extra?.decodedCondition==(job.operation.condition == .sealed ? "Neu":rest==0 ? "Leer":"Angebrochen") else{mobileStatus="Restgewicht oder Herkunft noch nicht exakt zurückgelesen. Originalvorgang bleibt offen.";return}
                }
                guard await verifyPrintedLabelSN(job.operation.manufacturerLabelSN,id:id,rowIdentity:receipt.rowIdentity,serverID:job.operation.serverID,host:job.origin,g:g) else{mobileStatus="Gedrucktes S/N noch nicht genau zurueckgelesen; derselbe Vorgang bleibt offen.";return}
                if let kind=job.operation.carrierKind{
                    guard let identity=receipt.rowIdentity,let state=await enrollmentCarrierKindSnapshot(id:id,rowIdentity:identity,serverID:job.operation.serverID,host:job.origin,g:g) else{
                        mobileStatus="Trägertyp noch nicht exakt zurückgelesen. Originalvorgang bleibt offen.";return
                    }
                    if state.matches(serverID:job.operation.serverID,spoolID:id,rowIdentity:identity,kind:kind,revision:job.operation.operationID){
                        guard job.kindSupersession==nil else{mobileStatus="Der Typbeleg widerspricht dem zuvor neueren Serverstand. Originalvorgang bleibt offen.";return}
                    }else{
                        guard let proof=EnrollmentKindSupersession.make(receipt:receipt,op:job.operation,current:state) else{
                            mobileStatus="Trägertyp noch nicht exakt zurückgelesen. Originalvorgang bleibt offen.";return
                        }
                        if acknowledgedKind != proof || job.kindSupersession != proof{
                            var next=offline
                            if let index=next.enrollmentEdits?.firstIndex(where:{$0.id==job.id}){
                                next.enrollmentEdits?[index].kindSupersession=proof
                                next.enrollmentEdits?[index].message="Rolle "+proof.spoolReference+" bereits gespeichert. Neuerer Typ: "+proof.currentKind.display+". Vorhandene Rolle ausdrücklich übernehmen."
                            }
                            guard persist(next) else{return}
                            mobileStatus="Vorhandene "+proof.spoolReference+"; neuerer Typ "+proof.currentKind.display+". Keine neue Rolle."
                            return
                        }
                    }
                }
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return}
                var next=offline;guard captureEnrollmentContinuation(&next,origin:job.origin,serverID:job.operation.serverID,rowIdentity:receipt.rowIdentity,operationID:job.id,draftID:job.draftID,spoolID:id) else{mobileStatus="Aufnahmebeleg lokal nicht eindeutig. Originalvorgang bleibt offen.";return};next.enrollmentEdits=(next.enrollmentEdits ?? []).filter{$0.id != job.id}
                captureEvidence(&next,draftID:job.draftID,serverID:job.operation.serverID,productID:job.operation.productID,spoolID:id,rowIdentity:receipt.rowIdentity,host:job.origin)
                if next.enrollmentDrafts?[job.origin]?.draftID==job.draftID{next.enrollmentDrafts?.removeValue(forKey:job.origin)}
                if persist(next){
                    guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID else{return}
                    verifiedEnrollmentResult=VerifiedEnrollmentResult(origin:job.origin,serverID:job.operation.serverID,draftID:job.draftID,spoolID:id)
                    mobileStatus="Neue physische Rolle aufgenommen: "+(receipt.spoolReference ?? "#\(id)")+(onlineLabelEvidence.contains(where:{$0.spoolID==id}) ? " · Etikettwerte noch offen":"")
                }
            }else if receipt.operationID==job.id,receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                guard job.kindSupersession==nil else{mobileStatus="Widersprüchliche Antwort nach bestätigter Aufnahme. Nicht verwerfen oder neu anlegen.";return}
                var next=offline;var jobs=next.enrollmentEdits ?? []
                guard let idx=jobs.firstIndex(where:{$0.id==job.id}) else{return}
                jobs[idx].status = .conflict;jobs[idx].message=receipt.reason ?? "Server hat Aufnahme abgelehnt."
                next.enrollmentEdits=jobs;_ = persist(next);mobileStatus=jobs[idx].message ?? "Aufnahme-Konflikt"
            }else{mobileStatus="Aufnahmeantwort uneindeutig – keine neue ID."}
        }catch{if generation==g{mobileStatus=WorkflowFailure.pending(error)}}
    }
    func discardEnrollmentConflict(_ job:PendingEnrollment){
        guard !dataMutationBusy,job.origin==origin,job.status == .conflict,job.kindSupersession==nil,job.matchedReceipt==nil else{return}
        var next=offline;next.enrollmentEdits=(next.enrollmentEdits ?? []).filter{$0.id != job.id};_ = persist(next)
    }

    @Published private(set) var mutationBusy=false
    @Published private(set) var pendingByOrigin:[String:PendingSlot] = {
        guard let data=UserDefaults.standard.data(forKey:"pendingCentralSlots"),
              let values=try? JSONDecoder().decode([String:PendingSlot].self,from:data) else{return [:]}
        return values
    }()
    @Published private(set) var mutationStatus=""
    var pending:PendingSlot? {pendingByOrigin[origin]}
    @Published private(set) var verifiedSlotID:String?
    private func persistPending(_ value:PendingSlot?,host:String)->Bool {
        let defaults=UserDefaults.standard
        var next=pendingByOrigin
        next[host]=value
        if let old=defaults.data(forKey:"pendingCentralSlots"),
           (try? JSONDecoder().decode([String:PendingSlot].self,from:old))==nil {
            mutationStatus="Lokale Zuordnungen unlesbar. Nichts senden. Gespeicherte Daten prüfen lassen."
            return false
        }
        guard let data=try? JSONEncoder().encode(next) else{mutationStatus="Zuordnung nicht gespeichert. Speicher prüfen.";return false}
        defaults.set(data,forKey:"pendingCentralSlots")
        guard defaults.data(forKey:"pendingCentralSlots")==data else{mutationStatus="Lokale Sicherung fehlgeschlagen. Speicher prüfen.";return false}
        pendingByOrigin=next
        return true
    }
    func openEditor(_ slot:Slot)->SlotEditorInput? {
        guard storageReady,let sid=verifiedServerID,PlacementPolicy.sameServerBinding(expected:sid,current:sid),!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,freshPhysical,let st=slots,st.canSave,
              let token=st.snapshotToken,slot.printerID==1,slot.protected==false else{return nil}
        guard slot.spoolID==nil || slot.status=="LOCAL_CONFIRMED" else{return nil}
        return SlotEditorInput(slot:slot,origin:origin,serverID:sid,revision:st.revision,snapshotToken:token)
    }
    func saveSlot(input:SlotEditorInput,spoolID:Int,confirmed:Bool) async -> String? {
        guard !legacyAliasBlocked(spoolID),confirmed,storageReady,let sid=verifiedServerID,PlacementPolicy.sameServerBinding(expected:input.serverID,current:sid),(input.preferredSpoolID==nil || input.preferredSpoolID==spoolID),!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,input.origin==origin,freshPhysical,
              let state=slots,state.revision==input.revision,state.snapshotToken==input.snapshotToken,
              let row=state.rows?.first(where:{$0.id==spoolID}),
              let op=SlotOperation.make(state:state,reference:row.reference,spoolID:spoolID,slot:input.slot.slot,action:input.slot.spoolID==nil ? .assign:.release) else{
            mutationStatus="Zuordnung nicht mehr eindeutig. Aktualisieren und erneut prüfen.";return nil
        }
        let job=PendingSlot(origin:origin,serverID:sid,spoolID:spoolID,operation:op)
        guard persistPending(job,host:origin) else{return nil}
        verifiedSlotID=nil
        await submitPending(job)
        return job.operation.operationID
    }
    func retryPending(expectedID:String) async {
        guard pending?.operation.operationID==expectedID else{return}
        guard !busy,!mutationBusy,!dataMutationBusy,storageReady,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,freshPhysical,let job=pending,job.origin==origin else{return}
        guard PlacementPolicy.sameServerBinding(expected:job.serverID,current:verifiedServerID) else{mutationStatus="Offener alter Vorgang ohne eindeutige Serverbindung. Keine Wiederholung; Bestand nur lesend prüfen.";return}
        await submitPending(job)
    }
    private func submitPending(_ job:PendingSlot) async {
        guard !legacyAliasBlocked(job.spoolID),storageReady,foreground,!mutationBusy,!dataMutationBusy,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,job.origin==origin,PlacementPolicy.sameServerBinding(expected:job.serverID,current:verifiedServerID),let ep=endpoint,ep.origin.absoluteString==job.origin else{return}
        guard !Task.isCancelled,pending?.operation==job.operation,pending?.spoolID==job.spoolID else{return}
        let g=generation
        mutationBusy=true
        defer{if generation==g{mutationBusy=false}}
        var saved=job
        if saved.matchedReceipt==nil {
            mutationStatus="Zentrale Zuordnung wird gespeichert …"
            do {
                let receipt=try await LANClient(ep).saveCentral(job.operation)
                guard generation==g,origin==job.origin,pending?.operation==job.operation else{return}
                if receipt.status=="HOLD" {
                    mutationStatus="Server hat die Zuordnung angehalten. Platz und Rolle prüfen. Nur den offenen Vorgang wiederholen."
                    return
                }
                guard receipt.matches(job.operation,expectedSpool:job.spoolID) else{
                    mutationStatus="Beleg passt nicht zum Platz. Serverstand prüfen. Keine neue Zuordnung senden.";return
                }
                saved.matchedReceipt=receipt
                guard persistPending(saved,host:job.origin) else{return}
            }catch{if generation==g{mutationStatus=WorkflowFailure.pending(error)};return}
        }
        mutationStatus="Zuordnung wird im Bestand geprüft …"
        await refresh(allowReplay:false)
        if generation==g{closeSlotReadback(saved)}
    }
    private func closeSlotReadback(_ job:PendingSlot){
        guard origin==job.origin,pending?.operation==job.operation,
              let receipt=job.matchedReceipt,receipt.matches(job.operation,expectedSpool:job.spoolID),
              PlacementPolicy.sameServerBinding(expected:job.serverID,current:verifiedServerID),
              let state=slots,freshPhysical,state.revision >= (receipt.revision ?? Int.max),
              job.operation.readback(state,expectedSpool:job.spoolID)
        else{mutationStatus="Beleg liegt vor. Platz noch nicht bestätigt. Serverstand aktualisieren.";return}
        guard persistPending(nil,host:job.origin) else{return}
        verifiedSlotID=job.operation.operationID
        mutationStatus="Zentral gespeichert und geprüft. "+state.writerDisplay.text+" · Druckerlaufzeit ungeprüft · Verbrauch AUS."
    }

    func confirmReview(_ row:InventoryReviewRow,confirmed:Bool) async {
        guard storageReady,reviewFresh,!busy,!mutationBusy,!dataMutationBusy,onlineReviewEdits.isEmpty,let state=reviewState,let op=ReviewOperation.make(state:state,row:row,confirmed:confirmed),stock.contains(where:{$0.id==row.id && $0.archived != true}) else{reviewStatus="Nicht eindeutig. Serverstand prüfen; keine neue Rolle anlegen.";return}
        let job=PendingReview(origin:origin,operation:op,status:.uncertain,message:nil)
        var next=offline;next.reviewEdits=(next.reviewEdits ?? [])+[job];guard persist(next) else{return}
        await submitReview(job)
    }
    func retryReview(_ job:PendingReview) async {guard job.status == .uncertain else{return};await submitReview(job)}
    func discardReview(_ job:PendingReview){guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return};var next=offline;next.reviewEdits=(next.reviewEdits ?? []).filter{$0.id != job.id};_ = persist(next)}
    private func submitReview(_ shown:PendingReview) async {
        guard !busy,!Task.isCancelled,storageReady,let job=(offline.reviewEdits ?? []).first(where:{
            $0.id==shown.id && $0.origin==shown.origin && $0.operation==shown.operation && $0.status == .uncertain
        }) else{return}
        guard foreground,storageReady,job.origin==origin,job.operation.serverID==verifiedServerID,!busy,!dataMutationBusy,!mutationBusy,let ep=endpoint else{reviewStatus="Denselben Server online bestätigen; Vorgang bleibt gespeichert.";return}
        dataMutationBusy=true;let g=generation;defer{dataMutationBusy=false}
        do {
            let receipt:ReviewReceipt
            if let stored=job.matchedReceipt {
                receipt=stored
                guard receipt.matches(job.operation) else{reviewStatus="Gespeicherter Beleg passt nicht. Serverstand prüfen, nichts erneut senden.";return}
            }else{
                receipt=try await LANClient(ep).confirmInventoryReview(job.operation)
                guard generation==g,origin==job.origin else{return}
                if receipt.matches(job.operation) {
                    var updated=offline
                    guard let i=updated.reviewEdits?.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation && $0.status == .uncertain}) else{return}
                    updated.reviewEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return}
                }
            }
            guard generation==g,job.origin==origin,job.operation.serverID==verifiedServerID else{return}
            if receipt.status=="CONFLICT" || receipt.status=="INVALID" {
                var next=offline;var jobs=next.reviewEdits ?? [];guard let index=jobs.firstIndex(where:{$0.id==job.id}) else{return}
                jobs[index].status = .conflict;jobs[index].message=receipt.reason;next.reviewEdits=jobs;_ = persist(next);reviewStatus="Serverkonflikt. Rolle erneut prüfen.";return
            }
            if receipt.matches(job.operation) {
                let projectionStarted=Date()
                let state=try await LANClient(ep).inventoryReview()
                guard generation==g,origin==job.origin,verifiedServerID==job.operation.serverID,state.serverID==job.operation.serverID else{return}
                reviewState=state;reviewFetched=projectionStarted
                guard receipt.readback(state,operation:job.operation) else{reviewStatus="Antwort offen – ursprünglichen Vorgang erneut prüfen.";return}
                var next=offline;next.reviewEdits=(next.reviewEdits ?? []).filter{$0.id != job.id};if persist(next){reviewStatus="Bestehende Rolle bestätigt. Kein neuer Bestand angelegt."}
            }else{reviewStatus="Server hält den Vorgang. Gleiche Vorgangs-ID bleibt gespeichert."}
        }catch{if generation==g{reviewStatus=WorkflowFailure.pending(error)}}
    }


    func bambuTargets(_ id:Int)->[BambuManualSlot]{
        guard bambuManualFresh,!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,let manual=bambuManual,let central=slots,!queuedEdits.contains(where:{$0.operation.spoolID==id}) else{return []}
        return BambuManualPolicy.targets(state:manual,central:central,spoolID:id)
    }
    func canReleaseBambuManual(_ id:Int,slot:String)->Bool {
        guard bambuManualFresh,!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,let manual=bambuManual,let central=slots else{return false}
        return BambuManualPolicy.canRelease(state:manual,central:central,spoolID:id,slot:slot)
    }
    func canReplaceBambuOriginal(_ id:Int,slot:String,originalID:Int)->Bool {
        guard bambuManualFresh,!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,let manual=bambuManual,let central=slots,stock.contains(where:{$0.id==originalID && $0.archived != true}) else{return false}
        return BambuManualPolicy.canReplaceOriginal(state:manual,central:central,spoolID:id,slot:slot,originalID:originalID)
    }
    func saveBambuPlacement(spoolID:Int,slot:String,action:BambuManualAction,revision:Int,token:String,confirmed:Bool,slotClearConfirmed:Bool=false,historicalConfirmed:Bool=false,replacementOriginalID:Int?=nil,replacementConfirmed:Bool=false) async -> BambuPlacementSaveResult {
        guard !legacyAliasBlocked(spoolID),confirmed,storageReady,bambuManualFresh,!busy,!mutationBusy,!dataMutationBusy,pending==nil,onlineBambuManualEdits.isEmpty,onlineCarrierEdits.isEmpty,onlineRefillEdits.isEmpty,onlinePoolEdits.isEmpty,let sid=verifiedServerID,let state=bambuManual,state.revision==revision,state.snapshotToken==token,let central=slots,!queuedEdits.contains(where:{$0.operation.spoolID==spoolID}),stock.contains(where:{$0.id==spoolID && $0.archived != true}),let op=BambuManualOperation.make(state:state,central:central,spoolID:spoolID,slot:slot,action:action,confirmed:true,slotClearConfirmed:slotClearConfirmed,historicalConfirmed:historicalConfirmed,replacementOriginalID:replacementOriginalID,replacementConfirmed:replacementConfirmed) else{bambuManualStatus="Zuordnung nicht mehr eindeutig. Serverstand neu prüfen; keine Änderung gesendet.";return .rejected}
        let job=PendingBambuManual(origin:origin,serverID:sid,spoolID:spoolID,operation:op,status:.uncertain,message:nil)
        var next=offline;next.bambuManualEdits=(next.bambuManualEdits ?? [])+[job];guard persist(next) else{return .rejected}
        return await submitBambuManual(job)
    }
    @discardableResult func retryBambuManual(_ job:PendingBambuManual) async -> BambuPlacementSaveResult {guard job.status == .uncertain else{return .rejected};return await submitBambuManual(job)}
    func discardBambuManualConflict(_ job:PendingBambuManual){guard !dataMutationBusy,job.origin==origin,job.status == .conflict else{return};var next=offline;next.bambuManualEdits=(next.bambuManualEdits ?? []).filter{$0.id != job.id};_ = persist(next)}
    private func submitBambuManual(_ shown:PendingBambuManual) async -> BambuPlacementSaveResult {
        guard !busy,!Task.isCancelled,storageReady,let job=(offline.bambuManualEdits ?? []).first(where:{
            $0.id==shown.id && $0.origin==shown.origin && $0.operation==shown.operation && $0.status == .uncertain && $0.serverID==shown.serverID && $0.spoolID==shown.spoolID
        }) else{return .pending}
        guard !legacyAliasBlocked(job.spoolID),foreground,storageReady,job.origin==origin,job.serverID==verifiedServerID,bambuManualFresh,(job.operation.routeVersion==1 || bambuManual?.isV2==true),!busy,!mutationBusy,!dataMutationBusy,let ep=endpoint else{bambuManualStatus="Denselben Server online bestätigen; Vorgang bleibt gespeichert.";return .pending}
        dataMutationBusy=true;let g=generation;defer{dataMutationBusy=false}
        do {
            let receipt:BambuManualReceipt
            if let stored=job.matchedReceipt {
                receipt=stored
                guard receipt.matches(job.operation,spool:job.spoolID) else{bambuManualStatus="Gespeicherter Beleg passt nicht. Serverstand prüfen, nichts erneut senden.";return .pending}
            }else{
                receipt=try await LANClient(ep).saveBambuManual(job.operation)
                guard generation==g,origin==job.origin else{return .pending}
                if receipt.matches(job.operation,spool:job.spoolID) {
                    var updated=offline
                    guard let i=updated.bambuManualEdits?.firstIndex(where:{$0.id==job.id && $0.origin==job.origin && $0.operation==job.operation && $0.status == .uncertain}) else{return .pending}
                    updated.bambuManualEdits?[i].matchedReceipt=receipt
                    guard persist(updated) else{return .pending}
                }
            }
            guard generation==g,origin==job.origin,verifiedServerID==job.serverID else{return .pending}
            if receipt.status=="HOLD",receipt.operationID==nil || receipt.operationID==job.id{
                var next=offline;var jobs=next.bambuManualEdits ?? [];guard let index=jobs.firstIndex(where:{$0.id==job.id}) else{return .pending}
                jobs[index].status = .conflict;jobs[index].message=receipt.reason;next.bambuManualEdits=jobs;_ = persist(next);bambuManualStatus="Server hält den Vorgang. Keine neue Zuordnung bestätigt.";await refresh(allowReplay:false);return .rejected
            }
            guard receipt.matches(job.operation,spool:job.spoolID) else{bambuManualStatus="Antwort offen; denselben Vorgang online prüfen.";return .pending}
            await refresh(allowReplay:false)
            guard generation==g,origin==job.origin,verifiedServerID==job.serverID,bambuManualFresh,let state=bambuManual,let central=slots,receipt.readback(state,central:central,operation:job.operation,spool:job.spoolID) else{bambuManualStatus="Antwort nicht exakt rückgelesen; ursprünglicher Vorgang bleibt offen.";return .pending}
            var next=offline;next.bambuManualEdits=(next.bambuManualEdits ?? []).filter{$0.id != job.id};if persist(next){bambuManualStatus=job.operation.replacementOriginalSpoolID != nil ? "Manuelle Rolle freigegeben; tatsächliches Original erneut erkannt und rückgelesen.":job.operation.action == .assign ? "Manuelle Zuordnung zentral gespeichert und geprüft.":"Manuelle Zuordnung zentral freigegeben und geprüft.";return .confirmed}
        }catch{if generation==g{bambuManualStatus=WorkflowFailure.pending(error)}}
        return .pending
    }

    var endpoint: ServerEndpoint? { ServerEndpoint(origin) }
    func select(_ server: String) {
        guard !mutationBusy,!dataMutationBusy,servers.contains(server), ServerEndpoint(server) != nil else { return }
        mutationStatus=""
        usageEstimate=nil;verifiedEnrollmentResult=nil;reviewState=nil;reviewFetched=nil;reviewStatus="";bambuManual=nil;bambuManualFetched=nil;bambuManualServerID=nil;bambuManualProjectionChecked=false;bambuManualStatus="";generation = UUID();activeReadID=nil;deferredRead=false; origin = server; UserDefaults.standard.set(server, forKey:"server")
        visualDisplayColors=[:];visualInventoryCursor=0;visualInventoryReadID=nil;visualReadFence.reset()
        scan=nil;raw="";suggestions=[];busy=false;mobileStatus="";visualColorStatus="";inventoryReadFailure=nil;status="Server gewechselt";restoreVisibleCache()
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
        guard !mutationBusy,!dataMutationBusy,!(offline.visualColorEdits ?? []).contains(where:{$0.origin==v}),!(offline.aliasOperations ?? []).contains(where:{$0.origin==v}),!(offline.aliasPlacementPending ?? []).contains(where:{$0.operation.pin.origin==v}),pendingByOrigin[v]==nil,offline.queued(origin:v).isEmpty,!(offline.productEdits ?? []).contains(where:{$0.origin==v}),!(offline.carrierEdits ?? []).contains(where:{$0.origin==v}),!(offline.refillEdits ?? []).contains(where:{$0.origin==v}),!(offline.enrollmentEdits ?? []).contains(where:{$0.origin==v}),!(offline.poolEdits ?? []).contains(where:{$0.origin==v}),!(offline.newProductEdits ?? []).contains(where:{$0.origin==v}),!(offline.v5Edits ?? []).contains(where:{$0.origin==v}),!(offline.reviewEdits ?? []).contains(where:{$0.origin==v}),!(offline.carrierKindEdits ?? []).contains(where:{$0.origin==v}),!(offline.bambuManualEdits ?? []).contains(where:{$0.origin==v}) else{mutationStatus="Offenen Vorgang zuerst auflösen.";return}
        var next=offline;next.snapshots.removeValue(forKey:v);next.baselines.removeValue(forKey:v);next.enrollmentDrafts?.removeValue(forKey:v)
        guard persist(next) else{mutationStatus="Lokalen Servercache nicht sicher entfernbar.";return}
        servers.removeAll{$0 == v}; UserDefaults.standard.set(servers, forKey:"servers"); serverNames.removeValue(forKey:v); UserDefaults.standard.set(serverNames,forKey:"serverNames")
        if origin == v { if let first = servers.first { select(first) } else { usageEstimate=nil;verifiedEnrollmentResult=nil;generation = UUID();activeReadID=nil;deferredRead=false; origin = ""; reviewState=nil;reviewFetched=nil;bambuManual=nil;bambuManualFetched=nil;bambuManualServerID=nil;bambuManualProjectionChecked=false; UserDefaults.standard.set("",forKey:"server"); stock=[]; slots=nil; carriers=nil; scan=nil; raw=""; suggestions=[]; lastSync=nil; busy=false; cachedAt=nil;status="Kein Server eingerichtet" } }
    }
    func userRefresh() async {
        guard !busy,!mutationBusy,!dataMutationBusy else{status="Ein Vorgang läuft bereits. Danach erneut prüfen.";return}
        await refresh(allowReplay:false)
    }
    func refresh(allowReplay:Bool=false) async {
        guard lifecycle.canRead,!Task.isCancelled,!busy,(!dataMutationBusy || !allowReplay),let ep=endpoint else{return}
        let g=generation;let host=origin;let epoch=lifecycle.epoch;let readID=UUID()
        activeReadID=readID;busy=true;usageEstimate=nil;reviewFetched=nil;bambuManualFetched=nil;status="Daten werden gelesen …";lastSync=nil
        defer{finishRead(g:g,id:readID)}
        let api=LANClient(ep)
        let coreStarted=Date()
        var coreCandidate:(stock:[Spool],slots:SlotState,carriers:CarrierState)?
        var readOK=false
        var mobile:MobileInventory?
        do {
            async let spools=api.stock()
            async let slotState=api.slots()
            async let carrierState=api.carriers()
            let (newStock,newSlots,newCarriers)=try await (spools,slotState,carrierState)
            guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
            coreCandidate=(newStock.filter{$0.archived != true},newSlots,newCarriers);readOK=true

        } catch {
            guard generation==g,origin==host,activeReadID==readID else{return}
            if !readCurrent(g:g,host:host,epoch:epoch,id:readID) || InventoryReadLifecycle.isCancellation(error){
                if lifecycle.canRead{markStale()}
                return
            }
            restoreVisibleCache()
            inventoryReadFailure=WorkflowFailure.classify(error)
            status=WorkflowFailure.classify(error).explanation+(cachedAt == nil ? " Kein lokaler Bestand.":" Letzter gespeicherter Bestand.")
        }
        if readOK {
            let estimate=try? await api.usageEstimate()
            guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return};usageEstimate=estimate
            do {
                let mobileStarted=Date()
                let fresh=try await api.mobileState()
                guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
                guard let core=coreCandidate else{return}
                var next=offline
                next.holdChangedServer(origin:host,serverID:fresh.serverID)
                next.baselines[host]=CachedMobileBaseline(inventory:fresh,fetchedAt:mobileStarted)
                next.snapshots[host]=CachedInventory(stock:core.stock,slots:core.slots,carriers:core.carriers,fetchedAt:coreStarted,serverID:fresh.serverID)
                if persist(next){stock=core.stock;slots=core.slots;carriers=core.carriers;cachedAt=coreStarted;mobile=fresh;mobileStatus="Mobile Bearbeitung verbunden"}
                else{readOK=false;restoreVisibleCache();status="Lokaler Bestand konnte nicht sicher gespeichert werden."}

            } catch {
                guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
                if InventoryReadLifecycle.isCancellation(error){markStale();return}
                readOK=false;inventoryReadFailure=WorkflowFailure.classify(error);status=WorkflowFailure.classify(error).explanation;mobileStatus=status+" Vorgemerkte Änderungen bleiben erhalten."
            }
        }
        guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
        if readOK,let mobile=mobile {
            let projectionStarted=Date()
            async let reviewResult:InventoryReviewState?=try? api.inventoryReview()
            async let manualResult:BambuManualState?=try? api.bambuManualState()
            let (review,manual)=await (reviewResult,manualResult)
            guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
            if let review=review,review.serverID==mobile.serverID{reviewState=review;reviewFetched=projectionStarted}
            else{reviewState=nil;reviewFetched=nil}
            bambuManualProjectionChecked=true
            if let manual=manual{bambuManual=manual;bambuManualFetched=projectionStarted;bambuManualServerID=mobile.serverID}
            else{bambuManual=nil;bambuManualFetched=nil;bambuManualServerID=nil}
            let aliasStarted=Date()
            let capability=try? await api.aliasReplacementCapability()
            guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
            if capability?.permits(expectedServerID:mobile.serverID)==true {
                let v=try? await api.aliasProjection()
                guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
                if let v=v,v.permits(mobile.serverID){aliasProjection=v;aliasFetched=aliasStarted;aliasOrigin=host;aliasCapability=capability}
                else{aliasProjection=nil;aliasFetched=nil;aliasOrigin=nil;aliasCapability=nil}
            }else{aliasProjection=nil;aliasFetched=nil;aliasOrigin=nil;aliasCapability=nil}
        }
        guard readCurrent(g:g,host:host,epoch:epoch,id:readID) else{return}
        if readOK,mobile != nil {inventoryReadFailure=nil;lastSync=coreStarted;pruneVisualDisplay();status=Date().timeIntervalSince(coreStarted)<=45 ? "Bestand synchronisiert":"Bestand gelesen, Frische abgelaufen - erneut prüfen"}
        finishRead(g:g,id:readID)
        if readOK,verifiedServerID != nil,lifecycle.accepts(epoch,cancelled:Task.isCancelled){
            Task{await refreshVisualInventory()}
            Task{await loadSpoolAppearance()}
        }
        // Reconcile legacy foil marks or durable matching receipts with this exact fresh read only.
        // Never replay a carrier POST from lifecycle/background, and do not interfere with in-flight verification.
        if readOK,!dataMutationBusy,!mutationBusy,lifecycle.accepts(epoch,cancelled:Task.isCancelled) {
            for job in queuedEdits where job.matchedReceipt != nil {closeMobileReadback(job)}
            if let slot=pending,slot.matchedReceipt != nil {closeSlotReadback(slot)}
            for job in onlineCarrierEdits where job.status == .uncertain && (job.matchedReceipt != nil || job.operation.action == .markPackaging) {
                _ = closeCarrierReadback(job,endpoint:ep,generation:g)
            }
            for job in onlinePoolEdits where job.status == .uncertain && job.matchedReceipt != nil{
                _ = closePoolReadback(job,endpoint:ep,generation:g)
            }
        }
        // A previously persisted matching enrollment receipt needs only GET readback, including restart.
        if readOK,!dataMutationBusy,!mutationBusy,verifiedServerID != nil,lifecycle.accepts(epoch,cancelled:Task.isCancelled) {
            if let job=onlineEnrollments.first(where:{$0.status == .uncertain && $0.matchedReceipt?.matches($0.operation)==true && $0.kindSupersession==nil}){await submitEnrollment(job,deferEvidence:true)}
            else if let job=onlineV5Edits.first(where:{$0.status == .uncertain && $0.matchedReceipt?.matches($0.operation)==true && $0.kindSupersession==nil}){await submitV5(job,deferEvidence:true)}
        }
        // A refresh never sends pending mutations. Only an explicitly selected operation may retry.

    }

    func accept(_ s:String) {
        raw=s; scan=endpoint?.classify(s)
    }
    func catalog(_ facts:LabelFacts) async {
        guard lifecycle.canRead,!Task.isCancelled,let ep=endpoint else{return}
        let g=generation;let epoch=lifecycle.epoch;let id=UUID();catalogReadID=id
        suggestions=[]
        do {
            let result=try await LANClient(ep).catalog(facts)
            guard auxReadCurrent(g:g,epoch:epoch),catalogReadID==id else{return}
            suggestions=result
            status=result.isEmpty ? "Kein exakter Katalogtreffer" : "\(result.count) Katalogvorschläge – bitte prüfen"
        } catch {
            guard auxReadCurrent(g:g,epoch:epoch),catalogReadID==id,!InventoryReadLifecycle.isCancellation(error) else{return}
            status="Katalog derzeit nicht erreichbar: "+WorkflowFailure.classify(error).explanation
        }
    }
    func canWriteNFC(_ url:URL)->Bool {carriers?.carriers.contains(where:{ownNFC($0)==url}) == true}
    func guidedActiveNFCIdentity(_ url:URL)->GuidedActiveNFCIdentity? {
        guard freshPhysical,let sid=verifiedServerID,let holders=carriers?.carriers.filter({ownNFC($0)==url}),holders.count==1,let c=holders.first,c.active,
              carriers?.carriers.filter({$0.currentFillID==c.currentFillID}).count==1,let row=mobileRow(c.currentFillID),row.valid,
              let physical=slots?.rows?.first(where:{$0.id==c.currentFillID}),!physical.archived,!physical.rfidProtected,physical.nativeBambuTagged != true else{return nil}
        return GuidedActiveNFCIdentity(origin:origin,serverID:sid,rowIdentity:row.rowIdentity,carrierID:c.id,spoolID:c.currentFillID,epoch:c.epoch,url:url)
    }
    func nfcRequiresRefresh(){mutationStatus="NFC-Schreibschutz: Träger zuerst aktuell online bestätigen."}
    func existingLabelForReprint(spoolID:Int)->ExactExistingLabelReprint? {
        guard freshPhysical,!busy,!mutationBusy,!dataMutationBusy,let sid=verifiedServerID,let ep=endpoint,let state=carriers else{return nil}
        return ExactExistingLabelReprint.make(serverID:sid,spoolID:spoolID,endpoint:ep,stock:stock,state:state)
    }
    func ownNFC(_ c:Carrier) -> URL? {
        guard !legacyAliasBlocked(c.currentFillID),let ep=endpoint else{return nil}
        return CarrierNFCPolicy.verifiedURL(endpoint:ep,carrier:c,fresh:freshPhysical,busy:busy || mutationBusy || dataMutationBusy || !onlineCarrierEdits.isEmpty || !onlineRefillEdits.isEmpty)
    }
}

struct PendingSlot:Codable {
    var matchedReceipt:SlotReceipt?=nil
    let origin:String
    let serverID:String?
    let spoolID:Int
    let operation:SlotOperation
}
struct SlotEditorInput:Identifiable {
    let id=UUID()
    let slot:Slot
    let origin:String
    let serverID:String?
    let revision:Int
    let snapshotToken:String
    let preferredSpoolID:Int?
    init(slot:Slot,origin:String,serverID:String?,revision:Int,snapshotToken:String,preferredSpoolID:Int?=nil){self.slot=slot;self.origin=origin;self.serverID=serverID;self.revision=revision;self.snapshotToken=snapshotToken;self.preferredSpoolID=preferredSpoolID}
}

struct MainView: View {
    @StateObject private var model = Lager()
    @StateObject private var nfc = NFCController()
    @StateObject private var connectivity=ConnectivityObserver()
    @Environment(\.scenePhase) private var scenePhase
    @State private var mobileEditor:MobileEditorInput?
    @State private var stockDetail:StockDetailInput?
    @State private var labelChooser=false
    @State private var assignmentInput:AssignmentInput?
    @State private var showManualHome=false
    @State private var rollInfo=false
    @State private var inventoryReview=false
    @State private var cameraPoolProof:PoolClaimInput?
    @State private var batchLabels=false
    @State private var batchReplacement=false
    @State private var carrierSetup:CarrierSetupInput?
    @State private var packSetup:PackSetupInput?
    @State private var refillSetup:RefillSetupInput?
    @State private var refillRetry:PendingRefill?
    @State private var enrollmentRetry:PendingEnrollment?
    @State private var poolRetry:PendingPool?
    @State private var newProductRetry:PendingNewProduct?
    @State private var v5Retry:PendingV5?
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
    @State private var retrySlotID:String?
    @State private var retryingSlot=false
    @State private var confirmRetry=false
    @State private var selectedTab=4
    @Environment(\.dynamicTypeSize) private var dashboardTypeSize
    @AppStorage("filamentlager.appearance") private var appearance="system"
    @AppStorage("filamentlager.spoolShape") private var spoolShape="automatic"
    @AppStorage("filamentlager.spoolBodyMode") private var spoolBodyMode=SpoolBodyAppearance.realisticMode
    @AppStorage("filamentlager.spoolBodyColors") private var spoolBodyColors=""
    @State private var spoolBodyVendor=""
    @State private var newServer=""
    @State private var query=""
    @AppStorage("filamentlager.inventorySort") private var inventorySort="name"
    @AppStorage("filamentlager.inventoryGrouping") private var inventoryGrouping="material"
    @State private var menuStatusActive=false
    @State private var showBadgeInfo=false
    @State private var cameraConfigOnly=false
    @State private var manual=""
    @State private var pendingURL:URL?
    @State private var confirmWrite=false
    @State private var photo:PhotosPickerItem?
    @State private var facts=LabelFacts()
    @State private var labelText=""
    @State private var ocrStatus=""
    var body: some View {
        onlineRetryDialog.preferredColorScheme(appearance=="dark" ? .dark : appearance=="light" ? .light:nil).tint(Color(red:0.03,green:0.51,blue:0.49))
    }
    private var onlineRetryDialog:AnyView {
        AnyView(
        AnyView(dialogView).confirmationDialog("Originalen Online-Vorgang erneut prüfen?",isPresented:$confirmOnlineRetry,titleVisibility:.visible){
            Button("Gleichen Vorgang senden"){
                let prod=productRetry;let car=carrierRetry;let ref=refillRetry;let enroll=enrollmentRetry;let pool=poolRetry;let newProduct=newProductRetry;let v5=v5Retry;v5Retry=nil;newProductRetry=nil;poolRetry=nil;productRetry=nil;carrierRetry=nil;refillRetry=nil;enrollmentRetry=nil
                if let prod=prod{Task{await model.retryProduct(prod)}}
                if let car=car{Task{await model.retryCarrier(car)}}
                if let ref=ref{Task{await model.retryRefill(ref)}}
                if let enroll=enroll{Task{await model.retryEnrollment(enroll)}}
                if let pool=pool{Task{await model.retryPool(pool)}}
                if let newProduct=newProduct{Task{await model.retryNewProduct(newProduct)}}
                if let v5=v5{Task{await model.retryV5(v5)}}
            }
            Button("Abbrechen",role:.cancel){productRetry=nil;carrierRetry=nil;refillRetry=nil;enrollmentRetry=nil;poolRetry=nil;newProductRetry=nil;v5Retry=nil}
        }message:{Text("Nur bestätigen, wenn die ursprüngliche Produktänderung bzw. der physische Zustand weiterhin zutrifft. Exakt dieselbe Vorgangs-ID; kein neuer Vorgang.")}
        )
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            homeTab.tabItem { Label("Start",systemImage:"house") }.tag(4)
            inventoryTab.tabItem { Label("Bestand", systemImage: "shippingbox") }.tag(0)
            scanTab.tabItem { Label("Scannen", systemImage: "barcode.viewfinder") }.tag(1)
            labelsTab.tabItem { Label("Etiketten", systemImage: "printer") }.tag(2)
            serverTab.tabItem { Label("Menü", systemImage: "ellipsis.circle") }.tag(3)
        }.alert("App-Status",isPresented:$showBadgeInfo){
            Button("Code kopieren"){UIPasteboard.general.string=statusDiagnostic.code}
            Button("Details"){selectedTab=3;menuStatusActive=true}
            Button("OK",role:.cancel){}
        }message:{Text(statusDiagnostic.message+"\nCode: "+statusDiagnostic.code)}
    }

    private var sheetView: AnyView {
        AnyView(
        AnyView(tabs)
            .sheet(isPresented: $camera, onDismiss: cameraDismissed) {
                CodeScanner { code in
                    capturePoolCameraProof(code)
                    handleScanned(code, deferPairing: true, configOnly: cameraConfigOnly)
                    camera = false
                }
            }
            .sheet(item: $pairingSheet) { profile in pairingView(profile) }
        )
    }
    private var editorSheetView:AnyView {
        AnyView(
        AnyView(sheetView)
            .sheet(item: $slotEditor) { input in NativeSlotEditor(model: model, input: input) }
            .sheet(item:$mobileEditor){input in NativeMobileEditor(model:model,nfc:nfc,input:input)}
            .sheet(item:$carrierSetup){input in NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:input))}
        )
    }

    private var refillSheetView:AnyView {
        AnyView(
        AnyView(editorSheetView)
            .sheet(item:$packSetup){input in NativePackSetup(model:model,input:input)}
            .sheet(item:$refillSetup){input in NativeRefillWorkflow(model:model,nfc:nfc,input:input)}
        )
    }
    private var enrollmentSheetView:AnyView {
        AnyView(
        AnyView(refillSheetView)
            .sheet(isPresented:$labelChooser){LabelInventoryChooser(model:model,nfc:nfc)}
            .sheet(isPresented:$batchLabels){NativeBatchLabels(model:model,replacementMode:batchReplacement)}
        )
    }
    private var assignmentSheetView:AnyView {
        AnyView(AnyView(enrollmentSheetView).sheet(item:$assignmentInput){input in NativeAssignmentWizard(model:model,nfc:nfc,input:input)})
    }
    private var rollInfoSheetView:AnyView {
        AnyView(AnyView(assignmentSheetView).sheet(isPresented:$rollInfo){NativeRollInfo(model:model,origin:model.origin)}.sheet(isPresented:$inventoryReview){NativeInventoryReview(model:model,origin:model.origin)})
    }
    private var stockDetailSheetView:AnyView {
        AnyView(AnyView(rollInfoSheetView).sheet(item:$stockDetail){value in NativeStockDetail(model:model,input:value)})
    }
    private var basicObservedView: AnyView {
        AnyView(
        AnyView(stockDetailSheetView)
            .task {
                if model.endpoint == nil { selectedTab = 3 }
                model.setForeground(scenePhase == .active)
                if let connected=connectivity.reachable{model.setNetworkReachable(connected)}
                await model.autoRefreshIfNeeded()
            }
            .onReceive(nfc.$result.compactMap { $0 }) { value in
                if carrierSetup == nil && refillSetup == nil && mobileEditor == nil && !labelChooser && assignmentInput==nil && !rollInfo && !inventoryReview && stockDetail==nil { selectedTab = 1; handleScanned(value) }
            }
            .onChange(of: photo, perform: photoChanged)
        )
    }

    private var observedView:AnyView {
        AnyView(
        AnyView(basicObservedView)
            .onChange(of:scenePhase){phase in
                // CoreNFC can temporarily present as inactive. Keep the bounded guarded writer's
                // last verified snapshot only during that session; true background always invalidates.
                if phase != .inactive || !nfc.hasGuardedWriteSession{model.setForeground(phase == .active)}
                if phase == .active {Task{await model.autoRefreshIfNeeded()}}
                else if phase == .background {nfc.cancel()}
            }
            .onChange(of:connectivity.reachable){connected in
                model.setNetworkReachable(connected)
                if connected == true && scenePhase == .active{Task{await model.autoRefreshIfNeeded()}}
                if connected == false{nfc.cancel()}
            }
            .onReceive(syncClock){_ in if scenePhase == .active{Task{await model.autoRefreshIfNeeded()}}}
        )
    }

    private var dialogView: AnyView {
        AnyView(
        AnyView(observedView)
            .confirmationDialog("Vorgemerkte Änderung verwerfen?",isPresented:$confirmDiscard,titleVisibility:.visible){
                Button("Änderung verwerfen",role:.destructive){if let job=discardJob{model.discardEdit(job)};discardJob=nil}
                Button("Abbrechen",role:.cancel){discardJob=nil}
            }message:{Text("Es wird keine neue Änderung an den Server geschickt. Bei einem Konflikt kannst du danach den aktuellen Stand erneut bearbeiten.")}
            .confirmationDialog("Denselben Vorgang erneut prüfen?", isPresented: $confirmRetry, titleVisibility: .visible) {
                Button(model.pending?.matchedReceipt == nil ? "Originalen Vorgang senden":"Bestätigung lesen") {
                    guard !retryingSlot,let id=retrySlotID else{return}
                    retryingSlot=true
                    Task { await model.retryPending(expectedID:id);retryingSlot=false }
                }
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
        )
    }

    private var filteredStock: [Spool] {
        let eligible=model.stock.filter { spool in
            if let review=model.reviewState,review.scopeActive,!review.confirmedIDs.contains(spool.id){return false}
            let searchText=[spool.hl,spool.title,spool.filament?.material ?? "",spool.filament?.vendor?.name ?? "",spool.location ?? ""].joined(separator:" ")
            return query.isEmpty || searchText.localizedCaseInsensitiveContains(query)
        }
        return InventoryPresentation.sorted(eligible,choice:inventorySort)
    }
    private func groupKey(_ spool:Spool)->String {
        InventoryPresentation.group(spool,choice:inventoryGrouping)
    }
    private struct StockGroup:Identifiable {
        let id:String
        let rows:[Spool]
    }
    private var stockGroups:[StockGroup] {
        let groups=Dictionary(grouping:filteredStock){groupKey($0)}
        return groups.keys.sorted{$0.localizedStandardCompare($1) == .orderedAscending}.map{StockGroup(id:$0,rows:groups[$0] ?? [])}
    }
    private var statusSymbol:(String,Color,String) {
        if model.endpoint==nil{return ("wifi.slash",.secondary,"Kein Server ausgewählt")}
        if !model.offlineError.isEmpty{return ("exclamationmark.circle.fill",.red,"Verbindungsfehler")}
        if model.busy{return ("arrow.triangle.2.circlepath",.secondary,"Synchronisierung läuft")}
        if model.locationAuthorityHold{return ("exclamationmark.triangle.fill",.orange,"Lagerfreigabe offen (503)")}
        if !model.freshPhysical{return ("wifi.exclamationmark",.orange,"Verbindung oder Bestandsstand prüfen")}
        if onlinePendingCount>0 || !model.queuedEdits.isEmpty{return ("clock.fill",.orange,"Verbunden – offene Vorgänge")}
        if model.pending != nil{return ("clock.fill",.orange,"Verbunden – offener Druckerplatzvorgang")}
        return ("checkmark.circle.fill",.green,"Bestand aktuell")
    }
    private var statusDiagnostic:(code:String,message:String) {
        if model.endpoint==nil{return ("NO_SERVER","Kein Server ausgewählt. Im Menü einen Server verbinden.")}
        if !model.offlineError.isEmpty{return ("LOCAL_STATE_ERROR","Ein Fehler bei lokalen Daten oder Synchronisierung ist offen. Details prüfen.")}
        if model.busy{return ("SYNC_RUNNING","Bestand wird gerade geprüft. Bitte kurz warten.")}
        if model.locationAuthorityHold{return ("INVENTORY_AUTHORITY_HOLD_503","Lagerfreigabe voruebergehend abgelehnt (HTTP 503). Keine neue Rolle anlegen; Originalvorgang bleibt offen.")}
        if !model.freshPhysical{return ("CONNECTION_STALE","Der Serverstand ist noch nicht bestätigt. Physische Zuordnungen bleiben gesperrt.")}
        if let job=model.onlineCarrierEdits.first {
            if job.status == .conflict{return ("CARRIER_CONFLICT","Server hat einen Trägervorgang abgelehnt. Im Detail den Originalvorgang prüfen.")}
            if job.operation.action == .markPackaging {
                let proof=model.carriers?.carriers.first(where:{$0.currentFillID==job.operation.fillID && $0.id==job.operation.carrierRef && $0.epoch==job.operation.epoch && $0.isPackagingFoil && $0.packagingFoil?.operationID==job.id})
                return ("CARRIER_READBACK_PENDING",job.matchedReceipt != nil || proof != nil ? "Verpackungsfolie gespeichert, Rückbestätigung noch offen. HC bleibt inaktiv." : "Verpackungsfolie noch nicht sicher bestätigt. Nur denselben Vorgang prüfen.")
            }
            return ("CARRIER_OPERATION_PENDING","Ein Trägervorgang ist offen. Nur den Originalvorgang prüfen; keine zweite ID erzeugen.")
        }
        if model.queuedEdits.contains(where:{$0.operation.changes.keys.contains("location")}){return ("INVENTORY_LOCATION_PENDING","Lagerort ist noch nicht abschließend bestätigt. Originalvorgang prüfen.")}
        if !model.onlineLabelEvidence.isEmpty{return ("LABEL_EVIDENCE_PENDING","Rolle gespeichert; Etikettwerte stehen noch aus. Details prüfen.")}
        if onlinePendingCount>0 || !model.queuedEdits.isEmpty || model.pending != nil{return ("OPERATION_PENDING","Server verbunden. Mindestens ein Vorgang ist offen. Details prüfen.")}
        return ("CONNECTED","Server verbunden und Bestand aktuell.")
    }
    private var statusButton:some View {
        Button{showBadgeInfo=true}label:{Image(systemName:statusSymbol.0).foregroundStyle(statusSymbol.1)}
            .accessibilityLabel(statusSymbol.2+" – Verbindungsdetails")
    }

    private var homeTab:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:8){
                    DashboardStatus(name:model.serverNames[model.origin] ?? "Filamentlager",fresh:model.freshPhysical && !model.locationAuthorityHold,checking:model.busy,authorityHold:model.locationAuthorityHold,count:model.freshPhysical ? model.stock.count:nil,needsReview:model.reviewFresh && model.reviewState?.scopeActive==true ? model.reviewNeedsIDs.count:nil)
                    Button{
                        nfc.cancel();assignmentInput=AssignmentInput(origin:model.origin,intent:.guided)
                    }label:{
                        HStack{Image(systemName:"sparkle.magnifyingglass").font(.title2);VStack(alignment:.leading,spacing:3){Text("Assistent starten").font(.title2.bold());Text("Rolle erkennen, passenden nächsten Schritt ausführen").font(.caption)};Spacer();Image(systemName:"chevron.right")}
                            .frame(maxWidth:.infinity,minHeight:50,alignment:.leading)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.endpoint==nil)
                    DisclosureGroup("Manuelle Aktionen",isExpanded:$showManualHome){
                    DashboardEqualRowLayout(singleColumn:dashboardTypeSize.isAccessibilitySize,spacing:8){
                    homeAction("Rolle erfassen",detail:"Zustand und Foto, dann Schritt für Schritt",icon:"plus.circle.fill"){
                        assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll)
                    }
                    homeAction("Rolle zuweisen / umsetzen",detail:"QR oder NFC lesen, dann Ort wählen",icon:"arrow.left.arrow.right.circle.fill"){
                        assignmentInput=AssignmentInput(origin:model.origin,intent:.placement)
                    }
                    homeAction("Etiketten drucken",detail:"A4-Bogen mit permanenten HC/RP-QRs",icon:"printer.fill"){batchReplacement=false;batchLabels=true}
                    homeAction("Bestand durchsuchen",detail:"Rollen, Farben und Restbestand",icon:"shippingbox"){selectedTab=0}
                    homeAction("Rollen-Info",detail:"NFC oder QR lesen · nur anzeigen",icon:"info.circle.fill"){nfc.cancel();rollInfo=true}
                    homeAction("Bestand prüfen",detail:"Vorhandene Rollen bestätigen",icon:"checklist"){inventoryReview=true}
                    }
                    }
                    if model.endpoint==nil{Text("Server im Menü verbinden.").font(.caption).foregroundStyle(.secondary)}
                }.padding(.horizontal,12).padding(.vertical,8)
            }.navigationTitle("Filamentlager").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.navigationBarTrailing){statusButton}}
        }
    }
    private func homeAction(_ title:String,detail:String,icon:String,action:@escaping()->Void)->some View {
        Button(action:action){
            VStack(alignment:.leading,spacing:5){
                HStack(alignment:.top,spacing:7){Image(systemName:icon).font(.headline.bold()).foregroundStyle(Color.accentColor).padding(6).background(Color.accentColor.opacity(0.12),in:RoundedRectangle(cornerRadius:8));Text(title).font(.headline).fixedSize(horizontal:false,vertical:true).padding(.top,4)}
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(10).frame(maxWidth:.infinity,minHeight:88,maxHeight:.infinity,alignment:.topLeading).background(Color.secondary.opacity(0.075),in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.primary.opacity(0.06))).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(model.endpoint==nil).accessibilityElement(children:.combine)
    }
    private var inventoryTab: some View {
        NavigationStack {
            List {
                if filteredStock.isEmpty {
                    Text(query.isEmpty ? "Keine bestätigten Rollen im Bestand." : "Keine passenden Rollen.").foregroundStyle(.secondary)
                } else if inventoryGrouping=="none" {
                    ForEach(filteredStock){spool in spoolRow(spool)}
                } else {
                    ForEach(stockGroups){group in
                        Section(group.id){ForEach(group.rows){spool in spoolRow(spool)}}
                    }
                }
            }
            .searchable(text:$query)
            .refreshable { await model.userRefresh() }
            .formKeyboard().navigationTitle("Bestand")
            .toolbar {
                ToolbarItem(placement:.navigationBarTrailing){
                    Menu {
                        Picker("Sortierung",selection:$inventorySort){Text("Name").tag("name");Text("Material").tag("material");Text("Hersteller").tag("manufacturer");Text("Restmenge").tag("remaining")}
                        Picker("Gruppierung",selection:$inventoryGrouping){Text("Keine").tag("none");Text("Material").tag("material");Text("Hersteller").tag("manufacturer")}
                    }label:{Label("Sortieren und gruppieren",systemImage:"arrow.up.arrow.down")}
                }
                ToolbarItem(placement:.navigationBarTrailing){statusButton}
            }
        }
    }
    private var statusView:some View {
        List {
            inventorySummary
            if !model.queuedEdits.isEmpty{pendingDataSection}
            if onlinePendingCount>0{pendingOnlineSection}
        }.navigationTitle("Verbindung & Vorgänge")
    }

    private var inventorySummary: some View {
        Section {
            Text(model.origin.isEmpty ? "Kein Server ausgewählt" : model.origin).font(.caption)
            Text(model.status)
            if model.freshPhysical && (onlinePendingCount>0 || !model.queuedEdits.isEmpty || model.pending != nil){
                Text("Verbunden. Das orange Uhrsymbol zeigt offene Vorgänge, keinen Verbindungsfehler.").font(.caption)
            }
            if let date = model.cachedAt { Text("Bestandsstand: "+date.formatted()).font(.caption) }
            if model.busy{Text("Verbindung wird geprüft …").font(.caption).foregroundStyle(.secondary)}
            else if !model.freshPhysical && model.cachedAt != nil {Text("Offline / noch nicht bestätigt – physische Zuordnungen gesperrt").font(.caption).foregroundStyle(.orange)}
            if !model.busy && !model.mobileStatus.isEmpty {Text(model.mobileStatus).font(.caption)}
            if !model.offlineError.isEmpty {Text(model.offlineError).font(.caption).foregroundStyle(.red)}
            Button("Bestand prüfen (\(model.reviewNeedsIDs.count))"){inventoryReview=true}.buttonStyle(.borderless)
            if model.reviewState?.scopeActive==true && !model.reviewFresh{Text("Prüfstatus zuletzt geladen, nicht aktuell.").font(.caption).foregroundStyle(.orange)}
            Text("Offene Datenänderungen: \(model.queuedEdits.count)").font(.caption)
            if onlinePendingCount>0{Text("Offene Online-Vorgänge: \(onlinePendingCount)").font(.caption)}
            if !model.onlineReviewEdits.isEmpty{Button("Offenen Prüfvorgang öffnen"){inventoryReview=true}.buttonStyle(.borderless)}
            Button("Jetzt synchronisieren") { Task { await model.userRefresh() } }
                .disabled(model.busy || model.mutationBusy || model.dataMutationBusy || model.endpoint == nil)
        }
    }

    private var pendingDataSection:some View {
        Section("Vorgemerkte Datenänderungen (\(model.queuedEdits.count))"){
            ForEach(model.queuedEdits){job in pendingEditRow(job)}
            Button("Bestand neu ablesen"){Task{await model.userRefresh()}}.disabled(model.busy || model.dataMutationBusy || model.mutationBusy)
        }
    }
    private func pendingEditRow(_ job:MobileQueuedEdit)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Spule #\(job.operation.spoolID)").font(.headline)
            Text(job.status == .conflict ? "Konflikt – nicht erneut automatisch senden" : job.status == .uncertain ? "Antwort ungeklärt – Original-ID bleibt erhalten" : "Vorgemerkt")
                .font(.caption).foregroundStyle(job.status == .conflict ? Color.orange:Color.secondary)
            if let message=job.message{Text(message).font(.caption)}
            if job.requiresNoCarrier==true,job.status != .conflict {
                Button("Denselben Regalvorgang prüfen"){Task{await model.refresh(allowReplay:false);await model.retryGuidedLocation(job)}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy || model.mutationBusy)
            }
            if job.requiresNoCarrier != true,job.status != .conflict{
                Button("Denselben Vorgang online prüfen"){Task{await model.userRefresh();await model.retryMobileEdit(job)}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy || model.mutationBusy)
            }
            ForEach(job.operation.changes.keys.sorted(),id:\.self){field in
                if let change=job.operation.changes[field]{
                    let oldValue: String = change.expected ?? "-"
                    let newValue: String = change.value ?? "-"
                    Text("\(field): \(oldValue) → \(newValue)").font(.caption)
                }
            }
            if job.status != .uncertain{
                Button("Änderung verwerfen",role:.destructive){discardJob=job;confirmDiscard=true}
                    .disabled(model.dataMutationBusy)
            }
        }
    }

    private var onlinePendingCount:Int {
        let dataCount:Int=model.onlineEnrollments.count+model.onlineProductEdits.count+model.onlineNewProductEdits.count+model.onlineV5Edits.count
        let carrierCount:Int=model.onlineRefillEdits.count+model.onlineCarrierEdits.count+model.onlinePoolEdits.count
        return dataCount+carrierCount+model.onlineReviewEdits.count+model.onlineBambuManualEdits.count+model.onlineLabelEvidence.count+model.onlineVisualColorEdits.count
    }
    private var pendingOnlineSection:some View {
        Section("Offene Online-Vorgänge · keine automatische Wiederholung"){
            ForEach(model.onlineV5Edits){job in pendingV5Row(job)}
            ForEach(model.onlineNewProductEdits){job in pendingNewProductRow(job)}
            ForEach(model.onlinePoolEdits){job in pendingPoolRow(job)}
            ForEach(model.onlineEnrollments){job in pendingEnrollmentRow(job)}
            ForEach(model.onlineLabelEvidence){job in
                VStack(alignment:.leading,spacing:4){
                    Text("Etikettwerte · Rolle #\(job.spoolID)").font(.headline)
                    Text(job.conflict ? "Etikettwerte widersprüchlich; Rolle bleibt gespeichert.":"Rolle bereits gespeichert. Etikettwerte stehen noch aus.").font(.caption)
                    if !job.conflict{Button("Etikettwerte prüfen"){Task{await model.retryLabelEvidence(job.id)}}.disabled(model.busy || model.mutationBusy || model.dataMutationBusy || model.verifiedServerID != job.serverID)}
                }
            }
            ForEach(model.onlineVisualColorEdits){job in
                VStack(alignment:.leading,spacing:4){
                    Text("Visuelle Farbe – Rolle #"+String(job.operation.spoolID)).font(.headline)
                    Text(job.status == .conflict ? "Farbvorgang abgelehnt." : "Originalbeleg noch offen; Serverfarbe in Rollendetails prüfen.").font(.caption)
                    Button("Rollendetails öffnen"){stockDetail=StockDetailInput(origin:model.origin,spoolID:job.operation.spoolID)}.buttonStyle(.borderless)
                }
            }
            ForEach(model.onlineProductEdits){job in pendingProductRow(job)}
            ForEach(model.onlineRefillEdits){job in pendingRefillRow(job)}
            ForEach(model.onlineCarrierEdits){job in pendingCarrierRow(job)}
        }
    }
    private func pendingV5Row(_ job:PendingV5)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Rollenaufnahme: "+job.operation.base.name).font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain,let proof=job.kindSupersession{
                Text(proof.spoolReference+" bereits gespeichert. Aktueller Typ: "+proof.currentKind.display).font(.caption)
                Button("Vorhandene Rolle und aktuellen Typ übernehmen"){Task{await model.acknowledgeV5KindSupersession(job)}}.buttonStyle(.borderless).disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy || model.busy)
            }else if job.status == .uncertain{Button("Originalvorgang prüfen"){v5Retry=job;confirmOnlineRetry=true}.buttonStyle(.borderless).disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen und neu prüfen",role:.destructive){model.discardV5Conflict(job)}.buttonStyle(.borderless)}
        }
    }
    private func pendingNewProductRow(_ job:PendingNewProduct)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Neue Produktaufnahme: "+job.operation.name).font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain{Button("Originalvorgang prüfen"){newProductRetry=job;confirmOnlineRetry=true}.buttonStyle(.borderless).disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen und neu prüfen",role:.destructive){model.discardNewProductConflict(job)}.buttonStyle(.borderless)}
        }
    }
    private func pendingPoolRow(_ job:PendingPool)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Etikettvorgang: \(job.operation.action.rawValue)").font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain{Button("Originalvorgang prüfen"){poolRetry=job;confirmOnlineRetry=true}.buttonStyle(.borderless).disabled(model.verifiedServerID != job.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen",role:.destructive){model.discardPoolConflict(job)}.buttonStyle(.borderless)}
        }
    }
    private func pendingProductRow(_ job:PendingProductEdit)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Produkt #\(job.operation.productID) · \(job.operation.expectedAffectedCount) Rollen").font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain{Button("Originalen Produktvorgang prüfen"){productRetry=job;confirmOnlineRetry=true}.disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen",role:.destructive){model.discardProductConflict(job)}.disabled(model.dataMutationBusy)}
        }
    }
    private func pendingRefillRow(_ job:PendingRefill)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Refill-Vorgang · \(job.operation.action.rawValue)").font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain{Button("Originalen Refill-Vorgang prüfen"){refillRetry=job;confirmOnlineRetry=true}.disabled(model.verifiedServerID != job.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen",role:.destructive){model.discardRefillConflict(job)}.disabled(model.dataMutationBusy)}
        }
    }
    private func pendingCarrierRow(_ job:PendingCarrierEdit)->some View {
        let actionName:String
        switch job.operation.action {
        case .issue:actionName="Ausgabe"
        case .markPackaging:actionName="Verpackungsfolie (inaktiv)"
        case .activate,.activatePackaged:actionName="Aktivierung"
        }
        return VStack(alignment:.leading,spacing:4){
            Text("HC-Träger Spule #\(job.operation.fillID) · \(actionName)").font(.headline)
            Text(job.matchedReceipt != nil ? "Serverantwort bestätigt, Bestandsprüfung offen.":(job.message ?? "Originalvorgang offen")).font(.caption).fixedSize(horizontal:false,vertical:true)
            if job.operation.action == .markPackaging,let c=model.carriers?.carriers.first(where:{$0.currentFillID==job.operation.fillID}),model.canOpenExistingCarrierAttachment(c){
                Button("Verpackungszustand erneut prüfen"){carrierSetup=model.existingCarrierAttachmentInput(c)}.buttonStyle(.borderless)
            }
            if job.status == .uncertain{Button("Originalen Trägervorgang prüfen"){carrierRetry=job;confirmOnlineRetry=true}.disabled(model.verifiedServerID != job.serverID || model.dataMutationBusy)}
            else{Button("Konflikt verwerfen",role:.destructive){model.discardCarrierConflict(job)}.disabled(model.dataMutationBusy)}
        }
    }

    private func pendingEnrollmentRow(_ job:PendingEnrollment)->some View {
        VStack(alignment:.leading,spacing:4){
            Text("Neue Rolle · Produkt #\(job.operation.productID)").font(.headline)
            Text(job.message ?? "Originalvorgang offen").font(.caption)
            if job.status == .uncertain,let proof=job.kindSupersession {
                Text(proof.spoolReference+" bereits gespeichert. Aktueller Typ: "+proof.currentKind.display).font(.caption)
                Button("Vorhandene Rolle und aktuellen Typ übernehmen"){Task{await model.acknowledgeEnrollmentKindSupersession(job)}}.buttonStyle(.borderless).disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy || model.busy)
            }else if job.status == .uncertain {
                Button("Originale Aufnahme prüfen"){enrollmentRetry=job;confirmOnlineRetry=true}
                    .disabled(model.verifiedServerID != job.operation.serverID || model.dataMutationBusy)
            }else{
                Button("Konflikt verwerfen",role:.destructive){model.discardEnrollmentConflict(job)}.disabled(model.dataMutationBusy)
            }
        }
    }
    private var scanTab: some View {
        NavigationStack {
            List {
                Section {
                    Button{cameraConfigOnly=false;pairingError="";camera=true}label:{Label("QR / Barcode scannen",systemImage:"barcode.viewfinder").font(.headline)}.padding(.vertical,8)
                    Button{pairingError="";nfc.read()}label:{Label("NFC-Tag lesen",systemImage:"wave.3.right").font(.headline)}.padding(.vertical,8).disabled(!NFCController.available)
                }
                if let scan=model.scan {
                    Section("Scanergebnis"){result(scan)}
                }
                if !nfc.status.isEmpty{Text(nfc.status).font(.caption).foregroundStyle(.secondary)}
                pairingErrorView
            }.navigationTitle("Scannen").toolbar{ToolbarItem(placement:.navigationBarTrailing){statusButton}}
        }
    }
    private var advancedCaptureView:some View {
        List {
            scannerSection
            enrollmentSection
            photoSection
            if let scan=model.scan{Section("Scanergebnis"){result(scan)}}
        }.formKeyboard().navigationTitle("Weitere Erfassung")
    }

    private var enrollmentSection:some View {
        Section("Neue Rolle / Refill aufnehmen"){
            Button("Neue physische Rolle erfassen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll)}.disabled(model.endpoint==nil)
            if let draft=model.savedEnrollmentDraft {
                Button("Lokalen Entwurf fortsetzen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll,intake:IntakeWizardInput(origin:model.origin,draft:draft))}
                Button("Entwurf löschen",role:.destructive){model.dropEnrollmentDraft(draft)}
            }
        }
    }
    private var scannerSection: some View {
        Section("Lesen") {
            Button("Rolle zuweisen / umsetzen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.placement)}.buttonStyle(.borderless).disabled(model.endpoint==nil)
            Button("NFC & Etikett erstellen"){labelChooser=true}.buttonStyle(.borderless).disabled(model.endpoint==nil)
            Button("NFC-Tag lesen") { nfc.read() }.disabled(!NFCController.available)
            Button("Barcode / QR scannen") { cameraConfigOnly=false;camera = true }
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
            Text("Bekannte und neue Produkte mit bestätigten Daten nativ aufnehmen. Offline oder ohne Serverfreigabe bleibt ein Entwurf.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var ocrFields: some View {
        TextEditor(text: $labelText).frame(minHeight: 120)
        Button("Text erneut auswerten") {
            facts = LabelFacts.parse(labelText)
            model.suggestions = []
        }
        factFields
        Button("Neue Rolle mit Etikett erfassen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll,intake:IntakeWizardInput(origin:model.origin,draft:model.makeEnrollmentDraft(facts:facts),photoAlreadyCaptured:true))}.disabled(model.endpoint==nil)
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

    private var labelsTab:some View {
        NavigationStack {
            List {
                Section("Etikettenbögen"){
                    Button{batchReplacement=false;batchLabels=true}label:{Label("A4-Bogen (24 × 40 mm)",systemImage:"printer.fill").font(.headline)}
                        .disabled(model.endpoint==nil)
                    Text("QR-Etiketten vorbereiten, als PDF sichern oder per AirPrint drucken.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Ersatz für Verpackungsfolie"){
                    Button{batchReplacement=true;batchLabels=true}label:{Label("Ersatzetiketten (gleiche HC-ID)",systemImage:"rectangle.on.rectangle").font(.headline)}
                        .disabled(model.endpoint==nil)
                    Text("Bestätigte Folienrollen werden automatisch gesammelt. Separater A4-Bogen, keine neuen IDs.").font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Etiketten").toolbar{ToolbarItem(placement:.navigationBarTrailing){statusButton}}
        }
    }
    private var threeDPrinterView:some View {
        List {
            printerSection
            manualBambuPrinterSection
            carrierSection
            refillSection
        }.navigationTitle("3D-Drucker & Träger").refreshable {await model.userRefresh()}
    }

    private var printerSection: some View {
        Section("Druckerplätze") {
            HStack{VStack{PrinterGlyph(bambu:false);Text("WonderMaker").font(.caption.bold())}.frame(maxWidth:.infinity);VStack{PrinterGlyph(bambu:true);Text("Bambu + AMS").font(.caption.bold())}.frame(maxWidth:.infinity)}
            if !model.mutationStatus.isEmpty { Text(model.mutationStatus).font(.caption) }
            if let pending = model.pending { pendingOperationRows(pending) }
            if let state = model.slots {
                Text(state.writerDisplay.text).font(.caption)
                Text("Druckerlaufzeit ungeprüft · Legacy-Verbrauch: " + (state.usageSync ?? "?")).font(.caption)
                if let estimate=model.usageEstimate,estimate.fresh() {
                    Text("Separate Verbrauchsschätzung: "+estimate.text).font(.caption)
                    Text("Nicht gemessen; nur abgeschlossene Ein-Kopf-Drucke, keine Mehrkopf-Zusage.").font(.caption2).foregroundStyle(.secondary)
                } else {Text("Separate Verbrauchsschätzung OFFLINE / veraltet").font(.caption)}
                ForEach(state.slots.filter{!model.dynamicBambuProjection || $0.printerID==1}) { slot in printerSlotRow(slot) }
            } else {
                Text("Keine bestätigten Daten")
            }

        }
    }

    @ViewBuilder private func pendingOperationRows(_ pending: PendingSlot) -> some View {
        Text("Offener Vorgang: " + pending.operation.spoolRef + " · " + pending.operation.slot).font(.caption)
        Button("Bestand neu ablesen") { Task { await model.userRefresh() } }
            .disabled(model.busy || model.mutationBusy)
        Button("Denselben Vorgang prüfen / wiederholen") { retrySlotID=pending.operation.operationID;confirmRetry = true }
            .disabled(model.busy || model.mutationBusy || model.lastSync == nil)
    }

    private func printerSlotRow(_ slot: Slot) -> some View {
        VStack(alignment: .leading) {
            Text(slot.display)
            Text(slot.status ?? "Unbekannt").font(.caption)
            if let id = slot.spoolID {
                if let spool=model.stock.first(where:{$0.id==id}) {
                    Text(spool.title)
                    MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool))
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

    private var manualBambuPrinterSection:some View {
        Section("Bambu · manuelle Lagerzuordnung") {
            if let manual=model.bambuManual,manual.valid {
                Text(model.bambuManualFresh ? "Manuelle Zuordnung – keine native AMS-Erkennung oder Verbrauchsbuchung.":"Letzter geladener Stand; nicht aktuell.").font(.caption)
                ForEach(manual.slots){slot in manualBambuPrinterRow(slot)}
            }else{Text("Manuelle Bambu-Zuordnung auf diesem Server noch nicht verfügbar.").font(.caption)}
            if !model.onlineBambuManualEdits.isEmpty{Text("Offener manueller Bambu-Vorgang. In Rolle zuweisen denselben Vorgang prüfen.").font(.caption)}
        }
    }
    private func manualBambuPrinterRow(_ slot:BambuManualSlot)->some View {
        VStack(alignment:.leading,spacing:4){
            Text(slot.display).font(.headline)
            Text(slot.statusText(fresh:model.bambuManualFresh)).font(.caption)
            if let observed=slot.observedOriginalSpoolID,slot.status=="CONFLICT_HOLD",let original=model.stock.first(where:{$0.id==observed}){Text("Aktuell erkannt: "+original.hl+" · "+original.title).font(.caption).foregroundStyle(.orange)}
            if let id=slot.spoolID,let s=model.stock.first(where:{$0.id==id}) {
                Text(s.hl+" · "+s.title).font(.caption)
                MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
                if slot.status=="MANUALLY_CONFIRMED" || slot.status=="CONFLICT_HOLD"{Button("Rolle umsetzen / freigeben"){assignmentInput=AssignmentInput(origin:model.origin,intent:.placement,preferredSpoolID:id)}.buttonStyle(.borderless)}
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
                MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool))
            }
            if pack.state=="ready"{Button("Refill-QR anzeigen"){packSetup=PackSetupInput(origin:model.origin,spoolID:pack.fillID)}}
        }
    }

    private var appVersionDescription:String {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "unbekannt"
        return "Version \(version)"
    }
    private var appVersionSection:some View {
        Section("Filamentlager") {Text(appVersionDescription).font(.footnote).textSelection(.enabled)}
    }
    private var spoolBodyVendors:[String] {
        SpoolBodyAppearance.vendorChoices(model.stock.compactMap{$0.filament?.vendor?.name})
    }
    private var spoolBodyPreview:Spool? {
        if let key=SpoolBodyAppearance.vendorKey(spoolBodyVendor) {
            return model.stock.first{SpoolBodyAppearance.vendorKey($0.filament?.vendor?.name)==key} ?? model.stock.first
        }
        return model.stock.first
    }
    private var serverTab: some View {
        NavigationStack {
            Form {
                Section("Verwaltung") {
                    NavigationLink{threeDPrinterView}label:{Label("3D-Drucker & Träger",systemImage:"cube")}
                    NavigationLink{advancedCaptureView}label:{Label("Weitere Erfassung & NFC",systemImage:"qrcode")}
                    Button{menuStatusActive=true}label:{Label("Verbindung & Vorgänge",systemImage:statusSymbol.0)}
                }
                Section("Darstellung") {
                    NavigationLink{NativeSpoolAppearanceManager(model:model)}label:{Label("Spulendesigns (zentral)",systemImage:"paintpalette")}
                    Text("Zentral gespeicherte Designs haben Vorrang. Die folgenden Vorgaben bleiben lokal auf diesem Gerät und greifen ohne zentrales Design.").font(.caption).foregroundStyle(.secondary)
                    Picker("Design",selection:$appearance){Text("System").tag("system");Text("Hell").tag("light");Text("Dunkel").tag("dark")}.pickerStyle(.segmented)
                    Picker("Spulensymbol",selection:$spoolShape){Text("Automatisch nach Hersteller").tag("automatic");Text("3 Speichen").tag("3");Text("4 Speichen").tag("4");Text("5 Speichen").tag("5");Text("6 Speichen").tag("6")}
                    Picker("Spulenfarbe",selection:$spoolBodyMode){Text("Filamentwicklung (realistisch)").tag(SpoolBodyAppearance.realisticMode);Text("Farbrand wie bisher").tag(SpoolBodyAppearance.filamentTintedMode)}
                    if !SpoolBodyAppearance.isFilamentTinted(spoolBodyMode),!spoolBodyVendors.isEmpty {
                        Picker("Hersteller-Körperfarbe",selection:Binding(get:{spoolBodyVendors.contains(spoolBodyVendor) ? spoolBodyVendor:""},set:{spoolBodyVendor=$0})){Text("Hersteller wählen").tag("");ForEach(spoolBodyVendors,id:\.self){Text($0).tag($0)}}
                        if spoolBodyVendors.contains(spoolBodyVendor) {
                            Picker("Spulenkörper",selection:Binding(get:{SpoolBodyAppearance.preset(for:spoolBodyVendor,encoded:spoolBodyColors)},set:{spoolBodyColors=SpoolBodyAppearance.updating($0,for:spoolBodyVendor,encoded:spoolBodyColors)})){
                                ForEach(SpoolBodyPreset.allCases,id:\.rawValue){Text($0.label).tag($0)}
                            }
                        }
                    }
                    HStack {SpoolGlyph(colors:spoolBodyPreview?.filament?.colors ?? [],vendor:spoolBodyPreview?.filament?.vendor?.name);Text("Nur Darstellung auf diesem Gerät. Ohne Auswahl bleibt der Spulenkörper neutral; Hersteller können verschiedene Spulen verwenden.").font(.caption)}
                }
                if model.endpoint==nil {savedServersSection;addServerSection}
                else {Section("Verbindung"){NavigationLink{Form{savedServersSection;addServerSection;advancedWebSection}.formKeyboard().navigationTitle("Server & Verbindung")}label:{Label("Server & Verbindung",systemImage:"server.rack")}}}
                Section("Information") {
                    NavigationLink{Form{appVersionSection;Section("Über Filamentlager"){Text("Dein Filamentbestand, NFC- und QR-Etiketten, geführte Aufnahme und zentrale Druckerzuordnung.");Text("Die App arbeitet mit ausgewähltem HTTPS-Server. Original-RFID bleibt geschützt. Keine Druckerbefehle durch Etikettaktionen.").font(.caption)}}.navigationTitle("Über die App")}label:{Label("Über die App",systemImage:"info.circle")}
                    Text(appVersionDescription).font(.caption).foregroundStyle(.secondary)
                }
            }.formKeyboard().navigationTitle("Menü").navigationDestination(isPresented:$menuStatusActive){statusView}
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
            Task { await model.userRefresh() }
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
                cameraConfigOnly = true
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
            Task { await model.userRefresh() }
        }
    }

    private func connectProfile(_ profile: ServerPairing) {
        if model.importPairing(profile) {
            nfc.cancel()
            resetScan()
            manualPairing = ""
            pairingSheet = nil
            selectedTab = 0
            Task { await model.userRefresh() }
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
                guard let data = try await value.loadTransferable(type: Data.self) else {if model.origin==host,photo==value{ocrStatus="Foto konnte nicht geladen werden. Erneut auswählen."};return}
                let result = try await LabelOCR.recognize(data)
                guard model.origin == host, photo == value else { return }
                labelText = result.text
                facts = result.facts
                model.suggestions = []
                ocrStatus = "Erkannt - Angaben bitte prüfen"
                if model.endpoint != nil && assignmentInput==nil {
                    let draft=model.makeEnrollmentDraft(facts:result.facts)
                    assignmentInput=AssignmentInput(origin:host,intent:.newRoll,intake:IntakeWizardInput(origin:host,draft:draft,photoAlreadyCaptured:true,localLabelCapture:LocalLabelCapture.make(text:result.text,draft:draft,origin:host,serverID:model.verifiedServerID)))
                }
            } catch {
                guard model.origin == host, photo == value else { return }
                ocrStatus = "Foto nicht lesbar. Schärferes Foto wählen oder Angaben eingeben."
            }
        }
    }

    private func capturePoolCameraProof(_ raw:String){
        cameraPoolProof=nil
        guard !cameraConfigOnly,let ep=model.endpoint,model.carriers?.poolAvailable==true,case .carrier(let ref)=ep.classify(raw),
              let row=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=row.exactURL(ep),raw==url.absoluteString else{return}
        // A previous unrelated stock scan is not physical proof for a new free QR.
        cameraPoolProof=PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:nil,expectedServerID:model.verifiedServerID)
    }
    private func handleScanned(_ raw:String,deferPairing:Bool=false,configOnly:Bool=false) {
        if !deferPairing{cameraPoolProof=nil}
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
    private func resetScan(){ cameraPoolProof=nil;pairingError="";pendingPairing=nil;manual="";pendingURL=nil;confirmWrite=false;photo=nil;labelText="";facts=LabelFacts();ocrStatus="";query="" }
    private func spoolRow(_ s:Spool)->some View {
        Button {stockDetail=StockDetailInput(origin:model.origin,spoolID:s.id)} label:{
            HStack(alignment:.center,spacing:12){
                SpoolGlyph(colors:model.displayColors(for:s),vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
                VStack(alignment:.leading,spacing:5){
                    Text(s.title.isEmpty ? s.hl:s.title).font(.headline).foregroundStyle(.primary)
                    Text(s.hl+" · "+(s.filament?.material ?? "Material unbekannt")).font(.caption).foregroundStyle(.secondary)
                    if model.visualDisplayChoice(for:s) != nil {Text("Visuelle Näherung – zuletzt serverbestätigt").font(.caption2).foregroundStyle(.secondary)}
                    Text(RollInfoPolicy.weightDescription(s)).font(.caption).foregroundStyle(.secondary)
                    if model.carriers?.carriers.first(where:{$0.currentFillID==s.id})?.isPackagingFoil==true{Text("Auf Verpackungsfolie · inaktiv").font(.caption2).foregroundStyle(.orange)}
                }
                Spacer();Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Öffnet Rollendetails und verfügbare Aktionen")
    }
    @ViewBuilder private func carrierRow(_ c:Carrier)->some View {
        VStack(alignment:.leading,spacing:6){Text(c.id).font(.headline);Text("Füllung #\(c.currentFillID) · Generation \(c.epoch)").font(.caption)
            if let spool=model.stock.first(where:{$0.id==c.currentFillID}) {
                Text(spool.title)
                MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool))
            } else {MaterialColorSwatches(colors:[])}
            if c.active {
                Button("Rolle zuweisen / umsetzen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.placement,preferredSpoolID:c.currentFillID)}.buttonStyle(.borderless)
                Button("Träger nachfüllen"){refillSetup=RefillSetupInput(origin:model.origin,carrierID:c.id)}.buttonStyle(.borderless)
            }
            else {
                Text(c.attachmentText).font(.caption).foregroundStyle(.secondary)
                Button("Etikett einrichten / Verpackungszustand wählen"){carrierSetup=model.existingCarrierAttachmentInput(c)}
                    .buttonStyle(.borderless).disabled(!model.canOpenExistingCarrierAttachment(c))
                Text("Noch eingeschweißt? Im nächsten Schritt QR auf Folie wählen. Kein NFC nötig.").font(.caption)
            }
            if let u=model.ownNFC(c){Button("Eigenen leeren NFC beschreiben"){pendingURL=u;confirmWrite=true}.buttonStyle(.borderless).disabled(!NFCController.available)}
        }
    }
    private func productScanResult(_ code:String)->some View {
        let matches=model.stock.filter{$0.filament?.articleNumber?.caseInsensitiveCompare(code) == .orderedSame}
        return VStack(alignment:.leading){
            if matches.isEmpty{Text("Kein exakter Bestandstreffer. Foto des Produktetiketts auswählen oder online suchen.")}
            else{ForEach(matches){spoolRow($0)}}
            Button("Neue physische Rolle erfassen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll,intake:IntakeWizardInput(origin:model.origin,draft:model.makeEnrollmentDraft(code:code)))}.disabled(model.endpoint==nil)
        }
    }
    @ViewBuilder private func carrierScanResult(_ id:String)->some View {
        if model.aliasFresh,let migrated=model.aliasProjection?.state.carriers.first(where:{$0.aliasLabelID==id && $0.aliasStatus != nil}){
            Text("Aktuelles Etikett: "+id).font(.headline)
            Button("Rolle im Assistenten öffnen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.guided,preferredSpoolID:migrated.currentFillID)}.buttonStyle(.borderless)
        }else if model.aliasFresh,model.aliasProjection?.state.carriers.contains(where:{$0.id==id && ($0.aliasGeneration ?? 0)>1})==true{
            Text("Alter QR stillgelegt. Bitte den neuen Aufkleber lesen.")
        }else if let carrier=model.carriers?.carriers.first(where:{$0.id==id && $0.aliasUpgradeRequired != true}){carrierRow(carrier)}
        else if model.carriers?.labelPool?.contains(where:{$0.id==id && $0.state=="reserved"})==true {
            Text("Freier vorgedruckter HC-QR: "+id).font(.headline)
            if let proof=cameraPoolProof,proof.hc==id,proof.origin==model.origin{
                Button("Bekannter Rolle zuordnen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.placement,poolProof:proof)}.buttonStyle(.borderless)
            }else{Button("HC-QR mit Kamera prüfen"){labelChooser=true}.buttonStyle(.borderless)}
        }else{Text("Träger nicht auf diesem Server bekannt")}
    }
    @ViewBuilder private func result(_ r:ScanValue)->some View {
        switch r {
        case .spool(let i): if let s=model.stock.first(where:{$0.id==i}){spoolRow(s);Button("Rolle zuweisen / umsetzen"){assignmentInput=AssignmentInput(origin:model.origin,intent:.placement,preferredSpoolID:i)}.buttonStyle(.borderless)} else {Text("Spule nicht im geladenen Bestand")}
        case .carrier(let i): carrierScanResult(i)
        case .pack(let i): if let p=model.carriers?.packs.first(where:{$0.id==i}){refillRow(p)}else{Text("Packung nicht auf diesem Server bekannt")}
        case .product(let code): productScanResult(code)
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
    @State private var search=""
    @State private var submittedID:String?
    private var requested:Bool{submittedID != nil}
    @State private var saving=false
    var release:Bool {input.slot.spoolID != nil}
    var choices:[SlotRow] {
        guard let state=model.slots else{return []}
        let rows=state.rows ?? []
        if release{return rows.filter{$0.id==input.slot.spoolID && PlacementPolicy.currentLocalSlot(state:state,spoolID:$0.id)?.slot==input.slot.slot}}
        return rows.filter{row in row.assignable && (input.preferredSpoolID==nil || row.id==input.preferredSpoolID) && PlacementPolicy.eligibleTargets(state:state,spoolID:row.id).contains(where:{$0.slot==input.slot.slot})}
    }
    private var fresh:Bool{input.origin==model.origin && model.verifiedServerID != nil && !model.busy && !model.mutationBusy && !model.dataMutationBusy && model.pending==nil && !saving}
    private var verified:Bool {
        guard requested,submittedID==model.verifiedSlotID,input.serverID==model.verifiedServerID,fresh,let state=model.slots,let id=choice,let head=state.slots.first(where:{$0.id==input.slot.id}) else{return false}
        if release{guard let row=state.rows?.first(where:{$0.id==id}),row.eligible else{return false};return head.spoolID==nil && !state.slots.contains(where:{$0.spoolID==id}) && row.localManualSlot==nil}
        return GuidedFinishPolicy.slotVerified(fresh:fresh,state:state,spoolID:id,slot:head.slot)
    }
    func title(_ row:SlotRow)->String {
        let name=model.stock.first(where:{$0.id==row.id})?.title ?? ""
        return row.reference+" · "+name
    }
    var body:some View {
        NavigationStack {ScrollView{VStack(alignment:.leading,spacing:16){
            Text(input.slot.display).font(.headline)
            if verified{Label(release ? "Kopf zentral freigegeben":"Rolle zentral zugeordnet",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green);big("Fertig"){dismiss()}}
            else if requested {Text("Serverbestätigung abwarten").font(.title2.bold());Text(model.mutationStatus).font(.caption);big("Serverstand prüfen"){Task{await model.userRefresh()}}.disabled(model.busy || saving);if let id=submittedID,model.pending?.operation.operationID==id,model.pending?.matchedReceipt==nil{Button("Originalvorgang wiederholen"){guard !saving else{return};saving=true;Task{await model.retryPending(expectedID:id);saving=false}}.buttonStyle(.bordered).disabled(saving)}}
            else if let id=choice,let row=choices.first(where:{$0.id==id}) {confirmation(id,row)}
            else{choosePage}
            if saving{ProgressView()}
            if !requested && !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            Spacer(minLength:0)
        }.padding(20)}.formKeyboard().navigationTitle(release ? "Kopf freigeben":"Rolle zuordnen").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving || model.mutationBusy || model.dataMutationBusy)}}}
        .onAppear {
            if let id=input.slot.spoolID{choice=id}
            else if let id=input.preferredSpoolID,choices.contains(where:{$0.id==id}){choice=id}
            else if case .spool(let id)?=model.scan,choices.contains(where:{$0.id==id}){choice=id}
            else if case .carrier(let ref)?=model.scan,let row=choices.first(where:{$0.reference==ref}){choice=row.id}
        }.interactiveDismissDisabled(saving || model.mutationBusy)
    }
    private func big(_ s:String,action:@escaping()->Void)->some View {Button(action:action){Text(s).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private var choosePage:some View {VStack(alignment:.leading,spacing:12){
        Text("Welche Rolle liegt im Kopf?").font(.largeTitle.bold())
        TextField("Rolle, Material oder ID",text:$search).textFieldStyle(.roundedBorder)
        VStack(alignment:.leading,spacing:8){ForEach(choices.filter{search.isEmpty || title($0).localizedCaseInsensitiveContains(search) || $0.hlID.localizedCaseInsensitiveContains(search)}){row in Button(title(row)){choice=row.id}.buttonStyle(.bordered)}}
        if choices.isEmpty{Text("Keine sicher freigegebene Rolle. Kein belegter oder geschützter Platz wird überschrieben.").font(.caption)}
    }}
    private func confirmation(_ id:Int,_ row:SlotRow)->some View {VStack(alignment:.leading,spacing:12){
        Text(release ? "Rolle entnommen?":"Rolle eingelegt?").font(.largeTitle.bold());Text(title(row)).font(.headline)
        Text(release ? "Genau diese Rolle wurde physisch entnommen.":"Genau diese Rolle liegt physisch in diesem Kopf.")
        big(release ? "Ja, Kopf freigeben":"Ja, Zuweisung speichern"){
            guard fresh,input.revision==model.slots?.revision,input.snapshotToken==model.slots?.snapshotToken else{return};saving=true
            Task{submittedID=await model.saveSlot(input:input,spoolID:id,confirmed:true);saving=false}
        }.disabled(!fresh || input.revision != model.slots?.revision || input.snapshotToken != model.slots?.snapshotToken)
        if !release{Button("Andere Rolle wählen"){choice=nil}.buttonStyle(.bordered).disabled(saving)}
        Text("Speichert nur zentral. Keine Druckerbefehle und keine Verbrauchsbuchung.").font(.caption)
    }}
}

struct MaterialColorSwatches:View {
    let colors:[FilamentColor]
    var vendor:String?=nil
    var spoolDesign:SpoolDesignVisual?=nil
    var body:some View {
        HStack(spacing:8){SpoolGlyph(colors:colors,vendor:vendor,spoolDesign:spoolDesign);swatchContent}
    }
    @ViewBuilder private var swatchContent:some View {
        if colors.isEmpty {
            Label("Visueller Farbwert fehlt",systemImage:"questionmark.circle").font(.caption).foregroundStyle(.secondary)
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
