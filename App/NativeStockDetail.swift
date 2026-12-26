import SwiftUI

struct StockDetailInput:Identifiable {
    let id=UUID()
    let origin:String
    let spoolID:Int
}
private enum StockDetailAction:Identifiable {
    case edit,placement,carrier,existingCarrier(CarrierSetupInput),label(AssignmentInput),pack,refill(String),qr(ExactExistingLabelReprint),nfc(GuidedActiveNFCIdentity),bambu(String),review,spoolDesign,aliasReplacement
    var id:String {
        switch self{case .edit:return "edit";case .placement:return "placement";case .carrier:return "carrier";case .existingCarrier:return "existing-carrier";case .label:return "label";case .pack:return "pack";case .refill:return "refill";case .qr:return "qr";case .nfc:return "nfc";case .bambu:return "bambu";case .review:return "review";case .spoolDesign:return "spool-design";case .aliasReplacement:return "alias-replacement"}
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
    private var ownURL:URL?{guard fresh,!protectedOriginal,let carrier=activeCarrier else{return nil};return model.ownNFC(carrier)}
    private var canEdit:Bool{guard input.origin==model.origin,row != nil,!protectedOriginal,let mobile=model.mobileRow(input.spoolID),mobile.valid,mobile.editable else{return false};return !mobile.allowedFields.isEmpty}
    private var canPlace:Bool{guard fresh,!protectedOriginal,!model.aliasRequiresV2(input.spoolID),let row=row else{return false};return row.eligible || row.localManualSlot != nil || row.manualBambuSlot != nil}
    private var originalAlias:BatchLabel?{guard fresh,let ep=model.endpoint else{return nil};return BambuAliasPolicy.label(endpoint:ep,stock:model.stock,state:model.slots,spoolID:input.spoolID,fresh:model.freshPhysical,reviewConfirmed:model.reviewFresh && model.reviewState?.confirmedIDs.contains(input.spoolID)==true)}
    private var reviewRow:InventoryReviewRow?{model.reviewState?.rows.first(where:{$0.id==input.spoolID && !$0.archived})}
    @State private var printedLabel:SpoolPrintedLabelSN?
    @State private var carrierKindState:CarrierKindSnapshot?
    @State private var chooseCarrierKind=false
    @State private var carrierKindSaving=false
    @State private var evidenceSaving=false
    @State private var labelEvidence:ProductLabelEvidence?
    @State private var labelEvidenceRead=false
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
                    if let s=spool{identity(s);carrierKindSection(s);location(s);labelStatus(s);evidenceSection;actions(s)}
                    else{Label("Rolle nicht im geladenen Bestand",systemImage:"exclamationmark.triangle").font(.headline)}
                    if !model.freshPhysical{Text(model.cachedAt.map{"Offline / letzter gespeicherter Stand: "+$0.formatted()} ?? "Noch kein bestätigter Serverbestand").font(.caption).foregroundStyle(.orange)}
                    if carrierKindSaving || evidenceSaving{ProgressView("Änderung wird geprüft …")}else if model.busy{ProgressView("Bestand wird gelesen …")}
                    if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                    Button("Serverstand aktualisieren"){Task{await model.userRefresh();await refreshLabelEvidence()}}.buttonStyle(.bordered).disabled(model.busy || input.origin != model.origin)
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
            }.scrollDismissesKeyboard(.interactively).navigationTitle("Rollendetails").navigationBarTitleDisplayMode(.inline).toolbar{
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}}
            }
        }.sheet(item:$action,onDismiss:{nfc.cancel();Task{await model.userRefresh()}}){value in actionContent(value)}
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
        .task{await model.userRefresh();await refreshLabelEvidence()}.onDisappear{nfc.cancel()}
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
        HStack(alignment:.center,spacing:12){SpoolGlyph(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s)).scaleEffect(1.3).frame(width:52,height:52);VStack(alignment:.leading,spacing:4){Text(s.filament?.name ?? "Produkt unbekannt").font(.title2.bold());Text(s.hl).font(.headline.monospaced());Text(s.filament?.vendor?.name ?? "Hersteller unbekannt").font(.caption).foregroundStyle(.secondary)}}
        Text("Material: "+(s.filament?.material ?? "unbekannt")).font(.subheadline)
        MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))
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
        if holders.count==1,let c=holders.first,let ep=model.endpoint,let link=ep.carrierURL(c.id),RollInfoPolicy.resolve(link.absoluteString,endpoint:ep,stock:model.stock,carriers:model.carriers) == .carrier(c.id,s.id,c.active){Text(c.id).font(.caption.monospaced());Text(c.attachmentText).font(.caption);Text("QR und NFC zeigen auf denselben HC-Träger; physischer Sticker nicht automatisch geprüft.").font(.caption).foregroundStyle(.secondary)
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
        if !protectedOriginal,model.aliasRequiresV2(s.id){
            actionButton("Etikettwechsel / Auspacken fortsetzen",icon:"arrow.left.arrow.right"){action = .aliasReplacement}
        }
        if let pin=model.existingLabelForReprint(spoolID:s.id){
            actionButton("QR-Sticker fehlt / beschädigt",icon:"qrcode"){action = .qr(pin)}
            Text("Gleichen Code anzeigen oder optional nachdrucken; keine neue ID.").font(.caption)
            if !protectedOriginal,holders.count==1{actionButton("QR gegen anderen HC tauschen / Folie korrigieren",icon:"arrow.left.arrow.right"){action = .aliasReplacement}}
            Text("Neuen vorgedruckten HC ersetzen ist noch nicht sicher serverseitig freigegeben. Bestehende Rolle und alte ID unverändert.").font(.caption).foregroundStyle(.secondary)
        }
    }}
    private func actions(_ s:Spool)->some View {VStack(alignment:.leading,spacing:8){
        Text("Aktionen").font(.headline)
        if canEdit {actionButton("Daten bearbeiten",icon:"pencil"){action = .edit}}
        actionButton("Spulendesign auswählen",icon:"paintpalette"){action = .spoolDesign}
        if canPlace {actionButton("Rolle zuweisen / umsetzen",icon:"arrow.left.arrow.right"){action = .placement}}
        if fresh,!protectedOriginal,model.carriers?.carriers.contains(where:{$0.currentFillID==s.id}) != true,reviewRow?.reviewStatus != "CONFIRMED",model.canStartCarrier(spoolID:s.id){actionButton("Etikett einrichten",icon:"qrcode"){action = .carrier}}
        if fresh,model.freshPhysical,!protectedOriginal,!model.aliasRequiresV2(s.id),s.remainingWeight==0,let carrier=activeCarrier {
            actionButton("Leere Rolle / Träger nachfüllen",icon:"arrow.clockwise"){
                guard model.freshPhysical,activeCarrier?.id==carrier.id,activeCarrier?.currentFillID==s.id else{return}
                action = .refill(carrier.id)
            }
        }
        if let url=ownURL {
            actionButton("Eigenen NFC beschreiben / erneuern",icon:"wave.3.right.circle"){if let identity=model.guidedActiveNFCIdentity(url),identity.spoolID==s.id{action = .nfc(identity)}}.disabled(!NFCController.available || model.guidedActiveNFCIdentity(url)==nil)
        }
        if fresh,!protectedOriginal,model.canIssuePack(s.id) || model.carriers?.packs.contains(where:{$0.fillID==s.id && $0.state=="ready"})==true {actionButton("Refill-QR einrichten / anzeigen",icon:"qrcode"){action = .pack}}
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

            case .qr(let pin):DetailQRReprint(model:model,origin:input.origin,pin:pin)
            case .nfc(let identity):DetailNFCWriter(model:model,nfc:nfc,origin:input.origin,url:identity.url,expectedIdentity:identity)
            case .bambu(let sid):NavigationStack {ScrollView{BambuAliasWizard(model:model,origin:input.origin,serverID:sid,spoolID:s.id,onDone:{action=nil}).padding(18)}.navigationTitle("Bambu-Rolle kennzeichnen").navigationBarTitleDisplayMode(.inline)}
            case .review:
                if let sid=model.verifiedServerID,let row=model.reviewState?.rows.first(where:{$0.id==s.id && !$0.archived}){NativeInventoryReview(model:model,origin:input.origin,initialSpoolID:s.id,expectedServerID:sid,expectedRowIdentity:row.rowIdentity)}else{Text("Rollenidentität noch nicht eindeutig. Serverstand prüfen.")}
            case .spoolDesign:NativeSpoolDesignChoice(model:model,origin:input.origin,spoolID:s.id)
            case .aliasReplacement:AliasReplacementAvailabilityPage(model:model,nfc:nfc,origin:input.origin,spoolID:s.id)
            }
        }else{Text("Server oder Rolle nicht mehr eindeutig.")}
    }
}
