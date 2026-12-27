from pathlib import Path
r=Path(__file__).resolve().parents[1]
a=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
v=(r/'App/NativeStockDetail.swift').read_text(encoding='utf-8')
c=(r/'Sources/Core/VisualColorOverlay.swift').read_text(encoding='utf-8')
t=(r/'Tests/CoreTests.swift').read_text(encoding='utf-8')
assert 'VisualColorDisplayPin' in c and 'visualDisplayColors' in a
assert 'model.displayColors(for:s)' in a.split('private func spoolRow(',1)[1].split('private func carrierRow(',1)[0]
assert 'model.displayColors(for:s)' in v and 'visualDisplayChoice(for:s)' in v
batch=a.split('private func refreshVisualInventory',1)[1].split('private func localVisualColorCarrier',1)[0]
assert 'VisualColorDisplayPin.batchIDs' in batch and 'api.visualColorCapability()' in batch and 'api.visualColorOverlay(' in batch and 'api.saveVisualColorOverlay' not in batch
assert 'reconcileVisualDisplay' in batch and 'receipt.readback' in a
assert 'func testB32VisualDisplayPinBoundedAndExact' in t
print('B32 independent display pin and bounded GET-only inventory source gate PASS')

assert 'visualDisplayColors.removeValue(forKey:spoolID)' in batch
assert 'snapshot.eligibleValid' in c and 'capability.permits(serverID:serverID)' in c
assert 'selected.count==8' in c and 'selected.count==2' in c
recover=a.split('private func submitVisualColor',1)[1].split('var onlineLabelEvidence',1)[0].split('// A POST response or subsequent GET may fail after commit.',1)[1]
assert 'api.saveVisualColorOverlay' not in recover and 'stored.readback(snap,operation:op)' in recover and 'snap.visual==op.visual' in recover
assert 'visualDisplayColors=[:];visualInventoryCursor=0;visualInventoryReadID=nil' in a
assert 'currentVisualProof' in v and 'model.visualColorProofCurrent(proof)' in v
print('B32 wrong-scope removal, stale display/edit separation, original receipt invariants PASS')

assert 'struct VisualColorReadFence' in c and 'enum VisualColorStructuralScope' in c
assert 'visualReadFence.accepts(spoolID:snap.spoolID,token:token)' in a
assert 'visualReadFence.invalidate(spoolID:op.spoolID)' in a
assert 'visualReadFence.accepts(spoolID:proof.snapshot.spoolID,token:proof.readToken)' in a
assert 'pruneVisualDisplay()' in a.split('if readOK,mobile != nil',1)[1].split('Task{await refreshVisualInventory()}',1)[0]
assert 'VisualColorStructuralScope.carrier(' in a and 'VisualColorStructuralScope.productFingerprint(' in a
assert 'testB32VisualDisplayRejectsOutOfOrderReadsAndMutationFence' in t and 'testB32VisualDisplayStructureAndProductIdentityInvalidation' in t
print('B32 independent per-spool read fence, mutation invalidation and strict structural authority gates PASS')

assert 'retireIneligible(state)' in a and 'retireIneligible(after)' in a and 'retireIneligible(snap)' in a
assert 'productFingerprint:fp' in a and 'self.productFingerprint==productFingerprint' in c
assert 'let pid=s.filament?.id' in batch and 'productID:product.id' not in a.split('private func reconcileVisualDisplay',1)[1].split('private func visualSnapshotMatchesLocal',1)[0]
assert 'visualReadFence.invalidate(spoolID:id)' in a.split('private func pruneVisualDisplay',1)[1].split('func displayColors',1)[0]
print('B32 all known ineligible reads retire display, exact known product fields bound, optional IDs unwrapped PASS')

assert 'claimVisualDetailPriority' in a and 'releaseVisualDetailPriority' in a
assert '!visualReadFence.hasPriority(spoolID:s.id)' in batch and 'if visualReadFence.hasPriority(spoolID:spoolID){continue}' in batch
assert 'sameVisualEditState' in c and 'renewVisualProof' in v and 'confirmed=false' in v
print('B32 active detail and editor priority leases, intentional unchanged-proof renewal without draft overwrite PASS')
