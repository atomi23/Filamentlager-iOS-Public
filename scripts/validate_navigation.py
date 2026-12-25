"""Source contracts; native SwiftUI layout and Swift XCTest run on macOS."""
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
APP=(ROOT/"App/FilamentlagerApp.swift").read_text(encoding="utf-8")
CORE=(ROOT/"Sources/Core/PresentationPolicy.swift").read_text(encoding="utf-8")
def section(a,b):
    return APP.split("private var "+a+":",1)[1].split("private var "+b+":",1)[0]
class NavigationTests(unittest.TestCase):
    def test_inventory(self):
        inv=section("inventoryTab","statusView")
        for token in ("ForEach(filteredStock)","ForEach(stockGroups)",".searchable", "inventorySort", "inventoryGrouping"):
            self.assertIn(token,inv)
        for token in ("inventorySummary","pendingDataSection","pendingOnlineSection"):
            self.assertNotIn(token,inv)
            self.assertIn(token,section("statusView","inventorySummary"))
        self.assertIn("review.confirmedIDs.contains(spool.id)",APP)
        self.assertIn("InventoryPresentation.sorted(eligible,choice:inventorySort)",APP)
    def test_scan(self):
        scan=section("scanTab","advancedCaptureView")
        for token in ("nfc.read()","camera=true","result(scan)","pairingErrorView"):
            self.assertIn(token,scan)
        for token in ("scannerSection","enrollmentSection","photoSection","batchLabels"):
            self.assertNotIn(token,scan)
        self.assertIn("configOnly: cameraConfigOnly",APP)
        self.assertIn("cameraConfigOnly = true",APP)
        self.assertIn("guard !cameraConfigOnly",APP)
    def test_labels_and_printers(self):
        labels=section("labelsTab","threeDPrinterView")
        self.assertIn("batchLabels=true",labels)
        for token in ("printerSection","manualBambuPrinterSection","carrierSection","refillSection"):
            self.assertNotIn(token,labels)
            self.assertIn(token,section("threeDPrinterView","printerSection"))
        self.assertIn("NavigationLink{threeDPrinterView}",APP)
    def test_status(self):
        self.assertIn("selectedTab=3;menuStatusActive=true",APP)
        self.assertIn("Button{showBadgeInfo=true}",APP)
        self.assertIn(".navigationDestination(isPresented:$menuStatusActive){statusView}",APP)
        self.assertIn("if !model.offlineError.isEmpty",APP)
        self.assertIn("if !model.freshPhysical{return",APP)
        self.assertIn("if onlinePendingCount>0 || !model.queuedEdits.isEmpty",APP)
    def test_sort_policy(self):
        for token in ("a.id<b.id","localizedStandardCompare","remainingWeight","Unbekannt","enum InventoryPresentation"):
            self.assertIn(token,CORE)
if __name__=="__main__":unittest.main()
