from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
M=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
E=(P/"App/MobileEditor.swift").read_text(encoding="utf-8")
B=(P/"Sources/Core/BatchLabels.swift").read_text(encoding="utf-8")
class ExactReprint(unittest.TestCase):
 def test_original_retry_still_pending(self):
  submit=M.split("private func submitCarrier(",1)[1].split("func discardCarrierConflict",1)[0]
  boundary=submit.split("if await checkCarrierReadback(job",1)[1].split("await LANClient(ep).editCarrier",1)[0]
  self.assertIn("let stored=onlineCarrierEdits.first",boundary)
  self.assertIn("stored.matchedReceipt",boundary)
  self.assertIn("$0.operation==job.operation",boundary)
 def test_same_id_display_not_nfc_or_new_claim(self):
  section=E.split("struct DetailQRReprint:View",1)[1].split("struct DetailNFCWriter",1)[0]
  self.assertIn("model.existingLabelForReprint",section)
  self.assertIn("BatchPDF.render([pin.label]",section)
  for forbidden in ["canWriteNFC","reservePool","issueCarrier","claimPool","activateCarrier","nfc.write"]:
   self.assertNotIn(forbidden,section)
  self.assertIn("ExactExistingLabelReprint",B)
 def test_direct_state_and_supported_replacement(self):
  section=S.split("private func labelStatus",1)[1].split("private func actions",1)[0]
  for token in ["QR-Sticker fehlt","model.existingLabelForReprint","Noch eingeschweißt","QR gegen anderen HC tauschen","keine neue ID"]:
   self.assertIn(token,section)
if __name__=="__main__":unittest.main()
