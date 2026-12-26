import pathlib,unittest
P=pathlib.Path(__file__).resolve().parents[1]
A=(P/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
G=(P/'App/GuidedCarrierFinish.swift').read_text(encoding='utf-8')
class GuidedQRDecision(unittest.TestCase):
 def test_no_hidden_finish_for_unbound_or_inactive(self):
  summary=A.split('private var summary:some View',1)[1].split('private struct IntakeLabelPage',1)[0]
  self.assertIn('switch shelfLabelDecision',summary)
  unbound=summary.split('case .qr:',1)[1].split('case .attachment:',1)[0]
  self.assertIn('QR-Code jetzt zuordnen?',unbound)
  self.assertIn('onOptionalLabel(value)',unbound)
  self.assertIn('Ohne QR weiter',unbound)
  self.assertNotIn('big("Fertig")',unbound)
  attachment=summary.split('case .attachment:',1)[1].split('case .foil:',1)[0]
  self.assertIn('Wo klebt der QR-Sticker?',attachment)
  self.assertNotIn('NFC beschreiben',attachment)
 def test_skip_preserves_verified_role_and_shelf(self):
  skip=A.split('private func skipLabelToLocation',1)[1].split('private struct AssignmentScanPage',1)[0]
  self.assertIn('rememberedShelf(pin,value:verified.location)',skip)
  self.assertIn('deferred.qrDeferred=true',skip)
  self.assertIn('savedRole=deferred;stage = .stockShelf(deferred)',skip)
  self.assertIn('requiresNoCarrier:true',skip)
 def test_freshness_guards_and_live_shelf_visibility(self):
  self.assertIn('if shelfAllowed {shelfPage}',A)
  self.assertIn('.onChange(of:shelfAllowed)',A)
  self.assertIn('guard locationVerified,stockPinMatches',A)
  self.assertIn('model.freshPhysical',A)
  self.assertIn('case .hold:',A)
  self.assertIn('GuidedRolePage.route(model:model,role:role)',A)
  claim=A.split('private func routeCommittedClaim',1)[1].split('fileprivate static func claimMatches',1)[0]
  self.assertIn('rememberedShelf(pin,value:verified.location)',claim)
  self.assertIn('stage = .setup(value);return',claim)
  self.assertIn('case .activeCarrier:return attachmentFinished ? .finish:.active',(P/'Sources/Core/PlacementPolicy.swift').read_text(encoding='utf-8'))
 def test_foil_remains_qr_only_direct_optional_nfc(self):
  self.assertIn('case .packagingDone:',G)
  self.assertIn('Kein NFC und keine Aktivierung vor dem Auspacken.',G)
  self.assertIn('case .nfcVerify:',G)
  self.assertIn('Ohne NFC weiter / sp\u00e4ter',G)
if __name__=='__main__':unittest.main(verbosity=2)
