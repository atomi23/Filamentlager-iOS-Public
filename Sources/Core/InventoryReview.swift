import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct InventoryReviewRow:Codable,Equatable,Identifiable {
    public var id:Int{spoolID}
    public let spoolID:Int
    public let rowIdentity:String
    public let reviewStatus:String
    public let markerValid:Bool
    public let archived:Bool
    public let rfidProtected:Bool
    public let localSlot:String?
    public let carrierActive:Bool
    public let protectedReason:String?
    enum CodingKeys:String,CodingKey{case spoolID="spool_id",rowIdentity="row_identity",reviewStatus="review_status",markerValid="marker_valid",archived,rfidProtected="rfid_protected",localSlot="local_slot",carrierActive="carrier_active",protectedReason="protected_reason"}
}
public struct InventoryReviewState:Codable {
    public let schema:String
    public let serverID:String
    public let snapshotToken:String
    public let scopeActive:Bool
    public let ledgerRevision:Int
    public let rows:[InventoryReviewRow]
    public let confirmedIDs:[Int]
    public let needsReviewIDs:[Int]
    public let notScopedIDs:[Int]
    public let archivedIDs:[Int]
    enum CodingKeys:String,CodingKey{case schema,serverID="server_id",snapshotToken="snapshot_token",scopeActive="scope_active",ledgerRevision="ledger_revision",rows,confirmedIDs="confirmed_ids",needsReviewIDs="needs_review_ids",notScopedIDs="not_scoped_ids",archivedIDs="archived_ids"}
    public var valid:Bool {
        let groups=confirmedIDs+needsReviewIDs+notScopedIDs+archivedIDs
        guard schema=="mobile-inventory-review-v1",UUID(uuidString:serverID) != nil,ReviewOperation.hash(snapshotToken),ledgerRevision>=0,groups.allSatisfy({$0>0}),Set(groups).count==groups.count,Set(rows.map(\.spoolID))==Set(groups),rows.count==groups.count else{return false}
        return rows.allSatisfy{row in
            guard ReviewOperation.hash(row.rowIdentity) else{return false}
            switch row.reviewStatus {
            case "CONFIRMED":return !row.archived && confirmedIDs.contains(row.spoolID)
            case "NEEDS_REVIEW":return !row.archived && needsReviewIDs.contains(row.spoolID)
            case "NOT_SCOPED":return !row.archived && notScopedIDs.contains(row.spoolID)
            case "ARCHIVED_HISTORICAL":return row.archived && archivedIDs.contains(row.spoolID)
            default:return false
            }
        }
    }
}
// Both row identities are retained; they come from distinct verified projections.
public struct ReviewedLabelPin:Equatable {
    public let origin:String,serverID:String,reviewRowIdentity:String,mobileRowIdentity:String
    public let spoolID:Int
    public static func make(origin:String,state:InventoryReviewState,row:InventoryReviewRow,mobileRowIdentity:String)->Self? {
        guard ServerEndpoint(origin)?.origin.absoluteString==origin,state.valid,state.scopeActive,state.rows.contains(row),ReviewOperation.hash(mobileRowIdentity),
              row.reviewStatus=="CONFIRMED",row.markerValid,!row.archived,!row.rfidProtected,row.localSlot==nil,!row.carrierActive else{return nil}
        return Self(origin:origin,serverID:state.serverID,reviewRowIdentity:row.rowIdentity,mobileRowIdentity:mobileRowIdentity,spoolID:row.spoolID)
    }
    public func matchesIdentity(origin:String,serverID:String?,state:InventoryReviewState?,mobileRowIdentity:String?,fresh:Bool)->Bool {
        guard fresh,self.origin==origin,self.serverID==serverID,self.mobileRowIdentity==mobileRowIdentity,let state,state.valid,state.scopeActive,state.serverID==self.serverID else{return false}
        return state.rows.contains(where:{$0.spoolID==spoolID && $0.rowIdentity==reviewRowIdentity && $0.reviewStatus=="CONFIRMED" && $0.markerValid && !$0.archived && !$0.rfidProtected && $0.localSlot==nil && !$0.carrierActive})
    }
    public func matches(origin:String,serverID:String?,state:InventoryReviewState?,mobileRowIdentity:String?,fresh:Bool,eligibleUnbound:Bool)->Bool {
        eligibleUnbound && matchesIdentity(origin:origin,serverID:serverID,state:state,mobileRowIdentity:mobileRowIdentity,fresh:fresh)
    }
}
public struct ReviewOperation:Codable,Equatable {
    public let operationID:String
    public let serverID:String
    public let snapshotToken:String
    public let action:String
    public let confirmed:Bool
    public let spoolID:Int
    public let rowIdentity:String
    public let physicalIdentityConfirmed:Bool
    enum CodingKeys:String,CodingKey{case operationID="operation_id",serverID="server_id",snapshotToken="snapshot_token",action,confirmed,spoolID="spool_id",rowIdentity="row_identity",physicalIdentityConfirmed="physical_identity_confirmed"}
    static func hash(_ x:String)->Bool{x.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
    public static func make(state:InventoryReviewState,row:InventoryReviewRow,confirmed:Bool)->ReviewOperation? {
        guard confirmed,state.valid,state.scopeActive,row.reviewStatus=="NEEDS_REVIEW",!row.archived,state.rows.contains(row) else{return nil}
        return ReviewOperation(operationID:UUID().uuidString.lowercased(),serverID:state.serverID,snapshotToken:state.snapshotToken,action:"confirm_one",confirmed:true,spoolID:row.spoolID,rowIdentity:row.rowIdentity,physicalIdentityConfirmed:true)
    }
    public var valid:Bool{UUID(uuidString:operationID) != nil && UUID(uuidString:serverID) != nil && Self.hash(snapshotToken) && Self.hash(rowIdentity) && action=="confirm_one" && confirmed && physicalIdentityConfirmed && spoolID>0}
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var r=URLRequest(url:endpoint.url("/mobile/api/v1/inventory-review"));r.httpMethod="POST";r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");r.httpBody=try JSONEncoder().encode(self);return r
    }
}
public struct ReviewReceipt:Codable,Equatable {
    public let status:String
    public let operationID:String?
    public let serverID:String?
    public let action:String?
    public let snapshotToken:String?
    public let scopeActive:Bool?
    public let confirmedIDs:[Int]?
    public let stockChanged:Bool?
    public let ownershipChanged:Bool?
    public let replayed:Bool?
    public let reason:String?
    enum CodingKeys:String,CodingKey{case status,operationID="operation_id",serverID="server_id",action,snapshotToken="snapshot_token",scopeActive="scope_active",confirmedIDs="confirmed_ids",stockChanged="stock_changed",ownershipChanged="ownership_changed",replayed,reason}
    public func matches(_ op:ReviewOperation)->Bool{status=="APPLIED" && operationID==op.operationID && serverID==op.serverID && action==op.action && snapshotToken.map(ReviewOperation.hash)==true && scopeActive==true && confirmedIDs?.contains(op.spoolID)==true && stockChanged==false && ownershipChanged==false && replayed != nil}
    public func readback(_ state:InventoryReviewState,operation:ReviewOperation)->Bool {
        matches(operation) && state.valid && state.serverID==operation.serverID && state.scopeActive && state.confirmedIDs.contains(operation.spoolID) && state.rows.contains(where:{$0.spoolID==operation.spoolID && $0.rowIdentity==operation.rowIdentity && $0.reviewStatus=="CONFIRMED" && $0.markerValid && !$0.archived})
    }
}
public struct PendingReview:Codable,Equatable,Identifiable {
    public var matchedReceipt:ReviewReceipt?=nil
    public var id:String{operation.operationID}
    public let origin:String
    public let operation:ReviewOperation
    public var status:MobileQueueStatus
    public var message:String?
}
