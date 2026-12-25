"""Static source contracts plus independent arithmetic layout fixtures (no SwiftUI runtime)."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
M=(ROOT/'App/FilamentlagerApp.swift').read_text(encoding='utf-8-sig');P=(ROOT/'App/PresentationViews.swift').read_text(encoding='utf-8-sig')
H=M.split('private var homeTab:',1)[1].split('private var inventoryTab:',1)[0]
class LayoutContracts(unittest.TestCase):
 def test_dynamic_equal_row_actual_view_layout(self):
  self.assertTrue('DashboardEqualRowLayout(singleColumn:dashboardTypeSize.isAccessibilitySize,spacing:8)' in H)
  self.assertTrue('sizeThatFits(ProposedViewSize(width:columnWidth,height:nil))' in P)
  self.assertTrue('DashboardLayoutMetrics(' in P)
  self.assertTrue('subviews[index].place(' in P and 'anchor:.topLeading' in P)
  self.assertTrue('height:CGFloat(frame.height)' in P)
 def test_top_title_and_full_text(self):
  self.assertTrue('HStack(alignment:.top,spacing:7)' in H)
  self.assertTrue('minHeight:88,maxHeight:.infinity,alignment:.topLeading' in H)
  self.assertEqual(H.count('.fixedSize(horizontal:false,vertical:true)'),2)
  self.assertTrue('.lineLimit' not in H and '.clipped(' not in H and 'maximumScaleFactor' not in H)
 def test_actions_and_accessibility(self):
  labels=['Rolle erfassen','Rolle zuweisen / umsetzen','Etiketten drucken','Bestand durchsuchen','Rollen-Info','Bestand prüfen']
  for label in labels:self.assertTrue(f'homeAction("{label}"' in H)
  self.assertTrue('assignmentInput=AssignmentInput(origin:model.origin,intent:.newRoll)' in H)
  self.assertTrue('assignmentInput=AssignmentInput(origin:model.origin,intent:.placement)' in H)
  self.assertTrue('buttonStyle(.plain).disabled(model.endpoint==nil).accessibilityElement(children:.combine)' in H)
 def test_realistic_body_independent_of_filament(self):
  self.assertTrue('@AppStorage("filamentlager.spoolBodyMode")' in P and '@AppStorage("filamentlager.spoolBodyColors")' in P)
  self.assertTrue('SpoolBodyAppearance.preset(' in P and 'SpoolBodyAppearance.isFilamentTinted(' in P)
  flange=P.split('private var flangeColor',1)[1].split('private var frontFlange',1)[0]
  self.assertTrue('if legacyTint' in flange and 'AngularGradient(colors:hues+Array(hues.prefix(1))' in flange)
  self.assertTrue('else{Circle().strokeBorder(bodyInk' in flange)
  self.assertTrue('woundBand' in P and 'LinearGradient(colors:bandColors' in P and 'rotationEffect(.degrees(-11))' in P)
 def test_local_per_vendor_override_and_legacy_switch(self):
  self.assertTrue('Picker("Spulenfarbe",selection:$spoolBodyMode)' in M)
  self.assertTrue('SpoolBodyAppearance.updating(' in M and 'SpoolBodyAppearance.vendorChoices(' in M)
  self.assertTrue('bodyPreset' in P and 'accessibilityLabel(' in P)
 def test_independent_layout_reference_model(self):
  def model(width, heights, accessible=False, spacing=8):
   cols=1 if accessible or width<280 else 2
   cw=(width-spacing*(cols-1))/cols
   rows=[max(heights[i:i+cols]) for i in range(0,len(heights),cols)]
   return cw,[(i%cols*(cw+spacing),sum(rows[:i//cols])+i//cols*spacing,rows[i//cols]) for i in range(len(heights))]
  self.assertEqual(model(352,[88,120,88,102,88,88]),(172,[(0,0,120),(180,0,120),(0,128,102),(180,128,102),(0,238,88),(180,238,88)]))
  self.assertEqual(model(260,[88,120]),(260,[(0,0,88),(0,96,120)]))
  self.assertEqual(model(352,[160,220],True),(352,[(0,0,160),(0,168,220)]))
  self.assertEqual(model(352,[96]),(172,[(0,0,96)]))
if __name__=='__main__':unittest.main()
