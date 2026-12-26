import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct NewProductPreflight:Decodable {
    public let schema:String
    public let serverID:String
    public let catalogIdentity:String
    public let capability:String
    enum CodingKeys:String,CodingKey{case schema,capability;case serverID="server_id",catalogIdentity="catalog_identity"}
    public var valid:Bool {schema=="mobile-inventory-edit-v1" && capability=="confirmed-new-product-v1" && UUID(uuidString:serverID) != nil && catalogIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
}
public struct NewProductOperation:Codable,Equatable {
    public let operationID:String
    public let serverID:String
    public let catalogIdentity:String
    public let confirmedNewPhysical:Bool
    public let confirmedProductFacts:Bool
    public let confirmedCreateVendor:Bool
    public let vendor:String
    public let name:String
    public let material:String
    public let colorHex:String
    public let diameter:Double
    public let density:Double
    public let confirmedLabelNetGrams:Double
    public let form:EnrollmentForm
    public let articleNumber:String?
    public let manufacturerSerial:String?
    public let manufacturerLabelSN:String?
    public let carrierKind:CarrierKind?
    public let confirmedCarrierKind:Bool?
    public let location:String?
    enum CodingKeys:String,CodingKey {
        case operationID="operation_id",serverID="server_id",catalogIdentity="catalog_identity",confirmedNewPhysical="confirmed_new_physical",confirmedProductFacts="confirmed_product_facts",confirmedCreateVendor="confirmed_create_vendor",colorHex="color_hex",confirmedLabelNetGrams="confirmed_label_net_grams",articleNumber="article_number",manufacturerSerial="manufacturer_serial",manufacturerLabelSN="manufacturer_label_sn",carrierKind="carrier_kind",confirmedCarrierKind="confirmed_carrier_kind";case vendor,name,material,diameter,density,form,location
    }
    public static func make(preflight:NewProductPreflight,draft:EnrollmentDraft,productConfirmed:Bool,physicalConfirmed:Bool,createVendor:Bool)->NewProductOperation? {
        guard preflight.valid,PrintedManufacturerLabelSN.clean(draft.printedLabelSN)==nil,draft.carrierKind==nil else{return nil}
        return makeConfirmedDraft(serverID:preflight.serverID,catalogIdentity:preflight.catalogIdentity,draft:draft,productConfirmed:productConfirmed,physicalConfirmed:physicalConfirmed,createVendor:createVendor)
    }
    static func makeConfirmedDraft(serverID:String,catalogIdentity:String,draft:EnrollmentDraft,productConfirmed:Bool,physicalConfirmed:Bool,createVendor:Bool)->NewProductOperation? {
        guard productConfirmed,physicalConfirmed,draft.missingFacts.isEmpty,let vendor=draft.vendor,let color=draft.color,
              let diameter=Double((draft.diameterText ?? "").replacingOccurrences(of:",",with:".")),let density=Double((draft.densityText ?? "").replacingOccurrences(of:",",with:".")),
              let net=Double(draft.labelNet.replacingOccurrences(of:",",with:".")),let form=draft.form else{return nil}
        let op=NewProductOperation(operationID:UUID().uuidString.lowercased(),serverID:serverID,catalogIdentity:catalogIdentity,confirmedNewPhysical:true,confirmedProductFacts:true,confirmedCreateVendor:createVendor,vendor:vendor.trimmingCharacters(in:.whitespacesAndNewlines),name:draft.name.trimmingCharacters(in:.whitespacesAndNewlines),material:draft.material.trimmingCharacters(in:.whitespacesAndNewlines),colorHex:color.hex,diameter:diameter,density:density,confirmedLabelNetGrams:net,form:form,articleNumber:draft.code.isEmpty ? nil:draft.code,manufacturerSerial:draft.serial.isEmpty ? nil:draft.serial,manufacturerLabelSN:PrintedManufacturerLabelSN.clean(draft.printedLabelSN),carrierKind:draft.carrierKind,confirmedCarrierKind:draft.carrierKind?.confirmed,location:draft.location.isEmpty ? nil:draft.location)
        return op.valid ? op:nil
    }
    private static func validText(_ string:String)->Bool {
        !string.isEmpty && string.count<=64 && string==string.trimmingCharacters(in:.whitespacesAndNewlines) && !string.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)})
    }
    public var valid:Bool {
        guard UUID(uuidString:operationID) != nil,operationID==operationID.lowercased(),UUID(uuidString:serverID) != nil,catalogIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              confirmedNewPhysical,confirmedProductFacts,Self.validText(vendor),Self.validText(name),Self.validText(material),colorHex.range(of:#"^[0-9A-F]{6}$"#,options:.regularExpression) != nil,
              diameter.isFinite,(1...4).contains(diameter),density.isFinite,(0.1...30).contains(density),confirmedLabelNetGrams.isFinite,confirmedLabelNetGrams>0,confirmedLabelNetGrams<=50000,
              EnrollmentOperation.validCode(articleNumber),EnrollmentOperation.validCode(manufacturerSerial),PrintedManufacturerLabelSN.valid(manufacturerLabelSN),CarrierKind.valid(carrierKind,confirmed:confirmedCarrierKind,form:form),MobileEditOperation.validValue(location,field:.location) else{return false}
        if let article=articleNumber,let serial=manufacturerSerial,article.caseInsensitiveCompare(serial) == .orderedSame{return false}
        if let serial=manufacturerSerial,let raw=manufacturerLabelSN,serial.caseInsensitiveCompare(raw) == .orderedSame{return false}
        return true
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(catalogIdentity,forKey:.catalogIdentity)
        try c.encode(confirmedNewPhysical,forKey:.confirmedNewPhysical);try c.encode(confirmedProductFacts,forKey:.confirmedProductFacts);try c.encode(confirmedCreateVendor,forKey:.confirmedCreateVendor)
        try c.encode(vendor,forKey:.vendor);try c.encode(name,forKey:.name);try c.encode(material,forKey:.material);try c.encode(colorHex,forKey:.colorHex)
        try c.encode(diameter,forKey:.diameter);try c.encode(density,forKey:.density);try c.encode(confirmedLabelNetGrams,forKey:.confirmedLabelNetGrams);try c.encode(form,forKey:.form)
        try c.encode(articleNumber,forKey:.articleNumber);try c.encode(manufacturerSerial,forKey:.manufacturerSerial);if let carrierKind{try c.encode(manufacturerLabelSN,forKey:.manufacturerLabelSN);try c.encode(carrierKind,forKey:.carrierKind);try c.encode(confirmedCarrierKind,forKey:.confirmedCarrierKind)}else{try c.encodeIfPresent(manufacturerLabelSN,forKey:.manufacturerLabelSN)};try c.encode(location,forKey:.location)
    }
    public func request(endpoint ep:ServerEndpoint)throws->URLRequest {
        guard valid,manufacturerLabelSN==nil,carrierKind==nil else{throw APIError.invalidData}
        var r=URLRequest(url:ep.url("/mobile/api/v1/enroll/new-product"));r.httpMethod = "POST"
        r.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];r.httpBody=try encoder.encode(self);return r
    }
}
public struct NewProductReceipt:Codable,Equatable {
    public let status:String
    public let operationID:String?
    public let serverID:String?
    public let productID:Int?
    public let vendorID:Int?
    public let spoolID:Int?
    public let rowIdentity:String?
    public let spoolReference:String?
    public let form:EnrollmentForm?
    public let initialWeight:Double?
    public let remainingWeight:Double?
    public let replayed:Bool?
    public let reason:String?
    enum CodingKeys:String,CodingKey{case status,form,replayed,reason;case operationID="operation_id",serverID="server_id",productID="product_id",vendorID="vendor_id",spoolID="spool_id",rowIdentity="row_identity",spoolReference="spool_reference",initialWeight="initial_weight",remainingWeight="remaining_weight"}
    public func matches(_ operation:NewProductOperation)->Bool {
        guard status=="APPLIED",operationID==operation.operationID,serverID==operation.serverID,let product=productID,product>0,let vendor=vendorID,vendor>0,
              let spool=spoolID,spool>0,let identity=rowIdentity,identity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              form==operation.form,initialWeight==operation.confirmedLabelNetGrams,remainingWeight==operation.confirmedLabelNetGrams,replayed != nil else{return false}
        return spoolReference=="HL-"+String(repeating:"0",count:max(0,6-String(spool).count))+String(spool)
    }
}
public struct PendingNewProduct:Codable,Identifiable,Equatable {
    public var id:String{operation.operationID}
    public let origin:String
    public let draftID:UUID
    public let operation:NewProductOperation
    public var status:MobileQueueStatus
    public var message:String?
    public var matchedReceipt:NewProductReceipt?=nil
}
