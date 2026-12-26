from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
class StockFirst(unittest.TestCase):
 def test_exact_matching_nfc_not_lost_during_busy_refresh(self):
  self.assertIn("pendingVerifiedWrite=value",G)
  self.assertIn("advanceVerifiedWriteIfReady()",G)
  self.assertIn(".onChange(of:url)",G)
  self.assertIn("pendingVerifiedWrite=nil",G)
  self.assertIn("GuidedFinishPolicy.canAdvanceVerifiedWrite",G)
  start=G.split("private func advanceVerifiedWriteIfReady()",1)[1].split("private func startWrite",1)[0]
  self.assertIn("page = .read",start)
  self.assertNotIn("activate()",start)
  self.assertNotIn("nfc.write(",start)
  self.assertIn("proof=nil",start)
 def test_choice_is_attachment_not_condition(self):
  self.assertIn("Wo klebt der QR-Sticker?",G)
  self.assertIn("Direkt auf der Rolle (dauerhaft)",G)
  self.assertIn("Auf der Verpackungsfolie",G)
 def test_storage_first_and_explicit_optional_label(self):
  self.assertIn("case .stockShelf(let pin)",A)
  self.assertIn("stage = .stockShelf(pin)",A)
  self.assertIn("Nächste Rolle",A)
  self.assertIn("Optional QR / NFC fertigstellen",A);self.assertIn("Optional eigenen NFC beschreiben / prüfen",A)
  self.assertIn("requiresNoCarrier:requiresNoCarrier",A)
  self.assertIn("exactPendingStockLocation(pin)",A)
  self.assertIn("initialShelf && stockPin==nil",A)
  self.assertIn("$0.operation.rowIdentity==stockPin?.rowIdentity",A)
  self.assertIn("Task{guard stockPinMatches else{saving=false;desiredShelf=nil;return}",A)
  self.assertIn("guard !saving,locationVerified,stockPinMatches else{return}",A)
  self.assertIn("if let original=model.pending,(stockPin==nil || original.operation.action == .release),stockPinMatches,original.matchedReceipt==nil",A)
  self.assertIn("if !stockPinMatches {shelfOnlyHoldPage}",A)
  self.assertIn("model.mobileRow(pin.spoolID)?.rowIdentity==pin.rowIdentity",A)
 def test_preprinted_claim_stock_first_preserves_exact_identity(self):
  N=(P/"App/NativePoolClaim.swift").read_text(encoding="utf-8")
  self.assertIn("onContinueCarrier:{value in routeCommittedClaim(value)}",A)
  self.assertIn("expectedRowIdentity:row.rowIdentity",N)
  self.assertIn("claimedSetup=value",A)
  self.assertIn("if let setup=pin.claimedSetup",A)
  self.assertIn("stage = .setup(setup)",A)
  self.assertIn("claimMatches",A)
if __name__=="__main__":unittest.main()
