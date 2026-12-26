import SwiftUI

/// The migrated external HC must be read from the physical QR before any placement/refill action.
@MainActor struct AliasPlacementPage:View {
    @ObservedObject var model:Lager
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var nfc:NFCController
    let origin:String
    let spoolID:Int
    let onBack:()->Void
    @State private var pin:AliasV2PlacementPin?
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
    private var ready:Bool{guard let p=pin else{return false};return model.aliasPlacementReady(p) && !working}
    private var pending:AliasV2PlacementPending?{model.aliasPlacementJob(spoolID)}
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
            if let job=pending{recovery(job)}
            else if done{Label("Serverbestätigung verifiziert",systemImage:"checkmark.circle.fill").font(.title2.bold());big("Fertig"){onBack()}}
            else if pin==nil{Text("Aktuellen QR der Rolle lesen").font(.title2.bold());big("QR mit Kamera prüfen"){resetPhysicalProof();scanPack=false;raw=nil;camera=true}.disabled(working)}
            else if let choice=selected{confirmation(choice)}
            else{destinations}
            if working || model.aliasBusy {ProgressView("Serverbestätigung wird geprüft")}
            if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
            Button("Zurück",action:onBack).buttonStyle(.bordered).disabled(working || model.aliasBusy)
        }.sheet(isPresented:$camera,onDismiss:{if let v=raw{raw=nil;accept(v)}}){CodeScanner{v in raw=v;camera=false}}
        .sheet(isPresented:$shelf){if let s=model.stock.first(where:{$0.id==spoolID}){NativeMobileEditor(model:model,nfc:nfc,input:model.editInput(s))}}
        .task{if let job=pending{await recover(job,retry:false)}}
        .onChange(of:scenePhase){phase in if phase != .active{resetPhysicalProof()}}
        .onDisappear{resetPhysicalProof()}
    }
    private func big(_ title:String,_ action:@escaping()->Void)->some View {
        Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)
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
        proofRequest=UUID();pin=nil;selected=nil;confirmed=false;slotClear=false;historical=false;packID=nil;packQR=nil;kind=nil;raw=nil;camera=false
    }
    private func accept(_ value:String){
        guard origin==model.origin,let ep=model.endpoint else{return}
        if scanPack{
            guard ready,case .pack(let id)=ep.classify(value),ep.packURL(id)?.absoluteString==value else{message="Exakter RP-QR erforderlich.";return}
            packID=id;packQR=value;return
        }
        let request=UUID();proofRequest=request
        Task{
            working=true;await model.refresh(allowReplay:false)
            let current=await model.aliasPlacementPin(spoolID:spoolID,raw:value)
            guard request==proofRequest,scenePhase == .active,origin==model.origin else{working=false;return}
            pin=current
            if let p=pin{
                let k=await model.readCarrierKind(spoolID:p.fillID)
                guard request==proofRequest,scenePhase == .active,origin==model.origin else{working=false;return}
                kind=k
            }
            message=pin==nil ? "Dieser QR ist nicht der aktuelle aktive QR dieser Rolle.":""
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
        guard !working else{return}
        working=true;await model.refresh(allowReplay:false)
        done=await model.retryAliasPlacement(job,allowPost:retry);working=false
        if !done{message=model.aliasStatus}
    }
}
