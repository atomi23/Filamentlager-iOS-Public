from pathlib import Path
import plistlib, re, json
ROOT=Path(__file__).resolve().parents[1]
def check(ok, msg):
    if not ok: raise AssertionError(msg)
for f in ("Sources/Core/FilamentCore.swift","App/FilamentlagerApp.swift","App/NFCController.swift","App/CodeScanner.swift","App/LabelOCR.swift","App/Info.plist","App/Filamentlager.entitlements","Filamentlager.xcodeproj/project.pbxproj",".github/workflows/build-unsigned-ipa.yml"):
    check((ROOT/f).is_file(), "missing "+f)
p=plistlib.loads((ROOT/"App/Info.plist").read_bytes()); check(all(p.get(k) for k in ("NSCameraUsageDescription","NSLocalNetworkUsageDescription","NFCReaderUsageDescription")), "privacy declarations")
check("NSAppTransportSecurity" not in p, "ATS bypass")
e=plistlib.loads((ROOT/"App/Filamentlager.entitlements").read_bytes()); check(e["com.apple.developer.nfc.readersession.formats"]==["TAG"], "modern NFC entitlement")
f=(ROOT/".github/workflows/build-unsigned-ipa.yml").read_text(); check("workflow_dispatch:" in f and "push:" not in f and "pull_request:" not in f, "manual only")
check("retention-days: 1" in f and f.count("actions/upload-artifact@")==1 and "CODE_SIGNING_ALLOWED=NO" in f and "swift test" in f, "workflow requirements")
source="\n".join(x.read_text(encoding="utf-8-sig") for x in (ROOT/"Sources").rglob("*.swift"))
check('httpMethod = "GET"' in source and "PATCH" not in source and source.count('httpMethod = "POST"') == 1, "one central save API")
check('endpoint.url("/slots/api/save")' in source and 'forHTTPHeaderField:"Origin"' in source and 'productionNativeChanged==false' in source, "central only contract")
ui=(ROOT/"App/FilamentlagerApp.swift").read_text(encoding="utf-8-sig")
check("pendingCentralSlots" in ui and "await submitPending(job)" in ui and "operation.readback" in ui, "persistent retry/readback")
check("X-Carrier-Pilot" not in source and "/slots/carriers/api/save" not in source, "no native carrier writes")
check("didReceive challenge" not in source, "TLS validation")
print("STATIC_VALIDATION_PASS")

check("public struct ServerPairing" in source and 'Set(obj.keys)==Set(["type","version","origin","name"])' in source, "exact pairing schema")
check("anyKeys.numberOfMatches" in source and "ServerEndpoint(origin)" in source, "strict key count and HTTPS validation")
check("Server speichern und verbinden" in ui and "ServerPairing.parse(value)" in ui and "model.importPairing(profile)" in ui, "explicit QR setup confirmation")
check("pendingByOrigin[host]=value" in ui and "serverNames[profile.origin]" in ui, "per-host profile with persistent operations")
print("PAIRING_STATIC_PASS")
