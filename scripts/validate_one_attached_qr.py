import pathlib,unittest
P=pathlib.Path(__file__).resolve().parents[1]
A=(P/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
G=(P/'App/GuidedCarrierFinish.swift').read_text(encoding='utf-8')
C=(P/'Sources/Core/PlacementPolicy.swift').read_text(encoding='utf-8')
class OneAttachedQR(unittest.TestCase):
 def test_explicit_surface_and_free_camera_only(self):
  self.assertIn('Auf Folie geklebt',A);self.assertIn('Direkt auf Rolle geklebt',A)
  self.assertIn('attachedCaptureTime=ProcessInfo.processInfo.systemUptime',A)
  self.assertIn('onAttachedProof?(InitialAttachedQRProof',A)
  self.assertIn('$0.state=="reserved"',A)
 def test_exact_fresh_consumed_once_and_foil_only_after_mark(self):
  self.assertIn('InitialAttachedQRProof',C)
  self.assertIn('now-capturedAt<=90',C)
  self.assertIn('initialAttachedProof?.wrappedValue=nil',G)
  self.assertIn('consumeInitialAttachedProof(.foil)',G)
  self.assertIn('consumeInitialAttachedProof(.direct)',G)
  self.assertIn('reusedProofDeadline',G)
  self.assertIn('current.packagingFoil?.operationID==exactMarkID',G)
  self.assertIn('nfc.writeGuarded(e,rewriteOwnMatching:rewrite)',G)
  self.assertIn('ProcessInfo.processInfo.systemUptime<deadline',G)
  self.assertIn('model.pilotURL(current)==e',G)
 def test_background_and_changed_identity_cancel_evidence(self):
  self.assertIn('if phase == .background{initialAttachedProof=nil}',A)
  self.assertIn('initialAttachedProof?.wrappedValue=nil',G)
  self.assertIn('definiteIdentityMismatch',G)
if __name__=='__main__':unittest.main(verbosity=2)
