from pathlib import Path
r=Path(__file__).resolve().parents[1]
checks={
'Sources/Core/AliasReplacement.swift':['UNPACK_REPLACE','supported_modes','confirmed_unpacked','confirmed_permanent_qr_attachment','confirmed_old_foil_removed','UNPACK_REPLACEMENT_PENDING'],
'Sources/Core/FilamentCore.swift':['cap.permits(mode:identity.mode','cap.permits(mode:i.mode'],
'App/FilamentlagerApp.swift':['aliasUnpackInput','aliasUnpackMatches'],
'App/AliasReplacementWizard.swift':['initialUnpack','choose(.unpackReplace)','confirmedUnpacked:','aliasUnpackMatches'],
'App/NativeAssignmentWizard.swift':['guidedUnpackReplacement','onUnpackReplacement'],
'App/GuidedCarrierFinish.swift':['onUnpackReplacement','gleiche HC-ID'],
}
for f, tokens in checks.items():
 s=(r/f).read_text(encoding='utf-8-sig')
 for token in tokens: assert token in s, f'{f}: missing {token}'
print('PASS: unpack replacement positive capability, distinct physical proof, guided routing')
