from pathlib import Path
r=Path(__file__).resolve().parents[1]
core=(r/'Sources/Core/AliasReplacement.swift').read_text(encoding='utf-8-sig')
app=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8-sig')
ui=(r/'App/NativeStockDetail.swift').read_text(encoding='utf-8-sig')
assert 'AliasDetailLabelPolicy' in core
assert 'aliasDetailRequest' in app and 'readAliasDetail' in app
assert 'aliasDetailRequired' in ui and 'currentAliasDetailPin' in ui
section=ui.split('private func labelStatus',1)[1].split('private func actions',1)[0]
assert section.index('if aliasNeeded') < section.index('RollInfoPolicy.resolve')
assert 'aliasDetailHasContinuation' in section
assert 'Etikettwechsel / Auspacken fortsetzen' not in section
assert 'pin.scope.labelID' in section and 'physischer Sticker nicht automatisch' in section
print('PASS: exact migrated canonical label display, readback scope, and no false continuation')

assert 'permitsSameIDActions' in core
assert 'permitsSameIDActions' in section
assert 'expectedAliasDetail' in ui
assert 'aliasSameIDReplacement' in ui and 'expectedInputServerID:pin.scope.serverID,expectedInputRowIdentity:pin.scope.rowIdentity' in ui
modal=(r/'App/MobileEditor.swift').read_text(encoding='utf-8-sig').split('struct DetailQRReprint:View',1)[1].split('struct DetailNFCWriter',1)[0]
assert 'expectedAliasDetail' in modal and 'aliasDetailRequest' in modal and 'permitsSameIDActions' in modal
assert 'pin.generation>1' in ui.split('private func actions',1)[1]
print('PASS: exact same-ID gen1 reprint and existing replacement entry with scoped modal, no placement bypass')
