import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Descriptive physical spool type only. Never grants disposal/reuse/assignment permission.
public enum CarrierKind:String,CaseIterable,Codable,Equatable,Hashable,Identifiable {
    case unknown="UNKNOWN",reusable="REUSABLE",disposable="DISPOSABLE"
    public var id:String{rawValue}
    public var display:String{switch self{case .unknown:return "Unbekannt";case .reusable:return "Mehrwegspule";case .disposable:return "Einwegspule"}}
    public var confirmed:Bool{self != .unknown}
    public static func valid(_ kind:CarrierKind?,confirmed:Bool?,form:EnrollmentForm)->Bool {
        guard let kind else{return confirmed==nil}
        return confirmed==kind.confirmed && (form == .spool || kind == .unknown)
    }
    public static func source(_ kind:CarrierKind)->String?{kind.confirmed ? "USER_CONFIRMED":nil}
    public static func validRevision(_ value:String?)->Bool{value.map {UUID(uuidString:$0) != nil && $0==$0.lowercased()} ?? true}
}
public struct CarrierKindCapability:Decodable {
    public let schema:String,serverID:String,capability:String
    public let carrierKinds:[CarrierKind]
    public let maxLength:Int
    public let retirementEnabled:Bool,ownershipChanged:Bool
    enum CodingKeys:String,CodingKey{case schema,capability;case serverID="server_id",carrierKinds="carrier_kinds",maxLength="manufacturer_label_sn_max_length",retirementEnabled="retirement_enabled",ownershipChanged="ownership_changed"}
    public var valid:Bool {schema=="mobile-carrier-kind-v1" && capability=="confirmed-existing-product-v3-carrier-kind" && UUID(uuidString:serverID) != nil && carrierKinds.count==3 && Set(carrierKinds)==Set(CarrierKind.allCases) && maxLength==64 && !retirementEnabled && !ownershipChanged}
}
public struct CarrierKindSnapshot:Decodable,Equatable {
    public let schema:String,serverID:String,rowIdentity:String
    public let spoolID:Int
    public let carrierKind:CarrierKind
    public let source:String?,revision:String?
    public let editable:Bool,retirementEnabled:Bool,ownershipChanged:Bool
    public let reason:String?
    public let originalSnapshotToken:String?
    public let originalClassification:Bool?,physicalCompleteSpoolRequired:Bool?
    public let carrierKinds:[CarrierKind]?
    public var isOriginalScope:Bool{schema=="mobile-carrier-kind-original-v1"}
    enum CodingKeys:String,CodingKey{case originalSnapshotToken="original_snapshot_token",originalClassification="original_classification",physicalCompleteSpoolRequired="physical_complete_spool_required",carrierKinds="carrier_kinds";case schema,editable,reason;case serverID="server_id",spoolID="spool_id",rowIdentity="row_identity",carrierKind="carrier_kind",source="carrier_kind_source",revision="carrier_kind_revision",retirementEnabled="retirement_enabled",ownershipChanged="ownership_changed"}
    public var valid:Bool {
        let schemaValid:Bool
        if isOriginalScope {
            schemaValid=physicalCompleteSpoolRequired==true && originalClassification==editable &&
                carrierKinds?.count==3 && Set(carrierKinds ?? [])==Set(CarrierKind.allCases) &&
                (editable ? (originalSnapshotToken?.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil):originalSnapshotToken==nil)
        }else{schemaValid=schema=="mobile-carrier-kind-v1" && originalSnapshotToken==nil && originalClassification==nil && physicalCompleteSpoolRequired==nil && carrierKinds==nil}
        return schemaValid && UUID(uuidString:serverID) != nil && spoolID>0 &&
        rowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        source==CarrierKind.source(carrierKind) && CarrierKind.validRevision(revision) &&
        (carrierKind == .unknown || revision != nil) && !retirementEnabled && !ownershipChanged
    }
    /// Receipt and following authoritative GET are from the same transactional store. A
    /// valid distinct current receipt revision cannot be the original precondition.
    /// UUIDs themselves have no chronological ordering. Never infer supersession from nil or identity drift.
    public func supersedes(_ op:CarrierKindOperation,receipt:CarrierKindReceipt)->Bool {
        guard op.valid,receipt.matches(op),valid,isOriginalScope==op.isOriginalScope,serverID==op.serverID,spoolID==op.spoolID,rowIdentity==op.rowIdentity,
              let revision,revision != op.operationID,revision != op.expectedKindRevision else{return false}
        return true
    }
    public func matches(serverID:String,spoolID:Int,rowIdentity:String,kind:CarrierKind,revision:String)->Bool {
        valid && self.serverID==serverID && self.spoolID==spoolID && self.rowIdentity==rowIdentity &&
        carrierKind==kind && self.revision==revision
    }
}
public struct CarrierKindOperation:Codable,Equatable {
    public let operationID:String,serverID:String,rowIdentity:String
    public let spoolID:Int
    public let expectedCarrierKind:CarrierKind
    public let expectedKindRevision:String?
    public let carrierKind:CarrierKind
    public let confirmedCarrierKind:Bool,confirmedPhysicalRole:Bool
    public var originalSnapshotToken:String?=nil
    public var confirmedCompletePhysicalSpool:Bool?=nil
    public var isOriginalScope:Bool{originalSnapshotToken != nil}
    enum CodingKeys:String,CodingKey{case originalSnapshotToken="original_snapshot_token",confirmedCompletePhysicalSpool="confirmed_complete_physical_spool";case operationID="operation_id",serverID="server_id",spoolID="spool_id",rowIdentity="row_identity",expectedCarrierKind="expected_carrier_kind",expectedKindRevision="expected_kind_revision",carrierKind="carrier_kind",confirmedCarrierKind="confirmed_carrier_kind",confirmedPhysicalRole="confirmed_physical_role"}
    public static func make(state:CarrierKindSnapshot,kind:CarrierKind,confirmed:Bool,confirmedCompletePhysicalSpool:Bool=false)->CarrierKindOperation? {
        guard state.valid,state.editable,confirmed,kind != state.carrierKind,state.isOriginalScope==confirmedCompletePhysicalSpool else{return nil}
        let op=CarrierKindOperation(operationID:UUID().uuidString.lowercased(),serverID:state.serverID,rowIdentity:state.rowIdentity,spoolID:state.spoolID,expectedCarrierKind:state.carrierKind,expectedKindRevision:state.revision,carrierKind:kind,confirmedCarrierKind:kind.confirmed,confirmedPhysicalRole:true,originalSnapshotToken:state.originalSnapshotToken,confirmedCompletePhysicalSpool:state.isOriginalScope ? true:nil)
        return op.valid ? op:nil
    }
    public var valid:Bool {
        let scopeValid=isOriginalScope ? (originalSnapshotToken?.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil && confirmedCompletePhysicalSpool==true):confirmedCompletePhysicalSpool==nil
        return scopeValid && UUID(uuidString:operationID) != nil && operationID==operationID.lowercased() && UUID(uuidString:serverID) != nil &&
        spoolID>0 && rowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        CarrierKind.validRevision(expectedKindRevision) && (expectedCarrierKind == .unknown || expectedKindRevision != nil) &&
        expectedCarrierKind != carrierKind && confirmedCarrierKind==carrierKind.confirmed && confirmedPhysicalRole
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(spoolID,forKey:.spoolID);try c.encode(rowIdentity,forKey:.rowIdentity)
        try c.encode(expectedCarrierKind,forKey:.expectedCarrierKind);try c.encode(expectedKindRevision,forKey:.expectedKindRevision)
        try c.encode(carrierKind,forKey:.carrierKind);try c.encode(confirmedCarrierKind,forKey:.confirmedCarrierKind);try c.encode(confirmedPhysicalRole,forKey:.confirmedPhysicalRole)
        if isOriginalScope{try c.encode(originalSnapshotToken,forKey:.originalSnapshotToken);try c.encode(confirmedCompletePhysicalSpool,forKey:.confirmedCompletePhysicalSpool)}
    }
    public func request(endpoint ep:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var request=URLRequest(url:ep.url(isOriginalScope ? "/mobile/api/v1/spool/carrier-kind-original":"/mobile/api/v1/spool/carrier-kind"));request.httpMethod="POST"
        request.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");request.setValue("application/json",forHTTPHeaderField:"Content-Type");request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];request.httpBody=try encoder.encode(self);return request
    }
}
public struct CarrierKindReceipt:Codable,Equatable {
    public let status:String
    public let schema:String?
    public let originalClassification:Bool?
    public let operationID:String?,serverID:String?,rowIdentity:String?
    public let spoolID:Int?
    public let carrierKind:CarrierKind?
    public let source:String?,revision:String?,reason:String?
    public let ownershipChanged:Bool?,stockChanged:Bool?,retirementEnabled:Bool?,replayed:Bool?
    enum CodingKeys:String,CodingKey{case schema,originalClassification="original_classification";case status,reason,replayed;case operationID="operation_id",serverID="server_id",spoolID="spool_id",rowIdentity="row_identity",carrierKind="carrier_kind",source="carrier_kind_source",revision="carrier_kind_revision",ownershipChanged="ownership_changed",stockChanged="stock_changed",retirementEnabled="retirement_enabled"}
    public func matches(_ op:CarrierKindOperation)->Bool {
        let scopeMatches=op.isOriginalScope ? (schema=="mobile-carrier-kind-original-v1" && originalClassification==true):(originalClassification==nil && schema != "mobile-carrier-kind-original-v1")
        return scopeMatches && status=="APPLIED" && operationID==op.operationID && serverID==op.serverID && spoolID==op.spoolID && rowIdentity==op.rowIdentity &&
        carrierKind==op.carrierKind && source==CarrierKind.source(op.carrierKind) && revision==op.operationID &&
        ownershipChanged==false && stockChanged==false && retirementEnabled==false && replayed != nil
    }
}
public struct PendingCarrierKind:Codable,Equatable,Identifiable {
    public var matchedReceipt:CarrierKindReceipt?=nil
    public var id:String{operation.operationID}
    public let origin:String
    public let operation:CarrierKindOperation
    public var status:MobileQueueStatus
    public var message:String?
}

/// Original APPLIED enrollment is already durable. A later receipt-backed type belongs to
/// the same physical role, not a new enrollment. User must acknowledge the exact displayed proof.
public struct EnrollmentKindSupersession:Codable,Equatable {
    public let operationID:String,serverID:String,rowIdentity:String,currentRevision:String
    public let spoolID:Int
    public let currentKind:CarrierKind
    public var spoolReference:String {"HL-"+String(repeating:"0",count:max(0,6-String(spoolID).count))+String(spoolID)}
    private static func build(operationID:String,serverID:String,rowIdentity:String?,spoolID:Int?,current:CarrierKindSnapshot)->EnrollmentKindSupersession? {
        // A newly enrolled role had its initial kind revision in the same durable APPLIED
        // receipt. Distinct nonnil current revision of that exact row must be later in this
        // authoritative receipt stream; UUID lexical ordering is deliberately never used.
        guard let rowIdentity,let spoolID,spoolID>0,current.valid,current.serverID==serverID,current.spoolID==spoolID,
              current.rowIdentity==rowIdentity,let revision=current.revision,revision != operationID else{return nil}
        return EnrollmentKindSupersession(operationID:operationID,serverID:serverID,rowIdentity:rowIdentity,currentRevision:revision,spoolID:spoolID,currentKind:current.carrierKind)
    }
    public static func make(receipt:EnrollmentReceipt,op:EnrollmentOperation,current:CarrierKindSnapshot)->EnrollmentKindSupersession? {
        guard op.valid,op.carrierKind != nil,receipt.matches(op) else{return nil}
        return build(operationID:op.operationID,serverID:op.serverID,rowIdentity:receipt.rowIdentity,spoolID:receipt.spoolID,current:current)
    }
    public static func make(receipt:V5Receipt,op:V5Operation,current:CarrierKindSnapshot)->EnrollmentKindSupersession? {
        guard op.valid,op.base.carrierKind != nil,receipt.matches(op) else{return nil}
        return build(operationID:op.operationID,serverID:op.serverID,rowIdentity:receipt.rowIdentity,spoolID:receipt.spoolID,current:current)
    }
}
