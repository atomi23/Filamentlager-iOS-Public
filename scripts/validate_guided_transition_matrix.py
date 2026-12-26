from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
N=(P/"App/NativePoolClaim.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
L=(P/"Sources/Core/LabelPool.swift").read_text(encoding="utf-8")
class TransitionMatrix(unittest.TestCase):
 def test_old_new_role_single_label_path(self):
  self.assertIn("case .label(let id):",A)
  self.assertIn("guard let expected=input.labelServerID ?? savedRole?.serverID ?? guidedServerID,let actual=model.verifiedServerID else{return false}",A)
  self.assertNotIn("Regal / Lagerort bearbeiten",N)
  self.assertIn("onVerified:{id in routeNewRoll(id)}",A)
  self.assertIn("QR-Etikett zuordnen",S)
  self.assertIn("onContinueCarrier:{value in routeCommittedClaim(value)}",A)
  self.assertIn("onPlacement:{id in",A)
  self.assertIn("if let pin=savedRole,pin.spoolID==id{stage = .stockShelf(pin)}",A)
  self.assertIn("else{routeExistingRoll(id)}",A)
 def test_foil_active_protected_and_conflict(self):
  self.assertIn("case .activeCarrier:",A)
  self.assertIn("case .storage:",G)
  self.assertIn("onAction(.placement)",A)
  self.assertIn("stage = .location(id)",A)
  self.assertIn("Auf der Verpackungsfolie",G)
  self.assertIn("case .packagingDone:",G)
  self.assertIn("Weiter zum Lagerort",G)
  self.assertIn("protectedOriginal",S)
  self.assertIn("if input.manualEntry,!manualBindingMatches",N)
  self.assertIn("else if boundConflict",N)
  self.assertIn("QR gegen anderen HC tauschen",S)
 def test_pool_receipt_is_durable_and_readonly_resumed(self):
  body=M.split("private func submitPool",1)[1].split("func discardPoolConflict",1)[0]
  self.assertIn("jobs[idx].matchedReceipt=receipt",body)
  self.assertLess(body.index("jobs[idx].matchedReceipt=receipt"),body.index("await checkPoolReadback(stored"))
  self.assertIn("var matchedReceipt:PoolReceipt?=nil",L)
  self.assertIn("recheckPoolReadOnly",N)
  self.assertIn("autoPoolRecoveryKey",N)
  self.assertIn("continueExactClaim",N)
if __name__=="__main__":unittest.main()
