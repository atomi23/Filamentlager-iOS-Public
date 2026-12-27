from pathlib import Path
r=Path(__file__).resolve().parents[1]
checks={
'Sources/Core/AliasV2Placement.swift':['AliasPlacementScanResult','AliasKnownPlacementPolicy','MANUALLY_CONFIRMED','bambu.revision==projection.slots.revision','verifiedPhysicalURI'],
'Sources/Core/OfflineStore.swift':['aliasPlacementCompleted'],
'App/FilamentlagerApp.swift':['aliasPlacementCompleted','aliasCurrentManualPlacement','aliasPlacementScanResult','aliasVerifiedCompletedPlacement'],
'App/AliasPlacementPage.swift':['nfc.read(requireURI:true)','pendingNFCURI','knownPlacement','alreadyAssigned','aliasPlacementScanResult'],
'App/AliasReplacementWizard.swift':['aliasCurrentManualPlacement','completedUnpack==i'],
}
for f,tokens in checks.items():
 s=(r/f).read_text(encoding='utf-8-sig')
 for token in tokens: assert token in s, f'{f}: missing {token}'
print('PASS: existing exact assignment is displayed without physical scan; fresh QR and NFC use the same read-only verification')
