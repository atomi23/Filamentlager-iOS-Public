from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
N=(P/"App/NativePoolClaim.swift").read_text(encoding="utf-8")
C=(P/"Sources/Core/PlacementPolicy.swift").read_text(encoding="utf-8")
M=(P/"App/MobileEditor.swift").read_text(encoding="utf-8")
F=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
class GuidedLabelEntry(unittest.TestCase):
 def test_unbound_detail_direct(self):
  label=S.split("private func labelStatus",1)[1].split("private func actions",1)[0]
  self.assertIn("QR-Etikett zuordnen",label)
  self.assertIn("reviewStatus==",label)
  self.assertIn("labelServerID",label)
  self.assertIn("case .label(let",S)
  self.assertIn("stage = .label(id)",A.split("stageContent.onAppear",1)[1].split("private var stageContent",1)[0])
 def test_manual_reserved_only(self):
  self.assertIn("HC-Code eingeben",A)
  self.assertIn("PlacementPolicy.manualReservedLabel",A)
  self.assertIn("manualEntry:true",A)
  self.assertIn("manualEntry",N)
  self.assertIn("state.poolAvailable",C.split("func manualReservedLabel",1)[1].split("public static func",1)[0])
  self.assertIn("claimedFillID==nil",C.split("func manualReservedLabel",1)[1].split("public static func",1)[0])
 def test_design_edit_reuses_picker(self):
  self.assertIn("NativeSpoolDesignChoice",M)
  self.assertIn("Spulendesign",M)
  self.assertIn("case .spoolDesign(let sid):",M)
 def test_visible_version(self):
  v=F.split("private var appVersionDescription",1)[1].split("private var appVersionSection",1)[0]
  self.assertNotIn("(Build",v)
  self.assertIn("MARKETING_VERSION=0.2.12;CURRENT_PROJECT_VERSION=32",(P/"scripts/generate_project.py").read_text())
if __name__=="__main__":unittest.main()
