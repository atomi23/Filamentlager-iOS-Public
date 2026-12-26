from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
R=(P/"App/NativeRollInfo.swift").read_text(encoding="utf-8")
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
class AttachmentEntry(unittest.TestCase):
 def test_global_existing_and_pending(self):
  row=M.split("private func carrierRow",1)[1].split("private func productScanResult",1)[0]
  self.assertIn("canOpenExistingCarrierAttachment(c)",row)
  self.assertIn("Etikett einrichten / Verpackungszustand wählen",row)
  self.assertNotIn("NFC-Träger fertig einrichten",row)
  self.assertIn("job.operation.action == .markPackaging",M)
  self.assertIn("Verpackungszustand erneut prüfen",M)
 def test_open_never_mutates_or_guesses(self):
  gate=M.split("func canOpenExistingCarrierAttachment",1)[1].split("func canStartCarrier",1)[0]
  for token in ["freshPhysical","!carrier.active","verifiedServerID","RollInfoPolicy.resolve","job.serverID==sid","job.operation.carrierRef==carrier.id","job.operation.epoch==carrier.epoch"]:
   self.assertIn(token,gate)
  self.assertNotIn("markPackaging(",gate)
  self.assertNotIn("issueCarrier(",gate)
 def test_roleinfo_explicit_handoff(self):
  self.assertIn("canOpenExistingCarrierAttachment(c)",R)
  self.assertIn("carrierSetup=setup",R)
  self.assertIn("NativeAssignmentWizard",R)
  self.assertIn("canOpenExistingCarrierAttachment(c)",S)
 def test_foil_explicit_not_auto(self):
  self.assertIn("Auf der Verpackungsfolie (noch eingeschweißt)",G)
  self.assertIn("if packaged{startTemporary()}else{mark(c)}",G)
  self.assertIn("page = .read",G.split("private func startTemporary()",1)[1].split("private func mark(",1)[0])
  self.assertIn("active:carrier?.active",G)
  self.assertIn("case .storage:",G)
  self.assertIn("guard route == .storage",G)
  self.assertIn("existingIdentityMatches",G)
  self.assertIn("input.expectedCarrierID==nil,carrier==nil",G)
  self.assertIn("action = .existingCarrier(setup)",S)
  self.assertIn("case .existingCarrier(let setup)",S)
 def test_stale_action_boundaries(self):
  for a,b in [("private var url","private var existingIdentityMatches"),("private func startTemporary()","private func mark("),("private func mark(","private func startWrite("),("private func startWrite(","private func accept("),("private func accept(","private func activate()"),("private func activate()","private func recover("),("private func recover(","private var recovery:")]:
   with self.subTest(boundary=a):
    self.assertIn("existingIdentityMatches",G.split(a,1)[1].split(b,1)[0])
  self.assertIn(".onChange(of:existingIdentityMatches)",G)
  self.assertIn("GuidedFinishPolicy.existingIdentityMatches",G)
 def test_scheduled_mutations_recheck_captured_identity_and_proof(self):
  mark=G.split("private func mark(",1)[1].split("private func startWrite(",1)[0].split("Task{",1)[1].split("await model.markPackaging",1)[0]
  self.assertIn("guard scenePhase == .active,sameCurrentCarrier(c,serverID:sid)",mark)
  self.assertIn("model.canMarkPackaging(c)",mark)
  activate=G.split("private func activate()",1)[1].split("private func recover(",1)[0].split("Task{",1)[1].split("await model.activatePackaged",1)[0]
  for token in ["guard scenePhase == .active,sameCurrentCarrier(c,serverID:sid)","proof==scanned","url==scanned","packaged==wasPackaged","qrProof==capturedQR","nfcProof==capturedNFC","attached,!temporaryMode"]:
   self.assertIn(token,activate)
if __name__=="__main__":unittest.main()
