import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct LabelEvidenceBand: Codable, Equatable, Hashable {
    public let minC:Int, maxC:Int, speedMin:Int?, speedMax:Int?
    enum CodingKeys:String,CodingKey{case minC="min_c",maxC="max_c",speedMin="speed_min_mm_s",speedMax="speed_max_mm_s"}
    public func encode(to e:Encoder)throws {var c=e.container(keyedBy:CodingKeys.self);try c.encode(minC,forKey:.minC);try c.encode(maxC,forKey:.maxC);try c.encode(speedMin,forKey:.speedMin);try c.encode(speedMax,forKey:.speedMax)}
    var valid:Bool {guard (100...450).contains(minC),(minC...450).contains(maxC) else{return false};if let s=speedMin,let t=speedMax{return (1...2000).contains(s) && (s...2000).contains(t)};return speedMin==nil && speedMax==nil}
    public var display:String {let t="\(minC)–\(maxC) °C";if let s=speedMin,let e=speedMax{return t+" · \(s)–\(e) mm/s"};return t}
}
public struct LabelEvidenceRange:Codable,Equatable {public let minC:Int,maxC:Int;enum CodingKeys:String,CodingKey{case minC="min_c",maxC="max_c"};var valid:Bool{(0...150).contains(minC) && (minC...150).contains(maxC)}}
public struct ProductLabelEvidence:Codable,Equatable {
    public let nozzleBands:[LabelEvidenceBand],bedRange:LabelEvidenceRange?,spoolHeatBelow:Int?
    enum CodingKeys:String,CodingKey{case nozzleBands="nozzle_bands",bedRange="bed_range",spoolHeatBelow="spool_heat_below_c"}
    public var valid:Bool {nozzleBands.count<=8 && Set(nozzleBands).count==nozzleBands.count && nozzleBands.allSatisfy{$0.valid} && (bedRange?.valid ?? true) && (spoolHeatBelow.map{(20...250).contains($0)} ?? true) && (!nozzleBands.isEmpty || bedRange != nil || spoolHeatBelow != nil)}
    public static func from(_ draft:EnrollmentDraft)->Self? {
        guard draft.labelConflicts.isEmpty,draft.confirmedLabelEvidence==true,draft.temperatureInputValid else{return nil}
        return draft.reviewedTemperatures().evidence
    }
    public func encode(to e:Encoder)throws {var c=e.container(keyedBy:CodingKeys.self);try c.encode(nozzleBands,forKey:.nozzleBands);try c.encode(bedRange,forKey:.bedRange);try c.encode(spoolHeatBelow,forKey:.spoolHeatBelow)}
    public var lines:[String]{var result=nozzleBands.map{"Düse: "+$0.display};if let b=bedRange{result.append("Bett: \(b.minC)–\(b.maxC) °C")};if let h=spoolHeatBelow{result.append("Spule: unter \(h) °C")};return result}
}
public extension EnrollmentDraft {
    func reviewedTemperatures()->(valid:Bool,evidence:ProductLabelEvidence?) {
        func number(_ field:LabelTemperatureField)->Int? {
            let raw=temperatureInput(field).trimmingCharacters(in:.whitespacesAndNewlines)
            guard raw.range(of:#"^[0-9]{1,3}$"#,options:.regularExpression) != nil else{return nil};return Int(raw)
        }
        func blank(_ field:LabelTemperatureField)->Bool {temperatureInput(field).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        func range(_ lo:LabelTemperatureField,_ hi:LabelTemperatureField,_ bounds:ClosedRange<Int>)->(Bool,LabelEvidenceRange?) {
            if blank(lo) && blank(hi){return (true,nil)}
            guard let a=number(lo),let b=number(hi),bounds.contains(a),bounds.contains(b),a<=b else{return (false,nil)}
            return (true,LabelEvidenceRange(minC:a,maxC:b))
        }
        let (nozzleOK,nozzle)=range(.nozzleMin,.nozzleMax,100...450), (bedOK,bed)=range(.bedMin,.bedMax,0...150)
        let spool=number(.spoolHeat)
        guard nozzleOK,bedOK,blank(.spoolHeat) || (spool.map{(20...250).contains($0)} ?? false) else{return (false,nil)}
        let skipped=deferredTemperatureKeys ?? []
        var bands:[LabelEvidenceBand]=[];var insertedPlain=false
        let plain=nozzle.map{LabelEvidenceBand(minC:$0.minC,maxC:$0.maxC,speedMin:nil,speedMax:nil)}
        for band in labelFacts?.nozzleBands ?? [] {
            if band.speedMin==nil && band.speedMax==nil {
                if !insertedPlain,let plain=plain{bands.append(plain);insertedPlain=true}
            }else if !skipped.contains(LabelFacts.nozzleKey(band)) {bands.append(LabelEvidenceBand(minC:band.min,maxC:band.max,speedMin:band.speedMin,speedMax:band.speedMax))}
        }
        if !insertedPlain,let plain=plain{bands.insert(plain,at:0)}
        if bands.isEmpty,bed==nil,spool==nil{return (true,nil)}
        let evidence=ProductLabelEvidence(nozzleBands:bands,bedRange:bed,spoolHeatBelow:spool)
        return evidence.valid ? (true,evidence):(false,nil)
    }
}
public struct LabelEvidenceSnapshot:Decodable {
    public let schema:String,serverID:String,productID:Int,spoolID:Int,productIdentity:String,spoolRowIdentity:String,eligible:Bool,reason:String?,evidence:ProductLabelEvidence?
    enum CodingKeys:String,CodingKey {case schema,eligible,reason,evidence;case serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity"}
    public var valid:Bool{schema=="mobile-inventory-edit-v1" && UUID(uuidString:serverID) != nil && productID>0 && spoolID>0 && Self.hash(productIdentity) && Self.hash(spoolRowIdentity) && (evidence?.valid ?? true)}
    static func hash(_ s:String)->Bool{s.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
}
public struct LabelEvidenceOperation:Codable,Equatable {
    public let operationID:String,serverID:String,productID:Int,spoolID:Int,productIdentity:String,spoolRowIdentity:String,confirmedLabelEvidence:Bool,expectedEvidence:ProductLabelEvidence?,evidence:ProductLabelEvidence
    enum CodingKeys:String,CodingKey{case operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity",confirmedLabelEvidence="confirmed_label_evidence",expectedEvidence="expected_evidence",evidence}
    public static func make(snapshot s:LabelEvidenceSnapshot,evidence:ProductLabelEvidence)->Self? {guard s.valid,s.eligible,evidence.valid,s.evidence==nil || s.evidence==evidence else{return nil};return Self(operationID:UUID().uuidString.lowercased(),serverID:s.serverID,productID:s.productID,spoolID:s.spoolID,productIdentity:s.productIdentity,spoolRowIdentity:s.spoolRowIdentity,confirmedLabelEvidence:true,expectedEvidence:s.evidence,evidence:evidence)}
    public var valid:Bool{UUID(uuidString:operationID) != nil && UUID(uuidString:serverID) != nil && productID>0 && spoolID>0 && LabelEvidenceSnapshot.hash(productIdentity) && LabelEvidenceSnapshot.hash(spoolRowIdentity) && confirmedLabelEvidence && evidence.valid && (expectedEvidence==nil || expectedEvidence==evidence)}
    public func encode(to e:Encoder)throws {var c=e.container(keyedBy:CodingKeys.self);try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(productID,forKey:.productID);try c.encode(spoolID,forKey:.spoolID);try c.encode(productIdentity,forKey:.productIdentity);try c.encode(spoolRowIdentity,forKey:.spoolRowIdentity);try c.encode(confirmedLabelEvidence,forKey:.confirmedLabelEvidence);try c.encode(expectedEvidence,forKey:.expectedEvidence);try c.encode(evidence,forKey:.evidence)}
    public func request(endpoint:ServerEndpoint)throws->URLRequest{guard valid else{throw APIError.invalidData};var r=URLRequest(url:endpoint.url("/mobile/api/v1/product/label-evidence"));r.httpMethod="POST";r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.httpBody=try JSONEncoder().encode(self);return r}
}
public struct LabelEvidenceReceipt:Codable,Equatable {public let status:String,operationID:String?,serverID:String?,productID:Int?,spoolID:Int?,productIdentity:String?,spoolRowIdentity:String?,evidence:ProductLabelEvidence?,replayed:Bool?,reason:String?
    enum CodingKeys:String,CodingKey{case status,evidence,replayed,reason;case operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity"}
    public func matches(_ op:LabelEvidenceOperation)->Bool{status=="APPLIED" && operationID==op.operationID && serverID==op.serverID && productID==op.productID && spoolID==op.spoolID && productIdentity==op.productIdentity && spoolRowIdentity==op.spoolRowIdentity && evidence==op.evidence && replayed != nil}
}
public struct PendingLabelEvidence:Codable,Identifiable,Equatable {
    public var matchedReceipt:LabelEvidenceReceipt?=nil
    public let id:UUID,origin:String,serverID:String,productID:Int,spoolID:Int,enrollmentRowIdentity:String,evidence:ProductLabelEvidence
    public var operation:LabelEvidenceOperation?,conflict:Bool=false
    public init(origin:String,serverID:String,productID:Int,spoolID:Int,enrollmentRowIdentity:String,evidence:ProductLabelEvidence){self.id=UUID();self.origin=origin;self.serverID=serverID;self.productID=productID;self.spoolID=spoolID;self.enrollmentRowIdentity=enrollmentRowIdentity;self.evidence=evidence}
}
