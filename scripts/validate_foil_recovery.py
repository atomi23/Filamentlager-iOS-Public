import unittest
from pathlib import Path
P=Path(__file__).resolve().parents[1]
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
C=(P/"Sources/Core/OnlineActions.swift").read_text(encoding="utf-8")
def section(s,a,b):return s.split(a,1)[1].split(b,1)[0]
class FoilRecovery(unittest.TestCase):
 def test_durable_before_retry(self):
  submit=section(M,"private func submitCarrier","func discardCarrierConflict")
  self.assertIn("jobs[idx].matchedReceipt=receipt",submit)
  self.assertLess(submit.index("jobs[idx].matchedReceipt=receipt"),submit.index("attempts:3"))
  self.assertIn("if job.matchedReceipt != nil",submit)
  self.assertLess(submit.index("if job.matchedReceipt != nil"),submit.index("editCarrier(job.operation)"))
  self.assertIn("await refresh(allowReplay:false)",section(M,"private func checkCarrierReadback","private func submitCarrier"))
 def test_exact_legacy_only_foil(self):
  proof=section(C,"public func confirmsPackagingOperation","public var canPilot")
  for token in ("op.action == .markPackaging","canPilot","c.currentFillID==op.fillID","c.epoch==epoch","c.isPackagingFoil","!c.active","proof.operationID==op.operationID","proof.fillID==op.fillID","proof.epoch==epoch","pilotURL(endpoint:endpoint,carrier:c)==u"):
   self.assertIn(token,proof)
  self.assertIn("receipt.matches(stored.operation,endpoint:ep) && receipt.readback(state,endpoint:ep)",M)
  self.assertIn('case .markPackaging:actionName="Verpackungsfolie (inaktiv)"',M)
 def test_refresh_not_post(self):
  refresh=section(M,"func refresh(allowReplay:Bool=false)","func accept(")
  self.assertIn("closeCarrierReadback(job,endpoint:ep,generation:g)",refresh)
  self.assertNotIn("retryCarrier(",refresh)
  self.assertNotIn("submitCarrier(",refresh)
  self.assertIn("recover(job,readOnly:true)",G)
 def test_scope_and_wrap(self):
  self.assertIn("ownJobs:[PendingCarrierEdit]",G)
  self.assertIn("operation.fillID==input.spoolID",G)
  self.assertIn("ScrollView{VStack",G);self.assertIn(".fixedSize(horizontal:false,vertical:true)",G)
  self.assertIn("ScrollView{VStack",A);self.assertIn("shelfFresh && PlacementPolicy.shelfAllowed",A)
  self.assertIn("model.guidedShelfReady(spoolID:spoolID,requiresNoCarrier:requiresNoCarrier)",A);self.assertIn("pending?.spoolID==spoolID",M)
  self.assertIn("await model.userRefresh()",A)
  self.assertIn("await refresh(allowReplay:false)",section(M,"func userRefresh","func refresh("))
  self.assertIn("guidedOnly:true",A)
  self.assertIn("onlyID:job.id",M)
  self.assertIn("Set(job.operation.changes.keys)==[",M)
  self.assertIn("row.eligible,row.localManualSlot==nil,row.manualBambuSlot==nil",M)
 def test_status_distinguishes_pending(self):
  self.assertIn('("clock.fill",.orange,"Verbunden',M)
  self.assertIn("if !model.offlineError.isEmpty",M)
  self.assertIn("CARRIER_READBACK_PENDING",M)
  self.assertIn("INVENTORY_LOCATION_PENDING",M)
  self.assertIn("UIPasteboard.general.string=statusDiagnostic.code",M)
  self.assertIn("if model.busy{Text(\"Verbindung wird geprüft",M)
  self.assertIn("else if !model.freshPhysical && model.cachedAt",M)
  self.assertIn("checking:model.busy",M)
 def test_foil_qr_only_after_mark_and_recovery(self):
  start=section(G,"private func startTemporary()","private func mark(")
  self.assertIn("page = .read",start)
  self.assertNotIn("page = .write",start)
  self.assertIn("nfc.cancel()",start)
  self.assertIn("awaitingWrite=false",start)
  self.assertIn("private var allowedTagRead:Bool{attached && !temporaryMode}",G)
  read=section(G,"case .read:","case .nfcVerify:")
  self.assertIn("if !temporaryMode",read)
  accept=section(G,"private func accept(","private func activate()")
  self.assertIn("GuidedFinishPolicy.temporaryFoilQRVerified",accept)
  self.assertIn("cameraEvidence:cameraEvidence",accept)
  recover=section(G,"private func recover(","private var recovery:")
  self.assertIn("c.packagingFoil?.operationID==job.id",recover)
  self.assertIn("startTemporary()",recover)
if __name__=="__main__":unittest.main()

assert "initialShelf && stockPin==nil" in A
