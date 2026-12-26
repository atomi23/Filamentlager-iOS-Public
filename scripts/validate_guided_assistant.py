from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
C=(P/"Sources/Core/PlacementPolicy.swift").read_text(encoding="utf-8")
class GuidedAssistant(unittest.TestCase):
 def test_primary_start_and_manual_fallback(self):
  home=M.split("private var homeTab",1)[1].split("private func homeAction",1)[0]
  self.assertIn("Assistent starten",home)
  self.assertIn("intent:.guided",home)
  self.assertIn("Manuelle Aktionen",home)
  self.assertIn("Rolle erfassen",home)
 def test_fresh_scans_and_single_role(self):
  self.assertIn("resolveGuided",A)
  s=A.split("private func resolveGuided(",1)[1].split("private func resolve(",1)[0]
  self.assertIn("await model.userRefresh()",s)
  self.assertIn("model.verifiedServerID==sid",s)
  self.assertIn("RollInfoPolicy.resolve",s)
  self.assertIn("preferredSpoolID:nil",s)
  self.assertIn("GuidedRolePolicy.classify",A)
 def test_guided_routes_existing_safe_implementations(self):
  for token in ["case .guidedRole","GuidedCarrierFinish","NativePlacementPage","NativeIntakeWizard","NativeRefillWorkflow","NativeStockDetail","onOpenPending","if model.aliasFresh && model.aliasCanBegin(spoolID:role.spoolID)"]:
   self.assertIn(token,A)
  for token in ["pendingLabel","pendingCarrier","pendingOther","protectedOriginal","packagingFoil","activeCarrier","unbound","refillPack","locationOnly","held"]:
   self.assertIn(token,C)
  section=A.split("private struct GuidedRolePage",1)[1].split("private struct NativePlacementPage",1)[0]
  for forbidden in ["claimPool(","issueCarrier(","activateCarrier(","nfc.write(","saveSlot("]:
   self.assertNotIn(forbidden,section)
if __name__=="__main__":unittest.main()
