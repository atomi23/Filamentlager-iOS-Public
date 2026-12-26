from pathlib import Path
import unittest
root=Path(__file__).resolve().parents[1]
def read(path):return (root/path).read_text(encoding="utf-8")
class AliasBoundaryTests(unittest.TestCase):
    def test_exact_capability(self):
        text=read("Sources/Core/AliasReplacement.swift")
        for token in ('schema=="hc-alias-central-v2"','enabled','!fixtureOnly','serverID==expectedServerID','protocolVersion==2','case .hold','oldLabelID != newLabelID'):
            self.assertIn(token,text)
    def test_staged_receipts_and_readback(self):
        text=read("Sources/Core/AliasReplacement.swift")
        for token in ('"RETIRED"','"CURRENT"','"REPLACEMENT_PENDING"','"STAGED"','"PROVED"','"COMMITTED"','generation+1','currentMatch','stockChanged==false','ownershipChanged==false','nativeTagChanged==false'):
            self.assertIn(token,text)
    def test_durable_exact_production_transport(self):
        client=read("Sources/Core/FilamentCore.swift")
        model=read("App/FilamentlagerApp.swift")
        wire=read("Sources/Core/AliasReplacement.swift")
        self.assertIn("X-Carrier-Alias-Pilot",wire)
        self.assertNotIn("X-Carrier-Alias-Fixture",wire)
        self.assertIn("cap.permits(expectedServerID:serverID)",client)
        section=model.split("func startAliasOperation",1)[1].split("func retryAliasOperation",1)[0]
        self.assertLess(section.index("persistAlias(job)"),section.index("submitAliasOperation(job)"))
        self.assertIn("aliasReadOnlyRecovery(job)",model)
        self.assertIn("job.body",client)
        self.assertIn("aliasOperations",read("Sources/Core/OfflineStore.swift"))
    def test_physical_proof_revocation(self):
        ui=read("App/AliasReplacementWizard.swift")
        for token in ("waitingRead=false;nfcProof=nil","waitingWrite=false;qr=nil;nfcProof=nil;purpose=p","waitingWrite=false;nfcProof=nil;waitingRead=true","onChange(of:physicalSame)","onChange(of:removedOld)","phase == .background","phase == .active,needsForegroundReload","AliasWire.proof","AliasWire.commit","AliasWire.activate","nfc.replaceOwnURI"):
            self.assertIn(token,ui)
        self.assertIn("if needNFC",ui)
        self.assertIn("AliasReplacementAvailabilityPage",read("App/NativeStockDetail.swift"))
        self.assertIn("AliasReplacementAvailabilityPage",read("App/NativeAssignmentWizard.swift"))
    def test_v2_placement_pending_and_current_only(self):
        adapter=read("Sources/Core/AliasV2Placement.swift")
        app=read("App/FilamentlagerApp.swift")
        self.assertIn("!matchedReceipt",adapter)
        self.assertIn("currentMatch",adapter)
        self.assertIn("persistAliasPlacement(job)",app)
        self.assertIn("if !job.matchedReceipt,allowPost",app)
        ui=read("App/AliasPlacementPage.swift")
        for token in ("aliasPlacementPin","makeSlot","makeBambu","makeRefill","aliasPlacementJob"):
            self.assertIn(token,ui)
    def test_receipt_history_and_pending_old_path_guard(self):
        app=read("App/FilamentlagerApp.swift")
        wire=read("Sources/Core/AliasReplacement.swift")
        self.assertIn("AliasHistoricalReceiptPolicy.proves(job,readback:result)",app)
        self.assertIn("!aliasReceiptMatched(job)",app)
        self.assertIn("!legacyAliasBlocked(spoolID)",app)
        self.assertIn("!aliasPendingForRole($0.operation.spoolID)",app)
        self.assertIn("Set(object.keys)==common.union(expected)",wire)
        self.assertIn("proofRequest",read("App/AliasPlacementPage.swift"))
        self.assertIn("cap:AliasReplacementCapability",read("Sources/Core/FilamentCore.swift"))
if __name__=="__main__":unittest.main()
