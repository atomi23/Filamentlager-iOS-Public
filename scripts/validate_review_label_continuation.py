from pathlib import Path
r=Path(__file__).resolve().parents[1]
v=(r/'App/NativeInventoryReview.swift').read_text(encoding='utf-8')
a=(r/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
m=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
c=(r/'Sources/Core/InventoryReview.swift').read_text(encoding='utf-8')
for p in (r/'App').glob('*.swift'):
 s=p.read_text(encoding='utf-8')
 assert not any(token in s for token in ('\u00c3\u00a4','\u00c3\u00bc','\u00c2\u00b7','\u00e2\u20ac\u00a6')),(p,'literal mojibake')
assert 'Bestehende Rolle best\u00e4tigt' in v and 'N\u00e4chste Rolle pr\u00fcfen' in v
assert 'reviewedLabelInput' in v and 'reviewLabelAllowed' in v and 'onConfirmedExisting' in v
assert 'ReviewedLabelPin' in c and 'mobileRowIdentity' in c and 'reviewRowIdentity' in c
assert 'reviewLabelWait' in a and 'reviewedLabelPin' in a and 'expectedRow:savedRole?.rowIdentity' in a
assert 'PlacementPolicy.verifiedWithoutCarrier' in m and 'eligiblePoolSpool(pin.spoolID)' in m
assert 'Visueller Farbwert fehlt' in m
print('B31 UTF8 review labels / exact optional existing-role QR source gate PASS')

assert 'rememberedShelf(saved,value:location)' in a and 'if input.reviewedLabelPin != nil{dismiss();return}' in a
assert 'exact.reviewedLabelPin=pin' in a
p=(r/'App/NativePoolClaim.swift').read_text(encoding='utf-8')
assert 'input.reviewedLabelPin?.mobileRowIdentity ?? model.mobileRow(id)?.rowIdentity' in p
assert 'if bound==nil,let review=input.reviewedLabelPin,!model.reviewLabelAllowed(review)' in p
print('B31 exact row preserved across physical confirmation and direct shelf return PASS')
