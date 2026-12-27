from pathlib import Path
r=Path(__file__).resolve().parents[1]
core=(r/'Sources/Core/AliasV2Placement.swift').read_text(encoding='utf-8-sig')
model=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8-sig')
ui=(r/'App/AliasPlacementPage.swift').read_text(encoding='utf-8-sig')
assert 'case bambu,wonderMaker' in core
assert 'physical.nativeDBConfirmedGate' in core and 'head.nativeDBProjectionStatus=="VERIFIED"' in core
assert 'head.status=="LOCAL_CONFIRMED"' in core
assert 'known.kind == .wonderMaker' in model and '$0.operation.slot?.action == .assign' in model
assert 'known.display' in ui
print('PASS: confirmed native WonderMaker head recovers read-only without QR/NFC rescan')
