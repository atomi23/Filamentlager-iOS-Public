import pathlib,unittest
P=pathlib.Path(__file__).resolve().parents[1]
A=(P/"App/NativeAssignmentWizard.swift").read_text(encoding="utf-8")
G=(P/"App/GuidedCarrierFinish.swift").read_text(encoding="utf-8")
M=(P/"App/MobileEditor.swift").read_text(encoding="utf-8")
S=(P/"App/NativeStockDetail.swift").read_text(encoding="utf-8")
L=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
I=(P/"App/NativeIntakeWizard.swift").read_text(encoding="utf-8")
class GuidedContinuation(unittest.TestCase):
 def test_return_preserves_exact_verified_shelf_read_only(self):
  remember=A.split("private func rememberedShelf(",1)[1].split("private func resumeActiveNFC",1)[0]
  self.assertIn("savedRole==pin",remember);self.assertIn("stockShelfPermitted(pin)",remember);self.assertIn("GuidedFinishPolicy.shelfVerified",remember);self.assertIn("model.mobileRow(pin.spoolID)?.fields.location",remember);self.assertIn("remembered.verifiedShelf=GuidedShelfReturn",remember);self.assertNotIn("savedRole=remembered",remember)
  for forbidden in ("submit", "saveSlot", "saveGuidedLocation", "retry", "issueCarrier"):
   self.assertNotIn(forbidden,remember)
  self.assertIn("desiredShelf=remembered.location",A);self.assertIn("desiredShelf==nil{desiredShelf=value}",A);self.assertIn("else if locationVerified {summary}",A);self.assertIn("stockPin?.verifiedShelf==nil",A)
  self.assertIn("if let pin=savedRole,pin.spoolID==id{stage = .stockShelf(pin)}",A)
 def test_active_nfc_same_role_only(self):
  self.assertIn("identity==model.guidedActiveNFCIdentity(url)",M);self.assertIn("guard confirmed,exact,phase == .active",M);self.assertIn("nfc.writeGuarded(pin.url",M);self.assertIn("expectedIdentity:identity",S);self.assertIn("identity.spoolID==s.id",S)
  gate=L.split("func guidedActiveNFCIdentity(",1)[1].split("func nfcRequiresRefresh",1)[0]
  for required in ("freshPhysical", "holders.count==1", "c.active", "row.valid", "!physical.rfidProtected", "physical.nativeBambuTagged != true"):
   self.assertIn(required,gate)
  self.assertIn("savedRole=remembered;stage = .activeNFC(remembered,identity)",A);self.assertIn("onFinished:{nfc.cancel();stage = .stockShelf(pin)}",A)
  self.assertIn("QR zugeordnet. Möchtest du jetzt den eigenen NFC beschreiben",A);self.assertIn("Ohne NFC weiter / nächste Rolle",A);self.assertIn("if carrier.isPackagingFoil",A)
  self.assertIn("Direkt auf der Rolle",G);self.assertIn("Eigenen NFC beschreiben?",G);self.assertIn("page = .write",G)
  accept=G.split("private func accept(_ raw:",1)[1].split("private func activate()",1)[0]
  self.assertLess(accept.index("if temporaryMode"),accept.index("GuidedPermanentReadNext.resolve"))
  self.assertIn("case .offerNFC:qrProof=e",accept);self.assertIn("page = .nfcVerify",accept)
  self.assertIn("NFC beschreiben",G);self.assertIn("Ohne NFC weiter / später",G);self.assertIn("qrProof==value{page = .nfcVerify}",G)
  self.assertIn("Eigenen leeren NFC beschreiben / vorhandenen prüfen",M);self.assertIn("Nur vorhandenen exakt passenden NFC erneut beschreiben",M);self.assertIn("beginGuardedWrite(rewrite:true)",M);self.assertIn("beginGuardedWrite()",M);self.assertIn("DisclosureGroup(\"Denselben QR anzeigen\")",M)
 def test_local_ai_status_is_transient_not_saved(self):
  self.assertIn("localLabelStatusSummary",I);self.assertIn("Verf",I);self.assertIn("localLabelAcceptedCount+=1",I);self.assertIn("localLabelAttempted=true",I);self.assertIn("localLabelAcceptedCount=0;localLabelAttempted=false",I)
  self.assertIn("case .notNeeded",I);self.assertIn("case .unavailable",I);self.assertIn("case .available",I);self.assertIn("case .attempted",I)
if __name__=="__main__":unittest.main(verbosity=2)
