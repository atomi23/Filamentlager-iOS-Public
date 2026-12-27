import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Source contract for the versioned label alias pilot. Production is not yet enabled.
public struct AliasReplacementCapability: Decodable {
    public let schema:String
    public let serverID:String?
    public let enabled:Bool
    public let fixtureOnly:Bool
    public let reason:String?
    public let protocolVersion:Int?
    public let supportedActions:[String]?
    public let supportedModes:[String]?
    enum CodingKeys:String,CodingKey {
        case schema,reason,enabled
        case serverID="server_id",fixtureOnly="fixture_only",protocolVersion="protocol_version",supportedActions="supported_actions",supportedModes="supported_modes"
    }
    public func permits(expectedServerID:String)->Bool {
        schema=="hc-alias-central-v2" && enabled && !fixtureOnly &&
        UUID(uuidString:expectedServerID) != nil && serverID==expectedServerID && protocolVersion==2 &&
        Set(supportedActions ?? [])==Set(["plan","stage","proof","commit","activate","slot","bambu","confirm_release","refill"]) && supportedActions?.count==9
    }
    public func permits(mode:AliasReplacementMode,expectedServerID:String)->Bool {
        permits(expectedServerID:expectedServerID) && (mode != .unpackReplace || supportedModes?.filter{$0==mode.rawValue}.count==1)
    }
}
public enum AliasReplacementMode:String,Codable {
    case foil="FOIL_REPLACE",legacyTestFoil="GOLD_FOIL_CORRECTION",permanent="PERMANENT_REPLACE",unpackReplace="UNPACK_REPLACE"
    public var onFoil:Bool{self == .foil || self == .legacyTestFoil}
    public var startsActive:Bool{self == .legacyTestFoil || self == .permanent}
}
public struct AliasReplacementLabel:Decodable {
    public let status:String
    public let labelID:String
    public let stableCarrierID:String?
    public let generation:Int?
    public let fillID:Int?
    public let epoch:Int?
    public let active:Bool?
    public let attachmentStatus:String?
    public let retiredFillID:Int?
    public let retiredEpoch:Int?
    public let stageOp:String?
    public let serverID:String?
    public let schema:String?
    public let enabled:Bool?
    public let fixtureOnly:Bool?
    enum CodingKeys:String,CodingKey {
        case status,active,generation,epoch,schema,enabled
        case fixtureOnly="fixture_only"
        case labelID="label_id",stableCarrierID="stable_carrier_id",fillID="fill_id",attachmentStatus="attachment_status",retiredFillID="retired_fill_id",retiredEpoch="retired_epoch",stageOp="stage_op",serverID="server_id"
    }
    public func currentIdentity(stable:String,label:String,fill:Int,epoch:Int,generation:Int)->Bool {
        status=="CURRENT" && labelID==label && stableCarrierID==stable && fillID==fill && self.epoch==epoch && self.generation==generation
    }
}
public struct AliasReplacementIdentity:Codable,Equatable {
    public let serverID:String
    public let stableCarrierID:String
    public let oldLabelID:String
    public let newLabelID:String
    public let fillID:Int
    public let epoch:Int
    public let generation:Int
    public let mode:AliasReplacementMode
    public init?(serverID:String,old:AliasReplacementLabel,new:AliasReplacementLabel,mode:AliasReplacementMode,expectedFill:Int,exactCameraQR:String,endpoint:ServerEndpoint,capability:AliasReplacementCapability?=nil) {
        guard UUID(uuidString:serverID) != nil,old.serverID==serverID,new.serverID==serverID,
              old.schema=="hc-label-replacement-core-v1",new.schema==old.schema,
              old.status=="CURRENT",new.status=="RESERVED",old.labelID != new.labelID,
              let stable=old.stableCarrierID,ServerEndpoint.validCarrier(stable),ServerEndpoint.validCarrier(old.labelID),
              let target=endpoint.carrierURL(new.labelID),exactCameraQR==target.absoluteString,
              let f=old.fillID,f==expectedFill,f>0,let e=old.epoch,e>0,let g=old.generation,g>0,g<Int.max,
              Self.modeMatches(mode,active:old.active,attachment:old.attachmentStatus),
              mode != .unpackReplace || (capability?.permits(mode:mode,expectedServerID:serverID)==true && old.enabled==true && new.enabled==true && old.fixtureOnly==false && new.fixtureOnly==false) else{return nil}
        self.serverID=serverID;stableCarrierID=stable;oldLabelID=old.labelID;newLabelID=new.labelID
        fillID=f;epoch=e;generation=g;self.mode=mode
    }
    private static func modeMatches(_ mode:AliasReplacementMode,active:Bool?,attachment:String?)->Bool {
        switch mode{
        case .foil,.unpackReplace:return active==false && attachment=="PACKAGING_FOIL"
        case .legacyTestFoil,.permanent:return active==true && attachment=="PERMANENT"
        }
    }
    public var valid:Bool {
        UUID(uuidString:serverID) != nil && ServerEndpoint.validCarrier(stableCarrierID) &&
        ServerEndpoint.validCarrier(oldLabelID) && ServerEndpoint.validCarrier(newLabelID) && oldLabelID != newLabelID &&
        fillID>0 && epoch>0 && generation>0 && generation<Int.max
    }
    /// Fresh second camera scan: against the newly affixed QR, not the preprint selection.
    public func physicalProof(endpoint:ServerEndpoint,cameraQR:String?,customNFC:String?,sameRoll:Bool,oldRemoved:Bool,onFoil:Bool,confirmedUnpacked:Bool=false,confirmedPermanent:Bool=false,confirmedOldFoilRemoved:Bool=false)->Bool {
        guard valid,sameRoll,oldRemoved,onFoil==mode.onFoil,let canonical=endpoint.carrierURL(newLabelID)?.absoluteString,cameraQR==canonical else{return false}
        if mode == .unpackReplace && !(confirmedUnpacked && confirmedPermanent && confirmedOldFoilRemoved){return false}
        return mode.onFoil ? customNFC==nil:customNFC==canonical
    }
}
/// Only a verified session completion can resume the guided placement screen. This
/// is navigation authority, not physical QR or printer mutation authority.
public enum AliasUnpackCompletionPolicy {
    public static func isPending(_ carrier:Carrier)->Bool {
        carrier.aliasStatus=="REPLACEMENT_PENDING" || carrier.aliasStatus=="UNPACK_REPLACEMENT_PENDING" || carrier.attachmentStatus=="UNPACK_REPLACEMENT_PENDING"
    }
    public static func canContinue(completed:AliasReplacementIdentity?,serverID:String?,carrier:Carrier?,slots:SlotState?,fresh:Bool,pending:Bool)->Bool {
        guard fresh,!pending,let i=completed,i.valid,i.mode == .unpackReplace,serverID==i.serverID,
              let c=carrier,!isPending(c),c.aliasStatus=="CURRENT",c.aliasStageOp==nil,
              c.active,c.attachmentStatus=="PERMANENT",c.id==i.stableCarrierID,c.stableCarrierID==i.stableCarrierID,
              c.aliasLabelID==i.newLabelID,c.aliasGeneration==i.generation+1,c.epoch==i.epoch,c.currentFillID==i.fillID,
              let slots=slots,let rows=slots.rows?.filter({$0.id==i.fillID}),rows.count==1,let row=rows.first,
              row.eligible,row.nativeBambuTagged==false,row.localManualSlot==nil,row.manualBambuSlot==nil,
              row.carrierID==i.stableCarrierID,row.carrierActive==true,
              !slots.slots.contains(where:{$0.spoolID==i.fillID}) else{return false}
        return true
    }
}
public struct AliasReplacementReceipt:Decodable {
    public let schema:String
    public let status:String
    public let serverID:String
    public let operationID:String
    public let stageOp:String
    public let oldLabelID:String?
    public let newLabelID:String?
    public let stableCarrierID:String?
    public let fillID:Int?
    public let epoch:Int?
    public let generation:Int?
    public let physicalOnFoil:Bool?
    public let oldStatus:String?
    public let newStatus:String?
    public let active:Bool?
    public let attachmentStatus:String?
    public let stockChanged:Bool?
    public let ownershipChanged:Bool?
    public let nativeTagChanged:Bool?
    enum CodingKeys:String,CodingKey {
        case schema,status,epoch,generation,active
        case serverID="server_id",operationID="operation_id",stageOp="stage_op",oldLabelID="old_label_id",newLabelID="new_label_id",stableCarrierID="stable_carrier_id",fillID="fill_id",physicalOnFoil="physical_on_foil",oldStatus="old_status",newStatus="new_status",attachmentStatus="attachment_status",stockChanged="stock_changed",ownershipChanged="ownership_changed",nativeTagChanged="native_tag_changed"
    }
    func exact(_ identity:AliasReplacementIdentity,stage:String)->Bool {
        schema=="hc-label-replacement-core-v1" && serverID==identity.serverID && stageOp==stage &&
        UUID(uuidString:operationID) != nil
    }
}
public struct AliasReplacementReadback:Decodable {
    public let schema:String
    public let serverID:String
    public let state:String
    public let stageOp:String
    public let stableCarrierID:String
    public let oldLabel:String
    public let newLabel:String
    public let oldGeneration:Int
    public let fillID:Int
    public let epoch:Int
    public let mode:AliasReplacementMode
    public let proofOp:String?
    public let commitOp:String?
    public let old:AliasReplacementLabel
    public let new:AliasReplacementLabel
    public let stageReceipt:AliasReplacementReceipt
    public let proofReceipt:AliasReplacementReceipt?
    public let commitReceipt:AliasReplacementReceipt?
    public let currentMatch:Bool
    public let snapshotToken:String?
    public let enabled:Bool?
    public let fixtureOnly:Bool?
    enum CodingKeys:String,CodingKey {
        case schema,state,epoch,mode,old,new,enabled
        case fixtureOnly="fixture_only"
        case serverID="server_id",stageOp="stage_op",stableCarrierID="stable_carrier_id",oldLabel="old_label",newLabel="new_label",oldGeneration="old_generation",fillID="fill_id",proofOp="proof_op",commitOp="commit_op",stageReceipt="stage_receipt",proofReceipt="proof_receipt",commitReceipt="commit_receipt",currentMatch="current_match",snapshotToken="snapshot_token"
    }
}
public enum AliasReplacementProgress:Equatable {
    case hold,needsPhysicalProof,needsCommit,finished
    public var mayMutate:Bool{switch self {case .hold,.finished:return false;case .needsPhysicalProof,.needsCommit:return true}}
    public static func evaluate(_ readback:AliasReplacementReadback,for identity:AliasReplacementIdentity,stage:String,proof:String?,commit:String?)->Self {
        guard identity.valid,UUID(uuidString:stage) != nil,readback.schema=="hc-label-replacement-core-v1",
              readback.serverID==identity.serverID,readback.stageOp==stage,
              readback.stableCarrierID==identity.stableCarrierID,readback.oldLabel==identity.oldLabelID,readback.newLabel==identity.newLabelID,
              readback.oldGeneration==identity.generation,readback.fillID==identity.fillID,readback.epoch==identity.epoch,readback.mode==identity.mode,
              readback.currentMatch,readback.old.labelID==identity.oldLabelID,readback.new.labelID==identity.newLabelID else{return .hold}
        let gen=identity.generation
        let a=readback.stageReceipt
        guard a.exact(identity,stage:stage),a.operationID==stage,a.status=="STAGED",a.oldLabelID==identity.oldLabelID,a.newLabelID==identity.newLabelID,
              a.fillID==identity.fillID,a.epoch==identity.epoch,a.generation==identity.generation+1 else{return .hold}
        if readback.state=="COMMITTED"{
            guard let p=proof,let c=commit,c != p,c != stage,let pr=readback.proofReceipt,let cr=readback.commitReceipt,
                  proofMatches(pr,identity:identity,stage:stage,proof:p),readback.proofOp==p,readback.commitOp==c,
                  cr.exact(identity,stage:stage),cr.status=="COMMITTED",cr.operationID==c,cr.oldLabelID==identity.oldLabelID,cr.newLabelID==identity.newLabelID,
                  cr.oldStatus=="RETIRED",cr.newStatus=="CURRENT",cr.stableCarrierID==identity.stableCarrierID,cr.generation==gen+1,
                  cr.fillID==identity.fillID,cr.epoch==identity.epoch,
                  cr.stockChanged==false,cr.ownershipChanged==false,cr.nativeTagChanged==false,
                  cr.active == !identity.mode.onFoil,cr.attachmentStatus == (identity.mode.onFoil ? "PACKAGING_FOIL":"PERMANENT"),
                  readback.old.status=="RETIRED",readback.old.retiredFillID==identity.fillID,readback.old.retiredEpoch==identity.epoch,readback.old.generation==gen,
                  readback.new.currentIdentity(stable:identity.stableCarrierID,label:identity.newLabelID,fill:identity.fillID,epoch:identity.epoch,generation:gen+1),
                  readback.new.active==cr.active,readback.new.attachmentStatus==cr.attachmentStatus,
                  readback.snapshotToken==nil else{return .hold}
            return .finished
        }
        let pending=[readback.old,readback.new]
        guard pending.allSatisfy({$0.status=="REPLACEMENT_PENDING" && $0.stableCarrierID==identity.stableCarrierID && $0.fillID==identity.fillID && $0.epoch==identity.epoch && $0.stageOp==stage}),
              readback.old.generation==gen,readback.new.generation==gen+1,
              identity.mode != .unpackReplace || pending.allSatisfy({$0.active==false && $0.attachmentStatus=="UNPACK_REPLACEMENT_PENDING"}),
              let token=readback.snapshotToken,token.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil else{return .hold}
        if readback.state=="STAGED",proof==nil,commit==nil,readback.proofOp==nil,readback.proofReceipt==nil,readback.commitOp==nil,readback.commitReceipt==nil{return .needsPhysicalProof}
        if readback.state=="PROVED",let p=proof,let pr=readback.proofReceipt,readback.proofOp==p,
           proofMatches(pr,identity:identity,stage:stage,proof:p),readback.commitOp==nil,readback.commitReceipt==nil,commit==nil{return .needsCommit}
        // Unknown POST result is a receipt lookup/retry hold, never another UUID.
        return .hold
    }
    private static func proofMatches(_ p:AliasReplacementReceipt,identity:AliasReplacementIdentity,stage:String,proof:String)->Bool {
        p.exact(identity,stage:stage) && p.status=="PROVED" && p.operationID==proof &&
        p.newLabelID==identity.newLabelID && p.physicalOnFoil==identity.mode.onFoil && proof != stage
    }
}


public struct AliasProjection:Decodable {
    public let schema:String
    public let serverID:String
    public let enabled:Bool
    public let fixtureOnly:Bool
    public let state:CarrierState
    public let placement:AliasV2PlacementProjection
    enum Keys:String,CodingKey{case schema,enabled;case serverID="server_id",fixtureOnly="fixture_only"}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:Keys.self)
        schema=try c.decode(String.self,forKey:.schema);serverID=try c.decode(String.self,forKey:.serverID)
        enabled=try c.decode(Bool.self,forKey:.enabled);fixtureOnly=try c.decode(Bool.self,forKey:.fixtureOnly)
        state=try CarrierState(from:decoder);placement=try AliasV2PlacementProjection(from:decoder)
    }
    public func permits(_ sid:String)->Bool {
        schema=="hc-alias-central-v2" && serverID==sid && enabled && !fixtureOnly &&
        state.fixture==false && state.errors==[] && state.carrierErrors==[]
    }
    public func carrier(fill:Int)->Carrier? {
        let matches=state.carriers.filter{$0.currentFillID==fill}
        return matches.count==1 ? matches.first:nil
    }
}
/// Read-only detail identity. Never convertible to a stage, write, or placement pin.
public struct AliasDetailLabelScope:Equatable {
    public let origin:String,serverID:String,rowIdentity:String,stableCarrierID:String,labelID:String,canonicalURL:String
    public let spoolID:Int,epoch:Int,revision:Int
    public let carrierSnapshotToken:String,slotSnapshotToken:String
    public let projectedGeneration:Int?
}
public struct AliasDetailLabelPin:Equatable {
    public let scope:AliasDetailLabelScope
    public let generation:Int
}
public enum AliasDetailLabelPolicy {
    /// Existing same-ID reprint and entry to the already guarded replacement wizard only.
    /// Not a placement pin, NFC authority or permission to change server state.
    public static func permitsSameIDActions(pin:AliasDetailLabelPin?,current:AliasDetailLabelScope?,reprint:ExactExistingLabelReprint)->Bool {
        guard let pin=pin,pin.scope==current,pin.generation==1,pin.scope.labelID==pin.scope.stableCarrierID else{return false}
        let s=pin.scope
        return reprint.serverID==s.serverID && reprint.label.kind=="HC" && reprint.label.id==s.labelID && reprint.label.spoolID==s.spoolID && reprint.label.url.absoluteString==s.canonicalURL && reprint.epoch==s.epoch && reprint.active==true && reprint.foilOperationID==nil
    }
    public static func scope(projection p:AliasProjection,endpoint ep:ServerEndpoint,serverID:String,rowIdentity:String,spoolID:Int,stock:[Spool],fresh:Bool,pending:Bool)->AliasDetailLabelScope? {
        guard fresh,!pending,ep.origin.scheme=="https",UUID(uuidString:serverID) != nil,AliasWire.hash(rowIdentity),p.permits(serverID),
              stock.filter({$0.id==spoolID && $0.archived != true}).count==1,let physicalSpool=stock.first(where:{$0.id==spoolID && $0.archived != true}),
              let revision=p.state.revision,revision>=0,p.placement.slots.revision==revision,
              let carrierToken=p.state.carrierSnapshotToken,AliasWire.hash(carrierToken),let slotToken=p.placement.slots.snapshotToken,AliasWire.hash(slotToken),
              let c=p.carrier(fill:spoolID),c.active,c.attachmentStatus=="PERMANENT",c.release==nil,c.epoch>0,
              c.aliasStageOp==nil,c.aliasStatus==nil || c.aliasStatus=="CURRENT",c.stableCarrierID==nil || c.stableCarrierID==c.id,
              ServerEndpoint.validCarrier(c.id),let label=c.label,label.kind=="carrier",let id=label.labelID,
              let url=ep.carrierURL(id),label.url==url.absoluteString,label.nfcURL==url.absoluteString,
              c.aliasLabelID==nil || c.aliasLabelID==id,c.aliasGeneration.map({id==c.id ? $0==1:$0>1}) ?? true,
              c.history?.filter({$0.fillID==spoolID && $0.epoch==c.epoch}).count==1,
              p.state.carriers.filter({$0.id==c.id || $0.id==id || $0.label?.labelID==id || $0.aliasLabelID==id || $0.currentFillID==spoolID}).count==1,
              let rows=p.placement.slots.rows?.filter({$0.id==spoolID}),rows.count==1,let row=rows.first,
              row.hlID==physicalSpool.hl,row.carrierID==c.id,row.carrierActive==true,row.carrierCurrent==true,row.carrierAssignBlocked==false,!row.archived,!row.rfidProtected,row.nativeBambuTagged==false else{return nil}
        return AliasDetailLabelScope(origin:ep.origin.absoluteString,serverID:serverID,rowIdentity:rowIdentity,stableCarrierID:c.id,labelID:id,canonicalURL:url.absoluteString,spoolID:spoolID,epoch:c.epoch,revision:revision,carrierSnapshotToken:carrierToken,slotSnapshotToken:slotToken,projectedGeneration:c.aliasGeneration)
    }
    public static func confirms(scope:AliasDetailLabelScope,lookup:AliasReplacementLabel,current:AliasDetailLabelScope?)->AliasDetailLabelPin? {
        guard current==scope,lookup.schema=="hc-label-replacement-core-v1",lookup.enabled==true,lookup.fixtureOnly==false,lookup.serverID==scope.serverID,
              lookup.status=="CURRENT",lookup.labelID==scope.labelID,lookup.stableCarrierID==scope.stableCarrierID,
              lookup.fillID==scope.spoolID,lookup.epoch==scope.epoch,lookup.active==true,lookup.attachmentStatus=="PERMANENT",lookup.stageOp==nil,
              let generation=lookup.generation,(scope.labelID==scope.stableCarrierID ? generation==1:generation>1),scope.projectedGeneration==nil || scope.projectedGeneration==generation else{return nil}
        return AliasDetailLabelPin(scope:scope,generation:generation)
    }
}
public struct AliasPlan:Decodable {
    public let serverID:String
    public let snapshotToken:String
    public let nativeDigest:String
    public let active:Bool
    public let enabled:Bool
    enum CodingKeys:String,CodingKey{case active,enabled;case serverID="server_id",snapshotToken="snapshot_token",nativeDigest="native_digest"}
    public func matches(_ i:AliasReplacementIdentity)->Bool {
        enabled && serverID==i.serverID && AliasWire.hash(snapshotToken) && AliasWire.hash(nativeDigest) && active==i.mode.startsActive
    }
}
public struct AliasActivationPlan:Decodable {
    public let serverID:String
    public let stableCarrierID:String
    public let labelID:String
    public let generation:Int
    public let fillID:Int
    public let epoch:Int
    public let revision:Int
    public let snapshotToken:String
    public let enabled:Bool
    enum CodingKeys:String,CodingKey{case generation,epoch,revision,enabled;case serverID="server_id",stableCarrierID="stable_carrier_id",labelID="label_id",fillID="fill_id",snapshotToken="snapshot_token"}
    public func matches(_ label:AliasReplacementLabel,serverID:String)->Bool {
        enabled && self.serverID==serverID && generation>1 && revision>=0 && AliasWire.hash(snapshotToken) &&
        label.currentIdentity(stable:stableCarrierID,label:labelID,fill:fillID,epoch:epoch,generation:generation) &&
        label.active==false && label.attachmentStatus=="PACKAGING_FOIL"
    }
}
public struct AliasActivationReceipt:Decodable {
    public let schema:String
    public let status:String
    public let serverID:String
    public let operationID:String
    public let enabled:Bool?
    public let currentMatch:Bool?
    public let current:AliasReplacementLabel?
    public let proof:Proof?
    enum CodingKeys:String,CodingKey{case schema,status,proof,current,enabled;case serverID="server_id",operationID="operation_id",currentMatch="current_match"}
    public struct Proof:Decodable {
        public let operationID:String
        public let labelID:String
        public let generation:Int
        enum CodingKeys:String,CodingKey{case generation;case operationID="operation_id",labelID="label_id"}
    }
    public func matches(_ job:AliasDurableOperation)->Bool {
        guard job.action == .activate,let i=job.activation,let p=proof,let c=current else{return false}
        return schema=="hc-alias-central-v2" && status=="ALIAS_ACTIVATED" && enabled==true && currentMatch==true &&
        serverID==job.serverID && operationID==job.id && p.operationID==job.id && p.labelID==i.labelID && p.generation==i.generation &&
        c.currentIdentity(stable:i.stableCarrierID,label:i.labelID,fill:i.fillID,epoch:i.epoch,generation:i.generation) &&
        c.active==true && c.attachmentStatus=="PERMANENT"
    }
}
public struct AliasActivationIdentity:Codable,Equatable {
    public let stableCarrierID:String
    public let labelID:String
    public let generation:Int
    public let fillID:Int
    public let epoch:Int
    public init(plan:AliasActivationPlan){
        stableCarrierID=plan.stableCarrierID;labelID=plan.labelID;generation=plan.generation;fillID=plan.fillID;epoch=plan.epoch
    }
}
public enum AliasOperationAction:String,Codable {case stage,proof,commit,activate}
public struct AliasDurableOperation:Codable,Equatable,Identifiable {
    public let id:String
    public let origin:String
    public let serverID:String
    public let rowIdentity:String
    public let fillID:Int
    public let action:AliasOperationAction
    public let body:Data
    public let replacement:AliasReplacementIdentity?
    public let activation:AliasActivationIdentity?
    public let stageID:String?
    public let proofID:String?
    public var valid:Bool {
        guard UUID(uuidString:id) != nil,id==id.lowercased(),UUID(uuidString:serverID) != nil,AliasWire.hash(rowIdentity),fillID>0,
              let ep=ServerEndpoint(origin),ep.origin.absoluteString==origin,let object=try? JSONSerialization.jsonObject(with:body) as? [String:Any],
              object["operation_id"] as? String==id,object["server_id"] as? String==serverID,
              let token=object["snapshot_token"] as? String,AliasWire.hash(token) else{return false}
        let common:Set<String>=["operation_id","server_id","snapshot_token"]
        func keys(_ expected:Set<String>)->Bool{Set(object.keys)==common.union(expected)}
        func text(_ key:String,_ expected:String?)->Bool{object[key] as? String==expected && expected != nil}
        func number(_ key:String,_ expected:Int)->Bool{object[key] as? Int==expected}
        func yes(_ key:String)->Bool{object[key] as? Bool==true}
        if action == .activate{
            guard replacement==nil,stageID==nil,proofID==nil,let a=activation,a.fillID==fillID,a.generation>1,a.epoch>0,
                  ServerEndpoint.validCarrier(a.stableCarrierID),let url=ep.carrierURL(a.labelID)?.absoluteString,
                  let rev=object["revision"] as? Int,rev>=0 else{return false}
            return keys(["stable_carrier_id","label_id","generation","fill_id","epoch","revision","physical_unpacked","physical_label","qr_readback","nfc_readback"]) &&
                   text("stable_carrier_id",a.stableCarrierID) && text("label_id",a.labelID) && number("generation",a.generation) &&
                   number("fill_id",fillID) && number("epoch",a.epoch) && yes("physical_unpacked") && yes("physical_label") && text("qr_readback",url) && text("nfc_readback",url)
        }
        guard let i=replacement,i.valid,i.fillID==fillID,i.serverID==serverID,activation==nil,let stage=stageID,UUID(uuidString:stage) != nil else{return false}
        switch action{
        case .stage:
            return id==stage && proofID==nil && keys(["stable_carrier_id","old_label_id","new_label_id","fill_id","epoch","generation","mode","confirmed_physical_role","confirmed_new_free_preprint","confirmed_legacy_test_foil_only"]) &&
                text("stable_carrier_id",i.stableCarrierID) && text("old_label_id",i.oldLabelID) && text("new_label_id",i.newLabelID) &&
                number("fill_id",fillID) && number("epoch",i.epoch) && number("generation",i.generation) && text("mode",i.mode.rawValue) &&
                yes("confirmed_physical_role") && yes("confirmed_new_free_preprint") && (object["confirmed_legacy_test_foil_only"] as? Bool)==(i.mode == .legacyTestFoil)
        case .proof:
            guard let url=ep.carrierURL(i.newLabelID)?.absoluteString else{return false}
            let proofKeys:Set<String>=["stage_op","new_qr_readback","qr_camera_scan_confirmed","old_qr_absent_or_removed_confirmed","confirmed_same_physical_role","physical_on_foil","custom_nfc_confirmed","new_nfc_readback"]
            let unpackKeys:Set<String>=["confirmed_unpacked","confirmed_permanent_qr_attachment","confirmed_old_foil_removed"]
            return id != stage && proofID==id && keys(i.mode == .unpackReplace ? proofKeys.union(unpackKeys):proofKeys) &&
                (i.mode != .unpackReplace || unpackKeys.allSatisfy{yes($0)}) &&
                text("stage_op",stage) && text("new_qr_readback",url) && yes("qr_camera_scan_confirmed") && yes("old_qr_absent_or_removed_confirmed") &&
                yes("confirmed_same_physical_role") && (object["physical_on_foil"] as? Bool)==i.mode.onFoil &&
                (object["custom_nfc_confirmed"] as? Bool)==(!i.mode.onFoil) &&
                (i.mode.onFoil ? object["new_nfc_readback"] is NSNull:text("new_nfc_readback",url))
        case .commit:
            guard let proof=proofID,UUID(uuidString:proof) != nil else{return false}
            return id != stage && proof != stage && proof != id && keys(["stage_op","proof_op","confirmed_commit"]) && text("stage_op",stage) && text("proof_op",proof) && yes("confirmed_commit")
        case .activate:return false
        }
    }
}

/// Receipt history is independent of the current role. Once a durable original operation is
/// proven, later drift is held for review; do not resend even an idempotent old write.
public enum AliasHistoricalReceiptPolicy {
    public static func proves(_ job:AliasDurableOperation,readback r:AliasReplacementReadback)->Bool {
        guard job.valid,let i=job.replacement,let stage=job.stageID,r.schema=="hc-label-replacement-core-v1",r.enabled==true,r.fixtureOnly==false,
              r.serverID==job.serverID,r.stageOp==stage,r.stableCarrierID==i.stableCarrierID,r.oldLabel==i.oldLabelID,r.newLabel==i.newLabelID,
              r.oldGeneration==i.generation,r.fillID==i.fillID,r.epoch==i.epoch,r.mode==i.mode else{return false}
        let a=r.stageReceipt
        guard a.exact(i,stage:stage),a.status=="STAGED",a.operationID==stage,a.oldLabelID==i.oldLabelID,a.newLabelID==i.newLabelID,
              a.generation==i.generation+1,a.fillID==i.fillID,a.epoch==i.epoch else{return false}
        if job.action == .stage{return true}
        guard let p=r.proofReceipt,let proofID=job.proofID,p.exact(i,stage:stage),p.operationID==proofID,r.proofOp==proofID,p.status=="PROVED",p.newLabelID==i.newLabelID,p.physicalOnFoil==i.mode.onFoil else{return false}
        if job.action == .proof{return proofID==job.id}
        guard job.action == .commit,let c=r.commitReceipt,c.exact(i,stage:stage),c.operationID==job.id,r.commitOp==job.id,c.status=="COMMITTED",
              c.oldLabelID==i.oldLabelID,c.newLabelID==i.newLabelID,c.stableCarrierID==i.stableCarrierID,c.fillID==i.fillID,c.epoch==i.epoch,c.generation==i.generation+1,
              c.oldStatus=="RETIRED",c.newStatus=="CURRENT",c.stockChanged==false,c.ownershipChanged==false,c.nativeTagChanged==false,
              c.active == !i.mode.onFoil,c.attachmentStatus==(i.mode.onFoil ? "PACKAGING_FOIL":"PERMANENT") else{return false}
        return true
    }
    public static func provesActivation(_ job:AliasDurableOperation,receipt r:AliasActivationReceipt)->Bool {
        guard job.valid,job.action == .activate,let a=job.activation,let p=r.proof else{return false}
        return r.schema=="hc-alias-central-v2" && r.enabled==true && r.status=="ALIAS_ACTIVATED" && r.serverID==job.serverID &&
        r.operationID==job.id && p.operationID==job.id && p.labelID==a.labelID && p.generation==a.generation
    }
}
public enum AliasWire {
    public static let prefix="/slots/carriers/api/v2/alias/"
    public static func hash(_ x:String)->Bool{x.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
    public static func makePlan(_ i:AliasReplacementIdentity)throws->Data {
        guard i.valid else{throw APIError.invalidData}
        return try JSONSerialization.data(withJSONObject:fields(i),options:[.sortedKeys])
    }
    private static func fields(_ i:AliasReplacementIdentity)->[String:Any] {
        ["stable_carrier_id":i.stableCarrierID,"old_label_id":i.oldLabelID,"new_label_id":i.newLabelID,"fill_id":i.fillID,"epoch":i.epoch,"generation":i.generation,"mode":i.mode.rawValue]
    }
    private static func job(_ body:[String:Any],id:String,action:AliasOperationAction,origin:String,serverID:String,rowIdentity:String,fill:Int,replacement:AliasReplacementIdentity?,activation:AliasActivationIdentity?,stage:String?,proof:String?)throws->AliasDurableOperation {
        let data=try JSONSerialization.data(withJSONObject:body,options:[.sortedKeys])
        let j=AliasDurableOperation(id:id,origin:origin,serverID:serverID,rowIdentity:rowIdentity,fillID:fill,action:action,body:data,replacement:replacement,activation:activation,stageID:stage,proofID:proof)
        guard j.valid else{throw APIError.invalidData};return j
    }
    public static func stage(_ i:AliasReplacementIdentity,plan:AliasPlan,origin:String,rowIdentity:String,sameRole:Bool,newFreeConfirmed:Bool,legacyTestFoilConfirmed:Bool)throws->AliasDurableOperation {
        guard plan.matches(i),sameRole,newFreeConfirmed,legacyTestFoilConfirmed==(i.mode == .legacyTestFoil) else{throw APIError.invalidData}
        let op=UUID().uuidString.lowercased();var b=fields(i)
        b["operation_id"]=op;b["server_id"]=i.serverID;b["snapshot_token"]=plan.snapshotToken
        b["confirmed_physical_role"]=true;b["confirmed_new_free_preprint"]=true;b["confirmed_legacy_test_foil_only"]=legacyTestFoilConfirmed
        return try job(b,id:op,action:.stage,origin:origin,serverID:i.serverID,rowIdentity:rowIdentity,fill:i.fillID,replacement:i,activation:nil,stage:op,proof:nil)
    }
    public static func proof(_ i:AliasReplacementIdentity,readback:AliasReplacementReadback,origin:String,rowIdentity:String,endpoint:ServerEndpoint,cameraQR:String?,nfc:String?,sameRoll:Bool,oldRemoved:Bool,onFoil:Bool,confirmedUnpacked:Bool=false,confirmedPermanent:Bool=false,confirmedOldFoilRemoved:Bool=false)throws->AliasDurableOperation {
        guard AliasReplacementProgress.evaluate(readback,for:i,stage:readback.stageOp,proof:nil,commit:nil) == .needsPhysicalProof,
              let token=readback.snapshotToken,i.physicalProof(endpoint:endpoint,cameraQR:cameraQR,customNFC:nfc,sameRoll:sameRoll,oldRemoved:oldRemoved,onFoil:onFoil,confirmedUnpacked:confirmedUnpacked,confirmedPermanent:confirmedPermanent,confirmedOldFoilRemoved:confirmedOldFoilRemoved),
              let qr=cameraQR else{throw APIError.invalidData}
        let op=UUID().uuidString.lowercased();var b:[String:Any]=["operation_id":op,"server_id":i.serverID,"stage_op":readback.stageOp,"snapshot_token":token,"new_qr_readback":qr,"qr_camera_scan_confirmed":true,"old_qr_absent_or_removed_confirmed":true,"confirmed_same_physical_role":true,"physical_on_foil":onFoil,"custom_nfc_confirmed":!onFoil,"new_nfc_readback":nfc.map{$0 as Any} ?? NSNull()]
        if i.mode == .unpackReplace{b["confirmed_unpacked"]=true;b["confirmed_permanent_qr_attachment"]=true;b["confirmed_old_foil_removed"]=true}
        return try job(b,id:op,action:.proof,origin:origin,serverID:i.serverID,rowIdentity:rowIdentity,fill:i.fillID,replacement:i,activation:nil,stage:readback.stageOp,proof:op)
    }
    public static func commit(_ i:AliasReplacementIdentity,readback:AliasReplacementReadback,origin:String,rowIdentity:String,confirmed:Bool)throws->AliasDurableOperation {
        guard confirmed,let p=readback.proofOp,AliasReplacementProgress.evaluate(readback,for:i,stage:readback.stageOp,proof:p,commit:nil) == .needsCommit,let token=readback.snapshotToken else{throw APIError.invalidData}
        let op=UUID().uuidString.lowercased(),b:[String:Any]=["operation_id":op,"server_id":i.serverID,"stage_op":readback.stageOp,"snapshot_token":token,"proof_op":p,"confirmed_commit":true]
        return try job(b,id:op,action:.commit,origin:origin,serverID:i.serverID,rowIdentity:rowIdentity,fill:i.fillID,replacement:i,activation:nil,stage:readback.stageOp,proof:p)
    }
    public static func activate(_ plan:AliasActivationPlan,lookup:AliasReplacementLabel,origin:String,rowIdentity:String,serverID:String,endpoint:ServerEndpoint,qr:String?,nfc:String?,confirmed:Bool)throws->AliasDurableOperation {
        guard confirmed,plan.matches(lookup,serverID:serverID),let canonical=endpoint.carrierURL(plan.labelID)?.absoluteString,qr==canonical,nfc==canonical else{throw APIError.invalidData}
        let op=UUID().uuidString.lowercased(),b:[String:Any]=["operation_id":op,"server_id":serverID,"stable_carrier_id":plan.stableCarrierID,"label_id":plan.labelID,"generation":plan.generation,"fill_id":plan.fillID,"epoch":plan.epoch,"revision":plan.revision,"snapshot_token":plan.snapshotToken,"physical_unpacked":true,"physical_label":true,"qr_readback":canonical,"nfc_readback":canonical]
        return try job(b,id:op,action:.activate,origin:origin,serverID:serverID,rowIdentity:rowIdentity,fill:plan.fillID,replacement:nil,activation:AliasActivationIdentity(plan:plan),stage:nil,proof:nil)
    }
    public static func request(endpoint:ServerEndpoint,action:String,body:Data)->URLRequest? {
        guard ["plan","stage","proof","commit","activate"].contains(action),body.count>0,body.count<=8192 else{return nil}
        var req=URLRequest(url:endpoint.url(prefix+action));req.httpMethod="POST"
        req.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue("application/json",forHTTPHeaderField:"Accept");req.setValue("1",forHTTPHeaderField:"X-Carrier-Alias-Pilot");req.httpBody=body
        return req
    }
}
