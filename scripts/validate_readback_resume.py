from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
N=(P/"App/NativePoolClaim.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
class ReadbackResume(unittest.TestCase):
 def test_manual_pin_rechecked(self):
  self.assertIn("manualBinding:binding",A)
  self.assertIn("manualBinding:ManualPoolClaimBinding?",N)
  self.assertIn("manualBindingMatches",N)
  self.assertIn("manualBinding:input.manualBinding",N)
  call=M.split("func claimPool(",1)[1].split("private func enqueuePool",1)[0]
  self.assertIn("manualBinding:ManualPoolClaimBinding?",call)
  self.assertIn("manualBinding.matches",call)
 def test_auto_readback_is_bounded_and_read_only(self):
  self.assertIn(".task(id:autoRecoveryKey)",G)
  self.assertIn("autoRecoveryAttempted",G)
  a=G.split("private func autoRecoverReadback()",1)[1].split("private func resumePackagingReadback()",1)[0]
  self.assertIn("await model.recheckCarrierReadOnly(job)",a)
  self.assertNotIn("retryCarrier",a)
  self.assertNotIn("markPackaging",a.replace(".markPackaging",""))
 def test_transient_guard_does_not_drop_committed_mark(self):
  self.assertIn("definiteIdentityMismatch",G)
  a=G.split("private func resumePackagingReadback()",1)[1].split("private func",1)[0]
  self.assertIn("url != nil",a)
  self.assertIn("!model.dataMutationBusy",a)
  self.assertIn("c.packagingFoil?.operationID==job.id",a)
  self.assertIn("startTemporary()",a)
if __name__=="__main__":unittest.main()
