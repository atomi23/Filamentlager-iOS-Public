import pathlib,unittest
P=pathlib.Path(__file__).resolve().parents[1]
C=(P/"Sources/Core/FilamentCore.swift").read_text(encoding="utf-8")
E=(P/"Sources/Core/Enrollment.swift").read_text(encoding="utf-8")
W=(P/"App/NativeIntakeWizard.swift").read_text(encoding="utf-8")
class PrintedMakerCatalog(unittest.TestCase):
 def test_partial_catalog_one_exact_maker_read_bounded(self):
  x=C.split("public func makerCatalog(",1)[1].split("public func catalog(",1)[0]
  self.assertIn("manufacturers.json",x);self.assertIn("exact.count==1",x);self.assertIn("maker.file.range",x);self.assertIn("rows.count<=5000",x);self.assertIn("matches.count<=20",x)
  self.assertEqual(x.count("await get("),2);self.assertNotIn("POST",x);self.assertIn("query.matches",x)
 def test_no_assumed_weight_or_color_and_stale_query_held(self):
  accept=W.split("if let query=displayedMakerQuery",1)[1].split("guard draft.applyCatalog",1)[0]
  self.assertIn("query==makerLookupKey",accept);self.assertIn("query.matches(item)",accept);self.assertIn("makerSuggestedNominal=item.row.weight",accept)
  for forbidden in ("draft.labelNet=","draft.color=","draft.labelFacts=","saveEnrollment"):
   self.assertNotIn(forbidden,accept)
  self.assertIn("makerLookupKey==key",W);self.assertIn("catalogLookupKey==key",W);self.assertIn("makerSearchedKeys.count<16",W);self.assertIn("catalogSearchedKeys.count<16",W)
  self.assertIn("else if canSearchMakerCatalog{findMakerCatalog()}",W)
 def test_printed_batch_and_unclassified_temperature_remain_local(self):
  self.assertIn("explicitStrong",C);self.assertIn("Stronghero3D",C);self.assertIn("batchValues.contains",C);self.assertIn("captures(strongLogo,in:candidate).isEmpty",C);self.assertIn("unclassifiedTempMin",C);self.assertIn('case "batch":printedBatch=value',E)
  self.assertNotIn("unclassifiedTemp",(P/"Sources/Core/LabelEvidence.swift").read_text())
if __name__=="__main__":unittest.main(verbosity=2)
