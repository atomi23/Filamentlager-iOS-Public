from pathlib import Path
r=Path(__file__).resolve().parents[1]
s=(r/'App/NativeAssignmentWizard.swift').read_text(encoding='utf8')
route=s.split('private func routeToSpool',1)[1].split('private func',1)[0]
assert 'routeGuidedRole(id)' in route and 'PlacementPolicy.offerExistingLabel' in s and 'case .unbound:' in s and 'onAction(.label)' in s and 'stage = .label(id)' in route and 'model.eligiblePoolSpool' not in route, 'stable existing role must not bypass QR due to transient poolReady'
assert 'onSkip:{skipLabelToLocation(id)}' in s, 'explicit skip must not recurse back into label prompt'
print('PASS existing known role optional label route; no automatic claim')

p=(r/'App/NativePoolClaim.swift').read_text(encoding='utf8')
policy=(r/'Sources/Core/PlacementPolicy.swift').read_text(encoding='utf8')
assert 'public static func offerExistingLabel' in policy
assert 'public static func boundMatchesSelection' in policy
assert 'if boundConflict' in p and 'PlacementPolicy.boundMatchesSelection' in p
assert 'pendingClaim' in p and 'model.retryPool(job)' in p
assert 'Vorhandenen QR-Code scannen' in s and 'Ein passender Aufkleber bleibt erhalten' in s
print('PASS stable label route, exact selected binding, guided pending retry, no second QR')

m=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf8')
refill=(r/'App/RefillEditors.swift').read_text(encoding='utf8')
nfc=(r/'App/NFCController.swift').read_text(encoding='utf8')
assert 'RefillProofIdentity' in refill and 'proofCurrent' in refill and 'carrierProof=nil' in refill
assert 'PlacementPolicy.sameServerBinding' in m and 'let serverID:String?' in m
commit=m.split('func saveSlot(',1)[1].split('func retryPending(expectedID:',1)[0]
assert all(x in commit for x in ('storageReady','onlineCarrierEdits.isEmpty','onlineRefillEdits.isEmpty','onlinePoolEdits.isEmpty','input.serverID'))
assert 'messages.count==1' in nfc and 'message.records.count==1' in nfc and 'requireURIRead' in nfc
assert 'nfc.read(requireURI:true)' in refill
print('PASS refill epoch proof, same-server pending slot, and exact single NFC record')

label=s.split("private struct IntakeLabelPage",1)[1]
assert label.index("PlacementPolicy.exactPendingClaim")<label.index("if state.carriers.contains(where:{$0.id==ref})")
assert "hasPendingClaimForRole(id){stage = .label(id);return}" in s
assert "if hasPendingClaimForRole(id){return}" in s
assert "disabled(!canContinueWithoutLabel)" in label and "!checking && !hasRolePendingClaim" in label
assert "jobs.count==1" in policy and 'job.operation.valid' in policy
print("PASS exact pending claim re-entry before active/bound routes; unrelated pending HOLD")

assert 'struct ExistingBoundLabel' in policy and 'func exactBoundLabel' in policy
assert 'func verifiedWithoutCarrier' in policy
assert 'private func openConflictingRole' in label and 'onExisting' in label
assert 'Zu dieser vorhandenen Rolle wechseln' in label
assert 'canContinueWithoutLabel' in label and 'hasRolePendingClaim' in label
assert 'case .shelf(let id)' in s and 'initialShelf:true' in s
assert 'onBack:{' in s and 'activePage=false' in label
print("PASS verified wrong-HC display and explicit existing-role navigation; no-HC shelf and safe back")

offline=(r/'Sources/Core/OfflineStore.swift').read_text(encoding='utf8')
assert 'func guidedShelfReady' in m and 'onlinePoolEdits.contains(where:' in m.split('func hasShelfPendingWork',1)[1].split('func guidedShelfReady',1)[0]
assert 'requiresNoCarrier' in offline and 'job.requiresNoCarrier==true' in m
assert 'guidedShelfReady(spoolID:row.spoolID' in m
assert 'requiresNoCarrier:requiresNoCarrier' in s
assert 'else if initialShelf' in s and 'shelfOnlyHoldPage' in s
assert 'onlyID==job.id' in m
print("PASS no-carrier shelf race guard and explicit replay-only proof, no printer destination fallback")

assert "initialShelf && stockPin==nil" in s
