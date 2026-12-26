from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
C=(P/"Sources/Core/CarrierKind.swift").read_text(encoding="utf-8")
class KindChoiceVisibility(unittest.TestCase):
 def test_all_choices_visible_without_noop_write(self):
  dialog=S.split(".confirmationDialog(",1)[1].split(".task{",1)[0]
  self.assertIn("ForEach(CarrierKind.allCases)",dialog)
  self.assertNotIn("allCases.filter",dialog)
  self.assertIn("kind==state.carrierKind",dialog)
  self.assertIn("aktuell",dialog)
  self.assertIn("else{",dialog)
  self.assertIn("model.saveCarrierKind",dialog)
 def test_legacy_and_protected_gates_remain(self):
  self.assertIn("state.editable",S)
  self.assertIn("state.isOriginalScope && protectedOriginal",S)
  self.assertIn("kind != state.carrierKind",C)
if __name__=="__main__":unittest.main()
