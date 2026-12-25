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
public struct EnrollmentDraftColor:Codable,Equatable,Identifiable {
    public var id:String{name+"|"+hex}
    public let name:String
    public let hex:String
    /// Generic swatches represent an approximate human-selected color, never a manufacturer code.
    public let exactHex:Bool
    public static let swatches:[EnrollmentDraftColor]=[
        .init(name:"Rot",hex:"D32F2F",exactHex:false),.init(name:"Orange",hex:"F57C00",exactHex:false),
        .init(name:"Gelb",hex:"FBC02D",exactHex:false),.init(name:"GrÃ¼n",hex:"388E3C",exactHex:false),
        .init(name:"Blau",hex:"1976D2",exactHex:false),.init(name:"Violett",hex:"7B1FA2",exactHex:false),
        .init(name:"Rosa",hex:"E91E63",exactHex:false),.init(name:"Schwarz",hex:"000000",exactHex:false),
        .init(name:"WeiÃŸ",hex:"FFFFFF",exactHex:false),.init(name:"Grau",hex:"808080",exactHex:false),
        .init(name:"Braun",hex:"795548",exactHex:false),.init(name:"Beige",hex:"D7C2A3",exactHex:false)
    ]
    public static func custom(name:String,hex:String,exact:Bool)->EnrollmentDraftColor? {
        let title=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty,title.count<=64,let parsed=FilamentColor.parse(hex),parsed.hex.count==6 else{return nil}
        return EnrollmentDraftColor(name:title,hex:parsed.hex,exactHex:exact)
    }
    public func matchesExact(_ colors:[FilamentColor])->Bool {
        guard exactHex,colors.count==1,let color=colors.first,color.alpha==255 else{return false}
        return String(color.hex.prefix(6))==hex
    }
}
public enum DraftFactStep:String,CaseIterable,Identifiable,Hashable {
    case vendor,material,name,color,weight,diameter,density
    public var id:String{rawValue}
    public var title:String {
        switch self{case .vendor:return "Hersteller";case .material:return "Material";case .name:return "Produktname";case .color:return "Farbe";case .weight:return "Nettogewicht";case .diameter:return "Durchmesser";case .density:return "Dichte"}
    }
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
    public var vendor:String?
    public var color:EnrollmentDraftColor?
    public var diameterText:String?
    public var densityText:String?
    public var condition:IntakeCondition?
    public var densityProvenance:DensityProvenance?
    public var confirmedDensityEstimate:Bool?
    public var remainingText:String?
    public var remainingProvenance:RemainingProvenance?
    public var confirmedRemaining:Bool?
    public var labelFacts:LabelFacts?
    public var confirmedLabelEvidence:Bool?
    public var catalogDensityHint:Double?
    public init(origin:String,serverID:String?,code:String="",name:String="",material:String="",labelNet:String="",serial:String="",location:String="",form:EnrollmentForm?=nil,productID:Int?=nil,vendor:String?=nil,color:EnrollmentDraftColor?=nil,diameterText:String?=nil,densityText:String?=nil){
        self.draftID=UUID();self.origin=origin;self.serverID=serverID;self.code=code;self.name=name;self.material=material;self.labelNet=labelNet;self.serial=serial;self.location=location;self.form=form;self.productID=productID;self.vendor=vendor;self.color=color;self.diameterText=diameterText;self.densityText=densityText
    }
}

public extension EnrollmentDraft {
    private func nonblank(_ value:String?)->Bool {!(value ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private func positive(_ value:String?)->Bool {
        guard let value=value,let number=Double(value.replacingOccurrences(of:",",with:".")) else{return false};return number.isFinite && number>0
    }
    mutating func absorbLabel(_ facts:LabelFacts) {
        var incoming=facts
        confirmedLabelEvidence=false
        if !code.isEmpty,!incoming.articleCandidates.isEmpty,!incoming.articleCandidates.contains(where:{$0.caseInsensitiveCompare(code) == .orderedSame}){
            incoming.articleCandidates.append(code);incoming.articleCode=nil;code=""
        }
        labelFacts=incoming
        if name.isEmpty{name=facts.name ?? ""}
        if material.isEmpty{material=facts.material ?? ""}
        if code.isEmpty{code=incoming.articleCode ?? ""}
        if labelNet.isEmpty,let n=facts.netGrams{labelNet=String(n)}
        if diameterText==nil,let d=facts.diameter{diameterText=String(d)}
        if vendor==nil{vendor=facts.vendor}
        if densityText==nil,let d=facts.density{densityText=String(d)}
    }
    var catalogFacts:LabelFacts {
        var facts=LabelFacts()
        facts.name=name;facts.material=material;facts.vendor=vendor
        facts.diameter=IntakeDraftPolicy.number(diameterText);facts.netGrams=IntakeDraftPolicy.number(labelNet)
        return facts
    }
    func matchingCatalog(_ suggestions:[CatalogSuggestion])->[CatalogSuggestion] {
        guard let key=catalogFacts.catalogKey else{return []}
        return suggestions.filter{item in
            guard item.row.key==key else{return false}
            if let vendor=vendor,!vendor.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,LabelFacts.norm(vendor) != LabelFacts.norm(item.maker){return false}
            if let form=form,let refill=item.row.isRefill,(form == .refillPack) != refill{return false}
            return true
        }
    }
    /// Only call after deliberate confirmation of the displayed exact catalog suggestion.
    mutating func applyCatalog(_ item:CatalogSuggestion)->Bool {
        guard matchingCatalog([item]).count==1 else{return false}
        if !nonblank(vendor){vendor=item.maker}
        if color==nil,let hex=item.row.colorHex {color=EnrollmentDraftColor.custom(name:name,hex:hex,exact:false)}
        if densityText==nil,let d=item.row.density,d.isFinite,(0.1...30).contains(d){catalogDensityHint=d;densityText=String(d)}
        // Community catalog hints never claim manufacturer's evidence or auto-confirm estimates.
        return true
    }
    var missingFacts:[DraftFactStep] {
        DraftFactStep.allCases.filter{step in
            switch step {
            case .vendor:return !nonblank(vendor)
            case .material:return !nonblank(material)
            case .name:return !nonblank(name)
            case .color:return color==nil
            case .weight:return !positive(labelNet)
            case .diameter:return !positive(diameterText)
            case .density:return !positive(densityText)
            }
        }
    }
}
