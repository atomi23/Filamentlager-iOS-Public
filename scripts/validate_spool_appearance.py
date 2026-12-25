"""Strict source contracts, not native Swift/Xcode runtime verification."""
from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
def read(n):
 f=P/n
 return f.read_text(encoding="utf-8") if f.exists() else ""
C=read("Sources/Core/SpoolAppearance.swift")
L=read("Sources/Core/FilamentCore.swift")
A=read("App/FilamentlagerApp.swift")
U=read("App/NativeSpoolAppearance.swift")
V=read("App/PresentationViews.swift")
D=read("App/NativeStockDetail.swift")
class Appearance(unittest.TestCase):
 def test_wire_contract(self):
  for token in ("mobile-spool-appearance-v1","expected_revision","vendor_identity","expected_epoch","expected_fill_id","row_identity","set_default","set_override","upsert_profile","delete_profile","PROFILE_REFERENCED"):
   self.assertTrue(token in C,token)
  self.assertTrue("/mobile/api/v1/spool-appearance" in L)
  self.assertTrue("404" in L and "409" in L and "503" in L)
 def test_durable_explicit_write(self):
  for token in ("appearancePending","persistAppearancePending","operationID","verifiedServerID","appearanceMutationBusy","retrySpoolAppearance"):
   self.assertTrue(token in A,token)
  self.assertTrue("await loadSpoolAppearance" in A)
  start=A.index("func loadSpoolAppearance") if "func loadSpoolAppearance" in A else -1
  end=A.index("func saveSpoolAppearance") if "func saveSpoolAppearance" in A else -1
  self.assertTrue(start>=0 and end>start and "editSpoolAppearance(" not in A[start:end])
 def test_separate_visual_and_migration(self):
  for token in ("ColorPicker","Spulendesign","Herstellerstandard","Lokale","Spulenform","Migration","SpoolBodyStyle.allCases"):
   self.assertTrue(token in U,token)
  self.assertTrue("spoolDesign" in V)
  self.assertTrue("spoolDesign" in D)
  self.assertTrue("FilamentColor" in V and "woundBand" in V)
  self.assertTrue("case opaque,translucent,clear" in C)
  self.assertTrue("initialRevision==state.revision,initialTarget==target" in U)
  self.assertTrue("state.revision==input.revision" in U)
  self.assertTrue("spoolDesignPending" in read("Sources/Core/OfflineStore.swift"))
 def test_exact_resolution(self):
  for token in ("carrierID","rowIdentity","vendorIdentity","profileID","resolve","liveProfile"):
   self.assertTrue(token in C,token)
  self.assertTrue("mobileRow(spool.id)" in A)
  self.assertTrue("currentFillID==spool.id" in A)
if __name__=="__main__":unittest.main()
