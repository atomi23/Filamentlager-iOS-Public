"""Static source boundary only; real XCTest + Apple-device integration remain separate gates."""
from pathlib import Path
import unittest
P=Path(__file__).resolve().parents[1]
class LocalLabelAI(unittest.TestCase):
 def setUp(self):
  self.ocr=(P/'App/LabelOCR.swift').read_text(encoding='utf-8-sig');self.core=(P/'Sources/Core/FilamentCore.swift').read_text(encoding='utf-8-sig').split('// A narrow, model-independent evidence boundary.')[1];self.ui=(P/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8-sig');self.pool=(P/'App/NativePoolClaim.swift').read_text(encoding='utf-8-sig');self.main=(P/'App/FilamentlagerApp.swift').read_text(encoding='utf-8-sig')
 def test_no_remote_or_photo_provider(self):
  ai=self.ocr.split('// Optional App-only accelerator.')[1]
  self.assertIn('SystemLanguageModel.default',ai);self.assertIn('LanguageModelSession(model:model,instructions:',ai)
  for x in ('URLSession','PrivateCloudCompute','Data)','UIImage','Tool(','tools:','saveEnrollment','httpMethod'):
   self.assertNotIn(x,ai)
 def test_availability_and_old_parser_preserved(self):
  self.assertIn('#if canImport(FoundationModels)',self.ocr);self.assertIn('#available(iOS 26.0, *)',self.ocr);self.assertIn('model.availability',self.ocr);self.assertIn('supportsLocale',self.ocr)
  self.assertIn('return Result(text:text,facts:LabelFacts.parse(text,barcodes:codes))',self.ocr);self.assertIn('.iOS(.v16)',(P/'Package.swift').read_text())
 def test_only_text_fields_and_exact_evidence(self):
  self.assertIn('case vendor,name',self.core);self.assertIn('p.quote==span.joined(separator:"\\n")',self.core);self.assertIn('input.indices.contains(p.firstLine)',self.core);self.assertIn('p.lastLine-p.firstLine<=1',self.core);self.assertIn('text.utf8.count<=4096',self.core)
  self.assertIn('draft.labelConflicts.isEmpty',self.core);self.assertIn('if !invalid,Set(candidates.map{$0.lowercased()}).count==1',self.core)
 def test_user_confirmation_only(self):
  accept=self.core.split('public static func accept(')[1];self.assertIn('contains(suggestion)',accept);self.assertIn('draft.vendor=suggestion.value',accept);self.assertIn('draft.name=suggestion.value',accept)
  self.assertNotIn('draft.labelFacts=',accept);self.assertNotIn('draft.code=',accept);self.assertNotIn('draft.printedLabelSN=',accept);self.assertNotIn('draft.densityText=',accept)
  request=self.ui.split('private func requestLocalLabelAssist(){')[1].split('private func acceptLocalLabelSuggestion(')[0];self.assertNotIn('saveEnrollment',request);self.assertNotIn('LocalLabelAssist.accept',request);self.assertIn('draft==expectedDraft',request);self.assertIn('Button("Vorschlag übernehmen"){acceptLocalLabelSuggestion(suggestion)}',self.ui)
 def test_timeout_and_stale_scope(self):
  self.assertIn('localLabelTicket==ticket',self.ui);self.assertIn('Task.sleep(nanoseconds:8_000_000_000)',self.ui);self.assertIn('page == .photoReview && scenePhase == .active && physicalIntent == .additional',self.ui);self.assertIn('capture.serverID==model.verifiedServerID && capture.draftServerID==draft.serverID',self.ui);self.assertIn('cancelLocalLabelAssist(clearCapture:true)',self.ui)
 def test_transient_existing_photo_handoff(self):
  self.assertIn('var localLabelCapture:LocalLabelCapture?=nil // transient OCR text, never persisted',self.ui);self.assertIn('capture.draftID==draft.draftID',self.ui);self.assertIn('localLabelInputConsumed=true',self.ui);self.assertIn('localLabelCapture:LocalLabelCapture.make(text:result.text,draft:draft',self.pool);self.assertIn('localLabelCapture:LocalLabelCapture.make(text:result.text,draft:draft',self.main)
 def test_bare_field_header_rejected_before_value_validation(self):
  self.assertIn("private static func bareFieldHeader",self.core);self.assertIn("fieldPattern(.vendor)",self.core);self.assertIn("fieldPattern(.name)",self.core);self.assertIn("guard !bareFieldHeader(raw)",self.core)
  self.assertIn("testBareNextFieldHeaderIsNotAValue",(P/"Tests/CoreTests.swift").read_text(encoding="utf-8-sig"))
 def test_native_fixtures_added_not_claimed(self):
  tests=(P/'Tests/CoreTests.swift').read_text(encoding='utf-8-sig');self.assertIn('final class LocalLabelAssistTests: XCTestCase',tests);self.assertEqual(tests.count('func testMixedMaterialOrMalformedSecondLabelNeverResolvedByModel'),1)
if __name__=='__main__':unittest.main(verbosity=2)
