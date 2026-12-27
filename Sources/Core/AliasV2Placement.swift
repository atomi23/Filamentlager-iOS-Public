import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Versioned alias transport only. No fallback to legacy mutation URLs or automatic replay.
private let aliasPlacementPrefix="/slots/carriers/api/v2/alias/"
private func aliasHash(_ s:String)->Bool {s.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
private func aliasUUID(_ s:String)->Bool {UUID(uuidString:s) != nil && s==s.lowercased()}

public struct AliasV2PlacementProjection:Decodable {
    public struct Row:Decodable {
        public let carrierID:String,stableCarrierID:String?,labelID:String?,status:String?,stageOp:String?
        public let generation:Int?,fillID:Int,epoch:Int,active:Bool,label:CarrierLabel?
        enum CodingKeys:String,CodingKey{case carrierID="carrier_id",stableCarrierID="stable_carrier_id",labelID="label_id",status="alias_status",stageOp="stage_op",generation="label_generation",fillID="current_fill_id",epoch,active,label}
    }
    public let schema:String,serverID:String,enabled:Bool,fixtureOnly:Bool
    public let slots:SlotState,carrierState:CarrierState,aliasRows:[Row]
    enum CodingKeys:String,CodingKey{case schema,serverID="server_id",enabled,fixtureOnly="fixture_only",aliasRows="carriers"}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        schema=try c.decode(String.self,forKey:.schema);serverID=try c.decode(String.self,forKey:.serverID)
        enabled=try c.decode(Bool.self,forKey:.enabled);fixtureOnly=try c.decode(Bool.self,forKey:.fixtureOnly)
        aliasRows=try c.decode([Row].self,forKey:.aliasRows);slots=try SlotState(from:decoder);carrierState=try CarrierState(from:decoder)
    }
    public func permits(_ capability:AliasReplacementCapability,serverID expected:String)->Bool {
        schema=="hc-alias-central-v2" && enabled && !fixtureOnly && serverID==expected && capability.permits(expectedServerID:expected) &&
        slots.canSave && slots.writerDisplay == .active && carrierState.canPilot && carrierState.revision==slots.revision &&
        aliasRows.count==carrierState.carriers.count && Set(aliasRows.map(\.carrierID)).count==aliasRows.count &&
        Set(aliasRows.map(\.fillID)).count==aliasRows.count && Set(aliasRows.compactMap(\.labelID)).count==aliasRows.compactMap(\.labelID).count
    }
    public static func request(endpoint ep:ServerEndpoint)->URLRequest {
        var r=URLRequest(url:ep.url(aliasPlacementPrefix+"state"));r.setValue("application/json",forHTTPHeaderField:"Accept");r.cachePolicy = .reloadIgnoringLocalCacheData;return r
    }
    public func exact(_ pin:AliasV2PlacementPin,endpoint ep:ServerEndpoint,fillID:Int?=nil,epoch:Int?=nil)->Bool {
        let fill=fillID ?? pin.fillID,e=epoch ?? pin.epoch
        guard pin.valid(endpoint:ep),serverID==pin.serverID,schema=="hc-alias-central-v2",enabled,!fixtureOnly,
              slots.canSave,carrierState.canPilot,carrierState.revision==slots.revision,
              aliasRows.filter({$0.carrierID==pin.stableCarrierID || $0.stableCarrierID==pin.stableCarrierID || $0.labelID==pin.labelID || $0.fillID==fill}).count==1,
              let row=aliasRows.first(where:{$0.carrierID==pin.stableCarrierID}),row.status=="CURRENT",row.stageOp==nil,
              row.stableCarrierID==pin.stableCarrierID,row.labelID==pin.labelID,row.generation==pin.generation,row.fillID==fill,row.epoch==e,row.active,
              row.label?.kind=="carrier",row.label?.labelID==pin.labelID,row.label?.url==pin.canonicalURL,row.label?.nfcURL==pin.canonicalURL,
              let physical=slots.rows?.filter({$0.id==fill}),physical.count==1,let f=physical.first,f.carrierID==pin.stableCarrierID,f.carrierActive==true,
              !f.archived,!f.rfidProtected,f.nativeBambuTagged==false,
              carrierState.carriers.filter({$0.id==pin.stableCarrierID && $0.currentFillID==fill && $0.epoch==e && $0.active}).count==1 else{return false}
        return true
    }
}

/// Read-only status, not a physical identity pin or authorization to mutate a slot.
public struct AliasKnownPlacement:Equatable {
    public enum Kind:Equatable{case bambu,wonderMaker}
    public let kind:Kind
    public let origin:String
    public let serverID:String
    public let stableCarrierID:String
    public let revision:Int
    public let slot:String
    public let fillID:Int
    public let labelID:String
    public let generation:Int
    public let epoch:Int
    public var display:String {
        switch kind {
        case .bambu:return slot=="EXT" ? "Bambu - externe Zufuhr":"Bambu AMS "+slot
        case .wonderMaker:
            if let head=Int(slot.dropFirst()),head>=0,head<Int.max{return "WonderMaker - Kopf "+String(head+1)}
            return "WonderMaker - "+slot
        }
    }
}
public enum AliasKnownPlacementPolicy {
    public static func current(projection:AliasV2PlacementProjection,capability:AliasReplacementCapability,bambu:BambuManualState,endpoint ep:ServerEndpoint,serverID:String,fillID:Int,expected:AliasReplacementIdentity?=nil,fresh:Bool,pending:Bool)->AliasKnownPlacement? {
        guard fresh,!pending,projection.permits(capability,serverID:serverID),bambu.valid,bambu.isV2,bambu.revision==projection.slots.revision,
              BambuManualPolicy.fullyReconciled(projection.slots),
              let row=projection.aliasRows.first(where:{$0.fillID==fillID}),row.status=="CURRENT",row.active,row.stageOp==nil,
              let label=row.labelID,let stable=row.stableCarrierID,let generation=row.generation,let url=ep.carrierURL(label),
              let carrier=projection.carrierState.carriers.first(where:{$0.currentFillID==fillID}),carrier.attachmentStatus=="PERMANENT",
              expected.map({$0.valid && $0.mode == .unpackReplace && $0.serverID==serverID && $0.fillID==fillID && $0.newLabelID==label && $0.stableCarrierID==stable && $0.epoch==row.epoch && $0.generation+1==generation}) ?? true else{return nil}
        let identity=AliasV2PlacementPin(origin:ep.origin.absoluteString,serverID:serverID,stableCarrierID:stable,labelID:label,canonicalURL:url.absoluteString,generation:generation,fillID:fillID,epoch:row.epoch)
        guard projection.exact(identity,endpoint:ep),let physical=projection.slots.rows?.first(where:{$0.id==fillID}),physical.eligible,physical.nativeBambuTagged==false else{return nil}
        let kind:AliasKnownPlacement.Kind,slot:String
        if let local=physical.localManualSlot {
            let heads=projection.slots.slots.filter{$0.spoolID==fillID}
            guard physical.manualBambuSlot==nil,physical.nativeDBProjectionStatus=="VERIFIED",let gate=physical.nativeDBConfirmedGate,gate>=0,gate<Int.max,local=="T"+String(gate),
                  heads.count==1,let head=heads.first,head.slot==local,head.printerID==1,head.protected==false,head.status=="LOCAL_CONFIRMED",head.nativeDBProjectionStatus=="VERIFIED",
                  !bambu.slots.contains(where:{$0.spoolID==fillID || $0.observedOriginalSpoolID==fillID}) else{return nil}
            kind = .wonderMaker;slot=local
        }else{
            guard let manual=physical.manualBambuSlot,physical.nativeDBProjectionStatus==nil || physical.nativeDBProjectionStatus=="OFF",
                  !projection.slots.slots.contains(where:{$0.spoolID==fillID}),
                  bambu.slots.filter({$0.spoolID==fillID}).count==1,bambu.slots.contains(where:{$0.slot==manual && $0.spoolID==fillID && $0.status=="MANUALLY_CONFIRMED" && $0.observedOriginalSpoolID==nil}) else{return nil}
            kind = .bambu;slot=manual
        }
        return AliasKnownPlacement(kind:kind,origin:ep.origin.absoluteString,serverID:serverID,stableCarrierID:stable,revision:projection.slots.revision,slot:slot,fillID:fillID,labelID:label,generation:generation,epoch:row.epoch)
    }
}
public enum AliasPlacementNFCPolicy {
    public static func accepts(expected:UUID?,observed:UUID,reading:Bool,background:Bool,sameServer:Bool)->Bool {
        reading && !background && sameServer && expected==observed
    }
}
/// Read-only scan outcome; distinguish a mismatched physical URI from a server or ownership hold.
public enum AliasPlacementScanResult:Equatable {
    case ready(AliasV2PlacementPin),wrongPhysicalCode,notCurrent,serverUnavailable,projectionHold
    public var pin:AliasV2PlacementPin?{if case .ready(let p)=self{return p};return nil}
    public static func evaluate(projection:AliasV2PlacementProjection,lookup:AliasReplacementLabel,capability:AliasReplacementCapability,endpoint ep:ServerEndpoint,expectedServerID:String,expectedFill:Int,verifiedPhysicalURI:String,fresh:Bool)->Self {
        guard fresh,projection.permits(capability,serverID:expectedServerID),lookup.schema=="hc-label-replacement-core-v1",lookup.serverID==expectedServerID,lookup.enabled==true,lookup.fixtureOnly==false else{return .serverUnavailable}
        guard let url=ep.carrierURL(lookup.labelID),url.absoluteString==verifiedPhysicalURI else{return .wrongPhysicalCode}
        guard lookup.status=="CURRENT",lookup.active==true,lookup.attachmentStatus=="PERMANENT",lookup.stageOp==nil,lookup.fillID==expectedFill else{return .notCurrent}
        guard let pin=AliasV2PlacementPin.make(projection:projection,lookup:lookup,capability:capability,endpoint:ep,expectedServerID:expectedServerID,verifiedQR:verifiedPhysicalURI,fresh:fresh),pin.fillID==expectedFill else{return .projectionHold}
        return .ready(pin)
    }
}

/// Construct only from separate fresh lookup (not typed/retired ID) and authoritative versioned state.
public struct AliasV2PlacementPin:Codable,Equatable {
    public let origin:String,serverID:String,stableCarrierID:String,labelID:String,canonicalURL:String
    public let generation:Int,fillID:Int,epoch:Int
    public static func make(projection:AliasV2PlacementProjection,lookup:AliasReplacementLabel,capability:AliasReplacementCapability,endpoint ep:ServerEndpoint,expectedServerID:String,verifiedQR:String,fresh:Bool)->AliasV2PlacementPin? {
        guard fresh,projection.permits(capability,serverID:expectedServerID),lookup.schema=="hc-label-replacement-core-v1",lookup.serverID==expectedServerID,
              lookup.status=="CURRENT",lookup.active==true,lookup.attachmentStatus=="PERMANENT",lookup.stageOp==nil,
              let stable=lookup.stableCarrierID,let generation=lookup.generation,generation>1,let fill=lookup.fillID,let epoch=lookup.epoch,
              let url=ep.carrierURL(lookup.labelID),verifiedQR==url.absoluteString else{return nil}
        let pin=AliasV2PlacementPin(origin:ep.origin.absoluteString,serverID:expectedServerID,stableCarrierID:stable,labelID:lookup.labelID,canonicalURL:url.absoluteString,generation:generation,fillID:fill,epoch:epoch)
        return projection.exact(pin,endpoint:ep) ? pin:nil
    }
    public func valid(endpoint ep:ServerEndpoint)->Bool {
        origin==ep.origin.absoluteString && ep.origin.scheme=="https" && UUID(uuidString:serverID) != nil && ServerEndpoint.validCarrier(stableCarrierID) && ServerEndpoint.validCarrier(labelID) && stableCarrierID != labelID && generation>1 && generation<Int.max && fillID>0 && epoch>0 && epoch<Int.max && ep.carrierURL(labelID)?.absoluteString==canonicalURL
    }
}

public struct AliasV2PlacementOperation:Codable,Equatable,Identifiable {
    public enum Route:String,Codable{case slot,bambu,confirmRelease="confirm_release",refill}
    public let route:Route,pin:AliasV2PlacementPin
    public let slot:SlotOperation?,bambu:BambuManualOperation?,refill:RefillOperation?
    public var id:String{slot?.operationID ?? bambu?.operationID ?? refill?.operationID ?? ""}
    public var revision:Int{slot?.revision ?? bambu?.revision ?? refill?.revision ?? -1}
    private static func admitted(_ pin:AliasV2PlacementPin,_ p:AliasV2PlacementProjection,_ cap:AliasReplacementCapability,_ ep:ServerEndpoint,_ fresh:Bool,_ confirmed:Bool)->Bool {
        fresh && confirmed && p.permits(cap,serverID:pin.serverID) && p.exact(pin,endpoint:ep) && BambuManualPolicy.fullyReconciled(p.slots)
    }
    public static func makeSlot(pin:AliasV2PlacementPin,projection p:AliasV2PlacementProjection,capability cap:AliasReplacementCapability,endpoint ep:ServerEndpoint,slot:String,action:SlotAction,fresh:Bool,confirmed:Bool)->AliasV2PlacementOperation? {
        guard admitted(pin,p,cap,ep,fresh,confirmed),let row=p.slots.rows?.first(where:{$0.id==pin.fillID}),row.reference==pin.stableCarrierID,
              action == .release || (row.remainingWeight.map{$0.isFinite && $0>0}==true),
              let op=SlotOperation.make(state:p.slots,reference:pin.stableCarrierID,spoolID:pin.fillID,slot:slot,action:action) else{return nil}
        return Self(route:.slot,pin:pin,slot:op,bambu:nil,refill:nil)
    }
    public static func makeBambu(pin:AliasV2PlacementPin,projection p:AliasV2PlacementProjection,bambuState:BambuManualState,capability cap:AliasReplacementCapability,endpoint ep:ServerEndpoint,slot:String,action:BambuManualAction,fresh:Bool,confirmed:Bool,slotClearConfirmed:Bool,historicalConfirmed:Bool=false,replacementOriginalID:Int?=nil,replacementConfirmed:Bool=false)->AliasV2PlacementOperation? {
        guard admitted(pin,p,cap,ep,fresh,confirmed),bambuState.isV2,bambuState.revision==p.slots.revision,
              let row=p.slots.rows?.first(where:{$0.id==pin.fillID}),row.reference==pin.stableCarrierID,action == .release || row.remainingWeight.map({$0.isFinite && $0>0})==true,
              let op=BambuManualOperation.make(state:bambuState,central:p.slots,spoolID:pin.fillID,slot:slot,action:action,confirmed:confirmed,slotClearConfirmed:slotClearConfirmed,historicalConfirmed:historicalConfirmed,replacementOriginalID:replacementOriginalID,replacementConfirmed:replacementConfirmed) else{return nil}
        return Self(route:.bambu,pin:pin,slot:nil,bambu:op,refill:nil)
    }
    /// A refill is never a new HL/HC creation. Existing complete reusable-role confirmation is required by caller.
    public static func makeRefill(pin:AliasV2PlacementPin,projection p:AliasV2PlacementProjection,capability cap:AliasReplacementCapability,endpoint ep:ServerEndpoint,carrierQR:String,packID:String?=nil,packQR:String?=nil,fresh:Bool,confirmed:Bool,confirmedReusable:Bool)->AliasV2PlacementOperation? {
        guard admitted(pin,p,cap,ep,fresh,confirmed),confirmedReusable,carrierQR==pin.canonicalURL,
              let carrier=p.carrierState.carriers.first(where:{$0.id==pin.stableCarrierID}),let rows=p.carrierState.rows,
              let old=rows.first(where:{$0.id==pin.fillID}),old.carrierID==pin.stableCarrierID,RefillPolicy.shelf(old),old.remainingWeight==0,
              let revision=p.carrierState.revision,let token=p.carrierState.carrierSnapshotToken,aliasHash(token) else{return nil}
        let op:RefillOperation,route:Route
        if let packID {
            guard let packURL=ep.packURL(packID),packQR==packURL.absoluteString,carrier.release?.matches(carrier:carrier)==true,
                  p.carrierState.packs.filter({$0.id==packID}).count==1,let pack=p.carrierState.packs.first(where:{$0.id==packID}),pack.state=="ready",pack.fillID != pin.fillID,
                  pack.consumedCarrier==nil,pack.consumedEpoch==nil,pack.label?.kind=="pack",pack.label?.labelID==packID,pack.label?.url==packURL.absoluteString,pack.label?.nfcURL==nil,
                  let row=rows.first(where:{$0.id==pack.fillID}),RefillPolicy.shelf(row),row.packageForm=="refill",row.carrierID==nil,row.carrierAssignBlocked==true,
                  let weight=row.remainingWeight,weight.isFinite,weight>0,
                  p.carrierState.carriers.allSatisfy({$0.currentFillID != row.id && ($0.history?.allSatisfy{$0.fillID != row.id} == true)}) else{return nil}
            route = .refill;op=RefillOperation(action:.refill,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,oldFillID:pin.fillID,newFillID:pack.fillID,fillRef:nil,carrierRef:pin.stableCarrierID,packRef:packID,epoch:pin.epoch,oldWeight:0,newWeight:weight)
        }else{
            guard packQR==nil,carrier.release==nil else{return nil}
            route = .confirmRelease;op=RefillOperation(action:.confirmRelease,operationID:UUID().uuidString.lowercased(),revision:revision,snapshotToken:token,oldFillID:pin.fillID,newFillID:nil,fillRef:nil,carrierRef:pin.stableCarrierID,packRef:nil,epoch:pin.epoch,oldWeight:0,newWeight:nil)
        }
        return op.valid ? Self(route:route,pin:pin,slot:nil,bambu:nil,refill:op):nil
    }
    public func postRequest(endpoint ep:ServerEndpoint,capability:AliasReplacementCapability,verifiedServerID:String,matchedReceipt:Bool)throws->URLRequest {
        guard !matchedReceipt,pin.valid(endpoint:ep),verifiedServerID==pin.serverID,capability.permits(expectedServerID:verifiedServerID),aliasUUID(id),revision>=0 else{throw APIError.invalidData}
        let legacy:URLRequest,key:String
        switch route {
        case .slot:
            guard let op=slot,bambu==nil,refill==nil,op.spoolRef==pin.stableCarrierID else{throw APIError.invalidData};legacy=try op.request(endpoint:ep);key="spool_ref"
        case .bambu:
            guard let op=bambu,slot==nil,refill==nil,op.routeVersion==2,op.spoolRef==pin.stableCarrierID else{throw APIError.invalidData};legacy=try op.request(endpoint:ep);key="spool_ref"
        case .confirmRelease,.refill:
            guard let op=refill,slot==nil,bambu==nil,op.carrierRef==pin.stableCarrierID,op.oldFillID==pin.fillID,op.epoch==pin.epoch,
                  (route == .confirmRelease ? op.action == .confirmRelease:op.action == .refill) else{throw APIError.invalidData}
            legacy=try op.request(endpoint:ep);key="carrier_ref"
        }
        guard let data=legacy.httpBody,var body=try JSONSerialization.jsonObject(with:data) as? [String:Any],body[key] as? String==pin.stableCarrierID else{throw APIError.invalidData}
        body[key]=pin.canonicalURL;body["server_id"]=pin.serverID;body["expected_stable_carrier_id"]=pin.stableCarrierID;body["expected_alias_generation"]=pin.generation;body["expected_fill_id"]=pin.fillID;body["expected_carrier_epoch"]=pin.epoch
        var r=URLRequest(url:ep.url(aliasPlacementPrefix+route.rawValue));r.httpMethod="POST";r.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.setValue("1",forHTTPHeaderField:"X-Carrier-Alias-Pilot");r.httpBody=try JSONSerialization.data(withJSONObject:body,options:.sortedKeys);return r
    }
    public func receiptRequest(endpoint ep:ServerEndpoint,verifiedServerID:String)throws->URLRequest {
        guard pin.valid(endpoint:ep),verifiedServerID==pin.serverID,aliasUUID(id) else{throw APIError.invalidData}
        var r=URLRequest(url:ep.url(aliasPlacementPrefix+"mutation-receipt/"+id));r.setValue("application/json",forHTTPHeaderField:"Accept");r.cachePolicy = .reloadIgnoringLocalCacheData;return r
    }
}

public struct AliasV2PlacementReceipt:Decodable {
    public let status:String,stableCarrierID:String?,labelID:String?,generation:Int?
    public let slot:SlotReceipt?,bambu:BambuManualReceipt?,refill:RefillReceipt?
    enum CodingKeys:String,CodingKey{case status,stableCarrierID="stable_carrier_id",labelID="label_id",generation="label_generation"}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self);status=try c.decode(String.self,forKey:.status)
        stableCarrierID=try c.decodeIfPresent(String.self,forKey:.stableCarrierID);labelID=try c.decodeIfPresent(String.self,forKey:.labelID);generation=try c.decodeIfPresent(Int.self,forKey:.generation)
        slot=status=="CENTRAL_SAVED" ? try SlotReceipt(from:decoder):nil
        bambu=status=="CENTRAL_BAMBU_MANUAL_SAVED" ? try BambuManualReceipt(from:decoder):nil
        refill=status=="CARRIER_SAVED" ? try RefillReceipt(from:decoder):nil
    }
    public func matches(_ op:AliasV2PlacementOperation,endpoint ep:ServerEndpoint)->Bool {
        guard op.pin.valid(endpoint:ep) else{return false}
        switch op.route {
        case .slot:guard let r=slot,let base=op.slot else{return false};return r.matches(base,expectedSpool:op.pin.fillID)
        case .bambu:guard let r=bambu,let base=op.bambu else{return false};return r.matches(base,spool:op.pin.fillID)
        case .confirmRelease,.refill:
            guard let r=refill,let base=op.refill,stableCarrierID==op.pin.stableCarrierID,labelID==op.pin.labelID,generation==op.pin.generation else{return false}
            if op.route == .confirmRelease{return r.matches(base,endpoint:ep)}
            return r.status=="CARRIER_SAVED" && r.action == .refill && r.fixture==false && (r.revision ?? -1)>base.revision && r.nativeSync=="OFF" && r.usageSync=="OFF" && r.productionNativeChanged==false && r.weightChanged==false && r.rfidChanged==false &&
                r.carrierID==op.pin.stableCarrierID && r.packID==base.packRef && r.oldFillID==op.pin.fillID && r.newFillID==base.newFillID && r.currentFillID==base.newFillID && r.active==true && r.epoch==op.pin.epoch+1 &&
                r.label?.kind=="carrier" && r.label?.labelID==op.pin.labelID && r.label?.url==op.pin.canonicalURL && r.label?.nfcURL==op.pin.canonicalURL
        }
    }
}

public struct AliasV2PlacementReceiptEnvelope:Decodable {
    public let schema:String,operationID:String,serverID:String,enabled:Bool,currentMatch:Bool
    public let receipt:AliasV2PlacementReceipt,current:AliasReplacementLabel
    enum CodingKeys:String,CodingKey{case schema,enabled,receipt,current,operationID="operation_id",serverID="server_id",currentMatch="current_match"}
    /// Matching receipt can be durable but no longer current. Never retry a matched receipt automatically.
    public func provesReceipt(_ op:AliasV2PlacementOperation,endpoint ep:ServerEndpoint)->Bool {
        schema=="hc-alias-central-v2" && enabled && operationID==op.id && serverID==op.pin.serverID && receipt.matches(op,endpoint:ep)
    }
    public func confirmsCurrent(_ op:AliasV2PlacementOperation,projection p:AliasV2PlacementProjection,bambuState:BambuManualState?=nil,endpoint ep:ServerEndpoint,capability:AliasReplacementCapability,fresh:Bool)->Bool {
        guard fresh,provesReceipt(op,endpoint:ep),currentMatch,p.permits(capability,serverID:op.pin.serverID),BambuManualPolicy.fullyReconciled(p.slots),p.slots.revision>op.revision else{return false}
        let pin=op.pin,fill=op.route == .refill ? op.refill?.newFillID ?? -1:pin.fillID,epoch=op.route == .refill ? pin.epoch+1:pin.epoch
        guard current.currentIdentity(stable:pin.stableCarrierID,label:pin.labelID,fill:fill,epoch:epoch,generation:pin.generation),current.active==true,current.attachmentStatus=="PERMANENT",current.stageOp==nil,p.exact(pin,endpoint:ep,fillID:fill,epoch:epoch) else{return false}
        switch op.route {
        case .slot:
            guard let base=op.slot,let r=receipt.slot,let rev=r.revision,p.slots.revision>=rev,base.readback(p.slots,expectedSpool:fill),let row=p.slots.rows?.first(where:{$0.id==fill}) else{return false}
            return base.action == .assign ? row.localManualSlot==base.slot && row.nativeDBProjectionStatus=="VERIFIED":row.localManualSlot==nil && (row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF")
        case .bambu:
            guard let base=op.bambu,let r=receipt.bambu,let s=bambuState,s.isV2,s.revision==p.slots.revision else{return false}
            // Current server receipt projection currently cannot prove original-return replacement; remain HOLD, no new POST.
            if base.replacementOriginalSpoolID != nil{return false}
            return r.readback(s,central:p.slots,operation:base,spool:fill)
        case .confirmRelease,.refill:
            guard let base=op.refill,let r=receipt.refill,let rev=r.revision,p.slots.revision>=rev,
                  let carrier=p.carrierState.carriers.first(where:{$0.id==pin.stableCarrierID}),let rows=p.carrierState.rows,
                  rows.first(where:{$0.id==pin.fillID})?.remainingWeight==base.oldWeight else{return false}
            if op.route == .confirmRelease{return carrier.release?.operationID==op.id && carrier.release?.matches(carrier:carrier)==true}
            guard let pack=p.carrierState.packs.first(where:{$0.id==base.packRef}),carrier.release==nil,
                  carrier.history?.contains(where:{$0.fillID==pin.fillID && $0.epoch==pin.epoch})==true,
                  carrier.history?.contains(where:{$0.fillID==fill && $0.epoch==epoch})==true,
                  pack.fillID==fill,pack.state=="consumed",pack.consumedCarrier==pin.stableCarrierID,pack.consumedEpoch==epoch,
                  rows.first(where:{$0.id==fill})?.remainingWeight==base.newWeight else{return false}
            return true
        }
    }
}

/// Persist this value before sending. Only an explicit retry of this exact op is permitted, after GET-only receipt check.
public struct AliasV2PlacementPending:Codable,Equatable,Identifiable {
    public var id:String{operation.id}
    public let operation:AliasV2PlacementOperation
    public var matchedReceipt:Bool=false
    public init(operation:AliasV2PlacementOperation){self.operation=operation}
    public mutating func record(_ receipt:AliasV2PlacementReceipt,endpoint ep:ServerEndpoint)->Bool {
        guard receipt.matches(operation,endpoint:ep) else{return false};matchedReceipt=true;return true
    }
    public mutating func record(_ readback:AliasV2PlacementReceiptEnvelope,endpoint ep:ServerEndpoint)->Bool {
        guard readback.provesReceipt(operation,endpoint:ep) else{return false};matchedReceipt=true;return true
    }
}
