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
check('httpMethod = "GET"' in source and "PATCH" not in source and source.count('httpMethod = "POST"') == 4, "four explicitly scoped edit APIs")
check('endpoint.url("/slots/api/save")' in source and 'forHTTPHeaderField:"Origin"' in source and 'productionNativeChanged==false' in source, "central only contract")
ui=(ROOT/"App/FilamentlagerApp.swift").read_text(encoding="utf-8-sig")
check("pendingCentralSlots" in ui and "await submitPending(job)" in ui and "operation.readback" in ui, "persistent retry/readback")
check(source.count("X-Carrier-Pilot")==1 and "/slots/carriers/api/save" not in source and 'case issue="issue_carrier",activate' in source, "only explicit online carrier pilot actions")
check("didReceive challenge" not in source, "TLS validation")
print("STATIC_VALIDATION_PASS")

check("public struct ServerPairing" in source and 'Set(obj.keys)==Set(["type","version","origin","name"])' in source, "exact pairing schema")
check("anyKeys.numberOfMatches" in source and "ServerEndpoint(origin)" in source, "strict key count and HTTPS validation")
check("Server speichern und verbinden" in ui and "ServerPairing.parse(value)" in ui and "model.importPairing(profile)" in ui, "explicit QR setup confirmation")
check("pendingByOrigin[host]=value" in ui and "serverNames[profile.origin]" in ui, "per-host profile with persistent operations")
print("PAIRING_STATIC_PASS")

# Real Xcode app-icon asset, opaque RGB PNG; no Pillow dependency for CI validation.
import struct,hashlib
catalog=ROOT/"App/Assets.xcassets/AppIcon.appiconset"
icon_meta=json.loads((catalog/"Contents.json").read_text())
check(icon_meta["images"]==[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"app icon asset metadata")
png=(catalog/"AppIcon.png").read_bytes()
check(png[:8]==b"\x89PNG\r\n\x1a\n" and png[12:16]==b"IHDR","app icon PNG")
width,height,depth,color_type,_,_,_=struct.unpack(">IIBBBBB",png[16:29])
check((width,height,depth,color_type)==(1024,1024,8,2),"app icon RGB opaque 1024x1024")
pbx=(ROOT/"Filamentlager.xcodeproj/project.pbxproj").read_text()
asset_id=hashlib.sha256(b"App/Assets.xcassetsbuild").hexdigest()[:24].upper()
check("lastKnownFileType=folder.assetcatalog" in pbx and ("isa=PBXResourcesBuildPhase;buildActionMask=2147483647;files=("+asset_id) in pbx and pbx.count("ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon")==2,"Xcode resource and AppIcon config")
check(pbx.count("MARKETING_VERSION=0.1.3;CURRENT_PROJECT_VERSION=4")==2,"version 0.1.3 build 4")
print("ICON_AND_COLOR_STATIC_PASS")
check('endpoint.url("/mobile/api/v1/edit")' in source and 'get("/mobile/api/v1/state"' in source and 'options:.atomic' in source,"atomic mobile edit queue and restricted endpoint")
check("markAttempt(id:" in ui and "canWriteNFC" in ui and "freshPhysical" in ui,"persisted retry and online physical gates")
print("OFFLINE_MOBILE_STATIC_PASS")
check('endpoint.url("/mobile/api/v1/product/edit")' in source and 'expected_affected_count' in source and 'confirmed_shared_effect' in source,"shared product explicit impact CAS")
check('endpoint.url("/slots/carriers/api/"+action.rawValue)' in source and 'X-Carrier-Pilot' in source and 'verified:URL?' in source,"native carrier pilot exact routes and proof")
check("retryProduct" in ui and "retryCarrier" in ui and "onlineCarrierEdits" in ui,"manual durable online retries")
print("ONLINE_PRODUCT_CARRIER_STATIC_PASS")