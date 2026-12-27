from pathlib import Path
import plistlib, re, json
ROOT=Path(__file__).resolve().parents[1]
def check(ok, msg):
    if not ok: raise AssertionError(msg)
for f in ("Sources/Core/FilamentCore.swift","App/FilamentlagerApp.swift","App/NFCController.swift","App/CodeScanner.swift","App/LabelOCR.swift","App/Info.plist","App/Filamentlager.entitlements","Filamentlager.xcodeproj/project.pbxproj",".github/workflows/build-unsigned-ipa.yml"):
    check((ROOT/f).is_file(), "missing "+f)
p=plistlib.loads((ROOT/"App/Info.plist").read_bytes()); check(all(p.get(k) for k in ("NSCameraUsageDescription","NSLocalNetworkUsageDescription","NFCReaderUsageDescription")), "privacy declarations")
check("NSAppTransportSecurity" not in p, "ATS bypass")
e=plistlib.loads((ROOT/"App/Filamentlager.entitlements").read_bytes()); check(e["com.apple.developer.nfc.readersession.formats"]==["TAG"], "modern NFC entitlement")
f=(ROOT/".github/workflows/build-unsigned-ipa.yml").read_text(); check("workflow_dispatch:" in f and "push:" not in f and "pull_request:" not in f, "manual only")
check("retention-days: 1" in f and f.count("actions/upload-artifact@")==1 and "CODE_SIGNING_ALLOWED=NO" in f and "scripts/native_test_gate.sh" in f and "swift test --configuration debug" in (ROOT/"scripts/native_test_gate.sh").read_text(), "workflow requirements")
source="\n".join(x.read_text(encoding="utf-8-sig") for x in (ROOT/"Sources").rglob("*.swift"))
check('httpMethod = "GET"' in source and "PATCH" not in source and source.count('httpMethod = "POST"') == 9, "five explicitly scoped edit APIs")
check('endpoint.url("/slots/api/save")' in source and 'forHTTPHeaderField:"Origin"' in source and 'productionNativeChanged==false' in source, "central only contract")
ui=(ROOT/"App/FilamentlagerApp.swift").read_text(encoding="utf-8-sig")
check("pendingCentralSlots" in ui and "await submitPending(job)" in ui and "operation.readback" in ui, "persistent retry/readback")
check(source.count("X-Carrier-Pilot")==3 and "/slots/carriers/api/save" not in source and 'case issue="issue_carrier",activate' in source, "only explicit online carrier pilot actions")
check("didReceive challenge" not in source, "TLS validation")
print("STATIC_VALIDATION_PASS")

check("public struct ServerPairing" in source and 'Set(obj.keys)==Set(["type","version","origin","name"])' in source, "exact pairing schema")
check("anyKeys.numberOfMatches" in source and "ServerEndpoint(origin)" in source, "strict key count and HTTPS validation")
check("Server speichern und verbinden" in ui and "ServerPairing.parse(value)" in ui and "model.importPairing(profile)" in ui, "explicit QR setup confirmation")
check("next[host]=value" in ui and "pendingByOrigin=next" in ui and "guard persistPending(job,host:origin)" in ui and "serverNames[profile.origin]" in ui, "per-host profile with persistent operations")
print("PAIRING_STATIC_PASS")

# Real Xcode app-icon asset, opaque RGB PNG; no Pillow dependency for CI validation.
import struct,hashlib
catalog=ROOT/"App/Assets.xcassets/AppIcon.appiconset"
icon_meta=json.loads((catalog/"Contents.json").read_text())
check(icon_meta["images"]==[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"app icon asset metadata")
png=(catalog/"AppIcon.png").read_bytes()
check(png[:8]==b"\x89PNG\r\n\x1a\n" and png[12:16]==b"IHDR","app icon PNG")
width,height,depth,color_type,_,_,_=struct.unpack(">IIBBBBB",png[16:29])
check((width,height,depth,color_type)==(1024,1024,8,2),"app icon RGB opaque 1024x1024")
pbx=(ROOT/"Filamentlager.xcodeproj/project.pbxproj").read_text()
asset_id=hashlib.sha256(b"App/Assets.xcassetsbuild").hexdigest()[:24].upper()
check("lastKnownFileType=folder.assetcatalog" in pbx and ("isa=PBXResourcesBuildPhase;buildActionMask=2147483647;files=("+asset_id) in pbx and pbx.count("ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon")==2,"Xcode resource and AppIcon config")
check(pbx.count("MARKETING_VERSION=0.2.14;CURRENT_PROJECT_VERSION=34")==2,"version 0.2.14 build 34")
print("ICON_AND_COLOR_STATIC_PASS")
check('endpoint.url("/mobile/api/v1/edit")' in source and 'get("/mobile/api/v1/state"' in source and 'options:.atomic' in source,"atomic mobile edit queue and restricted endpoint")
check("markAttempt(id:" in ui and "canWriteNFC" in ui and "freshPhysical" in ui,"persisted retry and online physical gates")
print("OFFLINE_MOBILE_STATIC_PASS")
check('endpoint.url("/mobile/api/v1/product/edit")' in source and 'expected_affected_count' in source and 'confirmed_shared_effect' in source,"shared product explicit impact CAS")
check('endpoint.url("/slots/carriers/api/"+action.rawValue)' in source and 'X-Carrier-Pilot' in source and 'verified:URL?' in source,"native carrier pilot exact routes and proof")
check("retryProduct" in ui and "retryCarrier" in ui and "onlineCarrierEdits" in ui,"manual durable online retries")
print("ONLINE_PRODUCT_CARRIER_STATIC_PASS")
check('case issuePack="issue_pack",confirmRelease="confirm_release",refill' in source and 'physical_empty_released' in source and 'physical_swap' in source,"native refill exact action payloads")
check("oldWeight==0" in source and "consumedCarrier==c.id" in source and "c.release==nil" in source,"refill zero weight, exact pack consumption and release proof readback")
check("onlineRefillEdits" in ui and "retryRefill" in ui,"manual online-only durable refill recovery")
print("NATIVE_REFILL_STATIC_PASS")
check('carrierKind != nil ? "/mobile/api/v1/enroll/v3":(manufacturerLabelSN == nil ? "/mobile/api/v1/enroll":"/mobile/api/v1/enroll/v2")' in source and 'expected_existing_spool_ids' in source and 'confirmed_new_physical' in source,"native enrollment exact endpoint and CAS")
check('savedEnrollmentDraft' in ui and 'retryEnrollment' in ui and 'IntakeWizardInput' in ui,"native enrollment draft and durable manual retry")
check('/slots/api/usage-estimate' in source and 'usage_measured' in source and 'estimate.fresh()' in ui,"read-only estimated usage")
print("NATIVE_ENROLLMENT_USAGE_STATIC_PASS")
# Independent row buttons: automatic List style can trigger multiple actions in one row.
main=(ROOT/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
mobile=(ROOT/'App/MobileEditor.swift').read_text(encoding='utf-8')
carrier=(ROOT/'App/OnlineEditors.swift').read_text(encoding='utf-8')
refill=(ROOT/'App/RefillEditors.swift').read_text(encoding='utf-8')
spoolrow=main.split('private func spoolRow(',1)[1].split('private func carrierRow(',1)[0]
check(spoolrow.count('Button {')==1 and 'StockDetailInput(origin:model.origin,spoolID:s.id)' in spoolrow and 'contentShape(Rectangle())' in spoolrow and 'chevron.right' in spoolrow,'whole stock row is one accessible detail action')
carrierrow=main.split('private func carrierRow(',1)[1].split('private func productScanResult(',1)[0]
check(carrierrow.count('Button(')==4 and carrierrow.count('.buttonStyle(.borderless)')==4,'all carrier row actions independent')
check('mobileEditor == nil && !labelChooser' in main,'NFC results not routed to main while nested editor active')
check('MobileDetailSheet:Identifiable' in mobile and '.sheet(item:$detailSheet' in mobile and 'showProduct' not in mobile,'one details sheet route preserving fields')
check('model.canStartCarrier(spoolID:input.spool.id)' in mobile and 'model.guidedActiveNFCIdentity(url)' in mobile and 'guard confirmed,exact,phase == .active' in mobile and 'nfc.writeGuarded(pin.url' in mobile and 'identity==model.guidedActiveNFCIdentity(url)' in mobile,'existing protected NFC eligibility and explicit confirm')
check('NFC & Etikett erstellen' in main and 'LabelInventoryChooser' in mobile and 'case .pack(let ref)' in mobile,'native scan label chooser resolves exact known identity')
check('Permanenter HC-QR (gleiche ID wie NFC)' in carrier and 'model.ownNFC(carrier):pilotURL' in carrier and 'NativeQRLabel(url:url)' in carrier,'same verified HC URI for QR and NFC')
check('struct NativeQRLabel:View' in refill and 'p.label?.nfcURL==nil' in refill,'RP QR remains separate from NFC')
print("INDEPENDENT_LABEL_ACTION_STATIC_PASS")

batch=(ROOT/'App/NativeBatchLabels.swift').read_text(encoding='utf-8')
policy=(ROOT/'Sources/Core/BatchLabels.swift').read_text(encoding='utf-8')
nfc=(ROOT/'App/NFCController.swift').read_text(encoding='utf-8')
check('Später abschließen' in carrier and 'nicht auf Außenfolie' in carrier and 'activateCarrier(carrier,verified:scanned,confirmed:attached)' in carrier,'guided physical attachment and resumable inactive HC')
check('case .alreadyCorrect:' in nfc and 'guard self.authorized(s)' in nfc and 'self.verifiedWriteURL=url' in nfc and 'andere oder geschützte Daten' in nfc and 'self.diagnostic' in nfc,'idempotent exact HC and protected foreign data, retry feedback')
check('position(_ index:Int)' in policy and '16+46*Double(index%4),13.5+46*Double(index/4)' in policy and 'diameterMM:Double=40' in policy,'24 round A4 exact geometry')
check('BatchLabelPolicy.automatic' in batch and 'printed' in batch and 'UserDefaults.standard.set(printed' in batch and 'confirmPrinted' in batch,'automatic batch and explicit local printed confirmation')
check('state.canPilot' in policy and 'p.label?.nfcURL==nil' in policy and 'currentKey==selectionKey' in batch and 'model.verifiedServerID' in batch,'fresh same-server issued exact labels only')
check('UIActivityViewController(activityItems:[url]' in batch and 'UIPrintInteractionController' in batch and 'Teilbogen' in batch,'explicit partial/full share and AirPrint')
check("preparedRevision==model.carriers?.revision" in batch and "currentExactLabels" in batch and "guard canShare,file==url" in batch and "outputPresented && currentExactLabels" in batch,"exact same revision/identity at print and share; physical confirmation separate")
print("GUIDED_NFC_BATCH_STATIC_PASS")

pool=(ROOT/'Sources/Core/LabelPool.swift').read_text(encoding='utf-8')
claim=(ROOT/'App/NativePoolClaim.swift').read_text(encoding='utf-8')
check('hc-preprint-pool-v1' in pool and 'claimed_limit' in pool and 'active_limit' in pool and 'label_pool_capability' in source,'exact pool schema and capability')
check('confirm_print_batch' in pool and 'physical_label' in pool and 'PoolReceipt' in pool and 'rows.count==24' in pool,'exact reserve/claim mutation envelopes and readback')
check('poolEdits' in source and 'retryPool' in main and 'receipt.readback(state,operation:job.operation,endpoint:ep)' in main,'durable pools with no automatic retry')
check('raw==url.absoluteString' in mobile and 'confirming=true' in claim and 'claimPool(hc:input.hc' in claim,'camera exact preprinted HC plus explicit pairing')
check('rewriteMatching' in source and 'rewriteOwnMatching:true' in carrier and 'Aufgeklebten HC-QR mit Kamera prüfen' in carrier and 'poolActivationPermitted' in carrier,'same own URI rewrite and optional exact camera activation')
check('preferredSpoolID:carrier.currentFillID' in carrier and 'input.preferredSpoolID==spoolID' in main and 'Lagerort auswählen' in mobile,'guided exact spool location')
check("capturePoolCameraProof" in main and "raw==url.absoluteString" in main and "poolProof:proof" in main,"main QR scan exact proof route")
check("QR-Sticker nachdrucken" in mobile and "activeQR(pin)" in mobile and "Eigenen NFC beschreiben / erneuern" in mobile and "activeTag(identity)" in mobile,"same-ID sticker replacement actions")
check('Bogen erstellen · 24 freie HC-Etiketten' in batch and 'BatchLabelPolicy.reserved' in batch,'automatic unbound batch default')
check("ManufacturerPhotoCamera" in claim and "LabelOCR.recognize(data)" in claim and "verifiedEnrollmentResult" in main and "result.draftID==expected" in claim and "verifiedEnrollmentPin=result" in claim and "resumeVerifiedEnrollment" in claim and "model.eligiblePoolSpool(id)" in claim,"photo OCR guided enrollment resumes exact new verified HL with reserved HC")
print("PREPRINT_POOL_STATIC_PASS")

check('Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString")' in main and p.get('CFBundleVersion')=='$(CURRENT_PROJECT_VERSION)' and 'appVersionSection' in main.split('private var serverTab:',1)[1].split('private var advancedWebSection:',1)[0],"installed public version visible, internal build retained in plist")
print("INSTALLED_VERSION_STATIC_PASS")

wizard=(ROOT/'App/EnrollmentDraftWizard.swift').read_text(encoding='utf-8')
editor=(ROOT/'App/EnrollmentEditor.swift').read_text(encoding='utf-8')
check('EnrollmentDraftColor.swatches' in wizard and 'ColorPicker' in wizard and 'HEX-Wert übernehmen' in wizard,"manual native color choice and custom hex")
check('draft.missingFacts' in wizard and 'Fehlt – später ergänzen' in wizard and 'Nur einen belegten Herstellerwert' in wizard,"one missing product fact at a time, no guessed density")
check('colorCompatible(product)' in editor and 'enrollmentDraftChoices' in main and 'matchesExact(f.colors)' in main,"exact existing catalog color matching, no shared product overwrite")
check('public var color:EnrollmentDraftColor?' in source and 'diameterText' in source and 'densityText' in source,"backward-compatible local product draft facts")
print("MANUAL_PRODUCT_COLOR_STATIC_PASS")

check("drawHeading" in batch and "FILAMENTLAGER" in batch and "strokeEllipse" in batch and "quietModules:Int=4" in policy and "labelIDLines" in policy,"round laser-sticker art, exact human ID and four-module quiet zone")
print("ROUND_LABEL_ART_STATIC_PASS")

newproduct=(ROOT/'Sources/Core/NewProductEnrollment.swift').read_text(encoding='utf-8')
check("confirmed-new-product-v1" in newproduct and "catalog_identity" in newproduct and "confirmed_product_facts" in newproduct and "confirmed_create_vendor" in newproduct,"exact V4 product preflight and explicit creation consent")
check("newProductReadback" in main and "newProductEdits" in source and "retryNewProduct" in main,"durable atomic new product and spool, exact readback, same-ID recovery")
check("loadNewProductPreflight" in editor and "newProductConfirmed" in editor and "newPhysicalConfirmed" in editor,"manual facts and physical item confirmed only after capability")
check("drawSpoolSymbol" in batch and "petrol" in batch,"colored spool mark outside monochrome QR quiet zone")
print("V4_NEW_PRODUCT_STATIC_PASS")

assignment=(ROOT/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
placement=(ROOT/'Sources/Core/PlacementPolicy.swift').read_text(encoding='utf-8')
check('selectedTab=4' in main and 'homeTab.tabItem' in main and all(title in main for title in ['Rolle erfassen','Rolle zuweisen / umsetzen','Etiketten drucken','Rollen-Info']),"four action default home menu")
check('.sheet(item:$assignmentInput)' in main and 'assignmentInput==nil' in main and 'directPoolClaim' not in main,"single root assignment sheet and NFC result isolation")
check('case .claim(let proof)' in assignment and 'onContinueCarrier' in assignment and 'onPlacement' in assignment and 'onVerified' in assignment,"single route transitions without stacking claim/setup/place modals")
check('onDismiss:{if let raw=cameraCode' in assignment and 'awaitingNFC' in assignment and 'raw==url.absoluteString' in assignment,"scan source provenance and camera dismissal before routing")
check('PlacementPolicy.eligibleTargets' in assignment and 'SlotOperation.make' in placement and 'slot.spoolID==nil' in placement and 'hasReportedPlacement' in assignment and 'preferredSpoolID:spoolID' in assignment,"exact same-slot guards, no occupied or duplicate role target")
check('model.saveSlot(input:t,spoolID:spoolID,confirmed:true)' in assignment and 'Hier abgelegt · Lagerort bestätigen' in assignment and 'guard shelfAllowed,model.guidedShelfReady' in assignment and 'model.queueEdit(input,proposed:fields,guidedOnly:true,requiresNoCarrier:requiresNoCarrier)' in assignment,"explicit physical assignment/release and shelf CAS")
check('NativeBambuManualPage' in assignment and 'ordinaryShelf' in placement,"Bambu external feed stays separate from shelf data")
print("HOME_GUIDED_ASSIGNMENT_STATIC_PASS")

check("Rolle nicht gefunden? Neue Rolle aufnehmen" in claim and "Neue Rolle: Herstelleretikett fotografieren" in claim and "Neue Rolle manuell aufnehmen" in claim and "else if selected != nil {stockSection}" in claim,"prominent missing roll capture and preselected verified new role before stock list")
check("Unbekannte Produkte bleiben ein Entwurf" not in claim and "Neue oder unklare Produkte bleiben Entwürfe" not in main,"V4 online unknown product guidance not misleading")
print("PROMINENT_NEW_ROLL_STATIC_PASS")

intake=(ROOT/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8')
v5=(ROOT/'Sources/Core/IntakeV5.swift').read_text(encoding='utf-8')
check('confirmed-new-product-v2-provenance' in v5 and 'new-product-v5' in v5 and 'confirmed_density_estimate' in v5 and 'confirmed_remaining' in v5,"exact V5 provenance and capability contract")
check('user_approved_material_estimate' in v5 and 'user_estimate' in v5 and 'measured_net' in v5 and 'remainingGrams<=base.confirmedLabelNetGrams' in v5,"used net remainder and density classification safety")
check('loadV5Preflight' in main and 'v5Readback' in main and 'decodedRemainingProvenance' in main and 'v5Edits' in source and 'retryV5' in main,"durable V5 exact provenance readback and manual same-operation retry")
check('Rolle erfassen' in main and 'Bestand durchsuchen' in main and 'stage = .intake(IntakeWizardInput' in assignment and 'case .label(let id)' in assignment,"direct home intake then guided label and location")
check('IntakePage:Equatable' in intake and 'question' in intake and 'footer' in intake and 'Neu · original versiegelt' in intake and 'Gebraucht / bereits geöffnet' in intake and 'remainingSourceQuestion' in intake and 'densitySourceQuestion' in intake,"one question per intake page, condition/rest/density steps")
check('Herstelleretikett fotografieren' in intake and 'LabelOCR.recognize(bytes)' in intake and 'Entwurf fortsetzen' in intake and 'input.photoAlreadyCaptured' in intake,"local camera OCR and existing draft resume")
check('bekanntem Produkt' not in intake or 'Gebrauchte Rolle zu bereits vorhandenem Produkt' in intake,"used known product remains held instead of sealed API")
check('NativeIntakeWizard(model:model,input:value' in claim and 'resumeAfterEnrollment' in claim,"free HC context retained through intake and verified new spool callback")
check("enrollmentInput=EnrollmentInput" not in main and "$enrollmentInput" not in main and "photoAlreadyCaptured:true" in main,"all main enrollment entrances route into the same one-question intake wizard")
print("V5_ONE_QUESTION_INTAKE_STATIC_PASS")

finish=(ROOT/'App/GuidedCarrierFinish.swift').read_text(encoding='utf-8')
check('GuidedCarrierFinish(model:model' in assignment and 'case .attach:' in finish and 'case .write:' in finish and 'case .read:' in finish and 'case .activate:' in finish and 'GuidedFinishPolicy.exactAttachment' in finish and 'awaitingRead' in finish and 'awaitingWrite' in finish,"guided HC separate pages and exact proof")
check('model.activateCarrier(c,verified:scanned,confirmed:attached)' in finish and 'model.onlineCarrierEdits.isEmpty' in finish and 'active:carrier?.active' in finish and 'case .storage:' in finish and '$0.currentFillID==input.spoolID && $0.active' in finish,"explicit activation, no duplicate reservation and online readback")
check('locationVerified' in assignment and 'mobileLocation:model.mobileRow(spoolID)?.fields.location' in assignment and 'model.queuedEdits.contains' in assignment and 'GuidedFinishPolicy.slotVerified' in assignment,"placement summary gated on verified stock/slot readback")
print("GUIDED_COMPLETION_STATIC_PASS")

info=(ROOT/'App/NativeRollInfo.swift').read_text(encoding='utf-8')
check('homeAction("Rollen-Info"' in main and 'sheet(isPresented:$rollInfo)' in main and 'assignmentInput==nil && !rollInfo' in main and 'model.refresh(allowReplay:false)' in info and 'nfc.write(' not in info and 'model.claim' not in info and 'model.saveSlot' not in info,"explicit separate read-only roll info action with no mutation")
check('RollInfoPolicy.resolve' in info and 'case .freeCarrier' in info and 'case .pack' in info and 'Geschützter Original-RFID' in info and 'RollInfoPolicy.weightDescription' in info,"roll info exact HC/RP/HL and weight provenance")
print("READ_ONLY_ROLL_INFO_STATIC_PASS")

alias=(ROOT/'App/BambuAliasWizard.swift').read_text(encoding='utf-8')
check('BambuAliasPolicy.label' in info and 'Bambu-Rolle kennzeichnen' in info and 'BambuAliasWizard(model:model' in info,"explicit separate Bambu HL alias wizard")
check('nfc.write(label.url,rewriteOwnMatching:false)' in alias and 'BambuAliasPolicy.exactReadback' in alias and 'model.verifiedServerID==serverID' in alias and 'BatchPDF.render([label])' in alias and 'model.refresh(allowReplay:false)' in alias and 'issueCarrier' not in alias and 'claimPool' not in alias and 'activateCarrier' not in alias and 'saveSlot' not in alias,"exact native alias write/readback and printable label; no server mutation or HC")
print("BAMBU_ALIAS_STATIC_PASS")

check('routeNewRoll(id)' in assignment and 'case .pack(let id)' in assignment and 'packageForm=="refill"' in assignment and 'NativePackSetup(model:model' in assignment,"new role intake routes refill packs to RP-only guided path")
check('NativeCarrierSetup(model:model' not in main and 'NativeCarrierSetup(model:model' not in mobile and 'NativeCarrierSetup(model:model' not in claim and 'carrierSetup:input' in main and 'chooseExisting' in claim,"routine carrier entries use shared guided flow")
check('case .carrier' in mobile and 'carrierSetup:CarrierSetupInput' in mobile and 'GuidedFinishPolicy.slotVerified' in main and 'completedFillID' in refill,"direct printer and refill completion waits for server readback")
print("DAILY_GUIDED_ENTRYPOINTS_STATIC_PASS")

review=(ROOT/'Sources/Core/InventoryReview.swift').read_text(encoding='utf-8');reviewUI=(ROOT/'App/NativeInventoryReview.swift').read_text(encoding='utf-8');design=(ROOT/'App/PresentationViews.swift').read_text(encoding='utf-8')
check('mobile-inventory-review-v1' in review and 'action:"confirm_one"' in review and 'physical_identity_confirmed' in review and 'stockChanged==false' in review and 'ownershipChanged==false' in review and 'receipt.readback' in main and 'reviewEdits' in source,"inventory review exact existing-role contract and durable readback")
check('model.confirmReview(row,confirmed:true)' in reviewUI and 'RollInfoPolicy.resolve' in reviewUI and 'model.reviewNeedsIDs' in main and 'model.stock.filter' in main and 'model.userRefresh()' in reviewUI and 'enroll' not in reviewUI,"separate review visibility and exact explicit confirmation, no creation")
check('@AppStorage("filamentlager.appearance")' in main and 'preferredColorScheme' in main and 'Über die App' in main and 'DashboardStatus' in main and 'PrinterGlyph' in main and 'SpoolGlyph' in main and 'hues.isEmpty' in design and 'hues+Array(hues.prefix(1))' in design,"semantic appearance, dashboard, native spool/printer artwork")
print("REVIEW_DASHBOARD_STATIC_PASS")

check('@AppStorage("filamentlager.spoolShape")' in main and 'shapePreference' in design and 'Automatisch nach Hersteller' in main and 'SpoolGlyph(colors:FilamentColor.read' in intake,"optional local spool-shape preference and color preview, no inventory mutation")
print("LOCAL_SPOOL_SHAPE_STATIC_PASS")

manual=(ROOT/'Sources/Core/BambuManual.swift').read_text(encoding='utf-8');manualUI=(ROOT/'App/NativeBambuManualPage.swift').read_text(encoding='utf-8')
check('manual-bambu-placement-v1' in manual and 'own_non_original_confirmed' in manual and 'X-Bambu-Manual' in manual and 'nativeChanged==false' in manual and 'weightChanged==false' in manual,"exact independent manual Bambu contract, no native/weight effect")
check('fullyReconciled' in manual and 'pendingRelease==[]' in manual and 'manualBambuSlot==nil' in manual and 'bambuManualEdits' in source and 'receipt.readback(state,central:central' in main,"manual Bambu transfer blocks pending native release and duplicate ownership, durable exact retry")
check('NativeBambuManualPage' in assignment and 'model.saveBambuPlacement' in manualUI and 'model.queueEdit' not in manualUI and 'nfc.write(' not in manualUI and 'model.bambuTargets' in manualUI,"manual Bambu explicit physical confirmation and capability-gated choices")
print("BAMBU_MANUAL_TRANSFER_STATIC_PASS")

check('rearFlange' in design and 'woundBand' in design and 'frontFlange' in design and 'scaleEffect(x:0.73,y:1)' in design and 'rotationEffect(.degrees(-11))' in design and 'SpoolGlyph_Previews' in design and 'accessibilityElement(children:.ignore)' in design,"original native perspective spool flanges, wound filament sideband, contrast and accessibility")
print("PERSPECTIVE_SPOOL_STATIC_PASS")

stockDetail=(ROOT/'App/NativeStockDetail.swift').read_text(encoding='utf-8')
check('sheet(item:$stockDetail)' in main and 'stockDetail==nil' in main and 'StockDetailAction:Identifiable' in stockDetail and 'sheet(item:$action' in stockDetail and 'model.userRefresh()' in stockDetail,"one dedicated stock detail sheet and safe contextual action routing")
check('RollInfoPolicy.weightDescription' in stockDetail and 'BambuAliasPolicy.label' in stockDetail and 'NativeAssignmentWizard' in stockDetail and 'DetailNFCWriter' in stockDetail and 'DetailQRReprint' in stockDetail and 'NativeInventoryReview(model:model,origin:input.origin,initialSpoolID:s.id,expectedServerID:sid,expectedRowIdentity:row.rowIdentity)' in stockDetail and 'model.ownNFC' in stockDetail and 'protectedOriginal' in stockDetail,"exact display, guarded existing label actions, review and placement")
print("STOCK_ROW_DETAILS_STATIC_PASS")

check('dashboardTypeSize.isAccessibilitySize' in main and 'DashboardEqualRowLayout(singleColumn:dashboardTypeSize.isAccessibilitySize,spacing:8)' in main and 'sizeThatFits(ProposedViewSize(width:columnWidth,height:nil))' in design and 'DashboardLayoutMetrics(' in design and 'minHeight:88' in main and 'navigationBarTitleDisplayMode(.inline)' in main and 'ViewThatFits(in:.horizontal)' in design and 'Rollen im Bestand' in design,"compact two-column dashboard, accessibility single column and adaptive status")
print("COMPACT_DASHBOARD_STATIC_PASS")

check('writableSlots="writable_slots"' in manual and 'MANUAL_CONFIRM_REQUIRED' in manual and 'physicalSlotClearConfirmed="physical_slot_clear_confirmed"' in manual and 'slot=="EXT" ? nil:true' in manual and 'state.permits(slot)' in manual,"scoped A1+EXT contract; clear confirmation key only for A1")
check('confirmPhysicalSlotClear' in manualUI and 'slotClearConfirmed=true' in manualUI and 'slotClearConfirmed:slot.slot != "EXT" && slotClearConfirmed' in manualUI and 'slotInfo(slot)' in manualUI and 'Automatisch erkannt' in manual,"independent physical-clear and role confirmations plus inspectable original/held seats")
print("SCOPED_AMS_A1_STATIC_PASS")

check('manual-bambu-placement-v2' in manual and 'writableSlots' in manual and 'historical_original_spool_id' in manual and 'historic_original_not_in_slot_confirmed' in manual and 'replacement_original_spool_id' in manual and 'original_replacement_observation' in manual and 'payload.removeValue(forKey:"api_version")' in manual,"versioned full dynamic scope, exact historical/replacement flags, route pin excluded from body")
check('/slots/bambu-manual/api/v2/state' in source and 'if http.statusCode==404' in source and 'guard http.statusCode==200 else' in source and '/slots/bambu-manual/api/v2/placement' in manual,"v2 preferred and v1 fallback only actual 404, no fallback on malformed/HOLD")
check('confirmHistoricalOriginal' in manualUI and 'confirmReplacement' in manualUI and 'canReplaceBambuOriginal' in main and 'dynamicBambuProjection' in main and 'currentObservedOriginal' in stockDetail and 'currentObservedOriginal' in info,"guided historical/nonoriginal exchange and dynamic original projection overrides legacy")
print("DYNAMIC_AMS_V2_STATIC_PASS")

check('hc-attachment-foil-v1' in source and 'mark_packaging' in source and 'activate_packaged' in source and 'physical_unpacked' in source and 'qr_readback' in source and 'nfc_readback' in source and 'PACKAGING_FOIL' in source,"server-persisted packaging marker and strict packaged activation contract")
check('Auf der Verpackungsfolie (noch eingeschweißt)' in finish and 'model.markPackaging(c,confirmed:true)' in finish and 'temporaryMode' in finish and 'case .packagingDone' in finish and 'model.activatePackaged(c,qr:capturedQR,nfc:capturedNFC,confirmed:true)' in finish and 'isPackagingFoil' in main,"temporary inactive foil etching and distinct permanent QR/NFC readback")
check('PlacementPolicy.shelfAllowed' in assignment and 'mobile.allows(.location)' in assignment and 'shelfAllowed' in placement and 'row.assignable' in placement,"ordinary storage independent of printer activation, exact server-granted field and ownership")
print("PACKAGING_FOIL_SHELF_STATIC_PASS")

evidence=(ROOT/"Sources/Core/LabelEvidence.swift").read_text(encoding="utf8")
check('confirmed_label_evidence' in evidence and 'expected_evidence' in evidence and 's.evidence==nil || s.evidence==evidence' in evidence,"exact evidence CAS and no overwrite")
check('captureEvidence(&next' in main and 'await submitLabelEvidence(job.id)' in main and '(!onlyUnattempted || $0.operation==nil)' in main and 'receipt.matches(op)' in main and 'state.productIdentity==op.productIdentity' in main,"durable evidence captured before draft deletion, exact readback")
check('LabelOCR.recognize(bytes)' in intake and 'draft.confirmedLabelEvidence=true' in intake and 'KnownProductMatchPolicy.evaluate' in intake and 'p.valid,p.eligible,p.serverID==verifiedServerID' in source,"one photo explicit recognition review and eligible exact product reuse")
check('Etikettwerte · kein Druckprofil' in (ROOT/"App/NativeStockDetail.swift").read_text(encoding="utf8"),"label evidence visible without claiming tuned settings")
check('testConfirmedLabelEvidenceCASAndDurablePending' in (ROOT/"Tests/CoreTests.swift").read_text(encoding="utf8"),"synthetic label evidence tests")
print("LABEL_EVIDENCE_AND_OCR_STATIC_PASS")

# Guard the Swift raw regex literals themselves against a UTF-8/Windows codepage roundtrip.
def label_pattern(anchor):
    line=next(l for l in (ROOT/"Sources/Core/FilamentCore.swift").read_text(encoding="utf8").splitlines() if anchor in l)
    return re.search(r'#"(.*?)"#',line).group(1)
label_patterns={k:label_pattern(a) for k,a in [('density','let densities=captures'),('diameter_marker','if let range=value.range(of:#"(?:['),('nozzle','for t in captures(#"(?:Print'),('bed','let beds=captures'),('heat','let heats=captures')]}
for pattern in label_patterns.values():
    check(not re.search(r'[\u00c2\u00c3]|\u00e2\u20ac|\u00e2\u0152',pattern),"label OCR encoding corruption")
for separator in ('-','\u2013','\u2014'):
    specimen=f"Print Temp:200{separator}210\u00b0C @50{separator}100mm/s\nPrint Temp:210{separator}240\u00b0C @100{separator}200mm/s\nBed temp:50{separator}60\u00b0C\nSpool Heat Resistance: <70\u00b0C"
    check(re.findall(label_patterns['nozzle'],specimen,re.I)==[('200','210','50','100'),('210','240','100','200')],"literal nozzle/speed regex capture")
    check(re.findall(label_patterns['bed'],specimen,re.I)==[('50','60')],"literal bed regex capture")
    check(re.findall(label_patterns['heat'],specimen,re.I)==['70'],"literal spool heat regex capture")
for sign in ('\u00d8','\u2300'):
    sample=f"Amber Example {sign}1.75mm"
    match=re.search(label_patterns['diameter_marker'],sample,re.I)
    check(match is not None and sample[:match.start()].strip()=='Amber Example',"diameter marker excluded from color/product")
for unit in ('3','\u00b3'):
    check(re.findall(label_patterns['density'],f'Density: 1.27 g/cm{unit}',re.I)==['1.27'],"literal density unit capture")
check(re.findall(label_patterns['nozzle'],'D\u00fcse:200\u2013210\u00b0C @50\u2013100mm/s',re.I)==[('200','210','50','100')],"German nozzle literal")
print("OCR_UNICODE_REGEX_STATIC_PASS")

# Keep next-build presentation contracts in the ordinary validation command.
import subprocess,sys
subprocess.run([sys.executable,str(ROOT/"scripts/validate_presentation.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_navigation.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_lifecycle.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_intake_confirmation.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_foil_recovery.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_replacement_labels.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_spool_appearance.py")],check=True)

assert "initialShelf && stockPin==nil" in assignment

subprocess.run([sys.executable,str(ROOT/"scripts/validate_guided_qr_decision.py")],check=True)

subprocess.run([sys.executable,str(ROOT/"scripts/validate_one_attached_qr.py")],check=True)
