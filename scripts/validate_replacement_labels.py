"""Source contracts for the isolated foil replacement sheet. Native PDF/device tests remain separate."""
from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
C=(P/"Sources/Core/BatchLabels.swift").read_text(encoding="utf-8")
B=(P/"App/NativeBatchLabels.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
class Replacements(unittest.TestCase):
 def test_identity(self):
  for token in ("struct FoilReplacement","isPackagingFoil","packagingFoil","proof.operationID","c.epoch","c.currentFillID","pilotURL"):
   self.assertIn(token,C)
  self.assertIn("Set",C)
 def test_separate_queue(self):
  for token in ("replacementMode","label-foil-v1","FoilReplacementPolicy.replacements","replacementKeys","preparedReplacementKeys"):
   self.assertIn(token,B)
  self.assertIn("if replacementMode{return",B)
  self.assertIn("!replacementMode",B)
  self.assertIn("Ersatzetiketten",M)
  self.assertIn("candidate.id==replacementSeed",B)
  self.assertIn("seedOrigin==model.origin",B)
  self.assertIn("replacementSeed:identity",G)
  self.assertIn("FoilReplacementPolicy.identity(c)",G)
  self.assertIn("FoilReplacementPolicy.ordinaryIssued",B)
 def test_local_confirm_and_no_replay(self):
  self.assertIn("UserDefaults.standard.set(printed",B)
  self.assertIn("await model.refresh(allowReplay:false)",B)
  self.assertIn("guard canConfirmPrinted",B)
  self.assertIn("keys==preparedReplacementKeys",B)
  self.assertIn("guard replacementReady else{return}",B)
  self.assertIn("if replacementMode",B)
 def test_explicit_physical_confirmation(self):
  self.assertIn("replacementMode:true,replacementSeed:",G)
  self.assertIn("Ersatzetikett",G)
  self.assertIn("attached=true",G)
  self.assertIn("proof==nil",G)
if __name__=="__main__":unittest.main()
