from pathlib import Path
root=Path(__file__).resolve().parents[1]
app=(root/"App/FilamentlagerApp.swift").read_text(encoding="utf-8-sig")
obs=(root/"App/MobileEditor.swift").read_text(encoding="utf-8-sig")
core=(root/"Sources/Core/FilamentCore.swift").read_text(encoding="utf-8-sig")
def segment(a,b): return app.split(a,1)[1].split(b,1)[0]
auto=segment("func autoRefreshIfNeeded()", "func retryGuidedLocation")
refresh=segment("func refresh(allowReplay:Bool=false)", "func accept(")
replay=segment("private func replayEdits", "var onlineProductEdits")
root_observers=segment("private var basicObservedView", "private var dialogView")
checks={
"epoch policy":"public struct InventoryReadLifecycle" in core and "NSURLErrorCancelled" in core,
"unknown network is explicit":"var reachable:Bool?=nil" in obs,
"automatic read-only":"await refresh(allowReplay:false)" in auto and "await refresh()" not in auto and "queuedEdits.contains" not in auto,
"initial read-only":"await model.autoRefreshIfNeeded()" in root_observers and "await model.refresh()" not in root_observers,
"network observer optional":"if connected == true" in root_observers and "if connected == false" in root_observers,
"refresh ticket":"let readID=UUID()" in refresh and "finishRead(g:g,id:readID)" in refresh,
"read context after awaits":refresh.count("readCurrent(g:g,host:host,epoch:epoch,id:readID)") >= 6,
"quiet cancellation":"InventoryReadLifecycle.isCancellation(error)" in refresh and "markStale()" in refresh,
"actual outage retained":"WorkflowFailure.classify(error).explanation" in refresh and "Letzter gespeicherter Bestand" in refresh and "restoreVisibleCache()" in refresh,
"explicit replay guarded":"if allowReplay" not in refresh and "await replayEdits" not in refresh and "onlyID:String" in replay and "lifecycle.accepts(epoch,cancelled:Task.isCancelled)" in refresh,
"replay before/after request exact epoch":replay.count("lifecycle.accepts(epoch,cancelled:Task.isCancelled)") >= 3 and "markAttempt" in replay and "acceptReceipt" in replay,
"no optimistic sync inactive":"lastSync=coreStarted" in refresh and "lastSync=(foreground" not in refresh,
"auxiliary read guards":app.count("guard auxReadCurrent(g:g,epoch:epoch)")>=10 and "catalogReadID==id,!InventoryReadLifecycle.isCancellation(error)" in app,
"no new POST endpoint":"httpMethod = \"POST\"" not in refresh and "httpMethod = \"POST\"" not in auto,
}
for name, ok in checks.items():
    print(("PASS " if ok else "FAIL ")+name)
if not all(checks.values()): raise SystemExit(1)
print(f"LIFECYCLE_STATIC_PASS {len(checks)}/{len(checks)}")

