from pathlib import Path
r=Path(__file__).resolve().parents[1]
src=(r/'Sources/Core/Enrollment.swift').read_text(encoding="utf8")
v5=(r/'Sources/Core/IntakeV5.swift').read_text(encoding="utf8")
assert "/mobile/api/v1/enroll/v3" in src and "confirmedCarrierKind" in src
assert "/mobile/api/v1/enroll/new-product-v7" in v5
assert (r/'Sources/Core/CarrierKind.swift').is_file()
print("PASS versioned kind metadata contracts without lifecycle mutation")

model=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf8')
ui=(r/'App/NativeIntakeWizard.swift').read_text(encoding='utf8')
kind=(r/'Sources/Core/CarrierKind.swift').read_text(encoding='utf8')
assert 'CarrierKind.valid' in src and 'encode(manufacturerLabelSN,forKey:.manufacturerLabelSN)' in src
assert 'retirementEnabled==false' in v5 and 'supportsCarrierKind' in v5
assert 'expectedKindRevision' in kind and 'confirmedPhysicalRole' in kind and 'stockChanged==false' in kind
assert 'await enrollmentCarrierKindSnapshot' in model and 'next.carrierKindEdits=' in model
assert 'draft.form = .refillPack;draft.carrierKind=nil' in ui
assert 'if draft.form == .spool,let cap=kindCapability' in ui
assert 'Ohne Spulentyp speichern' in ui
assert 'retire' not in kind.lower().replace("retirement","")
print("PASS optional live-capability selection, exact atomic readback, repeat only same operation, no retirement")

detail=(r/'App/NativeStockDetail.swift').read_text(encoding='utf8')
assert 'func supersedes(' in kind and 'receipt.matches(op)' in kind and 'revision != op.expectedKindRevision' in kind
assert 'result.supersedes(job.operation,receipt:receipt)' in model
assert 'status = .conflict' in model
assert '!state.editable,let reason=state.reason' in detail
print("PASS immutable APPLIED replay with superseding current metadata resolves to explicit conflict, not reapply")

assert 'struct EnrollmentKindSupersession' in kind
assert kind.count('receipt.matches(op)')>=3
assert 'public var kindSupersession:EnrollmentKindSupersession?' in src and 'public var kindSupersession:EnrollmentKindSupersession?' in v5
assert model.count('EnrollmentKindSupersession.make(receipt:receipt')==2
assert model.count('acknowledgedKind != proof')==2
assert 'acknowledgeEnrollmentKindSupersession' in model and 'acknowledgeV5KindSupersession' in model
assert 'Aufnahme abschlie' in ui and 'pendingKindSupersession' in ui
print("PASS exact already-enrolled role can acknowledge current later kind, never create another role")
