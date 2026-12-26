from pathlib import Path
r=Path(__file__).resolve().parents[1]
v=(r/'App/NativeIntakeWizard.swift').read_text(encoding='utf-8')
c=(r/'Sources/Core/LabelEvidence.swift').read_text(encoding='utf-8')
e=(r/'Sources/Core/Enrollment.swift').read_text(encoding='utf-8')
f=(r/'Sources/Core/FilamentCore.swift').read_text(encoding='utf-8')
assert 'setTemperatureInput' in v and 'temperatureInputValid' in v
assert all(k in v for k in ['.nozzleMin','.nozzleMax','.bedMin','.bedMax','.spoolHeat'])
assert 'manualTemperatureInput' in e and 'confirmedLabelEvidence=false' in e
assert 'temperatureContextNotes' in f and 'deferTemperatureConflict' in e
assert 'draft.temperatureInputValid' in c and 'temperatureInput(' in c
assert 'case nozzleBands="nozzle_bands",bedRange="bed_range",spoolHeatBelow="spool_heat_below_c"' in c
assert 'draft.confirmedLabelEvidence==true' in c
print('B30 temperature review source gate PASS')

import re
nozzle=next(l.split('#"',1)[1].split('"#',1)[0] for l in f.splitlines() if 'for t in captures(#"(?:Print' in l)
bed=next(l.split('#"',1)[1].split('"#',1)[0] for l in f.splitlines() if 'let beds=captures' in l)
assert re.findall(nozzle,'Druck temp: 190-220\u00b0C',re.I)==[('190','220','','')]
assert not re.findall(nozzle,'Druck temp: 190-220 F',re.I)
assert not re.findall(bed,'Bed Temp: 60-70 F',re.I)
assert re.findall(bed,'Druckbett-Temperatur: 60-70\u00b0C',re.I)==[('60','70')]
print('B30 actual German nozzle and explicit-unit negatives PASS')

assert 'extension LabelFacts {\n    internal static func nozzleKey' in e
assert e.count('func nozzleKey(')==1
print('B30 shared nozzle-key internal access PASS')
