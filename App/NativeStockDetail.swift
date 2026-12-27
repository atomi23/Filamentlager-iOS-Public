import SwiftUI

struct StockDetailInput:Identifiable {
    let id=UUID()
    let origin:String
    let spoolID:Int
}
private enum StockDetailAction:Identifiable {
    case edit,placement,carrier,existingCarrier(CarrierSetupInput),label(AssignmentInput),pack,refill(String),qr(ExactExistingLabelReprint,AliasDetailLabelPin?),nfc(GuidedActiveNFCIdentity),bambu(String),review,spoolDesign,aliasReplacement,aliasSameIDReplacement(AliasDetailLabelPin),aliasPlacement(AliasDetailLabelPin),visualColor(VisualColorProof)
    var id:String {
        switch self{case .edit:return "edit";case .placement:return "placement";case .carrier:return "carrier";case .existingCarrier:return "existing-carrier";case .label:return "label";case .pack:return "pack";case .refill:return "refill";case .qr:return "qr";case .nfc:return "nfc";case .bambu:return "bambu";case .review:return "review";case .spoolDesign:return "spool-design";case .aliasReplacement:return "alias-replacement";case .aliasSameIDReplacement:return "alias-same-id-replacement";case .aliasPlacement:return "alias-placement";case .visualColor:return "visual-color"}
    }
}
/// A stock tap only reads existing information. Changed data is handled by explicit contextual editors.
@MainActor struct NativeStockDetail:View {
    @ObservedObject var model:Lager
    let input:StockDetailInput
    @StateObject private var nfc=NFCController()
    @Environment(\.dismiss) private var dismiss
    @State private var action:StockDetailAction?
    private var spool:Spool?{guard input.origin==model.origin else{return nil};return model.stock.first(where:{$0.id==input.spoolID && $0.archived != true})}
    private var row:SlotRow?{model.slots?.rows?.first(where:{$0.id==input.spoolID})}
    private var protectedOriginal:Bool{row?.rfidProtected==true || row?.nativeBambuTagged==true}
    private var fresh:Bool{input.origin==model.origin && model.verifiedServerID != nil && !model.busy && !model.dataMutationBusy && !model.mutationBusy}
    private var activeCarrier:Carrier?{let matches=(model.carriers?.carriers ?? []).filter{$0.currentFillID==input.spoolID && $0.active};return matches.count==1 ? matches.first:nil}
    private var ownURL:URL?{guard fresh,!protectedOriginal,!model.aliasDetailRequired(input.spoolID),let carrier=activeCarrier else{return nil};return model.ownNFC(carrier)}
    private var canEdit:Bool{guard input.origin==model.origin,row != nil,!protectedOriginal,let mobile=model.mobileRow(input.spoolID),mobile.valid,mobile.editable else{return false};return !mobile.allowedFields.isEmpty}
    private var canPlace:Bool{guard fresh,!protectedOriginal,!model.aliasDetailRequired(input.spoolID),let row=row else{return false};return row.eligible || row.localManualSlot != nil || row.manualBambuSlot != nil}
    private var originalAlias:BatchLabel?{guard fresh,let ep=model.endpoint else{return nil};return BambuAliasPolicy.label(endpoint:ep,stock:model.stock,state:model.slots,spoolID:input.spoolID,fresh:model.freshPhysical,reviewConfirmed:model.reviewFresh && model.reviewState?.confirmedIDs.contains(input.spoolID)==true)}
    private var reviewRow:InventoryReviewRow?{model.reviewState?.rows.first(where:{$0.id==input.spoolID && !$0.archived})}
    @State private var printedLabel:SpoolPrintedLabelSN?
    @State private var carrierKindState:CarrierKindSnapshot?
    @State private var chooseCarrierKind=false
    @State private var carrierKindSaving=false
    @State private var evidenceSaving=false
    @State private var labelEvidence:ProductLabelEvidence?
    @State private var labelEvidenceRead=false
    @State private var visualProof:VisualColorProof?
    @State private var visualTicket=UUID()
    @State private var visualPriorityOwner=UUID()
    @State private var visualChecking=false
    @State private var visualRetrying=false
    @Environment(\.scenePhase) private var visualScenePhase
    @State private var aliasDetailPin:AliasDetailLabelPin?
    @State private var aliasDetailReadRequest:Lager.AliasDetailRequest?
    @State private var aliasDetailTicket=UUID()
    @State private var aliasDetailChecking=false
    private var aliasDetailRequest:Lager.AliasDetailRequest? {
        guard visualScenePhase == .active,model.aliasDetailRequired(input.spoolID) else{return nil}
        return model.aliasDetailRequest(origin:input.origin,spoolID:input.spoolID)
    }
    private var currentAliasDetailPin:AliasDetailLabelPin? {
        guard let pin=aliasDetailPin,let request=aliasDetailRequest,request==aliasDetailReadRequest,pin.scope==request.scope else{return nil}
        return pin
    }
    private func refreshAliasDetail(_ request:Lager.AliasDetailRequest?) async {
        let ticket=UUID();aliasDetailTicket=ticket;aliasDetailPin=nil;aliasDetailReadRequest=nil;aliasDetailChecking=false
        guard let request=request else{return}
        aliasDetailChecking=true
        let pin=await model.readAliasDetail(request)
        guard aliasDetailTicket==ticket,!Task.isCancelled,aliasDetailRequest==request else{return}
        aliasDetailChecking=false;aliasDetailPin=pin;aliasDetailReadRequest=request
    }
    private var currentVisualProof:VisualColorProof? {
        guard let proof=visualProof,visualScenePhase == .active,proof.snapshot.spoolID==input.spoolID,proof.origin==input.origin,model.visualColorProofCurrent(proof) else{return nil};return proof
    }
    private var visualJob:PendingVisualColor?{model.onlineVisualColorEdits.first(where:{$0.operation.spoolID==input.spoolID})}
    private func refreshVisualColor() async {
        let ticket=UUID();visualTicket=ticket;visualProof=nil;visualChecking=true
        let proof=await model.loadVisualColor(spoolID:input.spoolID)
        guard ticket==visualTicket,input.origin==model.origin,visualScenePhase == .active,!Task.isCancelled else{return}
        visualChecking=false
        if let proof=proof,model.visualColorProofCurrent(proof),proof.snapshot.spoolID==input.spoolID{visualProof=proof}
    }
    private func clearVisualProof(){visualTicket=UUID();visualProof=nil;visualChecking=false}
    private func visualColorSection(_ s:Spool)->some View {VStack(alignment:.leading,spacing:6){
        if let proof=currentVisualProof {
            Text("Visuelle Filamentfarbe (Näherung)").font(.headline)
            if let visual=proof.snapshot.visual {
                MaterialColorSwatches(colors:visual.displayHexes.compactMap{FilamentColor.parse($0)},vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
                Text("Benutzergewählter Hauptfarbton #"+visual.primaryHex+"; Palette in gewählter Reihenfolge. Keine native Herstellerfarbe, kein Druckprofil.").font(.caption)
            }else{Text("Noch keine visuelle Näherung hinterlegt.").font(.caption)}
            if visualJob==nil{actionButton("Visuelle Farbe / Farbpalette bearbeiten",icon:"paintpalette"){guard model.visualColorProofCurrent(proof) else{return};action = .visualColor(proof)}.disabled(visualChecking || visualRetrying || model.busy || model.mutationBusy || model.dataMutationBusy)}
        }else if let visual=model.visualDisplayChoice(for:s) {
            Text("Benutzergewählter visueller Hauptfarbton #"+visual.primaryHex+" – zuletzt serverbestätigt, kein Herstellerfarbcode. Zum Bearbeiten Serverstand prüfen.").font(.caption).foregroundStyle(.secondary)
        }else if s.filament?.colors.isEmpty != false {
            Text(visualChecking ? "Farbfreigabe wird gelesen" : "Keine freigegebene visuelle Farbkorrektur geladen. Der native Farbwert bleibt unbekannt.").font(.caption).foregroundStyle(.secondary)
        }
        if let job=visualJob {
            Text(job.status == .conflict ? "Farbvorgang abgelehnt; bestehender Stand bleibt." : "Visueller Farbwert: Originalvorgang noch offen.").font(.caption).foregroundStyle(.orange)
            if job.status == .conflict {Button("Abgelehnten Farbwert abschließen"){model.dismissVisualColorConflict(job);Task{await refreshVisualColor()}}.buttonStyle(.bordered).disabled(model.dataMutationBusy)}
            else {Button(job.receipt==nil ? "Denselben Farb-Vorgang bewusst prüfen" : "Vorhandenen Farbbeleg erneut lesen"){guard !visualRetrying else{return};visualRetrying=true;Task{if !model.freshPhysical{await model.userRefresh()};await model.retryVisualColor(job);await refreshVisualColor();visualRetrying=false}}.buttonStyle(.bordered).disabled(visualChecking || visualRetrying || model.busy || model.mutationBusy || model.dataMutationBusy)}
            if !model.visualColorStatus.isEmpty{Text(model.visualColorStatus).font(.caption)}
        }
    }}
    private func refreshLabelEvidence() async {
        printedLabel=await model.readPrintedLabelSN(spoolID:input.spoolID)
        carrierKindState=await model.readCarrierKind(spoolID:input.spoolID)
        let snapshot=await model.readLabelEvidence(spoolID:input.spoolID)
        labelEvidenceRead=snapshot != nil;labelEvidence=snapshot?.evidence
    }
    private var evidenceSection:some View{VStack(alignment:.leading,spacing:4){
        Text("Etikettwerte · kein Druckprofil").font(.headline)
        if let evidence=labelEvidence{ForEach(evidence.lines,id:\.self){Text($0).font(.caption)}}
        else{Text(labelEvidenceRead ? "Zentral keine bestätigten Etikettwerte hinterlegt." : "Etikettwerte noch nicht verifiziert oder Server nicht erreichbar.").font(.caption).foregroundStyle(.secondary)}
        if let pending=model.onlineLabelEvidence.first(where:{$0.spoolID==input.spoolID}){Text(pending.conflict ? "Abweichende Etikettwerte – lokal aufbewahrt, nichts überschrieben.":"Etikettwerte lokal gesichert, noch nicht serverbestätigt.").font(.caption).foregroundStyle(.orange);if !pending.conflict{Button("Etikettwerte abgleichen"){
                guard !evidenceSaving,!model.busy,!model.dataMutationBusy,!model.mutationBusy else{return}
                evidenceSaving=true
                Task{await model.retryLabelEvidence(pending.id);await refreshLabelEvidence();evidenceSaving=false}
            }.buttonStyle(.bordered).disabled(evidenceSaving || model.busy || model.dataMutationBusy || model.mutationBusy)}}
    }}
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14){
                    if let s=spool{identity(s);visualColorSection(s);carrierKindSection(s);location(s);labelStatus(s);evidenceSection;actions(s)}
                    else{Label("Rolle nicht im geladenen Bestand",systemImage:"exclamationmark.triangle").font(.headline)}
                    if !model.freshPhysical{Text(model.cachedAt.map{"Offline / letzter gespeicherter Stand: "+$0.formatted()} ?? "Noch kein bestätigter Serverbestand").font(.caption).foregroundStyle(.orange)}
                    if carrierKindSaving || evidenceSaving{ProgressView("Änderung wird geprüft …")}else if model.busy{ProgressView("Bestand wird gelesen …")}
                    if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                    Button("Serverstand aktualisieren"){Task{clearVisualProof();await model.userRefresh();await refreshVisualColor();await refreshLabelEvidence()}}.buttonStyle(.bordered).disabled(model.busy || input.origin != model.origin)
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
            }.scrollDismissesKeyboard(.interactively).navigationTitle("Rollendetails").navigationBarTitleDisplayMode(.inline).toolbar{
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}}
            }
        }.sheet(item:$action,onDismiss:{nfc.cancel();Task{clearVisualProof();await model.userRefresh();await refreshVisualColor()}}){value in actionContent(value)}
        .confirmationDialog(carrierKindState?.isOriginalScope==true ? "Vollständige physische Bambu-Originalspule und Typ bestätigen?":"Spulentyp dieser physischen Rolle bestätigen?",isPresented:$chooseCarrierKind,titleVisibility:.visible){
            if let state=carrierKindState,state.editable,state.serverID==model.verifiedServerID,state.spoolID==input.spoolID{
                ForEach(CarrierKind.allCases){kind in
                    if kind==state.carrierKind{
                        Button(kind.display+" (aktuell ✓)"){chooseCarrierKind=false}
                    }else{
                        Button(kind.display+" bestätigen"){
                            guard !carrierKindSaving else{return}
                            carrierKindSaving=true
                            chooseCarrierKind=false
                            Task{
                                await model.saveCarrierKind(state,kind:kind,confirmed:true,confirmedCompletePhysicalSpool:state.isOriginalScope)
                                carrierKindState=await model.readCarrierKind(spoolID:input.spoolID)
                                carrierKindSaving=false
                            }
                        }.disabled(carrierKindSaving)
                    }
                }
            }
            Button("Abbrechen",role:.cancel){}
        }message:{Text("Nur diese tatsächliche Rolle: "+(spool?.hl ?? "unbekannt")+(carrierKindState?.isOriginalScope==true ? ". Ich bestätige eine vollständige physische Originalspule. Original-RFID, Druckerzuordnung, Gewicht und Bestand bleiben unverändert.":". Keine Stilllegung, kein neuer QR, keine Bestandsänderung."))}
         .task{model.claimVisualDetailPriority(spoolID:input.spoolID,owner:visualPriorityOwner,host:input.origin);await model.userRefresh();await refreshVisualColor();await refreshLabelEvidence()}
        .task(id:aliasDetailRequest){await refreshAliasDetail(aliasDetailRequest)}
        .onChange(of:visualScenePhase){phase in if phase != .active{clearVisualProof()}else{Task{await model.autoRefreshIfNeeded();await refreshVisualColor()}}}
        .onChange(of:model.origin){_ in clearVisualProof()}
        .onDisappear{model.releaseVisualDetailPriority(spoolID:input.spoolID,owner:visualPriorityOwner,host:input.origin);nfc.cancel();clearVisualProof()}
    }
    private func carrierKindSection(_ s:Spool)->some View {VStack(alignment:.leading,spacing:5){
        if let state=carrierKindState,state.spoolID==s.id,state.serverID==model.verifiedServerID{
            Text("Spulentyp: "+state.carrierKind.display).font(.headline)
            Text("Beschreibende Angabe; keine Freigabe zur Stilllegung oder Wiederverwendung.").font(.caption).foregroundStyle(.secondary)
            if !state.editable,let reason=state.reason,!reason.isEmpty {Text(reason).font(.caption).foregroundStyle(.secondary)}
        }
        if let job=model.onlineCarrierKindEdits.first(where:{$0.operation.spoolID==s.id}){
            Text(job.status == .conflict ? "Typkonflikt; aktueller Serverwert bleibt.":"Typvorgang noch offen.").font(.caption).foregroundStyle(.orange)
            if let message=job.message{Text(message).font(.caption).foregroundStyle(.secondary)}
            if job.status == .uncertain{Button("Denselben Typvorgang prüfen"){guard !carrierKindSaving else{return};carrierKindSaving=true;Task{if model.verifiedServerID==nil{await model.userRefresh()};await model.retryCarrierKind(job);carrierKindState=await model.readCarrierKind(spoolID:s.id);carrierKindSaving=false}}.buttonStyle(.bordered).disabled(model.dataMutationBusy || model.busy)}
            else if job.status == .conflict{Button("Abgelehnten Typvorgang abschließen"){model.discardCarrierKindConflict(job);Task{await model.userRefresh();carrierKindState=await model.readCarrierKind(spoolID:s.id)}}.buttonStyle(.bordered).disabled(model.dataMutationBusy)}
        }else if let state=carrierKindState,state.spoolID==s.id,state.serverID==model.verifiedServerID,state.editable,model.freshPhysical,(!protectedOriginal && !state.isOriginalScope || state.isOriginalScope && protectedOriginal){
            Button("Spulentyp bestätigen / ändern"){chooseCarrierKind=true}.buttonStyle(.bordered).disabled(carrierKindSaving || model.busy || model.dataMutationBusy || model.mutationBusy)
        }
    }}
    private func identity(_ s:Spool)->some View {VStack(alignment:.leading,spacing:9){
        HStack(alignment:.center,spacing:12){SpoolGlyph(colors:model.displayColors(for:s),vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s)).scaleEffect(1.3).frame(width:52,height:52);VStack(alignment:.leading,spacing:4){Text(s.filament?.name ?? "Produkt unbekannt").font(.title2.bold());Text(s.hl).font(.headline.monospaced());Text(s.filament?.vendor?.name ?? "Hersteller unbekannt").font(.caption).foregroundStyle(.secondary)}}
        Text("Material: "+(s.filament?.material ?? "unbekannt")).font(.subheadline)
        MaterialColorSwatches(colors:model.displayColors(for:s),vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
        if let label=printedLabel,label.serverID==model.verifiedServerID,label.spoolID==s.id,let raw=label.manufacturerLabelSN {
            Text("Gedrucktes S/N: "+raw).font(.caption.monospaced())
            if label.hasRepeatedPrintedLabel {Text("Mehrfacher Etikettcode; Rollen-ID bleibt eindeutig.").font(.caption).foregroundStyle(.secondary)}
        }
        Text(RollInfoPolicy.weightDescription(s)).font(.headline)
        if let g=s.initialWeight,g.isFinite,g>=0{Text("Ausgangsnetto: "+String(format:"%.0f g",g)).font(.caption)}
        if let d=s.filament?.diameter,d.isFinite{Text("Durchmesser: "+String(format:"%.2f mm",d)).font(.caption)}
        if let d=s.filament?.density,d.isFinite{Text(densityDescription(s,density:d)).font(.caption)}
    }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(Color.accentColor.opacity(0.08),in:RoundedRectangle(cornerRadius:15))}
    private func densityDescription(_ s:Spool,density:Double)->String {
        let source=s.filament?.extra?.decodedDensityProvenance=="user_approved_material_estimate" ? " · geschätzt":""
        return "Dichte: "+String(format:"%.2f g/cm³",density)+source
    }
    private func location(_ s:Spool)->some View {VStack(alignment:.leading,spacing:6){
        Text("Standort & Zuordnung").font(.headline)
        let hits=(model.slots?.slots ?? []).filter{$0.spoolID==s.id && (!model.dynamicBambuProjection || $0.printerID==1)}
        if let conflict=model.currentBambuManualConflict(s.id){Text(conflict.display+" · manuelle Rolle im Wechselkonflikt").foregroundStyle(.orange)}
        else if let original=model.currentObservedOriginal(s.id){Text(original.display+" · "+(original.status=="CONFLICT_HOLD" ? "Original erkannt, Wechsel offen":original.statusText(fresh:model.bambuManualFresh)))}
        else if let manual=model.currentBambuManual(s.id){Text(manual.display+" · manuell zentral, keine native AMS-Erkennung")}
        else if hits.count==1,let slot=hits.first{Text(slot.display+(slot.status=="LOCAL_CONFIRMED" && model.slots?.errors==[] ? " · zentral bestätigt":" · gemeldet / beobachtet"))}
        else if hits.count>1 || row?.manualBambuSlot != nil || row?.localManualSlot != nil{Text("Druckerplatz-Meldung nicht eindeutig; nicht als freie Lagerrolle behandeln.").foregroundStyle(.orange)}
        else if model.dynamicBambuProjection && protectedOriginal{Text("Original derzeit in keinem AMS-Platz eindeutig erkannt.").foregroundStyle(.secondary)}
        else{Text(s.location ?? "Standort unbekannt")}
        if let row=row,row.localManualSlot != nil || row.manualBambuSlot != nil {Text("Vor dem Umsetzen den bisherigen Platz physisch freigeben.").font(.caption).foregroundStyle(.secondary)}
        if protectedOriginal{Label("Geschützter Original-RFID",systemImage:"lock.fill").font(.caption)}
        if let review=reviewRow {Text(review.reviewStatus=="CONFIRMED" ? "Bestand bestätigt":review.reviewStatus=="NEEDS_REVIEW" ? "Bestand noch zu prüfen":"Kein aktiver Prüfbereich").font(.caption).foregroundStyle(review.reviewStatus=="NEEDS_REVIEW" ? Color.orange:Color.secondary)}
    }}
    private func labelStatus(_ s:Spool)->some View {VStack(alignment:.leading,spacing:6){
        Text("QR & NFC").font(.headline)
        let holders=(model.carriers?.carriers ?? []).filter{$0.currentFillID==s.id}
        let aliasNeeded=model.aliasDetailRequired(s.id)
        if aliasNeeded {
            if let pin=currentAliasDetailPin {
                Text(pin.scope.labelID).font(.caption.monospaced())
                Label("Aktiv - zentral bestätigt",systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                Text("QR und NFC verweisen zentral auf diese aktuelle HC-ID; physischer Sticker nicht automatisch geprüft.").font(.caption).foregroundStyle(.secondary)
                Text("Bestehende Rolle und Etikett bleiben unverändert.").font(.caption).foregroundStyle(.secondary)
            }else if !protectedOriginal,model.aliasDetailHasContinuation(s.id){
                Text("Etikett- oder Verpackungsvorgang noch offen. Aktuellen Serverbeleg prüfen.").font(.caption).foregroundStyle(.orange)
                actionButton("Offenen Etikettvorgang prüfen",icon:"arrow.left.arrow.right"){action = .aliasReplacement}
            }else{
                Text(aliasDetailChecking ? "Aktueller HC wird serverseitig geprüft." : "Aktuelle HC-Zuordnung noch nicht eindeutig bestätigt. Serverstand erneut lesen; kein neues Etikett zuordnen.").font(.caption).foregroundStyle(.secondary)
            }
        }
        else if !fresh{Text("Etikettstatus nicht aktuell bestätigt. Serverstand erneut lesen.").font(.caption).foregroundStyle(.secondary)}
        else if holders.count==1,let c=holders.first,let ep=model.endpoint,let link=ep.carrierURL(c.id),RollInfoPolicy.resolve(link.absoluteString,endpoint:ep,stock:model.stock,carriers:model.carriers) == .carrier(c.id,s.id,c.active){Text(c.id).font(.caption.monospaced());Text(c.attachmentText).font(.caption);Text("QR und NFC zeigen auf denselben HC-Träger; physischer Sticker nicht automatisch geprüft.").font(.caption).foregroundStyle(.secondary)
            if c.isPackagingFoil{Text("Noch eingeschweißt (zentral bestätigt); inaktiv, erst nach Auspacken optional NFC.").font(.caption)}
            if !c.active,!model.aliasRequiresV2(s.id){
                actionButton(c.isPackagingFoil ? "Verpackung / Auspacken":"Verpackungszustand wählen",icon:"shippingbox"){if let setup=model.existingCarrierAttachmentInput(c){action = .existingCarrier(setup)}}.disabled(!model.canOpenExistingCarrierAttachment(c))
            }else{Text("HC aktiv; kein automatischer Wechsel auf Verpackungsfolie.").font(.caption).foregroundStyle(.secondary)}
        }
        else if let pack=model.carriers?.packs.first(where:{$0.fillID==s.id && $0.state=="ready"}),let ep=model.endpoint,let link=ep.packURL(pack.id),RollInfoPolicy.resolve(link.absoluteString,endpoint:ep,stock:model.stock,carriers:model.carriers) == .pack(pack.id,s.id,false){Text(pack.id).font(.caption.monospaced());Text("Refill-Packung bereit · nur QR").font(.caption)}
        else if protectedOriginal{Text("Original-RFID bleibt geschützt. Eigener HL-QR/NFC nur als separate lokale Kennzeichnung.").font(.caption)}
        else{
            Text("Kein eindeutiger HC-/RP-Träger registriert.").font(.caption)
            if reviewRow?.reviewStatus=="CONFIRMED",model.reviewFresh,!protectedOriginal,
               PlacementPolicy.offerExistingLabel(state:model.carriers,spoolID:s.id),let sid=model.verifiedServerID{
                actionButton("QR-Etikett zuordnen",icon:"qrcode.viewfinder"){
                    guard input.origin==model.origin,model.verifiedServerID==sid else{return}
                    action = .label(AssignmentInput(origin:input.origin,intent:.placement,preferredSpoolID:s.id,labelServerID:sid))
                }
                Text("Vorhandenen vorgedruckten QR scannen oder HC-Code eingeben. Noch eingeschweißt: QR auf Folie, kein NFC.").font(.caption).foregroundStyle(.secondary)
            }
        }
        if fresh,let pin=model.existingLabelForReprint(spoolID:s.id),
           !aliasNeeded || AliasDetailLabelPolicy.permitsSameIDActions(pin:currentAliasDetailPin,current:aliasDetailRequest?.scope,reprint:pin){
            let detail=aliasNeeded ? currentAliasDetailPin:nil
            actionButton("QR-Sticker fehlt / beschädigt",icon:"qrcode"){
                guard !aliasNeeded || AliasDetailLabelPolicy.permitsSameIDActions(pin:detail,current:aliasDetailRequest?.scope,reprint:pin) else{return}
                action = .qr(pin,detail)
            }
            Text("Gleichen Code anzeigen oder optional nachdrucken; keine neue ID.").font(.caption)
            if !protectedOriginal,holders.count==1{actionButton("QR gegen anderen HC tauschen / Folie korrigieren",icon:"arrow.left.arrow.right"){
                guard !aliasNeeded || AliasDetailLabelPolicy.permitsSameIDActions(pin:detail,current:aliasDetailRequest?.scope,reprint:pin) else{return}
                if let detail=detail{action = .aliasSameIDReplacement(detail)}else{action = .aliasReplacement}
            }}
            Text("Neuen vorgedruckten HC ersetzen ist noch nicht sicher serverseitig freigegeben. Bestehende Rolle und alte ID unverändert.").font(.caption).foregroundStyle(.secondary)
        }
    }}
    private func actions(_ s:Spool)->some View {VStack(alignment:.leading,spacing:8){
        Text("Aktionen").font(.headline)
        if canEdit {actionButton("Daten bearbeiten",icon:"pencil"){action = .edit}}
        actionButton("Spulendesign auswählen",icon:"paintpalette"){action = .spoolDesign}
        if canPlace {actionButton("Rolle zuweisen / umsetzen",icon:"arrow.left.arrow.right"){action = .placement}}
        if let pin=currentAliasDetailPin,pin.generation>1 {
            actionButton("Standort / Druckerplatz verwalten",icon:"arrow.left.arrow.right"){
                guard currentAliasDetailPin==pin else{return};action = .aliasPlacement(pin)
            }
        }
        if fresh,!protectedOriginal,!model.aliasDetailRequired(s.id),model.carriers?.carriers.contains(where:{$0.currentFillID==s.id}) != true,reviewRow?.reviewStatus != "CONFIRMED",model.canStartCarrier(spoolID:s.id){actionButton("Etikett einrichten",icon:"qrcode"){action = .carrier}}
        if fresh,model.freshPhysical,!protectedOriginal,!model.aliasDetailRequired(s.id),s.remainingWeight==0,let carrier=activeCarrier {
            actionButton("Leere Rolle / Träger nachfüllen",icon:"arrow.clockwise"){
                guard model.freshPhysical,activeCarrier?.id==carrier.id,activeCarrier?.currentFillID==s.id else{return}
                action = .refill(carrier.id)
            }
        }
        if let url=ownURL {
            actionButton("Eigenen NFC beschreiben / erneuern",icon:"wave.3.right.circle"){if let identity=model.guidedActiveNFCIdentity(url),identity.spoolID==s.id{action = .nfc(identity)}}.disabled(!NFCController.available || model.guidedActiveNFCIdentity(url)==nil)
        }
        if fresh,!protectedOriginal,!model.aliasDetailRequired(s.id),model.canIssuePack(s.id) || model.carriers?.packs.contains(where:{$0.fillID==s.id && $0.state=="ready"})==true {actionButton("Refill-QR einrichten / anzeigen",icon:"qrcode"){action = .pack}}
        if originalAlias != nil,let sid=model.verifiedServerID {actionButton("Bambu-Rolle kennzeichnen",icon:"tag"){action = .bambu(sid)}}
        if model.reviewFresh,reviewRow?.reviewStatus=="NEEDS_REVIEW"{actionButton("Vorhandene Rolle bestätigen",icon:"checklist"){action = .review}}
        if !canEdit{Text("Keine freigegebenen Spulendaten zum Ändern.").font(.caption).foregroundStyle(.secondary)}
        Text("Restgewicht wird derzeit ausschließlich angezeigt; keine manuelle Änderung über diese App.").font(.caption).foregroundStyle(.secondary)
        if let pending=model.queuedEdits.first(where:{$0.operation.spoolID==s.id}){Text("Änderung vorgemerkt: "+pending.status.rawValue+" · noch nicht als bestätigt anzeigen.").font(.caption).foregroundStyle(.orange)}
    }}
    private func actionButton(_ title:String,icon:String,action:@escaping()->Void)->some View {Button(action:action){HStack{Label(title,systemImage:icon);Spacer();Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.bordered).controlSize(.large)}
    @ViewBuilder private func actionContent(_ value:StockDetailAction)->some View {
        if let s=spool,input.origin==model.origin {
            switch value {
            case .edit:NativeMobileEditor(model:model,nfc:nfc,input:model.editInput(s))
            case .placement:NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,preferredSpoolID:s.id))
            case .carrier:
                NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:CarrierSetupInput(origin:input.origin,spoolID:s.id)))
            case .label(let assignment):NativeAssignmentWizard(model:model,nfc:nfc,input:assignment)
            case .existingCarrier(let setup):
                NativeAssignmentWizard(model:model,nfc:nfc,input:AssignmentInput(origin:input.origin,intent:.placement,carrierSetup:setup))
            case .pack:NativePackSetup(model:model,input:PackSetupInput(origin:input.origin,spoolID:s.id))
            case .refill(let id):
                if activeCarrier?.id==id,activeCarrier?.currentFillID==s.id{NativeRefillWorkflow(model:model,nfc:nfc,input:RefillSetupInput(origin:input.origin,carrierID:id))}
                else{Text("Träger nicht mehr eindeutig; nichts geändert.")}

            case .qr(let pin,let expectedAliasDetail):DetailQRReprint(model:model,origin:input.origin,pin:pin,expectedAliasDetail:expectedAliasDetail)
            case .nfc(let identity):DetailNFCWriter(model:model,nfc:nfc,origin:input.origin,url:identity.url,expectedIdentity:identity)
            case .bambu(let sid):NavigationStack {ScrollView{BambuAliasWizard(model:model,origin:input.origin,serverID:sid,spoolID:s.id,onDone:{action=nil}).padding(18)}.navigationTitle("Bambu-Rolle kennzeichnen").navigationBarTitleDisplayMode(.inline)}
            case .review:
                if let sid=model.verifiedServerID,let row=model.reviewState?.rows.first(where:{$0.id==s.id && !$0.archived}){NativeInventoryReview(model:model,origin:input.origin,initialSpoolID:s.id,expectedServerID:sid,expectedRowIdentity:row.rowIdentity)}else{Text("Rollenidentität noch nicht eindeutig. Serverstand prüfen.")}
            case .spoolDesign:NativeSpoolDesignChoice(model:model,origin:input.origin,spoolID:s.id)
            case .aliasReplacement:AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:input.origin,spoolID:s.id)
            case .aliasSameIDReplacement(let pin):
                AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:pin.scope.origin,spoolID:pin.scope.spoolID,expectedInputServerID:pin.scope.serverID,expectedInputRowIdentity:pin.scope.rowIdentity)
            case .aliasPlacement(let pin):
                NavigationStack{ScrollView{AliasPlacementPage(model:model,nfc:nfc,origin:pin.scope.origin,spoolID:pin.scope.spoolID,expectedServerID:pin.scope.serverID,expectedDetail:pin,onBack:{action=nil}).padding(18)}.navigationTitle("Standort / Druckerplatz").navigationBarTitleDisplayMode(.inline)}
            case .visualColor(let proof):VisualColorOverlayEditor(model:model,proof:proof)
            }
        }else{Text("Server oder Rolle nicht mehr eindeutig.")}
    }
}


// Future capability only. The current backend returns disabled/503 and cannot open this editor.
@MainActor private struct VisualColorOverlayEditor:View {
    @ObservedObject var model:Lager
    @State private var proof:VisualColorProof
    @State private var visualPriorityOwner=UUID()
    @State private var renewing=false
    @State private var renewalMessage=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var primary:String
    @State private var palette:[String]
    @State private var confirmed=false
    @State private var sending=false
    @State private var attempted=false
    init(model:Lager,proof:VisualColorProof){self.model=model;_proof=State(initialValue:proof);_primary=State(initialValue:proof.snapshot.visual?.primaryHex ?? "");_palette=State(initialValue:proof.snapshot.visual?.orderedPaletteHexes ?? [])}
    private var choice:VisualColorChoice {VisualColorChoice(primaryHex:primary,orderedPaletteHexes:palette)}
    private var canSave:Bool{phase == .active && !sending && !attempted && !renewing && !model.busy && !model.mutationBusy && !model.dataMutationBusy && confirmed && choice.valid && choice != proof.snapshot.visual && model.visualColorProofCurrent(proof)}
    private func renewVisualProof() async {
        guard phase == .active,!sending,!attempted,!renewing,!model.busy,!model.dataMutationBusy,!model.mutationBusy else{return}
        let old=proof;renewing=true;confirmed=false;renewalMessage=""
        defer{renewing=false;confirmed=false}
        await model.userRefresh()
        guard let fresh=await model.loadVisualColor(spoolID:old.snapshot.spoolID),model.visualColorProofCurrent(fresh),
              fresh.origin==old.origin,fresh.generation==old.generation,fresh.carrierID==old.carrierID,
              fresh.productFingerprint==old.productFingerprint,old.snapshot.sameVisualEditState(as:fresh.snapshot),phase == .active else{
            renewalMessage="Farbstand oder Rollenfreigabe nicht erneut exakt bestätigt. Eingabe bleibt sichtbar; nicht gespeichert.";return
        }
        proof=fresh;renewalMessage="Gleicher Rollen- und Farbstand erneut bestätigt. Bitte deine Auswahl nochmals bewusst bestätigen."
    }
    private func color(_ hex:String)->Color {guard let c=FilamentColor.parse(hex) else{return .gray};return Color(red:Double(c.red)/255,green:Double(c.green)/255,blue:Double(c.blue)/255)}
    private func hex(_ value:Color)->String? {var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;guard UIColor(value).getRed(&r,green:&g,blue:&b,alpha:&a) else{return nil};func channel(_ v:CGFloat)->Int{Int((max(0,min(1,v))*255).rounded())};return String(format:"%02X%02X%02X",channel(r),channel(g),channel(b))}
    private func colorInput(_ title:String,value:Binding<String>)->some View {HStack{ColorPicker(title,selection:Binding(get:{color(value.wrappedValue)},set:{if let v=hex($0){value.wrappedValue=v}}),supportsOpacity:false);TextField("RRGGBB",text:value).textInputAutocapitalization(.characters).autocorrectionDisabled().textFieldStyle(.roundedBorder)}}
    var body:some View {
        NavigationStack{ScrollView{VStack(alignment:.leading,spacing:12){
            Text("Visuelle Farb-Näherung").font(.title2.bold())
            if let s=model.stock.first(where:{$0.id==proof.snapshot.spoolID}){Text(s.title).font(.headline)}
            Text("Nur die optische Darstellung dieser einzelnen Rolle. Herstellername, Produktname, Finish, native Farbe, Verlauf, Druckprofil, QR/NFC und Gewicht bleiben unverändert. Keine automatische Ableitung.").font(.caption)
            if !model.visualColorProofCurrent(proof){
                Label("Serverfreigabe fehlt oder ist abgelaufen. Eingabe bleibt erhalten.",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                Button("Denselben Farbstand neu prüfen"){Task{await renewVisualProof()}}.buttonStyle(.bordered).disabled(sending || attempted || renewing || model.busy || model.mutationBusy || model.dataMutationBusy)
            }
            if !renewalMessage.isEmpty{Text(renewalMessage).font(.caption)}
            colorInput("Hauptfarbton",value:Binding(get:{primary},set:{primary=$0.uppercased();confirmed=false}))
            Text("Optionale Reihenfolge der visuellen Palette (2 bis 6 verschiedene Farben, Hauptfarbton enthalten)").font(.caption)
            if palette.isEmpty {Button("Mehrfarbige Näherung anlegen"){palette=["",""];confirmed=false}.buttonStyle(.bordered)}
            else {
                ForEach(palette.indices,id:\.self){i in
                    VStack(alignment:.leading,spacing:4){
                        colorInput("Farbe \(i+1)",value:Binding(get:{palette.indices.contains(i) ? palette[i]:""},set:{if palette.indices.contains(i){palette[i]=$0.uppercased();confirmed=false}}))
                        HStack{Button("Nach oben"){guard i>0,palette.indices.contains(i) else{return};palette.swapAt(i,i-1);confirmed=false}.disabled(i==0);Button("Nach unten"){guard palette.indices.contains(i+1) else{return};palette.swapAt(i,i+1);confirmed=false}.disabled(i+1>=palette.count);Button("Entfernen",role:.destructive){if palette.indices.contains(i){palette.remove(at:i);confirmed=false}}}.font(.caption)
                    }
                }
                if palette.count<6{Button("Farbe hinzufügen"){palette.append("");confirmed=false}.buttonStyle(.bordered)}
                Button("Nur Einzelfarbe verwenden"){palette=[];confirmed=false}.buttonStyle(.bordered)
            }
            if !choice.valid{Text("Bitte gültige, unterschiedliche RGB-HEX-Werte wählen; keine Farbe ist vorausgewählt.").font(.caption).foregroundStyle(.secondary)}
            Toggle("Ich bestätige eine rein visuelle Benutzer-Näherung, keinen Herstellerfarbcode.",isOn:$confirmed)
            Button("Visuellen Farbwert speichern"){guard canSave else{return};let actual=choice;sending=true;attempted=true;Task{await model.saveVisualColor(proof,visual:actual,confirmed:true);sending=false}}.buttonStyle(.borderedProminent).disabled(!canSave)
            if attempted,!model.visualColorStatus.isEmpty{Text(model.visualColorStatus).font(.caption)}
            if sending{ProgressView("Originalvorgang wird geprüft")}
            Button("Ohne weitere Änderung schließen"){dismiss()}.buttonStyle(.bordered).disabled(sending || renewing)
        }.padding(20)}.navigationTitle("Visuelle Farbe").navigationBarTitleDisplayMode(.inline)}.interactiveDismissDisabled(sending || renewing)
        .onAppear{model.claimVisualDetailPriority(spoolID:proof.snapshot.spoolID,owner:visualPriorityOwner,host:proof.origin)}
        .onDisappear{model.releaseVisualDetailPriority(spoolID:proof.snapshot.spoolID,owner:visualPriorityOwner,host:proof.origin)}
        .onChange(of:phase){new in if new != .active{confirmed=false}}
    }
}
