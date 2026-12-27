import XCTest
@testable import FilamentCore
final class AliasV2PlacementAdapterTests:XCTestCase {
    private let ep=ServerEndpoint("https://filament.example.lan")!
    private let sid="11111111-2222-4333-8444-555555555555",stable="HC-0011223344556677",external="HC-8899AABBCCDDEEFF",packID="RP-00112233445566778899AABBCCDDEEFF"
    private let token=String(repeating:"a",count:64)
    private func decode<T:Decodable>(_ t:T.Type,_ raw:[String:Any])throws->T{try JSONDecoder().decode(t,from:JSONSerialization.data(withJSONObject:raw))}
    private func cap(_ enabled:Bool=true)throws->AliasReplacementCapability {try decode(AliasReplacementCapability.self,["schema":"hc-alias-central-v2","protocol_version":2,"server_id":sid,"enabled":enabled,"fixture_only":false,"supported_actions":["plan","stage","proof","commit","activate","slot","bambu","confirm_release","refill"]])}
    private var qr:String{ep.carrierURL(external)!.absoluteString}
    private func lookup(_ status:String="CURRENT",generation:Int=2)throws->AliasReplacementLabel{try decode(AliasReplacementLabel.self,["schema":"hc-label-replacement-core-v1","server_id":sid,"enabled":true,"fixture_only":false,"status":status,"label_id":external,"stable_carrier_id":stable,"generation":generation,"fill_id":42,"epoch":1,"active":true,"attachment_status":"PERMANENT"])}
    private func projection(assigned:Bool=false,verified:Bool=true,empty:Bool=false,readyPack:Bool=false,manualSlot:String?=nil,wrongAlias:Bool=false,gate:Int?=0,slotVerified:Bool=true)throws->AliasV2PlacementProjection {
        let rev=assigned ? 8:7
        var row:[String:Any]=["id":42,"hl_id":"HL-000042","archived":false,"rfid_protected":false,"native_bambu_tagged":false,"possibly_device_location":false,"native_filament_id":8,"remaining_weight":empty ? 0:820,"package_form":"complete","carrier_id":stable,"carrier_active":true,"carrier_assign_blocked":false,"native_db_projection_status":assigned && verified ? "VERIFIED":"OFF"]
        var slot:[String:Any]=["printer_id":1,"slot":"T0","status":"UNKNOWN","protected":false]
        if assigned{row["local_manual_slot"]="T0";if let gate=gate{row["native_db_confirmed_gate"]=gate};slot["spool_id"]=42;slot["status"]="LOCAL_CONFIRMED";slot["native_db_projection_status"]=slotVerified ? "VERIFIED":"OFF"}
        if let m=manualSlot{row["manual_bambu_slot"]=m}
        var carrier:[String:Any]=["carrier_id":stable,"stable_carrier_id":stable,"label_id":external,"label_generation":2,"alias_status":"CURRENT","epoch":1,"current_fill_id":42,"active":true,"attachment_status":"PERMANENT","history":[["fill_id":42,"epoch":1]],"label":["kind":"carrier","id":external,"url":qr,"nfc_url":qr]]
        if wrongAlias{carrier["label_id"]=stable}
        var rows=[row],packs=[[String:Any]]()
        if readyPack{
            carrier["release"]=["operation_id":"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee","fill_id":42,"epoch":1,"confirmed_at":"2026-01-01T00:00:00Z"]
            rows.append(["id":43,"hl_id":"HL-000043","archived":false,"rfid_protected":false,"native_bambu_tagged":false,"possibly_device_location":false,"native_filament_id":8,"remaining_weight":1000,"package_form":"refill","carrier_assign_blocked":true,"native_db_projection_status":"OFF"])
            packs.append(["pack_id":packID,"fill_id":43,"state":"ready","label":["kind":"pack","id":packID,"url":ep.packURL(packID)!.absoluteString]])
        }
        let writer:[String:Any]=["status":"ACTIVE_DB_BOUNDARY","native_write":"ACTIVE_SQLITE_CAS","reason":"VERIFIED_EXCLUSIVE_SQLITE_TRIGGER_BOUNDARY","pending_assign":assigned && !verified ? [42]:[],"pending_release":[],"observed_revision":rev,"legacy_native_sync_field":"OFF_LEGACY_TRANSPORT_ONLY"]
        return try decode(AliasV2PlacementProjection.self,["schema":"hc-alias-central-v2","server_id":sid,"enabled":true,"fixture_only":false,"revision":rev,"snapshot_token":token,"carrier_snapshot_token":token,"fixture":false,"authority":"MANUAL_UI_ONLY","carrier_authority":"MANUAL_PILOT_ONLY","native_sync":"OFF","usage_sync":"OFF","errors":[],"carrier_errors":[],"rows":rows,"slots":[slot],"carriers":[carrier],"packs":packs,"native_writer":writer])
    }
    private func pin(_ p:AliasV2PlacementProjection)throws->AliasV2PlacementPin {try XCTUnwrap(AliasV2PlacementPin.make(projection:p,lookup:try lookup(),capability:try cap(),endpoint:ep,expectedServerID:sid,verifiedQR:qr,fresh:true))}
    func testExistingManualPlacementIsReadOnlyAndRequiresExactFreshCrossProjection() throws {
        let p=try projection(manualSlot:"A1"),capability=try cap()
        let heads:[[String:Any]]=[
            ["slot":"A1","status":"MANUALLY_CONFIRMED","reason":"manual","spool_id":42],
            ["slot":"A2","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":101,"historical_original_spool_id":101,"observed_original_spool_id":101],
            ["slot":"A3","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":102,"historical_original_spool_id":102,"observed_original_spool_id":102],
            ["slot":"A4","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":103,"historical_original_spool_id":103,"observed_original_spool_id":103],
            ["slot":"EXT","status":"READY_MANUAL","reason":"manual"]]
        func state(_ revision:Int=7,_ slots:[[String:Any]]?=nil)throws->BambuManualState {
            try decode(BambuManualState.self,["schema":"manual-bambu-placement-v2","revision":revision,"snapshot_token":token,"fixture":false,"native_sync":"OFF","usage_sync":"OFF","manual_only":true,"writes_enabled":true,"writable_slots":["A1","A2","A3","A4","EXT"],"slots":slots ?? heads])
        }
        func existing(_ projection:AliasV2PlacementProjection,_ b:BambuManualState,fresh:Bool=true,pending:Bool=false,expected:AliasReplacementIdentity?=nil)->AliasKnownPlacement? {
            AliasKnownPlacementPolicy.current(projection:projection,capability:capability,bambu:b,endpoint:ep,serverID:sid,fillID:42,expected:expected,fresh:fresh,pending:pending)
        }
        let marker=try decode(AliasReplacementIdentity.self,["serverID":sid,"stableCarrierID":stable,"oldLabelID":stable,"newLabelID":external,"fillID":42,"epoch":1,"generation":1,"mode":"UNPACK_REPLACE"])
        let b=try state()
        XCTAssertEqual(existing(p,b,expected:marker)?.slot,"A1")
        XCTAssertNil(existing(p,b,fresh:false));XCTAssertNil(existing(p,b,pending:true))
        XCTAssertNil(existing(p,try state(8)))
        XCTAssertNil(existing(try projection(manualSlot:"EXT"),b))
        XCTAssertNil(existing(try projection(assigned:true,manualSlot:"A1"),b))
        XCTAssertNil(existing(try projection(manualSlot:"A1",wrongAlias:true),b))
        var wrong=heads;wrong[0]["spool_id"]=43;XCTAssertNil(existing(p,try state(7,wrong)))
        wrong=heads;wrong[0]["status"]="CONFLICT_HOLD";XCTAssertNil(existing(p,try state(7,wrong)))
        wrong=heads;wrong[0]["status"]="MANUAL_CONFIRM_REQUIRED";wrong[0].removeValue(forKey:"spool_id");XCTAssertNil(existing(p,try state(7,wrong)))
    }
    func testExistingWonderMakerPlacementRequiresExactVerifiedNativeGateAndNoCompetingOwner() throws {
        let capability=try cap()
        let heads:[[String:Any]]=[
            ["slot":"A1","status":"MANUAL_CONFIRM_REQUIRED","reason":"manual"],
            ["slot":"A2","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":101,"historical_original_spool_id":101,"observed_original_spool_id":101],
            ["slot":"A3","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":102,"historical_original_spool_id":102,"observed_original_spool_id":102],
            ["slot":"A4","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":103,"historical_original_spool_id":103,"observed_original_spool_id":103],
            ["slot":"EXT","status":"READY_MANUAL","reason":"manual"]]
        func state(_ revision:Int=8,_ slots:[[String:Any]]?=nil)throws->BambuManualState {
            try decode(BambuManualState.self,["schema":"manual-bambu-placement-v2","revision":revision,"snapshot_token":token,"fixture":false,"native_sync":"OFF","usage_sync":"OFF","manual_only":true,"writes_enabled":true,"writable_slots":["A1","A2","A3","A4","EXT"],"slots":slots ?? heads])
        }
        let marker=try decode(AliasReplacementIdentity.self,["serverID":sid,"stableCarrierID":stable,"oldLabelID":stable,"newLabelID":external,"fillID":42,"epoch":1,"generation":1,"mode":"UNPACK_REPLACE"])
        func existing(_ p:AliasV2PlacementProjection,_ b:BambuManualState,fresh:Bool=true,pending:Bool=false)->AliasKnownPlacement? {
            AliasKnownPlacementPolicy.current(projection:p,capability:capability,bambu:b,endpoint:ep,serverID:sid,fillID:42,expected:marker,fresh:fresh,pending:pending)
        }
        let b=try state(),p=try projection(assigned:true)
        let known=try XCTUnwrap(existing(p,b))
        XCTAssertEqual(known.kind,.wonderMaker);XCTAssertEqual(known.slot,"T0");XCTAssertEqual(known.display,"WonderMaker - Kopf 1")
        XCTAssertNil(existing(p,b,fresh:false));XCTAssertNil(existing(p,b,pending:true))
        XCTAssertNil(existing(p,try state(7)))
        XCTAssertNil(existing(try projection(assigned:true,verified:false),b))
        XCTAssertNil(existing(try projection(assigned:true,gate:1),b))
        XCTAssertNil(existing(try projection(assigned:true,gate:nil),b))
        XCTAssertNil(existing(try projection(assigned:true,slotVerified:false),b))
        XCTAssertNil(existing(try projection(assigned:true,manualSlot:"A1"),b))
        XCTAssertNil(existing(try projection(assigned:true,wrongAlias:true),b))
        var competing=heads;competing[0]["status"]="MANUALLY_CONFIRMED";competing[0]["spool_id"]=42
        XCTAssertNil(existing(p,try state(8,competing)))
        // Existing exact operation receipt readback accepts the same verified WonderMaker ownership.
        let unassigned=try projection(),binding=try pin(unassigned)
        let op=try XCTUnwrap(AliasV2PlacementOperation.makeSlot(pin:binding,projection:unassigned,capability:capability,endpoint:ep,slot:"T0",action:.assign,fresh:true,confirmed:true))
        let raw:[String:Any]=["status":"CENTRAL_SAVED","spool_id":42,"slot":"T0","action":"assign","revision":8,"fixture":false,"native_sync":"OFF","usage_sync":"OFF","production_native_changed":false]
        let current:[String:Any]=["status":"CURRENT","label_id":external,"stable_carrier_id":stable,"fill_id":42,"epoch":1,"generation":2,"active":true,"attachment_status":"PERMANENT"]
        let envelope:[String:Any]=["schema":"hc-alias-central-v2","operation_id":op.id,"server_id":sid,"enabled":true,"receipt":raw,"current":current,"current_match":true]
        let receipt=try decode(AliasV2PlacementReceiptEnvelope.self,envelope)
        XCTAssertTrue(receipt.confirmsCurrent(op,projection:p,endpoint:ep,capability:capability,fresh:true))
        XCTAssertFalse(receipt.confirmsCurrent(op,projection:try projection(assigned:true,verified:false),endpoint:ep,capability:capability,fresh:true))
    }
    func testReceiptMarkerAndHardwareSessionFences()throws {
        let marker=AliasKnownPlacement(kind:.bambu,origin:ep.origin.absoluteString,serverID:sid,stableCarrierID:stable,revision:7,slot:"A1",fillID:42,labelID:external,generation:2,epoch:1)
        XCTAssertNotEqual(marker,AliasKnownPlacement(kind:.bambu,origin:ep.origin.absoluteString,serverID:sid,stableCarrierID:stable,revision:8,slot:"A1",fillID:42,labelID:external,generation:2,epoch:1))
        XCTAssertNotEqual(marker,AliasKnownPlacement(kind:.bambu,origin:ep.origin.absoluteString,serverID:sid,stableCarrierID:stable,revision:7,slot:"EXT",fillID:42,labelID:external,generation:2,epoch:1))
        XCTAssertNotEqual(marker,AliasKnownPlacement(kind:.bambu,origin:ep.origin.absoluteString,serverID:UUID().uuidString,stableCarrierID:stable,revision:7,slot:"A1",fillID:42,labelID:external,generation:2,epoch:1))
        let id=UUID(),prior=UUID()
        XCTAssertTrue(AliasPlacementNFCPolicy.accepts(expected:id,observed:id,reading:true,background:false,sameServer:true))
        XCTAssertFalse(AliasPlacementNFCPolicy.accepts(expected:id,observed:prior,reading:true,background:false,sameServer:true))
        XCTAssertFalse(AliasPlacementNFCPolicy.accepts(expected:nil,observed:id,reading:true,background:false,sameServer:true))
        XCTAssertFalse(AliasPlacementNFCPolicy.accepts(expected:id,observed:id,reading:false,background:false,sameServer:true))
        XCTAssertFalse(AliasPlacementNFCPolicy.accepts(expected:id,observed:id,reading:true,background:true,sameServer:true))
        XCTAssertFalse(AliasPlacementNFCPolicy.accepts(expected:id,observed:id,reading:true,background:false,sameServer:false))
    }
    func testScanAdmissionSharesExactCanonicalURIAndSeparateHoldReasons()throws {
        let p=try projection(),capability=try cap(),label=try lookup()
        func scan(_ value:String,_ info:AliasReplacementLabel?=nil,_ projectionValue:AliasV2PlacementProjection?=nil,fresh:Bool=true,fill:Int=42)->AliasPlacementScanResult {
            AliasPlacementScanResult.evaluate(projection:projectionValue ?? p,lookup:info ?? label,capability:capability,endpoint:ep,expectedServerID:sid,expectedFill:fill,verifiedPhysicalURI:value,fresh:fresh)
        }
        XCTAssertEqual(scan(qr),.ready(try pin(p))) // camera and single NDEF URI use identical admission
        XCTAssertEqual(scan(stable),.wrongPhysicalCode)
        XCTAssertEqual(scan(qr,try lookup("RETIRED")),.notCurrent)
        XCTAssertEqual(scan(qr,fill:43),.notCurrent)
        XCTAssertEqual(scan(qr,fresh:false),.serverUnavailable)
        XCTAssertEqual(scan(qr,nil,try projection(wrongAlias:true)),.projectionHold)
    }
    func testExactSlotWireAndDurableReceipt()throws {
        let p=try projection(),binding=try pin(p),capability=try cap()
        XCTAssertNil(AliasV2PlacementPin.make(projection:p,lookup:try lookup("RETIRED"),capability:capability,endpoint:ep,expectedServerID:sid,verifiedQR:qr,fresh:true))
        XCTAssertNil(AliasV2PlacementPin.make(projection:p,lookup:try lookup(generation:1),capability:capability,endpoint:ep,expectedServerID:sid,verifiedQR:qr,fresh:true))
        XCTAssertNil(AliasV2PlacementPin.make(projection:p,lookup:try lookup(),capability:capability,endpoint:ep,expectedServerID:sid,verifiedQR:stable,fresh:true))
        let op=try XCTUnwrap(AliasV2PlacementOperation.makeSlot(pin:binding,projection:p,capability:capability,endpoint:ep,slot:"T0",action:.assign,fresh:true,confirmed:true))
        let req=try op.postRequest(endpoint:ep,capability:capability,verifiedServerID:sid,matchedReceipt:false)
        XCTAssertEqual(req.url?.path,"/slots/carriers/api/v2/alias/slot");XCTAssertEqual(req.value(forHTTPHeaderField:"X-Carrier-Alias-Pilot"),"1")
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(req.httpBody)) as? [String:Any])
        XCTAssertEqual(Set(body.keys),Set(["operation_id","revision","snapshot_token","spool_ref","printer_id","slot","action","physically_confirmed","server_id","expected_stable_carrier_id","expected_alias_generation","expected_fill_id","expected_carrier_epoch"]))
        XCTAssertEqual(body["spool_ref"] as? String,qr);XCTAssertEqual(body["expected_stable_carrier_id"] as? String,stable)
        XCTAssertEqual(body["expected_alias_generation"] as? Int,2);XCTAssertEqual(body["expected_fill_id"] as? Int,42);XCTAssertEqual(body["expected_carrier_epoch"] as? Int,1)
        var pending=AliasV2PlacementPending(operation:op)
        let raw:[String:Any]=["status":"CENTRAL_SAVED","spool_id":42,"slot":"T0","action":"assign","revision":8,"fixture":false,"native_sync":"OFF","usage_sync":"OFF","production_native_changed":false]
        XCTAssertTrue(pending.record(try decode(AliasV2PlacementReceipt.self,raw),endpoint:ep));XCTAssertThrowsError(try op.postRequest(endpoint:ep,capability:capability,verifiedServerID:sid,matchedReceipt:pending.matchedReceipt))
        XCTAssertThrowsError(try op.postRequest(endpoint:ep,capability:cap(false),verifiedServerID:sid,matchedReceipt:false))
        let data=try JSONEncoder().encode(pending);XCTAssertEqual(try JSONDecoder().decode(AliasV2PlacementPending.self,from:data),pending)
        XCTAssertEqual(try op.receiptRequest(endpoint:ep,verifiedServerID:sid).httpMethod,"GET")
        let current:[String:Any]=["status":"CURRENT","label_id":external,"stable_carrier_id":stable,"fill_id":42,"epoch":1,"generation":2,"active":true,"attachment_status":"PERMANENT"]
        var envelope:[String:Any]=["schema":"hc-alias-central-v2","operation_id":op.id,"server_id":sid,"enabled":true,"receipt":raw,"current":current,"current_match":true]
        let receipt=try decode(AliasV2PlacementReceiptEnvelope.self,envelope)
        XCTAssertTrue(receipt.confirmsCurrent(op,projection:try projection(assigned:true),endpoint:ep,capability:capability,fresh:true))
        XCTAssertFalse(receipt.confirmsCurrent(op,projection:try projection(assigned:true,verified:false),endpoint:ep,capability:capability,fresh:true))
        envelope["current_match"]=false;let historic=try decode(AliasV2PlacementReceiptEnvelope.self,envelope)
        XCTAssertTrue(historic.provesReceipt(op,endpoint:ep));XCTAssertFalse(historic.confirmsCurrent(op,projection:try projection(assigned:true),endpoint:ep,capability:capability,fresh:true))
    }
    func testBambuAndRefillWireWithoutLegacyFallback()throws {
        let p=try projection(),binding=try pin(p),capability=try cap()
        let heads:[[String:Any]]=[["slot":"A1","status":"MANUAL_CONFIRM_REQUIRED","reason":"manual"],["slot":"A2","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":101,"historical_original_spool_id":101,"observed_original_spool_id":101],["slot":"A3","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":102,"historical_original_spool_id":102,"observed_original_spool_id":102],["slot":"A4","status":"PROTECTED_ORIGINAL","reason":"original","spool_id":103,"historical_original_spool_id":103,"observed_original_spool_id":103],["slot":"EXT","status":"READY_MANUAL","reason":"manual"]]
        let b=try decode(BambuManualState.self,["schema":"manual-bambu-placement-v2","revision":7,"snapshot_token":token,"fixture":false,"native_sync":"OFF","usage_sync":"OFF","manual_only":true,"writes_enabled":true,"writable_slots":["A1","A2","A3","A4","EXT"],"slots":heads])
        XCTAssertNil(AliasV2PlacementOperation.makeBambu(pin:binding,projection:p,bambuState:b,capability:capability,endpoint:ep,slot:"A2",action:.assign,fresh:true,confirmed:true,slotClearConfirmed:true,historicalConfirmed:true))
        let ext=try XCTUnwrap(AliasV2PlacementOperation.makeBambu(pin:binding,projection:p,bambuState:b,capability:capability,endpoint:ep,slot:"EXT",action:.assign,fresh:true,confirmed:true,slotClearConfirmed:false))
        let req=try ext.postRequest(endpoint:ep,capability:capability,verifiedServerID:sid,matchedReceipt:false);XCTAssertEqual(req.url?.path,"/slots/carriers/api/v2/alias/bambu")
        let bb=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(req.httpBody)) as? [String:Any]);XCTAssertNil(bb["api_version"]);XCTAssertEqual(bb["spool_ref"] as? String,qr)
        let empty=try projection(empty:true),emptyPin=try pin(empty);XCTAssertNil(AliasV2PlacementOperation.makeRefill(pin:emptyPin,projection:empty,capability:capability,endpoint:ep,carrierQR:qr,fresh:true,confirmed:true,confirmedReusable:false))
        let release=try XCTUnwrap(AliasV2PlacementOperation.makeRefill(pin:emptyPin,projection:empty,capability:capability,endpoint:ep,carrierQR:qr,fresh:true,confirmed:true,confirmedReusable:true))
        XCTAssertEqual(try release.postRequest(endpoint:ep,capability:capability,verifiedServerID:sid,matchedReceipt:false).url?.path,"/slots/carriers/api/v2/alias/confirm_release")
        let ready=try projection(empty:true,readyPack:true),readyPin=try pin(ready)
        let refill=try XCTUnwrap(AliasV2PlacementOperation.makeRefill(pin:readyPin,projection:ready,capability:capability,endpoint:ep,carrierQR:qr,packID:packID,packQR:ep.packURL(packID)!.absoluteString,fresh:true,confirmed:true,confirmedReusable:true))
        let fillReq=try refill.postRequest(endpoint:ep,capability:capability,verifiedServerID:sid,matchedReceipt:false)
        XCTAssertEqual(fillReq.url?.path,"/slots/carriers/api/v2/alias/refill")
        let fb=try XCTUnwrap(JSONSerialization.jsonObject(with:XCTUnwrap(fillReq.httpBody)) as? [String:Any]);XCTAssertEqual(fb["carrier_ref"] as? String,qr);XCTAssertEqual(fb["expected_old_fill"] as? Int,42);XCTAssertEqual(fb["expected_new_fill"] as? Int,43);XCTAssertEqual(fb["pack_ref"] as? String,packID)
    }
}
