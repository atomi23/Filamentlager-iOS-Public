import SwiftUI
import Combine

struct AssignmentInput:Identifiable {
    enum Intent:Equatable {case newRoll,placement}
    let id=UUID()
    let origin:String
    let intent:Intent
    var preferredSpoolID:Int?=nil
    var poolProof:PoolClaimInput?=nil
    var intake:IntakeWizardInput?=nil
}
private enum AssignmentStage {
    case scan, claim(PoolClaimInput), setup(CarrierSetupInput), location(Int), intake(IntakeWizardInput), label(Int)
}
struct NativeAssignmentWizard:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:AssignmentInput
    @Environment(\.dismiss) private var dismiss
    @State private var stage:AssignmentStage = .scan
    @State private var started=false
    var body:some View {
        stageContent.onAppear {
            guard !started else{return};started=true
            if let proof=input.poolProof,proof.origin==model.origin{stage = .claim(proof)}
            else if let id=input.preferredSpoolID{routeToSpool(id)}
            else if let intake=input.intake{stage = .intake(intake)}
            else if input.intent == .newRoll{stage = .intake(IntakeWizardInput(origin:input.origin))}
        }
    }
    @ViewBuilder private var stageContent:some View {
        if input.origin != model.origin {
            NavigationStack{Text("Server gewechselt. Vorgang neu starten.").toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}}
        }else{
            switch stage {
            case .scan:
                AssignmentScanPage(model:model,nfc:nfc,intent:input.intent,onSpool:routeToSpool,onPool:{stage = .claim($0)},onNew:{stage = .intake(IntakeWizardInput(origin:input.origin))})
            case .claim(let proof):
                // Replaces the content of this one sheet rather than presenting another assignment sheet.
                NativePoolClaim(model:model,nfc:nfc,input:proof,onContinueCarrier:{value in stage = .setup(value)})
            case .setup(let carrier):
                NativeCarrierSetup(model:model,nfc:nfc,input:carrier,onPlacement:{id in stage = .location(id)})
            case .location(let id):
                NativePlacementPage(model:model,origin:input.origin,spoolID:id,onRescan:{nfc.cancel();stage = .scan})
            case .intake(let intake):
                NativeIntakeWizard(model:model,input:intake,onVerified:{id in stage = .label(id)})
            case .label(let id):
                IntakeLabelPage(model:model,nfc:nfc,origin:input.origin,spoolID:id,onPool:{stage = .claim($0)},onSkip:{routeToSpool(id)})
            }
        }
    }
    private func routeToSpool(_ id:Int){
        guard input.origin==model.origin,model.stock.contains(where:{$0.id==id && $0.archived != true}) else{stage = .scan;return}
        nfc.cancel()
        if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==id}),!carrier.active {
            stage = .setup(CarrierSetupInput(origin:input.origin,spoolID:id))
        }else{stage = .location(id)}
    }
}

private struct AssignmentScanPage:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let intent:AssignmentInput.Intent
    let onSpool:(Int)->Void
    let onPool:(PoolClaimInput)->Void
    let onNew:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera=false
    @State private var cameraCode:String?
    @State private var awaitingNFC=false
    @State private var manual=""
    @State private var status=""
    @State private var choiceCode:String?
    @State private var search=""
    @State private var showInventory=false
    private var choices:[Spool] {
        model.stock.filter{spool in
            if let code=choiceCode,spool.filament?.articleNumber?.caseInsensitiveCompare(code) != .orderedSame{return false}
            return search.isEmpty || spool.hl.localizedCaseInsensitiveContains(search) || spool.title.localizedCaseInsensitiveContains(search)
        }
    }
    var body:some View {
        NavigationStack {
            List {
                Section(intent == .newRoll ? "Freien HC-QR zuerst scannen":"Rolle erkennen"){
                    Button("QR / Barcode mit Kamera scannen"){awaitingNFC=false;nfc.cancel();cameraCode=nil;camera=true}.buttonStyle(.borderless)
                    Button("NFC-Tag lesen"){nfc.cancel();awaitingNFC=true;nfc.read()}.buttonStyle(.borderless).disabled(!NFCController.available)
                    TextField("HL- oder HC-ID eingeben",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Bekannte Rolle prüfen"){awaitingNFC=false;nfc.cancel();resolve(manual,cameraProof:false)}.buttonStyle(.borderless)
                    Text(nfc.status).font(.caption)
                    if !status.isEmpty{Text(status).font(.caption)}
                }
                if intent == .newRoll {
                    Section{Button("Neue Rolle ohne HC-QR aufnehmen",action:onNew).buttonStyle(.borderless)}
                }
                Section("Oder bekannte Rolle auswählen"){
                    Button(showInventory ? "Bestand zuklappen":"Bestand öffnen"){showInventory.toggle()}.buttonStyle(.borderless)
                    if showInventory{
                    if choiceCode != nil{Button("Alle Rollen anzeigen"){choiceCode=nil}}
                    TextField("HL, Material, Farbe",text:$search)
                    ForEach(choices){spool in spoolRow(spool)}
                    }
                }
            }.navigationTitle(intent == .newRoll ? "Neue Rolle":"Rolle zuweisen / umsetzen")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}}}
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraCode{cameraCode=nil;resolve(raw,cameraProof:true)}}){CodeScanner{raw in cameraCode=raw;camera=false}}
        .onReceive(nfc.$result.compactMap{$0}){raw in guard awaitingNFC else{return};awaitingNFC=false;resolve(raw,cameraProof:false)}
        .onDisappear{if awaitingNFC{nfc.cancel()}}
    }
    private func spoolRow(_ spool:Spool)->some View {
        Button{onSpool(spool.id)}label:{
            VStack(alignment:.leading,spacing:4){Text(spool.hl+" · "+spool.title).font(.headline);MaterialColorSwatches(colors:spool.filament?.colors ?? []);Text(spool.location ?? "Ort unbekannt").font(.caption)}
        }.buttonStyle(.borderless)
    }
    private func resolve(_ raw:String,cameraProof:Bool){
        guard let ep=model.endpoint else{return}
        choiceCode=nil;let scan=ep.classify(raw)
        if let id=PlacementPolicy.resolvedSpool(scan,stock:model.stock,carriers:model.carriers){onSpool(id);return}
        switch scan {
        case .carrier(let ref):
            if let label=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=label.exactURL(ep),model.carriers?.poolAvailable==true {
                guard cameraProof,raw==url.absoluteString else{status="Freier HC-QR: bitte den aufgedruckten Code mit Kamera scannen.";return}
                var preferred:Int?;if case .spool(let sid)?=model.scan,model.eligiblePoolSpool(sid){preferred=sid}
                onPool(PoolClaimInput(origin:model.origin,hc:ref,scannedURL:url,preferredSpoolID:preferred));return
            }
            status="Träger auf diesem Server nicht bekannt. Bestand aktualisieren."
        case .product(let code):choiceCode=code;showInventory=true;status="Artikelcode erkannt. Bitte die genaue physische Rolle auswählen."
        case .pack:status="Refill-Packung: zuerst über den wiederverwendbaren HC-Träger übernehmen."
        default:status="Keine eindeutige bekannte Rolle auf diesem Server."
        }
    }
}

private struct NativePlacementPage:View {
    @ObservedObject var model:Lager
    let origin:String
    let spoolID:Int
    let onRescan:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var target:SlotEditorInput?
    @State private var confirmed=false
    @State private var shelf=""
    @State private var shelfConfirmed=false
    @State private var saving=false
    @State private var message=""
    private var spool:Spool?{model.stock.first(where:{$0.id==spoolID})}
    private var row:SlotRow?{model.slots?.rows?.first(where:{$0.id==spoolID})}
    private var fresh:Bool{origin==model.origin && model.verifiedServerID != nil && model.pending==nil && !model.busy && !model.mutationBusy && !model.dataMutationBusy && !saving}
    private var hasReportedPlacement:Bool{model.slots?.slots.contains(where:{$0.spoolID==spoolID})==true}
    private var current:Slot?{guard let state=model.slots else{return nil};return PlacementPolicy.currentLocalSlot(state:state,spoolID:spoolID)}
    private var targets:[Slot]{guard fresh,let state=model.slots else{return []};return PlacementPolicy.eligibleTargets(state:state,spoolID:spoolID)}
    private var shelfChoices:[String]{Array(Set(["Regal","Lager"]+model.stock.compactMap(\.location))).filter(PlacementPolicy.ordinaryShelf).sorted()}
    var body:some View {
        NavigationStack {
            Form {
                identitySection
                if let current=current {releaseSection(current)}
                else if row?.localManualSlot != nil || hasReportedPlacement {Text("Bisheriger Druckerplatz ist nicht exakt freigegeben oder wird geschützt beobachtet. Erst online prüfen, nicht überschreiben.").foregroundStyle(.orange)}
                else{headSection;shelfSection}
                bambuSection
                Section{Button("Server aktualisieren"){Task{await model.refresh()}}.buttonStyle(.borderless);Button("Andere Rolle scannen",action:onRescan).buttonStyle(.borderless)}
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                if !message.isEmpty{Text(message).font(.caption)}
            }.navigationTitle("Wo ist diese Rolle?")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Fertig"){dismiss()}.disabled(saving)}}
        }.interactiveDismissDisabled(saving)
    }
    private var identitySection:some View {
        Section("Erkannte Rolle"){
            if let spool=spool{Text(spool.hl+" · "+spool.title).font(.headline);MaterialColorSwatches(colors:spool.filament?.colors ?? []);Text("Aktueller Lagerort: "+(spool.location ?? "unbekannt")).font(.caption)}
            if let carrier=model.carriers?.carriers.first(where:{$0.currentFillID==spoolID}){Text(carrier.id).font(.caption)}
            if !fresh{Text("Serverstand nicht frisch oder Vorgang läuft. Keine physische Zuordnung möglich.").foregroundStyle(.orange).font(.caption)}
        }
    }
    private func releaseSection(_ slot:Slot)->some View {
        Section("Aktueller Druckerplatz"){
            Text(slot.display).font(.headline)
            Button("Rolle entnommen – Platz freigeben"){select(slot)}.buttonStyle(.borderless).disabled(!fresh)
            if target?.slot.id==slot.id {slotConfirmation(release:true)}
            Text("Erst den bisherigen Platz physisch freigeben, danach den neuen wählen.").font(.caption)
        }
    }
    private var headSection:some View {
        Section("WonderMaker · freie Köpfe"){
            ForEach(targets){slot in Button(slot.display){select(slot)}.buttonStyle(.borderless)}
            if targets.isEmpty{Text("Kein freigegebener leerer Kopf oder keine sichere Rolle. Belegte/unbekannte oder geschützte Plätze werden nicht überschrieben.").font(.caption)}
            if let target=target,target.slot.spoolID==nil {slotConfirmation(release:false)}
        }
    }
    private func select(_ slot:Slot){
        confirmed=false;shelfConfirmed=false
        guard let editor=model.openEditor(slot) else{target=nil;message="Platz nicht sicher freigegeben.";return}
        target=SlotEditorInput(slot:editor.slot,origin:editor.origin,revision:editor.revision,snapshotToken:editor.snapshotToken,preferredSpoolID:spoolID)
    }
    private func slotConfirmation(release:Bool)->some View {
        VStack(alignment:.leading){
            if let t=target{Text(t.slot.display).font(.headline)}
            Toggle(release ? "Genau diese Rolle wurde physisch entnommen.":"Genau diese Rolle liegt physisch in diesem Kopf.",isOn:$confirmed)
            Button(release ? "Freigabe speichern":"Zuweisung speichern"){
                guard confirmed,let t=target,fresh else{return};saving=true
                Task{await model.saveSlot(input:t,spoolID:spoolID,confirmed:true);saving=false;confirmed=false;target=nil}
            }.buttonStyle(.borderless).disabled(!confirmed || !fresh || target?.revision != model.slots?.revision || target?.snapshotToken != model.slots?.snapshotToken)
        }
    }
    private var shelfSection:some View {
        Section("Regal / Lager"){
            if !hasReportedPlacement,row?.eligible==true,let mobile=model.mobileRow(spoolID),mobile.allows(.location){
                Menu("Lagerort auswählen"){ForEach(shelfChoices,id:\.self){value in Button(value){shelf=value;shelfConfirmed=false;target=nil;confirmed=false}}}
                TextField("Eigener Lagerort",text:$shelf).onChange(of:shelf){_ in shelfConfirmed=false}
                Toggle("Rolle tatsächlich hier abgelegt.",isOn:$shelfConfirmed)
                Button("Lagerort speichern"){saveShelf(mobile)}.buttonStyle(.borderless).disabled(!shelfConfirmed || !fresh || !PlacementPolicy.ordinaryShelf(shelf) || mobile.fields.location==shelf || model.queuedEdits.contains(where:{$0.operation.spoolID==spoolID}))
            }else{Text("Kein freigegebenes Lagerort-Feld für diese Rolle. Bestehende Schutz-/Zuordnungsregeln bleiben aktiv.").font(.caption)}
        }
    }
    private func saveShelf(_ mobile:MobileRow){
        guard fresh,shelfConfirmed,PlacementPolicy.ordinaryShelf(shelf),let spool=spool,model.mobileRow(spoolID)==mobile,current==nil,!hasReportedPlacement,row?.eligible==true else{return}
        target=nil;confirmed=false;saving=true
        let input=model.editInput(spool),fields=MobileFields(location:shelf,comment:mobile.fields.comment,lotNumber:mobile.fields.lotNumber)
        Task{let ok=await model.queueEdit(input,proposed:fields);saving=false;shelfConfirmed=false;message=ok ? "Lagerort zur sicheren Synchronisierung vorgemerkt.":"Lagerort nicht gespeichert. Serverstand prüfen."}
    }
    private var bambuSection:some View {
        Section("Bambu AMS / externe Zufuhr"){
            Text("Nur beobachtet bzw. geschützt. Hier keine neue AMS-/externe Zuordnung schreiben.").font(.caption)
            ForEach((model.slots?.slots ?? []).filter{$0.printerID != 1}){slot in if slot.spoolID==spoolID{Text(slot.display+" · gemeldet").font(.caption)}}
        }
    }
}


private struct IntakeLabelPage:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let origin:String
    let spoolID:Int
    let onPool:(PoolClaimInput)->Void
    let onSkip:()->Void
    @State private var camera=false
    @State private var pending:String?
    @State private var note=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:18){
                Text("Etikett / NFC").font(.largeTitle.bold())
                if let spool=model.stock.first(where:{$0.id==spoolID}){Text(spool.hl+" · "+spool.title).font(.headline)}
                Text("Rolle ist bestätigt erfasst. Jetzt einen freien vorgedruckten HC-QR auf dieser Rolle scannen oder später etikettieren.")
                Button("Freien HC-QR scannen"){pending=nil;camera=true}.buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.eligiblePoolSpool(spoolID))
                Button("Später etikettieren – Standort wählen",action:onSkip).buttonStyle(.bordered).controlSize(.large)
                if !note.isEmpty{Text(note).font(.caption)}
                Spacer()
            }.padding(20).navigationTitle("Rolle erfassen").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        }.sheet(isPresented:$camera,onDismiss:{if let raw=pending{pending=nil;resolve(raw)}}){CodeScanner{raw in pending=raw;camera=false}}
    }
    private func resolve(_ raw:String){
        guard origin==model.origin,model.eligiblePoolSpool(spoolID),let ep=model.endpoint,case .carrier(let ref)=ep.classify(raw),
              let row=model.carriers?.labelPool?.first(where:{$0.id==ref && $0.state=="reserved"}),let url=row.exactURL(ep),raw==url.absoluteString else{note="Kein freier exakter HC-QR dieses Servers. Bitte den vorgedruckten Etikettcode prüfen.";return}
        onPool(PoolClaimInput(origin:origin,hc:ref,scannedURL:url,preferredSpoolID:spoolID))
    }
}
