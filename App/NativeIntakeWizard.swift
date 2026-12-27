import SwiftUI
import PhotosUI
import UIKit

struct IntakeWizardInput:Identifiable {
    let id=UUID()
    let origin:String
    var draft:EnrollmentDraft?=nil
    var photoAlreadyCaptured=false
    var forceSpool=false
    var preselectedAdditional=false
    var localLabelCapture:LocalLabelCapture?=nil // transient OCR text, never persisted
}
struct LocalLabelCapture {
    let text:String;let draftID:UUID;let origin:String;let serverID:String?;let draftServerID:String?
    static func make(text:String,draft:EnrollmentDraft,origin:String,serverID:String?)->LocalLabelCapture? {
        guard LocalLabelModel.available,LocalLabelAssist.lines(text) != nil,draft.origin==origin else{return nil}
        return LocalLabelCapture(text:text,draftID:draft.draftID,origin:origin,serverID:serverID,draftServerID:draft.serverID)
    }
}
private struct IntakeExistingReviewChoice:Identifiable {let id:Int;let serverID:String;let rowIdentity:String;let productID:Int?}
private enum IntakePage:Equatable {
    case resume,physicalIntent,existingRole,condition,photo,photoReview,form,known,catalog,vendor,material,name,color,customColor,diameter,nominal,remainingSource,remainingValue,densitySource,densityValue,vendorPermission,review
}
@MainActor struct NativeIntakeWizard:View {
    @ObservedObject var model:Lager
    let input:IntakeWizardInput
    let onVerified:(Int)->Void
    let onExisting:(Int)->Void
    let onDraftChoice:((EnrollmentDraft)->Bool)?
    let acceptVerified:((VerifiedEnrollmentResult)->Bool)?
    @Environment(\.dismiss) private var dismiss
    @State private var draft:EnrollmentDraft
    @State private var page:IntakePage = .physicalIntent
    @State private var physicalIntent:IntakePhysicalRoleIntent = .undecided
    @State private var newPhysicalConfirmed=false
    @State private var intentServerID:String?
    @State private var existingSearch=""
    @State private var existingSelection:IntakeExistingReviewChoice?
    @State private var history:[IntakePage]=[]
    @State private var started=false
    @State private var photo:PhotosPickerItem?
    @State private var photoTicket=UUID()
    @State private var photoTransferTask:Task<Void,Never>?
    @State private var localLabelCapture:LocalLabelCapture?
    @State private var localLabelInputConsumed=false
    @State private var localLabelTicket=UUID()
    @State private var localLabelTask:Task<Void,Never>?
    @State private var localLabelWatchdog:Task<Void,Never>?
    @State private var localLabelRunning=false
    @State private var localLabelAcceptedCount=0
    @State private var localLabelAttempted=false
    @State private var localLabelStatus=""
    @State private var localLabelSuggestions:[LocalLabelSuggestion]=[]
    @State private var camera=false
    @State private var photoBytes:Data?
    @State private var busy=false
    @State private var progressText=""
    @State private var handedOff=false
    @Environment(\.scenePhase) private var scenePhase
    private var knownUsedReady:Bool{draft.condition != .used || KnownUsedEnrollmentCapability.densityValid(known?.densityProvenance)}
    private var pendingEnrollment:PendingEnrollment?{model.onlineEnrollments.first{$0.draftID==draft.draftID}}
    private var pendingV5:PendingV5?{model.onlineV5Edits.first{$0.draftID==draft.draftID}}
    private var hasPending:Bool{pendingEnrollment != nil || pendingV5 != nil}
    private var duplicateRejectionJob:PendingV5?{if let pendingV5,pendingV5.exactDuplicateProductRejection{return pendingV5};return model.resolvedDuplicateRejection(draft:draft)}
    private var hasConflict:Bool{(pendingEnrollment != nil && pendingV5 != nil) || (pendingEnrollment.map{$0.status != .uncertain} ?? false) || (pendingV5.map{$0.status != .uncertain} ?? false)}
    private var pendingRetry:Bool{hasPending && !hasConflict}
    private var pendingKindSupersession:EnrollmentKindSupersession?{hasConflict ? nil:(pendingEnrollment?.kindSupersession ?? pendingV5?.kindSupersession)}
    private func submissionDecision(inFlight:Bool)->IntakeSubmitDecision{
        IntakeSubmitDecision.choose(busy:inFlight,handedOff:handedOff,active:scenePhase == .active && input.origin==model.origin,remainingValid:IntakeDraftPolicy.remainingValid(draft),enrollment:pendingEnrollment?.status,v5:pendingV5?.status)
    }
    @State private var note=""
    @State private var known:EnrollmentProduct?
    @State private var duplicateProductProof:ExistingProductResolverProof?
    @State private var resolvedProductProof:ExistingProductResolverProof?
    @State private var existingReviewChoice:IntakeExistingReviewChoice?
    @State private var existingReviewVerifiedID:Int?
    @State private var knownEvidence:ProductLabelEvidence?
    @State private var kindCapability:CarrierKindCapability?
    @State private var knownRejected=false
    @State private var catalogSearchedKeys:Set<CatalogLookupAttemptKey>=[]
    @State private var makerSearchedKeys:Set<MakerCatalogQuery>=[]
    @State private var displayedMakerQuery:MakerCatalogQuery?
    @State private var makerSuggestedNominal:Double?
    @State private var selectedMakerItem:CatalogSuggestion?
    @State private var catalogOptions:[CatalogSuggestion]=[]
    @State private var createVendor=false
    @State private var customColor=Color.gray
    @State private var colorEditorPicked=false
    @State private var replaceDraft=false
    init(model:Lager,input:IntakeWizardInput,onVerified:@escaping(Int)->Void,onExisting:((Int)->Void)?=nil,onDraftChoice:((EnrollmentDraft)->Bool)?=nil,acceptVerified:((VerifiedEnrollmentResult)->Bool)?=nil){
        self.model=model;self.input=input;self.onVerified=onVerified;self.onExisting=onExisting ?? onVerified;self.onDraftChoice=onDraftChoice;self.acceptVerified=acceptVerified
        _draft=State(initialValue:input.draft ?? model.makeEnrollmentDraft())
    }
    @FocusState private var activeField:Int?
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:18){
                Text("Schritt \(history.count+1)").font(.caption.bold()).foregroundStyle(.secondary)
                Text(title).font(.largeTitle.bold()).fixedSize(horizontal:false,vertical:true)
                if input.origin != model.origin{Text("Server gewechselt. Entwurf nicht auf einen anderen Server übertragen.").foregroundStyle(.orange)}
                else{question.disabled(busy || hasPending)}
                if busy{ProgressView(progressText.isEmpty ? "Daten werden geprüft …":progressText).frame(maxWidth:.infinity).accessibilityLabel(progressText.isEmpty ? "Daten werden geprüft":progressText)}
                if hasPending && !busy{Text(hasConflict ? "Der Server hat den Originalvorgang abgelehnt. Bitte unter Menü → Verbindung & Vorgänge prüfen.":"Die Aufnahme wurde bereits gesendet oder vorgemerkt. Nur derselbe Vorgang darf erneut geprüft werden.").font(.caption).foregroundStyle(.orange)}
                if !note.isEmpty{Text(note).font(.caption).foregroundStyle(.secondary)}
                Spacer(minLength:12)
                footer
            }.padding(20)}.formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Rolle erfassen").navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("Entwurf sichern"){saveAndClose()}.disabled(busy)}
                    ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){dismissKeyboard()}}
                    ToolbarItem(placement:.primaryAction){if !history.isEmpty{Button("Zurück"){back()}.disabled(busy || hasPending)}}
                }
        }
        .onChange(of:page){next in dismissKeyboard();if next != .photoReview{cancelLocalLabelAssist(clearCapture:true)}}
        .task{begin()}
        .task(id:page){
            if page == .review && !hasPending && draft.form == .spool && input.origin==model.origin{
                kindCapability=await model.readCarrierKindCapability()
            }
        }
        .onChange(of:model.origin){_ in localLabelInputConsumed=true;cancelLocalLabelAssist(clearCapture:true)}
        .onChange(of:model.verifiedServerID){sid in if let capture=localLabelCapture,capture.serverID != sid{cancelLocalLabelAssist(clearCapture:true)};if let expected=intentServerID,let actual=sid,expected != actual{newPhysicalConfirmed=false;intentServerID=nil};if !busy{finishVerified()}}
        .onChange(of:model.verifiedEnrollmentResult?.spoolID){_ in if !busy{finishVerified()}}
        .onChange(of:newPhysicalConfirmed){value in intentServerID=value ? model.verifiedServerID:nil}
        .onChange(of:scenePhase){phase in if phase != .active{localLabelInputConsumed=true;cancelLocalLabelAssist(clearCapture:true)};if phase == .background,!hasPending{newPhysicalConfirmed=false};if phase == .active,!busy{finishVerified()}}
        .sheet(item:$existingReviewChoice,onDismiss:finishExistingReview){choice in
            NativeInventoryReview(model:model,origin:input.origin,initialSpoolID:choice.id,expectedServerID:choice.serverID,expectedRowIdentity:choice.rowIdentity,onConfirmedExisting:{id in
                guard id==choice.id,input.origin==model.origin else{return}
                existingReviewVerifiedID=id;existingSelection=choice;existingReviewChoice=nil
            })
        }
        .sheet(isPresented:$camera,onDismiss:{if let bytes=photoBytes{photoBytes=nil;readPhoto(bytes)}}){ManufacturerPhotoCamera{data in photoBytes=data;camera=false}}
        .onChange(of:photo){item in
            photoTransferTask?.cancel();photoTicket=UUID()
            guard let item=item,page == .photo,!handedOff else{return}
            let ticket=photoTicket,expectedDraft=draft.draftID;busy=true;progressText="Foto wird geladen";note=""
            photoTransferTask=Task{
                do{let bytes=try await item.loadTransferable(type:Data.self)
                    guard !Task.isCancelled,photoTicket==ticket,photo==item,draft.draftID==expectedDraft,page == .photo,input.origin==model.origin,!handedOff else{return}
                    busy=false;guard let bytes=bytes else{note="Foto konnte nicht geladen werden. Erneut auswählen oder manuell fortfahren.";return};readPhoto(bytes)
                }catch{guard photoTicket==ticket else{return};busy=false;note="Foto konnte nicht geladen werden. Erneut auswählen oder manuell fortfahren."}
            }
        }
        .onDisappear{photoTransferTask?.cancel();photoTicket=UUID();cancelLocalLabelAssist(clearCapture:true)}
        .confirmationDialog("Vorhandenen Entwurf ersetzen?",isPresented:$replaceDraft,titleVisibility:.visible){
            Button("Neue Aufnahme beginnen",role:.destructive){guard chooseDraft(draft),model.saveEnrollmentDraft(draft,replacing:true) else{note=model.mobileStatus.isEmpty ? "Entwurf oder QR nicht eindeutig.":model.mobileStatus;return};physicalIntent = .undecided;newPhysicalConfirmed=false;page = .physicalIntent;history=[]}
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Es gibt bereits einen lokalen Entwurf. Du kannst ihn stattdessen fortsetzen.")}
        .interactiveDismissDisabled(busy)
    }
    private var title:String {
        switch page {
        case .resume:return "Entwurf fortsetzen?"
        case .physicalIntent:return "Welche physische Rolle?"
        case .existingRole:return "Vorhandene Rolle auswählen"
        case .condition:return "Ist die Rolle neu oder gebraucht?"
        case .photo:return "Herstelleretikett fotografieren"
        case .photoReview:return "Etikettangaben prüfen"
        case .catalog:return "Passender Katalogartikel?"
        case .form:return "Komplettrolle oder Refill?"
        case .known:return "Stimmt dieses Produkt?"
        case .vendor:return "Welcher Hersteller?"
        case .material:return "Welches Material?"
        case .name:return "Wie heißt das Produkt?"
        case .color:return "Welche Farbe hat die Rolle?"
        case .customColor:return "Eigene Farbe auswählen"
        case .diameter:return "Welcher Durchmesser?"
        case .nominal:return "Nettogewicht laut Etikett?"
        case .remainingSource:return "Wie viel ist noch da?"
        case .remainingValue:return "Restgewicht netto in Gramm?"
        case .densitySource:return "Woher stammt die Dichte?"
        case .densityValue:return "Dichte bestätigen"
        case .vendorPermission:return "Hersteller bei Bedarf anlegen?"
        case .review:return "Alles korrekt?"
        }
    }
    @ViewBuilder private var question:some View {
        switch page {
        case .resume:resumeQuestion
        case .physicalIntent:physicalIntentQuestion
        case .existingRole:existingRoleQuestion
        case .condition:conditionQuestion
        case .photo:photoQuestion
        case .photoReview:photoReviewQuestion
        case .catalog:catalogQuestion
        case .form:formQuestion
        case .known:knownQuestion
        case .vendor:vendorQuestion
        case .material:materialQuestion
        case .name:TextField("Produktname auf Etikett",text:$draft.name).textFieldStyle(.roundedBorder).focused($activeField,equals:167)
        case .color:colorQuestion
        case .customColor:customColorQuestion
        case .diameter:TextField("z. B. 1,75 mm",text:Binding(get:{draft.diameterText ?? ""},set:{draft.diameterText=$0})).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:170)
        case .nominal:VStack(alignment:.leading,spacing:9){
            if let hint=makerSuggestedNominal,let item=selectedMakerItem,makerLookupKey?.matches(item)==true{Text("Kataloghinweis: \(KnownProductMatchPolicy.displayNumber(hint)) g. Tatsächliches Nenngewicht selbst eingeben und bestätigen; kein Etikettbeleg.").font(.caption)}
            TextField("Nettogewicht in g",text:$draft.labelNet).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:171)
        }
        case .remainingSource:remainingSourceQuestion
        case .remainingValue:remainingValueQuestion
        case .densitySource:densitySourceQuestion
        case .densityValue:densityValueQuestion
        case .vendorPermission:vendorPermissionQuestion
        case .review:reviewQuestion
        }
    }
    private var resumeQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            if let saved=model.savedEnrollmentDraft {
                Text("\(saved.vendor ?? "") · \(saved.name)").font(.headline)
                Text("Vorhandene Angaben bleiben erhalten. Nicht belegte Dichte wird erneut eingeordnet.").font(.caption)
                big("Entwurf fortsetzen"){guard chooseDraft(saved) else{return};draft=saved;physicalIntent = .undecided;newPhysicalConfirmed=false;page = hasPending ? .review:.physicalIntent;history=[];note=""}
            }
            big("Neue Rolle beginnen"){replaceDraft=true}.disabled(model.onlineEnrollments.contains(where:{$0.draftID==model.savedEnrollmentDraft?.draftID}) || model.onlineV5Edits.contains(where:{$0.draftID==model.savedEnrollmentDraft?.draftID}))
        }
    }

    private var physicalIntentQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Ist genau diese Rolle schon im Lager erfasst? Ein Produktbarcode oder S/N ist keine einzelne Rollen-ID.")
            ForEach(model.savedEnrollmentContinuations,id:\.operationID){pin in
                big("Bereits gespeicherte HL-"+String(format:"%06d",pin.spoolID)+" abschließen"){
                    guard !busy else{return};busy=true;Task{await model.refresh(allowReplay:false);busy=false;guard model.enrollmentContinuationReady(pin),input.origin==model.origin,!handedOff else{note="Dieselbe Rolle noch nicht frisch bestätigt.";return};handedOff=true;onExisting(pin.spoolID)}
                }
            }
            big("Vorhandene physische Rolle"){physicalIntent = .existing;newPhysicalConfirmed=false;go(.existingRole)}
            big("Weitere physische Rolle hinzufügen"){physicalIntent = .additional;newPhysicalConfirmed=false;go(.condition)}
        }
    }
    private var existingRoleQuestion:some View {
        VStack(alignment:.leading,spacing:8){
            Text("Wähle dieselbe physische Rolle. Es wird keine neue HL-ID angelegt.").font(.caption)
            TextField("HL, Material, Farbe",text:$existingSearch).textFieldStyle(.roundedBorder).focused($activeField,equals:206)
            ScrollView{VStack(alignment:.leading,spacing:8){
                ForEach(existingSpools(product:nil).filter{existingSearch.isEmpty || $0.hl.localizedCaseInsensitiveContains(existingSearch) || $0.title.localizedCaseInsensitiveContains(existingSearch)}){spool in
                    existingRoleButton(spool,product:nil)
                }
            }}.frame(maxHeight:320)
            if !model.reviewFresh || model.verifiedServerID==nil{
                Button("Bestand aktuell prüfen"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)
            }
        }
    }
    private func existingSpools(product:EnrollmentProduct?)->[Spool] {
        let ids=PhysicalRoleIntakePolicy.visibleExistingIDs(stock:model.stock,productID:product?.productID,expectedIDs:product?.existingSpoolIDs)
        return model.stock.filter{ids.contains($0.id)}
    }
    private func existingRoleButton(_ spool:Spool,product:EnrollmentProduct?)->some View {
        let route=PhysicalRoleIntakePolicy.route(spoolID:spool.id,stock:model.stock,review:model.reviewState,carriers:model.carriers,fresh:model.freshPhysical && model.reviewFresh,serverID:model.verifiedServerID)
        return Button{
            chooseExistingPhysicalRole(spool,product:product)
        }label:{
            VStack(alignment:.leading,spacing:3){
                Text(spool.hl+" · "+spool.title).font(.headline)
                if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==spool.id}){Text("Vorhandenes HC-Etikett · "+carrier.attachmentText).font(.caption)}
                Text(route == .review ? "Vorhandene Rolle bestätigen":model.reviewState?.rows.first(where:{$0.spoolID==spool.id})?.reviewStatus=="NOT_SCOPED" ? "Vorhandene Rolle auswählen":"Bereits erfasst – dieselbe Rolle verwenden").font(.caption)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.buttonStyle(.bordered).disabled(route == .hold || busy)
    }
    private func chooseExistingPhysicalRole(_ spool:Spool,product:EnrollmentProduct?){
        guard !hasPending,!handedOff,!busy,input.origin==model.origin,scenePhase == .active,let sid=model.verifiedServerID,
              product==nil || product?.serverID==sid,
              existingSpools(product:product).contains(where:{$0.id==spool.id}),
              let row=model.reviewState?.rows.first(where:{$0.id==spool.id && !$0.archived}) else{return}
        let route=PhysicalRoleIntakePolicy.route(spoolID:spool.id,stock:model.stock,review:model.reviewState,carriers:model.carriers,fresh:model.freshPhysical && model.reviewFresh,serverID:sid)
        guard route != .hold else{note="Rollenidentität nicht frisch bestätigt.";return}
        physicalIntent = .existing;newPhysicalConfirmed=false
        let pin=IntakeExistingReviewChoice(id:spool.id,serverID:sid,rowIdentity:row.rowIdentity,productID:product?.productID)
        existingSelection=pin
        if route == .review{
            existingReviewChoice=pin
        }else{finishExistingSelection(pin)}
    }
    private func finishExistingSelection(_ pin:IntakeExistingReviewChoice){
        guard !hasPending,!handedOff,input.origin==model.origin,scenePhase == .active,model.freshPhysical,model.reviewFresh,model.verifiedServerID==pin.serverID,
              model.stock.filter({$0.id==pin.id && $0.archived != true && (pin.productID==nil || $0.filament?.id==pin.productID)}).count==1,
              model.reviewState?.rows.contains(where:{$0.id==pin.id && !$0.archived && $0.rowIdentity==pin.rowIdentity && ($0.reviewStatus=="NOT_SCOPED" || $0.reviewStatus=="CONFIRMED" && $0.markerValid)})==true else{
            note="Vorhandene Rolle noch nicht exakt bestätigt. Entwurf bleibt erhalten.";return
        }
        // Existing physical role: deliberately no enrollment or new HL.
        model.dropEnrollmentDraft(draft);handedOff=true;onExisting(pin.id)
    }
    private var conditionQuestion:some View {
        VStack(spacing:12){
            big("Neu · original versiegelt"){chooseCondition(.sealed)}
            big("Gebraucht / bereits geöffnet"){chooseCondition(.used)}
            Button("Zustand unbekannt – Entwurf speichern"){draft.condition = .unknown;saveAndClose()}.buttonStyle(.borderless)
            if let state=draft.condition{Text("Bisher: \(state == .sealed ? "Neu":"Gebraucht")").font(.caption)}
        }
    }
    private var photoQuestion:some View {
        VStack(spacing:12){
            if UIImagePickerController.isSourceTypeAvailable(.camera){big("Foto aufnehmen"){camera=true}}
            PhotosPicker(selection:$photo,matching:.images){Label("Foto auswählen",systemImage:"photo.on.rectangle").frame(maxWidth:.infinity)}.buttonStyle(.bordered).controlSize(.large)
            Button("Ohne Foto weiter"){afterPhoto()}.buttonStyle(.borderless)
            Text("Texterkennung läuft auf diesem iPhone. Nur erkannte Angaben werden übernommen.").font(.caption)
        }
    }
    @ViewBuilder private var photoReviewQuestion:some View {
        ScrollView{VStack(alignment:.leading,spacing:9){
            Text([draft.material,draft.name].filter{!$0.isEmpty}.joined(separator:" / ")).font(.headline)
            if let facts=draft.labelFacts {
                if let name=facts.name,!draft.name.isEmpty,LabelFacts.norm(name) != LabelFacts.norm(draft.name) {Text("Foto nennt \(name), Entwurf \(draft.name) - bitte korrigieren.").font(.caption).foregroundStyle(.orange)}
                if let mat=facts.material,!draft.material.isEmpty,LabelFacts.norm(mat) != LabelFacts.norm(draft.material) {Text("Material erkannt: \(mat) - bitte prüfen.").font(.caption).foregroundStyle(.orange)}
                if let dia=facts.diameter,let old=IntakeDraftPolicy.number(draft.diameterText),dia != old {Text("Durchmesser erkannt: \(dia) mm - bitte prüfen.").font(.caption).foregroundStyle(.orange)}
                if let net=facts.netGrams,let old=IntakeDraftPolicy.number(draft.labelNet),net != old {Text("Netto erkannt: \(net) g - bitte prüfen.").font(.caption).foregroundStyle(.orange)}
            }
            TextField("Material",text:$draft.material).textFieldStyle(.roundedBorder).focused($activeField,equals:281)
            TextField("Name / Farbname",text:$draft.name).textFieldStyle(.roundedBorder).focused($activeField,equals:282)
            if let vendor=draft.vendor{Text("Hersteller: "+vendor)}
            TextField("Durchmesser (mm)",text:Binding(get:{draft.diameterText ?? ""},set:{draft.diameterText=$0})).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:284)
            TextField("Etikett-Netto (g)",text:$draft.labelNet).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:285)
            TextField("Artikelcode (falls vorhanden)",text:$draft.code).textFieldStyle(.roundedBorder).textInputAutocapitalization(.characters).focused($activeField,equals:286)
            TextField("Gedrucktes S/N (optional)",text:Binding(get:{draft.printedLabelSN ?? ""},set:{draft.printedLabelSN=PrintedManufacturerLabelSN.clean($0)})).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled().focused($activeField,equals:287)
            if draft.printedLabelSN != nil{Text("Gedrucktes S/N kann sich wiederholen. Es ist keine eindeutige Rollen-ID.").font(.caption).foregroundStyle(.secondary)}
            if let choices=draft.labelFacts?.printedLabelSNCandidates,choices.count>1{Text("Mehrere S/N erkannt. Bei Bedarf eins bestätigen.").font(.caption).foregroundStyle(.orange);ForEach(choices,id:\.self){value in Button(value){draft.printedLabelSN=value}.buttonStyle(.bordered)}}
            if let facts=draft.labelFacts {
                if facts.articleConflict {
                    Text("Mehrere Codes erkannt – richtigen Artikelcode wählen oder korrigieren.").font(.caption).foregroundStyle(.orange)
                    ForEach(facts.articleCandidates,id:\.self){code in Button(code){draft.code=code}.buttonStyle(.bordered)}
                }
                ForEach(facts.nozzleBands,id:\.self){band in
                    Text(temperatureBandText(band)).font(.caption)
                }
                if let min=facts.bedMin,let max=facts.bedMax{Text("Bett: \(min)–\(max) °C").font(.caption)}
                if let heat=facts.spoolHeatBelow{Text("Spule: <\(heat) °C (keine Düsentemperatur)").font(.caption)}
                if let density=facts.density{Text("Dichte laut Etikett: \(density) g/cm³").font(.caption)}
            }
            temperatureReviewFields
            localLabelAssistPanel
            photoAdditionalEvidence
            Text("Bestätigte Hersteller-/Etikettwerte werden nach erfolgreicher Aufnahme separat abgeglichen. Nur Düse, normales Bett und Spulengrenze sind zentral unterstützt. Kein Druckprofil; abweichende vorhandene Werte werden nicht überschrieben.").font(.caption).foregroundStyle(.secondary)
            big("Angaben prüfen und weiter"){
                guard draft.labelConflicts.isEmpty else{note="Widersprüchliche Etikettangaben bitte auswählen oder als Entwurf speichern.";return}
                guard draft.temperatureInputValid else{note="Temperaturen: beide Grenzen in ganzen Grad Celsius eingeben oder beide leer lassen; Reihenfolge und Werte prüfen.";return}
                if input.forceSpool,draft.condition == .sealed,draft.labelFacts?.isRefill==true{note="Aufdruck meldet Refill. Bitte ohne freien HC-QR als Nachfüllpackung erfassen. Entwurf bleibt erhalten.";return}
                if (draft.code.isEmpty || EnrollmentOperation.validCode(draft.code)) && PrintedManufacturerLabelSN.valid(draft.printedLabelSN){draft.confirmedLabelEvidence=true;if draft.form==nil{go(.form)}else{afterForm()}}
                else{note="Artikelcode ungültig. Bitte korrigieren."}
            }
            Button("Weiteres Foto ergänzen"){photo=nil;go(.photo)}.buttonStyle(.borderless)
        }}
    }
    private func temperatureField(_ title:String,_ field:LabelTemperatureField,_ focus:Int)->some View {
        VStack(alignment:.leading,spacing:3){Text(title).font(.caption);TextField(title,text:Binding(get:{draft.temperatureInput(field)},set:{value in draft.setTemperatureInput(field,value);persistDraft()})).keyboardType(.numberPad).textFieldStyle(.roundedBorder).focused($activeField,equals:focus)}
    }
    private var temperatureReviewFields:some View {
        VStack(alignment:.leading,spacing:8){
            Text("Temperaturangaben (optional, °C)").font(.headline)
            Text("Nur tatsächlich auf Etikett/Herstellerangaben gelesene Werte. Leer lassen, wenn unbekannt. Einzelwert: Min. und Max. gleich eingeben.").font(.caption)
            HStack{temperatureField("Düse min.",.nozzleMin,289);temperatureField("Düse max.",.nozzleMax,290)}
            HStack{temperatureField("Normales Bett min.",.bedMin,291);temperatureField("Normales Bett max.",.bedMax,292)}
            temperatureField("Spulengrenze: unter",.spoolHeat,293)
            if draft.manualTemperatureInput != nil{Text("Manuell ergänzt/korrigiert. Foto-Ablesungen bleiben oben erhalten. Bestätigung ist erforderlich.").font(.caption);Button("Manuelle Eingaben auf Foto-Werte zurücksetzen"){draft.resetTemperatureInput();persistDraft()}.buttonStyle(.borderless)}
            if !draft.temperatureInputValid{Text("Noch nicht gültig: beide Grenzen, ganze °C und richtige Reihenfolge prüfen.").foregroundStyle(.orange).font(.caption)}
            if let notes=draft.labelFacts?.temperatureContextNotes,!notes.isEmpty{Text("Besondere Platte/erste Schicht oder nicht zugeordnete Varianten: nur lokal, keine automatische Bett-/Düsen-Zuordnung.").font(.caption).foregroundStyle(.orange);ForEach(notes,id:\.self){Text($0).font(.caption)}}
        }
    }
    @ViewBuilder private var localLabelAssistPanel:some View {
        VStack(alignment:.leading,spacing:6){
            Label("Lokale Apple Intelligence (freiwillig)",systemImage:"sparkles").font(.caption.bold())
            Text(localLabelStatusSummary).font(.caption)
        if let capture=localLabelCapture,localCaptureCurrent(capture),LocalLabelModel.available,!LocalLabelAssist.missing(in:draft).isEmpty {
            VStack(alignment:.leading,spacing:6){
                if localLabelRunning {
                    HStack{ProgressView().accessibilityLabel("Lokaler KI-Etikettvorschlag");Text("Etiketttext wird lokal geprüft …").font(.caption);Spacer();Button("Abbrechen"){cancelLocalLabelAssist(clearCapture:false)}.buttonStyle(.borderless)}
                }else if localLabelSuggestions.isEmpty{
                    Button{requestLocalLabelAssist()}label:{Label("Fehlende Namen mit lokaler KI prüfen",systemImage:"sparkles")}.buttonStyle(.bordered)
                }
                ForEach(localLabelSuggestions){suggestion in
                    VStack(alignment:.leading,spacing:3){
                        Text(suggestion.field.title+": "+suggestion.value).font(.caption.bold())
                        Text(suggestion.proposal.quote).font(.caption2).foregroundStyle(.secondary)
                        Button("Vorschlag übernehmen"){acceptLocalLabelSuggestion(suggestion)}.buttonStyle(.bordered)
                    }
                }
                if !localLabelStatus.isEmpty{Text(localLabelStatus).font(.caption).foregroundStyle(.secondary)}
                Text("Nur lokaler Etiketttext. Angaben werden erst nach deiner Auswahl übernommen.").font(.caption2).foregroundStyle(.secondary)
            }
        }else if !localLabelStatus.isEmpty{Text(localLabelStatus).font(.caption).foregroundStyle(.secondary)}
        }
    }
    private var localLabelStatusSummary:String {
        switch LocalLabelAssistProgress.resolve(available:LocalLabelModel.available,missing:!LocalLabelAssist.missing(in:draft).isEmpty,scopeCurrent:localLabelCapture.map{localCaptureCurrent($0)}==true,running:localLabelRunning,attempted:localLabelAttempted,accepted:localLabelAcceptedCount){
        case .accepted:return "\(localLabelAcceptedCount) lokaler Vorschlag übernommen; noch nicht automatisch gespeichert."
        case .running:return "Lokale KI wird angefragt; du kannst abbrechen."
        case .notNeeded:return "Nicht benötigt: keine geeigneten fehlenden Namensangaben; keine KI-Nutzung."
        case .unavailable:return "Lokales Modell derzeit nicht verfügbar. Normale OCR und manuelle Eingabe bleiben möglich."
        case .freshPhotoNeeded:return "Für lokale KI ein aktuelles Etikettfoto aufnehmen. Noch kein KI-Vorschlag übernommen."
        case .available:return "Verfügbar, noch nicht verwendet. Nur bei Bedarf antippen."
        case .attempted:return "Lokale KI angefragt; noch kein Vorschlag übernommen."
        }
    }
    private func localCaptureCurrent(_ capture:LocalLabelCapture)->Bool {
        page == .photoReview && scenePhase == .active && physicalIntent == .additional && !handedOff && !hasPending && !busy && capture.draftID==draft.draftID && capture.origin==draft.origin && capture.origin==input.origin && input.origin==model.origin && capture.serverID==model.verifiedServerID && capture.draftServerID==draft.serverID
    }
    private func cancelLocalLabelAssist(clearCapture:Bool){
        localLabelTicket=UUID();localLabelTask?.cancel();localLabelWatchdog?.cancel();localLabelTask=nil;localLabelWatchdog=nil;localLabelRunning=false;localLabelSuggestions=[];localLabelStatus=""
        if clearCapture{localLabelCapture=nil;localLabelAcceptedCount=0;localLabelAttempted=false}
    }
    private func requestLocalLabelAssist(){
        guard let capture=localLabelCapture,localCaptureCurrent(capture),LocalLabelModel.available,!localLabelRunning else{return}
        let fields=LocalLabelAssist.missing(in:draft);guard !fields.isEmpty else{return}
        cancelLocalLabelAssist(clearCapture:false);localLabelAttempted=true;localLabelRunning=true
        let ticket=localLabelTicket,expectedDraft=draft
        localLabelTask=Task{
            let proposals=await LocalLabelModel.proposals(text:capture.text,fields:fields)
            guard !Task.isCancelled,localLabelTicket==ticket else{return}
            localLabelWatchdog?.cancel();localLabelWatchdog=nil;localLabelTask=nil;localLabelRunning=false
            guard localCaptureCurrent(capture),draft==expectedDraft else{localLabelStatus="Entwurf geändert; lokale Vorschläge verworfen.";return}
            localLabelSuggestions=LocalLabelAssist.suggestions(text:capture.text,draft:draft,proposals:proposals)
            localLabelStatus=localLabelSuggestions.isEmpty ? "Keine eindeutig belegte Ergänzung. Manuell weiter möglich.":""
        }
        localLabelWatchdog=Task{
            do{try await Task.sleep(nanoseconds:8_000_000_000)}catch{return}
            guard !Task.isCancelled,localLabelTicket==ticket else{return}
            cancelLocalLabelAssist(clearCapture:false);localLabelStatus="Lokale KI nicht rechtzeitig verfügbar. Manuell weiter möglich."
        }
    }
    private func acceptLocalLabelSuggestion(_ suggestion:LocalLabelSuggestion){
        guard let capture=localLabelCapture,localCaptureCurrent(capture),localLabelSuggestions.contains(suggestion),LocalLabelAssist.accept(suggestion,text:capture.text,draft:&draft) else{localLabelSuggestions.removeAll{$0.id==suggestion.id};localLabelStatus="Vorschlag nicht mehr eindeutig; bitte manuell prüfen.";return}
        localLabelAcceptedCount+=1;localLabelSuggestions.removeAll{$0.id==suggestion.id};catalogSearchedKeys.removeAll();makerSearchedKeys.removeAll();displayedMakerQuery=nil;makerSuggestedNominal=nil;selectedMakerItem=nil;catalogOptions=[];known=nil;knownRejected=false
    }
    private var photoAdditionalEvidence:some View {VStack(alignment:.leading,spacing:6){
            if let facts=draft.labelFacts{
                ForEach(facts.localLabelLines,id:\.self){line in Text(line).font(.caption)}
                if facts.isRefill != nil{Text("Verpackungsart ist ein Etikett-Hinweis. Die tatsächliche Form bestätigen.").font(.caption)}
            }
            ForEach(draft.labelConflicts){conflict in
                VStack(alignment:.leading,spacing:4){
                    Text(conflict.title).font(.caption.bold()).foregroundStyle(.orange)
                    ForEach(conflict.options,id:\.self){value in Button(value){draft.resolveLabelConflict(conflict.id,choosing:value);persistDraft()}.buttonStyle(.bordered)}
                    if conflict.id=="bed" || conflict.id=="spoolHeat" || conflict.id=="unclassifiedTemp" || conflict.id=="nozzle" || conflict.id.hasPrefix("nozzle "){Button("Nicht zuordnen (nur lokal behalten)"){draft.deferTemperatureConflict(conflict.id);persistDraft()}.buttonStyle(.bordered)}
                }
            }
    }}
    private func temperatureBandText(_ band:LabelTemperatureBand)->String {
        let temperature="Düse: \(band.min)–\(band.max) °C"
        if let lo=band.speedMin,let hi=band.speedMax{return temperature+" bei \(lo)–\(hi) mm/s"};return temperature
    }
    private var catalogQuestion:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:10){
                Text(displayedMakerQuery==nil ? "Exakter Vergleich von Name, Material, Durchmesser und Nettogewicht. Katalogdaten sind Vorschläge, keine Herstellerbestätigung.":"Passender Herstellerartikel aus dem Katalog. Variante auswählen; Nenngewicht der echten Rolle danach separat bestätigen. Keine Farb- oder Gewichtsannahme.").font(.caption)
                ForEach(catalogOptions){item in
                    Button{acceptCatalog(item)}label:{
                        HStack{
                            if let hex=item.row.colorHex,let swatch=EnrollmentDraftColor.custom(name:draft.name,hex:hex,exact:false){RoundedRectangle(cornerRadius:5).fill(colorFor(swatch.hex)).frame(width:30,height:30)}
                            VStack(alignment:.leading){Text(item.maker+" · "+(item.row.name ?? "")).font(.headline)
                                Text(item.row.weight.map{"Katalogvariante \(KnownProductMatchPolicy.displayNumber($0)) g"} ?? "Nenngewicht offen").font(.caption)
                                Text(item.row.density.map{"Katalogdichte \($0) g/cm³"} ?? "Dichte offen").font(.caption)
                            };Spacer();Image(systemName:"checkmark.circle")
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.bordered)
                }
                Button("Keiner passt – fehlende Angaben ergänzen"){catalogOptions=[];displayedMakerQuery=nil;nextFact()}.buttonStyle(.borderless)
            }
        }
    }
    private func acceptCatalog(_ item:CatalogSuggestion){
        if let query=displayedMakerQuery {
            guard query==makerLookupKey,query.matches(item),catalogOptions.contains(where:{$0.id==item.id}),let proposedName=item.row.name else{note="Kataloghinweis passt nicht mehr zur Aufnahme.";return}
            // Deliberate user selection of the displayed product name; original printed evidence stays in labelFacts.
            draft.name=proposedName;makerSuggestedNominal=item.row.weight;selectedMakerItem=item
            if draft.densityText==nil,let hint=item.row.density,hint.isFinite,(0.1...30).contains(hint){draft.catalogDensityHint=hint}
            displayedMakerQuery=nil;catalogOptions=[];if let next=makerLookupKey{makerSearchedKeys.insert(next)}
            if let key=catalogLookupKey{catalogSearchedKeys.insert(key)}
            nextFact();return
        }
        guard draft.applyCatalog(item) else{note="Katalogdaten passen nicht exakt zur Aufnahme.";return}
        if let key=catalogLookupKey{catalogSearchedKeys.insert(key)}
        if let key=makerLookupKey{makerSearchedKeys.insert(key)}
        catalogOptions=[];nextFact()
    }
    private var formQuestion:some View {
        VStack(spacing:12){
            if let refill=draft.labelFacts?.isRefill{Text(refill ? "Etikett-Hinweis: Nachfüllpackung":"Etikett-Hinweis: Komplettrolle").font(.caption)}
            big("Komplettrolle"){draft.form = .spool;afterForm()}
            big("Nachfüllpackung (Refill)"){draft.form = .refillPack;draft.carrierKind=nil;afterForm()}
        }
    }
    private func knownColorHex(_ product:EnrollmentProduct)->String? {
        guard let colors=model.stock.first(where:{$0.filament?.id==product.productID})?.filament?.colors,colors.count==1,let color=colors.first,color.alpha==255 else{return nil}
        return String(color.hex.prefix(6))
    }
    private func knownMatch(_ product:EnrollmentProduct)->KnownProductMatch {
        KnownProductMatchPolicy.evaluate(draft,product:product,verifiedServerID:model.verifiedServerID,knownColorHex:knownColorHex(product))
    }
    private func finishExistingReview(){
        guard let id=existingReviewVerifiedID,let pin=existingSelection,id==pin.id else{return}
        existingReviewVerifiedID=nil;finishExistingSelection(pin)
    }
    private var knownQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            if let product=known {
                let match=knownMatch(product)
                let knownNameDiffers=match == .nameDiffers
                let resolvedUnmapped=resolvedProductProof.map{$0.origin==model.origin && $0.query.serverID==model.verifiedServerID && $0.query.matches(draft) && $0.response.articleRelation=="UNMAPPED_OBSERVATION" && $0.response.matchesDetail(product,query:$0.query)}==true && !(draft.color.map{color in color.exactHex && knownColorHex(product).map{color.hex.caseInsensitiveCompare($0) != .orderedSame}==true} ?? false)
                let existing=existingSpools(product:product)
                Text(product.product.vendor+" · "+product.product.name).font(.headline)
                Text(product.product.material+" · "+KnownProductMatchPolicy.displayNumber(product.product.diameter)+" mm · "+KnownProductMatchPolicy.displayNumber(product.product.netGrams)+" g")
                if product.product.name.localizedCaseInsensitiveContains("(Altbestand)"){Text("Altbestand ist eine alte Katalogbezeichnung, keine Rollen-ID.").font(.caption).foregroundStyle(.secondary)}
                if let spool=model.stock.first(where:{$0.filament?.id==product.productID}){MaterialColorSwatches(colors:spool.filament?.colors ?? [],vendor:spool.filament?.vendor?.name,spoolDesign:model.spoolDesignDefault(vendorID:spool.filament?.vendor?.id))}
                if let evidence=knownEvidence{ForEach(evidence.lines,id:\.self){Text($0).font(.caption)}}
                if match == .hardConflict{Text(product.reason ?? "Artikelcode, Hersteller, Material, Gewicht, Durchmesser, Kaufart oder bestätigte Farbe widersprechen sich. Bitte korrigieren.").font(.caption).foregroundStyle(.orange)}
                if knownNameDiffers{Text("Bezeichnung auf dem Etikett weicht ab. Vergleiche die tatsächliche Farbe und das Produkt; nur bei Übereinstimmung bestätigen.").font(.caption).foregroundStyle(.orange)}
                if let resolved=resolvedProductProof,resolved.product.productID==product.productID,resolved.product.productRowIdentity==product.productRowIdentity,let c=resolved.response.candidate {
                    Text("Vorhandenes Produkt: \(c.activeCount) aktive, \(c.archivedCount) archivierte Rollen. Der Artikelcode bestimmt keine physische Rolle.").font(.caption)
                    if c.archivedCount>0{Text("Ist dies dieselbe archivierte Rolle, zuerst den archivierten Bestand separat pr\u{00fc}fen; nicht als neue Rolle anlegen.").font(.caption).foregroundStyle(.orange)}
                    if resolvedUnmapped{Text("Gelesener Barcode ist nicht als Produktartikel hinterlegt. Er bleibt im Originalbeleg; keine automatische Zuordnung oder neue Aufnahme daraus.").font(.caption).foregroundStyle(.orange)}
                }
                if !existing.isEmpty && (match != .hardConflict || resolvedUnmapped) {
                    Text("Ist es eine dieser bereits erfassten physischen Rollen?").font(.headline)
                    ScrollView{VStack(alignment:.leading,spacing:6){
                        ForEach(existing){spool in existingRoleButton(spool,product:product)}
                    }}.frame(maxHeight:200)
                    Text("Gedrucktes S/N und Artikelcode können sich wiederholen. Eine weitere physische Rolle bekommt eine eigene HL-ID.").font(.caption)
                }
                if !model.reviewFresh && !product.existingSpoolIDs.isEmpty{
                    Button("Bestand aktuell prüfen"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)
                }
                big(knownNameDiffers ? "Weitere physische Rolle hinzufügen (Produkt/Farbe bestätigt)":"Weitere physische Rolle hinzufügen"){
                    physicalIntent = .additional;newPhysicalConfirmed=false
                    acceptKnown(product,confirmNameDifference:knownNameDiffers)
                }.disabled(match == .hardConflict || (!product.existingSpoolIDs.isEmpty && !model.reviewFresh))
                Button("Code oder Etikett korrigieren"){known=nil;knownEvidence=nil;resolvedProductProof=nil;duplicateProductProof=nil;knownRejected=false;go(.photoReview)}.buttonStyle(.borderless)
            }
        }
    }
    private var vendorQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            TextField("Hersteller / Marke",text:Binding(get:{draft.vendor ?? ""},set:{draft.vendor=$0})).textFieldStyle(.roundedBorder).focused($activeField,equals:383)
            Menu("Vorhandene Hersteller"){
                ForEach(Array(Set(model.stock.compactMap{$0.filament?.vendor?.name})).sorted(),id:\.self){name in Button(name){draft.vendor=name}}
            }
        }
    }
    private var materialQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            TextField("Material",text:$draft.material).textFieldStyle(.roundedBorder).focused($activeField,equals:391)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:80))]){ForEach(["PLA","PLA+","PETG","ABS","ASA","TPU","HIPS","PC","PA"],id:\.self){mat in Button(mat){draft.material=mat;nextFact()}.buttonStyle(.bordered)}}
        }
    }
    private var colorQuestion:some View {
        VStack(spacing:12){
            LazyVGrid(columns:[GridItem(.adaptive(minimum:75))],spacing:10){ForEach(EnrollmentDraftColor.swatches){entry in swatchButton(entry)}}
            if let name=draft.preferredColorDescription{Text("Farbbezeichnung: "+name).font(.headline)}
            big("Eigene Farbe / HEX"){openColorEditor()}
            Text("Repräsentativen Farbton auswählen; kein Herstellerfarbcode wird geraten. Der Server speichert hier einen visuellen RGB-Wert, keine Metallic-/Matt-Oberfläche oder mehrere Verlaufsfarben.").font(.caption)
        }
    }
    private func swatchButton(_ entry:EnrollmentDraftColor)->some View {
        Button{if draft.chooseVisualSwatch(entry){nextFact()}else{note="Farbbezeichnung bitte prüfen."}}label:{
            VStack{SpoolGlyph(colors:FilamentColor.read(single:entry.hex,multi:nil),vendor:draft.vendor);Text(entry.name).font(.caption)}
        }.buttonStyle(.plain)
    }
    private var customColorQuestion:some View {
        VStack(spacing:10){
            TextField("Farbname / Beschreibung",text:Binding(get:{draft.colorEditorSeed.name},set:{draft.editColorName($0);persistDraft()})).textFieldStyle(.roundedBorder).focused($activeField,equals:409)
            if let printed=draft.labelFacts?.colorName{Text("Vom Etikett: "+printed).font(.caption)}
            Text("Ein visueller Näherungsfarbton; Beschreibung kann z. B. Metallic, matt oder Farbwechsel enthalten. Keine automatische HEX-Ableitung.").font(.caption)
            ColorPicker("Repräsentativen Farbton wählen",selection:Binding(get:{customColor},set:{value in customColor=value;colorEditorPicked=true;if let hex=hexFromColor(){draft.editColorHex(hex);persistDraft()}}),supportsOpacity:false)
            Button("Ausgewählten Farbton als Näherung übernehmen"){guard colorEditorPicked,let hex=hexFromColor() else{return};draft.editColorHex(hex);applyColor()}.buttonStyle(.bordered).disabled(!colorEditorPicked)
            TextField("6-stelliger RGB-HEX",text:Binding(get:{draft.colorEditorSeed.hex},set:{draft.editColorHex($0);colorEditorPicked=false;persistDraft()})).textInputAutocapitalization(.characters).textFieldStyle(.roundedBorder).focused($activeField,equals:412)
            Toggle("Ausdrücklich belegter Hersteller-HEX-Code",isOn:Binding(get:{draft.colorEditorSeed.exact},set:{draft.confirmColorHexEvidence($0);persistDraft()}))
            big("HEX-Wert übernehmen"){applyColor()}
        }
    }
    private var remainingSourceQuestion:some View {
        VStack(spacing:12){
            if draft.condition == .sealed {
                Text("Versiegelt · Netto laut Etikett: \(draft.labelNet) g").font(.headline)
                big("Nettogewicht übernehmen"){draft.remainingText=draft.labelNet;draft.remainingProvenance = .labelNominal;draft.confirmedRemaining=true;afterRemaining()}
            }else{
                big("Netto gewogen (ohne Spule)"){draft.remainingProvenance = .measuredNet;draft.confirmedRemaining=false;go(.remainingValue)}
                big("Restmenge selbst geschätzt"){draft.remainingProvenance = .userEstimate;draft.confirmedRemaining=false;go(.remainingValue)}
                Button("Unbekannt – Entwurf speichern"){draft.remainingText=nil;draft.remainingProvenance=nil;draft.confirmedRemaining=false;saveAndClose()}.buttonStyle(.borderless)
            }
        }
    }
    private var remainingValueQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            Text(draft.remainingProvenance == .measuredNet ? "Nur Filament, nicht Gesamtgewicht mit Spule.":"Deine Schätzung bleibt ausdrücklich als Schätzung gespeichert.").font(.caption)
            TextField("Restmenge in g",text:Binding(get:{draft.remainingText ?? ""},set:{draft.remainingText=$0;draft.confirmedRemaining=false})).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:432)
            Text("0 bis \(draft.labelNet) g; kein automatisches Übernehmen der Nennmenge bei gebraucht.").font(.caption)
        }
    }
    private var densitySourceQuestion:some View {
        VStack(spacing:12){
            if let old=draft.densityText,!old.isEmpty{Text("Bisheriger Wert: \(old) g/cm³ · Herkunft bitte bestätigen.").font(.caption)}
            big("Belegter Herstellerwert"){if draft.densityProvenance == .userApprovedMaterialEstimate || draft.catalogDensityHint != nil{draft.densityText=draft.confirmedLabelEvidence==true ? draft.labelFacts?.density.map{String($0)}:nil};draft.densityProvenance = .manufacturerValue;draft.confirmedDensityEstimate=false;go(.densityValue)}
            if let hint=draft.catalogDensityHint {
                big("Katalogdichte \(hint) als Schätzung bestätigen"){draft.densityText=String(hint);draft.densityProvenance = .userApprovedMaterialEstimate;draft.confirmedDensityEstimate=true;afterDensity()}
            }
            big("Materialwert schätzen"){draft.densityProvenance = .userApprovedMaterialEstimate;draft.confirmedDensityEstimate=false;go(.densityValue)}
            Button("Dichte unbekannt – Entwurf speichern"){draft.densityProvenance=nil;draft.confirmedDensityEstimate=nil;saveAndClose()}.buttonStyle(.borderless)
        }
    }
    private var densityValueQuestion:some View {
        VStack(alignment:.leading,spacing:12){
            TextField("g/cm³",text:Binding(get:{draft.densityText ?? ""},set:{draft.densityText=$0;draft.confirmedDensityEstimate=false})).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($activeField,equals:449)
            if draft.densityProvenance == .userApprovedMaterialEstimate,let estimate=IntakeDraftPolicy.materialDensityReference(draft.material){
                Button("Vorschlag \(String(format:"%.2f",estimate)) g/cm³ übernehmen"){draft.densityText=String(estimate)}.buttonStyle(.bordered)
                Text("Richtwert, kein Herstellerwert. Automatische Verbrauchsberechnung bleibt für geschätzte Angaben gesperrt.").font(.caption)
            }else{Text("Nur einen tatsächlich belegten Herstellerwert bestätigen.").font(.caption)}
        }
    }
    private var vendorPermissionQuestion:some View {
        VStack(spacing:12){
            Text(draft.vendor ?? "Hersteller unbekannt").font(.headline)
            big("Ja, falls noch nicht vorhanden"){createVendor=true;go(.review)}
            big("Nein, nur vorhandenen Hersteller verwenden"){createVendor=false;go(.review)}
        }
    }
    @ViewBuilder private var carrierKindChoice:some View {
        if draft.form == .spool,let cap=kindCapability,cap.serverID==model.verifiedServerID {
            HStack{
                Text("Spulentyp (optional)")
                Spacer()
                Menu(draft.carrierKind?.display ?? "Unbekannt"){
                    ForEach(CarrierKind.allCases){kind in Button(kind.display){draft.carrierKind=kind;persistDraft()}}
                }.buttonStyle(.bordered)
            }
            Text("Nur Beschreibung; Aufkleber und Entsorgung bleiben getrennt.").font(.caption).foregroundStyle(.secondary)
        }else if draft.carrierKind != nil{
            Text("Spulentyp auf diesem Server derzeit nicht verfügbar.").font(.caption).foregroundStyle(.orange)
            Button("Ohne Spulentyp speichern"){draft.carrierKind=nil;persistDraft()}.buttonStyle(.borderless)
        }
    }
    private var reviewQuestion:some View {
        VStack(alignment:.leading,spacing:8){
            Text("\(draft.vendor ?? "") · \(draft.name)").font(.headline)
            Text("\(draft.material) · \(IntakeDraftPolicy.number(draft.diameterText).map(KnownProductMatchPolicy.displayNumber) ?? "-") mm")
            if let raw=draft.printedLabelSN{Text("Gedrucktes S/N: "+raw).font(.caption);Text("Kann sich wiederholen; eigene HL-ID bleibt eindeutig.").font(.caption).foregroundStyle(.secondary)}
            if let color=draft.color {HStack{RoundedRectangle(cornerRadius:5).fill(colorFor(color.hex)).frame(width:28,height:23);Text(color.name+" · #"+color.hex)};Text(color.exactHex ? "Bestätigter HEX-Code" : "Gewählte visuelle Näherung. Farbtext bleibt im Entwurf; zentral Produktname und ein RGB-Wert, keine getrennten Finish-/Verlaufsdaten.").font(.caption)}
            Text("Neu / gebraucht: \(draft.condition == .sealed ? "Neu, versiegelt":"Gebraucht")")
            Text("Netto laut Etikett: \(draft.labelNet) g")
            Text("Rest: \(draft.remainingText ?? "offen") g · \(remainingName)")
            carrierKindChoice
            Text("Etikettwerte (kein Druckprofil)").font(.headline)
            if let evidence=ProductLabelEvidence.from(draft){ForEach(evidence.lines,id:\.self){Text($0).font(.caption)}}
            else if !draft.temperatureInputValid || draft.reviewedTemperatures().evidence != nil{Text("Temperaturangaben noch nicht gültig oder nicht bestätigt.").font(.caption).foregroundStyle(.orange)}
            else{Text("Keine zugeordneten Temperaturwerte; Aufnahme trotzdem möglich.").font(.caption)}
            Button("Etikett-/Temperaturangaben prüfen oder ergänzen"){go(.photoReview)}.buttonStyle(.borderless)
            if known==nil{
                let automaticSource=IntakeDraftPolicy.automaticDensity(draft)?.source
                let source=automaticSource?.provenance == draft.densityProvenance ? (automaticSource?.display ?? "Dichte") : (draft.densityProvenance == .manufacturerValue ? "Herstellerwert":"Schätzung")
                Text("Dichte: \(draft.densityText ?? "offen") g/cm³ · \(source)")
                if draft.densityProvenance == .userApprovedMaterialEstimate {
                    Text("Mit dem abschließenden Speichern bestätigst du auch den geschätzten Dichtewert. Automatische Verbrauchsberechnung bleibt dafür gesperrt.").font(.caption)
                }
                Button("Dichte ändern"){go(.densitySource)}.buttonStyle(.borderless)
            }
            if known != nil && !knownUsedReady{Text("Gebrauchte Rolle zu bereits vorhandenem Produkt: Serverfreigabe fehlt. Entwurf bleibt erhalten.").font(.caption).foregroundStyle(.orange)}
            else{
                Text("Mit Speichern bestätigst du eine weitere, bisher nicht registrierte physische Rolle. Keine Druckerzuordnung in diesem Schritt.").font(.caption)
                if !hasPending{Toggle("Diese physische Rolle ist noch nicht erfasst",isOn:$newPhysicalConfirmed).disabled(model.verifiedServerID==nil)}
            }
        }
    }
    private var footer:some View {
        Group {
            if page == .review {
                if busy{big("Wird gespeichert …",action:{}).disabled(true)}
                else if hasConflict || (known==nil && duplicateRejectionJob != nil){
                    if let job=duplicateRejectionJob,job.exactDuplicateProductRejection,pendingEnrollment==nil {
                        if let proof=duplicateProductProof,proof.matches(job:job,draft:draft,serverID:model.verifiedServerID),let c=proof.response.candidate {
                            Text("Vorhandenes Produkt: "+c.product.vendor+" / "+c.product.name+". Keine Rolle angelegt. \(c.activeCount) aktiv, \(c.archivedCount) archiviert.").font(.caption)
                            big("Zur Auswahl der vorhandenen Rolle oder eines weiteren Exemplars"){openResolvedProduct(proof,job:job)}
                        }else{big("Vorhandenes Produkt pr\u{00fc}fen"){resolveRejectedProduct(job)}}
                    }
                    big("Entwurf sichern",action:saveAndClose)
                }
                else if let proof=pendingKindSupersession{
                    Text("Bereits gespeichert: "+proof.spoolReference+"; aktueller bestätigter Typ: "+proof.currentKind.display+". Keine neue Rolle.").font(.caption).foregroundStyle(.orange)
                    big("Aufnahme abschließen – aktuellen Typ behalten",action:acceptCurrentKind)
                }
                else if pendingRetry{big("Denselben Aufnahmevorgang prüfen",action:submit)}
                else if known != nil && !knownUsedReady{big("Serverfreigabe erneut prüfen"){guard !busy,let product=known else{return};busy=true;Task{if let fresh=await model.loadKnownUsedEnrollmentProduct(product.productID){known=fresh;go(.known)}else{note="Serverfreigabe noch nicht verfügbar. Bitte später erneut prüfen."};busy=false}}}
                else{big("Weitere physische Rolle speichern",action:submit).disabled(!PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:newPhysicalConfirmed))}
            }else if [.vendor,.material,.name,.diameter,.nominal,.remainingValue,.densityValue].contains(page){
                big(page == .densityValue && draft.densityProvenance == .userApprovedMaterialEstimate ? "Schätzung ausdrücklich bestätigen":"Weiter",action:advance).disabled(!canAdvance || busy)
            }
        }.disabled(input.origin != model.origin)
    }
    private var canAdvance:Bool {
        switch page {
        case .vendor:return !(draft.vendor ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        case .material:return !draft.material.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        case .name:return !draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        case .diameter:return IntakeDraftPolicy.number(draft.diameterText).map{(1...4).contains($0)}==true
        case .nominal:return IntakeDraftPolicy.number(draft.labelNet).map{$0>0 && $0<=50000}==true
        case .remainingValue:guard let value=IntakeDraftPolicy.number(draft.remainingText),let nominal=IntakeDraftPolicy.number(draft.labelNet) else{return false};return value>=0 && value<=nominal
        case .densityValue:return IntakeDraftPolicy.number(draft.densityText).map{(0.1...30).contains($0)}==true
        default:return false
        }
    }
    private var remainingName:String {switch draft.remainingProvenance{case .labelNominal:return "Etikett-Netto";case .measuredNet:return "netto gemessen";case .userEstimate:return "geschätzt";case nil:return "unbekannt"}}
    private func big(_ title:String,action:@escaping()->Void)->some View {Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func chooseDraft(_ selected:EnrollmentDraft)->Bool {
        guard onDraftChoice?(selected) != false else{note="Dieser Entwurf oder QR ist bereits anders verknüpft. Originalvorgang prüfen.";return false}
        return true
    }
    private func begin(){
        guard !started else{return};started=true
        if let saved=model.savedEnrollmentDraft,model.onlineEnrollments.contains(where:{$0.draftID==saved.draftID}) || model.onlineV5Edits.contains(where:{$0.draftID==saved.draftID}) || model.resolvedDuplicateRejection(draft:saved) != nil{
            if onDraftChoice != nil,saved.draftID != draft.draftID{page = .resume;return}
            guard chooseDraft(saved) else{page = .resume;return};draft=saved;page = .review;return
        }
        if input.forceSpool{draft.form = .spool}
        if let saved=model.savedEnrollmentDraft,saved.draftID != draft.draftID{page = .resume}
        else if input.preselectedAdditional{guard chooseDraft(draft) else{page = .resume;return};physicalIntent = .additional;page = .condition}
        else{page = .physicalIntent}
    }
    private func dismissKeyboard(){activeField=nil;UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
    private func go(_ next:IntakePage){dismissKeyboard();if next != .photo{photoTransferTask?.cancel();photoTicket=UUID()};if next != .review{newPhysicalConfirmed=false};if page != next{history.append(page);page=next};note="";persistDraft()}
    private func back(){newPhysicalConfirmed=false;if let previous=history.popLast(){page=previous;note=""}}
    private func persistDraft(){if physicalIntent == .existing{return};if !model.saveEnrollmentDraft(draft){note=model.mobileStatus}}
    private func saveAndClose(){if model.saveEnrollmentDraft(draft){dismiss()}else{note="Entwurf konnte nicht sicher gespeichert werden."}}
    private func chooseCondition(_ condition:IntakeCondition){
        if draft.condition != condition{draft.remainingText=nil;draft.remainingProvenance=nil;draft.confirmedRemaining=false}
        draft.condition=condition
        if condition == .used || input.forceSpool{draft.form = .spool}
        if input.photoAlreadyCaptured{
            if !localLabelInputConsumed {
                localLabelInputConsumed=true
                if let capture=input.localLabelCapture,capture.draftID==draft.draftID,capture.origin==draft.origin,capture.origin==input.origin,input.origin==model.origin,capture.serverID==model.verifiedServerID,capture.draftServerID==draft.serverID,scenePhase == .active,!handedOff,!hasPending{localLabelCapture=capture}
            }
            afterPhoto()
        }else{go(.photo)}
    }
    private func readPhoto(_ bytes:Data){
        guard !busy,input.origin==model.origin,page == .photo,!handedOff else{return};cancelLocalLabelAssist(clearCapture:true);busy=true;progressText="Etikett wird erkannt .";note=""
        photoTicket=UUID();let ticket=photoTicket,expectedDraft=draft.draftID
        Task{
            do{let result=try await LabelOCR.recognize(bytes);guard photoTicket==ticket,input.origin==model.origin,page == .photo,draft.draftID==expectedDraft,!handedOff else{return}
                draft.absorbLabel(result.facts);catalogSearchedKeys.removeAll();makerSearchedKeys.removeAll();displayedMakerQuery=nil;makerSuggestedNominal=nil;selectedMakerItem=nil;catalogOptions=[];known=nil;knownRejected=false
                localLabelCapture=LocalLabelCapture.make(text:result.text,draft:draft,origin:input.origin,serverID:model.verifiedServerID)
                busy=false;afterPhoto()
            }catch{guard photoTicket==ticket else{return};busy=false;note="Etikett konnte nicht gelesen werden; nochmals fotografieren oder manuell weiter."}
        }
    }
    private func afterPhoto(){go(.photoReview)}
    private func afterForm(){
        guard !busy else{return}
        if !draft.code.isEmpty && !knownRejected {
            busy=true;progressText="Artikelcode und Produkt werden geprüft …";note=""
            Task{
                guard await waitForServer(),input.origin==model.origin else{busy=false;note="Server noch nicht verfügbar. Angaben bleiben gespeichert; bitte erneut prüfen.";return}
                let found=await model.enrollmentMatches(code:draft.code)
                guard input.origin==model.origin,scenePhase == .active else{busy=false;note="Prüfung unterbrochen. Angaben bleiben erhalten.";return}
                if found.count==1{known=await model.loadEnrollmentProduct(found[0].id);if draft.condition == .used,let legacy=known,let v4=await model.loadKnownUsedEnrollmentProduct(legacy.productID){known=v4}}
                guard input.origin==model.origin,scenePhase == .active else{busy=false;note="Prüfung unterbrochen. Angaben bleiben erhalten.";return}
                if let product=known{
                    if let spoolID=product.existingSpoolIDs.first{progressText="Bekannte Etikettwerte werden gelesen …";knownEvidence=await model.readLabelEvidence(spoolID:spoolID)?.evidence}
                    guard input.origin==model.origin,scenePhase == .active else{busy=false;note="Prüfung unterbrochen. Angaben bleiben erhalten.";return}
                    busy=false;go(.known)
                }else if found.count>0 || !model.enrollmentLookupVerified{busy=false;note="Artikelcode nicht eindeutig oder Produkt derzeit nicht aufnahmefähig. Bitte prüfen; kein neues Produkt anlegen."}
                else{busy=false;findCatalog()}
            }
        }else{findCatalog()}
    }
    private var makerLookupKey:MakerCatalogQuery?{MakerCatalogQuery.make(draft:draft,origin:input.origin,serverID:model.verifiedServerID)}
    private var selectedMakerMatchesExactKey:Bool {
        guard let item=selectedMakerItem,let key=catalogLookupKey,let query=makerLookupKey else{return false}
        return item.row.key==key.key && query.matches(item)
    }
    private var canSearchMakerCatalog:Bool{
        guard !busy,let key=makerLookupKey,input.origin==model.origin,model.endpoint != nil else{return false}
        return !selectedMakerMatchesExactKey && makerSearchedKeys.count<16 && !makerSearchedKeys.contains(key)
    }
    private func findMakerCatalog(){
        guard canSearchMakerCatalog,let key=makerLookupKey,let endpoint=model.endpoint else{nextFact();return}
        makerSearchedKeys.insert(key);busy=true;progressText="Herstellerartikel werden gesucht …";note=""
        Task{
            do{let result=try await LANClient(endpoint).makerCatalog(key)
                guard input.origin==model.origin,scenePhase == .active,makerLookupKey==key else{busy=false;catalogOptions=[];displayedMakerQuery=nil;note="Etikett oder Serverstand geändert. Bei Bedarf erneut prüfen.";return}
                catalogOptions=result.filter{key.matches($0)};busy=false
                if catalogOptions.isEmpty{displayedMakerQuery=nil;nextFact()}else{displayedMakerQuery=key;go(.catalog)}
            }catch{busy=false;guard input.origin==model.origin,scenePhase == .active,makerLookupKey==key else{return};displayedMakerQuery=nil;nextFact();note="Herstellerkatalog nicht erreichbar. Angaben bleiben erhalten."}
        }
    }
    private var catalogLookupKey:CatalogLookupAttemptKey?{CatalogLookupAttemptKey.make(draft:draft,origin:input.origin,serverID:model.verifiedServerID)}
    private var canSearchCatalog:Bool {
        guard !busy,let key=catalogLookupKey,input.origin==model.origin,model.endpoint != nil else{return false}
        return !selectedMakerMatchesExactKey && catalogSearchedKeys.count<16 && !catalogSearchedKeys.contains(key)
    }
    private func findCatalog(){
        guard canSearchCatalog,let key=catalogLookupKey,let endpoint=model.endpoint else{nextFact();return}
        catalogSearchedKeys.insert(key);busy=true;progressText="Passende Katalogprodukte werden gesucht …";note=""
        let facts=draft.catalogFacts
        Task{
            do{let results=try await LANClient(endpoint).catalog(facts)
                guard input.origin==model.origin,scenePhase == .active,catalogLookupKey==key else{busy=false;catalogOptions=[];note="Etikett oder Serverstand geändert. Bei Bedarf erneut prüfen.";return}
                displayedMakerQuery=nil;catalogOptions=draft.matchingCatalog(results)
                busy=false;if catalogOptions.isEmpty{nextFact()}else{go(.catalog)}
            }catch{busy=false;guard input.origin==model.origin,scenePhase == .active,catalogLookupKey==key else{return};nextFact();note="Katalog nicht erreichbar. Erkanntes bleibt erhalten; offene Daten bitte ergänzen."}
        }
    }
    private func acceptKnown(_ product:EnrollmentProduct,confirmNameDifference:Bool=false){
        let match=knownMatch(product)
        guard match != .hardConflict,match != .nameDiffers || confirmNameDifference else{note="Etikett und Artikelcode widersprechen sich oder die Abweichung ist nicht bestätigt.";return}
        if let f=model.stock.first(where:{$0.filament?.id==product.productID})?.filament, f.colors.count==1,let color=f.colors.first,color.alpha==255{draft.color=EnrollmentDraftColor.custom(name:product.product.name,hex:String(color.hex.prefix(6)),exact:true)}
        draft.vendor=product.product.vendor;draft.name=product.product.name;draft.material=product.product.material;draft.diameterText=String(product.product.diameter);draft.labelNet=String(product.product.netGrams);draft.productID=product.productID
        if IntakeDraftPolicy.remainingValid(draft){afterRemaining()}else{go(.remainingSource)}
    }
    private func nextFact(){
        if draft.missingFacts.contains(.material){go(.material)}else if draft.missingFacts.contains(.name){go(.name)}else if draft.missingFacts.contains(.diameter){go(.diameter)}
        else if canSearchCatalog{findCatalog()}
        else if canSearchMakerCatalog{findMakerCatalog()}
        else if draft.missingFacts.contains(.weight){go(.nominal)}
        else if draft.missingFacts.contains(.vendor){go(.vendor)}else if draft.missingFacts.contains(.color){go(.color)}
        else{
            if !knownRejected && known==nil {
                let matches=model.enrollmentDraftChoices(draft)
                if matches.count==1 {
                    busy=true;progressText="Vorhandenes Produkt wird geprüft …";Task{
                        guard await waitForServer(),scenePhase == .active else{busy=false;note="Server noch nicht bereit. Entwurf bleibt gespeichert.";return}
                        known=await model.loadEnrollmentProduct(matches[0].id)
                        if draft.condition == .used,let legacy=known,let v4=await model.loadKnownUsedEnrollmentProduct(legacy.productID){known=v4}
                        busy=false;guard input.origin==model.origin,scenePhase == .active else{return}
                        if known != nil{go(.known)}else{note="Vorhandenes Produkt derzeit nicht aufnehmbar. Entwurf bleibt gespeichert."}
                    };return
                }
            }
            if IntakeDraftPolicy.remainingValid(draft){afterRemaining()}else{go(.remainingSource)}
        }
    }
    private func afterRemaining(){
        if known != nil{go(.review)}
        else if IntakeDraftPolicy.densityValid(draft){afterDensity()}
        else if IntakeDraftPolicy.prepareAutomaticDensity(&draft){afterDensity()}
        else{go(.densitySource)}
    }
    private func afterDensity(){
        if let vendor=draft.vendor,model.stock.contains(where:{$0.filament?.vendor?.name?.caseInsensitiveCompare(vendor) == .orderedSame}){createVendor=false;go(.review)}
        else{go(.vendorPermission)}
    }
    private func advance(){
        guard canAdvance else{return}
        switch page {
        case .remainingValue:draft.confirmedRemaining=true;afterRemaining()
        case .densityValue:draft.confirmedDensityEstimate=(draft.densityProvenance == .userApprovedMaterialEstimate);afterDensity()
        default:nextFact()
        }
    }
    private func colorFor(_ hex:String)->Color {guard let c=FilamentColor.parse(hex) else{return .gray};return Color(red:Double(c.red)/255,green:Double(c.green)/255,blue:Double(c.blue)/255)}
    private func hexFromColor()->String? {var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;guard UIColor(customColor).getRed(&r,green:&g,blue:&b,alpha:&a) else{return nil};func c(_ v:CGFloat)->Int{Int((max(0,min(1,v))*255).rounded())};return String(format:"%02X%02X%02X",c(r),c(g),c(b))}
    private func openColorEditor(){
        let seed=draft.colorEditorSeed
        colorEditorPicked=EnrollmentDraftColor.custom(name:seed.name,hex:seed.hex,exact:false) != nil
        if colorEditorPicked{customColor=colorFor(seed.hex)}else{customColor = .gray}
        go(.customColor)
    }
    private func applyColor(){guard draft.confirmColorEditor() else{note="Bitte Farbname und gültigen 6-stelligen HEX-Wert eingeben.";return};nextFact()}
    private func waitForServer() async->Bool {
        var requested=false
        for _ in 0..<120 {
            guard input.origin==model.origin,scenePhase == .active,!Task.isCancelled else{return false}
            if !model.busy && !model.mutationBusy && !model.dataMutationBusy {
                if model.verifiedServerID != nil{return true}
                if requested{return false}
                requested=true;await model.refresh(allowReplay:false)
            }else{try? await Task.sleep(nanoseconds:100_000_000)}
        }
        return false
    }
    private func finishVerified(){
        guard !handedOff,scenePhase == .active,input.origin==model.origin,
              let result=model.verifiedEnrollmentResult,result.draftID==draft.draftID,result.origin==model.origin,result.serverID==model.verifiedServerID else{return}
        guard acceptVerified?(result) != false else{note="Rolle bereits gespeichert. Derselbe QR und Entwurf müssen erneut eindeutig bestätigt werden.";return}
        handedOff=true;onVerified(result.spoolID)
    }
    private func acceptCurrentKind(){
        guard !busy,!handedOff,!hasConflict,input.origin==model.origin,let proof=pendingKindSupersession else{return}
        busy=true;note="";progressText="Bereits gespeicherte Rolle wird exakt geprüft."
        Task{
            if let job=pendingEnrollment,job.kindSupersession==proof{await model.acknowledgeEnrollmentKindSupersession(job,deferEvidence:true)}
            else if let job=pendingV5,job.kindSupersession==proof{await model.acknowledgeV5KindSupersession(job,deferEvidence:true)}
            busy=false;finishVerified()
            if !handedOff{note=model.mobileStatus}
        }
    }
    private func resolveRejectedProduct(_ job:PendingV5){
        guard !busy,!handedOff,job.exactDuplicateProductRejection,input.origin==model.origin,scenePhase == .active else{return}
        duplicateProductProof=nil;busy=true;progressText="Vorhandenes Produkt wird gelesen."
        Task {
            guard await waitForServer(),scenePhase == .active,let proof=await model.readDuplicateProductCandidate(job,draft:draft),proof.matches(job:job,draft:draft,serverID:model.verifiedServerID),scenePhase == .active,input.origin==model.origin else{busy=false;note="Keine eindeutige Produktfreigabe. Originalbeleg und Entwurf bleiben erhalten; nichts neu anlegen.";return}
            duplicateProductProof=proof;busy=false;note="Produkt gefunden; bitte physische Rolle ausdr\u{00fc}cklich ausw\u{00e4}hlen."
        }
    }
    private func openResolvedProduct(_ shown:ExistingProductResolverProof,job:PendingV5){
        guard !busy,!handedOff,input.origin==model.origin,scenePhase == .active,shown.matches(job:job,draft:draft,serverID:model.verifiedServerID) else{return}
        busy=true;progressText="Produkt und urspr\u{00fc}ngliche Ablehnung werden exakt gepr\u{00fc}ft."
        Task {
            guard let fresh=await model.acknowledgeDuplicateProductCandidate(shown,job:job,draft:draft),scenePhase == .active,input.origin==model.origin,model.verifiedServerID==fresh.query.serverID else{busy=false;note="Produkt oder Serverstand hat sich ge\u{00e4}ndert. Bestand erneut pr\u{00fc}fen.";return}
            resolvedProductProof=fresh;duplicateProductProof=nil;known=fresh.product;knownEvidence=nil;physicalIntent = .undecided;newPhysicalConfirmed=false;busy=false;go(.known)
        }
    }
    private func submit(){
        dismissKeyboard()
        guard !busy,!handedOff,input.origin==model.origin,!hasConflict,draft.labelConflicts.isEmpty else{return}
        guard known != nil || duplicateRejectionJob==nil else{note="Vorhandenes Produkt zuerst pr\u{00fc}fen; kein zweiter Anlagevorgang.";return}
        guard hasPending || (draft.temperatureInputValid && (draft.reviewedTemperatures().evidence==nil || draft.confirmedLabelEvidence==true)) else{go(.photoReview);note="Temperaturangaben zuerst explizit prüfen und bestätigen.";return}
        finishVerified();guard !handedOff else{return}
        guard chooseDraft(draft) else{return}
        guard hasPending || (intentServerID != nil && intentServerID==model.verifiedServerID && PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:newPhysicalConfirmed)) else{note="Bitte ausdrücklich eine weitere physische Rolle bestätigen.";return}
        guard hasPending || known==nil || knownUsedReady else{note="Serverfreigabe für gebrauchte Rolle fehlt.";return}
        guard submissionDecision(inFlight:busy) != .blocked else{note="Aufnahme derzeit nicht eindeutig freigegeben. Entwurf bleibt erhalten.";return}
        if !hasPending,known==nil,!IntakeDraftPolicy.confirmAutomaticDensity(&draft){
            note="Dichte fehlt oder wurde geändert. Bitte korrigieren.";go(.densitySource);return
        }
        busy=true;note="";progressText=hasPending ? "Originalvorgang wird geprüft …":"Rolle wird gespeichert und serverseitig geprüft …"
        if !hasPending && !model.saveEnrollmentDraft(draft){busy=false;note="Entwurf konnte nicht sicher gespeichert werden. Es wurde nichts gesendet.";return}
        Task {
            guard await waitForServer() else{busy=false;note="Server gerade nicht erreichbar. Entwurf und ggf. Originalvorgang bleiben erhalten.";return}
            finishVerified();if handedOff{busy=false;return}
            let decision=submissionDecision(inFlight:false)
            guard decision != .newOperation || (intentServerID != nil && intentServerID==model.verifiedServerID && PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:newPhysicalConfirmed)) else{busy=false;note="Keine neue physische Rolle bestätigt.";return}
            if decision == .retryEnrollment,let job=pendingEnrollment {
                guard job.status == .uncertain else{busy=false;note="Originalvorgang abgelehnt. Bitte Konflikt prüfen.";return}
                await model.retryEnrollment(job,deferEvidence:true)
            }else if decision == .retryV5,let job=pendingV5 {
                guard job.status == .uncertain else{busy=false;note="Originalvorgang abgelehnt. Bitte Konflikt prüfen.";return}
                await model.retryV5(job,deferEvidence:true)
            }else if decision == .newOperation,let product=known,knownUsedReady{
                await model.saveEnrollment(product:product,draft:draft,confirmed:newPhysicalConfirmed,physicalIntent:physicalIntent,deferEvidence:true)
            }else if decision == .newOperation,known==nil,IntakeDraftPolicy.densityValid(draft),let preflight=await model.loadV5Preflight(printedLabelSN:draft.printedLabelSN,carrierKind:draft.carrierKind){
                guard scenePhase == .active,input.origin==model.origin,model.verifiedServerID==preflight.serverID,PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:newPhysicalConfirmed) else{busy=false;return}
                await model.saveV5(preflight:preflight,draft:draft,productConfirmed:true,physicalConfirmed:newPhysicalConfirmed,physicalIntent:physicalIntent,createVendor:createVendor,deferEvidence:true)
            }else{busy=false;note="Aufnahme derzeit nicht freigegeben. Entwurf bleibt gespeichert.";return}
            busy=false;finishVerified()
            if !handedOff{note=model.mobileStatus.isEmpty ? "Noch keine bestätigte Aufnahme. Entwurf bleibt gespeichert.":model.mobileStatus}
        }
    }
}
