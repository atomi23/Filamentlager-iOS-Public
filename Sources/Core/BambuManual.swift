import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct BambuManualSlot:Codable,Identifiable,Equatable {
    public var id:String{slot}
    public let slot:String
    public let status:String
    public let spoolID:Int?
    public let reason:String
    public let historicalOriginalSpoolID:Int?
    public let observedOriginalSpoolID:Int?
    enum CodingKeys:String,CodingKey{case slot,status,spoolID="spool_id",reason,historicalOriginalSpoolID="historical_original_spool_id",observedOriginalSpoolID="observed_original_spool_id"}
    public var display:String{slot=="EXT" ? "Bambu · externe Zufuhr":"Bambu AMS "+slot}
    public func statusText(fresh:Bool)->String {
        switch status {
        case "PROTECTED_ORIGINAL":return fresh ? "Automatisch erkannt – aktuelles Original":"Original zuletzt erkannt – erneut prüfen"
        case "MANUAL_CONFIRM_REQUIRED":return "Manuelle Bestätigung erforderlich"
        case "MANUALLY_CONFIRMED":return "Manuell zentral bestätigt"
        case "READY_MANUAL":return "Manuelle Zuordnung möglich"
        case "CONFLICT_HOLD":return "Konflikt – erneut prüfen"
        case "ORIGINAL_DETECTED_HOLD":return "Original erkannt, Identität nicht eindeutig"
        default:return "Nicht eindeutig – erneut prüfen"
        }
    }
}
public struct BambuManualState:Codable {
    public let schema:String
    public let revision:Int
    public let snapshotToken:String
    public let fixture:Bool
    public let nativeSync:String
    public let usageSync:String
    public let manualOnly:Bool
    public let writesEnabled:Bool
    public let writableSlots:[String]?
    public let slots:[BambuManualSlot]
    enum CodingKeys:String,CodingKey{case schema,revision,snapshotToken="snapshot_token",fixture,nativeSync="native_sync",usageSync="usage_sync",manualOnly="manual_only",writesEnabled="writes_enabled",writableSlots="writable_slots",slots}
    public var isV2:Bool{schema=="manual-bambu-placement-v2"}
    public var valid:Bool {
        guard (schema=="manual-bambu-placement-v1" || isV2),revision>=0,BambuManualOperation.hash(snapshotToken),!fixture,nativeSync=="OFF",usageSync=="OFF",manualOnly,slots.count==5,Set(slots.map(\.slot))==Set(["A1","A2","A3","A4","EXT"]) else{return false}
        if isV2 {
            guard let scope=writableSlots else{return false}
            if writesEnabled {guard scope.count==5,Set(scope)==Set(["A1","A2","A3","A4","EXT"]) else{return false}}
            else {guard scope.isEmpty else{return false}}
        }else if let scope=writableSlots {guard scope.count==2,Set(scope)==Set(["A1","EXT"]) else{return false}}
        var assigned=Set<Int>(),history=Set<Int>(),observed=Set<Int>()
        for s in slots {
            let statuses=["PROTECTED_ORIGINAL","READY_MANUAL","UNKNOWN_HOLD","MANUAL_CONFIRM_REQUIRED","MANUALLY_CONFIRMED","CONFLICT_HOLD"]+(isV2 ? ["ORIGINAL_DETECTED_HOLD"]:[])
            guard statuses.contains(s.status),s.spoolID.map({$0>0}) ?? true else{return false}
            if isV2 {
                if ["A2","A3","A4"].contains(s.slot){guard let h=s.historicalOriginalSpoolID,h>0,history.insert(h).inserted else{return false}}
                else{guard s.historicalOriginalSpoolID==nil else{return false}}
                if let original=s.observedOriginalSpoolID{guard s.slot != "EXT",original>0,observed.insert(original).inserted else{return false}}
                switch s.status {
                case "PROTECTED_ORIGINAL":guard let id=s.spoolID,id==s.observedOriginalSpoolID,s.slot != "EXT" else{return false}
                case "MANUALLY_CONFIRMED":guard s.spoolID != nil,s.observedOriginalSpoolID==nil else{return false}
                case "CONFLICT_HOLD":guard let own=s.spoolID,s.observedOriginalSpoolID != own else{return false}
                case "MANUAL_CONFIRM_REQUIRED":guard s.slot != "EXT",s.spoolID==nil,s.observedOriginalSpoolID==nil else{return false}
                case "READY_MANUAL":guard s.slot=="EXT",s.spoolID==nil,s.observedOriginalSpoolID==nil else{return false}
                default:guard s.spoolID==nil,s.observedOriginalSpoolID==nil else{return false}
                }
            }else{
                if s.status=="READY_MANUAL" && s.spoolID != nil{return false}
                if s.status=="MANUAL_CONFIRM_REQUIRED" && (s.slot != "A1" || s.spoolID != nil || writableSlots?.contains("A1") != true){return false}
            }
            if s.status=="MANUALLY_CONFIRMED" || (isV2 && s.status=="CONFLICT_HOLD") {guard let id=s.spoolID,assigned.insert(id).inserted else{return false}}
        }
        return !isV2 || assigned.isDisjoint(with:observed)
    }
    public func permits(_ slot:String)->Bool {
        guard valid,writesEnabled else{return false}
        if let scope=writableSlots{return scope.contains(slot)}
        return !isV2 && slot=="EXT"
    }
}
public enum BambuManualAction:String,Codable{case assign,release}
public enum BambuManualPolicy {
    private static func base(_ row:SlotRow)->Bool {
        !row.archived && !row.rfidProtected && row.nativeBambuTagged != true && row.nativeFilamentID.map{$0>0}==true && row.remainingWeight.map{$0.isFinite && $0>=0}==true && row.localManualSlot==nil && row.nativePrinterID==nil && !row.possiblyDeviceLocation && (row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF") && (row.carrierActive==true || (row.carrierID==nil && row.packageForm != "refill"))
    }
    public static func fullyReconciled(_ central:SlotState)->Bool {
        guard central.canSave,central.writerDisplay == .active,let w=central.nativeWriter,w.pendingAssign==[],w.pendingRelease==[],w.observedRevision==central.revision else{return false}
        return true
    }
    public static func targets(state:BambuManualState,central:SlotState,spoolID:Int)->[BambuManualSlot] {
        guard state.valid,state.writesEnabled,fullyReconciled(central),let row=central.rows?.first(where:{$0.id==spoolID}),base(row),row.manualBambuSlot==nil,row.carrierAssignBlocked != true,!central.slots.contains(where:{$0.spoolID==spoolID}),!state.slots.contains(where:{$0.spoolID==spoolID}) else{return []}
        return state.slots.filter{slot in state.permits(slot.slot) && slot.spoolID==nil && (slot.slot != "EXT" ? slot.status=="MANUAL_CONFIRM_REQUIRED":slot.status=="READY_MANUAL")}
    }
    public static func canRelease(state:BambuManualState,central:SlotState,spoolID:Int,slot:String)->Bool {
        guard state.valid,state.permits(slot),fullyReconciled(central),let row=central.rows?.first(where:{$0.id==spoolID}),base(row),row.manualBambuSlot==slot,!central.slots.contains(where:{$0.printerID==1 && $0.spoolID==spoolID}) else{return false}
        return state.slots.contains{$0.slot==slot && $0.status=="MANUALLY_CONFIRMED" && $0.spoolID==spoolID}
    }
    public static func canReplaceOriginal(state:BambuManualState,central:SlotState,spoolID:Int,slot:String,originalID:Int)->Bool {
        guard state.isV2,state.permits(slot),slot != "EXT",fullyReconciled(central),let row=central.rows?.first(where:{$0.id==spoolID}),base(row),row.manualBambuSlot==slot,!central.slots.contains(where:{$0.printerID==1 && $0.spoolID==spoolID}),originalID>0,originalID != spoolID,central.rows?.contains(where:{$0.id==originalID && !$0.archived})==true else{return false}
        return state.slots.contains{$0.slot==slot && $0.status=="CONFLICT_HOLD" && $0.spoolID==spoolID && $0.observedOriginalSpoolID==originalID}
    }
    public static func manualLocation(state:BambuManualState?,central:SlotState?,spoolID:Int)->BambuManualSlot? {
        guard let state=state,state.valid,let central=central,central.errors==[],let row=central.rows?.first(where:{$0.id==spoolID}),let key=row.manualBambuSlot else{return nil}
        return state.slots.first{$0.slot==key && $0.status=="MANUALLY_CONFIRMED" && $0.spoolID==spoolID}
    }
    public static func manualConflict(state:BambuManualState?,central:SlotState?,spoolID:Int)->BambuManualSlot? {
        guard let state=state,state.valid,state.isV2,let central=central,central.errors==[],let key=central.rows?.first(where:{$0.id==spoolID})?.manualBambuSlot else{return nil}
        return state.slots.first{$0.slot==key && $0.status=="CONFLICT_HOLD" && $0.spoolID==spoolID}
    }
    public static func observedOriginal(state:BambuManualState?,spoolID:Int)->BambuManualSlot? {
        guard let state=state,state.valid else{return nil}
        if !state.isV2{return state.slots.first{$0.status=="PROTECTED_ORIGINAL" && $0.spoolID==spoolID}}
        return state.slots.first{$0.observedOriginalSpoolID==spoolID && ($0.status=="PROTECTED_ORIGINAL" || $0.status=="CONFLICT_HOLD")}
    }
}
public struct BambuManualOperation:Codable,Equatable {
    public let operationID:String
    public let snapshotToken:String
    public let revision:Int
    public let action:BambuManualAction
    public let slot:String
    public let spoolRef:String
    public let physicallyConfirmed:Bool
    public let ownNonOriginalConfirmed:Bool
    public let physicalSlotClearConfirmed:Bool?
    public let historicalOriginalSpoolID:Int?
    public let historicOriginalNotInSlotConfirmed:Bool?
    public let replacementOriginalSpoolID:Int?
    public let originalReplacementConfirmed:Bool?
    // Persisted route pin only; not part of either strict server payload.
    public let apiVersion:Int?
    enum CodingKeys:String,CodingKey{case operationID="operation_id",snapshotToken="snapshot_token",revision,action,slot,spoolRef="spool_ref",physicallyConfirmed="physically_confirmed",ownNonOriginalConfirmed="own_non_original_confirmed",physicalSlotClearConfirmed="physical_slot_clear_confirmed",historicalOriginalSpoolID="historical_original_spool_id",historicOriginalNotInSlotConfirmed="historic_original_not_in_slot_confirmed",replacementOriginalSpoolID="replacement_original_spool_id",originalReplacementConfirmed="original_replacement_confirmed",apiVersion="api_version"}
    static func hash(_ x:String)->Bool{x.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
    public var routeVersion:Int{apiVersion ?? 1}
    public var valid:Bool {
        guard [1,2].contains(routeVersion),UUID(uuidString:operationID) != nil,operationID==operationID.lowercased(),Self.hash(snapshotToken),revision>=0,(ServerEndpoint.validCarrier(spoolRef) || spoolRef.range(of:#"^HL-[0-9]{6,12}$"#,options:.regularExpression) != nil),physicallyConfirmed,ownNonOriginalConfirmed else{return false}
        let allowed=routeVersion==2 ? ["A1","A2","A3","A4","EXT"]:["A1","EXT"]
        guard allowed.contains(slot),(slot=="EXT" ? physicalSlotClearConfirmed==nil:physicalSlotClearConfirmed==true) else{return false}
        let historicalRequired=routeVersion==2 && action == .assign && ["A2","A3","A4"].contains(slot)
        if historicalRequired{guard historicalOriginalSpoolID.map({$0>0})==true,historicOriginalNotInSlotConfirmed==true else{return false}}
        else{guard historicalOriginalSpoolID==nil,historicOriginalNotInSlotConfirmed==nil else{return false}}
        if let original=replacementOriginalSpoolID{return routeVersion==2 && action == .release && slot != "EXT" && original>0 && originalReplacementConfirmed==true}
        return originalReplacementConfirmed==nil
    }
    public static func make(state:BambuManualState,central:SlotState,spoolID:Int,slot:String,action:BambuManualAction,confirmed:Bool,slotClearConfirmed:Bool=false,historicalConfirmed:Bool=false,replacementOriginalID:Int?=nil,replacementConfirmed:Bool=false)->BambuManualOperation? {
        guard confirmed,state.permits(slot),(slot=="EXT" ? !slotClearConfirmed:slotClearConfirmed),let row=central.rows?.first(where:{$0.id==spoolID}) else{return nil}
        let historicalRequired=state.isV2 && action == .assign && ["A2","A3","A4"].contains(slot)
        let historical=historicalRequired ? state.slots.first(where:{$0.slot==slot})?.historicalOriginalSpoolID:nil
        guard historicalRequired ? (historical != nil && historicalConfirmed):!historicalConfirmed else{return nil}
        if action == .assign {guard replacementOriginalID==nil,!replacementConfirmed,BambuManualPolicy.targets(state:state,central:central,spoolID:spoolID).contains(where:{$0.slot==slot}) else{return nil}}
        else if let replacement=replacementOriginalID {guard replacementConfirmed,BambuManualPolicy.canReplaceOriginal(state:state,central:central,spoolID:spoolID,slot:slot,originalID:replacement) else{return nil}}
        else{guard !replacementConfirmed,BambuManualPolicy.canRelease(state:state,central:central,spoolID:spoolID,slot:slot) else{return nil}}
        let result=BambuManualOperation(operationID:UUID().uuidString.lowercased(),snapshotToken:state.snapshotToken,revision:state.revision,action:action,slot:slot,spoolRef:row.reference,physicallyConfirmed:true,ownNonOriginalConfirmed:true,physicalSlotClearConfirmed:slot=="EXT" ? nil:true,historicalOriginalSpoolID:historical,historicOriginalNotInSlotConfirmed:historicalRequired ? true:nil,replacementOriginalSpoolID:replacementOriginalID,originalReplacementConfirmed:replacementOriginalID != nil ? true:nil,apiVersion:state.isV2 ? 2:nil)
        return result.valid ? result:nil
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        let path=routeVersion==2 ? "/slots/bambu-manual/api/v2/placement":"/slots/bambu-manual/api/placement"
        var request=URLRequest(url:endpoint.url(path));request.httpMethod="POST";request.setValue("application/json",forHTTPHeaderField:"Content-Type");request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");request.setValue("1",forHTTPHeaderField:"X-Bambu-Manual")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        guard var payload=try JSONSerialization.jsonObject(with:encoder.encode(self)) as? [String:Any] else{throw APIError.invalidData}
        payload.removeValue(forKey:"api_version");request.httpBody=try JSONSerialization.data(withJSONObject:payload,options:.sortedKeys);return request
    }
}
public struct BambuManualReceipt:Codable,Equatable {
    public let status:String
    public let operationID:String?
    public let action:BambuManualAction?
    public let spoolID:Int?
    public let slot:String?
    public let revision:Int?
    public let nativeSync:String?
    public let usageSync:String?
    public let nativeChanged:Bool?
    public let weightChanged:Bool?
    public let fixture:Bool?
    public let replayed:Bool?
    public let reason:String?
    public let replacementOriginalSpoolID:Int?
    public let originalReplacementObservation:String?
    enum CodingKeys:String,CodingKey{case status,operationID="operation_id",action,spoolID="spool_id",slot,revision,nativeSync="native_sync",usageSync="usage_sync",nativeChanged="native_changed",weightChanged="weight_changed",fixture,replayed,reason,replacementOriginalSpoolID="replacement_original_spool_id",originalReplacementObservation="original_replacement_observation"}
    public func matches(_ op:BambuManualOperation,spool:Int)->Bool{status=="CENTRAL_BAMBU_MANUAL_SAVED" && operationID==op.operationID && action==op.action && spoolID==spool && slot==op.slot && revision.map({$0>op.revision})==true && nativeSync=="OFF" && usageSync=="OFF" && nativeChanged==false && weightChanged==false && fixture==false && replayed != nil && replacementMatches(op)}
    private func replacementMatches(_ op:BambuManualOperation)->Bool {
        if let expected=op.replacementOriginalSpoolID{return replacementOriginalSpoolID==expected && originalReplacementObservation.map(BambuManualOperation.hash)==true}
        return replacementOriginalSpoolID==nil && originalReplacementObservation==nil
    }
    public func readback(_ state:BambuManualState,central:SlotState,operation op:BambuManualOperation,spool:Int)->Bool {
        guard matches(op,spool:spool),state.valid,(op.routeVersion==1 || state.isV2),let rev=revision,state.revision>=rev,central.errors==[],let head=state.slots.first(where:{$0.slot==op.slot}),let row=central.rows?.first(where:{$0.id==spool}),!row.archived,!row.rfidProtected else{return false}
        if op.action == .assign{return head.status=="MANUALLY_CONFIRMED" && head.spoolID==spool && row.manualBambuSlot==op.slot && row.localManualSlot==nil}
        if let original=op.replacementOriginalSpoolID{return state.isV2 && head.status=="PROTECTED_ORIGINAL" && head.spoolID==original && head.observedOriginalSpoolID==original && row.manualBambuSlot==nil && !state.slots.contains(where:{$0.spoolID==spool && ($0.status=="MANUALLY_CONFIRMED" || $0.status=="CONFLICT_HOLD")})}
        let releaseStatuses=op.slot != "EXT" ? ["MANUAL_CONFIRM_REQUIRED","UNKNOWN_HOLD"]:["READY_MANUAL","UNKNOWN_HOLD"]
        return head.spoolID==nil && releaseStatuses.contains(head.status) && row.manualBambuSlot==nil && !state.slots.contains(where:{$0.spoolID==spool && $0.status=="MANUALLY_CONFIRMED"})
    }
}
public struct PendingBambuManual:Codable,Identifiable,Equatable {
    public var matchedReceipt:BambuManualReceipt?=nil
    public var id:String{operation.operationID}
    public let origin:String
    public let serverID:String
    public let spoolID:Int
    public let operation:BambuManualOperation
    public var status:MobileQueueStatus
    public var message:String?
}
