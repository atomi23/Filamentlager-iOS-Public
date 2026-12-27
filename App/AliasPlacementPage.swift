import SwiftUI
import Combine

/// Mutations still require a fresh exact current HC, read by camera or own NFC URI. Existing assignment is read-only.
@MainActor struct AliasPlacementPage:View {
    @ObservedObject var model:Lager
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var nfc:NFCController
    let origin:String
    let spoolID:Int
    let expectedServerID:String?
    var expectedUnpack:AliasReplacementIdentity?=nil
    var expectedDetail:AliasDetailLabelPin?=nil
    let onBack:()->Void
    @State private var pin:AliasV2PlacementPin?
    @State private var readingNFC=false
    @State private var nfcRequest=UUID()
    @State private var nfcSessionID:UUID?
    @State private var pendingNFCURI:String?
    @State private var changeExisting=false
    @State private var exactCompletedPlacement:AliasKnownPlacement?
    @State private var checkingExisting=false
    private var sameServer:Bool{origin==model.origin && expectedServerID != nil && expectedServerID==model.verifiedServerID}
    // CoreNFC transient inactivity clears server freshness. Retain only the session-bound
    // raw URI; actual admission still requires a newly verified exact server after refresh.
    private var localReadContext:Bool{origin==model.origin && expectedServerID != nil && (model.verifiedServerID==nil || sameServer) && scenePhase != .background}
    private var knownPlacement:AliasKnownPlacement?{
        guard sameServer else{return nil}
        guard let known=model.aliasCurrentManualPlacement(spoolID:spoolID,expected:expectedUnpack) else{return nil}
        if let detail=expectedDetail, (known.origin != detail.scope.origin || known.serverID != detail.scope.serverID || known.fillID != detail.scope.spoolID || known.stableCarrierID != detail.scope.stableCarrierID || known.labelID != detail.scope.labelID || known.epoch != detail.scope.epoch || known.generation != detail.generation){return nil}
        return known
    }
    @State private var proofRequest=UUID()
    @State private var selected:Choice?
    @State private var camera=false
    @State private var raw:String?
    @State private var scanPack=false
    @State private var packQR:String?
    @State private var packID:String?
    @State private var confirmed=false
    @State private var slotClear=false
    @State private var historical=false
    @State private var working=false
    @State private var message=""
    @State private var kind:CarrierKindSnapshot?
    @State private var done=false
    @State private var shelf=false
    private enum Choice {
        case wm(String,SlotAction),bambu(BambuManualSlot,BambuManualAction),releaseEmpty,refill
    }
    private var projection:AliasV2PlacementProjection?{model.aliasProjection?.placement}
    private var ready:Bool{guard sameServer,let p=pin else{return false};return model.aliasPlacementReady(p) && !working}
    private var pending:AliasV2PlacementPending?{sameServer ? model.aliasPlacementJob(spoolID):nil}
    private var currentCarrier:Carrier?{model.aliasCarrier(spoolID:spoolID)}
    private var current:Slot?{projection.flatMap{PlacementPolicy.currentLocalSlot(state:$0.slots,spoolID:spoolID)}}
    private var wmTargets:[Slot]{projection.map{PlacementPolicy.eligibleTargets(state:$0.slots,spoolID:spoolID)} ?? []}
    private var manual:BambuManualSlot?{
        guard let state=model.bambuManual,let p=projection else{return nil}
        return state.slots.first(where:{BambuManualPolicy.canRelease(state:state,central:p.slots,spoolID:spoolID,slot:$0.slot)})
    }
    private var bambuTargets:[BambuManualSlot]{
        guard let state=model.bambuManual,let p=projection else{return []}
        return BambuManualPolicy.targets(state:state,central:p.slots,spoolID:spoolID)
    }
    private var reusable:Bool{
        guard let k=kind,let p=pin else{return false}
        return k.serverID==p.serverID && k.spoolID==p.fillID && k.carrierKind == .reusable && model.mobileRow(spoolID)?.rowIdentity==k.rowIdentity
    }
    private var empty:Bool{projection?.carrierState.rows?.first(where:{$0.id==spoolID})?.remainingWeight==0}
    private var shelfAllowed:Bool{
        guard let p=projection else{return false}
        return PlacementPolicy.shelfAllowed(row:p.slots.rows?.first(where:{$0.id==spoolID}),mobile:model.mobileRow(spoolID),reportedPlacement:p.slots.slots.contains(where:{$0.spoolID==spoolID}) || model.currentBambuManual(spoolID) != nil || model.currentBambuManualConflict(spoolID) != nil,pending:pending != nil)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            if !localReadContext{Text("Server oder Rollenidentitaet nicht mehr bestaetigt. Bitte Ansicht neu oeffnen.")}
            else if !sameServer{Text("Serverstand wird geprueft.");Button("Serverstand erneut lesen"){Task{await refreshExisting()}}.buttonStyle(.bordered).disabled(checkingExisting || working || readingNFC)}
            else if let job=pending{recovery(job)}
            else if done{Label("Serverbestätigung verifiziert",systemImage:"checkmark.circle.fill").font(.title2.bold());big("Fertig"){onBack()}}
            else if !changeExisting,let known=knownPlacement{alreadyAssigned(known)}
            else if checkingExisting{Text("Aktuellen Rollenplatz pruefen").font(.title2.bold())}
            else if pin==nil{
                Text("Aktuelle Rolle erkennen").font(.title2.bold())
                Text("Den aktuellen QR oder den eigenen NFC-Aufkleber derselben Rolle lesen.")
                big("QR mit Kamera pruefen"){resetPhysicalProof();scanPack=false;raw=nil;camera=true}.disabled(working)
                Button("Eigenen NFC lesen"){startNFCRead()}.buttonStyle(.borderedProminent).controlSize(.large).disabled(working || !NFCController.available)
                if readingNFC{Text(nfc.status).font(.caption)}
                Button("Serverstand erneut lesen"){resetPhysicalProof();Task{await refreshExisting()}}.buttonStyle(.bordered).disabled(working || model.aliasBusy)
            }
            else if let choice=selected{confirmation(choice)}
            else{destinations}
            if working || checkingExisting || model.aliasBusy {ProgressView("Serverbestätigung wird geprüft")}
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            Button("Zurück",action:onBack).buttonStyle(.bordered).disabled(working || model.aliasBusy)
        }.sheet(isPresented:$camera,onDismiss:{if let v=raw{raw=nil;accept(v)}}){CodeScanner{v in raw=v;camera=false}}
        .sheet(isPresented:$shelf){if let s=model.stock.first(where:{$0.id==spoolID}){NativeMobileEditor(model:model,nfc:nfc,input:model.editInput(s))}}
        .task{if let job=pending{await recover(job,retry:false)}else{await refreshExisting()}}
        .onReceive(nfc.$placementReadResult.compactMap{$0}){value in
            guard AliasPlacementNFCPolicy.accepts(expected:nfcSessionID,observed:value.sessionID,reading:readingNFC,background:scenePhase == .background,sameServer:localReadContext) else{return}
            readingNFC=false;nfcSessionID=nil;pendingNFCURI=value.uri
            if scenePhase == .active{consumeNFC()}
        }
        .onChange(of:scenePhase){phase in
            if phase == .background{resetPhysicalProof();exactCompletedPlacement=nil;done=false}
            else if phase == .inactive && !readingNFC && pendingNFCURI==nil{resetPhysicalProof()}
            else if phase == .active{if pendingNFCURI != nil{consumeNFC()}else if !readingNFC{Task{await refreshExisting()}}}
        }
        .onChange(of:model.origin){_ in resetPhysicalProof();exactCompletedPlacement=nil}
        .onChange(of:model.verifiedServerID){sid in
            exactCompletedPlacement=nil
            if sid==nil && localReadContext && (readingNFC || pendingNFCURI != nil || working){return}
            if sid != expectedServerID{resetPhysicalProof()}
        }
        .onChange(of:knownPlacement){known in if exactCompletedPlacement != known{exactCompletedPlacement=nil}}
        .onDisappear{resetPhysicalProof()}
    }
    private func big(_ title:String,_ action:@escaping()->Void)->some View {
        Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)
    }
    @ViewBuilder private func alreadyAssigned(_ known:AliasKnownPlacement)->some View {
        Label("Bereits zentral zugeordnet",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
        Text(known.display).font(.headline)
        Text(exactCompletedPlacement==known ? "Originalvorgang und aktueller Serverstand bestaetigt.":"Aktueller Serverstand und derselbe Rollenplatz bestaetigt.").font(.caption)
        big("Fertig"){onBack()}
        Button("Rolle entnommen / Zuordnung aendern"){changeExisting=true;resetPhysicalProof()}.buttonStyle(.bordered)
    }
    private func refreshExisting() async {
        guard localReadContext,scenePhase == .active,!working,!checkingExisting,!readingNFC,pendingNFCURI==nil,pending==nil else{return}
        checkingExisting=true;defer{checkingExisting=false}
        await model.refresh(allowReplay:false)
        guard sameServer,scenePhase == .active,!working,let known=knownPlacement else{exactCompletedPlacement=nil;return}
        let verified=await model.aliasVerifiedCompletedPlacement(spoolID:spoolID,known:known)
        guard sameServer,scenePhase == .active,knownPlacement==known else{exactCompletedPlacement=nil;return}
        exactCompletedPlacement=verified ? known:nil
    }
    private func startNFCRead(){
        guard sameServer,scenePhase == .active,!working,!checkingExisting,NFCController.available else{return}
        resetPhysicalProof();scanPack=false
        guard let session=nfc.readPlacementURI() else{message="NFC-Sitzung bereits aktiv oder nicht verfuegbar. Erneut versuchen.";return}
        nfcSessionID=session;readingNFC=true
        let token=nfcRequest
        Task{
            try? await Task.sleep(nanoseconds:45_000_000_000)
            guard readingNFC,nfcRequest==token else{return}
            resetPhysicalProof();message="NFC nicht gelesen. Erneut versuchen oder QR verwenden."
        }
    }
    private func consumeNFC(){
        guard localReadContext,scenePhase == .active,let value=pendingNFCURI else{return}
        pendingNFCURI=nil;scanPack=false;accept(value)
    }
    private func select(_ c:Choice){
        guard ready else{return};selected=c;confirmed=false;slotClear=false;historical=false;packID=nil;packQR=nil
    }
    private var destinations:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Wo befindet sich dieselbe Rolle?").font(.title2.bold())
            if let s=current{big(s.display+" – entnommen"){select(.wm(s.slot,.release))}.disabled(!ready)}
            else if let s=manual{big(s.display+" – entnommen"){select(.bambu(s,.release))}.disabled(!ready)}
            else{
                ForEach(wmTargets){s in big(s.display){select(.wm(s.slot,.assign))}.disabled(!ready)}
                if let b=model.bambuManual,b.isV2{
                    ForEach(b.slots){s in
                        if bambuTargets.contains(s){big(s.display){select(.bambu(s,.assign))}.disabled(!ready)}
                        else{Text(s.display+" · "+s.statusText(fresh:model.bambuManualFresh)).font(.caption)}
                    }
                }
                if shelfAllowed{Button("Regal / Lager"){shelf=true}.buttonStyle(.bordered).disabled(!ready)}
                if empty,reusable {
                    if currentCarrier?.release == nil{big("Leeren Mehrwegträger freigeben"){select(.releaseEmpty)}.disabled(!ready)}
                    else{big("Vorhandene Refill-Packung einsetzen"){select(.refill)}.disabled(!ready)}
                }else if empty{Text("Leere Rolle: Stilllegung nicht freigegeben. Mehrwegtyp zuerst exakt bestätigen.").font(.caption)}
            }
            if !ready{Button("Frischen Serverstand prüfen"){Task{await model.refresh(allowReplay:false);pin=nil}}.buttonStyle(.bordered).disabled(working)}
        }
    }
    @ViewBuilder private func confirmation(_ c:Choice)->some View {
        Text("Physisch bestätigen").font(.title2.bold())
        switch c{
        case .wm(let slot,let action):Text((action == .assign ? "Rolle tatsächlich eingelegt: ":"Rolle tatsächlich entnommen: ")+slot)
        case .bambu(let slot,let action):
            Text(slot.display)
            if slot.slot != "EXT"{Toggle("Platz und eigener Nicht-Original-Träger physisch geprüft",isOn:$slotClear)}
            if action == .assign && slot.historicalOriginalSpoolID != nil{Toggle("Bisherige historische Originalspule ist nicht mehr in diesem Platz",isOn:$historical)}
        case .releaseEmpty:Text("Leere Mehrwegrolle physisch entnommen und 0 g serverseitig bestätigt.")
        case .refill:
            Text("Vorhandene Refill-Packung mit Kamera lesen. Keine zweite Rolle anlegen.")
            Button(packID ?? "RP-QR scannen"){packID=nil;packQR=nil;confirmed=false;scanPack=true;raw=nil;camera=true}.buttonStyle(.bordered)
        }
        Toggle("Genau diese Rolle und dieser Vorgang sind physisch bestätigt",isOn:$confirmed)
        big("Bestätigten Vorgang speichern"){Task{await submit(c)}}.disabled(!confirmed || !ready || !requirements(c))
        Button("Andere Aktion"){selected=nil;confirmed=false}.buttonStyle(.bordered)
    }
    private func requirements(_ c:Choice)->Bool {
        switch c{
        case .bambu(let slot,let action):return (slot.slot=="EXT" || slotClear) && (action != .assign || slot.historicalOriginalSpoolID==nil || historical)
        case .refill:return reusable && packID != nil && packQR != nil
        case .releaseEmpty:return reusable
        default:return true
        }
    }
    private func resetPhysicalProof(){
        proofRequest=UUID();nfcRequest=UUID();if let id=nfcSessionID{nfc.cancelPlacementRead(id)};nfcSessionID=nil;readingNFC=false;pendingNFCURI=nil;pin=nil;selected=nil;confirmed=false;slotClear=false;historical=false;packID=nil;packQR=nil;kind=nil;raw=nil;camera=false
    }
    private func accept(_ value:String){
        guard localReadContext,let ep=model.endpoint else{return}
        if scanPack{
            guard ready,case .pack(let id)=ep.classify(value),ep.packURL(id)?.absoluteString==value else{message="Exakter RP-QR erforderlich.";return}
            packID=id;packQR=value;return
        }
        let request=UUID();proofRequest=request
        Task{
            working=true;await model.refresh(allowReplay:false)
            // Auto foreground refresh may already be in progress. Do not lose a real
            // hardware read solely because the parallel read has not completed yet.
            for _ in 0..<20 {
                if sameServer || !model.busy{break}
                try? await Task.sleep(nanoseconds:250_000_000)
                guard request==proofRequest,scenePhase == .active,localReadContext else{working=false;return}
            }
            guard request==proofRequest,scenePhase == .active,sameServer else{message="Serverstand konnte nicht frisch bestaetigt werden. Bitte erneut pruefen.";working=false;return}
            // Same aliasPlacementPin admission, with explicit failure classification.
            let result=await model.aliasPlacementScanResult(spoolID:spoolID,raw:value)
            guard request==proofRequest,scenePhase == .active,sameServer else{working=false;return}
            pin=result.pin
            if let detail=expectedDetail,let p=pin,(p.origin != detail.scope.origin || p.serverID != detail.scope.serverID || p.fillID != detail.scope.spoolID || p.stableCarrierID != detail.scope.stableCarrierID || p.labelID != detail.scope.labelID || p.epoch != detail.scope.epoch || p.generation != detail.generation){pin=nil;message="Rollenidentitaet hat sich geaendert. Nichts gesendet.";working=false;return}
            if let expected=expectedUnpack,let p=pin,(p.serverID != expected.serverID || p.labelID != expected.newLabelID || p.stableCarrierID != expected.stableCarrierID || p.fillID != expected.fillID || p.epoch != expected.epoch || p.generation != expected.generation+1){pin=nil;message="Rollenidentitaet hat sich geaendert. Nichts gesendet.";working=false;return}
            if let p=pin{
                let k=await model.readCarrierKind(spoolID:p.fillID)
                guard request==proofRequest,scenePhase == .active,sameServer else{working=false;return}
                kind=k
            }
            switch result {
            case .ready:message=""
            case .wrongPhysicalCode:message="Kein eindeutiger aktueller HC-Code dieses Servers. Nichts gesendet."
            case .notCurrent:message="Der gelesene Code ist nicht der aktuelle aktive Code dieser Rolle. Nichts gesendet."
            case .serverUnavailable:message="Serverstand konnte nicht frisch bestaetigt werden. Bitte erneut pruefen."
            case .projectionHold:message="Code gelesen. Zuordnung oder Serverstand ist noch nicht eindeutig. Nichts gesendet."
            }
            working=false
        }
    }
    private func submit(_ c:Choice) async {
        guard ready,confirmed,requirements(c),let pin=pin,let p=projection,let cap=model.aliasCapability,let ep=model.endpoint else{return}
        let op:AliasV2PlacementOperation?
        switch c{
        case .wm(let slot,let action):
            op=AliasV2PlacementOperation.makeSlot(pin:pin,projection:p,capability:cap,endpoint:ep,slot:slot,action:action,fresh:true,confirmed:true)
        case .bambu(let slot,let action):
            guard let state=model.bambuManual,model.bambuManualFresh else{return}
            op=AliasV2PlacementOperation.makeBambu(pin:pin,projection:p,bambuState:state,capability:cap,endpoint:ep,slot:slot.slot,action:action,fresh:true,confirmed:true,slotClearConfirmed:slotClear,historicalConfirmed:historical)
        case .releaseEmpty,.refill:
            let updated=await model.readCarrierKind(spoolID:spoolID)
            guard ready,updated?.carrierKind == .reusable,updated?.serverID==pin.serverID,updated?.rowIdentity==model.mobileRow(spoolID)?.rowIdentity else{return}
            op=AliasV2PlacementOperation.makeRefill(pin:pin,projection:p,capability:cap,endpoint:ep,carrierQR:pin.canonicalURL,packID:packID,packQR:packQR,fresh:true,confirmed:true,confirmedReusable:true)
        }
        guard let op=op else{message="Ziel nicht mehr eindeutig verfügbar. Nichts gesendet.";return}
        working=true;let verified=await model.saveAliasPlacement(op);working=false
        if verified{done=true;selected=nil}else{message=model.aliasStatus}
    }
    private func recovery(_ job:AliasV2PlacementPending)->some View {
        VStack(alignment:.leading,spacing:12){
            Text("Originalvorgang wird geprüft").font(.title2.bold())
            Text("Ein bestehender Serverbeleg wird nicht nochmals gesendet.")
            big("Serverbeleg lesen"){Task{await recover(job,retry:false)}}.disabled(working)
            if !job.matchedReceipt{Button("Identischen Vorgang erneut prüfen"){Task{await recover(job,retry:true)}}.buttonStyle(.bordered).disabled(working)}
        }
    }
    private func recover(_ job:AliasV2PlacementPending,retry:Bool) async {
        guard sameServer,!working else{return}
        working=true;await model.refresh(allowReplay:false)
        done=await model.retryAliasPlacement(job,allowPost:retry);working=false
        if !done{message=model.aliasStatus}
    }
}
