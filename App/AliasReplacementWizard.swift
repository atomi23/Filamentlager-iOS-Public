import SwiftUI
import Combine

struct AliasReplacementInput:Identifiable {
    let id=UUID()
    let origin:String
    let serverID:String
    let rowIdentity:String
    let spoolID:Int
    let scannedURL:URL
}

struct AliasUnpackInput:Equatable {
    let origin:String,serverID:String,rowIdentity:String
    let spoolID:Int
    let stableID:String,oldLabelID:String
    let epoch:Int,generation:Int
}

/// Guided, exact physical QR exchange and later unpacking. No automatic physical writes.
@MainActor struct AliasReplacementAvailabilityPage:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let origin:String
    let spoolID:Int
    var onPlacement:(()->Void)?=nil
    var initialFreeQR:URL?=nil
    var initialUnpack:AliasUnpackInput?=nil
    var expectedInputServerID:String?=nil
    var expectedInputRowIdentity:String?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    private enum Page:Equatable {case entry,reserve,confirmStage,attach,commit,activate,done,hold,placement}
    private enum ScanPurpose:Equatable {case candidate,attached}
    @State private var page:Page = .entry
    @State private var initialQRValid=true
    @State private var serverID:String?
    @State private var rowIdentity:String?
    @State private var mode:AliasReplacementMode?
    @State private var unpackChoice:AliasUnpackInput?
    @State private var completedUnpack:AliasReplacementIdentity?
    @State private var identity:AliasReplacementIdentity?
    @State private var lookup:AliasReplacementLabel?
    @State private var plan:AliasPlan?
    @State private var recovery:AliasReplacementReadback?
    @State private var activationPlan:AliasActivationPlan?
    @State private var camera=false
    @State private var cameraRaw:String?
    @State private var purpose:ScanPurpose = .candidate
    @State private var qr:String?
    @State private var nfcProof:String?
    @State private var waitingRead=false
    @State private var needsForegroundReload=false
    @State private var waitingWrite=false
    @State private var physicalSame=false
    @State private var removedOld=false
    @State private var legacyTest=false
    @State private var unpacked=false
    @State private var working=false
    @State private var refreshing=false
    @State private var shelf=false
    @State private var message=""
    @State private var doneFoil=false
    private var carrier:Carrier?{model.aliasCarrier(spoolID:spoolID)}
    private var job:AliasDurableOperation?{model.aliasJob(spoolID)}
    private var scope:Bool {
        guard scenePhase == .active,let sid=serverID,let row=rowIdentity else{return false}
        return model.aliasRoleMatches(origin:origin,serverID:sid,spoolID:spoolID,rowIdentity:row)
    }
    // A CoreNFC system sheet can make the scene transiently inactive. Capture the local
    // exact hardware result, but never submit before the fresh server scope is restored.
    private var localProofContext:Bool {
        scenePhase != .background && origin==model.origin && serverID != nil &&
        (model.verifiedServerID==nil || model.verifiedServerID==serverID)
    }
    private var canonical:URL? {
        guard let ep=model.endpoint else{return nil}
        if page == .activate,let plan=activationPlan{return ep.carrierURL(plan.labelID)}
        if let identity=identity{return ep.carrierURL(identity.newLabelID)}
        return nil
    }
    private var needNFC:Bool {
        page == .activate || identity.map{!$0.mode.onFoil}==true
    }
    private var physicalReady:Bool {
        scope && !working && !refreshing && physicalSame && removedOld && canonical != nil && qr==canonical?.absoluteString && (!needNFC || nfcProof==qr)
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    header
                    if working || refreshing || model.aliasBusy {ProgressView("Serverbestätigung wird geprüft")}
                    if !message.isEmpty{Text(message).font(.callout).foregroundStyle(.secondary)}
                    content
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
            }.navigationTitle("QR und Verpackung").navigationBarTitleDisplayMode(.inline)
             .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(working || model.aliasBusy)}}
        }
        .task{await reload()}
        .onChange(of:scenePhase){phase in
            if phase == .background{needsForegroundReload=true;initialQRValid=false;clearPhysicalProof()}
            else if phase == .active,needsForegroundReload{needsForegroundReload=false;Task{await reload()}}
        }
        .onChange(of:physicalSame){value in if !value{revokeReadbackProof()}}
        .onChange(of:removedOld){value in if !value{revokeReadbackProof()}}
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraRaw{cameraRaw=nil;acceptCamera(raw)}}){CodeScanner{raw in cameraRaw=raw;camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard waitingRead else{return}
            waitingRead=false;nfcProof=nil
            guard localProofContext,canonical?.absoluteString==raw else{message="NFC stimmt nicht mit dem aktuellen QR überein.";return}
            nfcProof=raw;message="Eigener NFC und QR zeigen exakt auf denselben neuen Code."
        }
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}){value in
            guard waitingWrite,localProofContext,value==canonical else{return}
            waitingWrite=false;message="Eigener NFC geschrieben. Jetzt am endgültigen Ort erneut lesen."
        }
        .onReceive(Timer.publish(every:20,on:.main,in:.common).autoconnect()){_ in
            if scenePhase == .active,!working,!refreshing,!model.aliasBusy,!camera,!waitingRead,!waitingWrite{Task{await refreshQuietly()}}
        }
        .sheet(isPresented:$shelf){if let s=model.stock.first(where:{$0.id==spoolID}){NativeMobileEditor(model:model,nfc:nfc,input:model.editInput(s))}}
        .onDisappear{clearPhysicalProof()}
        .interactiveDismissDisabled(working || model.aliasBusy)
    }
    private var header:some View {
        VStack(alignment:.leading,spacing:5){
            if let s=model.stock.first(where:{$0.id==spoolID && $0.archived != true}){Text(s.hl+" · "+s.title).font(.headline)}
            if let c=carrier{Text((c.aliasLabelID ?? c.id)+" · "+(c.attachmentStatus ?? c.attachmentText)).font(.caption.monospaced())}
        }
    }
    private func big(_ title:String,_ action:@escaping()->Void)->some View {
        Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)
    }
    @ViewBuilder private var content:some View {
        switch page {
        case .entry:entryPage
        case .placement:AliasPlacementPage(model:model,nfc:nfc,origin:origin,spoolID:spoolID,expectedServerID:serverID,expectedUnpack:completedUnpack,onBack:{dismiss()})
        case .reserve:
            Text("Neuen vorgedruckten QR scannen").font(.title2.bold())
            Text("Nur einen noch freien HC-Aufkleber. Noch nicht aufkleben.")
            big("Freien QR mit Kamera scannen"){startCamera(.candidate)}.disabled(!scope || working)
        case .confirmStage:
            Text("Denselben physischen Träger behalten?").font(.title2.bold())
            if let i=identity{Text(i.oldLabelID+" → "+i.newLabelID).font(.caption.monospaced())}
            Toggle("Ich bestätige dieselbe Rolle und den freien neuen Aufkleber",isOn:$physicalSame)
            if mode == .legacyTestFoil{Toggle("Der bisherige aktive Träger war nur ein Test auf noch geschlossener Verpackungsfolie.",isOn:$legacyTest)}
            Text("Der Server reserviert die neue ID ausschließlich für diese bestehende Rolle. Keine zweite Rolle.")
            big("Etikettwechsel vorbereiten"){Task{await stage()}}.disabled(!scope || !physicalSame || (mode == .legacyTestFoil && !legacyTest) || working)
        case .attach:attachmentPage
        case .commit:
            Text("Etikettwechsel abschließen").font(.title2.bold())
            Text("Die physische Prüfung ist serverseitig belegt. Der alte Code wird stillgelegt, der neue Code bleibt mit derselben Rolle verknüpft.")
            big("Wechsel bestätigen"){Task{await commit()}}.disabled(!scope || working)
        case .activate:activationPage
        case .done:
            Label(doneFoil ? "Verpackungsfolie bestätigt":"Etikett zentral bestätigt",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
            Text(doneFoil ? "Dieselbe Rolle bleibt inaktiv im Lager. Kein NFC-Schreiben auf Folie. Erst beim Auspacken weiter.":"Dieselbe Rolle und aktuelle QR-ID sind bestätigt; alte ID bleibt stillgelegt.")
            if doneFoil{
                big("Noch eingeschweißt: fertig"){dismiss()}
                if model.mobileRow(spoolID)?.allows(.location)==true{Button("Regal / Lager aktualisieren"){shelf=true}.buttonStyle(.bordered)}
                Button("Jetzt ausgepackt"){Task{await beginActivation()}}.buttonStyle(.bordered)
            }
            else{big("Standort / Drucker zuweisen"){page = .placement}}
        case .hold:
            Text("Vorgang noch nicht eindeutig").font(.title2.bold())
            Text(job == nil ? "Keine neue Zuordnung möglich. Bestehende Rolle und Etikett unverändert lassen.":"Der Originalvorgang bleibt gespeichert. Keine zweite ID und kein neuer Schreibvorgang.")
            big("Serverbeleg erneut lesen"){Task{await reload()}}.disabled(working || model.aliasBusy)
            if let job=job,!model.aliasReceiptMatched(job){Button("Nur identischen Originalvorgang erneut prüfen"){Task{await retry(job)}}.buttonStyle(.bordered).disabled(!scope || working || model.aliasBusy)}
        }
    }
    @ViewBuilder private var entryPage:some View {
        Text("Was möchtest du tun?").font(.title2.bold())
        if let c=carrier,scope{
            if c.active,(c.aliasGeneration ?? 0)>1{big("Standort / Drucker zuweisen"){page = .placement}}
            if model.aliasCanBegin(spoolID:spoolID){
            if c.active==false,c.attachmentStatus=="PACKAGING_FOIL" {
                if model.aliasUnpackInput(spoolID:spoolID) != nil{big("Ausgepackt - neuen Sticker"){choose(.unpackReplace)}}
                if (c.aliasGeneration ?? 0)>1{big("Ausgepackt - gleiche aktuelle HC-ID anbringen"){Task{await beginActivation()}}}
                big("Noch eingeschweißt – neuen QR auf Folie"){choose(.foil)}
            }else if c.active,c.attachmentStatus=="PERMANENT"{
                big("QR an dauerhaft beklebter Rolle ersetzen"){choose(.permanent)}
                Button("Noch eingeschweißt – frühere Testaktivierung korrigieren"){choose(.legacyTestFoil)}.buttonStyle(.bordered).controlSize(.large)
            }else{
                Text("Verpackungsstatus zuerst im bestehenden Etikett-Schritt bestätigen.")
            }
            }
        }else{
            Text("QR-Wechsel ist für diesen aktuellen Serverstand nicht freigegeben. Keine neue ID, keine NFC-Änderung. Offline bleibt der Bestand erhalten.")
            big("Serverbeleg erneut lesen"){Task{await reload()}}.disabled(working || refreshing || model.aliasBusy || model.busy)
        }
        Button("Zurück"){dismiss()}.buttonStyle(.bordered)
    }
    @ViewBuilder private var attachmentPage:some View {
        Text(identity?.mode.onFoil==true ? "QR auf Verpackungsfolie anbringen":"Neuen QR dauerhaft anbringen").font(.title2.bold())
        Text("Entferne den alten QR. Bringe den neuen bestätigten Sticker an genau derselben Rolle an.")
        if let i=identity{Text(i.newLabelID).font(.headline.monospaced())}
        Toggle(identity?.mode == .unpackReplace ? "Dieselbe ausgepackte Rolle, neuer QR dauerhaft angebracht":"Es ist dieselbe physische Rolle",isOn:$physicalSame)
        Toggle(identity?.mode == .unpackReplace ? "Alte Folie und alter QR entfernt":"Alter QR entfernt oder nicht vorhanden",isOn:$removedOld)
        proofControls
        big("Physische Prüfung speichern"){Task{await prove()}}.disabled(!physicalReady)
    }
    @ViewBuilder private var activationPage:some View {
        Text("Auspacken und dauerhaft befestigen").font(.title2.bold())
        Text("Die alte Folie entfernen, den aktuellen QR auf der Rolle anbringen und den eigenen NFC exakt auf diese aktuelle ID prüfen. Der derzeitige Server verlangt bei einem gewechselten QR zusätzlich einen eigenen NFC. Ohne NFC kann die Rolle inaktiv im Bestand bleiben.")
        Button("Nur Bestand – später fertigstellen"){clearPhysicalProof();dismiss()}.buttonStyle(.bordered).disabled(working || model.aliasBusy)
        Toggle("Rolle ausgepackt, QR dauerhaft auf derselben Rolle",isOn:$physicalSame)
        Toggle("Alter QR und Verpackungsfolie entfernt",isOn:$removedOld)
        proofControls
        big("Dauerhafte Rolle aktivieren"){Task{await activate()}}.disabled(!physicalReady)
    }
    @ViewBuilder private var proofControls:some View {
        Button(qr==canonical?.absoluteString && qr != nil ? "QR exakt gelesen ✓":"Angebrachten QR jetzt mit Kamera prüfen"){startCamera(.attached)}.buttonStyle(.borderedProminent).disabled(!scope || !physicalSame || !removedOld || working)
        if needNFC{
            Button("Eigenen NFC beschreiben / umschreiben"){Task{await beginNFCWrite()}}.buttonStyle(.bordered).disabled(!scope || !physicalSame || !removedOld || qr==nil || !NFCController.available || working)
            Button(nfcProof==canonical?.absoluteString && nfcProof != nil ? "NFC exakt gelesen ✓":"NFC am endgültigen Ort lesen"){readNFC()}.buttonStyle(.bordered).disabled(!scope || qr==nil || !NFCController.available || working)
            Text(nfc.status).font(.caption)
        }else{Text("Nur QR auf Folie; kein NFC nötig.").font(.caption)}
    }
    private func revokeReadbackProof(){
        nfc.cancel();waitingRead=false;waitingWrite=false;qr=nil;nfcProof=nil
    }
    private func clearPhysicalProof(){
        nfc.cancel();waitingRead=false;waitingWrite=false;camera=false;cameraRaw=nil;qr=nil;nfcProof=nil;physicalSame=false;removedOld=false;legacyTest=false;unpacked=false
    }
    private func choose(_ m:AliasReplacementMode){
        guard scope,model.aliasCanBegin(spoolID:spoolID),m != .unpackReplace || model.aliasUnpackInput(spoolID:spoolID) != nil else{return};clearPhysicalProof();unpackChoice=m == .unpackReplace ? model.aliasUnpackInput(spoolID:spoolID):nil;mode=m;identity=nil;plan=nil;recovery=nil;activationPlan=nil;message="";page = .reserve
        if initialQRValid,let qr=initialFreeQR,expectedInputServerID==serverID,expectedInputRowIdentity==rowIdentity{
            initialQRValid=false
            Task{await candidate(qr.absoluteString)}
        }

    }
    private func startCamera(_ p:ScanPurpose){
        guard scope,!working else{return}
        nfc.cancel();waitingRead=false;waitingWrite=false;qr=nil;nfcProof=nil;purpose=p;cameraRaw=nil;camera=true
    }
    private func acceptCamera(_ raw:String){
        guard localProofContext else{return}
        if purpose == .attached{
            guard raw==canonical?.absoluteString else{qr=nil;nfcProof=nil;message="Dieser QR gehört nicht zum neuen bestätigten Etikett.";return}
            qr=raw;nfcProof=nil;message="QR auf derselben Rolle exakt gelesen.";return
        }
        guard page == .reserve else{return}
        Task{
            if !scope,!model.busy{await model.refresh(allowReplay:false)}
            guard scope else{message="Serverstand wird geprüft. QR erneut lesen.";return}
            await candidate(raw)
        }
    }
    private func candidate(_ raw:String) async {
        guard scope,!working,let ep=model.endpoint,let sid=serverID,let row=rowIdentity,let m=mode,let c=carrier,
              m != .unpackReplace || (unpackChoice != nil && model.aliasUnpackInput(spoolID:spoolID)==unpackChoice),
              case .carrier(let new)=ep.classify(raw),ep.carrierURL(new)?.absoluteString==raw,new != (c.aliasLabelID ?? c.id) else{return}
        let old=c.aliasLabelID ?? c.id
        working=true;defer{working=false}
        guard let oldLookup=await model.aliasLookup(old,host:origin,serverID:sid),
              let newLookup=await model.aliasLookup(new,host:origin,serverID:sid),scope,
              let i=AliasReplacementIdentity(serverID:sid,old:oldLookup,new:newLookup,mode:m,expectedFill:spoolID,exactCameraQR:raw,endpoint:ep,capability:model.aliasCapability),
              model.aliasUnpackMatches(i,host:origin,rowIdentity:row),
              let p=await model.aliasPlan(i,host:origin,rowIdentity:row),scope else{message="Dieser QR ist nicht frei oder der Wechsel ist für diese Rolle nicht freigegeben.";return}
        identity=i;plan=p;physicalSame=false;legacyTest=false;page = .confirmStage;message=""
    }
    private func stage() async {
        guard scope,!working,let i=identity,let p=plan,let row=rowIdentity,
              let op=try? AliasWire.stage(i,plan:p,origin:origin,rowIdentity:row,sameRole:physicalSame,newFreeConfirmed:physicalSame,legacyTestFoilConfirmed:legacyTest) else{return}
        working=true;let progress=await model.startAliasOperation(op);working=false
        await handle(progress,op:op)
    }
    private func prove() async {
        guard physicalReady,let i=identity,let old=job,let ep=model.endpoint,let row=rowIdentity,
              let rb=await model.aliasReadback(old),physicalReady,
              let op=try? AliasWire.proof(i,readback:rb,origin:origin,rowIdentity:row,endpoint:ep,cameraQR:qr,nfc:needNFC ? nfcProof:nil,sameRoll:physicalSame,oldRemoved:removedOld,onFoil:i.mode.onFoil,confirmedUnpacked:i.mode == .unpackReplace && physicalSame,confirmedPermanent:i.mode == .unpackReplace && physicalSame,confirmedOldFoilRemoved:i.mode == .unpackReplace && removedOld) else{return}
        working=true;let progress=await model.startAliasOperation(op);working=false
        await handle(progress,op:op)
    }
    private func commit() async {
        guard scope,!working,let i=identity,let old=job,let row=rowIdentity,
              let rb=await model.aliasReadback(old),scope,
              let op=try? AliasWire.commit(i,readback:rb,origin:origin,rowIdentity:row,confirmed:true) else{return}
        working=true;let progress=await model.startAliasOperation(op);working=false
        await handle(progress,op:op)
    }
    private func beginActivation() async {
        guard scope,!working,let sid=serverID,let c=carrier,let label=c.aliasLabelID,(c.aliasGeneration ?? 0)>1,c.active==false else{
            clearPhysicalProof();page = .hold;message="Auspacken noch nicht serverbestätigt (offline oder aktueller QR nicht eindeutig). Bestand bleibt erhalten. Serverbeleg lesen und dieselbe Rolle erneut prüfen.";return
        }
        working=true;defer{working=false}
        clearPhysicalProof()
        guard let l=await model.aliasLookup(label,host:origin,serverID:sid),let p=await model.aliasActivationPlan(label,host:origin,serverID:sid),
              scope,p.matches(l,serverID:sid) else{message="Auspacken kann aktuell nicht zentral bestätigt werden.";page = .hold;return}
        lookup=l;activationPlan=p;page = .activate;message=""
    }
    private func activate() async {
        guard physicalReady,let p=activationPlan,let l=lookup,let sid=serverID,let row=rowIdentity,let ep=model.endpoint,
              let fresh=await model.aliasActivationPlan(p.labelID,host:origin,serverID:sid),physicalReady,
              let op=try? AliasWire.activate(fresh,lookup:l,origin:origin,rowIdentity:row,serverID:sid,endpoint:ep,qr:qr,nfc:nfcProof,confirmed:physicalSame && removedOld) else{return}
        working=true;let progress=await model.startAliasOperation(op);working=false
        await handle(progress,op:op)
    }
    private func beginNFCWrite() async {
        guard needNFC,scope,!working,physicalSame,removedOld,qr==canonical?.absoluteString,let new=canonical,let ep=model.endpoint else{return}
        working=true;defer{working=false}
        var oldURL:URL?
        if page == .attach,let i=identity,model.aliasCapability?.permits(mode:i.mode,expectedServerID:i.serverID)==true,let pending=job,let rb=await model.aliasReadback(pending),
           model.aliasProgress(pending,rb) == .needsPhysicalProof,scope,physicalSame,removedOld,qr==new.absoluteString{
            oldURL=ep.carrierURL(i.oldLabelID)
        }else if page == .activate,let p=activationPlan,let l=lookup,let sid=serverID,let fresh=await model.aliasActivationPlan(p.labelID,host:origin,serverID:sid),fresh.matches(l,serverID:sid),
                  scope,physicalSame,removedOld,qr==new.absoluteString {
            if let previous=model.aliasCompletedReplacement(spoolID:spoolID,labelID:p.labelID,generation:p.generation),let i=previous.replacement{oldURL=ep.carrierURL(i.oldLabelID)}
        }else{return}
        nfc.cancel();waitingRead=false;waitingWrite=true;nfcProof=nil
        if let old=oldURL{nfc.replaceOwnURI(old:old,new:new)}else{nfc.write(new)}
    }
    private func readNFC(){
        guard needNFC,scope,qr==canonical?.absoluteString,qr != nil else{return}
        nfc.cancel();waitingWrite=false;nfcProof=nil;waitingRead=true;nfc.read(requireURI:true)
    }
    private func retry(_ op:AliasDurableOperation) async {
        guard scope,!working,job==op else{return}
        working=true;let result=await model.retryAliasOperation(op);working=false
        await handle(result,op:op)
    }
    private func refreshQuietly() async {
        guard !refreshing,!working,!model.aliasBusy,!model.busy,let sid=serverID,let row=rowIdentity else{return}
        refreshing=true;defer{refreshing=false}
        await model.refresh(allowReplay:false)
        guard origin==model.origin,model.verifiedServerID==sid,model.mobileRow(spoolID)?.rowIdentity==row else{
            clearPhysicalProof();page = .hold;message="Rollenidentität hat sich geändert.";return
        }
        if page == .attach || page == .commit,let current=job{
            guard let rb=await model.aliasReadback(current) else{return}
            let progress=model.aliasProgress(current,rb)
            if (page == .attach && progress != .needsPhysicalProof) || (page == .commit && progress != .needsCommit){
                clearPhysicalProof();page = .hold;message="Aktueller Originalbeleg hat sich geändert."
            }
        }
        if page == .activate,let plan=activationPlan,let c=carrier,
           (c.aliasLabelID != plan.labelID || c.aliasGeneration != plan.generation || c.epoch != plan.epoch || c.currentFillID != plan.fillID || c.active){
            clearPhysicalProof();page = .hold;message="Aktuelle Rolle hat sich geändert."
        }
    }
    private func reload() async {
        guard !working,!model.aliasBusy,origin==model.origin else{return}
        working=true
        await model.refresh(allowReplay:false)
        guard origin==model.origin,let sid=model.verifiedServerID,let row=model.mobileRow(spoolID),model.aliasFresh,
              (serverID==nil || serverID==sid),(rowIdentity==nil || rowIdentity==row.rowIdentity),
              (expectedInputServerID==nil || expectedInputServerID==sid),(expectedInputRowIdentity==nil || expectedInputRowIdentity==row.rowIdentity) else{
            working=false;page = .hold;message="Serverfreigabe oder Rollenidentität nicht bestätigt.";return
        }
        serverID=sid;rowIdentity=row.rowIdentity
        if let op=job{
            guard op.rowIdentity==row.rowIdentity,op.serverID==sid else{working=false;page = .hold;return}
            identity=op.replacement
            let progress=await model.aliasReadOnlyRecovery(op);working=false
            await handle(progress,op:op);return
        }
        working=false
        if model.aliasPlacementJob(spoolID) != nil{page = .placement;return}
        if let current=carrier,AliasUnpackCompletionPolicy.isPending(current){page = .hold;message="Ein anderer Originalvorgang ist offen. Bitte am ursprünglichen Gerät fortsetzen.";return}
        if let completed=completedUnpack{resumeCompletedUnpack(completed);return}
        if page == .done{return}
        if let pin=initialUnpack{
            guard model.aliasUnpackInput(spoolID:spoolID)==pin else{page = .hold;message="Auspackwechsel nicht freigegeben. Keine neue ID zuordnen.";return}
            choose(.unpackReplace);return
        }
        page = .entry;message=""
    }
    private func resumeCompletedUnpack(_ i:AliasReplacementIdentity){
        if completedUnpack==i,scope,model.aliasCurrentManualPlacement(spoolID:spoolID,expected:i) != nil {
            page = .placement;message="Diese Rolle ist bereits zentral zugeordnet.";return
        }
        guard completedUnpack==i,scope,let row=rowIdentity,model.aliasUnpackCompletionReady(i,host:origin,rowIdentity:row) else {
            page = .hold;message="Etikettwechsel bestaetigt. Aktuellen Stand derselben Rolle fuer den Druckerplatz erneut pruefen.";return
        }
        page = .placement;message="Neuer QR und eigener NFC zentral bestaetigt."
    }
    private func handle(_ result:AliasReplacementProgress,op:AliasDurableOperation) async {
        clearPhysicalProof();identity=op.replacement
        switch result {
        case .hold:page = .hold;message=model.aliasStatus.isEmpty ? "Exakter Serverbeleg noch offen.":model.aliasStatus
        case .needsPhysicalProof:page = .attach;message="Neuen QR mit derselben Rolle physisch verbinden."
        case .needsCommit:page = .commit;message="Physische Prüfung zentral belegt."
        case .finished:
            if let i=op.replacement,op.action == .commit,i.mode == .unpackReplace {
                completedUnpack=i;page = .hold;message="Exakter Serverbeleg verifiziert. Aktuellen Rollenstand pruefen."
                await model.refresh(allowReplay:false)
                resumeCompletedUnpack(i);return
            }
            doneFoil=op.action != .activate && op.replacement?.mode.onFoil==true;page = .done;message="Exakter Serverbeleg verifiziert."
            await model.refresh(allowReplay:false)
        }
    }
}
