from pathlib import Path
r=Path(__file__).resolve().parents[1]
v=(r/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8')
e=(r/'Sources/Core/Enrollment.swift').read_text(encoding='utf-8')
n=(r/'Sources/Core/NewProductEnrollment.swift').read_text(encoding='utf-8')
assert 'colorEditorSeed' in v and 'chooseVisualSwatch' in v and 'confirmColorEditor' in v
assert 'colorEditorPicked' in v and 'disabled(!colorEditorPicked)' in v
assert 'draft.color=entry;nextFact()' not in v
assert 'preferredColorDescription' in e and 'labelFacts?.colorName' in e
assert 'manualColorEditorName' in e and 'manualColorEditorHex' in e
assert 'colorHex:color.hex' in n and 'case vendor,name,material' in n
assert 'multi_color_hexes' not in n
print('B30 color text / explicit single visual HEX source gate PASS')
