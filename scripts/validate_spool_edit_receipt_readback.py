from pathlib import Path
r=Path(__file__).resolve().parents[1]
f=(r/'Sources/Core/FilamentCore.swift').read_text(encoding='utf-8')
a=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
assert 'mobileEditReceiptCapability' in f and 'mobileEditReceiptReadback' in f
part=a.split('func recheckGuidedLocationReadOnly',1)[1].split('func retryMobileEdit',1)[0]
assert 'recoverGuidedLocationReceipt' in part and 'mobileEdit(' not in part
print('B32 receipt readback gate PASS')

core=(r/'Sources/Core/SpoolEditReceipt.swift').read_text(encoding='utf-8')
assert 'sha256-python-jsoncanon-ascii-scope-spool-v1' in core
assert all(x in core for x in ('X-Mobile-Receipt-Server','X-Mobile-Receipt-Spool','X-Mobile-Receipt-Row','X-Mobile-Receipt-Digest'))
assert 'receipt.matches(op)' in core and 'currentFieldsMatch' in core
assert 'next.edits[i].matchedReceipt=found.receipt' in part and 'persist(next)' in part and 'closeMobileReadback(stored)' in part
assert 'stillCurrent(),cap.permits(serverID:sid)' in part and 'stillCurrent(),found.proves(op)' in part
assert 'await refresh(allowReplay:false)' in part and 'mobileEdit(' not in part
assert 'SpoolEditReceipt.swift' in (r/'Filamentlager.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
print('exact original readback + historical proof durability gate PASS')
