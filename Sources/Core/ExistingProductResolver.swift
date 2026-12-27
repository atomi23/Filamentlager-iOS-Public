import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ExistingProductResolverQuery:Equatable {
    public let serverID:String,vendor:String,name:String,material:String,diameter:Double,nominalGrams:Double,article:String?,form:EnrollmentForm
    public init?(_ op:V5Operation) {
        guard op.valid else{return nil};let b=op.base
        serverID=b.serverID;vendor=b.vendor;name=b.name;material=b.material;diameter=b.diameter;nominalGrams=b.confirmedLabelNetGrams;article=b.articleNumber;form=b.form
    }
    public func matches(_ draft:EnrollmentDraft)->Bool {draft.vendor?.trimmingCharacters(in:.whitespacesAndNewlines)==vendor && draft.name.trimmingCharacters(in:.whitespacesAndNewlines)==name && draft.material.trimmingCharacters(in:.whitespacesAndNewlines)==material && IntakeDraftPolicy.number(draft.diameterText)==diameter && IntakeDraftPolicy.number(draft.labelNet)==nominalGrams && (draft.code.isEmpty ? nil:draft.code)==article && draft.form==form}
    static func norm(_ s:String)->String {s.precomposedStringWithCompatibilityMapping.trimmingCharacters(in:.whitespacesAndNewlines).folding(options:.caseInsensitive,locale:Locale(identifier:"en_US_POSIX"))}
    private static func number(_ d:Double)->String? {guard d.isFinite else{return nil};let s=String(format:"%.6f",locale:Locale(identifier:"en_US_POSIX"),d);return Double(s)==d ? s:nil}
    public func request(endpoint ep:ServerEndpoint)throws->URLRequest {
        guard UUID(uuidString:serverID) != nil,(1...4).contains(diameter),nominalGrams>0,nominalGrams<=50000,
              let d=Self.number(diameter),let n=Self.number(nominalGrams),[vendor,name,material].allSatisfy({!$0.isEmpty && $0.unicodeScalars.count<=128 && !$0.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)})}),EnrollmentOperation.validCode(article) else{throw APIError.invalidData}
        var fields=[("server_id",serverID),("vendor",vendor),("name",name),("material",material),("diameter",d),("nominal_grams",n)];if let article{fields.append(("observed_article",article))}
        let allowed=CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let query=try fields.map{key,value in guard let encoded=value.addingPercentEncoding(withAllowedCharacters:allowed) else{throw APIError.invalidData};return key+"="+encoded}.joined(separator:"&")
        let path="/mobile/api/v1/enroll/v4/resolve-existing";guard path.utf8.count+1+query.utf8.count<=2048,var parts=URLComponents(url:ep.url(path),resolvingAgainstBaseURL:false) else{throw APIError.invalidData};parts.percentEncodedQuery=query
        guard let url=parts.url,ep.owns(url) else{throw APIError.invalidData};var r=URLRequest(url:url);r.httpMethod="GET";r.setValue("application/json",forHTTPHeaderField:"Accept");r.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");return r
    }
}
public struct ExistingProductResolverCandidate:Decodable {
    public let productID:Int,productRowIdentity:String,product:EnrollmentProductFields,archivedCount:Int,activeCount:Int
    enum CodingKeys:String,CodingKey{case product;case productID="product_id",productRowIdentity="product_row_identity",archivedCount="archived_count",activeCount="active_count"}
}
public struct ExistingProductResolverResponse:Decodable {
    public let schema:String,status:String,serverID:String,articleRelation:String?,candidate:ExistingProductResolverCandidate?,physicalIdentityInferred:Bool?,registrationAuthorized:Bool?,reason:String?
    enum CodingKeys:String,CodingKey{case schema,status,candidate,reason;case serverID="server_id",articleRelation="article_relation",physicalIdentityInferred="physical_identity_inferred",registrationAuthorized="registration_authorized"}
    public func proves(_ q:ExistingProductResolverQuery)->Bool {
        guard schema=="existing-product-resolver-v1",status=="CANDIDATE_REQUIRES_CONFIRMATION",serverID==q.serverID,physicalIdentityInferred==false,registrationAuthorized==false,reason==nil,let c=candidate,c.productID>0,c.productRowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,(0...10000).contains(c.archivedCount),(0...10000).contains(c.activeCount),c.archivedCount+c.activeCount<=10000 else{return false}
        let p=c.product,n=ExistingProductResolverQuery.norm
        guard n(p.vendor)==n(q.vendor),n(p.name)==n(q.name),n(p.material)==n(q.material),p.diameter==q.diameter,p.netGrams==q.nominalGrams,p.packageForm==nil || p.packageForm==q.form else{return false}
        switch articleRelation {case "NOT_PROVIDED":return q.article==nil;case "EXACT_PRODUCT_ARTICLE":guard let a=q.article,let b=p.articleNumber else{return false};return a.caseInsensitiveCompare(b) == .orderedSame;case "UNMAPPED_OBSERVATION":return q.article != nil && p.articleNumber==nil;default:return false}
    }
    public func matchesDetail(_ p:EnrollmentProduct,query q:ExistingProductResolverQuery)->Bool {
        guard proves(q),let c=candidate,p.valid,p.eligible,p.serverID==q.serverID,p.productID==c.productID,p.productRowIdentity==c.productRowIdentity,p.existingSpoolIDs.count==c.activeCount+c.archivedCount else{return false}
        let a=p.product,b=c.product
        return a.vendor==b.vendor && a.name==b.name && a.material==b.material && a.diameter==b.diameter && a.netGrams==b.netGrams && a.articleNumber==b.articleNumber && a.packageForm==b.packageForm
    }
    public func exactHold(_ q:ExistingProductResolverQuery)->Bool {schema=="existing-product-resolver-v1" && status=="HOLD" && serverID==q.serverID && candidate==nil && reason != nil && physicalIdentityInferred==nil && registrationAuthorized==nil}
}
public struct ExistingProductResolverProof {
    public let origin:String,rejectedOperationID:String,draftID:UUID,query:ExistingProductResolverQuery,response:ExistingProductResolverResponse,product:EnrollmentProduct
    public init(origin:String,rejectedOperationID:String,draftID:UUID,query:ExistingProductResolverQuery,response:ExistingProductResolverResponse,product:EnrollmentProduct){self.origin=origin;self.rejectedOperationID=rejectedOperationID;self.draftID=draftID;self.query=query;self.response=response;self.product=product}
    public func matches(job:PendingV5,draft:EnrollmentDraft,serverID:String?)->Bool {origin==job.origin && origin==draft.origin && draftID==job.draftID && draftID==draft.draftID && rejectedOperationID==job.id && serverID==query.serverID && job.exactDuplicateProductRejection && ExistingProductResolverQuery(job.operation)==query && query.matches(draft) && response.matchesDetail(product,query:query)}
}
