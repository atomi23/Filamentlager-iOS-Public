import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CarrierPoolPolicy:Codable {
    public let issueLimit:Int
    public let activeLimit:Int
    enum CodingKeys:String,CodingKey{case issueLimit="issue_limit",activeLimit="active_limit"}
    public var valid:Bool {issueLimit>=1 && activeLimit>=1 && activeLimit<=issueLimit}
}
public struct LabelPoolCapability:Codable {
    public let schema:String
    public let batchSize:Int
    public let reservedCount:Int
    public let canReserve:Bool
    public let claimedLimit:Int
    public let activeLimit:Int
    public let claimedCount:Int
    public let activeCount:Int
    enum CodingKeys:String,CodingKey{case schema;case batchSize="batch_size",reservedCount="reserved_count",canReserve="can_reserve",claimedLimit="claimed_limit",activeLimit="active_limit",claimedCount="claimed_count",activeCount="active_count"}
    public var valid:Bool {schema=="hc-preprint-pool-v1" && batchSize==24 && (0...24).contains(reservedCount) && claimedLimit>=1 && activeLimit>=1 && activeLimit<=claimedLimit && (0...claimedLimit).contains(claimedCount) && (0...activeLimit).contains(activeCount) && claimedCount+reservedCount<=claimedLimit}
}
public struct LabelPoolRow:Codable,Identifiable {
    public var id:String{carrierID}
    public let carrierID:String
    public let batchID:String
    public let ordinal:Int
    public let state:String
    public let label:CarrierLabel
    public let claimedFillID:Int?
    enum CodingKeys:String,CodingKey{case ordinal,state,label;case carrierID="carrier_id",batchID="batch_id",claimedFillID="claimed_fill_id"}
    public var validIdentity:Bool {ServerEndpoint.validCarrier(id) && batchID.range(of:#"^HB-[A-F0-9]{16}$"#,options:.regularExpression) != nil && (1...24).contains(ordinal)}
    public func exactURL(_ ep:ServerEndpoint)->URL? {
        guard validIdentity,let url=ep.carrierURL(id),label.kind=="carrier",label.labelID==id,label.url==url.absoluteString,label.nfcURL==url.absoluteString else{return nil}
        return url
    }
}
public enum PoolAction:String,Codable{case reserveBatch="reserve_batch",claimCarrier="claim_carrier"}
public struct PoolOperation:Codable,Equatable {
    public let operationID:String
    public let action:PoolAction
    public let revision:Int
    public let snapshotToken:String
    public let carrierRef:String?
    public let fillID:Int?
    public let fillRef:String?
    public static func makeReserve(state:CarrierState)->PoolOperation? {
        guard state.poolAvailable,state.labelPoolCapability?.canReserve==true,let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return PoolOperation(operationID:UUID().uuidString.lowercased(),action:.reserveBatch,revision:revision,snapshotToken:token,carrierRef:nil,fillID:nil,fillRef:nil)
    }
    public static func makeClaim(state:CarrierState,carrier:LabelPoolRow,row:SlotRow,endpoint:ServerEndpoint,scan:URL,confirmed:Bool)->PoolOperation? {
        guard confirmed,state.poolClaimEligible(row),let current=state.labelPool?.first(where:{$0.id==carrier.id}),current.state=="reserved",current.claimedFillID==nil,current.exactURL(endpoint)==scan,carrier.exactURL(endpoint)==scan,
              let revision=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return PoolOperation(operationID:UUID().uuidString.lowercased(),action:.claimCarrier,revision:revision,snapshotToken:token,carrierRef:carrier.id,fillID:row.id,fillRef:row.hlID)
    }
    public var valid:Bool {
        guard UUID(uuidString:operationID) != nil,operationID==operationID.lowercased(),revision>=0,snapshotToken.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil else{return false}
        switch action {
        case .reserveBatch:return carrierRef==nil && fillID==nil && fillRef==nil
        case .claimCarrier:
            guard let hc=carrierRef,ServerEndpoint.validCarrier(hc),let id=fillID,id>0 else{return false}
            return fillRef=="HL-"+String(repeating:"0",count:max(0,6-String(id).count))+String(id)
        }
    }
    public func request(endpoint ep:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var body:[String:Any]=["operation_id":operationID,"revision":revision,"snapshot_token":snapshotToken]
        switch action{case .reserveBatch:body["count"]=24;body["confirm_print_batch"]=true
        case .claimCarrier:body["carrier_ref"]=carrierRef!;body["fill_ref"]=fillRef!;body["physical_label"]=true}
        var r=URLRequest(url:ep.url("/slots/carriers/api/"+action.rawValue));r.httpMethod = "POST";r.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("1",forHTTPHeaderField:"X-Carrier-Pilot");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.httpBody=try JSONSerialization.data(withJSONObject:body,options:[.sortedKeys]);return r
    }
}
public struct PoolReceipt:Codable,Equatable {
    public let status:String
    public let reason:String?
    public let action:PoolAction?
    public let batchID:String?
    public let labels:[CarrierLabel]?
    public let carrierID:String?
    public let currentFillID:Int?
    public let epoch:Int?
    public let active:Bool?
    public let label:CarrierLabel?
    public let revision:Int?
    public let fixture:Bool?
    public let nativeSync:String?
    public let usageSync:String?
    public let productionNativeChanged:Bool?
    public let weightChanged:Bool?
    public let rfidChanged:Bool?
    enum CodingKeys:String,CodingKey{case status,reason,action,labels,epoch,active,label,revision,fixture;case batchID="batch_id",carrierID="carrier_id",currentFillID="current_fill_id",nativeSync="native_sync",usageSync="usage_sync",productionNativeChanged="production_native_changed",weightChanged="weight_changed",rfidChanged="rfid_changed"}
    private func exact(_ label:CarrierLabel,_ ep:ServerEndpoint)->URL? {
        guard let id=label.labelID,let url=ep.carrierURL(id),label.kind=="carrier",label.url==url.absoluteString,label.nfcURL==url.absoluteString else{return nil};return url
    }
    public func matches(_ op:PoolOperation,endpoint ep:ServerEndpoint)->Bool {
        guard status=="CARRIER_SAVED",action==op.action,fixture==false,(revision ?? -1)>op.revision,nativeSync=="OFF",usageSync=="OFF",productionNativeChanged==false,weightChanged==false,rfidChanged==false else{return false}
        switch op.action {
        case .reserveBatch:
            guard let batchID=batchID,batchID.range(of:#"^HB-[A-F0-9]{16}$"#,options:.regularExpression) != nil,let labels=labels,labels.count==24,Set(labels.compactMap(\.labelID)).count==24 else{return false}
            return labels.allSatisfy{exact($0,ep) != nil}
        case .claimCarrier:
            guard carrierID==op.carrierRef,currentFillID==op.fillID,epoch==1,active==false,let label=label,label.labelID==carrierID else{return false}
            return exact(label,ep) != nil
        }
    }
    public func readback(_ state:CarrierState,operation op:PoolOperation,endpoint ep:ServerEndpoint)->Bool {
        guard matches(op,endpoint:ep),state.poolAvailable,let pool=state.labelPool else{return false}
        switch op.action {
        case .reserveBatch:
            guard let labels=labels,let batchID=batchID else{return false}
            let rows=pool.filter{$0.batchID==batchID}
            return rows.count==24 && Set(rows.map(\.id))==Set(labels.compactMap(\.labelID)) && rows.allSatisfy{$0.exactURL(ep) != nil && ($0.state=="reserved" || $0.state=="claimed")}
        case .claimCarrier:
            guard let label=label,let id=carrierID,let fill=currentFillID,let row=pool.first(where:{$0.id==id}),let carrier=state.carriers.first(where:{$0.id==id}) else{return false}
            return row.state=="claimed" && row.claimedFillID==fill && carrier.currentFillID==fill && carrier.epoch==1 && !carrier.active && row.exactURL(ep)==exact(label,ep) && carrier.label?.url==label.url && carrier.label?.nfcURL==label.nfcURL && state.rows?.contains(where:{$0.id==fill && $0.carrierID==id && $0.carrierActive==false})==true
        }
    }
}
public struct PendingPool:Codable,Identifiable,Equatable {
    public var id:String{operation.operationID}
    public let origin:String
    public let serverID:String
    public let operation:PoolOperation
    public var status:MobileQueueStatus
    public var message:String?
    public var matchedReceipt:PoolReceipt?=nil
}
public extension CarrierState {
    var poolAvailable:Bool {
        guard canPilot,let capability=labelPoolCapability,capability.valid,let policy=carrierPolicy,policy.valid,let pool=labelPool else{return false}
        guard capability.claimedLimit==policy.issueLimit,capability.activeLimit==policy.activeLimit,
              capability.claimedCount==carriers.count,capability.activeCount==carriers.filter({$0.active}).count,
              pool.filter({$0.state=="reserved"}).count==capability.reservedCount,Set(pool.map(\.id)).count==pool.count else{return false}
        let groups=Dictionary(grouping:pool,by:{$0.batchID})
        guard groups.values.allSatisfy({Set($0.map(\.ordinal)).count==$0.count}) else{return false}
        return pool.allSatisfy{row in
            guard row.validIdentity else{return false}
            if row.state=="reserved"{return row.claimedFillID==nil}
            return row.state=="claimed" && (row.claimedFillID ?? 0)>0
        }
    }
    func poolClaimEligible(_ row:SlotRow)->Bool {
        guard poolAvailable,carriers.count < (carrierPolicy?.issueLimit ?? 0),row.eligible,row.nativeBambuTagged != true,
              row.localManualSlot==nil,row.manualBambuSlot==nil,row.nativeFilamentID.map({$0>0})==true,row.remainingWeight.map({$0.isFinite && $0>=0})==true,
              row.packageForm != "refill",row.carrierID==nil,row.carrierAssignBlocked != true,
              row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF" else{return false}
        guard !packs.contains(where:{$0.fillID==row.id}),!carriers.contains(where:{$0.currentFillID==row.id || $0.history?.contains(where:{$0.fillID==row.id})==true}) else{return false}
        return rows?.contains(where:{$0.id==row.id && $0.hlID==row.hlID && $0.carrierID==nil})==true
    }

}
