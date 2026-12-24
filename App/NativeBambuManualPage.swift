import SwiftUI

/// Manual Bambu placement only; no native printer/AMS commands, tag writes or weight changes.
@MainActor struct NativeBambuManualPage:View {
    @ObservedObject var model:Lager
    let origin:String
    let spoolID:Int
    let onRelease:()->Void
    let onBack:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected:BambuManualSlot?
    @State private var revision:Int?
    @State private var token:String?
    @State private var serverID:String?
    @State private var action:BambuManualAction = .assign
    @State private var submitted=false
    @State private var saving=false
    private var fresh:Bool{origin==model.origin && model.bambuManualFresh && !saving && !model.busy && !model.dataMutationBusy && !model.mutationBusy}
    private var current:BambuManualSlot?{model.currentBambuManual(spoolID)}
    private var verified:Bool {
        guard submitted,fresh,model.onlineBambuManualEdits.isEmpty,let sid=serverID,sid==model.verifiedServerID,let slot=selected else{return false}
        if action == .assign{return current?.slot==slot.slot}
        guard let state=model.bambuManual,let row=model.slots?.rows?.first(where:{$0.id==spoolID}),row.manualBambuSlot==nil else{return false}
        return state.slots.contains{$0.slot==slot.slot && $0.spoolID==nil && $0.status != "MANUALLY_CONFIRMED"}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            if origin != model.origin{Text("Server gewechselt. Keine Zuordnung möglich.")}
            else if !model.onlineBambuManualEdits.isEmpty{recovery}
            else if verified{summary}
            else if submitted{pending}
            else if let slot=selected{confirmation(slot)}
            else {destinations}
            if saving || model.busy{ProgressView()}
            if !model.bambuManualStatus.isEmpty{Text(model.bambuManualStatus).font(.caption)}
            if !fresh && !saving{Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy)}
        }.interactiveDismissDisabled(saving)
    }
    private var destinations:some View {VStack(alignment:.leading,spacing:9){
        Text("Bambu AMS oder extern?").font(.title2.bold())
        Text("Nur manuelle zentrale Lagerzuordnung. Kein AMS-/RFID-Schreibvorgang, keine Verbrauchsbuchung.").font(.caption)
        if let location=current {
            Text(location.display+" · manuell zugeordnet").font(.headline)
            big("Rolle entnommen – manuelle Zuordnung freigeben"){select(location,action:.release)}.disabled(!fresh || !model.canReleaseBambuManual(spoolID,slot:location.slot))
            Button("Rolle bleibt an diesem Platz"){dismiss()}.buttonStyle(.bordered).disabled(!fresh)
        }else if let state=model.bambuManual,state.valid,state.writesEnabled {
            let available=model.bambuTargets(spoolID)
            ScrollView{VStack(alignment:.leading,spacing:9){ForEach(state.slots){slot in
                if available.contains(slot){big(slot.display){select(slot,action:.assign)}}
                else{HStack{Image(systemName:"lock.fill").foregroundStyle(.secondary);Text(slot.display).font(.caption.bold());Spacer();Text(slot.reason).font(.caption).multilineTextAlignment(.trailing)}.foregroundStyle(.secondary)}
            }}}.frame(maxHeight:250)
            if available.isEmpty{Text("Keine sicher freigegebene manuelle Zuordnung. Vorherigen Druckerplatz zuerst physisch freigeben und Datenbank-Abgleich abwarten.").font(.caption).foregroundStyle(.orange)}
        }else{Text("Manuelle Bambu-Zuordnung auf diesem Server noch nicht verfügbar. Original-RFID und nicht eindeutig freie Plätze bleiben geschützt.").font(.caption).foregroundStyle(.orange)}
        Button("Zurück zur Ortswahl",action:onBack).buttonStyle(.bordered)
    }}
    private func select(_ slot:BambuManualSlot,action:BambuManualAction){guard fresh,let state=model.bambuManual,let sid=model.verifiedServerID else{return};selected=slot;revision=state.revision;token=state.snapshotToken;serverID=sid;self.action=action;submitted=false}
    private func confirmation(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:14){
        Text(action == .assign ? "Eigene Rolle jetzt dort eingelegt?":"Eigene Rolle wirklich entnommen?").font(.title2.bold())
        Text(slot.display).font(.headline)
        Text(action == .assign ? "Genau diese physisch vorhandene eigene Rolle ohne Original-RFID liegt jetzt an diesem Platz. Kein anderer Träger ist dort eingelegt.":"Genau diese eigene Rolle ohne Original-RFID wurde physisch entnommen. Die vorhandene Rolle und ihr Restgewicht bleiben im Bestand.")
        big(action == .assign ? "Ja, manuell zuordnen":"Ja, manuell freigeben"){
            guard fresh,let r=revision,let t=token,serverID==model.verifiedServerID else{return};saving=true
            Task{await model.saveBambuPlacement(spoolID:spoolID,slot:slot.slot,action:action,revision:r,token:t,confirmed:true);saving=false;submitted=true}
        }.disabled(!fresh || revision != model.bambuManual?.revision || token != model.bambuManual?.snapshotToken || serverID != model.verifiedServerID || (action == .assign ? !model.bambuTargets(spoolID).contains(slot):!model.canReleaseBambuManual(spoolID,slot:slot.slot)))
        Button("Zurück / erneut prüfen"){selected=nil;submitted=false}.buttonStyle(.bordered).disabled(saving)
    }}
    private var summary:some View {VStack(alignment:.leading,spacing:14){
        Label(action == .assign ? "Manuelle Zuordnung bestätigt":"Manuelle Zuordnung freigegeben",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
        if let s=selected {Text(s.display).font(.headline)}
        Text("Nur zentral gespeichert und rückgelesen. Keine native AMS-Erkennung, kein Druckerbefehl; Gewicht unverändert.").font(.caption)
        if action == .release{big("Neuen Standort wählen",action:onRelease)}else{big("Fertig"){dismiss()}}
    }}
    private var pending:some View {VStack(alignment:.leading,spacing:12){
        Text("Zuordnung noch nicht bestätigt").font(.title2.bold());Text("Die Rolle bleibt im Bestand. Kein anderer Platz wird automatisch belegt. Erst nach exakter Serverbestätigung fortfahren.")
        big("Serverstand erneut prüfen"){Task{await model.refresh(allowReplay:false)}}.disabled(model.busy)
        Button("Zurück zur Ortswahl"){selected=nil;submitted=false;onBack()}.buttonStyle(.bordered).disabled(!model.onlineBambuManualEdits.isEmpty)
    }}
    private var recovery:some View {VStack(alignment:.leading,spacing:12){
        Text("Offener manueller Bambu-Vorgang").font(.title2.bold())
        ForEach(model.onlineBambuManualEdits){job in Text(job.operation.slot+" · HL-"+String(format:"%06d",job.spoolID)).font(.caption)
            if job.status == .uncertain{big("Denselben Vorgang online prüfen"){saving=true;Task{await model.refresh(allowReplay:false);await model.retryBambuManual(job);saving=false}}.disabled(saving)}
            else{Button("Abgelehnten Vorgang abschließen"){model.discardBambuManualConflict(job);selected=nil;submitted=false}.buttonStyle(.bordered).disabled(saving)}
        }
        Text("Keine zweite Vorgangs-ID erzeugen; physische Rolle nicht doppelt zuordnen.").font(.caption)
        Button("Später prüfen",action:onBack).buttonStyle(.bordered).disabled(saving)
    }}
    private func big(_ s:String,action:@escaping()->Void)->some View{Button(action:action){Text(s).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
}
