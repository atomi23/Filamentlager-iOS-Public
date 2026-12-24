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
