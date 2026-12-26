import SwiftUI
import Combine

@MainActor struct GuidedCarrierFinish:View {
    enum Page:Equatable {case identity, printLabel, attach, write, read, nfcVerify, packagingDone, activate}
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    let onPlacement:(Int)->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var page:Page = .identity
    @State private var attached=false
    @State private var temporaryMode=false
    @State private var qrProof:URL?
    @State private var nfcProof:URL?
    @State private var expected:URL?
    @State private var proof:URL?
    @State private var awaitingWrite=false
    @State private var pendingVerifiedWrite:URL?
    @State private var writeServerID:String?
    @State private var writeCarrierID:String?
    @State private var writeEpoch:Int?
    @State private var awaitingRead=false
    @State private var camera=false
    @State private var cameraResult:String?
    @State private var working=false
    @State private var message=""
    @State private var progressText=""
    @State private var replacementSheet=false
    @State private var autoResumeMark:PendingCarrierEdit?
    @State private var autoRecoveryAttempted:String?
    @State private var autoChecking=false
    private var ownJobs:[PendingCarrierEdit]{model.onlineCarrierEdits.filter{$0.operation.fillID==input.spoolID}}
    private var hasOwnPending:Bool{!ownJobs.isEmpty}
    private var carrier:Carrier? {model.carriers?.carriers.first(where:{$0.currentFillID==input.spoolID})}
    private var url:URL? {guard existingIdentityMatches,input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    private var existingIdentityMatches:Bool {
        input.origin==model.origin && (input.expectedRowIdentity==nil || model.mobileRow(input.spoolID)?.rowIdentity==input.expectedRowIdentity) && GuidedFinishPolicy.existingIdentityMatches(expectedServerID:input.expectedServerID,expectedCarrierID:input.expectedCarrierID,expectedEpoch:input.expectedEpoch,expectedFillID:input.spoolID,currentServerID:model.verifiedServerID,currentCarrier:carrier)
    }
    private var definiteIdentityMismatch:Bool {
        if input.origin != model.origin{return true}
        guard let expectedID=input.expectedCarrierID else{return false}
        if let sid=model.verifiedServerID,sid != input.expectedServerID{return true}
        guard model.freshPhysical else{return false}
        guard let c=carrier else{return true}
        return c.id != expectedID || c.epoch != input.expectedEpoch || c.currentFillID != input.spoolID
    }
    private var autoRecoveryKey:String? {
        guard scenePhase == .active,!working,input.origin==model.origin,let job=ownJobs.first,ownJobs.count==1,
              job.status == .uncertain,(job.matchedReceipt != nil || job.operation.action == .markPackaging) else{return nil}
        return job.id
    }
    private var packaged:Bool{carrier?.isPackagingFoil==true}
    private var allowedTagRead:Bool{attached && !temporaryMode}
    private var allowedQRCodeRead:Bool{allowedTagRead || (temporaryMode && packaged && carrier?.active==false)}
    private var spool:Spool? {model.stock.first(where:{$0.id==input.spoolID})}
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
                if let c=carrier{Text(c.id).font(.caption.monospaced())}
                if input.origin != model.origin {Text("Server gewechselt. Vorgang neu starten.")}
                else if !existingIdentityMatches {Text("Rolle oder Etikett nicht mehr eindeutig. Serverstand neu prüfen. Nichts geändert.").foregroundStyle(.orange);Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)}
                else if hasOwnPending {recovery}
                else if carrier?.active==true {Text("Träger bereits aktiv.").font(.title2.bold());big("Standort wählen"){onPlacement(input.spoolID)}}
                else {question.disabled(working)}
                if working || autoChecking{ProgressView(autoChecking ? "Bestandsbestätigung wird automatisch gelesen":(progressText.isEmpty ? "Serverstand wird geprüft …":progressText))}
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
                if carrier != nil,carrier?.active==false,url==nil,!working{Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy)}
                if !model.onlineCarrierEdits.isEmpty && !hasOwnPending{Text("Ein anderer Trägervorgang ist offen. Bitte im Menü prüfen.").font(.caption).fixedSize(horizontal:false,vertical:true)}
                if page != .packagingDone,existingIdentityMatches{Button("Später abschließen"){nfc.cancel();onPlacement(input.spoolID)}.buttonStyle(.bordered).disabled(working || autoChecking || hasOwnPending)}
            }.padding(20)}.navigationTitle("Rolle etikettieren").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(working)}}
        }.onAppear{if carrier != nil{page = .attach}}
        .task(id:autoRecoveryKey){await autoRecoverReadback()}
        .onChange(of:scenePhase){phase in
            if phase == .background{autoRecoveryAttempted=nil;nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;expected=nil;proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;page = .attach}
            else if phase == .active{resumePackagingReadback();advanceVerifiedWriteIfReady()}
        }
        .onChange(of:existingIdentityMatches){matches in
            guard !matches else{resumePackagingReadback();advanceVerifiedWriteIfReady();return}
            guard definiteIdentityMismatch else{return}
            nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;camera=false;cameraResult=nil;expected=nil
            proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;autoResumeMark=nil;page = .attach
        }
        .onChange(of:hasOwnPending){pending in
            if pending,let job=ownJobs.first,job.operation.action == .markPackaging{autoResumeMark=job}
            else{resumePackagingReadback()}
        }
        .onChange(of:model.dataMutationBusy){_ in resumePackagingReadback()}
        .onChange(of:model.busy){_ in resumePackagingReadback()}
        .onChange(of:working){_ in resumePackagingReadback()}
        .onChange(of:url){_ in advanceVerifiedWriteIfReady()}
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}.receive(on:DispatchQueue.main)){value in
            guard awaitingWrite,allowedTagRead,value==expected else{return}
            pendingVerifiedWrite=value;advanceVerifiedWriteIfReady()
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard existingIdentityMatches,awaitingRead,allowedTagRead,let e=expected else{return};awaitingRead=false
            accept(raw,e,cameraEvidence:false)
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraResult,let e=expected{cameraResult=nil;accept(raw,e,cameraEvidence:true)}}){CodeScanner{raw in cameraResult=raw;camera=false}}
        .sheet(isPresented:$replacementSheet){
            if let c=carrier,let identity=FoilReplacementPolicy.identity(c){NativeBatchLabels(model:model,replacementMode:true,replacementSeed:identity)}
        }
        .interactiveDismissDisabled(working)
        .onDisappear{nfc.cancel()}
    }
    @ViewBuilder private var question:some View {
        switch page {
        case .identity:
            Text("Eigene Rolle etikettieren?").font(.largeTitle.bold())
            Text("Nur für eine eigene physische Rolle, keine Refill-Packung und kein geschützter Original-RFID. Es wird genau eine dauerhafte HC-ID ausgegeben.")
            big("Eigene Rolle bestätigen und HC ausgeben"){issue()}.disabled(!model.canStartCarrier(spoolID:input.spoolID) || working)
        case .printLabel:
            Text("QR-Sticker derselben ID").font(.title2.bold())
            if let u=url{NativeQRLabel(url:u)}
            big("Weiter: Etikett anbringen"){page = .attach}
        case .attach:
            Text("Wo klebt der QR-Sticker?").font(.largeTitle.bold())
            Text("Dauerhaft auf die echte Rolle kleben. Auf Verpackungsfolie bleibt dieselbe HC-ID inaktiv; vorerst nur der QR-Code. Beschädigten alten Sticker entfernen.")
            if packaged{
                Text("Verpackungsfolie zentral gespeichert · noch nicht aktiviert.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                Text("Beim Auspacken vorhandenen Sticker auf die echte Rolle übertragen, falls er unbeschädigt ist. Sonst einen Ersatz mit exakt derselben HC-ID drucken und anbringen. Alten QR auf der Folie entfernen oder die Folie entsorgen.").font(.callout).fixedSize(horizontal:false,vertical:true)
                Button("Ersatzetikett derselben HC-ID drucken"){replacementSheet=true}.buttonStyle(.bordered).disabled(url==nil || working)
                Text("Diese Rolle ist automatisch im separaten Ersatzetiketten-Bogen vorgemerkt. Ein Ausdruck allein aktiviert nichts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let c=carrier {
                big(packaged ? "Noch auf Folie – Etikett prüfen":"Auf der Verpackungsfolie (noch eingeschweißt)"){if packaged{startTemporary()}else{mark(c)}}.disabled(url==nil || working || (!packaged && !model.canMarkPackaging(c)))
                if !packaged,model.carriers?.carrierAttachmentPolicy?.valid != true{Text("Server unterstützt Verpackungsstatus noch nicht. Träger bleibt inaktiv.").font(.caption)}
            }
            big(packaged ? "Ausgepackt – dauerhaft angebracht":"Direkt auf der Rolle (dauerhaft)"){attached=true;temporaryMode=false;proof=nil;qrProof=nil;nfcProof=nil;page = .write}.disabled(url==nil || working)
            Button("QR derselben ID nachdrucken / anzeigen"){page = .printLabel}.buttonStyle(.bordered).disabled(url==nil)
        case .write:
            if temporaryMode{
                Text("Verpackungsfolie: nur QR-Code").font(.largeTitle.bold())
                big("QR mit Kamera prüfen"){page = .read}
            }else{
                Text("NFC beschreiben?").font(.largeTitle.bold())
                Text("Nur eigener leerer oder bereits exakt passender HC-Tag. Halte den Aufkleber erst an, wenn das iPhone die NFC-Leseanzeige öffnet. Wenn iOS außerhalb der Leseanzeige eine Website anbietet, nicht öffnen. Fremde Inhalte werden nicht überschrieben.")
                big("Eigenen NFC prüfen / schreiben"){startWrite(false)}.disabled(url==nil || !allowedTagRead || !NFCController.available || working || pendingVerifiedWrite != nil)
                Button("Eigenen passenden Tag erneut beschreiben"){startWrite(true)}.buttonStyle(.bordered).disabled(url==nil || !allowedTagRead || !NFCController.available || working || pendingVerifiedWrite != nil)
                Text(nfc.status).font(.caption)
                if pendingVerifiedWrite != nil{ProgressView("NFC stimmt. Serverstand wird geprüft.");Button("Bestätigung prüfen"){Task{await model.refresh(allowReplay:false);advanceVerifiedWriteIfReady()}}.buttonStyle(.bordered).disabled(model.busy || model.mutationBusy || model.dataMutationBusy)}
                Button("Nur QR verwenden"){nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;page = .read}.buttonStyle(.bordered)
            }
        case .read:
            Text(temporaryMode ? "Etikett auf Folie prüfen":"Aufgeklebtes Etikett prüfen").font(.largeTitle.bold())
            if temporaryMode{
                Text("Nur den QR-Code auf der Verpackungsfolie scannen. Kein NFC und keine Aktivierung vor dem Auspacken.")
            }else{
                Text(packaged ? "Scanne zuerst den dauerhaft angebrachten HC-QR. Danach kannst du denselben NFC separat prüfen.":"Scanne jetzt den tatsächlich angebrachten HC-QR oder lies dessen NFC. Nur exakt diese HC-ID gilt.")
            }
            big("QR mit Kamera prüfen"){nfc.cancel();awaitingRead=false;proof=nil;expected=url;cameraResult=nil;camera=true}.disabled(url==nil || !allowedQRCodeRead)
            if !temporaryMode{
                if !packaged{Button("NFC erneut lesen"){nfc.cancel();proof=nil;expected=url;awaitingRead=true;nfc.read(requireURI:true)}.buttonStyle(.bordered).disabled(url==nil || !allowedTagRead || !NFCController.available)}
                Button("NFC erneut schreiben"){page = .write}.buttonStyle(.bordered).disabled(!allowedTagRead)
                Text(nfc.status).font(.caption)
            }
        case .nfcVerify:
            Text("Dauerhaften NFC prüfen?").font(.largeTitle.bold())
            Text("Der auf der Rolle angebrachte QR wurde exakt gelesen. Wenn ein NFC vorhanden ist, lies jetzt denselben NFC am endgültigen Ort. QR allein bleibt möglich.")
            big("NFC am endgültigen Ort lesen"){nfc.cancel();nfcProof=nil;proof=nil;expected=url;awaitingRead=true;nfc.read(requireURI:true)}.disabled(url==nil || !attached || !NFCController.available)
            Text(nfc.status).font(.caption)
            Button("Nur QR, ohne NFC bestätigen"){nfc.cancel();awaitingRead=false;nfcProof=nil;proof=qrProof;page = .activate}.buttonStyle(.bordered).disabled(qrProof==nil)
        case .packagingDone:
            Label("Verpackungsfolie gespeichert",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
            Text("QR-Code wurde lokal exakt gelesen. Dieselbe HC-ID bleibt inaktiv. NFC erst nach dem Auspacken optional hinzufügen. Beim Auspacken vorhandenen Sticker auf die echte Rolle übertragen oder einen Ersatz derselben HC-ID aus dem Ersatzetiketten-Bogen verwenden. Alte Folie entfernen, danach den dauerhaft angebrachten QR neu prüfen.").fixedSize(horizontal:false,vertical:true)
            Button("Ersatzetikett vorbereiten"){replacementSheet=true}.buttonStyle(.bordered).disabled(url==nil || working)
            big("Weiter zum Lagerort"){nfc.cancel();onPlacement(input.spoolID)}
        case .activate:
            Text("Träger aktivieren?").font(.largeTitle.bold())
            Text("Das aufgeklebte Etikett wurde exakt gelesen. Bestätige jetzt die dauerhafte Befestigung an genau dieser Rolle.")
            big("Ja, diese Rolle aktivieren"){activate()}.disabled(!attached || temporaryMode || proof==nil || proof != url || (packaged && qrProof != url) || working || model.carriers?.poolActivationPermitted != true)
            if model.carriers?.poolActivationPermitted != true{Text("Aktivierungslimit des Servers erreicht. Der Träger bleibt inaktiv.").font(.caption).foregroundStyle(.orange)}
        }
    }
    private func big(_ title:String,action:@escaping()->Void)->some View {Button(action:action){Text(title).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func issue(){guard !working,input.expectedCarrierID==nil,carrier==nil,model.canStartCarrier(spoolID:input.spoolID),input.origin==model.origin else{return};working=true
        Task{await model.issueCarrier(spoolID:input.spoolID,confirmed:true);working=false
            if carrier != nil,model.onlineCarrierEdits.isEmpty,model.verifiedServerID != nil{page = .printLabel}else{message=model.mutationStatus}}
    }
    private func startTemporary(){
        guard existingIdentityMatches,packaged,carrier?.active==false,!hasOwnPending,url != nil else{return}
        nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;expected=nil;autoResumeMark=nil
        temporaryMode=true;attached=false;proof=nil;qrProof=nil;nfcProof=nil;message="";page = .read
    }
    private func sameCurrentCarrier(_ c:Carrier,serverID:String)->Bool {
        guard existingIdentityMatches,input.origin==model.origin,model.verifiedServerID==serverID,let current=carrier else{return false}
        return current.id==c.id && current.epoch==c.epoch && current.currentFillID==c.currentFillID && current.currentFillID==input.spoolID && !current.active
    }
    private func holdStaleAttachment(){
        working=false;nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;camera=false;cameraResult=nil;expected=nil
        proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;page = .attach
        message="Rolle oder Verpackungszustand hat sich geändert. Bitte erneut prüfen. Nichts gesendet."
    }
    private func mark(_ c:Carrier){
        guard scenePhase == .active,existingIdentityMatches,!working,input.origin==model.origin,let sid=model.verifiedServerID,model.canMarkPackaging(c) else{return}
        working=true;progressText="Verpackungsfolie wird zentral bestätigt …";message=""
        Task{
            guard scenePhase == .active,sameCurrentCarrier(c,serverID:sid),model.canMarkPackaging(c) else{holdStaleAttachment();return}
            await model.markPackaging(c,confirmed:true);working=false
            if existingIdentityMatches,input.origin==model.origin,model.verifiedServerID==sid,let current=carrier,current.id==c.id,
               current.currentFillID==input.spoolID,current.epoch==c.epoch,current.isPackagingFoil,!current.active,
               model.onlineCarrierEdits.isEmpty{startTemporary()}else{message=model.mutationStatus}
        }
    }
    private func advanceVerifiedWriteIfReady(){
        guard awaitingWrite,allowedTagRead,let value=pendingVerifiedWrite,value==expected else{return}
        // Busy/readback is temporary, not a failed NFC read. This advances UI only, never activation.
        guard existingIdentityMatches,GuidedFinishPolicy.canAdvanceVerifiedWrite(value:value,expected:expected,currentURL:url,foreground:scenePhase == .active,attached:allowedTagRead,expectedServerID:writeServerID,expectedCarrierID:writeCarrierID,expectedEpoch:writeEpoch,fillID:input.spoolID,currentServerID:model.verifiedServerID,carrier:carrier) else{return}
        pendingVerifiedWrite=nil;awaitingWrite=false;proof=nil;page = .read
        message="NFC mit derselben HC-ID verifiziert. Jetzt auf der Rolle erneut prüfen."
    }
    private func startWrite(_ rewrite:Bool){guard scenePhase == .active,existingIdentityMatches,allowedTagRead,let e=url,let c=carrier,let sid=model.verifiedServerID else{return};nfc.cancel();pendingVerifiedWrite=nil;writeServerID=sid;writeCarrierID=c.id;writeEpoch=c.epoch;expected=e;proof=nil;qrProof=nil;nfcProof=nil;awaitingRead=false;awaitingWrite=true;nfc.write(e,rewriteOwnMatching:rewrite)}
    private func accept(_ raw:String,_ e:URL,cameraEvidence:Bool){
        guard existingIdentityMatches,url==e else{proof=nil;qrProof=nil;nfcProof=nil;return}
        if temporaryMode{
            guard GuidedFinishPolicy.temporaryFoilQRVerified(raw:raw,expected:e,current:url,packaged:packaged,active:carrier?.active != false,cameraEvidence:cameraEvidence) else{
                proof=nil;message="Nur den exakten QR-Code auf der Folie mit der Kamera prüfen.";return
            }
            page = .packagingDone;message="Exakter QR auf Folie gelesen; Träger bleibt inaktiv.";return
        }
        guard GuidedFinishPolicy.exactAttachment(raw:raw,expected:e,current:url,attached:allowedTagRead) else{proof=nil;message="Nicht die erwartete HC-ID. Bitte denselben Sticker prüfen.";return}
        if packaged && attached {
            if cameraEvidence{qrProof=e;nfcProof=nil;page = .nfcVerify;message="Dauerhafter QR exakt gelesen."}
            else if qrProof==e{nfcProof=e;proof=e;page = .activate;message="Dauerhafter NFC exakt gelesen."}
            return
        }
        proof=e;page = .activate;message="Exakte HC-ID gelesen."
    }
    private func activate(){
        guard scenePhase == .active,existingIdentityMatches,!working,attached,!temporaryMode,let sid=model.verifiedServerID,let c=carrier,let scanned=proof,scanned==url,model.carriers?.poolActivationPermitted==true else{return}
        let wasPackaged=packaged,capturedQR=qrProof,capturedNFC=nfcProof
        working=true
        Task{
            guard scenePhase == .active,sameCurrentCarrier(c,serverID:sid),attached,!temporaryMode,proof==scanned,url==scanned,packaged==wasPackaged,
                  qrProof==capturedQR,nfcProof==capturedNFC,(!wasPackaged || capturedQR==scanned),model.carriers?.poolActivationPermitted==true else{holdStaleAttachment();return}
            if wasPackaged{await model.activatePackaged(c,qr:capturedQR,nfc:capturedNFC,confirmed:true)}
            else{await model.activateCarrier(c,verified:scanned,confirmed:attached)}
            working=false
            if existingIdentityMatches,input.origin==model.origin,model.verifiedServerID==sid,model.onlineCarrierEdits.isEmpty,
               model.carriers?.carriers.contains(where:{$0.id==c.id && $0.epoch==c.epoch && $0.currentFillID==input.spoolID && $0.active})==true{onPlacement(input.spoolID)}
            else{message=model.mutationStatus}
        }
    }
    private func autoRecoverReadback() async {
        guard let key=autoRecoveryKey,autoRecoveryAttempted != key,let job=ownJobs.first,job.id==key else{return}
        autoRecoveryAttempted=key;autoChecking=true
        if job.operation.action == .markPackaging{autoResumeMark=job}
        defer{autoChecking=false;resumePackagingReadback()}
        // A refresh, initial mark or another operation can still be finishing. Wait quietly, not indefinitely.
        for _ in 0..<8 {
            guard !Task.isCancelled,scenePhase == .active,input.origin==model.origin,!definiteIdentityMismatch else{return}
            guard ownJobs.contains(where:{$0.id==job.id && $0.operation==job.operation}) else{return}
            if !model.dataMutationBusy,!model.mutationBusy,!model.busy {
                await model.recheckCarrierReadOnly(job)
                if ownJobs.contains(where:{$0.id==job.id}){message=model.mutationStatus}
                return
            }
            try? await Task.sleep(nanoseconds:500_000_000)
        }
        message="Bestandsprüfung wartet auf einen laufenden Vorgang. Keine neue Anfrage gesendet."
    }
    private func resumePackagingReadback(){
        guard scenePhase == .active,!hasOwnPending,!working,!model.dataMutationBusy,!model.busy,
              existingIdentityMatches,let job=autoResumeMark,input.origin==model.origin,model.verifiedServerID==job.serverID,
              let c=carrier,c.isPackagingFoil,!c.active,c.id==job.operation.carrierRef,c.currentFillID==job.operation.fillID,
              c.epoch==job.operation.epoch,c.packagingFoil?.operationID==job.id,url != nil else{return}
        startTemporary()
    }
    private func recover(_ job:PendingCarrierEdit,readOnly:Bool) async {
        guard existingIdentityMatches,!working,!autoChecking,input.origin==model.origin,job.operation.fillID==input.spoolID else{return}
        working=true;progressText="Derselbe Vorgang wird geprüft …";message=""
        if readOnly{await model.recheckCarrierReadOnly(job)}
        else{
            if model.verifiedServerID==nil{await model.refresh(allowReplay:false)}
            guard existingIdentityMatches,job.origin==model.origin,model.verifiedServerID==job.serverID,
                  model.onlineCarrierEdits.contains(where:{$0.id==job.id && $0.operation==job.operation}) else{working=false;return}
            await model.retryCarrier(job)
        }
        working=false
        guard existingIdentityMatches,input.origin==model.origin,!hasOwnPending,model.verifiedServerID != nil else{message=model.mutationStatus;return}
        message=""
        switch job.operation.action {
        case .markPackaging:
            if model.verifiedServerID==job.serverID,let c=carrier,c.isPackagingFoil,!c.active,
               c.id==job.operation.carrierRef,c.currentFillID==job.operation.fillID,c.epoch==job.operation.epoch,
               c.packagingFoil?.operationID==job.id{startTemporary()}
            else{message="Verpackungsstatus nicht exakt zurückgelesen. Denselben QR und dieselbe Rolle prüfen."}
        case .issue:if carrier != nil{page = .printLabel}
        case .activate,.activatePackaged:
            if let c=carrier,c.active,c.id==job.operation.carrierRef,c.epoch==job.operation.epoch{onPlacement(input.spoolID)}
        }
    }
    private var recovery:some View {VStack(alignment:.leading,spacing:10){
        Text("Serverbestätigung wird geprüft").font(.title2.bold()).fixedSize(horizontal:false,vertical:true)
        Text("Dieselbe HC-ID bleibt erhalten. Keine zweite Etiketten- oder Aktivierungsanfrage.").font(.caption).fixedSize(horizontal:false,vertical:true)
        ForEach(ownJobs){job in
            if job.status == .uncertain{
                if job.matchedReceipt != nil{Text("Serverantwort erhalten. Bestandsabgleich noch offen.").font(.caption).fixedSize(horizontal:false,vertical:true)}
                if job.matchedReceipt != nil{big("Bestandsprüfung erneut lesen"){Task{await recover(job,readOnly:true)}}.disabled(working || autoChecking)}
                else if job.operation.action == .activate || job.operation.action == .activatePackaged {
                    big("Nur Serverstand prüfen"){Task{await recover(job,readOnly:true)}}.disabled(working)
                    if job.matchedReceipt==nil{Button("Dauerhaft angebracht: Originalaktivierung prüfen"){Task{await recover(job,readOnly:false)}}.buttonStyle(.bordered).disabled(working)}
                }else{big("Denselben Vorgang online prüfen"){Task{await recover(job,readOnly:false)}}.disabled(working)}
            }else{Button("Abgelehnten Vorgang abschließen"){model.discardCarrierConflict(job);message="Serverstand prüfen und erneut bestätigen."}.buttonStyle(.bordered).disabled(working)}
        }
    }}
}
