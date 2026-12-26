import XCTest
@testable import FilamentCore

final class PresentationPolicyTests:XCTestCase {
    func testRowsUseTallestMeasuredChildWithoutGlobalPadding() throws {
        let m=DashboardLayoutMetrics(width:352,singleColumn:false,spacing:8,measuredHeights:[88,120,88,102,88,88])
        XCTAssertEqual(m.columns,2);XCTAssertEqual(m.columnWidth,172)
        XCTAssertEqual(m.rowHeights,[120,102,88]);XCTAssertEqual(m.height,326)
        let first=try XCTUnwrap(m.frame(at:0));let second=try XCTUnwrap(m.frame(at:1));let third=try XCTUnwrap(m.frame(at:2));let fourth=try XCTUnwrap(m.frame(at:3))
        XCTAssertEqual(first.y,second.y);XCTAssertEqual(first.height,second.height);XCTAssertEqual(second.x,180)
        XCTAssertEqual(third.y,128);XCTAssertEqual(third.height,fourth.height);XCTAssertEqual(third.height,102)
        XCTAssertNil(m.frame(at:-1));XCTAssertNil(m.frame(at:6))
    }
    func testAccessibilityAndNarrowWidthAreSingleColumn() throws {
        let large=DashboardLayoutMetrics(width:352,singleColumn:true,spacing:8,measuredHeights:[160,220])
        XCTAssertEqual(large.columns,1);XCTAssertEqual(large.rowHeights,[160,220]);XCTAssertEqual(large.height,388)
        XCTAssertEqual(try XCTUnwrap(large.frame(at:1)).y,168)
        let narrow=DashboardLayoutMetrics(width:260,singleColumn:false,spacing:8,measuredHeights:[88,120])
        XCTAssertEqual(narrow.columns,1);XCTAssertEqual(narrow.columnWidth,260);XCTAssertEqual(narrow.height,216)
        let wide=DashboardLayoutMetrics(width:280,singleColumn:false,spacing:8,measuredHeights:[500])
        XCTAssertEqual(wide.columns,2);XCTAssertEqual(wide.columnWidth,136);XCTAssertEqual(wide.height,500)
        let empty=DashboardLayoutMetrics(width:320,singleColumn:false,spacing:8,measuredHeights:[])
        XCTAssertEqual(empty.height,0);XCTAssertNil(empty.frame(at:0))
    }
    func testBodyPresetsAreExplicitImmutablePerVendorDefaultsNeutral() {
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"SUNLU",encoded:""),.automatic)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:nil,encoded:"{\"sunlu\":\"blue\"}"),.automatic)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"unknown",encoded:"{\"unknown\":\"invalid\"}"),.automatic)
        let one=SpoolBodyAppearance.updating(.blue,for:" SUNLU ",encoded:"invalid")
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"sunlu",encoded:one),.blue)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"Bambu Lab",encoded:one),.automatic)
        let two=SpoolBodyAppearance.updating(.white,for:"Bambu Lab",encoded:one)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"bambu   lab",encoded:two),.white)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"SUNLU",encoded:two),.blue)
        let reset=SpoolBodyAppearance.updating(.automatic,for:"BAMBU LAB",encoded:two)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"Bambu Lab",encoded:reset),.automatic)
        XCTAssertEqual(SpoolBodyAppearance.preset(for:"sunlu",encoded:reset),.blue)
        XCTAssertEqual(SpoolBodyAppearance.updating(.black,for:"   ",encoded:two),two)
        XCTAssertEqual(SpoolBodyAppearance.vendorChoices(["  SUNLU ","sunlu","Bambu Lab","", "BAMBU LAB"]),["Bambu Lab","SUNLU"])
    }
    func testLegacyTintOnlyExplicit() {
        XCTAssertFalse(SpoolBodyAppearance.isFilamentTinted(SpoolBodyAppearance.realisticMode));XCTAssertFalse(SpoolBodyAppearance.isFilamentTinted("future"))
        XCTAssertTrue(SpoolBodyAppearance.isFilamentTinted(SpoolBodyAppearance.filamentTintedMode))
    }
}

final class InventoryPresentationTests:XCTestCase {
    func testSortAndGroupsPreservePhysicalIdentity() throws {
        let rows=try JSONDecoder().decode([Spool].self,from:Data("""
        [{"id":8,"remaining_weight":10,"filament":{"name":"Zebra","material":"PETG","vendor":{"name":"Alpha"}}},
         {"id":5,"remaining_weight":300,"filament":{"name":"Amber","material":"PLA","vendor":{"name":"Bravo"}}},
         {"id":2,"remaining_weight":300,"filament":{"name":"Amber","material":"PLA","vendor":{"name":"Bravo"}}},
         {"id":9,"filament":{"name":"Unknown"}}]
        """.utf8))
        XCTAssertEqual(InventoryPresentation.sorted(rows,choice:"name").map(\.id),[2,5,9,8])
        XCTAssertEqual(InventoryPresentation.sorted(rows,choice:"remaining").map(\.id),[2,5,8,9])
        XCTAssertEqual(Set(InventoryPresentation.sorted(rows,choice:"manufacturer").map(\.id)),Set([2,5,8,9]))
        XCTAssertEqual(InventoryPresentation.group(rows[0],choice:"material"),"PETG")
        XCTAssertEqual(InventoryPresentation.group(rows[0],choice:"manufacturer"),"Alpha")
        XCTAssertEqual(InventoryPresentation.group(rows[3],choice:"material"),"Unbekannt")
    }
}
