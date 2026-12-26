"""Source contracts for the guided one-tap intake; native async/device tests remain required."""
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
W=(ROOT/"App/NativeIntakeWizard.swift").read_text(encoding="utf-8")
M=(ROOT/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
P=(ROOT/"Sources/Core/IntakeV5.swift").read_text(encoding="utf-8")
def section(s,a,b):return s.split(a,1)[1].split(b,1)[0]
class GuidedConfirmation(unittest.TestCase):
 def test_lookup_busy_until_evidence(self):
  lookup=section(W,"private func afterForm()","private func findCatalog()")
  self.assertIn("guard !busy",lookup)
  self.assertIn("busy=true;progressText",lookup)
  self.assertIn("await model.readLabelEvidence",lookup)
  self.assertIn("busy=false;go(.known)",lookup)
  self.assertLess(lookup.index("await model.readLabelEvidence"),lookup.index("busy=false;go(.known)"))
  self.assertIn("question.disabled(busy || hasPending)",W)
 def test_durable_retry_only(self):
  submit=W.split("private func submit(){",1)[1]
  self.assertIn("if decision == .retryEnrollment,let job=pendingEnrollment",submit)
  self.assertIn("decision == .retryV5,let job=pendingV5",submit)
  self.assertIn("await model.retryEnrollment(job,deferEvidence:true)",submit)
  self.assertIn("await model.retryV5(job,deferEvidence:true)",submit)
  self.assertEqual(submit.count("decision == .newOperation"),2)
  self.assertIn("onlineV5Edits.contains(where:{$0.id==job.id && $0.status == .uncertain})",M)
  self.assertIn("onlineEnrollments.contains(where:{$0.id==job.id && $0.status == .uncertain})",M)
 def test_evidence_after_durable_commit(self):
  for method,following in [("private func submitV5","private func v5Readback"),("private func submitEnrollment","private func")]:
   code=section(M,method,following)
   for token in ("captureEvidence(&next","if persist(next)","if !deferEvidence{await submitLabelEvidence","verifiedEnrollmentResult="):
    self.assertIn(token,code)
   self.assertLess(code.index("captureEvidence(&next"),code.index("if persist(next)"))
   self.assertLess(code.index("if persist(next)"),code.index("if !deferEvidence{await submitLabelEvidence"))
   self.assertLess(code.index("if !deferEvidence{await submitLabelEvidence"),code.index("verifiedEnrollmentResult="))
  self.assertNotIn("onDismiss:{Task{await model.finishGuidedEvidence()}}",M)
  self.assertNotIn("deferredWizardEvidenceIDs",M)
  self.assertIn("finishGuidedEvidenceForCompletedRole",M)
  self.assertIn("onlyUnattempted:true",M)
  self.assertIn("model.onlineLabelEvidence.count",M)
  self.assertIn("await model.retryLabelEvidence(job.id)",M)
  self.assertIn("guard persist(next) else{return}",M)
 def test_lifecycle_and_once_only_handoff(self):
  self.assertIn("scenePhase == .active",W)
  self.assertIn("await model.refresh(allowReplay:false)",W)
  self.assertIn("handedOff=true;onVerified(result.spoolID)",W)
  self.assertIn("guard !busy,!handedOff,active",P)
  self.assertIn("if enrollment != nil && v5 != nil{return .blocked}",P)
  self.assertIn("return status == .uncertain ?",P)
 def test_density_final_confirmation(self):
  self.assertIn("prepareAutomaticDensity(&draft){afterDensity()}",W)
  self.assertIn("confirmAutomaticDensity(&draft)",W)
  self.assertIn("Button(\"Dichte ändern\")",W)
  self.assertIn("draft.confirmedDensityEstimate=false",P)
  self.assertIn("draft.confirmedDensityEstimate=true",P)
  self.assertIn("guard draft.productID==nil",P)
  self.assertIn("guard let reference=materialDensityReference(material)",P)
  self.assertIn("confirmedLabelEvidence==true",P)
  self.assertIn("source:.catalogEstimate",P)
  self.assertIn("source:.materialEstimate",P)
  self.assertIn("automaticUsageProvenanceOK == (op.densityProvenance == .manufacturerValue",P)
if __name__=="__main__":unittest.main()
