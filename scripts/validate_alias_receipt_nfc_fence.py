from pathlib import Path
r=Path(__file__).resolve().parents[1]
ui=(r/'App/AliasPlacementPage.swift').read_text(encoding='utf-8-sig')
core=(r/'Sources/Core/AliasV2Placement.swift').read_text(encoding='utf-8-sig')
nfc=(r/'App/NFCController.swift').read_text(encoding='utf-8-sig')
assert '@State private var exactCompletedPlacement:AliasKnownPlacement?' in ui
assert 'exactCompletedPlacement==known' in ui
assert '.onChange(of:knownPlacement)' in ui
assert 'expectedServerID==model.verifiedServerID' in ui and 'guard sameServer else{return nil}' in ui
assert 'public let revision:Int' in core.split('public struct AliasKnownPlacement:Equatable',1)[1].split('public enum AliasKnownPlacementPolicy',1)[0]
assert 'public let stableCarrierID:String' in core.split('public struct AliasKnownPlacement:Equatable',1)[1].split('public enum AliasKnownPlacementPolicy',1)[0]
assert 'nfc.$placementReadResult' in ui and 'AliasPlacementNFCPolicy.accepts(expected:nfcSessionID,observed:value.sessionID' in ui
assert 'guard let session=nfc.readPlacementURI() else' in ui
assert 'sameServer:localReadContext' in ui and 'model.verifiedServerID==nil || sameServer' in ui
assert 'request==proofRequest,scenePhase == .active,sameServer' in ui
assert 'guard Self.available,session==nil else{return nil}' in nfc
assert 'placementReadID==id' in nfc and 'cancelPlacementRead' in ui
assert 'nfc.$result.compactMap' not in ui
print('PASS: exact receipt display fence, captured server and dedicated hardware read session')

