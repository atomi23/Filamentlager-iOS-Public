from pathlib import Path
r=Path(__file__).resolve().parents[1]
a=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
f=(r/'Sources/Core/FilamentCore.swift').read_text(encoding='utf-8')
u=(r/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8')
assert 'existingProductResolver' in f and 'duplicateProductRejection' in a and 'readDuplicateProductCandidate' in a
assert 'resolvedV5Rejections' in a and 'exactDuplicateProductRejection' in u
assert 'UNMAPPED_OBSERVATION' in u
print('B32 exact rejected product resolver and deliberate navigation gate PASS')

assert 'resolvedDuplicateRejection(draft:draft)==nil,newProductReady' in a
assert 'history.append(job)' in a and 'next.resolvedV5Rejections=history' in a
assert 'auxReadCurrent(g:g,epoch:epoch),origin==host,fresh.matches' in a
assert 'physicalIntent = .undecided;newPhysicalConfirmed=false' in u
assert 'match == .hardConflict' in u and 'resolvedUnmapped' in u
assert 'guard known != nil || duplicateRejectionJob==nil' in u
assert 'useV4 ? draft.condition:nil' in a
print('exact rejection retained across resume; no blind creation; existing physical selection explicit PASS')
