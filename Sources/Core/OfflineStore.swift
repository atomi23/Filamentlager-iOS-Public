import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum MobileField:String,CaseIterable,Equatable {case location,comment,lotNumber="lot_nr"}
public struct MobileFields:Codable,Equatable {
    public let location:String?
    public let comment:String?
    public let lotNumber:String?
    enum CodingKeys:String,CodingKey{case location,comment,lotNumber="lot_nr"}
    public init(location:String?,comment:String?,lotNumber:String?){self.location=location;self.comment=comment;self.lotNumber=lotNumber}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        guard c.contains(.location),c.contains(.comment),c.contains(.lotNumber) else{throw APIError.invalidData}
        location=try c.decodeIfPresent(String.self,forKey:.location)
        comment=try c.decodeIfPresent(String.self,forKey:.comment)
        lotNumber=try c.decodeIfPresent(String.self,forKey:.lotNumber)
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(location,forKey:.location);try c.encode(comment,forKey:.comment);try c.encode(lotNumber,forKey:.lotNumber)
    }
    public func value(_ field:MobileField)->String? {
        switch field{case .location:return location;case .comment:return comment;case .lotNumber:return lotNumber}
    }
}
private func isHash(_ value:String)->Bool {value.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
private func validUUID(_ value:String)->Bool {UUID(uuidString:value) != nil}
public struct MobileRow:Codable,Identifiable,Equatable {
    public var id:Int {spoolID}
    public let spoolID:Int
    public let rowIdentity:String
    public let editable:Bool
    public let reason:String?
    public let fields:MobileFields
    public let allowedFields:[String]
    public let revision:String
    enum CodingKeys:String,CodingKey{case spoolID="spool_id",rowIdentity="row_identity",allowedFields="allowed_fields";case editable,reason,fields,revision}
    public var valid:Bool {spoolID>0 && isHash(rowIdentity) && isHash(revision) && Set(allowedFields).count==allowedFields.count && allowedFields.allSatisfy{MobileField(rawValue:$0) != nil}}
    public func allows(_ field:MobileField)->Bool {valid && editable && allowedFields.contains(field.rawValue)}
}
public struct MobileInventory:Codable,Equatable {
    public let schema:String
    public let serverID:String
    public let rows:[MobileRow]
    enum CodingKeys:String,CodingKey{case schema,rows;case serverID="server_id"}
    public var valid:Bool {schema=="mobile-inventory-edit-v1" && validUUID(serverID) && rows.count<=10000 && rows.allSatisfy{$0.valid} && Set(rows.map(\.spoolID)).count==rows.count}
}
public struct MobileFieldChange:Codable,Equatable {
    public let expected:String?
    public let value:String?
    enum CodingKeys:String,CodingKey{case expected,value}
    public init(expected:String?,value:String?){self.expected=expected;self.value=value}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        guard c.contains(.expected),c.contains(.value) else{throw APIError.invalidData}
        expected=try c.decodeIfPresent(String.self,forKey:.expected);value=try c.decodeIfPresent(String.self,forKey:.value)
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(expected,forKey:.expected);try c.encode(value,forKey:.value)
    }
}
public struct MobileEditOperation:Codable,Equatable {
    public let operationID:String
    public let serverID:String
    public let spoolID:Int
    public let rowIdentity:String
    public let changes:[String:MobileFieldChange]
    enum CodingKeys:String,CodingKey{case operationID="operation_id",serverID="server_id",spoolID="spool_id",rowIdentity="row_identity";case changes}
    public static func make(serverID:String,row:MobileRow,proposed:MobileFields)->MobileEditOperation? {
        guard validUUID(serverID),row.valid,row.editable else{return nil}
        var changes:[String:MobileFieldChange]=[:]
        for field in MobileField.allCases {
            let old=row.fields.value(field),new=proposed.value(field)
            if old==new{continue}
            guard row.allows(field),validValue(new,field:field) else{return nil}
            changes[field.rawValue]=MobileFieldChange(expected:old,value:new)
        }
        let op=MobileEditOperation(operationID:UUID().uuidString.lowercased(),serverID:serverID,spoolID:row.spoolID,rowIdentity:row.rowIdentity,changes:changes)
        return op.valid ? op:nil
    }
    public static func validValue(_ value:String?,field:MobileField)->Bool {
        guard let v=value else{return true}
        let limit:Int
        switch field{case .location,.lotNumber:limit=64;case .comment:limit=1024}
        guard v.unicodeScalars.count<=limit,v.unicodeScalars.allSatisfy({ scalar in
            if field == .comment && (scalar.value==10 || scalar.value==9){return true}
            return !CharacterSet.controlCharacters.contains(scalar) && scalar.properties.generalCategory != .format
        }) else{return false}
        if field == .location {
            let lower=v.lowercased()
            // Never make an offline shelf edit masquerade as an active printer assignment.
            if ["ams","wondermaker","bambuuuu","mmu gate","zr-s:","x1c:","drucker"].contains(where:{lower.contains($0)}){return false}
        }
        return true
    }
    public var valid:Bool {
        validUUID(operationID) && operationID==operationID.lowercased() && validUUID(serverID) && spoolID>0 && isHash(rowIdentity) &&
        !changes.isEmpty && changes.count<=3 && changes.allSatisfy{key,change in
            guard let field=MobileField(rawValue:key) else{return false}
            return change.expected != change.value && Self.validValue(change.value,field:field)
        }
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var request=URLRequest(url:endpoint.url("/mobile/api/v1/edit"))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        request.httpBody=try encoder.encode(self)
        return request
    }
}
public struct MobileReceipt:Codable,Equatable {
    public let status:String
    public let operationID:String?
    public let serverID:String?
    public let spoolID:Int?
    public let rowIdentity:String?
    public let revision:String?
    public let fields:MobileFields?
    public let reason:String?
    public let replayed:Bool?
    enum CodingKeys:String,CodingKey{case status,revision,fields,reason,replayed;case operationID="operation_id",serverID="server_id",spoolID="spool_id",rowIdentity="row_identity"}
    public func matches(_ op:MobileEditOperation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,spoolID==op.spoolID,rowIdentity==op.rowIdentity,
              let revision=revision,isHash(revision),let fields=fields,replayed != nil else{return false}
        return op.changes.allSatisfy{key,change in guard let f=MobileField(rawValue:key) else{return false};return fields.value(f)==change.value}
    }
}
public enum MobileQueueStatus:String,Codable,Equatable {case queued,uncertain,conflict}
public struct MobileQueuedEdit:Codable,Identifiable,Equatable {
    public var matchedReceipt:MobileReceipt?=nil
    public var id:String {operation.operationID}
    public let origin:String
    public let operation:MobileEditOperation
    public let createdAt:Date
    public var status:MobileQueueStatus
    public var message:String?
    public var requiresNoCarrier:Bool?=nil
    public var failure:WorkflowFailure?=nil
    public var hasExactLocationReceipt:Bool { matchedReceipt?.matches(operation)==true }
    public func exactLocationScope(origin:String,serverID:String,spoolID:Int,rowIdentity:String)->Bool {
        self.origin==origin && operation.serverID==serverID && operation.spoolID==spoolID && operation.rowIdentity==rowIdentity && operation.valid && Set(operation.changes.keys)==["location"]
    }
    public var locationDiagnosticCode:String {
        if status == .conflict{return "INVENTORY_LOCATION_CONFLICT"}
        if hasExactLocationReceipt{return "INVENTORY_LOCATION_READBACK_PENDING"}
        switch failure {
        case .unavailable?:return "INVENTORY_AUTHORITY_HOLD_503"
        case .timedOut?:return "INVENTORY_LOCATION_TIMEOUT"
        case .offline?:return "INVENTORY_LOCATION_OFFLINE"
        case .cancelled?:return "INVENTORY_LOCATION_CANCELLED"
        case .invalidResponse?:return "INVENTORY_LOCATION_RESPONSE_INVALID"
        case nil:return "INVENTORY_LOCATION_PENDING"
        }
    }
}
public struct CachedInventory:Codable {
    public let stock:[Spool]
    public let slots:SlotState
    public let carriers:CarrierState
    public let fetchedAt:Date
    public let serverID:String?
    public init(stock:[Spool],slots:SlotState,carriers:CarrierState,fetchedAt:Date,serverID:String?=nil){self.stock=stock;self.slots=slots;self.carriers=carriers;self.fetchedAt=fetchedAt;self.serverID=serverID}
}
public struct CachedMobileBaseline:Codable,Equatable {
    public let inventory:MobileInventory
    public let fetchedAt:Date
    public init(inventory:MobileInventory,fetchedAt:Date){self.inventory=inventory;self.fetchedAt=fetchedAt}
}
public struct OfflineData:Codable {
    public var snapshots:[String:CachedInventory]=[:]
    public var baselines:[String:CachedMobileBaseline]=[:]
    public var edits:[MobileQueuedEdit]=[]
    public var productEdits:[PendingProductEdit]?
    public var carrierEdits:[PendingCarrierEdit]?
    public var refillEdits:[PendingRefill]?
    public var enrollmentEdits:[PendingEnrollment]?
    public var enrollmentDrafts:[String:EnrollmentDraft]?
    public var enrollmentContinuations:[String:EnrollmentContinuation]?
    public var poolEdits:[PendingPool]?
    public var newProductEdits:[PendingNewProduct]?
    public var v5Edits:[PendingV5]?
    public var resolvedV5Rejections:[PendingV5]?
    public var reviewEdits:[PendingReview]?
    public var bambuManualEdits:[PendingBambuManual]?
    public var labelEvidenceEdits:[PendingLabelEvidence]?
    public var visualColorEdits:[PendingVisualColor]?
    public var carrierKindEdits:[PendingCarrierKind]?
    public var spoolDesignPending:[String:PendingSpoolDesign]?
    public var aliasOperations:[AliasDurableOperation]?
    public var aliasCompleted:[AliasDurableOperation]?
    public var aliasMatchedReceipts:[String]?
    public var aliasPlacementPending:[AliasV2PlacementPending]?
    public var aliasPlacementCompleted:[AliasV2PlacementPending]?
    public init(){}
    public func continuations(origin:String,serverID:String)->[EnrollmentContinuation] {
        let values=(enrollmentContinuations ?? [:]).values.filter{$0.valid && $0.origin==origin && $0.serverID==serverID}
        var unique:[String:EnrollmentContinuation]=[:];var ambiguous=Set<String>()
        for pin in values{if let prior=unique[pin.operationID],prior != pin{ambiguous.insert(pin.operationID)};unique[pin.operationID]=pin}
        return unique.values.filter{!ambiguous.contains($0.operationID)}.sorted{$0.spoolID<$1.spoolID}
    }
    public mutating func recordContinuation(_ pin:EnrollmentContinuation)->Bool {
        guard pin.valid else{return false}
        var values=enrollmentContinuations ?? [:]
        guard !values.values.contains(where:{$0.operationID==pin.operationID && $0 != pin}) else{return false}
        // Existing legacy origin-keyed pins remain visible and are never overwritten by another role.
        values[pin.operationID]=pin;enrollmentContinuations=values;return true
    }
    public mutating func removeContinuation(_ pin:EnrollmentContinuation){
        enrollmentContinuations=enrollmentContinuations?.filter{$0.value != pin}
    }
    public func queued(origin:String)->[MobileQueuedEdit] {edits.filter{$0.origin==origin}}
    public func replayable(origin:String,serverID:String)->[MobileQueuedEdit] {
        edits.filter{$0.origin==origin && $0.operation.serverID==serverID && $0.status != .conflict && $0.operation.valid}
    }
    public mutating func enqueue(origin:String,row:MobileRow,proposed:MobileFields,now:Date=Date(),requiresNoCarrier:Bool=false)->Bool {
        guard ServerEndpoint(origin)?.origin.absoluteString==origin,let base=baselines[origin]?.inventory,base.valid,snapshots[origin]?.serverID==base.serverID,snapshots[origin]?.stock.contains(where:{$0.id==row.spoolID && $0.archived != true}) == true,
              let current=base.rows.first(where:{$0.spoolID==row.spoolID}),current==row,
              !edits.contains(where:{$0.operation.serverID==base.serverID && $0.operation.spoolID==row.spoolID}),
              let op=MobileEditOperation.make(serverID:base.serverID,row:row,proposed:proposed),!requiresNoCarrier || Set(op.changes.keys)==["location"] else{return false}
        edits.append(MobileQueuedEdit(origin:origin,operation:op,createdAt:now,status:.queued,message:nil,requiresNoCarrier:requiresNoCarrier ? true:nil));return true
    }
    public mutating func markAttempt(id:String,origin:String,serverID:String)->Bool {
        guard let index=edits.firstIndex(where:{$0.id==id && $0.origin==origin && $0.operation.serverID==serverID && $0.status != .conflict && $0.operation.valid}) else{return false}
        edits[index].status = .uncertain;edits[index].failure=nil;edits[index].message = "Antwort ausstehend – identischer Vorgang bleibt gespeichert.";return true
    }
    public mutating func recordFailure(_ failure:WorkflowFailure,operation:MobileEditOperation,origin:String)->Bool {
        guard let i=edits.firstIndex(where:{$0.origin==origin && $0.operation==operation && $0.status == .uncertain && $0.matchedReceipt==nil}) else{return false}
        edits[i].failure=failure;edits[i].message=WorkflowFailure.pending(failure);return true
    }
    public mutating func acceptReceipt(_ receipt:MobileReceipt,id:String,origin:String)->Bool {
        guard let idx=edits.firstIndex(where:{$0.id==id && $0.origin==origin}),receipt.operationID==id else{return false}
        if receipt.matches(edits[idx].operation){edits.remove(at:idx);return true}
        if receipt.status=="CONFLICT" || receipt.status=="INVALID" {
            edits[idx].status = .conflict;edits[idx].message=receipt.reason ?? "Server hat die Änderung abgelehnt.";return true
        }
        return false
    }
    public mutating func holdChangedServer(origin:String,serverID:String) {
        for idx in edits.indices where edits[idx].origin==origin && edits[idx].operation.serverID != serverID {
            edits[idx].status = .conflict;edits[idx].message="Serveridentität geändert; dieser Vorgang wird nicht gesendet."
        }
    }
    public mutating func discardUnsentOrConflict(id:String,origin:String)->Bool {
        guard let idx=edits.firstIndex(where:{$0.id==id && $0.origin==origin && $0.status != .uncertain}) else{return false}
        edits.remove(at:idx);return true
    }
}
public final class OfflineDisk {
    private let file:URL
    public init(file:URL){self.file=file}
    public func load()throws->OfflineData {
        guard FileManager.default.fileExists(atPath:file.path) else{return OfflineData()}
        return try JSONDecoder().decode(OfflineData.self,from:Data(contentsOf:file))
    }
    public func save(_ store:OfflineData)throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        let data=try JSONEncoder().encode(store)
        try data.write(to:file,options:.atomic)
    }
}

public enum CarrierNFCPolicy {
    // NFC writes are not queueable. A fresh, active carrier from this exact host is required.
    public static func verifiedURL(endpoint:ServerEndpoint,carrier:Carrier,fresh:Bool,busy:Bool)->URL? {
        guard fresh,!busy,carrier.active,let url=endpoint.carrierURL(carrier.id),carrier.label?.url==url.absoluteString,carrier.label?.nfcURL==url.absoluteString else{return nil}
        return url
    }
}


/// The session-specific active NFC authorization expires even if the device has not seen a tag.
public struct NFCWriteAuthorizationGate:Equatable {
    public let sessionID:UUID
    public let deadline:TimeInterval
    public init(sessionID:UUID,deadline:TimeInterval){self.sessionID=sessionID;self.deadline=deadline}
    public func permits(sessionID:UUID?,now:TimeInterval,identityCurrent:Bool)->Bool {
        identityCurrent && sessionID==self.sessionID && now.isFinite && deadline.isFinite && now<deadline
    }
}
