from pathlib import Path
r=Path(__file__).resolve().parents[1]
checks={
 'OCR printed repeatable code is separate':('Sources/Core/FilamentCore.swift','printedLabelSN'),
 'known product identity decision is centralized':('Sources/Core/Enrollment.swift','KnownProductMatchPolicy'),
 'raw S/N persisted only on explicit v2 operation':('Sources/Core/Enrollment.swift','manufacturerLabelSN'),
 'app explicit known name difference confirmation':('App/NativeIntakeWizard.swift','knownNameDiffers'),
 'new known identity capability check before operation':('App/FilamentlagerApp.swift','repeatableLabelSNCapability'),
 'dedicated readback before enrollment result':('App/FilamentlagerApp.swift','verifyPrintedLabelSN'),
 'separate v6 path':('Sources/Core/IntakeV5.swift','new-product-v6'),
}
for label,(file,token) in checks.items():
 assert token in (r/file).read_text(encoding='utf-8'),label
print('PASS',len(checks),'B20 label identity source contracts')

w=(r/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8')
e=(r/'Sources/Core/Enrollment.swift').read_text(encoding='utf-8')
m=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
assert 'normalizedName' in e and 'Altbestand' in e and 'if !draft.code.isEmpty && !exactCode{return .hardConflict}' in e
assert 'reviewStatus=="NEEDS_REVIEW"' in (r/'Sources/Core/IntakeV5.swift').read_text(encoding='utf-8') and 'reviewStatus=="CONFIRMED"' in w and 'expectedIDs:product?.existingSpoolIDs' in w and 'existingSpools(product:product).contains' in w
assert 'model.dropEnrollmentDraft(draft)' in w and 'onExisting(pin.id)' in w and 'rowIdentity==pin.rowIdentity' in w
assert 'manufacturerLabelSN == nil ? "/mobile/api/v1/enroll":"/mobile/api/v1/enroll/v2"' in e
assert 'encodeIfPresent(manufacturerLabelSN' in e and 'manufacturerSerial!.caseInsensitiveCompare(manufacturerLabelSN!)' in e
assert 'result.matches(serverID:serverID,spoolID:id,rowIdentity:identity,raw:raw)' in m
assert 'readPrintedLabelSN' in (r/'App/NativeRollInfo.swift').read_text(encoding='utf-8')
print('PASS 7 additional identity/review/readback invariants')

# Server-generation tokens are UUIDs at both calls and the async readback boundary.
assert "private var generation = UUID()" in m
assert "host:String,g:UUID) async->Bool" in m
assert "host:String,g:Int) async->Bool" not in m
assert m.count("await verifyPrintedLabelSN(")==2
print("PASS UUID generation token type invariant")
