import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CarrierHistoryEntry:Codable,Equatable {
    public let fillID:Int
    public let epoch:Int
    enum CodingKeys:String,CodingKey{case fillID="fill_id",epoch}
}
public struct CarrierReleaseProof:Codable,Equatable {
    public let operationID:String
    public let fillID:Int
    public let epoch:Int
    public let confirmedAt:String
    enum CodingKeys:String,CodingKey{case operationID="operation_id",fillID="fill_id",epoch,confirmedAt="confirmed_at"}
    public func matches(carrier:Carrier)->Bool {
        UUID(uuidString:operationID) != nil && fillID==carrier.currentFillID && epoch==carrier.epoch && !confirmedAt.isEmpty
    }
}
public enum RefillAction:String,Codable {case issuePack="issue_pack",confirmRelease="confirm_release",refill}
private func isHash64(_ s:String)->Bool {s.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
public enum RefillPolicy {
    static func shelf(_ row:SlotRow)->Bool {
        row.eligible && row.localManualSlot==nil && row.manualBambuSlot==nil && row.nativeFilamentID.map{$0>0}==true &&
        row.remainingWeight.map{$0.isFinite && $0>=0}==true && (row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF")
    }
    public static func canIssuePack(state:CarrierState,row:SlotRow)->Bool {
        guard state.canPilot,row.packageForm=="refill",row.carrierID==nil,row.carrierAssignBlocked != true,
              let weight=row.remainingWeight,weight>0,shelf(row),
              state.packs.allSatisfy({$0.fillID != row.id}),
              state.carriers.allSatisfy({$0.currentFillID != row.id && ($0.history?.allSatisfy{$0.fillID != row.id} == true)}),
              let current=state.rows?.first(where:{$0.id==row.id}),current.hlID==row.hlID,current.packageForm=="refill",current.carrierID==nil,current.remainingWeight==weight,shelf(current) else{return false}
        return true
    }
    public static func carrierScanMatches(endpoint:ServerEndpoint,carrier:Carrier,raw:String)->Bool {
        guard let url=CarrierNFCPolicy.verifiedURL(endpoint:endpoint,carrier:carrier,fresh:true,busy:false) else{return false}
        switch endpoint.classify(raw) {case .carrier(let id):return id==carrier.id && endpoint.carrierURL(id)==url;default:return false}
    }
    public static func packScanMatches(endpoint:ServerEndpoint,pack:RefillPack,raw:String)->Bool {
        guard let url=endpoint.packURL(pack.id),pack.label?.kind=="pack",pack.label?.labelID==pack.id,pack.label?.url==url.absoluteString,pack.label?.nfcURL==nil else{return false}
        switch endpoint.classify(raw){case .pack(let id):return id==pack.id;default:return false}
    }
    private static func currentCarrier(state:CarrierState,carrier:Carrier)->Carrier? {
        guard state.canPilot,let current=state.carriers.first(where:{$0.id==carrier.id}),current.active,carrier.active,
              current.epoch==carrier.epoch,current.currentFillID==carrier.currentFillID,
              let row=state.rows?.first(where:{$0.id==current.currentFillID}),shelf(row),row.remainingWeight==0,
              row.carrierID==current.id,row.carrierActive==true else{return nil}
        return current
    }
    public static func canRelease(state:CarrierState,carrier:Carrier,endpoint:ServerEndpoint,scan:String)->Bool {
        currentCarrier(state:state,carrier:carrier).map{carrierScanMatches(endpoint:endpoint,carrier:$0,raw:scan)} == true
    }
    public static func canRefill(state:CarrierState,carrier:Carrier,pack:RefillPack,endpoint:ServerEndpoint,carrierScan:String,packScan:String)->Bool {
        guard let current=currentCarrier(state:state,carrier:carrier),current.release?.matches(carrier:current)==true,
              carrierScanMatches(endpoint:endpoint,carrier:current,raw:carrierScan),
              let ready=state.packs.first(where:{$0.id==pack.id}),ready.state=="ready",pack.state=="ready",ready.fillID==pack.fillID,ready.fillID != current.currentFillID,
              ready.consumedCarrier==nil,ready.consumedEpoch==nil,packScanMatches(endpoint:endpoint,pack:ready,raw:packScan),
              let row=state.rows?.first(where:{$0.id==ready.fillID}),shelf(row),row.packageForm=="refill",row.carrierID==nil,
              let weight=row.remainingWeight,weight>0,state.carriers.allSatisfy({$0.currentFillID != row.id && ($0.history?.allSatisfy{$0.fillID != row.id} == true)}) else{return false}
        return true
    }
}
public struct RefillOperation:Codable,Equatable {
    public let action:RefillAction
    public let operationID:String
    public let revision:Int
    public let snapshotToken:String
    public let oldFillID:Int? 
    public let newFillID:Int?
    public let fillRef:String?
    public let carrierRef:String?
    public let packRef:String?
    public let epoch:Int?
    public let oldWeight:Double?
    public let newWeight:Double?
    public static func makeIssue(state:CarrierState,row:SlotRow,confirmed:Bool)->RefillOperation? {
        guard confirmed,RefillPolicy.canIssuePack(state:state,row:row),let r=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return RefillOperation(action:.issuePack,operationID:UUID().uuidString.lowercased(),revision:r,snapshotToken:token,oldFillID:nil,newFillID:row.id,fillRef:row.hlID,carrierRef:nil,packRef:nil,epoch:nil,oldWeight:nil,newWeight:row.remainingWeight)
    }
    public static func makeRelease(state:CarrierState,carrier:Carrier,endpoint:ServerEndpoint,scan:String,confirmed:Bool)->RefillOperation? {
        guard confirmed,RefillPolicy.canRelease(state:state,carrier:carrier,endpoint:endpoint,scan:scan),let r=state.revision,let token=state.carrierSnapshotToken else{return nil}
        return RefillOperation(action:.confirmRelease,operationID:UUID().uuidString.lowercased(),revision:r,snapshotToken:token,oldFillID:carrier.currentFillID,newFillID:nil,fillRef:nil,carrierRef:carrier.id,packRef:nil,epoch:carrier.epoch,oldWeight:0,newWeight:nil)
    }
    public static func makeRefill(state:CarrierState,carrier:Carrier,pack:RefillPack,endpoint:ServerEndpoint,carrierScan:String,packScan:String,confirmed:Bool)->RefillOperation? {
        guard confirmed,RefillPolicy.canRefill(state:state,carrier:carrier,pack:pack,endpoint:endpoint,carrierScan:carrierScan,packScan:packScan),let r=state.revision,let token=state.carrierSnapshotToken,
              let newWeight=state.rows?.first(where:{$0.id==pack.fillID})?.remainingWeight else{return nil}
        return RefillOperation(action:.refill,operationID:UUID().uuidString.lowercased(),revision:r,snapshotToken:token,oldFillID:carrier.currentFillID,newFillID:pack.fillID,fillRef:nil,carrierRef:carrier.id,packRef:pack.id,epoch:carrier.epoch,oldWeight:0,newWeight:newWeight)
    }
    public var valid:Bool {
        guard UUID(uuidString:operationID) != nil,operationID==operationID.lowercased(),revision>=0,isHash64(snapshotToken) else{return false}
        switch action {
        case .issuePack:
            guard let id=newFillID,id>0,let weight=newWeight,weight.isFinite,weight>0 else{return false}
            return fillRef=="HL-"+String(repeating:"0",count:max(0,6-String(id).count))+String(id) && oldFillID==nil && oldWeight==nil && carrierRef==nil && packRef==nil && epoch==nil
        case .confirmRelease:
            return oldFillID.map{$0>0}==true && oldWeight==0 && newFillID==nil && newWeight==nil && fillRef==nil && packRef==nil && carrierRef.map(ServerEndpoint.validCarrier)==true && epoch.map{$0>0 && $0<Int.max}==true
        case .refill:
            return oldFillID.map{$0>0}==true && oldWeight==0 && newFillID.map{$0>0}==true && oldFillID != newFillID && newWeight.map{$0.isFinite && $0>0}==true && fillRef==nil && carrierRef.map(ServerEndpoint.validCarrier)==true && packRef.map(ServerEndpoint.validPack)==true && epoch.map{$0>0 && $0<Int.max}==true
        }
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var body:[String:Any]=["operation_id":operationID,"revision":revision,"snapshot_token":snapshotToken]
        switch action {
        case .issuePack:body["fill_ref"]=fillRef!;body["physical_pack"]=true
        case .confirmRelease:body["carrier_ref"]=carrierRef!;body["expected_epoch"]=epoch!;body["expected_fill"]=oldFillID!;body["physical_empty_released"]=true
        case .refill:body["carrier_ref"]=carrierRef!;body["pack_ref"]=packRef!;body["expected_epoch"]=epoch!;body["expected_old_fill"]=oldFillID!;body["expected_new_fill"]=newFillID!;body["physical_swap"]=true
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
public struct RefillReceipt:Codable,Equatable {
    public let status:String
    public let reason:String?
    public let action:RefillAction?
    public let carrierID:String?
    public let packID:String?
    public let fillID:Int?
    public let currentFillID:Int?
    public let oldFillID:Int?
    public let newFillID:Int?
    public let epoch:Int?
    public let active:Bool?
    public let state:String?
    public let released:Bool?
    public let releaseEvent:String?
    public let label:CarrierLabel?
    public let revision:Int?
    public let fixture:Bool?
    public let nativeSync:String?
    public let usageSync:String?
    public let productionNativeChanged:Bool?
    public let weightChanged:Bool?
    public let rfidChanged:Bool?
    enum CodingKeys:String,CodingKey{case status,reason,action,epoch,active,state,released,label,revision,fixture;case carrierID="carrier_id",packID="pack_id",fillID="fill_id",currentFillID="current_fill_id",oldFillID="old_fill_id",newFillID="new_fill_id",releaseEvent="release_event",nativeSync="native_sync",usageSync="usage_sync",productionNativeChanged="production_native_changed",weightChanged="weight_changed",rfidChanged="rfid_changed"}
    public func matches(_ op:RefillOperation,endpoint:ServerEndpoint)->Bool {
        guard status=="CARRIER_SAVED",action==op.action,fixture==false,(revision ?? -1)>op.revision,nativeSync=="OFF",usageSync=="OFF",productionNativeChanged==false,weightChanged==false,rfidChanged==false else{return false}
        switch op.action {
        case .issuePack:
            guard let id=packID,let u=endpoint.packURL(id) else{return false}
            return fillID==op.newFillID && state=="ready" && label?.kind=="pack" && label?.labelID==id && label?.url==u.absoluteString && label?.nfcURL==nil
        case .confirmRelease:return carrierID==op.carrierRef && currentFillID==op.oldFillID && epoch==op.epoch && released==true && releaseEvent==op.operationID
        case .refill:
            guard let id=carrierID,let u=endpoint.carrierURL(id),let oldEpoch=op.epoch else{return false}
            return id==op.carrierRef && packID==op.packRef && oldFillID==op.oldFillID && newFillID==op.newFillID && currentFillID==op.newFillID && active==true && epoch==oldEpoch+1 &&
            label?.kind=="carrier" && label?.labelID==id && label?.url==u.absoluteString && label?.nfcURL==u.absoluteString
        }
    }
    public func readback(_ serverState:CarrierState,operation op:RefillOperation,endpoint:ServerEndpoint)->Bool {
        guard matches(op,endpoint:endpoint),serverState.errors==[],serverState.carrierErrors==[] else{return false}
        func weight(_ id:Int?,_ expected:Double?)->Bool {guard let id=id,let w=expected else{return false};return serverState.rows?.first(where:{$0.id==id})?.remainingWeight==w}
        switch op.action{
        case .issuePack:
            guard let p=serverState.packs.first(where:{$0.id==packID}),let u=endpoint.packURL(p.id) else{return false}
            return p.fillID==op.newFillID && p.state=="ready" && p.label?.url==u.absoluteString && p.label?.nfcURL==nil && p.consumedCarrier==nil && p.consumedEpoch==nil && weight(op.newFillID,op.newWeight)
        case .confirmRelease:
            guard let c=serverState.carriers.first(where:{$0.id==carrierID}),c.active,c.epoch==op.epoch,c.currentFillID==op.oldFillID,let release=c.release else{return false}
            return release.operationID==op.operationID && release.matches(carrier:c) && weight(op.oldFillID,op.oldWeight)
        case .refill:
            guard let c=serverState.carriers.first(where:{$0.id==carrierID}),let p=serverState.packs.first(where:{$0.id==packID}),
                  let u=endpoint.carrierURL(c.id),let oldEpoch=op.epoch else{return false}
            return c.active && c.currentFillID==op.newFillID && c.epoch==oldEpoch+1 && c.release==nil &&
            c.label?.url==u.absoluteString && c.label?.nfcURL==u.absoluteString &&
            c.history?.contains(where:{$0.fillID==op.oldFillID && $0.epoch==oldEpoch})==true &&
            c.history?.contains(where:{$0.fillID==op.newFillID && $0.epoch==oldEpoch+1})==true &&
            p.fillID==op.newFillID && p.state=="consumed" && p.consumedCarrier==c.id && p.consumedEpoch==c.epoch &&
            weight(op.oldFillID,op.oldWeight) && weight(op.newFillID,op.newWeight)
        }
    }
}
public struct PendingRefill:Codable,Identifiable,Equatable {
    public var matchedReceipt:RefillReceipt?=nil
    public var id:String{operation.operationID}
    public let origin:String
    public let serverID:String
    public let operation:RefillOperation
    public var status:MobileQueueStatus
    public var message:String?
}

/// A physical confirmation applies to the scanned holder generation, not a later fill of the same HC.
public struct RefillProofIdentity:Equatable {
    public let origin:String
    public let serverID:String
    public let carrierID:String
    public let epoch:Int
    public let fillID:Int
    public init?(origin:String,serverID:String?,carrierID:String,epoch:Int,fillID:Int) {
        guard ServerEndpoint(origin) != nil,let serverID,UUID(uuidString:serverID) != nil,
              ServerEndpoint.validCarrier(carrierID),epoch>0,fillID>0 else{return nil}
        self.origin=origin;self.serverID=serverID;self.carrierID=carrierID;self.epoch=epoch;self.fillID=fillID
    }
}
