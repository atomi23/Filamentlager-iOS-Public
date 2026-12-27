import SwiftUI
import Combine
import UIKit

@MainActor struct GuidedCarrierFinish:View {
    enum Page:Equatable {case identity, printLabel, attach, write, read, nfcVerify, packagingDone, activate}
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    var initialAttachedProof:Binding<InitialAttachedQRProof?>?=nil
    @State private var reusedProofDeadline:TimeInterval?
    var onUnpackReplacement:((AliasUnpackInput)->Void)?=nil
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
    @State private var pendingReadRaw:String?
    @State private var pendingReadCamera=false
    @State private var readPin:CarrierSetupInput?
    @State private var writeServerID:String?
    @State private var writeCarrierID:String?
    @State private var writeEpoch:Int?
    @State private var awaitingRead=false
    @State private var camera=false
    @State private var cameraResult:String?
    @State private var working=false
    @State private var refreshingServer=false
    @State private var message=""
    @State private var progressText=""
    @State private var replacementSheet=false
    @State private var autoResumeMark:PendingCarrierEdit?
    @State private var autoRecoveryAttempted:String?
    @State private var autoChecking=false
    private var ownJobs:[PendingCarrierEdit]{model.onlineCarrierEdits.filter{$0.operation.fillID==input.spoolID}}
    private var hasOwnPending:Bool{!ownJobs.isEmpty}
    @State private var bound:CarrierSetupInput?
    private var pin:CarrierSetupInput {bound ?? input}
    private var carrier:Carrier? {
        let all=model.carriers?.carriers.filter{$0.currentFillID==input.spoolID} ?? []
        return all.count==1 ? all.first:nil
    }
    private func bindCurrent(){
        guard bound==nil,input.origin==model.origin,let sid=model.verifiedServerID,
              let row=model.mobileRow(input.spoolID),input.expectedServerID==nil || input.expectedServerID==sid,
              input.expectedRowIdentity==nil || input.expectedRowIdentity==row.rowIdentity else{return}
        if let c=carrier {
            guard input.expectedCarrierID==nil || (input.expectedCarrierID==c.id && input.expectedEpoch==c.epoch) else{return}
            bound=CarrierSetupInput(origin:input.origin,spoolID:input.spoolID,expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:sid,expectedRowIdentity:row.rowIdentity)
            if page == .identity {page = .attach}
        }
    }
    private var url:URL? {guard existingIdentityMatches,input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    private var existingIdentityMatches:Bool {
        guard input.origin==model.origin,model.verifiedServerID != nil,let row=model.mobileRow(input.spoolID),
              pin.expectedRowIdentity==nil || row.rowIdentity==pin.expectedRowIdentity else{return false}
        return GuidedFinishPolicy.existingIdentityMatches(expectedServerID:pin.expectedServerID,expectedCarrierID:pin.expectedCarrierID,expectedEpoch:pin.expectedEpoch,expectedFillID:input.spoolID,currentServerID:model.verifiedServerID,currentCarrier:carrier)
    }
    private var definiteIdentityMismatch:Bool {
        if input.origin != model.origin{return true}
        guard let sid=model.verifiedServerID else{return false}
        if let expected=pin.expectedServerID,expected != sid{return true}
        if let row=pin.expectedRowIdentity,model.mobileRow(input.spoolID)?.rowIdentity != row{return true}
        if (model.carriers?.carriers.filter{$0.currentFillID==input.spoolID}.count ?? 0)>1{return true}
        if let c=carrier, c.epoch<=0 || model.carriers?.carriers.filter({$0.id==c.id}).count != 1{return true}
        if ownJobs.contains(where:{$0.serverID != sid}){return true}
        guard let expectedID=pin.expectedCarrierID else{return false}
        return carrier?.id != expectedID || carrier?.epoch != pin.expectedEpoch || carrier?.currentFillID != input.spoolID
    }
    private var route:CarrierFinishRoute {
        CarrierFinishRoute.resolve(changed:definiteIdentityMismatch,
            busy:working || autoChecking || refreshingServer || model.busy || model.mutationBusy || model.dataMutationBusy,
            verified:existingIdentityMatches && (carrier==nil || pin.expectedCarrierID != nil),
            ownPending:hasOwnPending,active:carrier?.active,
            permitted:carrier==nil ? model.canStartCarrier(spoolID:input.spoolID):url != nil)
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
    private func refreshServer() {
        guard !refreshingServer,!working,!model.busy,!model.dataMutationBusy,!model.mutationBusy else{return}
        refreshingServer=true
        Task {await model.userRefresh();bindCurrent();refreshingServer=false;advanceVerifiedWriteIfReady()}
    }
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
                switch route {
                case .changed:
                    Text("Server, Rolle oder Etikett hat gewechselt. Schließe diese Ansicht und scanne den Aufkleber der Rolle erneut.").foregroundStyle(.orange)
                case .waiting:
                    ProgressView(progressText.isEmpty ? "Serverstand wird geprüft …":progressText)
                case .refresh:
                    Text("Für diese Rolle fehlt ein aktueller Serverstand. Die Zuordnung bleibt erhalten.")
                    big("Serverstand aktualisieren",action:refreshServer)
                case .recovery: recovery
                case .storage:
                    Text("Eigenes Etikett erkannt. Die Rolle ist aktiv.").font(.title2.bold())
                    big("Weiter zum Lagerort"){guard route == .storage else{return};nfc.cancel();onPlacement(input.spoolID)}
                case .restricted:
                    Text("Etikett derzeit nicht freigegeben. Offene Vorgänge im Menü prüfen. Der Lagerort kann unabhängig geprüft werden.")
                    big("Zum Lagerort"){nfc.cancel();onPlacement(input.spoolID)}
                case .attachment,.issue:
                    question
                    if page != .packagingDone {
                        Button("Ohne Aktivierung zum Lagerort"){nfc.cancel();onPlacement(input.spoolID)}.buttonStyle(.bordered)
                    }
                }
                if pendingReadRaw != nil{ProgressView("Etikett gelesen. Aktuelle Rollenidentität wird geprüft.")}
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
            }.padding(20)}.navigationTitle("Rolle etikettieren").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(working)}}
        }.onAppear{bindCurrent();consumeInitialAttachedProof(.direct)}
        .onChange(of:model.verifiedServerID){_ in bindCurrent()}
        .onChange(of:carrier?.id){_ in bindCurrent()}
        .task(id:autoRecoveryKey){await autoRecoverReadback()}
        .onChange(of:scenePhase){phase in
            if phase == .background{initialAttachedProof?.wrappedValue=nil;reusedProofDeadline=nil;autoRecoveryAttempted=nil;nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;pendingReadRaw=nil;readPin=nil;expected=nil;proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;page = .attach}
            else if phase == .active{resumePackagingReadback();advanceVerifiedWriteIfReady();advanceAttachmentReadIfReady();consumeInitialAttachedProof(.direct)}
        }
        .onChange(of:existingIdentityMatches){matches in if matches{resumePackagingReadback();advanceVerifiedWriteIfReady()}}
        .onChange(of:definiteIdentityMismatch){changed in
            guard changed else{return}
            initialAttachedProof?.wrappedValue=nil;reusedProofDeadline=nil
            nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;pendingReadRaw=nil;readPin=nil;camera=false;cameraResult=nil;expected=nil
            proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;autoResumeMark=nil;page = .attach
        }
        .onChange(of:hasOwnPending){pending in
            if pending,let job=ownJobs.first,job.operation.action == .markPackaging{autoResumeMark=job}
            else{resumePackagingReadback()}
        }
        .onChange(of:model.dataMutationBusy){_ in resumePackagingReadback()}
        .onChange(of:model.busy){_ in resumePackagingReadback()}
        .onChange(of:working){_ in resumePackagingReadback()}
        .onChange(of:url){_ in advanceVerifiedWriteIfReady();advanceAttachmentReadIfReady();consumeInitialAttachedProof(.direct)}
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}.receive(on:DispatchQueue.main)){value in
            guard awaitingWrite,allowedTagRead,value==expected else{return}
            pendingVerifiedWrite=value;advanceVerifiedWriteIfReady()
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingRead,allowedTagRead,let e=expected else{return};awaitingRead=false
            queueAttachmentRead(raw,e,cameraEvidence:false)
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraResult,let e=expected{cameraResult=nil;queueAttachmentRead(raw,e,cameraEvidence:true)}}){CodeScanner{raw in cameraResult=raw;camera=false}}
        .sheet(isPresented:$replacementSheet){
            if let c=carrier,let identity=FoilReplacementPolicy.identity(c){NativeBatchLabels(model:model,replacementMode:true,replacementSeed:identity)}
        }
        .interactiveDismissDisabled(working)
        .onDisappear{initialAttachedProof?.wrappedValue=nil;if reusedProofDeadline != nil{proof=nil;qrProof=nil;nfcProof=nil};reusedProofDeadline=nil;nfc.cancel()}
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
            if validInitialAttachedProof(.foil),!packaged,let c=carrier {
                Text("QR auf Verpackungsfolie bereits gescannt").font(.title2.bold())
                Text("Bestätige die Folie für genau diese Rolle. NFC bleibt deaktiviert.")
                big("Folie bestätigen"){guard validInitialAttachedProof(.foil) else{initialAttachedProof?.wrappedValue=nil;return};mark(c)}.disabled(working || !model.canMarkPackaging(c))
                Button("Aufkleberposition erneut prüfen"){initialAttachedProof?.wrappedValue=nil}.buttonStyle(.bordered)
            }else{
            Text("Wo klebt der QR-Sticker?").font(.largeTitle.bold())
            Text("Dauerhaft auf die echte Rolle kleben. Auf Verpackungsfolie bleibt dieselbe HC-ID inaktiv; vorerst nur der QR-Code. Beschädigten alten Sticker entfernen.")
            if packaged{
                Text("Verpackungsfolie zentral gespeichert · noch nicht aktiviert.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                Text("Beim Auspacken vorhandenen Sticker auf die echte Rolle übertragen, falls er unbeschädigt ist. Sonst einen Ersatz mit exakt derselben HC-ID drucken und anbringen. Alten QR auf der Folie entfernen oder die Folie entsorgen.").font(.callout).fixedSize(horizontal:false,vertical:true)
                Button("Ersatzetikett derselben HC-ID drucken"){replacementSheet=true}.buttonStyle(.bordered).disabled(url==nil || working)
                Text("Diese Rolle ist automatisch im separaten Ersatzetiketten-Bogen vorgemerkt. Ein Ausdruck allein aktiviert nichts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if let c=carrier {
                if packaged,let action=onUnpackReplacement,let unpack=model.aliasUnpackInput(spoolID:input.spoolID),unpack.serverID==pin.expectedServerID,unpack.rowIdentity==pin.expectedRowIdentity,unpack.stableID==pin.expectedCarrierID,unpack.epoch==pin.expectedEpoch {
                    big("Ausgepackt - neuen Sticker"){nfc.cancel();action(unpack)}.disabled(working)
                }
                big(packaged ? "Noch auf Folie – Etikett prüfen":"Auf der Verpackungsfolie (noch eingeschweißt)"){initialAttachedProof?.wrappedValue=nil;if packaged{startTemporary()}else{mark(c)}}.disabled(url==nil || working || (!packaged && !model.canMarkPackaging(c)))
                if !packaged,model.carriers?.carrierAttachmentPolicy?.valid != true{Text("Server unterstützt Verpackungsstatus noch nicht. Träger bleibt inaktiv.").font(.caption)}
            }
            big(packaged ? "Ausgepackt - gleiche HC-ID angebracht":"Direkt auf der Rolle (dauerhaft)"){initialAttachedProof?.wrappedValue=nil;reusedProofDeadline=nil;attached=true;temporaryMode=false;proof=nil;qrProof=nil;nfcProof=nil;page = .read}.disabled(url==nil || working)
            Button("QR derselben ID nachdrucken / anzeigen"){page = .printLabel}.buttonStyle(.bordered).disabled(url==nil)
            }
        case .write:
            if temporaryMode{
                Text("Verpackungsfolie: nur QR-Code").font(.largeTitle.bold())
                big("QR mit Kamera prüfen"){page = .read}
            }else{
                Text("NFC beschreiben?").font(.largeTitle.bold())
                Text("Nur eigener leerer oder bereits exakt passender HC-Tag. Halte den Aufkleber erst an, wenn das iPhone die NFC-Leseanzeige öffnet. Wenn iOS außerhalb der Leseanzeige eine Website anbietet, nicht öffnen. Fremde Inhalte werden nicht überschrieben.")
                big("Eigenen leeren NFC beschreiben / vorhandenen prüfen"){startWrite(false)}.disabled(url==nil || !allowedTagRead || !NFCController.available || working || pendingVerifiedWrite != nil)
                DisclosureGroup("Erweitert: vorhandenen NFC erneut beschreiben"){Button("Nur vorhandenen exakt passenden NFC erneut beschreiben"){startWrite(true)}.buttonStyle(.bordered).disabled(url==nil || !allowedTagRead || !NFCController.available || working || pendingVerifiedWrite != nil)}
                Text(nfc.status).font(.caption)
                if pendingVerifiedWrite != nil{ProgressView("NFC stimmt. Serverstand wird geprüft.");Button("Bestätigung prüfen"){Task{await model.refresh(allowReplay:false);advanceVerifiedWriteIfReady()}}.buttonStyle(.bordered).disabled(model.busy || model.mutationBusy || model.dataMutationBusy)}
                Button("Ohne NFC weiter"){nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;if qrProof==url,qrProof != nil,allowedTagRead{proof=qrProof;nfcProof=nil;page = .activate}else{page = .read}}.buttonStyle(.bordered)
            }
        case .read:
            Text(temporaryMode ? "Etikett auf Folie prüfen":"Aufgeklebtes Etikett prüfen").font(.largeTitle.bold())
            if temporaryMode{
                Text("Nur den QR-Code auf der Verpackungsfolie scannen. Kein NFC und keine Aktivierung vor dem Auspacken.")
            }else{
                Text(packaged ? "Scanne zuerst den dauerhaft angebrachten HC-QR. Danach kannst du denselben NFC separat prüfen.":"Scanne jetzt den tatsächlich angebrachten HC-QR oder lies dessen NFC. Nur exakt diese HC-ID gilt.")
            }
            big("QR mit Kamera prüfen"){nfc.cancel();awaitingRead=false;proof=nil;qrProof=nil;nfcProof=nil;pendingReadRaw=nil;readPin=pin;expected=url;cameraResult=nil;camera=true}.disabled(url==nil || !allowedQRCodeRead)
            if !temporaryMode{
                if !packaged{Button("Optional NFC lesen"){nfc.cancel();proof=nil;pendingReadRaw=nil;readPin=pin;expected=url;awaitingRead=true;nfc.read(requireURI:true)}.buttonStyle(.bordered).disabled(url==nil || !allowedTagRead || !NFCController.available)}
                Text(nfc.status).font(.caption)
            }
        case .nfcVerify:
            Text("Eigenen NFC beschreiben?").font(.largeTitle.bold())
            Text("QR auf der Rolle geprüft. NFC ist freiwillig; dieselbe Rolle bleibt erhalten.")
            big("NFC beschreiben"){page = .write}.disabled(url==nil || qrProof != url || !allowedTagRead || !NFCController.available || working)
            Button("Vorhandenen NFC am endgültigen Ort prüfen"){nfc.cancel();nfcProof=nil;proof=nil;pendingReadRaw=nil;readPin=pin;expected=url;awaitingRead=true;nfc.read(requireURI:true)}.buttonStyle(.bordered).disabled(url==nil || !attached || !NFCController.available)
            Text(nfc.status).font(.caption)
            Button("Ohne NFC weiter / später"){guard allowedTagRead,let qr=qrProof,qr==url else{return};nfc.cancel();awaitingRead=false;nfcProof=nil;proof=qr;page = .activate}.buttonStyle(.bordered).disabled(qrProof==nil || qrProof != url)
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
            if carrier != nil,model.onlineCarrierEdits.isEmpty,model.verifiedServerID != nil{bindCurrent();page = .printLabel}else{message=model.mutationStatus}}
    }
    private func validInitialAttachedProof(_ surface:AttachedQRSurface)->Bool {
        guard let proof=initialAttachedProof?.wrappedValue,scenePhase == .active,existingIdentityMatches,
              let c=carrier,c.id==pin.expectedCarrierID,c.epoch==pin.expectedEpoch,!c.active,!model.aliasRequiresV2(input.spoolID),
              let ep=model.endpoint,let state=model.carriers,let current=url,current==proof.url,
              let bound=PlacementPolicy.exactBoundLabel(raw:proof.url.absoluteString,endpoint:ep,stock:model.stock,state:state) else{return false}
        return proof.matches(origin:model.origin,serverID:model.verifiedServerID,rowIdentity:model.mobileRow(input.spoolID)?.rowIdentity,
                             bound:bound,surface:surface,now:ProcessInfo.processInfo.systemUptime,fresh:model.freshPhysical,foreground:scenePhase == .active,pending:hasOwnPending || model.hasShelfPendingWork(spoolID:input.spoolID))
    }
    private func consumeInitialAttachedProof(_ surface:AttachedQRSurface){
        guard validInitialAttachedProof(surface),let capture=initialAttachedProof?.wrappedValue,let e=url,
              (surface == .foil ? packaged:(!packaged && (page == .attach || page == .identity))) else{return}
        // Clear the shared evidence before the single local acceptance; it is never persisted or replayed.
        initialAttachedProof?.wrappedValue=nil
        if surface == .direct{attached=true;temporaryMode=false;proof=nil;qrProof=nil;nfcProof=nil}
        accept(capture.url.absoluteString,e,cameraEvidence:true)
        if surface == .direct && qrProof==e{reusedProofDeadline=capture.capturedAt+90}
    }
    private func expireReusedProof()->Bool {
        guard let deadline=reusedProofDeadline,ProcessInfo.processInfo.systemUptime>=deadline else{return false}
        reusedProofDeadline=nil;nfc.cancel();proof=nil;qrProof=nil;nfcProof=nil;page = .read
        message="Der vorherige QR-Beleg ist abgelaufen. Bitte denselben aufgeklebten QR erneut scannen."
        return true
    }
    private func startTemporary(){
        guard existingIdentityMatches,packaged,carrier?.active==false,!hasOwnPending,url != nil else{return}
        nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;pendingReadRaw=nil;readPin=nil;expected=nil;autoResumeMark=nil
        temporaryMode=true;attached=false;proof=nil;qrProof=nil;nfcProof=nil;message="";page = .read
    }
    private func sameCurrentCarrier(_ c:Carrier,serverID:String)->Bool {
        guard existingIdentityMatches,input.origin==model.origin,model.verifiedServerID==serverID,let current=carrier else{return false}
        return current.id==c.id && current.epoch==c.epoch && current.currentFillID==c.currentFillID && current.currentFillID==input.spoolID && !current.active
    }
    private func holdStaleAttachment(){
        initialAttachedProof?.wrappedValue=nil;reusedProofDeadline=nil
        working=false;nfc.cancel();awaitingWrite=false;pendingVerifiedWrite=nil;awaitingRead=false;pendingReadRaw=nil;readPin=nil;camera=false;cameraResult=nil;expected=nil
        proof=nil;qrProof=nil;nfcProof=nil;attached=false;temporaryMode=false;page = .attach
        message="Rolle oder Verpackungszustand hat sich geändert. Bitte erneut prüfen. Nichts gesendet."
    }
    private func mark(_ c:Carrier){
        guard scenePhase == .active,existingIdentityMatches,!working,input.origin==model.origin,let sid=model.verifiedServerID,model.canMarkPackaging(c) else{return}
        working=true;progressText="Verpackungsfolie wird zentral bestätigt …";message=""
        Task{
            guard scenePhase == .active,sameCurrentCarrier(c,serverID:sid),model.canMarkPackaging(c) else{holdStaleAttachment();return}
            let exactMarkID=await model.markPackaging(c,confirmed:true);working=false
            if existingIdentityMatches,input.origin==model.origin,model.verifiedServerID==sid,let current=carrier,current.id==c.id,
               current.currentFillID==input.spoolID,current.epoch==c.epoch,current.isPackagingFoil,!current.active,
               model.onlineCarrierEdits.isEmpty{
                startTemporary()
                if let exactMarkID,current.packagingFoil?.operationID==exactMarkID{consumeInitialAttachedProof(.foil)}
                else{initialAttachedProof?.wrappedValue=nil}
            }else{initialAttachedProof?.wrappedValue=nil;message=model.mutationStatus}
        }
    }
    private func advanceVerifiedWriteIfReady(){
        guard awaitingWrite,allowedTagRead,let value=pendingVerifiedWrite,value==expected else{return}
        // Busy/readback is temporary, not a failed NFC read. This advances UI only, never activation.
        guard existingIdentityMatches,GuidedFinishPolicy.canAdvanceVerifiedWrite(value:value,expected:expected,currentURL:url,foreground:scenePhase == .active,attached:allowedTagRead,expectedServerID:writeServerID,expectedCarrierID:writeCarrierID,expectedEpoch:writeEpoch,fillID:input.spoolID,currentServerID:model.verifiedServerID,carrier:carrier) else{return}
        pendingVerifiedWrite=nil;awaitingWrite=false;proof=nil;if qrProof==value{page = .nfcVerify}else{page = .read}
        message="NFC mit derselben HC-ID verifiziert. Jetzt auf der Rolle erneut prüfen."
    }
    private func startWrite(_ rewrite:Bool){
        guard !expireReusedProof(),reusedProofDeadline==nil || model.freshPhysical,scenePhase == .active,existingIdentityMatches,allowedTagRead,let e=url,let c=carrier,let sid=model.verifiedServerID else{return}
        nfc.cancel();pendingVerifiedWrite=nil;writeServerID=sid;writeCarrierID=c.id;writeEpoch=c.epoch;expected=e;proof=nil;if qrProof != e{qrProof=nil};nfcProof=nil;awaitingRead=false;pendingReadRaw=nil;readPin=nil;awaitingWrite=true
        if let deadline=reusedProofDeadline,let row=pin.expectedRowIdentity {
            let host=input.origin,fill=input.spoolID,id=c.id,epoch=c.epoch
            nfc.writeGuarded(e,rewriteOwnMatching:rewrite){[weak model] in
                guard let model,UIApplication.shared.applicationState != .background,ProcessInfo.processInfo.systemUptime<deadline,
                      model.origin==host,model.verifiedServerID==sid,model.freshPhysical,model.mobileRow(fill)?.rowIdentity==row,
                      !model.hasShelfPendingWork(spoolID:fill),let holders=model.carriers?.carriers.filter({$0.currentFillID==fill}),holders.count==1,
                      let current=holders.first,current.id==id,current.epoch==epoch,!current.active,!current.isPackagingFoil,model.pilotURL(current)==e else{return false}
                return true
            }
        }else{nfc.write(e,rewriteOwnMatching:rewrite)}
    }
    private func queueAttachmentRead(_ raw:String,_ e:URL,cameraEvidence:Bool){
        guard scenePhase != .background,readPin==pin,pin.expectedCarrierID != nil,raw==e.absoluteString else{pendingReadRaw=nil;proof=nil;message="Nicht die erwartete HC-ID. Bitte denselben Sticker prüfen.";return}
        if cameraEvidence{reusedProofDeadline=nil}
        pendingReadRaw=raw;pendingReadCamera=cameraEvidence;advanceAttachmentReadIfReady()
    }
    private func advanceAttachmentReadIfReady(){
        guard scenePhase == .active,readPin==pin,existingIdentityMatches,let raw=pendingReadRaw,let e=expected,url==e else{return}
        pendingReadRaw=nil;accept(raw,e,cameraEvidence:pendingReadCamera)
    }
    private func accept(_ raw:String,_ e:URL,cameraEvidence:Bool){
        guard existingIdentityMatches,url==e else{proof=nil;qrProof=nil;nfcProof=nil;return}
        if temporaryMode{
            guard GuidedFinishPolicy.temporaryFoilQRVerified(raw:raw,expected:e,current:url,packaged:packaged,active:carrier?.active != false,cameraEvidence:cameraEvidence) else{
                proof=nil;message="Nur den exakten QR-Code auf der Folie mit der Kamera prüfen.";return
            }
            page = .packagingDone;message="Exakter QR auf Folie gelesen; Träger bleibt inaktiv.";return
        }
        guard GuidedFinishPolicy.exactAttachment(raw:raw,expected:e,current:url,attached:allowedTagRead) else{proof=nil;message="Nicht die erwartete HC-ID. Bitte denselben Sticker prüfen.";return}
        switch GuidedPermanentReadNext.resolve(cameraEvidence:cameraEvidence,packaged:packaged,verifiedQR:qrProof==e){
        case .offerNFC:qrProof=e;nfcProof=nil;proof=nil;page = .nfcVerify;message="Dauerhafter QR exakt gelesen."
        case .activate:nfcProof=e;proof=e;page = .activate;message="Dauerhafter NFC exakt gelesen."
        case .hold:proof=nil;message="Zuerst den dauerhaft angebrachten QR prüfen."
        }
    }
    private func activate(){
        guard !expireReusedProof(),scenePhase == .active,existingIdentityMatches,!working,attached,!temporaryMode,let sid=model.verifiedServerID,let c=carrier,let scanned=proof,scanned==url,model.carriers?.poolActivationPermitted==true else{return}
        let wasPackaged=packaged,capturedQR=qrProof,capturedNFC=nfcProof
        working=true
        Task{
            guard !expireReusedProof(),reusedProofDeadline==nil || model.freshPhysical else{working=false;return}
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
    private func recover(_ job:PendingCarrierEdit,readOnly:Bool) {
        guard existingIdentityMatches,!working,!autoChecking,input.origin==model.origin,job.operation.fillID==input.spoolID else{return}
        working=true;progressText="Derselbe Vorgang wird geprüft …";message=""
        Task{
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
    }
    private var recovery:some View {VStack(alignment:.leading,spacing:10){
        Text("Serverbestätigung wird geprüft").font(.title2.bold()).fixedSize(horizontal:false,vertical:true)
        Text("Dieselbe HC-ID bleibt erhalten. Keine zweite Etiketten- oder Aktivierungsanfrage.").font(.caption).fixedSize(horizontal:false,vertical:true)
        ForEach(ownJobs){job in
            if job.status == .uncertain{
                if job.matchedReceipt != nil{Text("Serverantwort erhalten. Bestandsabgleich noch offen.").font(.caption).fixedSize(horizontal:false,vertical:true)}
                if job.matchedReceipt != nil{big("Bestandsprüfung erneut lesen"){recover(job,readOnly:true)}.disabled(working || autoChecking)}
                else if job.operation.action == .activate || job.operation.action == .activatePackaged {
                    big("Nur Serverstand prüfen"){recover(job,readOnly:true)}.disabled(working)
                    if job.matchedReceipt==nil{Button("Dauerhaft angebracht: Originalaktivierung prüfen"){recover(job,readOnly:false)}.buttonStyle(.bordered).disabled(working)}
                }else{big("Denselben Vorgang online prüfen"){recover(job,readOnly:false)}.disabled(working)}
            }else{Button("Abgelehnten Vorgang abschließen"){model.discardCarrierConflict(job);message="Serverstand prüfen und erneut bestätigen."}.buttonStyle(.bordered).disabled(working)}
        }
    }}
}
