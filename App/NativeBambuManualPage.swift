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
    @State private var inspection:BambuManualSlot?
    @State private var slotClearConfirmed=false
    @State private var historicalConfirmed=false
    @State private var replacementOriginalID:Int?
    @State private var replacementConfirmed=false
    @State private var revision:Int?
    @State private var token:String?
    @State private var serverID:String?
    @State private var action:BambuManualAction = .assign
    @State private var submitted=false
    @State private var saving=false
    private var fresh:Bool{origin==model.origin && model.bambuManualFresh && !saving && !model.busy && !model.dataMutationBusy && !model.mutationBusy}
    private var current:BambuManualSlot?{model.currentBambuManual(spoolID)}
    private var conflict:BambuManualSlot?{model.currentBambuManualConflict(spoolID)}
    private var verified:Bool {
        guard submitted,fresh,model.onlineBambuManualEdits.isEmpty,let sid=serverID,sid==model.verifiedServerID,let slot=selected else{return false}
        if action == .assign{return current?.slot==slot.slot}
        guard let state=model.bambuManual,let row=model.slots?.rows?.first(where:{$0.id==spoolID}),row.manualBambuSlot==nil else{return false}
        if let original=replacementOriginalID{return state.isV2 && state.slots.contains{$0.slot==slot.slot && $0.status=="PROTECTED_ORIGINAL" && $0.spoolID==original && $0.observedOriginalSpoolID==original}}
        let releaseStatuses=slot.slot != "EXT" ? ["MANUAL_CONFIRM_REQUIRED","UNKNOWN_HOLD"]:["READY_MANUAL","UNKNOWN_HOLD"]
        return state.slots.contains{$0.slot==slot.slot && $0.spoolID==nil && releaseStatuses.contains($0.status)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            if origin != model.origin{Text("Server gewechselt. Keine Zuordnung möglich.")}
            else if model.onlineBambuManualEdits.contains(where:{$0.spoolID==spoolID}){recovery}
            else if !model.onlineBambuManualEdits.isEmpty{Text("Andere Rolle noch offen. Den ursprünglichen Vorgang im Menü prüfen.")}
            else if verified{summary}
            else if submitted{pending}
            else if let slot=selected{
                if slot.slot != "EXT" && !slotClearConfirmed{confirmPhysicalSlotClear(slot)}
                else if model.bambuManual?.isV2==true && action == .assign && ["A2","A3","A4"].contains(slot.slot) && !historicalConfirmed{confirmHistoricalOriginal(slot)}
                else if replacementOriginalID != nil && !replacementConfirmed{confirmReplacement(slot)}
                else{confirmation(slot)}
            }
            else if let slot=inspection {slotInfo(slot)}
            else {destinations}
            if saving || model.busy{ProgressView()}
            if !model.bambuManualStatus.isEmpty{Text(model.bambuManualStatus).font(.caption)}
            if !fresh && !saving && !submitted && inspection==nil{Button("Serverstand aktualisieren"){Task{await model.userRefresh()}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy)}
        }.interactiveDismissDisabled(saving)
    }
    private var destinations:some View {VStack(alignment:.leading,spacing:9){
        Text("Bambu AMS oder extern?").font(.title2.bold())
        Text("Nur manuelle zentrale Lagerzuordnung. Kein AMS-/RFID-Schreibvorgang, keine Verbrauchsbuchung.").font(.caption)
        if let location=current {
            Text(location.display+" · manuell zugeordnet").font(.headline)
            big("Rolle entnommen – manuelle Zuordnung freigeben"){select(location,action:.release)}.disabled(!fresh || !model.canReleaseBambuManual(spoolID,slot:location.slot))
            Button("Rolle bleibt an diesem Platz"){dismiss()}.buttonStyle(.bordered).disabled(!fresh)
        }else if let conflict=conflict {
            Text(conflict.display+" · Konflikt mit manueller Rolle").font(.headline)
            if let original=conflict.observedOriginalSpoolID,let s=model.stock.first(where:{$0.id==original}) {
                Text("Tatsächlich erkanntes Original: "+s.hl+" · "+s.title).font(.caption)
                big("Eigene Rolle entfernt – erkanntes Original bestätigen"){select(conflict,action:.release,replacement:original)}.disabled(!fresh || !model.canReplaceBambuOriginal(spoolID,slot:conflict.slot,originalID:original))
            }else{Text("Original oder manuelle Rolle nicht eindeutig. Kein automatischer Wechsel möglich.").font(.caption).foregroundStyle(.orange)}
        }else if let state=model.bambuManual,state.valid {
            let available=model.bambuTargets(spoolID)
            ScrollView{VStack(alignment:.leading,spacing:9){ForEach(state.slots){slot in
                if available.contains(slot){big(slot.display){select(slot,action:.assign)}}
                else{Button{inspection=slot}label:{HStack{Image(systemName:slot.status=="PROTECTED_ORIGINAL" ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(.secondary);VStack(alignment:.leading,spacing:2){Text(slot.display).font(.caption.bold());Text(slot.statusText(fresh:fresh)).font(.caption)};Spacer();Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.bordered)}
            }}}.frame(maxHeight:250)
            if !state.writesEnabled{Text("Manuelle Zuordnung auf diesem Server noch nicht freigeschaltet.").font(.caption).foregroundStyle(.orange)}
            else if available.isEmpty{Text("Keine sicher freigegebene manuelle Zuordnung. Vorherigen Druckerplatz zuerst physisch freigeben und Datenbank-Abgleich abwarten.").font(.caption).foregroundStyle(.orange)}
        }else{Text("Manuelle Bambu-Zuordnung auf diesem Server noch nicht verfügbar. Original-RFID und nicht eindeutig freie Plätze bleiben geschützt.").font(.caption).foregroundStyle(.orange)}
        Button("Zurück zur Ortswahl",action:onBack).buttonStyle(.bordered)
    }}
    private func select(_ slot:BambuManualSlot,action:BambuManualAction,replacement:Int?=nil){guard fresh,let state=model.bambuManual,let sid=model.verifiedServerID else{return};selected=slot;revision=state.revision;token=state.snapshotToken;serverID=sid;self.action=action;submitted=false;slotClearConfirmed=false;historicalConfirmed=false;replacementOriginalID=replacement;replacementConfirmed=false;inspection=nil}
    private func slotInfo(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:12){
        Text(slot.display).font(.title2.bold());Text(slot.statusText(fresh:fresh)).font(.headline)
        if slot.status=="PROTECTED_ORIGINAL" {
            Text(fresh ? "Aktuell automatisch erkanntes Original. Original-RFID bleibt unverändert. Nach einem physischen Rollenwechsel Serverstand erneut prüfen.":"Zuletzt erkanntes Original; aktueller Stand nicht bestätigt. Original-RFID bleibt unverändert. Serverstand erneut prüfen.")
            if let id=slot.spoolID,let s=model.stock.first(where:{$0.id==id}){Text(s.hl+" · "+s.title).font(.caption)}
        }else{Text("Der Server erlaubt aktuell keine sichere manuelle Zuordnung dieses Platzes. Kein leerer Platz wird aus einem fehlenden oder widersprüchlichen RFID-Signal abgeleitet.").font(.caption)}
        Text(slot.reason).font(.caption).foregroundStyle(.secondary)
        Button("Serverstand neu prüfen"){inspection=nil;Task{await model.userRefresh()}}.buttonStyle(.bordered).disabled(model.busy)
        Button("Zurück"){inspection=nil}.buttonStyle(.bordered)
    }}
    private func confirmPhysicalSlotClear(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:14){
        Text(slot.display+" physisch freigeprüft?").font(.title2.bold())
        Text(replacementOriginalID != nil ? "Ich habe meine eigene Rolle vollständig entnommen und den Platz vor Einlegen des erkannten Originals physisch frei geprüft.":action == .assign ? "Die vorherige Rolle wurde vollständig entfernt. Ich habe den freien Platz selbst geprüft, bevor ich meine eigene Rolle einlege. Ein fehlendes RFID-Signal allein bedeutet nicht leer.":"Ich habe genau diesen Platz nach dem Entfernen meiner Rolle physisch frei geprüft. Der Server prüft das erneut.")
        big("Ja, Platz physisch frei geprüft"){slotClearConfirmed=true}.disabled(!fresh || revision != model.bambuManual?.revision || token != model.bambuManual?.snapshotToken)
        Button("Zurück / erneut prüfen"){slotClearConfirmed=false;selected=nil}.buttonStyle(.bordered)
    }}
    private func originalTitle(_ id:Int)->String {
        if let item=model.stock.first(where:{$0.id==id}){return item.hl+" · "+item.title}
        return "HL-"+String(format:"%06d",id)
    }
    private func confirmHistoricalOriginal(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:14){
        Text("Historische Originalrolle nicht mehr im Platz?").font(.title2.bold())
        if let id=slot.historicalOriginalSpoolID {
            Text(originalTitle(id)).font(.headline)
            Text("Dieser historische Original-RFID gehörte früher zu diesem AMS-Platz. Bestätige, dass genau diese Originalrolle dort nicht mehr physisch steckt. Ihr Bestand bleibt bestehen.")
            big("Ja, historische Originalrolle ist nicht dort"){historicalConfirmed=true}.disabled(!fresh || revision != model.bambuManual?.revision || token != model.bambuManual?.snapshotToken)
        }else{Text("Historische Identität fehlt. Vorgang nicht fortsetzen.").font(.caption).foregroundStyle(.orange)}
        Button("Zurück / erneut prüfen"){selected=nil;historicalConfirmed=false;slotClearConfirmed=false}.buttonStyle(.bordered)
    }}
    private func confirmReplacement(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:14){
        Text("Ist genau dieses Original eingelegt?").font(.title2.bold())
        if let id=replacementOriginalID,let original=model.stock.first(where:{$0.id==id}) {
            Text(original.hl+" · "+original.title).font(.headline);MaterialColorSwatches(colors:original.filament?.colors ?? [],vendor:original.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:original))
            Text("Die eigene Rolle ist entfernt. Dieses echte, vom Server aktuell eindeutig erkannte Original befindet sich jetzt physisch in "+slot.display+". Keine RFID-Daten ändern.")
            big("Ja, dieses erkannte Original bestätigt"){replacementConfirmed=true}.disabled(!fresh || !model.canReplaceBambuOriginal(spoolID,slot:slot.slot,originalID:id) || revision != model.bambuManual?.revision || token != model.bambuManual?.snapshotToken)
        }else{Text("Originalrolle nicht eindeutig im Bestand.").font(.caption).foregroundStyle(.orange)}
        Button("Zurück / erneut prüfen"){selected=nil;replacementOriginalID=nil;replacementConfirmed=false;slotClearConfirmed=false}.buttonStyle(.bordered)
    }}
    private func confirmation(_ slot:BambuManualSlot)->some View {VStack(alignment:.leading,spacing:14){
        Text(replacementOriginalID != nil ? "Wechsel zentral abschließen?":action == .assign ? "Eigene Rolle jetzt dort eingelegt?":"Eigene Rolle wirklich entnommen?").font(.title2.bold())
        Text(slot.display).font(.headline)
        Text(action == .assign ? "Genau diese physisch vorhandene eigene Rolle ohne Original-RFID liegt jetzt an diesem Platz. Kein anderer Träger ist dort eingelegt.":"Genau diese eigene Rolle ohne Original-RFID wurde physisch entnommen. Die vorhandene Rolle und ihr Restgewicht bleiben im Bestand.")
        big(action == .assign ? "Ja, manuell zuordnen":"Ja, manuell freigeben"){
            guard fresh,let r=revision,let t=token,serverID==model.verifiedServerID else{return};saving=true
            Task{
                let outcome=await model.saveBambuPlacement(spoolID:spoolID,slot:slot.slot,action:action,revision:r,token:t,confirmed:true,slotClearConfirmed:slot.slot != "EXT" && slotClearConfirmed,historicalConfirmed:historicalConfirmed,replacementOriginalID:replacementOriginalID,replacementConfirmed:replacementConfirmed)
                saving=false
                submitted = outcome == .confirmed
            }
        }.disabled(!canConfirm(slot))
        Button("Zurück / erneut prüfen"){selected=nil;submitted=false;slotClearConfirmed=false}.buttonStyle(.bordered).disabled(saving)
    }}
    private func canConfirm(_ slot:BambuManualSlot)->Bool {
        guard fresh,revision==model.bambuManual?.revision,token==model.bambuManual?.snapshotToken,serverID==model.verifiedServerID else{return false}
        if slot.slot != "EXT" && !slotClearConfirmed{return false}
        if action == .assign {
            if model.bambuManual?.isV2==true && ["A2","A3","A4"].contains(slot.slot) && !historicalConfirmed{return false}
            return model.bambuTargets(spoolID).contains(slot)
        }
        if let original=replacementOriginalID{return replacementConfirmed && model.canReplaceBambuOriginal(spoolID,slot:slot.slot,originalID:original)}
        return model.canReleaseBambuManual(spoolID,slot:slot.slot)
    }
    private var summary:some View {VStack(alignment:.leading,spacing:14){
        Label(replacementOriginalID != nil ? "Eigene Rolle freigegeben · Original erkannt":action == .assign ? "Manuelle Zuordnung bestätigt":"Manuelle Zuordnung freigegeben",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
        if let s=selected {Text(s.display).font(.headline)}
        Text("Nur zentral gespeichert und rückgelesen. Keine native AMS-Erkennung, kein Druckerbefehl; Gewicht unverändert.").font(.caption)
        if action == .release{big("Neuen Standort wählen",action:onRelease)}else{big("Fertig"){dismiss()}}
    }}
    private var pending:some View {VStack(alignment:.leading,spacing:12){
        Text("Zuordnung noch nicht bestätigt").font(.title2.bold());Text("Die Rolle bleibt im Bestand. Kein anderer Platz wird automatisch belegt. Erst nach exakter Serverbestätigung fortfahren.")
        big("Serverstand erneut prüfen"){Task{await model.userRefresh()}}.disabled(model.busy)
        Button("Zurück zur Ortswahl"){selected=nil;submitted=false;onBack()}.buttonStyle(.bordered).disabled(!model.onlineBambuManualEdits.isEmpty)
    }}
    private var recovery:some View {VStack(alignment:.leading,spacing:12){
        Text("Offener manueller Bambu-Vorgang").font(.title2.bold())
        ForEach(model.onlineBambuManualEdits.filter{$0.spoolID==spoolID}){job in Text(job.operation.slot+" · HL-"+String(format:"%06d",job.spoolID)).font(.caption)
            if job.status == .uncertain{big("Denselben Vorgang online prüfen"){
                guard !saving,job.serverID==model.verifiedServerID else{return}
                saving=true
                Task{
                    let outcome=await model.retryBambuManual(job)
                    if outcome == .confirmed {
                        selected=model.bambuManual?.slots.first(where:{$0.slot==job.operation.slot})
                        action=job.operation.action;serverID=job.serverID
                        replacementOriginalID=job.operation.replacementOriginalSpoolID
                        submitted=true
                    }
                    saving=false
                }
            }.disabled(saving)}
            else{Button("Abgelehnten Vorgang abschließen"){model.discardBambuManualConflict(job);selected=nil;submitted=false}.buttonStyle(.bordered).disabled(saving)}
        }
        Text("Keine zweite Vorgangs-ID erzeugen; physische Rolle nicht doppelt zuordnen.").font(.caption)
        Button("Später prüfen",action:onBack).buttonStyle(.bordered).disabled(saving)
    }}
    private func big(_ s:String,action:@escaping()->Void)->some View{Button(action:action){Text(s).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
}
