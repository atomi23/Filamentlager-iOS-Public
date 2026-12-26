import pathlib,unittest
P=pathlib.Path(__file__).resolve().parents[1]
N=(P/"App/NFCController.swift").read_text(encoding="utf-8")
M=(P/"App/MobileEditor.swift").read_text(encoding="utf-8")
L=(P/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
class GuardedActiveNFC(unittest.TestCase):
 def test_no_hardware_write_or_verified_readback_without_current_session_authority(self):
  already=N.split("case .alreadyCorrect:",1)[1].split("case .refuse:",1)[0]
  self.assertLess(already.index("guard self.authorized(s)"),already.index("self.verifiedWriteURL=url"));self.assertIn("Task { @MainActor in",already)
  write=N.split("case .writeBlank,.rewriteMatching:",1)[1]
  self.assertLess(write.index("guard self.authorized(s)"),write.index("tag.writeNDEF(new)"))
  self.assertEqual(write.count("guard self.authorized(s,mayHaveWritten:true)"),2)
  self.assertLess(write.rindex("guard self.authorized(s,mayHaveWritten:true)"),write.index("self.verifiedWriteURL=url"))
  auth=N.split("@MainActor private func authorized(",1)[1].split("private func revokeGuarded",1)[0]
  self.assertIn("session === s,!ending",auth);self.assertIn("gate.permits(sessionID:guardedSessionID",auth);self.assertIn("identityCurrent:check()",auth)
 def test_active_writer_pins_live_identity_and_cancels(self):
  self.assertIn("nfc.writeGuarded(pin.url",M);self.assertIn("UIApplication.shared.applicationState != .background",M);self.assertIn("model.guidedActiveNFCIdentity(pin.url)==pin",M)
  self.assertIn(".onChange(of:exact)",M);self.assertIn("nfc.invalidateGuardedWrite()",M);self.assertIn("next == .background",M)
  self.assertIn("deadline:ProcessInfo.processInfo.systemUptime+30",N);self.assertIn("asyncAfter(deadline:.now()+30)",N);self.assertIn("verifiedWriteURL=nil;result=nil",N)
 def test_system_nfc_inactive_not_background_and_legacy_paths_kept(self):
  self.assertIn("phase != .inactive || !nfc.hasGuardedWriteSession",L);self.assertIn("else if phase == .background {nfc.cancel()}",L)
  self.assertIn("if connected == false{nfc.cancel()}",L);self.assertIn("guard let gate=guardedGate else{return true}",N)
  self.assertIn("func write(_ url:URL,rewriteOwnMatching:Bool=false){start(url,rewriteOwnMatching:rewriteOwnMatching)}",N)
if __name__=="__main__":unittest.main(verbosity=2)
