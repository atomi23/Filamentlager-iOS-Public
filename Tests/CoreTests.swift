import XCTest
@testable import FilamentCore

final class CoreTests: XCTestCase {
    let endpoint = ServerEndpoint("https://filament.example.lan")!
    func testURLTrust() throws {
        XCTAssertNil(ServerEndpoint("http://filament.example.lan"))
        XCTAssertNil(ServerEndpoint("https://user:pass@filament.example.lan"))
        XCTAssertNil(ServerEndpoint("https://filament.example.lan/path"))
        XCTAssertEqual(endpoint.classify("https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789"), .carrier("HC-ABCDEF0123456789"))
        XCTAssertEqual(endpoint.classify("HC-ABCDEF0123456789"), .carrier("HC-ABCDEF0123456789"))
        XCTAssertEqual(endpoint.classify("HL-000003"), .spool(3))
        XCTAssertEqual(endpoint.classify("1510102A"), .product("1510102A"))
        XCTAssertEqual(endpoint.classify("https://evil.example/slots/carriers/show/HC-ABCDEF0123456789"), .unrecognized)
        XCTAssertEqual(endpoint.classify("https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789?foo=1"), .unrecognized)
        XCTAssertEqual(endpoint.classify("RP-0123456789ABCDEF0123456789ABCDEF"), .pack("RP-0123456789ABCDEF0123456789ABCDEF"))
        XCTAssertNil(endpoint.carrierURL("RP-0123456789ABCDEF0123456789ABCDEF"))
    }
    func testLabelFactsOnly() throws {
        let facts = LabelFacts.parse("PLA Sunny Orange Ø1.75mm\n00560622E2\n1kg\nPrint Temp:200-210°C 50-100mm/s\nPrint Temp:210-240°C 100-200mm/s\nBed temp:50-60°C")
        XCTAssertEqual(facts.material, "PLA"); XCTAssertEqual(facts.name, "Sunny Orange")
        XCTAssertEqual(facts.diameter, 1.75); XCTAssertEqual(facts.netGrams, 1000)
        XCTAssertEqual(facts.articleCode, "00560622E2"); XCTAssertEqual(facts.nozzleMin, 200); XCTAssertEqual(facts.nozzleMax, 210)
        XCTAssertEqual(facts.bedMin, 50); XCTAssertEqual(facts.bedMax, 60)
        XCTAssertEqual(facts.catalogKey, "pla|sunny orange|1.75|1000")
        XCTAssertNil(LabelFacts.parse("Black\nSome photo").material)
        XCTAssertNil(LabelFacts.parse("PLA PETG\n1.75mm").material)
        XCTAssertNil(LabelFacts.parse("PLA White\nS/N:0903302032Z").articleCode)
    }
    func testDecodeCurrentDataShape() throws {
        let stock = #"[{"id":3,"filament":{"id":4,"name":"Support for PLA","vendor":{"name":"Bambu Lab"},"material":"PLA","article_number":"ABC"},"remaining_weight":250,"location":"Regal","archived":false}]"#
        XCTAssertEqual(try JSONDecoder().decode([Spool].self, from: Data(stock.utf8)).first?.hl, "HL-000003")
        let slots = #"{"revision":0,"slots":[{"printer_id":1,"slot":"T0","status":"UNASSIGNED_UNKNOWN","spool_id":null,"protected":false}],"native_sync":"OFF","usage_sync":"OFF","errors":[]}"#
        XCTAssertEqual(try JSONDecoder().decode(SlotState.self, from: Data(slots.utf8)).slots.first?.slot, "T0")
        let carriers = #"{"carriers":[{"carrier_id":"HC-ABCDEF0123456789","epoch":1,"active":true,"current_fill_id":3,"label":{"url":"https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789","nfc_url":"https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789"}}],"packs":[],"carrier_errors":[],"errors":[]}"#
        let c = try JSONDecoder().decode(CarrierState.self, from: Data(carriers.utf8))
        XCTAssertEqual(c.carriers.first?.currentFillID, 3)
    }
}
extension CoreTests {
    func testNativeCentralSaveContract() throws {
        let json = #"{"revision":7,"snapshot_token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","authority":"MANUAL_UI_ONLY","fixture":false,"slots":[{"printer_id":1,"slot":"T0","status":"UNASSIGNED_UNKNOWN","spool_id":null,"protected":false},{"printer_id":2,"slot":"A1","status":"RFID_MANAGED_PROTECTED","spool_id":3,"protected":true}],"rows":[{"id":4,"hl_id":"HL-000004","archived":false,"rfid_protected":false,"possibly_device_location":false,"native_printer_id":null,"package_form":"complete"}],"native_sync":"OFF","usage_sync":"OFF","errors":[]}"#
        let state=try JSONDecoder().decode(SlotState.self,from:Data(json.utf8))
        let operation=try XCTUnwrap(SlotOperation.make(state:state,reference:"HL-000004",spoolID:4,slot:"T0",action:.assign))
        let request=try operation.request(endpoint:endpoint)
        XCTAssertEqual(request.httpMethod,"POST")
        XCTAssertEqual(request.url?.absoluteString,"https://filament.example.lan/slots/api/save")
        XCTAssertEqual(request.value(forHTTPHeaderField:"Origin"),endpoint.origin.absoluteString)
        let actual=try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
        XCTAssertEqual(Set(actual.keys),Set(["operation_id","snapshot_token","revision","spool_ref","printer_id","slot","action","physically_confirmed"]))
        XCTAssertEqual(actual["spool_ref"] as? String,"HL-000004")
        XCTAssertNil(SlotOperation.make(state:state,reference:"HL-000004",spoolID:4,slot:"A1",action:.assign))
        XCTAssertNil(SlotOperation.make(state:state,reference:"HL-000003",spoolID:3,slot:"T0",action:.assign))
        XCTAssertNil(SlotOperation.make(state:state,reference:"HL-000004",spoolID:4,slot:"T0",action:.release))
        XCTAssertNil(SlotOperation.make(state:state,reference:"https://other.example/HL-000004",spoolID:4,slot:"T0",action:.assign))
        let receipt = try JSONDecoder().decode(SlotReceipt.self,from: Data(#"{"status":"CENTRAL_SAVED","spool_id":4,"slot":"T0","action":"assign","revision":8,"native_sync":"OFF","usage_sync":"OFF","fixture":false,"production_native_changed":false}"#.utf8))
        XCTAssertTrue(receipt.matches(operation,expectedSpool:4))
        XCTAssertFalse(receipt.matches(operation,expectedSpool:3))
    }
}

extension CoreTests {
    func testServerPairingQR() throws {
        let config=try XCTUnwrap(ServerPairing.parse(#"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","name":"Lager Süd"}"#))
        XCTAssertEqual(config.origin,"https://filament.example.lan")
        XCTAssertEqual(config.name,"Lager Süd")
        XCTAssertEqual(ServerPairing.parse(#"{"name":"Lager","origin":"https://FILAMENT.EXAMPLE.LAN:443/","version":1,"type":"filamentlager-server"}"#)?.origin,"https://filament.example.lan")
        for payload in [
            #"{"type":"filamentlager-server","version":2,"origin":"https://filament.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":true,"origin":"https://filament.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"http://filament.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://user@filament.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan/path","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan?password=123","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan#section","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","name":"Lager","token":"secret"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","origin":"https://other.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","name":"\u202ELager"}"#,
            #"{"type":"filamentlager-server","version":1.0,"origin":"https://filament.example.lan","name":"Lager"}"#,
            #"{"type":"other","version":1,"origin":"https://filament.example.lan","name":"Lager"}"#,
            #"{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","name":""}"#,
            "https://filament.example.lan"
        ] { XCTAssertNil(ServerPairing.parse(payload), "Reject invalid QR: \(payload)") }
    }
}

extension CoreTests {
    func testBlankNDEFPolicy() {
        for evidence in [NDEFReadEvidence.standardEmpty,.verifiedZeroLength] {
            XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:evidence,writeRequested:true),.writeBlank)
            XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:evidence,writeRequested:false),.emptyWritable)
            XCTAssertEqual(NDEFPolicy.decide(access:.readOnly,evidence:evidence,writeRequested:false),.emptyReadOnly)
            XCTAssertEqual(NDEFPolicy.decide(access:.readOnly,evidence:evidence,writeRequested:true),.refuse)
            XCTAssertEqual(NDEFPolicy.decide(access:.unsupported,evidence:evidence,writeRequested:true),.refuse)
        }
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.unreadable,writeRequested:true),.refuse)
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.unreadable,writeRequested:false),.refuse)
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.otherContent,writeRequested:true),.refuse)
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.otherContent,writeRequested:false),.readContent)
        XCTAssertEqual(NDEFPolicy.decide(access:.readOnly,evidence:.matchingURI,writeRequested:true),.alreadyCorrect)
    }
    func testNativeWriterDisplayCompatibility() throws {
        func state(_ writer:String)->SlotState {
            let base=#"{"revision":7,"slots":[],"rows":[],"native_sync":"OFF","usage_sync":"OFF","fixture":false,"authority":"MANUAL_UI_ONLY","snapshot_token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","errors":[]"#
            return try! JSONDecoder().decode(SlotState.self,from:Data((base+writer+"}").utf8))
        }
        let legacy=state("")
        XCTAssertEqual(legacy.writerDisplay,.off);XCTAssertTrue(legacy.canSave)
        let active=state(#","native_writer":{"status":"ACTIVE_DB_BOUNDARY","native_write":"ACTIVE_SQLITE_CAS","reason":"VERIFIED_EXCLUSIVE_SQLITE_TRIGGER_BOUNDARY","pending_release":[],"pending_assign":[],"observed_revision":7,"legacy_native_sync_field":"OFF_LEGACY_TRANSPORT_ONLY"}"#)
        XCTAssertEqual(active.writerDisplay,.active);XCTAssertTrue(active.canSave)
        let pending=state(#","native_writer":{"status":"ACTIVE_DB_BOUNDARY","native_write":"ACTIVE_SQLITE_CAS","reason":"VERIFIED_EXCLUSIVE_SQLITE_TRIGGER_BOUNDARY","pending_release":[],"pending_assign":[3],"observed_revision":7,"legacy_native_sync_field":"OFF_LEGACY_TRANSPORT_ONLY"}"#)
        XCTAssertEqual(pending.writerDisplay,.pending(assign:1,release:0))
        let hold=state(#","native_writer":{"status":"HOLD","native_write":"HOLD","reason":"UNKNOWN","pending_release":[],"pending_assign":[]}"#)
        XCTAssertEqual(hold.writerDisplay,.hold)
        let invalid=state(#","native_writer":{"status":"ACTIVE_DB_BOUNDARY","native_write":"ACTIVE_SQLITE_CAS","reason":"GUESS","pending_release":[],"pending_assign":[],"observed_revision":7,"legacy_native_sync_field":"OFF_LEGACY_TRANSPORT_ONLY"}"#)
        XCTAssertEqual(invalid.writerDisplay,.unknown)
    }
}

extension CoreTests {
    func testRealFilamentColorHex() throws {
        let cyan=try XCTUnwrap(FilamentColor.parse("#00aBff"))
        XCTAssertEqual(cyan.red,0);XCTAssertEqual(cyan.green,171);XCTAssertEqual(cyan.blue,255);XCTAssertEqual(cyan.alpha,255)
        XCTAssertEqual(cyan.hex,"00ABFF")
        let rgba=try XCTUnwrap(FilamentColor.parse("FFEEDD80"))
        XCTAssertEqual(rgba.red,255);XCTAssertEqual(rgba.green,238);XCTAssertEqual(rgba.blue,221);XCTAssertEqual(rgba.alpha,128)
        for invalid in ["","red","123","ABCDEF0","ABCDEF000","#12345","FFFFFFG"," FFFFFF","FFFFFF ","FF00GG","##FFFFFF","FF0000,00FF00"] {
            XCTAssertNil(FilamentColor.parse(invalid))
        }
        XCTAssertEqual(FilamentColor.read(single:nil,multi:nil),[])
        XCTAssertEqual(FilamentColor.read(single:"FF0000",multi:"00FF00,0000FF80").map(\.hex),["00FF00","0000FF80"])
        XCTAssertTrue(FilamentColor.read(single:"FF0000",multi:"00FF00,invalid").isEmpty)
        XCTAssertTrue(FilamentColor.read(single:"FF0000",multi:"").isEmpty)
        XCTAssertTrue(FilamentColor.read(single:"FF0000",multi:"00FF00,").isEmpty)
        let actual=try JSONDecoder().decode(Filament.self,from:Data(#"{"name":"Generic sample","color_hex":"112233","multi_color_hexes":"AABBCC,FFEEDD"}"#.utf8))
        XCTAssertEqual(actual.colors.map(\.hex),["AABBCC","FFEEDD"])
        let malformed=try JSONDecoder().decode(Filament.self,from:Data(#"{"name":"Generic sample","color_hex":"112233","multi_color_hexes":["AABBCC"]}"#.utf8))
        XCTAssertTrue(malformed.colors.isEmpty)
        let single=try JSONDecoder().decode(Filament.self,from:Data(#"{"color_hex":"FFFFFF","multi_color_hexes":null}"#.utf8))
        XCTAssertEqual(single.colors.map(\.hex),["FFFFFF"])
    }
}

extension CoreTests {
    private func mobileBaseline(server:String="11111111-2222-4333-8444-555555555555",editable:Bool=true)throws->MobileInventory {
        let json = #"{"schema":"mobile-inventory-edit-v1","server_id":"SERVER","rows":[{"spool_id":3,"row_identity":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","editable":EDITABLE,"reason":null,"fields":{"location":"Regal A","comment":null,"lot_nr":"L01"},"allowed_fields":["location","comment","lot_nr"],"revision":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}]}"#
        return try JSONDecoder().decode(MobileInventory.self,from:Data(json.replacingOccurrences(of:"SERVER",with:server).replacingOccurrences(of:"EDITABLE",with:editable ? "true":"false").utf8))
    }
    private func offlineSnapshot(server:String)throws->CachedInventory {
        let slot=try JSONDecoder().decode(SlotState.self,from:Data(#"{"revision":7,"slots":[],"rows":[],"native_sync":"OFF","usage_sync":"OFF","fixture":false,"authority":"MANUAL_UI_ONLY","snapshot_token":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","errors":[]}"#.utf8))
        let carrier=try JSONDecoder().decode(CarrierState.self,from:Data(#"{"carriers":[],"packs":[],"errors":[]}"#.utf8))
        let stock=try JSONDecoder().decode([Spool].self,from:Data(#"[{"id":3,"archived":false}]"#.utf8))
        return CachedInventory(stock:stock,slots:slot,carriers:carrier,fetchedAt:Date(),serverID:server)
    }
    func testPersistentOfflineQueueCAS() throws {
        let origin="https://filament.example.lan"
        let base=try mobileBaseline()
        var data=OfflineData()
        data.baselines[origin]=CachedMobileBaseline(inventory:base,fetchedAt:Date())
        data.snapshots[origin]=try offlineSnapshot(server:base.serverID)
        let row=try XCTUnwrap(base.rows.first)
        let desired=MobileFields(location:"Regal B / Fach 2",comment:"Test\nNotiz",lotNumber:"L01")
        XCTAssertTrue(data.enqueue(origin:origin,row:row,proposed:desired))
        XCTAssertFalse(data.enqueue(origin:origin,row:row,proposed:desired),"No duplicate operation for same spool")
        let job=try XCTUnwrap(data.edits.first)
        XCTAssertEqual(job.operation.changes.count,2)
        XCTAssertEqual(job.operation.changes["location"]?.expected,"Regal A")
        XCTAssertNil(job.operation.changes["comment"]?.expected)
        let body=try XCTUnwrap(job.operation.request(endpoint:ServerEndpoint(origin)!).httpBody)
        let object=try XCTUnwrap(try JSONSerialization.jsonObject(with:body) as? [String:Any])
        let changes=try XCTUnwrap(object["changes"] as? [String:Any])
        let comment=try XCTUnwrap(changes["comment"] as? [String:Any])
        XCTAssertTrue(comment["expected"] is NSNull)
        XCTAssertEqual(object["server_id"] as? String,base.serverID)
        XCTAssertEqual(data.replayable(origin:"https://another.example.lan",serverID:base.serverID).count,0)
        XCTAssertEqual(data.replayable(origin:origin,serverID:"00000000-0000-4000-8000-000000000000").count,0)
        XCTAssertTrue(data.markAttempt(id:job.id,origin:origin,serverID:base.serverID))
        XCTAssertFalse(data.discardUnsentOrConflict(id:job.id,origin:origin))
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let disk=OfflineDisk(file:dir.appendingPathComponent("queue.json"))
        defer{try? FileManager.default.removeItem(at:dir)}
        try disk.save(data)
        var restored=try disk.load()
        XCTAssertEqual(restored.edits.first?.operation,job.operation)
        XCTAssertEqual(restored.edits.first?.status,.uncertain)
        let receiptJSON = #"{"status":"APPLIED","operation_id":"OP","server_id":"SERVER","spool_id":3,"row_identity":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","revision":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","fields":{"location":"Regal B / Fach 2","comment":"Test\nNotiz","lot_nr":"L01"},"replayed":true}"#
        let receipt=try JSONDecoder().decode(MobileReceipt.self,from:Data(receiptJSON.replacingOccurrences(of:"OP",with:job.id).replacingOccurrences(of:"SERVER",with:base.serverID).utf8))
        XCTAssertTrue(restored.acceptReceipt(receipt,id:job.id,origin:origin))
        XCTAssertTrue(restored.edits.isEmpty)
        XCTAssertFalse(restored.acceptReceipt(receipt,id:job.id,origin:origin))
    }
    func testOfflineConflictsAndRestrictions() throws {
        let origin="https://filament.example.lan",other="https://other.example.lan"
        let base=try mobileBaseline(),row=try XCTUnwrap(base.rows.first)
        var data=OfflineData()
        data.baselines[origin]=CachedMobileBaseline(inventory:base,fetchedAt:Date())
        let desired=MobileFields(location:"Regal B",comment:nil,lotNumber:"L01")
        XCTAssertFalse(data.enqueue(origin:origin,row:row,proposed:desired),"No offline changes without a bound stock snapshot")
        data.snapshots[origin]=try offlineSnapshot(server:base.serverID)
        XCTAssertFalse(data.enqueue(origin:origin,row:row,proposed:MobileFields(location:"WonderMaker",comment:nil,lotNumber:"L01")))
        XCTAssertTrue(data.enqueue(origin:origin,row:row,proposed:desired))
        data.baselines[other]=data.baselines[origin]
        data.snapshots[other]=data.snapshots[origin]
        XCTAssertFalse(data.enqueue(origin:other,row:row,proposed:desired),"No duplicate through alternate hostname")
        let job=try XCTUnwrap(data.edits.first)
        data.holdChangedServer(origin:origin,serverID:"00000000-0000-4000-8000-000000000000")
        XCTAssertEqual(data.edits.first?.status,.conflict)
        XCTAssertEqual(data.replayable(origin:origin,serverID:base.serverID).count,0)
        XCTAssertTrue(data.discardUnsentOrConflict(id:job.id,origin:origin))
        XCTAssertTrue(data.enqueue(origin:origin,row:row,proposed:desired))
        let conflictJob=try XCTUnwrap(data.edits.first)
        let conflict=try JSONDecoder().decode(MobileReceipt.self,from:Data(#"{"status":"CONFLICT","operation_id":"OP","reason":"changed"}"#.replacingOccurrences(of:"OP",with:conflictJob.id).utf8))
        XCTAssertTrue(data.acceptReceipt(conflict,id:conflictJob.id,origin:origin))
        XCTAssertEqual(data.edits.first?.status,.conflict)
        XCTAssertTrue(data.replayable(origin:origin,serverID:base.serverID).isEmpty)
        let protected=try mobileBaseline(editable:false)
        XCTAssertNil(MobileEditOperation.make(serverID:protected.serverID,row:protected.rows[0],proposed:desired))
        XCTAssertTrue(MobileEditOperation.validValue("Zeile 1\nZeile 2",field:.comment))
        XCTAssertFalse(MobileEditOperation.validValue("Regal\nA",field:.location))
        XCTAssertFalse(MobileEditOperation.validValue(String(repeating:"x",count:65),field:.lotNumber))
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.otherContent,writeRequested:true),.refuse)
    }
}

extension CoreTests {
    func testFreshCarrierNFCPolicy()throws {
        let endpoint=ServerEndpoint("https://filament.example.lan")!
        let json=#"{"carrier_id":"HC-ABCDEF0123456789","epoch":1,"active":true,"current_fill_id":3,"label":{"url":"https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789","nfc_url":"https://filament.example.lan/slots/carriers/show/HC-ABCDEF0123456789"}}"#
        let carrier=try JSONDecoder().decode(Carrier.self,from:Data(json.utf8))
        XCTAssertNotNil(CarrierNFCPolicy.verifiedURL(endpoint:endpoint,carrier:carrier,fresh:true,busy:false))
        XCTAssertNil(CarrierNFCPolicy.verifiedURL(endpoint:endpoint,carrier:carrier,fresh:false,busy:false))
        XCTAssertNil(CarrierNFCPolicy.verifiedURL(endpoint:endpoint,carrier:carrier,fresh:true,busy:true))
        XCTAssertNil(CarrierNFCPolicy.verifiedURL(endpoint:ServerEndpoint("https://other.example.lan")!,carrier:carrier,fresh:true,busy:false))
        let inactive=try JSONDecoder().decode(Carrier.self,from:Data(json.replacingOccurrences(of:"true",with:"false").utf8))
        XCTAssertNil(CarrierNFCPolicy.verifiedURL(endpoint:endpoint,carrier:inactive,fresh:true,busy:false))
    }
}

extension CoreTests {
    func testSharedProductExplicitImpactAndCAS()throws {
        let json=#"{"schema":"mobile-inventory-edit-v1","server_id":"11111111-2222-4333-8444-555555555555","product_id":9,"row_identity":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","editable":true,"reason":null,"fields":{"name":"Sample","material":"PLA","comment":null,"settings_extruder_temp":200,"settings_bed_temp":null},"allowed_fields":["name","material","comment","settings_extruder_temp","settings_bed_temp"],"affected_count":2,"affected_spool_ids":[3,4],"revision":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}"#
        let row=try JSONDecoder().decode(ProductRow.self,from:Data(json.utf8))
        XCTAssertTrue(row.valid)
        var proposed=row.fields
        proposed["settings_extruder_temp"] = .integer(210)
        XCTAssertNil(ProductEditOperation.make(row:row,proposed:proposed,confirmed:false))
        let operation=try XCTUnwrap(ProductEditOperation.make(row:row,proposed:proposed,confirmed:true))
        XCTAssertEqual(operation.expectedAffectedCount,2)
        XCTAssertEqual(operation.changes["settings_extruder_temp"]?.expected,.integer(200))
        let request=try operation.request(endpoint:ServerEndpoint("https://filament.example.lan")!)
        XCTAssertEqual(request.url?.path,"/mobile/api/v1/product/edit")
        let obj=try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
        XCTAssertEqual(obj["expected_affected_count"] as? Int,2)
        XCTAssertEqual(obj["confirmed_shared_effect"] as? Bool,true)
        proposed["settings_extruder_temp"] = .integer(501)
        XCTAssertNil(ProductEditOperation.make(row:row,proposed:proposed,confirmed:true))
        proposed["settings_extruder_temp"] = .integer(210)
        proposed["color_hex"] = .text("FF0000")
        XCTAssertNil(ProductEditOperation.make(row:row,proposed:proposed,confirmed:true))
        let wrong=try JSONDecoder().decode(ProductRow.self,from:Data(json.replacingOccurrences(of:"\"affected_count\":2",with:"\"affected_count\":3").utf8))
        XCTAssertFalse(wrong.valid)
        var offline=OfflineData()
        offline.productEdits=[PendingProductEdit(origin:"https://filament.example.lan",operation:operation,status:.uncertain,message:nil)]
        let restored=try JSONDecoder().decode(OfflineData.self,from:JSONEncoder().encode(offline))
        XCTAssertEqual(restored.productEdits?.first?.operation,operation)
        XCTAssertTrue(restored.replayable(origin:"https://filament.example.lan",serverID:row.serverID).isEmpty)
    }
    private func pilotState(active:Bool?=nil,protected:Bool=false,local:Bool=false)throws->CarrierState{
        let token=String(repeating:"a",count:64)
        let id="HC-ABCDEF0123456789"
        let label=["kind":"carrier","id":id,"url":"https://filament.example.lan/slots/carriers/show/"+id,"nfc_url":"https://filament.example.lan/slots/carriers/show/"+id]
        var row:[String:Any]=["id":3,"hl_id":"HL-000003","archived":false,"rfid_protected":protected,"possibly_device_location":false,"native_printer_id":NSNull(),"local_manual_slot":local ? ("T0" as Any):(NSNull() as Any),"package_form":"complete","native_filament_id":9,"remaining_weight":250]
        var carriers:[[String:Any]]=[]
        if let active=active{carriers=[["carrier_id":id,"epoch":1,"active":active,"current_fill_id":3,"label":label]];row["carrier_id"]=id;row["carrier_active"]=active}
        let state:[String:Any]=["revision":1,"carrier_snapshot_token":token,"fixture":false,"carrier_authority":"MANUAL_PILOT_ONLY","native_sync":"OFF","usage_sync":"OFF","errors":[],"carrier_errors":[],"carriers":carriers,"packs":[],"rows":[row]]
        return try JSONDecoder().decode(CarrierState.self,from:JSONSerialization.data(withJSONObject:state))
    }
    func testCarrierIssueAndExactActivationProof()throws {
        let endpoint=ServerEndpoint("https://filament.example.lan")!
        let state=try pilotState()
        let row=try XCTUnwrap(state.rows?.first)
        XCTAssertNil(CarrierOperation.makeIssue(state:state,row:row,confirmed:false))
        let issue=try XCTUnwrap(CarrierOperation.makeIssue(state:state,row:row,confirmed:true))
        let request=try issue.request(endpoint:endpoint)
        XCTAssertEqual(request.url?.path,"/slots/carriers/api/issue_carrier")
        XCTAssertEqual(request.value(forHTTPHeaderField:"X-Carrier-Pilot"),"1")
        let issueBody=try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
        XCTAssertEqual(Set(issueBody.keys),Set(["operation_id","revision","snapshot_token","fill_ref","physical_new"]))
        XCTAssertEqual(issueBody["fill_ref"] as? String,"HL-000003")
        let protected=try pilotState(protected:true)
        XCTAssertFalse(protected.canIssue(protected.rows![0]))
        let assigned=try pilotState(local:true)
        XCTAssertFalse(assigned.canIssue(assigned.rows![0]))
        let inactive=try pilotState(active:false)
        let c=try XCTUnwrap(inactive.carriers.first)
        XCTAssertFalse(inactive.canIssue(row))
        let exact=try XCTUnwrap(inactive.pilotURL(endpoint:endpoint,carrier:c))
        XCTAssertNil(inactive.pilotURL(endpoint:ServerEndpoint("https://wrong.example.lan")!,carrier:c))
        XCTAssertNil(CarrierOperation.makeActivate(state:inactive,carrier:c,endpoint:endpoint,verified:nil,confirmed:true))
        XCTAssertNil(CarrierOperation.makeActivate(state:inactive,carrier:c,endpoint:endpoint,verified:exact,confirmed:false))
        let activate=try XCTUnwrap(CarrierOperation.makeActivate(state:inactive,carrier:c,endpoint:endpoint,verified:exact,confirmed:true))
        let activateBody=try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(activate.request(endpoint:endpoint).httpBody)) as? [String:Any])
        XCTAssertEqual(Set(activateBody.keys),Set(["operation_id","revision","snapshot_token","carrier_ref","expected_epoch","expected_fill","physical_label"]))
        let active=try pilotState(active:true)
        XCTAssertNil(active.pilotURL(endpoint:endpoint,carrier:active.carriers[0]))
        XCTAssertEqual(NDEFPolicy.decide(access:.readWrite,evidence:.otherContent,writeRequested:true),.refuse)
    }
}
