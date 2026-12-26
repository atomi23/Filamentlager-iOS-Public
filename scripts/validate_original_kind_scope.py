from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
C=(P/"Sources/Core/CarrierKind.swift").read_text(encoding="utf-8")
F=(P/"Sources/Core/FilamentCore.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
class OriginalKindScope(unittest.TestCase):
 def test_dedicated_capability_and_token(self):
  for token in ["mobile-carrier-kind-original-v1","original_snapshot_token","confirmed_complete_physical_spool","original_classification","physical_complete_spool_required","carrier-kind-original"]:
   self.assertIn(token,C)
  self.assertIn("result.isOriginalScope==original",F)
  self.assertIn("carrier-kind-original",F)
 def test_only_explicit_verified_protected_original(self):
  self.assertIn("state.isOriginalScope && protectedOriginal",S)
  self.assertIn("confirmedCompletePhysicalSpool:state.isOriginalScope",S)
  self.assertIn("state.editable",S)
  self.assertIn("state.isOriginalScope",M)
  self.assertIn("original:job.operation.isOriginalScope",M)
  self.assertIn("nativeBambuTagged",M)
 def test_old_ordinary_preserved(self):
  self.assertIn("if isOriginalScope",C)
  self.assertIn("confirmedCompletePhysicalSpool==nil",C)
  self.assertIn("/mobile/api/v1/spool/carrier-kind",C)
if __name__=="__main__":unittest.main()
