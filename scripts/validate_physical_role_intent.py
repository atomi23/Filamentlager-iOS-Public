from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
def read(n):return (P/n).read_text(encoding="utf-8")
class PhysicalRoleIntent(unittest.TestCase):
 def test_new_role_intent_and_commit_boundary(self):
  ui=read("App/NativeIntakeWizard.swift")
  core=read("Sources/Core/IntakeV5.swift")
  for token in ("IntakePhysicalRoleIntent","newPhysicalConfirmed","physicalIntentQuestion","existingRoleQuestion","PhysicalRoleIntakePolicy.permitsNew"):
   self.assertIn(token,ui+core)
  submit=ui.split("private func submit(){",1)[1]
  self.assertGreaterEqual(submit.count("PhysicalRoleIntakePolicy.permitsNew"),2)
  self.assertIn(".retryEnrollment",core)
  self.assertIn("decision == .retryEnrollment",submit)
  main=read("App/FilamentlagerApp.swift")
  self.assertGreaterEqual(main.count("guard PhysicalRoleIntakePolicy.permitsNew"),3)
 def test_show_all_existing_identical_candidates(self):
  ui=read("App/NativeIntakeWizard.swift")
  self.assertIn("visibleExistingIDs",ui)
  self.assertIn("chooseExistingPhysicalRole",ui)
  self.assertIn("onExisting",ui)
  self.assertIn("Weitere physische Rolle hinzuf",ui)
 def test_free_qr_requires_intent_and_routes_existing_bound(self):
  pool=read("App/NativePoolClaim.swift")
  route=read("App/NativeAssignmentWizard.swift")
  for token in ("PhysicalRoleIntakePolicy","poolIntentQuestion","routeExistingPhysicalRole","onExistingBound","expectedServerID"):
   self.assertIn(token,pool+route)
  self.assertIn("initialFreeQR",read("App/AliasReplacementWizard.swift"))
  self.assertIn("case .guidedAliasReplacement",route)
  self.assertNotIn("preferredSpoolID:prior",read("App/FilamentlagerApp.swift"))
  self.assertNotIn("preferredSpoolID:preferred",route)
  self.assertIn("model.mobileRow(id)?.rowIdentity==rowPin",pool)
 def test_saved_enrollment_stays_pinned(self):
  route=read("App/NativeAssignmentWizard.swift")
  section=route.split("private func routeNewRoll",1)[1].split("private func pinGuidedServer",1)[0]
  self.assertIn("verifiedEnrollmentResult",section)
  self.assertIn("savedRoleWait",section)
  self.assertNotIn("stage = .scan",section)
  self.assertIn("model.verifiedServerID==pin.serverID",section)
  self.assertIn("expectedCarrierID:c.id,expectedEpoch:c.epoch,expectedServerID:pin.serverID",section)
  self.assertIn("guard !preserveRole",route)
  self.assertIn("onRescan:{nfc.cancel();returnToRole(id)}",route)
 def test_free_qr_enrollment_retains_exact_receipt_before_dismiss(self):
  pool=read("App/NativePoolClaim.swift")
  self.assertIn("verifiedEnrollmentPin=result;physicalIntent = .existing;chosenID=id;enrollment=nil",pool)
  self.assertIn("guard verifiedEnrollmentPin==nil else{return}",pool)
  self.assertIn("await resumeVerifiedEnrollment(pin)",pool)
  self.assertIn("result.draftID==expected",pool)
  self.assertIn("bound?.currentFillID==id{selectedRowIdentity=persistentPin.rowIdentity;chosenID=id;continueExactClaim",pool)
  finish=read("App/GuidedCarrierFinish.swift")
  self.assertIn("if phase == .background{initialAttachedProof?.wrappedValue=nil;reusedProofDeadline=nil;autoRecoveryAttempted=nil;nfc.cancel()",finish)
  self.assertNotIn("if phase != .active{autoRecoveryAttempted=nil;nfc.cancel()",finish)
  self.assertIn("guard scenePhase == .active,sameCurrentCarrier",finish)
 def test_known_used_is_versioned_and_native_readback_is_exact(self):
  core=read("Sources/Core/Enrollment.swift");net=read("Sources/Core/FilamentCore.swift");main=read("App/FilamentlagerApp.swift");wizard=read("App/NativeIntakeWizard.swift")
  for token in ("confirmed-existing-product-v4-condition-provenance","remainingGrams","expectedDensityValue",'body.removeValue(forKey:"expected_density_value")',"/mobile/api/v1/enroll/v4"):
   self.assertIn(token,core)
  self.assertIn("/mobile/api/v1/enroll/v4/product/",net)
  self.assertIn("KnownUsedEnrollmentCapability.usedWeightMatches(nominal:nominal,remaining:rest,used:native.usedWeight),native.filament?.density==receipt.densityValue",main)
  self.assertIn("knownUsedEnrollmentCapability()",main)
  self.assertIn("knownUsedReady",wizard)
 def test_durable_continuation_and_keyboard(self):
  main=read("App/FilamentlagerApp.swift");pool=read("App/NativePoolClaim.swift");wizard=read("App/NativeIntakeWizard.swift")
  self.assertEqual(main.count("captureEnrollmentContinuation(&next"),3)
  self.assertIn("enrollmentContinuations",read("Sources/Core/OfflineStore.swift"))
  self.assertIn("$0.draftID==draft",pool)
  self.assertIn("model.savedEnrollmentContinuations.filter",pool)
  self.assertIn("model.enrollmentContinuationReady(persistentPin)",pool)
  self.assertIn("model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity",route if (route:=read("App/NativeAssignmentWizard.swift")) else "")
  self.assertIn("values[pin.operationID]=pin",read("Sources/Core/OfflineStore.swift"))
  self.assertIn("ToolbarItemGroup(placement:.keyboard)",wizard)
  self.assertIn("private func dismissKeyboard()",wizard)
 def test_receipt_recovery_and_read_only_refresh(self):
  main=read("App/FilamentlagerApp.swift")
  for queue in ("enrollmentEdits","v5Edits","newProductEdits"):
   self.assertIn("received."+queue+"?[index].matchedReceipt=receipt",main)
  for route in ("enroll(job.operation)","enrollV5(job.operation)","enrollNewProduct(job.operation)"):
   self.assertIn(route,main)
  self.assertEqual(main.count("if let matched=job.matchedReceipt{"),3)
  refresh=main.split("func refresh(allowReplay:Bool=false)",1)[1].split("func accept(",1)[0]
  self.assertNotIn("await replayEdits",refresh)
  self.assertNotIn("await retryLabelEvidence",refresh)
  self.assertIn("lastSync=coreStarted",refresh)
  self.assertIn("next.snapshots[host]=CachedInventory(stock:core.stock",refresh)
  self.assertIn("next.baselines[host]=CachedMobileBaseline",refresh)
  self.assertIn("guard replacing,!onlineEnrollments",main)
  self.assertIn("photoTicket==ticket",read("App/NativeIntakeWizard.swift"))
  self.assertIn("expectedRowIdentity",read("App/NativeInventoryReview.swift"))
 def test_visible_input_and_local_action_latches(self):
  intake=read("App/NativeIntakeWizard.swift");design=read("App/NativeSpoolAppearance.swift");batch=read("App/NativeBatchLabels.swift");edit=read("App/OnlineEditors.swift");mobile=read("App/MobileEditor.swift")
  self.assertIn("scrollDismissesKeyboard(.interactively)",intake)
  for ui in (intake,edit,mobile):self.assertIn("ToolbarItemGroup(placement:.keyboard)",ui)
  self.assertIn("guard !reserving,model.canReservePool else{return};reserving=true",batch)
  self.assertIn("guard !saving,let state=model.spoolAppearance",design)
  self.assertIn("saving=true;Task{await model.saveSpoolAppearance",design)
  self.assertIn("if ok{dismiss()}else{confirmed=false}",edit)
  self.assertIn("if ok && !model.queuedEdits.contains",mobile)
 def test_r4_exact_context_recovery(self):
  main=read("App/FilamentlagerApp.swift");pool=read("App/NativePoolClaim.swift");intake=read("App/NativeIntakeWizard.swift");assign=read("App/NativeAssignmentWizard.swift");core=read("Sources/Core/IntakeV5.swift")
  self.assertNotIn("deferredWizardEvidenceIDs",main)
  self.assertNotIn("onDismiss:{Task{await model.finishGuidedEvidence",main)
  self.assertIn("GuidedIntakeRecoveryPolicy.firstEvidence(for:pin",main)
  self.assertIn("onlyUnattempted:true",main)
  self.assertIn("$0.operation==nil",core)
  self.assertIn("finishGuidedEvidenceForCompletedRole(spoolID)",assign)
  self.assertIn("onDraftChoice:{draft in bindChosenDraft(draft)}",pool)
  self.assertIn("guard acceptVerified?(result) != false",intake)
  self.assertIn("guard chooseDraft(saved)",intake)
  section=pool.split("private func openEnrollment(",1)[1].split("private func resumeAfterEnrollment",1)[0]
  self.assertNotIn("UserDefaults.standard.set",section)
  self.assertNotIn("linkedDraftID=",section)
  self.assertIn("GuidedIntakeRecoveryPolicy.acceptsPhoto(ticket:ticket,current:poolPhotoTicket",pool)
  self.assertIn("invalidatePoolPhoto();var draft=source",pool)
  self.assertIn("GuidedIntakeRecoveryPolicy.needsLocationRead",assign)
  self.assertIn("GuidedIntakeRecoveryPolicy.needsLocationRead(shelfAllowed:shelfAllowed,reportedPlacement:hasReportedPlacement,verifiedFresh:model.freshPhysical && model.verifiedServerID != nil)",assign)
  self.assertNotIn("for attempt in",assign.split("private func checkLocationReadOnly",1)[1].split("private var identity",1)[0])
 def test_r5_link_clears_only_after_exact_claim(self):
  pool=read("App/NativePoolClaim.swift")
  self.assertEqual(pool.count("removeObject(forKey:key)"),1)
  resume=pool.split("private func resumeVerifiedEnrollment",1)[1].split("private var stockSection",1)[0]
  self.assertNotIn("removeObject",resume)
  claim=pool.split("private func continueExactClaim",1)[1].split("private var conflictSection",1)[0]
  self.assertIn("GuidedIntakeRecoveryPolicy.clearClaimedDraftLink",claim)
  self.assertIn("model.mobileRow(id)?.rowIdentity",claim)
  self.assertIn("exact.carrierID==input.hc && exact.epoch==c.epoch",claim)
  self.assertIn("currentDraftLinkMatchesRole(id,rowIdentity:rowPin)",pool)
  self.assertLess(claim.index("clearClaimedDraftLink"),claim.index("removeObject(forKey:key)"))
if __name__=="__main__":unittest.main()
