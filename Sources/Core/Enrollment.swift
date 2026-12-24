import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum EnrollmentForm:String,CaseIterable,Codable,Hashable {case spool,refillPack="refill_pack";public var display:String{self == .spool ? "Komplettrolle":"Refill-Packung"}}
public struct EnrollmentProductFields:Decodable {
    public let vendor:String
    public let name:String
    public let material:String
    public let diameter:Double
    public let netGrams:Double
    public let articleNumber:String?
    public let packageForm:EnrollmentForm?
    enum CodingKeys:String,CodingKey{case vendor,name,material,diameter;case netGrams="net_grams",articleNumber="article_number",packageForm="package_form"}
}
public struct EnrollmentProduct:Decodable {
    public let schema:String
    public let serverID:String
    public let productID:Int
    public let productRowIdentity:String
    public let product:EnrollmentProductFields
    public let existingSpoolIDs:[Int]
    public let eligible:Bool
    public let reason:String?
    enum CodingKeys:String,CodingKey{case schema,product,eligible,reason;case serverID="server_id",productID="product_id",productRowIdentity="product_row_identity",existingSpoolIDs="existing_spool_ids"}
    public var valid:Bool {
        schema=="mobile-inventory-edit-v1" && UUID(uuidString:serverID) != nil && productID>0 &&
        productRowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        product.netGrams.isFinite && product.netGrams>0 && product.diameter.isFinite && product.diameter>0 &&
        !product.vendor.isEmpty && !product.name.isEmpty && !product.material.isEmpty &&
        existingSpoolIDs.count<=10000 && existingSpoolIDs.allSatisfy{$0>0} && Set(existingSpoolIDs).count==existingSpoolIDs.count
    }
}
public struct PackagingLookup:Decodable {
    public let filamentID:Int?
    enum CodingKeys:String,CodingKey{case filamentID="filament_id"}
}
public struct EnrollmentOperation:Codable,Equatable {
    public let operationID:String
    public let serverID:String
    public let productID:Int
    public let productRowIdentity:String
    public let expectedExistingSpoolIDs:[Int]
    public let confirmedNewPhysical:Bool
    public let confirmedLabelNetGrams:Double
    public let form:EnrollmentForm
    public let articleNumber:String?
    public let manufacturerSerial:String?
    public let location:String?
    enum CodingKeys:String,CodingKey {
        case operationID="operation_id",serverID="server_id",productID="product_id",productRowIdentity="product_row_identity",expectedExistingSpoolIDs="expected_existing_spool_ids",confirmedNewPhysical="confirmed_new_physical",confirmedLabelNetGrams="confirmed_label_net_grams",articleNumber="article_number",manufacturerSerial="manufacturer_serial";case form,location
    }
    public static func validCode(_ code:String?)->Bool {
        guard let c=code else{return true}
        return c.range(of:#"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}$"#,options:.regularExpression) != nil &&
        c.range(of:#"^HL-[0-9]+$"#,options:[.regularExpression,.caseInsensitive]) == nil
    }
    public static func make(product p:EnrollmentProduct,confirmed:Bool,labelNet:Double,form:EnrollmentForm,article:String?,serial:String?,location:String?)->EnrollmentOperation? {
        guard p.valid,p.eligible,confirmed,labelNet.isFinite,labelNet==p.product.netGrams,
              p.product.packageForm==nil || p.product.packageForm==form,
              validCode(article),validCode(serial),MobileEditOperation.validValue(location,field:.location) else{return nil}
        if let article=article {guard let known=p.product.articleNumber,article.caseInsensitiveCompare(known) == .orderedSame else{return nil}}
        if let serial=serial,let code=article ?? p.product.articleNumber,serial.caseInsensitiveCompare(code) == .orderedSame{return nil}
        let op=EnrollmentOperation(operationID:UUID().uuidString.lowercased(),serverID:p.serverID,productID:p.productID,productRowIdentity:p.productRowIdentity,expectedExistingSpoolIDs:p.existingSpoolIDs,confirmedNewPhysical:true,confirmedLabelNetGrams:labelNet,form:form,articleNumber:article,manufacturerSerial:serial,location:location)
        return op.valid ? op:nil
    }
    public var valid:Bool {
        UUID(uuidString:operationID) != nil && operationID==operationID.lowercased() && UUID(uuidString:serverID) != nil && productID>0 &&
        productRowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        expectedExistingSpoolIDs.count<=10000 && expectedExistingSpoolIDs.allSatisfy{$0>0} && Set(expectedExistingSpoolIDs).count==expectedExistingSpoolIDs.count &&
        confirmedNewPhysical && confirmedLabelNetGrams.isFinite && confirmedLabelNetGrams>0 &&
        Self.validCode(articleNumber) && Self.validCode(manufacturerSerial) && MobileEditOperation.validValue(location,field:.location)
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(productID,forKey:.productID);try c.encode(productRowIdentity,forKey:.productRowIdentity)
        try c.encode(expectedExistingSpoolIDs,forKey:.expectedExistingSpoolIDs);try c.encode(confirmedNewPhysical,forKey:.confirmedNewPhysical);try c.encode(confirmedLabelNetGrams,forKey:.confirmedLabelNetGrams);try c.encode(form,forKey:.form)
        try c.encode(articleNumber,forKey:.articleNumber);try c.encode(manufacturerSerial,forKey:.manufacturerSerial);try c.encode(location,forKey:.location)
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var request=URLRequest(url:endpoint.url("/mobile/api/v1/enroll"))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];request.httpBody=try encoder.encode(self)
        return request
    }
}
public struct EnrollmentReceipt:Decodable {
    public let status:String
    public let operationID:String?
    public let serverID:String?
    public let productID:Int?
    public let spoolID:Int?
    public let rowIdentity:String?
    public let spoolReference:String?
    public let form:EnrollmentForm?
    public let initialWeight:Double?
    public let remainingWeight:Double?
    public let replayed:Bool?
    public let reason:String?
    enum CodingKeys:String,CodingKey {case status,form,replayed,reason;case operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",rowIdentity="row_identity",spoolReference="spool_reference",initialWeight="initial_weight",remainingWeight="remaining_weight"}
    public func matches(_ op:EnrollmentOperation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,productID==op.productID,
              let sid=spoolID,sid>0,!op.expectedExistingSpoolIDs.contains(sid),let identity=rowIdentity,identity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              form==op.form,initialWeight==op.confirmedLabelNetGrams,remainingWeight==op.confirmedLabelNetGrams,replayed != nil else{return false}
        return spoolReference=="HL-"+String(repeating:"0",count:max(0,6-String(sid).count))+String(sid)
    }
}
public struct PendingEnrollment:Codable,Identifiable,Equatable {
    public var id:String{operation.operationID}
    public let origin:String
    public let draftID:UUID
    public let operation:EnrollmentOperation
    public var status:MobileQueueStatus
    public var message:String?
}
public struct EnrollmentDraft:Codable,Equatable {
    public let draftID:UUID
    public let origin:String
    public var serverID:String?
    public var code:String
    public var name:String
    public var material:String
    public var labelNet:String
    public var serial:String
    public var location:String
    public var form:EnrollmentForm?
    public var productID:Int?
    public init(origin:String,serverID:String?,code:String="",name:String="",material:String="",labelNet:String="",serial:String="",location:String="",form:EnrollmentForm?=nil,productID:Int?=nil){
        self.draftID=UUID();self.origin=origin;self.serverID=serverID;self.code=code;self.name=name;self.material=material;self.labelNet=labelNet;self.serial=serial;self.location=location;self.form=form;self.productID=productID
    }
}
