from pathlib import Path
r=Path(__file__).resolve().parents[1]
ui=(r/'App/AliasReplacementWizard.swift').read_text(encoding='utf-8-sig')
model=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8-sig')
core=(r/'Sources/Core/AliasReplacement.swift').read_text(encoding='utf-8-sig')
assert '@State private var completedUnpack:AliasReplacementIdentity?' in ui
reload=ui.split('private func reload() async {',1)[1].split('private func handle(',1)[0]
assert reload.index('if let op=job')<reload.index('if let completed=completedUnpack')<reload.index('if let pin=initialUnpack')
assert 'resumeCompletedUnpack(completed)' in reload
handle=ui.split('private func handle(',1)[1]
assert handle.index('case .finished:')<handle.index('completedUnpack=i')<handle.index('await model.refresh(allowReplay:false)')
assert 'AliasUnpackCompletionPolicy.canContinue' in model
assert 'UNPACK_REPLACEMENT_PENDING' in core
assert 'AliasUnpackCompletionPolicy.isPending' in reload
assert 'AliasUnpackCompletionPolicy.isPending' in model
print('PASS: committed unpack survives foreground retry without reusing stale initial foil pin')
