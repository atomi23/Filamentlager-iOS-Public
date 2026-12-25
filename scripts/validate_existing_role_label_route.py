from pathlib import Path
r=Path(__file__).resolve().parents[1]
s=(r/'App/NativeAssignmentWizard.swift').read_text(encoding='utf8')
route=s.split('private func routeToSpool',1)[1].split('private func',1)[0]
assert 'PlacementPolicy.offerExistingLabel' in route and 'stage = .label(id)' in route and 'model.eligiblePoolSpool' not in route, 'stable existing role must not bypass QR due to transient poolReady'
assert 'onSkip:{skipLabelToLocation(id)}' in s, 'explicit skip must not recurse back into label prompt'
print('PASS existing known role optional label route; no automatic claim')

p=(r/'App/NativePoolClaim.swift').read_text(encoding='utf8')
policy=(r/'Sources/Core/PlacementPolicy.swift').read_text(encoding='utf8')
assert 'public static func offerExistingLabel' in policy
assert 'public static func boundMatchesSelection' in policy
assert 'if boundConflict' in p and 'PlacementPolicy.boundMatchesSelection' in p
assert 'pendingClaim' in p and 'model.retryPool(job)' in p
assert 'Vorhandenen QR-Code scannen' in s and 'Kein neuer Aufkleber n\u00f6tig' in s
print('PASS stable label route, exact selected binding, guided pending retry, no second QR')

m=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf8')
refill=(r/'App/RefillEditors.swift').read_text(encoding='utf8')
nfc=(r/'App/NFCController.swift').read_text(encoding='utf8')
assert 'RefillProofIdentity' in refill and 'proofCurrent' in refill and 'carrierProof=nil' in refill
assert 'PlacementPolicy.sameServerBinding' in m and 'let serverID:String?' in m
commit=m.split('func saveSlot(',1)[1].split('func retryPending()',1)[0]
assert all(x in commit for x in ('storageReady','onlineCarrierEdits.isEmpty','onlineRefillEdits.isEmpty','onlinePoolEdits.isEmpty','input.serverID'))
assert 'messages.count==1' in nfc and 'message.records.count==1' in nfc and 'requireURIRead' in nfc
assert 'nfc.read(requireURI:true)' in refill
print('PASS refill epoch proof, same-server pending slot, and exact single NFC record')

label=s.split("private struct IntakeLabelPage",1)[1]
assert label.index("PlacementPolicy.exactPendingClaim")<label.index("if let bound=state.carriers")
assert "hasPendingClaimForRole(id){stage = .label(id);return}" in s
assert "if hasPendingClaimForRole(id){return}" in s
assert "disabled(checking || hasRolePendingClaim)" in label
assert "jobs.count==1" in policy and 'job.operation.valid' in policy
print("PASS exact pending claim re-entry before active/bound routes; unrelated pending HOLD")
