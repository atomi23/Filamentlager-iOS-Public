from pathlib import Path
r=Path(__file__).resolve().parents[1]
c=(r/'Sources/Core/VisualColorOverlay.swift').read_text(encoding='utf-8')
a=(r/'App/FilamentlagerApp.swift').read_text(encoding='utf-8')
v=(r/'App/NativeStockDetail.swift').read_text(encoding='utf-8')
f=(r/'Sources/Core/FilamentCore.swift').read_text(encoding='utf-8')
assert 'enabled && !fixtureOnly' in c and 'nativeColorChanged==false' in c
assert 'expected_native_color_hex' in c and 'expected_visual_revision' in c and 'confirmed_visual_only' in c
assert 'orderedPaletteHexes.count' in c and 'USER_SELECTED_VISUAL_APPROXIMATION' in c
assert 'visualColorCapability' in f and 'saveVisualColorOverlay' in f
assert 'func loadVisualColor' in a and 'func visualColorProofCurrent' in a and 'func retryVisualColor' in a
assert 'visualColorEdits' in a and 'readback' in a and 'dataMutationBusy' in a
assert 'visualColorProofCurrent' in v and 'VisualColorOverlayEditor' in v
assert 'Ohne Etikett zur Bestandspr\u00fcfung' in (r/'App/NativeAssignmentWizard.swift').read_text(encoding='utf-8')
print('B31 visual-only capability/receipt/CAS source gate PASS')

assert 'Sources/Core/VisualColorOverlay.swift' in (r/'scripts/generate_project.py').read_text(encoding='utf-8')
assert 'Sources/Core/VisualColorOverlay.swift' in (r/'Filamentlager.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
submit=a.split('private func submitVisualColor',1)[1].split('var onlineLabelEvidence',1)[0]
assert submit.count('api.saveVisualColorOverlay(')==1
assert 'if let receipt=job.receipt' in submit and 'receipt.readback(state,operation:op)' in submit
assert 'store(.uncertain,receipt:receipt)' in submit and 'receipt.readback(after,operation:op)' in submit
assert 'let cap=try await api.visualColorCapability()' in submit and 'cap.permits(serverID:op.serverID)' in submit
assert 'visualColorEdits' in (r/'Sources/Core/OfflineStore.swift').read_text(encoding='utf-8')
print('B31 exact one POST and matched readback-only recovery source gate PASS')

# Merged mobile router requires exact Origin for these scoped GETs; leave old reads unchanged.
assert 'as:VisualColorCapability.self,requiresOrigin:true' in f
assert 'as:VisualColorSnapshot.self,requiresOrigin:true' in f
assert 'requiresOrigin:Bool=false' in f and 'if requiresOrigin {r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")}' in f
assert f.count('requiresOrigin:true')==3 and 'as:MobileEditReceiptCapability.self,requiresOrigin:true' in f
assert 'testB31VisualReadsSendExactScopedOriginAndRejectWrongOrigin' in (r/'Tests/CoreTests.swift').read_text(encoding='utf-8')
print('B31 exact scoped Origin, unchanged legacy GET transport PASS')
