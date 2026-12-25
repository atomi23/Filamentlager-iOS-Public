import SwiftUI
import PhotosUI
import UIKit

struct PoolClaimInput:Identifiable {
    let id=UUID()
    let origin:String
    let hc:String
    let scannedURL:URL
    let preferredSpoolID:Int?
}
struct NativePoolClaim:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:PoolClaimInput
    var onContinueCarrier:((CarrierSetupInput)->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var chosenID:Int?
    @State private var chooseExisting=false
    @State private var confirming=false
    @State private var busy=false
    @State private var setup:CarrierSetupInput?
    @State private var locationEditor:MobileEditorInput?
    @State private var search=""
    @State private var photo:PhotosPickerItem?
    @State private var camera=false
    @State private var photoBytes:Data?
    @State private var readingPhoto=false
    @State private var photoStatus=""
    @State private var enrollment:IntakeWizardInput?
    @State private var linkedDraftID:UUID?
    @State private var wizardVerifiedID:Int?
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
    private var available:[Spool] {model.stock.filter{(input.preferredSpoolID==nil || input.preferredSpoolID==$0.id) && model.eligiblePoolSpool($0.id) && (search.isEmpty || $0.hl.localizedCaseInsensitiveContains(search) || $0.title.localizedCaseInsensitiveContains(search))}}
    private var selected:Spool? {available.first(where:{$0.id==chosenID}) ?? model.stock.first(where:{$0.id==chosenID && model.eligiblePoolSpool($0.id)})}
    var body:some View {
        NavigationStack {
            Form {
                Section("Gelesener vorgedruckter HC-QR") {Text(input.hc).font(.headline);Text("Noch keine Zuordnung durch den Scan allein.").font(.caption)}
                if input.origin != model.origin{Text("Server gewechselt. Vorgang neu starten.")}
                else if boundConflict{conflictSection}
                else if let job=pendingClaim{pendingSection(job)}
                else if !model.onlinePoolEdits.isEmpty{Text("Anderer Etikettvorgang offen. Kein neuer QR und keine zweite Zuordnung.")}
                else if let carrier=bound{boundSection(carrier)}
                else if selected != nil {stockSection}
                else if let id=input.preferredSpoolID{waitingSection(id)}
                else if chooseExisting{stockSection;Section{Button("Neue Rolle aufnehmen"){chooseExisting=false}.buttonStyle(.borderless)}}
                else{newRollSection;Section{Button("Rolle bereits im Bestand – auswählen"){chooseExisting=true}.buttonStyle(.borderedProminent)}}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
            }.navigationTitle("Rolle zuordnen")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(busy)}}
        }
        .onAppear{if let id=input.preferredSpoolID{chosenID=id}}
        .sheet(item:$setup){value in NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:value.origin,intent:.placement,carrierSetup:value))}
        .sheet(item:$locationEditor){value in NativeMobileEditor(model:model,nfc:nfc,input:value)}
        .sheet(isPresented:$camera,onDismiss:{if let bytes=photoBytes{photoBytes=nil;processPhoto(bytes)}}){ManufacturerPhotoCamera{data in photoBytes=data;camera=false}}
        .sheet(item:$enrollment,onDismiss:resumeAfterEnrollment){value in NativeIntakeWizard(model:model,input:value,onVerified:{id in wizardVerifiedID=id;enrollment=nil})}
        .onChange(of:photo){item in if let item=item{Task{if let data=try? await item.loadTransferable(type:Data.self){processPhoto(data)}}}}
        .confirmationDialog("Genau diese Rolle mit diesem QR verbinden?",isPresented:$confirming,titleVisibility:.visible){
            Button("Physische Zuordnung bestätigen"){
                guard let id=selected?.id,input.origin==model.origin,let sid=model.verifiedServerID,!boundConflict,
                      PlacementPolicy.boundMatchesSelection(boundFillID:id,preferredSpoolID:input.preferredSpoolID,selectedSpoolID:chosenID) else{return}
                busy=true
                Task{
                    await model.refresh(allowReplay:false)
                    guard input.origin==model.origin,model.verifiedServerID==sid,model.freshPhysical,!boundConflict,model.onlinePoolEdits.isEmpty else{
                        busy=false;photoStatus="Serverstand oder Rolle geändert. Derselbe QR bleibt erhalten.";return
                    }
                    if bound==nil{await model.claimPool(hc:input.hc,spoolID:id,scan:input.scannedURL,confirmed:true)}
                    busy=false;continueExactClaim(id,serverID:sid)
                }
            }
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Ich habe genau diese eigene physische Rolle und diesen HC-Aufkleber vor mir. Keine geschützte Originalrolle oder Refill-Packung. Die Zuordnung bleibt bis zur Aktivierung inaktiv.")}
        .interactiveDismissDisabled(busy)
    }
    private func continueExactClaim(_ id:Int,serverID:String){
        guard input.origin==model.origin,model.verifiedServerID==serverID,model.onlinePoolEdits.isEmpty,
              !boundConflict,bound?.currentFillID==id else{return}
        if let onContinueCarrier{onContinueCarrier(CarrierSetupInput(origin:input.origin,spoolID:id))}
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
            Button("Diesen QR und diese Rolle prüfen"){busy=true;Task{await model.refresh(allowReplay:false);busy=false}}.buttonStyle(.borderedProminent).disabled(model.busy || busy)
        }
    }
    private func pendingSection(_ job:PendingPool)->some View {
        Section("Zuordnung noch nicht abgeschlossen"){
            Text("Derselbe QR und dieselbe Rolle bleiben vorgemerkt. Keine neue Zuordnung starten.")
            if let message=job.message{Text(message).font(.caption)}
            if job.status == .uncertain {
                Button("Denselben Vorgang online prüfen"){
                    guard input.origin==model.origin,model.verifiedServerID==job.serverID,!boundConflict else{return}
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
    private func processPhoto(_ data:Data){
        guard input.origin==model.origin,!readingPhoto else{return};readingPhoto=true
        Task {
            defer{readingPhoto=false}
            do{
                let result=try await LabelOCR.recognize(data)
                guard input.origin==model.origin else{return}
                var draft=model.makeEnrollmentDraft(facts:result.facts);draft.form = .spool
                photoStatus="Etikett erkannt. Passendes Produkt wählen oder neues Produkt mit bestätigten Daten erfassen."
                openEnrollment(draft,photoAlreadyCaptured:true)
            }catch{photoStatus="Etikett konnte nicht gelesen werden. Nochmals fotografieren oder bekannte Rolle auswählen."}
        }
    }
    private func openEnrollment(_ source:EnrollmentDraft,photoAlreadyCaptured:Bool=false){
        guard let key=draftLinkKey else{return}
        var draft=source;draft.form = .spool;linkedDraftID=draft.draftID
        UserDefaults.standard.set(draft.draftID.uuidString,forKey:key)
        enrollment=IntakeWizardInput(origin:input.origin,draft:draft,photoAlreadyCaptured:photoAlreadyCaptured,forceSpool:true)
    }
    private func resumeAfterEnrollment(){
        if let id=wizardVerifiedID {
            wizardVerifiedID=nil
            if model.verifiedEnrollmentResult?.draftID != linkedDraftID,
               input.origin==model.origin,model.reviewFresh,model.verifiedServerID != nil,
               model.reviewState?.rows.contains(where:{$0.id==id && !$0.archived && $0.markerValid && $0.reviewStatus=="CONFIRMED"})==true,
               model.eligiblePoolSpool(id){
                chosenID=id;search="";photoStatus="Vorhandene HL-Rolle bestätigt. Bitte physische HC-Zuordnung bestätigen."
                if let key=draftLinkKey{UserDefaults.standard.removeObject(forKey:key)}
                return
            }
        }
        guard let expected=linkedDraftID,let result=model.verifiedEnrollmentResult,result.draftID==expected,
              result.origin==input.origin,result.origin==model.origin,result.serverID==model.verifiedServerID,
              model.eligiblePoolSpool(result.spoolID) else{photoStatus="HC-QR bleibt frei. Entwurf ggf. fortsetzen oder bestätigte Rolle auswählen.";return}
        chosenID=result.spoolID;search="";photoStatus="Neue HL-Rolle exakt zurückgelesen. Bitte jetzt physische HC-Zuordnung bestätigen."
        if let key=draftLinkKey{UserDefaults.standard.removeObject(forKey:key)}
    }
    private var stockSection:some View {
        Section("Welche Rolle ist es?"){
            if let spool=selected {
                Text("Ausgewählt: "+spool.hl+" · "+spool.title).font(.headline)
                MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:spool))
                Button("Diese Rolle mit HC verbinden"){confirming=true}.buttonStyle(.borderedProminent).disabled(busy || input.origin != model.origin)
                if input.preferredSpoolID==nil{Button("Andere Rolle auswählen"){chosenID=nil;search="";chooseExisting=true}.buttonStyle(.borderless).disabled(busy)}
            }else{
                TextField("HL-ID, Material, Farbe",text:$search)
                ForEach(available){spool in
                    Button{chosenID=spool.id}label:{
                        HStack {VStack(alignment:.leading){Text(spool.hl);Text(spool.title).font(.caption)};Spacer();Image(systemName:"chevron.right")}
                    }.buttonStyle(.borderless)
                }
                if available.isEmpty{Text("Keine passende freigegebene Rolle. Foto aufnehmen oder neue Rolle manuell erfassen.").font(.caption)}
            }
        }
    }
    private func boundSection(_ carrier:Carrier)->some View {
        Section("Zugeordnete Rolle"){
            if let spool=model.stock.first(where:{$0.id==carrier.currentFillID}){Text(spool.hl+" · "+spool.title).font(.headline)}
            Text(carrier.attachmentText)
            Button("Nächster Schritt: aufkleben / NFC / aktivieren"){
                guard input.origin==model.origin,model.verifiedServerID != nil,!boundConflict,bound?.currentFillID==carrier.currentFillID else{return}
                let next=CarrierSetupInput(origin:input.origin,spoolID:carrier.currentFillID)
                if let onContinueCarrier=onContinueCarrier{onContinueCarrier(next)}else{setup=next}
            }.buttonStyle(.borderless).disabled(input.origin != model.origin || (!carrier.active && !model.canStartCarrier(spoolID:carrier.currentFillID)))
            if let spool=model.stock.first(where:{$0.id==carrier.currentFillID}){
                Button("Regal / Lagerort bearbeiten"){guard input.origin==model.origin,model.verifiedServerID != nil,!boundConflict,bound?.currentFillID==spool.id else{return};locationEditor=model.editInput(spool)}.buttonStyle(.borderless)
            }
            Text("Bei Außenfolie später abschließen. Erst auf der physischen Rolle aktivieren.").font(.caption)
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
