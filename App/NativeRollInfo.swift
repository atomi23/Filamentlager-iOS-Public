import SwiftUI
import Combine

/// Reading is non-mutating; an explicit button opens the separate guided attachment flow.
@MainActor struct NativeRollInfo:View {
    @ObservedObject var model:Lager
    let origin:String
    @StateObject private var nfc=NFCController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var waitingNFC=false
    @State private var camera=false
    @State private var cameraValue:String?
    @State private var raw:String?
    @State private var aliasResult:AliasReplacementLabel?
    @State private var aliasChecking=false
    @State private var readID:UUID?
    @State private var lookupFailed=false
    @State private var readServer:String?
    @State private var assignment:AssignmentInput?
    @State private var aliasWizard=false
    @State private var aliasSpoolID:Int?
    @State private var printedLabel:SpoolPrintedLabelSN?
    @State private var carrierKindState:CarrierKindSnapshot?
    @State private var carrierSetup:CarrierSetupInput?
    @State private var choosingOriginal=false
    @State private var originalID:Int?
    @State private var originalServerID:String?
    private var result:RollInfoIdentity? {
        guard origin==model.origin,let ep=model.endpoint,let value=raw else{return nil}
        if aliasChecking{return nil}
        if lookupFailed || (readServer != nil && readServer != model.verifiedServerID){return .unknown}
        if let a=aliasResult,case .carrier(let ref)=ep.classify(value),ref==a.labelID{
            if a.status=="RETIRED" || a.status=="UNKNOWN"{return .unknown}
            if ["CURRENT","REPLACEMENT_PENDING"].contains(a.status),let id=a.fillID,(a.generation ?? 0)>1 || a.status=="REPLACEMENT_PENDING"{
                guard model.aliasFresh,model.aliasCarrier(spoolID:id)?.id==a.stableCarrierID else{return .unknown}
                return .carrier(a.labelID,id,a.active==true)
            }
        }
        return RollInfoPolicy.resolve(value,endpoint:ep,stock:model.stock,carriers:model.carriers)
    }
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:16){
                if origin != model.origin{Text("Server gewechselt. Bitte neu öffnen.")}
                else if let id=originalID,let sid=originalServerID {BambuAliasWizard(model:model,origin:origin,serverID:sid,spoolID:id,onDone:{originalID=nil;originalServerID=nil})}
                else if choosingOriginal {originalChoices}
                else if aliasChecking{ProgressView("Etikett wird serverseitig gelesen")}
                else if let value=result {details(value)}
                else{startPage}
                if model.busy{ProgressView("Bestand wird gelesen …")}
                if model.carriers?.carrierErrors?.isEmpty==false || model.slots?.errors?.isEmpty==false {Text("Server meldet einen Konflikt – Zuordnung nur als gemeldeter Stand anzeigen.").font(.caption).foregroundStyle(.orange)}
                if !model.freshPhysical{Text(model.cachedAt.map{"Offline / letzter gespeicherter Stand: "+$0.formatted()} ?? "Noch kein bestätigter Serverbestand").font(.caption).foregroundStyle(.orange)}
                Spacer(minLength:0)
            }.padding(20).navigationTitle("Rollen-Info").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}}}
        }.sheet(isPresented:$camera,onDismiss:{if let v=cameraValue{cameraValue=nil;read(v)}}){CodeScanner{value in cameraValue=value;camera=false}}
        .sheet(item:$assignment){input in NativeAssignmentWizard(model:model,nfc:nfc,input:input)}
        .sheet(item:$carrierSetup){input in NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:input))}
        .sheet(isPresented:$aliasWizard){if let id=aliasSpoolID{AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:origin,spoolID:id)}}

        .onReceive(nfc.$result.compactMap{$0}){value in guard waitingNFC else{return};waitingNFC=false;read(value)}
        .onChange(of:scenePhase){phase in if phase == .background{readID=nil;aliasChecking=false;lookupFailed=true;waitingNFC=false;nfc.cancel()}}
        .task{await model.refresh(allowReplay:false)}
        .onDisappear{readID=nil;aliasChecking=false;nfc.cancel()}
    }
    private var startPage:some View {VStack(alignment:.leading,spacing:14){
        Text("Welche Rolle?").font(.largeTitle.bold())
        Text("NFC-Tag oder QR-Code lesen. Es wird nichts beschrieben, zugeordnet oder verändert.")
        big("QR mit Kamera lesen",icon:"qrcode.viewfinder"){waitingNFC=false;nfc.cancel();cameraValue=nil;camera=true}
        big("NFC lesen",icon:"wave.3.right.circle"){nfc.cancel();waitingNFC=true;nfc.read()}.disabled(!NFCController.available)
        Text(nfc.status).font(.caption)
        Button("Bambu-Rolle kennzeichnen"){choosingOriginal=true;Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered)
    }}
    private func big(_ title:String,icon:String,action:@escaping()->Void)->some View {Button(action:action){Label(title,systemImage:icon).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func read(_ value:String){
        guard origin==model.origin,!aliasChecking,scenePhase == .active else{return}
        let ticket=UUID(),initialServer=model.verifiedServerID
        readID=ticket;raw=value;aliasResult=nil;printedLabel=nil;carrierKindState=nil;aliasChecking=true;lookupFailed=true
        Task{
            defer{if readID==ticket{readID=nil;aliasChecking=false}}
            if !model.busy{await model.userRefresh()}
            guard readID==ticket,scenePhase == .active,raw==value,origin==model.origin,
                  let ep=model.endpoint,let sid=model.verifiedServerID,initialServer==nil || initialServer==sid else{return}
            if model.aliasFresh,case .carrier(let id)=ep.classify(value){
                guard let a=await model.aliasLookup(id,host:origin,serverID:sid),readID==ticket,
                      scenePhase == .active,raw==value,origin==model.origin,model.verifiedServerID==sid,
                      a.labelID==id else{return}
                aliasResult=a
            }
            readServer=sid;lookupFailed=false
        }
    }
    @ViewBuilder private func details(_ value:RollInfoIdentity)->some View {
        switch value {
        case .spool(let id):roll(id,label:nil)
        case .carrier(let ref,let id,let active):roll(id,label:ref+" · "+(model.carriers?.carriers.first(where:{$0.id==ref})?.attachmentText ?? (active ? "Aktiv":"Noch nicht aktiviert")))
        case .freeCarrier(let ref):Text("Freier HC-Aufkleber").font(.largeTitle.bold());Text(ref).font(.headline.monospaced());Text("Noch keiner Rolle zugeordnet.")
        case .pack(let ref,let id,let consumed):roll(id,label:ref+" · "+(consumed ? "Refill bereits übernommen":"Refill-Packung bereit"))
        case .unknown:if lookupFailed || readServer != model.verifiedServerID{Text("Etikett nicht bestätigt. Serverstand aktualisieren und denselben Aufkleber prüfen.").foregroundStyle(.orange)}else{Text(aliasResult?.status=="RETIRED" ? "Alter QR stillgelegt":"Nicht eindeutig erkannt").font(.title2.bold());Text("Keine eindeutige physische Rolle oder kein bekanntes Etikett auf diesem Server. Ein Artikelbarcode allein bezeichnet keine einzelne Rolle.")}
        }
        big("Weitere Rolle lesen",icon:"qrcode.viewfinder"){raw=nil;aliasResult=nil;aliasChecking=false;printedLabel=nil;carrierKindState=nil;waitingNFC=false;nfc.cancel()}
        Button("Serverstand aktualisieren"){if let raw{read(raw)}}.buttonStyle(.bordered).disabled(model.busy)
    }
    @ViewBuilder private func roll(_ id:Int,label:String?)->some View {
        if let s=model.stock.first(where:{$0.id==id}) {
            Text(s.hl).font(.title2.monospaced().bold())
            Text(s.filament?.name ?? "Produkt unbekannt").font(.title.bold())
            Text("Hersteller: "+(s.filament?.vendor?.name ?? "unbekannt"))
            Text("Material: "+(s.filament?.material ?? "unbekannt"))
            MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
            if let label=printedLabel,label.serverID==model.verifiedServerID,label.spoolID==s.id,let raw=label.manufacturerLabelSN {
                Text("Gedrucktes S/N: "+raw).font(.caption.monospaced())
                if label.hasRepeatedPrintedLabel{Text("Mehrfacher Etikettcode; Rollen-ID bleibt eindeutig.").font(.caption)}
            }
            if let state=carrierKindState,state.serverID==model.verifiedServerID,state.spoolID==s.id{Text("Spulentyp: "+state.carrierKind.display).font(.caption)}
            Text(RollInfoPolicy.weightDescription(s)).font(.headline).task(id:s.id){printedLabel=await model.readPrintedLabelSN(spoolID:s.id);carrierKindState=await model.readCarrierKind(spoolID:s.id)}
            location(s)
            if let label=label {Text(label).font(.caption.monospaced())}
            else if let c=model.carriers?.carriers.first(where:{$0.currentFillID==id}),let ep=model.endpoint,let link=ep.carrierURL(c.id),RollInfoPolicy.resolve(link.absoluteString,endpoint:ep,stock:model.stock,carriers:model.carriers) == .carrier(c.id,id,c.active) {Text(c.id+" · "+c.attachmentText).font(.caption.monospaced())}
            else{Text("Kein bekannter HC-Träger").font(.caption)}
            if model.aliasRequiresV2(id){
                Button("Etikett / Standort im Assistenten"){aliasSpoolID=id;aliasWizard=true}.buttonStyle(.borderedProminent)
            }else if let c=model.carriers?.carriers.first(where:{$0.currentFillID==id}),c.active {
                Button("Regal oder Druckerplatz wählen"){
                    guard model.verifiedServerID==readServer else{return}
                    assignment=AssignmentInput(origin:origin,intent:.placement,preferredSpoolID:id)
                }.buttonStyle(.borderedProminent).disabled(model.busy || model.verifiedServerID==nil)
            }else if let c=model.carriers?.carriers.first(where:{$0.currentFillID==id}),!c.active,c.aliasUpgradeRequired != true {
                Button("Etikett einrichten / Verpackungszustand wählen"){
                    guard origin==model.origin,let setup=model.existingCarrierAttachmentInput(c) else{return}
                    nfc.cancel();waitingNFC=false;carrierSetup=setup
                }.buttonStyle(.borderedProminent).disabled(!model.canOpenExistingCarrierAttachment(c))
            }
            if let row=model.slots?.rows?.first(where:{$0.id==id}),row.rfidProtected || row.nativeBambuTagged==true {Label("Geschützter Original-RFID · nur Anzeige",systemImage:"lock.fill").font(.caption)
                if originalLabel(id) != nil {Button("Bambu-Rolle kennzeichnen"){openOriginal(id)}.buttonStyle(.bordered)}
            }
        }else{Text("Rolle nicht im geladenen Bestand.")}
    }

    private func originalLabel(_ id:Int)->BatchLabel? {
        guard let ep=model.endpoint,model.origin==origin,model.verifiedServerID != nil else{return nil}
        return BambuAliasPolicy.label(endpoint:ep,stock:model.stock,state:model.slots,spoolID:id,fresh:model.freshPhysical,reviewConfirmed:model.reviewFresh && model.reviewState?.confirmedIDs.contains(id)==true)
    }
    private func openOriginal(_ id:Int){
        guard originalLabel(id) != nil,let sid=model.verifiedServerID else{return}
        nfc.cancel();waitingNFC=false;originalServerID=sid;originalID=id;choosingOriginal=false
    }
    private var originalChoices:some View {
        VStack(alignment:.leading,spacing:10){
            Text("Welche Original-Bambu-Rolle?").font(.title2.bold())
            Text("Nur bestehende eindeutig geschützte Rollen. Die HL-ID bleibt unverändert.").font(.caption)
            ScrollView{VStack(alignment:.leading){
                ForEach(model.stock.filter{originalLabel($0.id) != nil}){s in
                    Button{openOriginal(s.id)}label:{HStack{VStack(alignment:.leading){Text(s.hl).font(.headline);Text(s.title).font(.caption);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))};Spacer();Image(systemName:"chevron.right")}}.buttonStyle(.bordered)
                }
            }}.frame(maxHeight:280)
            Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy)
            Button("Zurück"){choosingOriginal=false}.buttonStyle(.bordered)
        }
    }
    private func location(_ spool:Spool)->some View {
        let hits=(model.slots?.slots ?? []).filter{$0.spoolID==spool.id && (!model.dynamicBambuProjection || $0.printerID==1)}
        let value:String
        if let conflict=model.currentBambuManualConflict(spool.id){value=conflict.display+" · manuelle Rolle im Wechselkonflikt"}
        else if let original=model.currentObservedOriginal(spool.id){value=original.display+" · "+(original.status=="CONFLICT_HOLD" ? "Original erkannt, Wechsel offen":original.statusText(fresh:model.bambuManualFresh))}
        else if let manual=model.currentBambuManual(spool.id) {value=manual.display+" · manuell zentral erfasst (keine AMS-Erkennung)"}
        else if hits.count==1,let slot=hits.first {value=(slot.printerID != 1 && ["A1","A2","A3","A4"].contains(slot.slot) ? "Bambu AMS "+slot.slot:slot.display)+(slot.status=="LOCAL_CONFIRMED" && model.slots?.errors==[] ? " · zentral bestätigt":" · gemeldet / beobachtet")}
        else if hits.count>1{value="mehrere Meldungen – nicht eindeutig"}
        else if model.dynamicBambuProjection && model.slots?.rows?.contains(where:{$0.id==spool.id && ($0.rfidProtected || $0.nativeBambuTagged==true)})==true{value="Original derzeit keinem AMS-Platz eindeutig zugeordnet"}
        else{value=spool.location ?? "unbekannt"}
        return Text("Standort: "+value).font(.headline)
    }
}
