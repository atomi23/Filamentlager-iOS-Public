import Foundation

/// Guided assignment only projects existing identities and the same exact legacy SlotOperation gates.
public enum PlacementPolicy {
    public static func resolvedSpool(_ scan:ScanValue,stock:[Spool],carriers:CarrierState?)->Int? {
        let id:Int?
        switch scan {
        case .spool(let sid):id=sid
        case .carrier(let ref):id=carriers?.carriers.first(where:{$0.id==ref})?.currentFillID
        case .pack,.product,.unrecognized:id=nil
        }
        guard let id=id,stock.contains(where:{$0.id==id && $0.archived != true}) else{return nil};return id
    }
    public static func currentLocalSlot(state:SlotState,spoolID:Int)->Slot? {
        guard let row=state.rows?.first(where:{$0.id==spoolID}),row.eligible,let local=row.localManualSlot else{return nil}
        return state.slots.first(where:{$0.slot==local && $0.printerID==1 && $0.protected==false && $0.status=="LOCAL_CONFIRMED" && $0.spoolID==spoolID})
    }
    public static func eligibleTargets(state:SlotState,spoolID:Int)->[Slot] {
        guard let row=state.rows?.first(where:{$0.id==spoolID}),row.assignable,!state.slots.contains(where:{$0.spoolID==spoolID}) else{return []}
        return state.slots.filter{slot in
            slot.printerID==1 && slot.spoolID==nil && slot.protected==false && SlotOperation.make(state:state,reference:row.reference,spoolID:spoolID,slot:slot.slot,action:.assign) != nil
        }
    }
    public static func ordinaryShelf(_ value:String)->Bool {
        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed==value && MobileEditOperation.validValue(value,field:.location) && !value.localizedCaseInsensitiveContains("Externe Zufuhr") && !value.localizedCaseInsensitiveContains("External") && !["A1","A2","A3","A4"].contains(value.uppercased())
    }
}
