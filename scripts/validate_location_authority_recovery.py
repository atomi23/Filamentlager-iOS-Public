from pathlib import Path
r=Path(__file__).resolve().parents[1]
a=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
v=(r/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
o=(r/'Sources/Core/OfflineStore.swift').read_text(encoding='utf-8')
assert 'var failure:WorkflowFailure?' in o and 'recordFailure(' in o
assert 'INVENTORY_AUTHORITY_HOLD_503' in o
assert 'func recheckGuidedLocationReadOnly' in a
recheck=a.split('func recheckGuidedLocationReadOnly',1)[1].split('func retryMobileEdit',1)[0]
assert 'await refresh(allowReplay:false)' in recheck and 'for attempt in 0..<3' in recheck
assert 'mobileEdit(' not in recheck and 'retryGuidedLocation(' not in recheck and 'queueEdit(' not in recheck
assert 'exactLocationScope' in recheck and 'lifecycle.accepts' in recheck
assert 'locationDiagnosticCode' in v and 'recheckGuidedLocationReadOnly' in v
assert 'inventoryReadFailure' in a and 'locationAuthorityHold' in a
assert 'authorityHold:model.locationAuthorityHold' in a
assert 'failure=WorkflowFailure.classify(error)' in a and 'failed.recordFailure' in a
assert 'if !remaining.hasExactLocationReceipt {' in recheck and 'if remaining.status == .uncertain {await recoverGuidedLocationReceipt(remaining' in recheck
assert 'let cap=try await api.mobileEditReceiptCapability()' in recheck and 'found.proves(op)' in recheck
assert 'next.edits[i].matchedReceipt=found.receipt' in recheck and 'guard persist(next)' in recheck
assert 'if failure == .unavailable {inventoryReadFailure=failure;markStale()}' in a
print('B30 authority HOLD/recovery source gate PASS')
