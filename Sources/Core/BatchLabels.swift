import Foundation

/// Labels only derive from confirmed server-issued identities, never from product descriptions.
public struct BatchLabel:Identifiable,Equatable {
    public let id:String
    public let url:URL
    public let spoolID:Int
    public let kind:String
}
public enum BatchLabelPolicy {
    public static let capacity=24
    public static let diameterMM:Double=40
    public static let qrSizeMM:Double=24
    public static let qrTopMM:Double=5.8
    public static let qrLeftMM:Double=8
    public static let quietModules:Int=4
    public static let ringInsetMM:Double=0.6
    public static let headingRadiusMM:Double=17.7
    public static let headingHalfArc:Double=0.46
    public static func labelIDLines(_ id:String)->[String] {
        let first=String(id.prefix(19)),second=String(id.dropFirst(19))
        return second.isEmpty ? [first]:[first,second]
    }
    public static func position(_ index:Int)->(x:Double,y:Double)? {
        guard (0..<capacity).contains(index) else{return nil}
        return (16+46*Double(index%4),13.5+46*Double(index/4))
    }
    public static func reserved(state:CarrierState,endpoint:ServerEndpoint)->[BatchLabel] {
        guard state.poolAvailable,let pool=state.labelPool else{return []}
        return pool.filter{$0.state=="reserved" && $0.claimedFillID==nil}.sorted{($0.batchID,$0.ordinal)<($1.batchID,$1.ordinal)}.compactMap{row in
            guard let url=row.exactURL(endpoint) else{return nil}
            return BatchLabel(id:row.id,url:url,spoolID:0,kind:"HC")
        }
    }
    public static func issued(state:CarrierState,endpoint:ServerEndpoint)->[BatchLabel] {
        guard state.canPilot else{return []}
        var result:[BatchLabel]=[]
        for c in state.carriers {
            guard let url=endpoint.carrierURL(c.id), c.label?.kind=="carrier",c.label?.labelID==c.id,
                  c.label?.url==url.absoluteString,c.label?.nfcURL==url.absoluteString,
                  c.currentFillID>0,state.carriers.filter({$0.id==c.id}).count==1 else{continue}
            if !c.active && state.pilotURL(endpoint:endpoint,carrier:c) != url{continue}
            result.append(BatchLabel(id:c.id,url:url,spoolID:c.currentFillID,kind:"HC"))
        }
        for p in state.packs {
            guard p.state=="ready",p.consumedCarrier==nil,p.consumedEpoch==nil,let url=endpoint.packURL(p.id),
                  p.label?.kind=="pack",p.label?.labelID==p.id,p.label?.url==url.absoluteString,p.label?.nfcURL==nil,
                  p.fillID>0,state.packs.filter({$0.id==p.id}).count==1 else{continue}
            result.append(BatchLabel(id:p.id,url:url,spoolID:p.fillID,kind:"RP"))
        }
        return result.sorted{$0.id<$1.id}
    }
    public static func automatic(available:[BatchLabel],printed:[String],saved:[String])->[String] {
        let allowed=available.map(\.id).filter{!printed.contains($0)}
        var result:[String]=[]
        for id in saved+allowed where allowed.contains(id) && !result.contains(id) && result.count<capacity {result.append(id)}
        return result
    }
    public static func selected(_ ids:[String],available:[BatchLabel])->[BatchLabel]? {
        guard !ids.isEmpty,ids.count<=capacity,Set(ids).count==ids.count else{return nil}
        let labels=ids.compactMap{id in available.first(where:{$0.id==id})}
        return labels.count==ids.count ? labels:nil
    }
}

/// One exact current issued identity for read-only QR display or an optional A4 same-ID reprint.
public struct ExactExistingLabelReprint:Equatable {
    public let serverID:String
    public let label:BatchLabel
    public let epoch:Int?
    public let active:Bool?
    public let foilOperationID:String?
    public static func make(serverID:String,spoolID:Int,endpoint:ServerEndpoint,stock:[Spool],state:CarrierState)->ExactExistingLabelReprint? {
        guard UUID(uuidString:serverID) != nil,state.canPilot,stock.filter({$0.id==spoolID && $0.archived != true}).count==1 else{return nil}
        let rows=(state.rows ?? []).filter{$0.id==spoolID}
        guard rows.count==1,let row=rows.first,!row.archived,!row.rfidProtected,row.nativeBambuTagged != true else{return nil}
        let labels=BatchLabelPolicy.issued(state:state,endpoint:endpoint).filter{$0.spoolID==spoolID}
        guard labels.count==1,let label=labels.first else{return nil}
        if label.kind=="HC"{
            let matches=state.carriers.filter{$0.currentFillID==spoolID}
            guard matches.count==1,let c=matches.first,c.id==label.id,row.carrierID==c.id,row.carrierActive==c.active,c.epoch>0,
                  RollInfoPolicy.resolve(label.url.absoluteString,endpoint:endpoint,stock:stock,carriers:state) == .carrier(c.id,spoolID,c.active) else{return nil}
            return ExactExistingLabelReprint(serverID:serverID,label:label,epoch:c.epoch,active:c.active,foilOperationID:c.packagingFoil?.operationID)
        }
        guard label.kind=="RP",row.carrierID==nil,state.packs.filter({$0.fillID==spoolID && $0.state=="ready"}).count==1,
              RollInfoPolicy.resolve(label.url.absoluteString,endpoint:endpoint,stock:stock,carriers:state) == .pack(label.id,spoolID,false) else{return nil}
        return ExactExistingLabelReprint(serverID:serverID,label:label,epoch:nil,active:nil,foilOperationID:nil)
    }
}
/// One replacement request per physically issued carrier, fill, epoch and exact foil mark.
/// Printed receipts are device-local; the central PACKAGING_FOIL state is the durable queue.
public struct FoilReplacement:Identifiable,Equatable {
    public let label:BatchLabel
    public let epoch:Int
    public let operationID:String
    public var id:String{"\(label.id)|\(label.spoolID)|\(epoch)|\(operationID)"}
}
public enum FoilReplacementPolicy {
    public static func identity(_ carrier:Carrier)->String? {
        guard carrier.isPackagingFoil,let proof=carrier.packagingFoil,proof.matches(carrier) else{return nil}
        return "\(carrier.id)|\(carrier.currentFillID)|\(carrier.epoch)|\(proof.operationID)"
    }
    public static func replacements(state:CarrierState,endpoint:ServerEndpoint)->[FoilReplacement] {
        guard state.canPilot else{return []}
        var seen=Set<String>()
        return state.carriers.sorted{$0.id<$1.id}.compactMap{c in
            guard c.isPackagingFoil,!c.active,let proof=c.packagingFoil,proof.matches(c),
                  let url=endpoint.carrierURL(c.id),state.pilotURL(endpoint:endpoint,carrier:c)==url,
                  c.label?.kind=="carrier",c.label?.labelID==c.id,c.label?.url==url.absoluteString,c.label?.nfcURL==url.absoluteString,
                  c.currentFillID>0,c.epoch>0,state.carriers.filter({$0.id==c.id}).count==1,
                  state.carriers.filter({$0.currentFillID==c.currentFillID}).count==1,
                  seen.insert(c.id).inserted else{return nil}
            return FoilReplacement(label:BatchLabel(id:c.id,url:url,spoolID:c.currentFillID,kind:"HC"),epoch:c.epoch,operationID:proof.operationID)
        }
    }
    public static func printedIDs(_ replacements:[FoilReplacement],receipts:[String])->[String] {
        let confirmed=Set(receipts)
        return replacements.filter{confirmed.contains($0.id)}.map{$0.label.id}
    }
    public static func keys(for labels:[BatchLabel],available:[FoilReplacement])->[String]? {
        guard !labels.isEmpty,labels.count<=BatchLabelPolicy.capacity,Set(labels.map(\.id)).count==labels.count else{return nil}
        let result=labels.compactMap{label in available.first(where:{$0.label==label})?.id}
        return result.count==labels.count ? result:nil
    }
    public static func ordinaryIssued(state:CarrierState,endpoint:ServerEndpoint)->[BatchLabel] {
        let foilIDs=Set(state.carriers.filter{$0.isPackagingFoil}.map(\.id))
        return BatchLabelPolicy.issued(state:state,endpoint:endpoint).filter{!foilIDs.contains($0.id)}
    }
}
