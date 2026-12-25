import SwiftUI
import Combine

@MainActor struct GuidedCarrierFinish:View {
    enum Page:Equatable {case identity, printLabel, attach, write, read, nfcVerify, packagingDone, activate}
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    let onPlacement:(Int)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var page:Page = .identity
    @State private var attached=false
    @State private var temporaryMode=false
    @State private var qrProof:URL?
    @State private var nfcProof:URL?
    @State private var expected:URL?
    @State private var proof:URL?
    @State private var awaitingWrite=false
    @State private var awaitingRead=false
    @State private var camera=false
    @State private var cameraResult:String?
    @State private var working=false
    @State private var message=""
    @State private var progressText=""
    @State private var replacementSheet=false
    @State private var autoResumeMark:PendingCarrierEdit?
    private var ownJobs:[PendingCarrierEdit]{model.onlineCarrierEdits.filter{$0.operation.fillID==input.spoolID}}
    private var hasOwnPending:Bool{!ownJobs.isEmpty}
    private var carrier:Carrier? {model.carriers?.carriers.first(where:{$0.currentFillID==input.spoolID})}
    private var url:URL? {guard input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    private var packaged:Bool{carrier?.isPackagingFoil==true}
    private var allowedTagRead:Bool{attached || (temporaryMode && packaged)}
    private var spool:Spool? {model.stock.first(where:{$0.id==input.spoolID})}
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
                if let c=carrier{Text(c.id).font(.caption.monospaced())}
                if input.origin != model.origin {Text("Server gewechselt. Vorgang neu starten.")}
                else if hasOwnPending {recovery}
                else if carrier?.active==true {Text("Träger bereits aktiv.").font(.title2.bold());big("Standort wählen"){onPlacement(input.spoolID)}}
                else {question.disabled(working)}
                if working{ProgressView(progressText.isEmpty ? "Serverstand wird geprüft …":progressText)}
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
                if carrier != nil,carrier?.active==false,url==nil,!working{Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy || model.dataMutationBusy)}
                if !model.onlineCarrierEdits.isEmpty && !hasOwnPending{Text("Ein anderer Trägervorgang ist offen. Bitte im Menü prüfen.").font(.caption).fixedSize(horizontal:false,vertical:true)}
                if page != .packagingDone{Button("Später abschließen"){nfc.cancel();onPlacement(input.spoolID)}.buttonStyle(.bordered).disabled(working)}
            }.padding(20)}.navigationTitle("Rolle etikettieren").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(working)}}
        }.onAppear{if carrier != nil{page = .attach}}
        .task{
            if let job=ownJobs.first,job.status == .uncertain {
                if job.operation.action == .markPackaging{autoResumeMark=job}
                await recover(job,readOnly:true)
            }
        }
        .onChange(of:hasOwnPending){pending in
            guard !pending,!working,let job=autoResumeMark,input.origin==model.origin,model.verifiedServerID==job.serverID,
                  let c=carrier,c.isPackagingFoil,c.id==job.operation.carrierRef,c.epoch==job.operation.epoch,c.packagingFoil?.operationID==job.id else{return}
            autoResumeMark=nil;startTemporary()
        }
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}){value in
            guard awaitingWrite,allowedTagRead,value==expected,value==url else{return}
            awaitingWrite=false;proof=nil;page = .read;message=temporaryMode ? "NFC mit derselben HC-ID verifiziert. Träger bleibt auf Folie inaktiv.":"NFC mit derselben HC-ID verifiziert. Jetzt auf der Rolle erneut prüfen."
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingRead,allowedTagRead,let e=expected else{return};awaitingRead=false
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
            Text("Klebt das Etikett auf der echten Rolle?").font(.largeTitle.bold())
            Text("Dauerhaft auf die wiederverwendbare Rolle kleben; auf Verpackungsfolie bleibt dieselbe HC-ID inaktiv. Beschädigten alten Sticker entfernen.")
            if packaged{
                Text("Verpackungsfolie zentral gespeichert · noch nicht aktiviert.").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                Text("Beim Auspacken vorhandenen Sticker auf die echte Rolle übertragen, falls er unbeschädigt ist. Sonst einen Ersatz mit exakt derselben HC-ID drucken und anbringen. Alten QR auf der Folie entfernen oder die Folie entsorgen.").font(.callout).fixedSize(horizontal:false,vertical:true)
                Button("Ersatzetikett derselben HC-ID drucken"){replacementSheet=true}.buttonStyle(.bordered).disabled(url==nil || working)
                Text("Diese Rolle ist automatisch im separaten Ersatzetiketten-Bogen vorgemerkt. Ein Ausdruck allein aktiviert nichts.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            big(packaged ? "Ausgepackt – dauerhaft angebracht":"Ja, dauerhaft angebracht"){attached=true;temporaryMode=false;proof=nil;qrProof=nil;nfcProof=nil;page = .write}.disabled(url==nil || working)
            if let c=carrier {
                big(packaged ? "Noch auf Folie – Etikett prüfen":"Noch auf der Verpackungsfolie"){if packaged{startTemporary()}else{mark(c)}}.disabled(url==nil || working || (!packaged && !model.canMarkPackaging(c)))
                if !packaged,model.carriers?.carrierAttachmentPolicy?.valid != true{Text("Server unterstützt Verpackungsstatus noch nicht. Träger bleibt inaktiv.").font(.caption)}
            }
            Button("QR derselben ID nachdrucken / anzeigen"){page = .printLabel}.buttonStyle(.bordered).disabled(url==nil)
        case .write:
            Text(temporaryMode ? "NFC auf Folie beschreiben?":"NFC beschreiben?").font(.largeTitle.bold())
            Text("Nur eigener leerer oder bereits exakt passender HC-Tag. Fremde Inhalte werden nicht überschrieben.")
            big("Eigenen NFC prüfen / schreiben"){startWrite(false)}.disabled(url==nil || !NFCController.available || working)
            Button("Eigenen passenden Tag erneut beschreiben"){startWrite(true)}.buttonStyle(.bordered).disabled(url==nil || !NFCController.available || working)
            Text(nfc.status).font(.caption)
            Button("Nur QR verwenden"){nfc.cancel();awaitingWrite=false;page = .read}.buttonStyle(.bordered)
        case .read:
            Text(temporaryMode ? "Etikett auf Folie prüfen":"Aufgeklebtes Etikett prüfen").font(.largeTitle.bold())
            Text(packaged && !temporaryMode ? "Scanne zuerst den dauerhaft angebrachten HC-QR. Danach kannst du denselben NFC separat prüfen.":"Scanne jetzt den tatsächlich angebrachten HC-QR oder lies dessen NFC. Nur exakt diese HC-ID gilt.")
            big("QR mit Kamera prüfen"){nfc.cancel();awaitingRead=false;proof=nil;expected=url;cameraResult=nil;camera=true}.disabled(url==nil || !allowedTagRead)
            if !packaged || temporaryMode{Button("NFC erneut lesen"){nfc.cancel();proof=nil;expected=url;awaitingRead=true;nfc.read(requireURI:true)}.buttonStyle(.bordered).disabled(url==nil || !allowedTagRead || !NFCController.available)}
            Button("NFC erneut schreiben"){page = .write}.buttonStyle(.bordered)
            Text(nfc.status).font(.caption)
        case .nfcVerify:
            Text("Dauerhaften NFC prüfen?").font(.largeTitle.bold())
            Text("Der auf der Rolle angebrachte QR wurde exakt gelesen. Wenn ein NFC vorhanden ist, lies jetzt denselben NFC am endgültigen Ort. QR allein bleibt möglich.")
            big("NFC am endgültigen Ort lesen"){nfc.cancel();expected=url;awaitingRead=true;nfc.read(requireURI:true)}.disabled(url==nil || !attached || !NFCController.available)
            Text(nfc.status).font(.caption)
            Button("Nur QR, ohne NFC bestätigen"){nfc.cancel();awaitingRead=false;nfcProof=nil;proof=qrProof;page = .activate}.buttonStyle(.bordered).disabled(qrProof==nil)
        case .packagingDone:
            Label("Verpackungsfolie gespeichert",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
            Text("Etikett wurde lokal exakt gelesen. Dieselbe HC-ID bleibt inaktiv. Beim Auspacken vorhandenen Sticker auf die echte Rolle übertragen oder einen Ersatz derselben HC-ID aus dem Ersatzetiketten-Bogen verwenden. Alte Folie entfernen, danach den dauerhaft angebrachten QR neu prüfen.").fixedSize(horizontal:false,vertical:true)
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
    private func issue(){guard !working,carrier==nil,model.canStartCarrier(spoolID:input.spoolID),input.origin==model.origin else{return};working=true
        Task{await model.issueCarrier(spoolID:input.spoolID,confirmed:true);working=false
            if carrier != nil,model.onlineCarrierEdits.isEmpty,model.verifiedServerID != nil{page = .printLabel}else{message=model.mutationStatus}}
    }
    private func startTemporary(){guard packaged,!hasOwnPending,url != nil else{return};temporaryMode=true;attached=false;proof=nil;qrProof=nil;nfcProof=nil;message="";page = .write}
    private func mark(_ c:Carrier){guard !working,model.canMarkPackaging(c) else{return};working=true;progressText="Verpackungsfolie wird zentral bestätigt …";message=""
        Task{await model.markPackaging(c,confirmed:true);working=false;if packaged,model.onlineCarrierEdits.isEmpty{startTemporary()}else{message=model.mutationStatus}}
    }
    private func startWrite(_ rewrite:Bool){guard allowedTagRead,let e=url else{return};nfc.cancel();expected=e;proof=nil;qrProof=nil;nfcProof=nil;awaitingRead=false;awaitingWrite=true;nfc.write(e,rewriteOwnMatching:rewrite)}
    private func accept(_ raw:String,_ e:URL,cameraEvidence:Bool){
        guard GuidedFinishPolicy.exactAttachment(raw:raw,expected:e,current:url,attached:allowedTagRead) else{proof=nil;message="Nicht die erwartete HC-ID. Bitte denselben Sticker prüfen.";return}
        if temporaryMode{guard packaged else{return};page = .packagingDone;message="Exakte HC-ID auf Folie gelesen; inaktiv.";return}
        if packaged && attached {
            if cameraEvidence{qrProof=e;nfcProof=nil;page = .nfcVerify;message="Dauerhafter QR exakt gelesen."}
            else if qrProof==e{nfcProof=e;proof=e;page = .activate;message="Dauerhafter NFC exakt gelesen."}
            return
        }
        proof=e;page = .activate;message="Exakte HC-ID gelesen."
    }
    private func activate(){guard !working,attached,!temporaryMode,let c=carrier,let scanned=proof,scanned==url,model.carriers?.poolActivationPermitted==true else{return};working=true
        Task{if packaged{await model.activatePackaged(c,qr:qrProof,nfc:nfcProof,confirmed:true)}else{await model.activateCarrier(c,verified:scanned,confirmed:attached)};working=false
            if input.origin==model.origin,model.verifiedServerID != nil,model.onlineCarrierEdits.isEmpty,model.carriers?.carriers.contains(where:{$0.id==c.id && $0.currentFillID==input.spoolID && $0.active})==true{onPlacement(input.spoolID)}else{message=model.mutationStatus}}
    }
    private func recover(_ job:PendingCarrierEdit,readOnly:Bool) async {
        guard !working,input.origin==model.origin,job.operation.fillID==input.spoolID else{return}
        working=true;progressText="Derselbe Vorgang wird geprüft …";message=""
        if readOnly{await model.recheckCarrierReadOnly(job)}
        else{
            if model.verifiedServerID==nil{await model.refresh(allowReplay:false)}
            await model.retryCarrier(job)
        }
        working=false
        guard input.origin==model.origin,!hasOwnPending,model.verifiedServerID != nil else{message=model.mutationStatus;return}
        message=""
        switch job.operation.action {
        case .markPackaging:if packaged{startTemporary()}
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
                if job.operation.action == .activate || job.operation.action == .activatePackaged {
                    big("Nur Serverstand prüfen"){Task{await recover(job,readOnly:true)}}.disabled(working)
                    if job.matchedReceipt==nil{Button("Dauerhaft angebracht: Originalaktivierung prüfen"){Task{await recover(job,readOnly:false)}}.buttonStyle(.bordered).disabled(working)}
                }else{big("Denselben Vorgang online prüfen"){Task{await recover(job,readOnly:false)}}.disabled(working)}
            }else{Button("Abgelehnten Vorgang abschließen"){model.discardCarrierConflict(job);message="Serverstand prüfen und erneut bestätigen."}.buttonStyle(.bordered).disabled(working)}
        }
    }}
}
