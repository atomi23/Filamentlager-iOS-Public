import XCTest
@testable import FilamentCore

final class SpoolMaterialTests:XCTestCase {
    let sid="11111111-2222-4333-8444-555555555555"
    let pID="aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    let secondID="aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeef"
    let vendorIdentity=String(repeating:"a",count:64)
    let rowHash=String(repeating:"c",count:64)

    private func profile(_ id:String,material:String?=nil,name:String="Standard")->[String:Any] {
        var p:[String:Any]=["profile_id":id,"vendor_id":1,"vendor_identity":vendorIdentity,"name":name,"body_hex":"A69B85","body_style":"opaque","spokes":4]
        if let material=material {p["body_material"]=material}
        return p
    }
    private func fixture(support:Bool=true,firstMaterial:String?=nil,secondMaterial:String?=nil)throws->SpoolDesignState {
        let v:[String:Any]=["vendor_id":1,"vendor_identity":vendorIdentity,"name":"Example"]
        let d:[String:Any]=["vendor_id":1,"vendor_identity":vendorIdentity,"profile_id":pID]
        let o:[String:Any]=["target_kind":"spool","carrier_id":NSNull(),"spool_id":42,"row_identity":rowHash,"profile_id":secondID]
        var cap:[String:Any]=["max_profiles":64,"max_profiles_per_vendor":16,"max_overrides":128,"max_name_chars":48,"body_styles":["opaque","translucent","clear"],"spokes":[3,4,5,6],"body_hex_format":"RRGGBB"]
        if support {cap["body_materials"]=["unknown","plastic","cardboard"]}
        let doc:[String:Any]=["schema":"mobile-spool-appearance-v1","server_id":sid,"revision":7,"vendors":[v],"profiles":[profile(pID,material:firstMaterial),profile(secondID,material:secondMaterial,name:"Other")],"defaults":[d],"overrides":[o],"capability":cap]
        return try JSONDecoder().decode(SpoolDesignState.self,from:JSONSerialization.data(withJSONObject:doc))
    }
    func testLegacyMaterialStaysUnknownAndDoesNotInventWireField() throws {
        let s=try fixture(support:false)
        XCTAssertTrue(s.valid);XCTAssertFalse(s.capability.supportsBodyMaterial)
        let p=try XCTUnwrap(s.defaultProfile(vendorID:1))
        XCTAssertNil(p.bodyMaterial);XCTAssertEqual(p.materialDisplay,"Unbekannt")
        let bytes=try JSONEncoder().encode(p)
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        XCTAssertNil(json["body_material"])
    }
    func testDefaultAndPerSpoolMaterialRemainIndependentFromOpacity() throws {
        let s=try fixture(firstMaterial:"cardboard",secondMaterial:"plastic")
        XCTAssertTrue(s.valid);XCTAssertTrue(s.capability.supportsBodyMaterial)
        let normal=try XCTUnwrap(s.resolve(vendorID:1,carrierID:nil,spoolID:43,rowIdentity:rowHash))
        let special=try XCTUnwrap(s.resolve(vendorID:1,carrierID:nil,spoolID:42,rowIdentity:rowHash))
        XCTAssertEqual(normal.bodyMaterial,.cardboard);XCTAssertEqual(special.bodyMaterial,.plastic)
        XCTAssertEqual(normal.bodyStyle,special.bodyStyle)
        XCTAssertEqual(normal.materialDisplay,"Pappe");XCTAssertEqual(special.materialDisplay,"Kunststoff")
        XCTAssertEqual(s.resolve(vendorID:1,carrierID:nil,spoolID:42,rowIdentity:String(repeating:"d",count:64))?.bodyMaterial,.cardboard)
    }
    func testMaterialRequestRequiresAdvertisedCapability() throws {
        let s=try fixture(firstMaterial:"cardboard")
        let p=try XCTUnwrap(s.defaultProfile(vendorID:1))
        let old=try fixture(support:false)
        XCTAssertNil(SpoolDesignOperation.make(state:old,action:.upsertProfile,profile:p))
        let op=try XCTUnwrap(SpoolDesignOperation.make(state:s,action:.upsertProfile,profile:p))
        let obj=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(op)) as? [String:Any])
        XCTAssertEqual((obj["profile"] as? [String:Any])?["body_material"] as? String,"cardboard")
        XCTAssertFalse(try fixture(support:false,firstMaterial:"cardboard").valid)
    }
    func testLegacyQueuedUpsertMatchesPreservedMaterialButExplicitMaterialNeedsExactReadback() throws {
        let old=try fixture(support:false)
        let oldP=try XCTUnwrap(old.defaultProfile(vendorID:1))
        let oldOp=try XCTUnwrap(SpoolDesignOperation.make(state:old,action:.upsertProfile,profile:oldP))
        let current=try fixture(firstMaterial:"cardboard")
        XCTAssertTrue(current.matches(oldOp))
        let explicit=SpoolDesignProfile(profileID:oldP.profileID,vendorID:oldP.vendorID,vendorIdentity:oldP.vendorIdentity,name:oldP.name,bodyHex:oldP.bodyHex,bodyStyle:oldP.bodyStyle,spokes:oldP.spokes,bodyMaterial:.unknown)
        let newOp=try XCTUnwrap(SpoolDesignOperation.make(state:current,action:.upsertProfile,profile:explicit))
        XCTAssertFalse(current.matches(newOp))
        XCTAssertTrue(try fixture(firstMaterial:"unknown").matches(newOp))
    }
    func testDisposalAndUnknownMaterialAreNotConfused() {
        for invalid in ["disposable","reusable","oneway","metal"]{
            XCTAssertThrowsError(try fixture(firstMaterial:invalid))
        }
    }
}
