import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func onlineHash(_ s:String)->Bool {s.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
private func onlineUUID(_ s:String)->Bool {UUID(uuidString:s) != nil}

public enum ProductField:String,CaseIterable {case name,material,comment,nozzle="settings_extruder_temp",bed="settings_bed_temp"}
public enum ProductValue:Codable,Equatable {
    case null,text(String),integer(Int)
    public init(from decoder:Decoder)throws {
        let c=try decoder.singleValueContainer()
        if c.decodeNil(){self = .null}
        else if let s=try? c.decode(String.self){self = .text(s)}
        else if let i=try? c.decode(Int.self){self = .integer(i)}
        else{throw APIError.invalidData}
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.singleValueContainer()
        switch self{case .null:try c.encodeNil();case .text(let s):try c.encode(s);case .integer(let i):try c.encode(i)}
    }
    public var display:String {switch self{case .null:return "";case .text(let s):return s;case .integer(let i):return String(i)}}
}
public struct ProductRow:Decodable,Equatable {
    public let schema:String
    public let serverID:String
    public let productID:Int
    public let rowIdentity:String
    public let editable:Bool
    public let reason:String?
    public let fields:[String:ProductValue]
    public let allowedFields:[String]
    public let affectedCount:Int
    public let affectedSpoolIDs:[Int]
    public let revision:String
    enum CodingKeys:String,CodingKey{case schema,editable,reason,fields,revision;case serverID="server_id",productID="product_id",rowIdentity="row_identity",allowedFields="allowed_fields",affectedCount="affected_count",affectedSpoolIDs="affected_spool_ids"}
    public var valid:Bool {
        schema=="mobile-inventory-edit-v1" && onlineUUID(serverID) && productID>0 && onlineHash(rowIdentity) && onlineHash(revision) &&
        affectedCount==affectedSpoolIDs.count && affectedCount>0 && affectedSpoolIDs.allSatisfy{$0>0} && Set(affectedSpoolIDs).count==affectedCount &&
        Set(fields.keys)==Set(ProductField.allCases.map(\.rawValue)) && allowedFields.allSatisfy{ProductField(rawValue:$0) != nil} && Set(allowedFields).count==allowedFields.count
    }
    public func allows(_ field:ProductField)->Bool {valid && editable && allowedFields.contains(field.rawValue)}
}
public struct ProductChange:Codable,Equatable {
    public let expected:ProductValue
    public let value:ProductValue
}
public struct ProductEditOperation:Codable,Equatable {
    public let operationID:String
    public let serverID:String
    public let productID:Int
    public let rowIdentity:String
    public let expectedAffectedCount:Int
    public let confirmedSharedEffect:Bool
    public let changes:[String:ProductChange]
    enum CodingKeys:String,CodingKey{case operationID="operation_id",serverID="server_id",productID="product_id",rowIdentity="row_identity",expectedAffectedCount="expected_affected_count",confirmedSharedEffect="confirmed_shared_effect";case changes}
    public static func make(row:ProductRow,proposed:[String:ProductValue],confirmed:Bool)->ProductEditOperation? {
        guard row.valid,row.editable,confirmed,Set(proposed.keys)==Set(row.fields.keys) else{return nil}
        var changes=[String:ProductChange]()
        for (key,value) in proposed {
            guard let field=ProductField(rawValue:key),let old=row.fields[key] else{return nil}
            if old==value{continue}
            guard row.allows(field),validValue(value,field:field) else{return nil}
            changes[key]=ProductChange(expected:old,value:value)
        }
        let op=ProductEditOperation(operationID:UUID().uuidString.lowercased(),serverID:row.serverID,productID:row.productID,rowIdentity:row.rowIdentity,expectedAffectedCount:row.affectedCount,confirmedSharedEffect:true,changes:changes)
        return op.valid ? op:nil
    }
    public static func validValue(_ value:ProductValue,field:ProductField)->Bool {
        switch (field,value) {
        case (.name,.text(let s)),(.material,.text(let s)):
            return !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.unicodeScalars.count<=64 && s.unicodeScalars.allSatisfy{!CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format}
        case (.comment,.text(let s)):return MobileEditOperation.validValue(s,field:.comment)
        case (.comment,.null),(.nozzle,.null),(.bed,.null):return true
        case (.nozzle,.integer(let n)):return (0...500).contains(n)
        case (.bed,.integer(let n)):return (0...200).contains(n)
        default:return false
        }
    }
    public var valid:Bool {
        onlineUUID(operationID) && operationID==operationID.lowercased() && onlineUUID(serverID) && productID>0 && onlineHash(rowIdentity) && expectedAffectedCount>0 && confirmedSharedEffect && !changes.isEmpty && changes.count<=5 &&
        changes.allSatisfy{key,change in guard let f=ProductField(rawValue:key) else{return false};return change.expected != change.value && Self.validValue(change.value,field:f)}
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var request=URLRequest(url:endpoint.url("/mobile/api/v1/product/edit"))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];request.httpBody=try encoder.encode(self)
        return request
    }
}
public struct ProductReceipt:Codable,Equatable {
    public let status:String
    public let operationID:String?
    public let serverID:String?
    public let productID:Int?
    public let rowIdentity:String?
    public let revision:String?
    public let fields:[String:ProductValue]?
    public let affectedCount:Int?
    public let replayed:Bool?
    public let reason:String?
    enum CodingKeys:String,CodingKey{case status,revision,fields,replayed,reason;case operationID="operation_id",serverID="server_id",productID="product_id",rowIdentity="row_identity",affectedCount="affected_count"}
    public func matches(_ op:ProductEditOperation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,productID==op.productID,rowIdentity==op.rowIdentity,affectedCount==op.expectedAffectedCount,let version=revision,onlineHash(version),let fields=fields,replayed != nil else{return false}
        return op.changes.allSatisfy{key,change in fields[key]==change.value}
    }
}
public struct PendingProductEdit:Codable,Identifiable,Equatable {
    public var matchedReceipt:ProductReceipt?=nil
    public var id:String{operation.operationID}
    public let origin:String
    public let operation:ProductEditOperation
    public var status:MobileQueueStatus
    public var message:String?
}
public enum CarrierAction:String,Codable {case issue="issue_carrier",activate,markPackaging="mark_packaging",activatePackaged="activate_packaged"}
public struct CarrierOperation:Codable,Equatable {
    public let action:CarrierAction
    public let operationID:String
    public let revision:Int
    public let snapshotToken:String
    public let fillID:Int
    public let fillRef:String?
    public let carrierRef:String?
    public let epoch:Int?
    public let qrReadback:String?
    public let nfcReadback:String?
    public let expectedPackagingOperationID:String?
    public static func makeIssue(state:CarrierState,row:SlotRow,confirmed:Bool)->CarrierOperation? {
        guard confirmed,state.canIssue(row) else{return nil}
        guard let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return CarrierOperation(action:.issue,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,fillID:row.id,fillRef:row.hlID,carrierRef:nil,epoch:nil,qrReadback:nil,nfcReadback:nil,expectedPackagingOperationID:nil)
    }
    public static func makeActivate(state:CarrierState,carrier:Carrier,endpoint:ServerEndpoint,verified:URL?,confirmed:Bool)->CarrierOperation? {
        guard confirmed,carrier.attachmentStatus != "PACKAGING_FOIL",carrier.packagingFoil==nil,state.poolActivationPermitted,let verified=verified,let expected=state.pilotURL(endpoint:endpoint,carrier:carrier),verified==expected,
              let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return CarrierOperation(action:.activate,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,fillID:carrier.currentFillID,fillRef:nil,carrierRef:carrier.id,epoch:carrier.epoch,qrReadback:nil,nfcReadback:nil,expectedPackagingOperationID:nil)
    }
    public static func makeMarkPackaging(state:CarrierState,carrier:Carrier,endpoint:ServerEndpoint,confirmed:Bool)->CarrierOperation? {
        guard confirmed,state.carrierAttachmentPolicy?.valid==true,state.carrierAttachmentPolicy?.canMarkPackaging==true,carrier.attachmentStatus=="PENDING",carrier.packagingFoil==nil,state.pilotURL(endpoint:endpoint,carrier:carrier) != nil,let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return CarrierOperation(action:.markPackaging,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,fillID:carrier.currentFillID,fillRef:nil,carrierRef:carrier.id,epoch:carrier.epoch,qrReadback:nil,nfcReadback:nil,expectedPackagingOperationID:nil)
    }
    public static func makeActivatePackaged(state:CarrierState,carrier:Carrier,endpoint:ServerEndpoint,qr:URL?,nfc:URL?,confirmed:Bool)->CarrierOperation? {
        guard confirmed,state.carrierAttachmentPolicy?.valid==true,state.carrierAttachmentPolicy?.canActivatePackaged==true,state.poolActivationPermitted,carrier.attachmentStatus=="PACKAGING_FOIL",carrier.packagingFoil?.matches(carrier)==true,let expected=state.pilotURL(endpoint:endpoint,carrier:carrier),qr==expected,nfc==nil || nfc==expected,let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return CarrierOperation(action:.activatePackaged,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,fillID:carrier.currentFillID,fillRef:nil,carrierRef:carrier.id,epoch:carrier.epoch,qrReadback:expected.absoluteString,nfcReadback:nfc?.absoluteString,expectedPackagingOperationID:carrier.packagingFoil?.operationID)
    }
    public var valid:Bool {
        guard onlineUUID(operationID),operationID==operationID.lowercased(),revision>=0,onlineHash(snapshotToken),fillID>0 else{return false}
        if action == .issue{return fillRef=="HL-"+String(repeating:"0",count:max(0,6-String(fillID).count))+String(fillID) && carrierRef==nil && epoch==nil && qrReadback==nil && nfcReadback==nil && expectedPackagingOperationID==nil}
        guard let ref=carrierRef,ServerEndpoint.validCarrier(ref),let epoch=epoch,epoch>0,fillRef==nil else{return false}
        if action == .activatePackaged{return qrReadback != nil && expectedPackagingOperationID.map(onlineUUID)==true && (nfcReadback==nil || nfcReadback==qrReadback)}
        return qrReadback==nil && nfcReadback==nil && expectedPackagingOperationID==nil
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var body:[String:Any]=["operation_id":operationID,"revision":revision,"snapshot_token":snapshotToken]
        switch action {
        case .issue:body["fill_ref"]=fillRef!;body["physical_new"]=true
        case .activate:body["carrier_ref"]=carrierRef!;body["expected_epoch"]=epoch!;body["expected_fill"]=fillID;body["physical_label"]=true
        case .markPackaging:body["carrier_ref"]=carrierRef!;body["expected_epoch"]=epoch!;body["expected_fill"]=fillID;body["physical_packaging"]=true
        case .activatePackaged:
            guard let ref=carrierRef,let url=endpoint.carrierURL(ref),qrReadback==url.absoluteString,nfcReadback==nil || nfcReadback==url.absoluteString else{throw APIError.invalidData}
            body["carrier_ref"]=ref;body["expected_epoch"]=epoch!;body["expected_fill"]=fillID;body["physical_label"]=true;body["physical_unpacked"]=true;body["qr_readback"]=qrReadback!;body["nfc_readback"]=nfcReadback.map{$0 as Any} ?? NSNull()
        }
        var request=URLRequest(url:endpoint.url("/slots/carriers/api/"+action.rawValue))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("1",forHTTPHeaderField:"X-Carrier-Pilot")
        request.httpBody=try JSONSerialization.data(withJSONObject:body,options:[.sortedKeys])
        return request
    }
}
public struct CarrierReceipt:Codable,Equatable {
    public let status:String
    public let reason:String?
    public let carrierID:String?
    public let epoch:Int?
    public let currentFillID:Int?
    public let active:Bool?
    public let revision:Int?
    public let label:CarrierLabel?
    public let nativeSync:String?
    public let usageSync:String?
    public let productionNativeChanged:Bool?
    public let weightChanged:Bool?
    public let rfidChanged:Bool?
    public let action:CarrierAction?
    public let fixture:Bool?
    public let attachmentStatus:String?
    public let packagingFoil:CarrierPackagingProof?
    enum CodingKeys:String,CodingKey{case status,reason,epoch,active,revision,label,action,fixture,attachmentStatus="attachment_status",packagingFoil="packaging_foil";case carrierID="carrier_id",currentFillID="current_fill_id",nativeSync="native_sync",usageSync="usage_sync",productionNativeChanged="production_native_changed",weightChanged="weight_changed",rfidChanged="rfid_changed"}
    public func matches(_ op:CarrierOperation,endpoint:ServerEndpoint)->Bool {
        guard status=="CARRIER_SAVED",action==op.action,fixture==false,currentFillID==op.fillID,(revision ?? -1)>op.revision,nativeSync=="OFF",usageSync=="OFF",
              productionNativeChanged==false,weightChanged==false,rfidChanged==false,
              let cid=carrierID,let u=endpoint.carrierURL(cid),label?.kind=="carrier",label?.labelID==cid,label?.url==u.absoluteString,label?.nfcURL==u.absoluteString else{return false}
        switch op.action {
        case .issue:return epoch==1 && active==false
        case .activate:return cid==op.carrierRef && epoch==op.epoch && active==true
        case .markPackaging:return cid==op.carrierRef && epoch==op.epoch && active==false && attachmentStatus=="PACKAGING_FOIL" && packagingFoil?.operationID==op.operationID && packagingFoil?.fillID==op.fillID && packagingFoil?.epoch==op.epoch && packagingFoil?.confirmedAt.isEmpty==false
        case .activatePackaged:return cid==op.carrierRef && epoch==op.epoch && active==true && attachmentStatus=="PERMANENT" && packagingFoil?.operationID==op.expectedPackagingOperationID && packagingFoil?.fillID==op.fillID && packagingFoil?.epoch==op.epoch && packagingFoil?.confirmedAt.isEmpty==false
        }
    }
    public func readback(_ state:CarrierState,endpoint:ServerEndpoint)->Bool {
        guard state.errors==[],state.carrierErrors==[],let cid=carrierID,let c=state.carriers.first(where:{$0.id==cid}),c.epoch==epoch,c.currentFillID==currentFillID,c.active==active,let u=endpoint.carrierURL(cid) else{return false}
        return c.label?.url==u.absoluteString && c.label?.nfcURL==u.absoluteString && (attachmentStatus==nil || c.attachmentStatus==attachmentStatus) && (packagingFoil==nil || c.packagingFoil==packagingFoil)
    }
}
public struct PendingCarrierEdit:Codable,Identifiable,Equatable {
    public var id:String{operation.operationID}
    public let origin:String
    public let serverID:String
    public let operation:CarrierOperation
    public var status:MobileQueueStatus
    public var message:String?
    public var matchedReceipt:CarrierReceipt?=nil
}
extension CarrierState {
    /// A legacy pending mark may be closed read-only only if the fresh canonical server proof
    /// itself names the exact original operation, physical fill, epoch and label.
    public func confirmsPackagingOperation(_ op:CarrierOperation,endpoint:ServerEndpoint)->Bool {
        guard op.valid,op.action == .markPackaging,canPilot,(revision ?? -1)>op.revision,
              let cid=op.carrierRef,let epoch=op.epoch,let u=endpoint.carrierURL(cid),
              carriers.filter({$0.id==cid}).count==1,let c=carriers.first(where:{$0.id==cid}),
              c.currentFillID==op.fillID,c.epoch==epoch,c.isPackagingFoil,!c.active,
              c.label?.kind=="carrier",c.label?.labelID==cid,c.label?.url==u.absoluteString,c.label?.nfcURL==u.absoluteString,
              let proof=c.packagingFoil,proof.operationID==op.operationID,proof.fillID==op.fillID,proof.epoch==epoch,!proof.confirmedAt.isEmpty else{return false}
        return pilotURL(endpoint:endpoint,carrier:c)==u
    }
    public var canPilot:Bool {
        guard fixture==false,carrierAuthority=="MANUAL_PILOT_ONLY",errors==[],carrierErrors==[],nativeSync=="OFF",usageSync=="OFF",let r=revision,r>=0,let t=carrierSnapshotToken,onlineHash(t) else{return false}
        if let writer=nativeWriter {
            let display=NativeWriterDisplay.from(writer,legacy:nativeSync,revision:r)
            if display != .active && display != .off{return false}
        }
        return true
    }
    private func verifiedShelf(_ row:SlotRow)->Bool {
        row.eligible && row.localManualSlot==nil && row.manualBambuSlot==nil && row.nativeFilamentID.map{$0>0}==true &&
        row.remainingWeight.map{$0.isFinite && $0>=0}==true && (row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF")
    }
    public func canIssue(_ row:SlotRow)->Bool {
        canPilot && carriers.isEmpty && row.packageForm=="complete" && row.carrierID==nil && row.carrierAssignBlocked != true &&
        verifiedShelf(row) && !(packs.contains{$0.fillID==row.id}) && rows?.contains(where:{$0.id==row.id && $0.hlID==row.hlID && verifiedShelf($0) && $0.carrierID==nil && $0.packageForm=="complete"})==true
    }
    // Issued inactive carrier only, never a generic URL. Actual write still requires blank tag + explicit confirmation + exact readback.
    public var poolActivationPermitted:Bool {
        if labelPoolCapability==nil{return true}
        guard poolAvailable,let policy=carrierPolicy else{return false}
        return carriers.filter{$0.active}.count<policy.activeLimit
    }
    public func pilotURL(endpoint:ServerEndpoint,carrier:Carrier)->URL? {
        guard canPilot,(poolAvailable || carriers.count==1),let current=carriers.first(where:{$0.id==carrier.id}),current.epoch==carrier.epoch,current.currentFillID==carrier.currentFillID,!current.active,!carrier.active,
              let row=rows?.first(where:{$0.id==carrier.currentFillID}),verifiedShelf(row),row.packageForm != "refill",row.carrierID==carrier.id,
              let url=endpoint.carrierURL(carrier.id),current.label?.kind=="carrier",current.label?.labelID==carrier.id,current.label?.url==url.absoluteString,current.label?.nfcURL==url.absoluteString else{return nil}
        return url
    }
}
