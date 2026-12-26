from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
N=(P/"App/NativePoolClaim.swift").read_text(encoding="utf-8")
E=(P/"Sources/Core/Enrollment.swift").read_text(encoding="utf-8")
I=(P/"App/NativeIntakeWizard.swift").read_text(encoding="utf-8")
class Recovery(unittest.TestCase):
 def test_no_discard_busy_qr_and_exact_request(self):
  guided=A.split("private func resolveGuided",1)[1].split("private func resolve(",1)[0]
  self.assertIn("retainedGuidedCode=raw",guided)
  self.assertIn("for _ in 0..<60",guided)
  self.assertIn("model.guidedReadGeneration==serverGeneration",guided)
  self.assertIn("if !joined || !model.freshPhysical{await model.userRefresh()}",guided)
  self.assertNotIn("guard guidedReady",guided)
  self.assertIn("scan.matches(origin:model.origin",A)
  refresh=M.split("func userRefresh()",1)[1].split("func refresh(",1)[0]
  self.assertIn("await refresh(allowReplay:false)",refresh)
 def test_one_refresh_and_readback_not_activation(self):
  self.assertEqual(G.count('big("Serverstand aktualisieren"'),1)
  self.assertIn("pendingReadRaw=raw",G)
  self.assertIn("readPin==pin,existingIdentityMatches",G)
  self.assertIn("pendingVerifiedWrite=value",G)
  self.assertIn("page = .read",G)
  self.assertIn("Ja, diese Rolle aktivieren",G)
 def test_storage_and_reported_owner_exact(self):
  self.assertIn("onStored:optionalStockCallback(proof)",A)
  self.assertIn("preferredSpoolID:id,manualEntry:proof.manualEntry",A)
  self.assertIn("var onStored:((Int)->Void)?=nil",N)
  self.assertIn("linkedDraftID==nil",N)
  self.assertIn("reportedOwnerDescription",A)
  self.assertIn("Kein Lagerort wird überschrieben",A)
  self.assertIn("row?.nativePrinterID != nil",A)
 def test_ocr_review_and_form_explicit(self):
  self.assertIn("ForEach(draft.labelConflicts)",I)
  self.assertIn("draft.resolveLabelConflict(conflict.id,choosing:value)",I)
  self.assertIn('if current[key]==nil,key != "form"',E)
  self.assertIn("draft.labelConflicts.isEmpty",I)
  self.assertIn("orientation:orientation",(P/"App/LabelOCR.swift").read_text(encoding="utf-8"))
  self.assertIn("draft.labelConflicts.isEmpty",(P/"Sources/Core/LabelEvidence.swift").read_text(encoding="utf-8"))
 def test_current_alias_qr_only_not_faked(self):
  W=(P/"App/AliasReplacementWizard.swift").read_text(encoding="utf-8")
  self.assertIn("zusätzlich einen eigenen NFC",W)
  self.assertIn("Nur Bestand – später fertigstellen",W)
  self.assertIn("qr:qr,nfc:nfcProof",W)
if __name__=="__main__":unittest.main()