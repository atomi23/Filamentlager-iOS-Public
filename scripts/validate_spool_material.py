"""Source integration gates; native Swift tests remain a separate build requirement."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
def read(n):return (ROOT/n).read_text(encoding="utf-8")
class Material(unittest.TestCase):
 def test_wire_optional_and_capability(self):
  c=read("Sources/Core/SpoolAppearance.swift")
  for x in ('enum SpoolBodyMaterial','case unknown,plastic,cardboard','bodyMaterial="body_material"','bodyMaterials="body_materials"','encodeIfPresent(bodyMaterial','supportsBodyMaterial','matchesUpsert'):
   self.assertIn(x,c)
 def test_appearance_picker_is_not_disposal(self):
  u=read("App/NativeSpoolAppearance.swift")
  for x in ('Spulenmaterial','Transparenz','SpoolBodyMaterial.allCases','supportsBodyMaterial','Filamentfarbe','Pappe'):
   self.assertIn(x,u)
  self.assertNotIn('CarrierKind',u)
 def test_material_texture_not_winding(self):
  v=read("App/PresentationViews.swift")
  self.assertIn('profile.bodyMaterial == .cardboard',v)
  self.assertIn('cardboardTexture',v)
  band=v[v.index('private var woundBand'):v.index('@ViewBuilder private var flangeColor')]
  self.assertNotIn('cardboardTexture',band)
  self.assertNotIn('bodyMaterial',band)
if __name__=='__main__':unittest.main()
