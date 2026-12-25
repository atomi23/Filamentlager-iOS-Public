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
