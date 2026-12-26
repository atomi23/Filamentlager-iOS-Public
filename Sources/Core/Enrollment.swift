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
    public var densityProvenance:String?=nil
    public var densityValue:Double?=nil
    enum CodingKeys:String,CodingKey{case schema,product,eligible,reason;case densityProvenance="density_provenance",densityValue="density_value";case serverID="server_id",productID="product_id",productRowIdentity="product_row_identity",existingSpoolIDs="existing_spool_ids"}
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
public enum PrintedManufacturerLabelSN {
    public static func valid(_ value:String?)->Bool {
        guard let value else{return true}
        return EnrollmentOperation.validCode(value) && value.range(of:#"^(?:HL|HC|RP)-"#,options:[.regularExpression,.caseInsensitive])==nil && !value.contains("://")
    }
    public static func clean(_ value:String?)->String? {
        guard let value else{return nil};let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines);return trimmed.isEmpty ? nil:trimmed
    }
}
public enum KnownProductMatch:Equatable { case exact,nameDiffers,hardConflict }
public enum KnownProductMatchPolicy {
    public static func normalizedName(_ name:String,material:String)->String {
        let stripped=name.replacingOccurrences(of:#"\s*\(Altbestand\)\s*$"#,with:"",options:[.regularExpression,.caseInsensitive])
        var result=LabelFacts.norm(stripped);let m=LabelFacts.norm(material)
        if result.hasPrefix(m+" "){result=String(result.dropFirst(m.count+1))};return result
    }
    public static func evaluate(_ draft:EnrollmentDraft,product p:EnrollmentProduct,verifiedServerID:String?,knownColorHex:String?=nil)->KnownProductMatch {
        guard p.valid,p.eligible,p.serverID==verifiedServerID else{return .hardConflict}
        let f=p.product
        let exactCode = !draft.code.isEmpty && f.articleNumber?.caseInsensitiveCompare(draft.code) == .orderedSame
        if !draft.code.isEmpty && !exactCode{return .hardConflict}
        if draft.code.isEmpty {
            guard let vendor=draft.vendor,LabelFacts.norm(vendor)==LabelFacts.norm(f.vendor),
                  !draft.material.isEmpty,LabelFacts.norm(draft.material)==LabelFacts.norm(f.material),
                  let diameter=IntakeDraftPolicy.number(draft.diameterText),abs(diameter-f.diameter)<0.000001,
                  let net=IntakeDraftPolicy.number(draft.labelNet),abs(net-f.netGrams)<0.000001,
                  !draft.name.isEmpty,normalizedName(draft.name,material:f.material)==normalizedName(f.name,material:f.material) else{return .hardConflict}
        }
        if (!draft.material.isEmpty && LabelFacts.norm(draft.material) != LabelFacts.norm(f.material)) || (IntakeDraftPolicy.number(draft.diameterText).map{abs($0-f.diameter)>0.000001}==true) || (draft.vendor.map{!$0.isEmpty && LabelFacts.norm($0) != LabelFacts.norm(f.vendor)}==true) || (IntakeDraftPolicy.number(draft.labelNet).map{abs($0-f.netGrams)>0.000001}==true) || (f.packageForm != nil && f.packageForm != draft.form){return .hardConflict}
        if let color=draft.color,color.exactHex,let knownColorHex,color.hex.caseInsensitiveCompare(knownColorHex) != .orderedSame{return .hardConflict}
        if !draft.name.isEmpty,normalizedName(draft.name,material:f.material) != normalizedName(f.name,material:f.material){return .nameDiffers}
        return .exact
    }
    public static func displayNumber(_ value:Double)->String {
        let f=NumberFormatter();f.locale=Locale(identifier:"de_DE");f.numberStyle = .decimal;f.maximumFractionDigits=3;f.minimumFractionDigits=0;f.usesGroupingSeparator=false
        return f.string(from:NSNumber(value:value)) ?? "-"
    }
}
public struct KnownUsedEnrollmentCapability:Decodable {
    public let schema:String,serverID:String,capability:String
    public let carrierKinds:[CarrierKind],conditions:[IntakeCondition],remainingProvenances:[RemainingProvenance]
    public let maxLength:Int
    public let retirementEnabled:Bool,ownershipChanged:Bool
    enum CodingKeys:String,CodingKey{case schema,capability,conditions;case serverID="server_id",carrierKinds="carrier_kinds",remainingProvenances="remaining_provenances",maxLength="manufacturer_label_sn_max_length",retirementEnabled="retirement_enabled",ownershipChanged="ownership_changed"}
    public var valid:Bool {schema=="mobile-carrier-kind-v1" && capability=="confirmed-existing-product-v4-condition-provenance" && UUID(uuidString:serverID) != nil && carrierKinds.count==3 && Set(carrierKinds)==Set(CarrierKind.allCases) && conditions.count==2 && conditions.contains(.sealed) && conditions.contains(.used) && remainingProvenances.count==3 && remainingProvenances.contains(.labelNominal) && remainingProvenances.contains(.userEstimate) && remainingProvenances.contains(.measuredNet) && maxLength==64 && !retirementEnabled && !ownershipChanged}
    public static func usedWeightMatches(nominal:Double,remaining:Double,used:Double?)->Bool{guard nominal.isFinite,remaining.isFinite,let used=used,used.isFinite,nominal>=remaining,remaining>=0,used>=0 else{return false};return abs(used-(nominal-remaining))<=0.000001}
    public static func densityValid(_ value:String?)->Bool{["manufacturer_value","user_approved_material_estimate","legacy_unknown"].contains(value ?? "")}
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
    public let manufacturerLabelSN:String?
    public let carrierKind:CarrierKind?
    public let confirmedCarrierKind:Bool?
    public let location:String?
    public var condition:IntakeCondition?=nil
    public var remainingGrams:Double?=nil
    public var remainingProvenance:RemainingProvenance?=nil
    public var confirmedRemaining:Bool?=nil
    public var expectedDensityProvenance:String?=nil
    public var expectedDensityValue:Double?=nil
    enum CodingKeys:String,CodingKey {
        case operationID="operation_id",serverID="server_id",productID="product_id",productRowIdentity="product_row_identity",expectedExistingSpoolIDs="expected_existing_spool_ids",confirmedNewPhysical="confirmed_new_physical",confirmedLabelNetGrams="confirmed_label_net_grams",articleNumber="article_number",manufacturerSerial="manufacturer_serial",manufacturerLabelSN="manufacturer_label_sn",carrierKind="carrier_kind",confirmedCarrierKind="confirmed_carrier_kind";case form,location,condition;case remainingGrams="remaining_grams",remainingProvenance="remaining_provenance",confirmedRemaining="confirmed_remaining",expectedDensityProvenance="expected_density_provenance",expectedDensityValue="expected_density_value"
    }
    public static func validCode(_ code:String?)->Bool {
        guard let c=code else{return true}
        return c.range(of:#"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}$"#,options:.regularExpression) != nil &&
        c.range(of:#"^HL-[0-9]+$"#,options:[.regularExpression,.caseInsensitive]) == nil
    }
    public static func make(product p:EnrollmentProduct,confirmed:Bool,labelNet:Double,form:EnrollmentForm,article:String?,serial:String?,location:String?,manufacturerLabelSN:String?=nil,carrierKind:CarrierKind?=nil,condition:IntakeCondition?=nil,remainingGrams:Double?=nil,remainingProvenance:RemainingProvenance?=nil,confirmedRemaining:Bool?=nil)->EnrollmentOperation? {
        guard p.valid,p.eligible,confirmed,labelNet.isFinite,labelNet==p.product.netGrams,
              p.product.packageForm==nil || p.product.packageForm==form,
              validCode(article),validCode(serial),PrintedManufacturerLabelSN.valid(manufacturerLabelSN),CarrierKind.valid(carrierKind,confirmed:carrierKind?.confirmed,form:form),MobileEditOperation.validValue(location,field:.location) else{return nil}
        if let article=article {guard let known=p.product.articleNumber,article.caseInsensitiveCompare(known) == .orderedSame else{return nil}}
        if let serial=serial,let code=article ?? p.product.articleNumber,serial.caseInsensitiveCompare(code) == .orderedSame{return nil}
        var op=EnrollmentOperation(operationID:UUID().uuidString.lowercased(),serverID:p.serverID,productID:p.productID,productRowIdentity:p.productRowIdentity,expectedExistingSpoolIDs:p.existingSpoolIDs,confirmedNewPhysical:true,confirmedLabelNetGrams:labelNet,form:form,articleNumber:article,manufacturerSerial:serial,manufacturerLabelSN:manufacturerLabelSN,carrierKind:carrierKind,confirmedCarrierKind:carrierKind?.confirmed,location:location)
        if let condition=condition{op.condition=condition;op.remainingGrams=remainingGrams;op.remainingProvenance=remainingProvenance;op.confirmedRemaining=confirmedRemaining;op.expectedDensityProvenance=p.densityProvenance;op.expectedDensityValue=p.densityValue}
        return op.valid ? op:nil
    }
    public var conditionValid:Bool {
        guard let condition=condition else{return remainingGrams==nil && remainingProvenance==nil && confirmedRemaining==nil && expectedDensityProvenance==nil && expectedDensityValue==nil}
        guard KnownUsedEnrollmentCapability.densityValid(expectedDensityProvenance),let density=expectedDensityValue,density.isFinite,(0.1...30).contains(density),carrierKind != nil,confirmedRemaining==true,let grams=remainingGrams,grams.isFinite,grams>=0,grams<=confirmedLabelNetGrams else{return false}
        switch condition{case .sealed:return remainingProvenance == .labelNominal && grams==confirmedLabelNetGrams
        case .used:return form == .spool && (remainingProvenance == .userEstimate || remainingProvenance == .measuredNet)
        case .unknown:return false}
    }
    public var valid:Bool {
        UUID(uuidString:operationID) != nil && operationID==operationID.lowercased() && UUID(uuidString:serverID) != nil && productID>0 &&
        productRowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        expectedExistingSpoolIDs.count<=10000 && expectedExistingSpoolIDs.allSatisfy{$0>0} && Set(expectedExistingSpoolIDs).count==expectedExistingSpoolIDs.count &&
        conditionValid && confirmedNewPhysical && confirmedLabelNetGrams.isFinite && confirmedLabelNetGrams>0 &&
        Self.validCode(articleNumber) && Self.validCode(manufacturerSerial) && PrintedManufacturerLabelSN.valid(manufacturerLabelSN) && CarrierKind.valid(carrierKind,confirmed:confirmedCarrierKind,form:form) && (manufacturerSerial == nil || manufacturerLabelSN == nil || manufacturerSerial!.caseInsensitiveCompare(manufacturerLabelSN!) != .orderedSame) && MobileEditOperation.validValue(location,field:.location)
    }
    public func encode(to encoder:Encoder)throws {
        var c=encoder.container(keyedBy:CodingKeys.self)
        try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(productID,forKey:.productID);try c.encode(productRowIdentity,forKey:.productRowIdentity)
        try c.encode(expectedExistingSpoolIDs,forKey:.expectedExistingSpoolIDs);try c.encode(confirmedNewPhysical,forKey:.confirmedNewPhysical);try c.encode(confirmedLabelNetGrams,forKey:.confirmedLabelNetGrams);try c.encode(form,forKey:.form)
        try c.encode(articleNumber,forKey:.articleNumber);try c.encode(manufacturerSerial,forKey:.manufacturerSerial);if let carrierKind{try c.encode(manufacturerLabelSN,forKey:.manufacturerLabelSN);try c.encode(carrierKind,forKey:.carrierKind);try c.encode(confirmedCarrierKind,forKey:.confirmedCarrierKind)}else{try c.encodeIfPresent(manufacturerLabelSN,forKey:.manufacturerLabelSN)};try c.encode(location,forKey:.location);try c.encodeIfPresent(condition,forKey:.condition);try c.encodeIfPresent(remainingGrams,forKey:.remainingGrams);try c.encodeIfPresent(remainingProvenance,forKey:.remainingProvenance);try c.encodeIfPresent(confirmedRemaining,forKey:.confirmedRemaining);try c.encodeIfPresent(expectedDensityProvenance,forKey:.expectedDensityProvenance);try c.encodeIfPresent(expectedDensityValue,forKey:.expectedDensityValue)
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        let path=condition != nil ? "/mobile/api/v1/enroll/v4":(carrierKind != nil ? "/mobile/api/v1/enroll/v3":(manufacturerLabelSN == nil ? "/mobile/api/v1/enroll":"/mobile/api/v1/enroll/v2"))
        var request=URLRequest(url:endpoint.url(path))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];let data=try encoder.encode(self)
        if condition != nil {guard var body=try JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw APIError.invalidData};body.removeValue(forKey:"expected_density_provenance");body.removeValue(forKey:"expected_density_value");request.httpBody=try JSONSerialization.data(withJSONObject:body,options:[.sortedKeys])}else{request.httpBody=data}
        return request
    }
}
public struct RepeatableLabelSNCapability:Decodable {
    public let schema:String,serverID:String,capability:String
    public let maxLength:Int
    enum CodingKeys:String,CodingKey{case schema,capability;case serverID="server_id",maxLength="manufacturer_label_sn_max_length"}
    public var valid:Bool {schema=="mobile-inventory-edit-v1" && capability=="confirmed-existing-product-v2-repeatable-label-sn" && UUID(uuidString:serverID) != nil && maxLength==64}
}
public struct SpoolPrintedLabelSN:Decodable {
    public let schema:String,serverID:String,rowIdentity:String
    public let spoolID:Int
    public let manufacturerLabelSN:String?,manufacturerLabelSNProvenance:String?
    public let editable:Bool
    public let reason:String?
    public let matchingPrintedLabelCount:Int?,matchingLegacyIndividualSerialCount:Int?
    public var hasRepeatedPrintedLabel:Bool{(matchingPrintedLabelCount ?? 0)>0 || (matchingLegacyIndividualSerialCount ?? 0)>0}
    enum CodingKeys:String,CodingKey{case schema,editable,reason;case matchingPrintedLabelCount="matching_printed_label_count",matchingLegacyIndividualSerialCount="matching_legacy_individual_serial_count";case serverID="server_id",spoolID="spool_id",rowIdentity="row_identity",manufacturerLabelSN="manufacturer_label_sn",manufacturerLabelSNProvenance="manufacturer_label_sn_provenance"}
    public var valid:Bool {schema=="mobile-maker-label-sn-v1" && UUID(uuidString:serverID) != nil && spoolID>0 && rowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil && PrintedManufacturerLabelSN.valid(manufacturerLabelSN) && manufacturerLabelSNProvenance==(manufacturerLabelSN == nil ? nil:"printed_label_repeatable")}
    public func matches(serverID:String,spoolID:Int,rowIdentity:String,raw:String)->Bool {valid && self.serverID==serverID && self.spoolID==spoolID && self.rowIdentity==rowIdentity && manufacturerLabelSN==raw && manufacturerLabelSNProvenance=="printed_label_repeatable"}
}
public struct EnrollmentReceipt:Codable,Equatable {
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
    public var manufacturerLabelSN:String?=nil
    public var manufacturerLabelSNProvenance:String?=nil
    public var carrierKind:CarrierKind?=nil
    public var carrierKindSource:String?=nil
    public var carrierKindRevision:String?=nil
    public var condition:IntakeCondition?=nil
    public var densityProvenance:String?=nil
    public var densityValue:Double?=nil
    public var remainingProvenance:RemainingProvenance?=nil
    public var automaticUsageProvenanceOK:Bool?=nil
    enum CodingKeys:String,CodingKey {case status,form,replayed,reason,condition;case densityProvenance="density_provenance",densityValue="density_value",remainingProvenance="remaining_provenance",automaticUsageProvenanceOK="automatic_usage_provenance_ok";case manufacturerLabelSN="manufacturer_label_sn",manufacturerLabelSNProvenance="manufacturer_label_sn_provenance",carrierKind="carrier_kind",carrierKindSource="carrier_kind_source",carrierKindRevision="carrier_kind_revision",operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",rowIdentity="row_identity",spoolReference="spool_reference",initialWeight="initial_weight",remainingWeight="remaining_weight"}
    public func matches(_ op:EnrollmentOperation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,productID==op.productID,
              let sid=spoolID,sid>0,!op.expectedExistingSpoolIDs.contains(sid),let identity=rowIdentity,identity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              form==op.form,initialWeight==op.confirmedLabelNetGrams,remainingWeight==(op.remainingGrams ?? op.confirmedLabelNetGrams),condition==op.condition,densityProvenance==op.expectedDensityProvenance,densityValue==op.expectedDensityValue,remainingProvenance==op.remainingProvenance,automaticUsageProvenanceOK==(op.condition==nil ? nil:(op.expectedDensityProvenance=="manufacturer_value" && op.remainingProvenance != .userEstimate)),replayed != nil,manufacturerLabelSN==op.manufacturerLabelSN,manufacturerLabelSNProvenance==(op.manufacturerLabelSN == nil ? nil:"printed_label_repeatable"),carrierKind==op.carrierKind,carrierKindSource==op.carrierKind.flatMap(CarrierKind.source),carrierKindRevision==(op.carrierKind == nil ? nil:op.operationID) else{return false}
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
    public var kindSupersession:EnrollmentKindSupersession?=nil
    public var matchedReceipt:EnrollmentReceipt?=nil
}
public struct EnrollmentDraftColor:Codable,Equatable,Identifiable {
    public var id:String{name+"|"+hex}
    public let name:String
    public let hex:String
    /// Generic swatches represent an approximate human-selected color, never a manufacturer code.
    public let exactHex:Bool
    public static let swatches:[EnrollmentDraftColor]=[
        .init(name:"Rot",hex:"D32F2F",exactHex:false),.init(name:"Orange",hex:"F57C00",exactHex:false),
        .init(name:"Gelb",hex:"FBC02D",exactHex:false),.init(name:"Grün",hex:"388E3C",exactHex:false),
        .init(name:"Blau",hex:"1976D2",exactHex:false),.init(name:"Violett",hex:"7B1FA2",exactHex:false),
        .init(name:"Rosa",hex:"E91E63",exactHex:false),.init(name:"Schwarz",hex:"000000",exactHex:false),
        .init(name:"Weiß",hex:"FFFFFF",exactHex:false),.init(name:"Grau",hex:"808080",exactHex:false),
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
/// Only per-field observations are persisted. Raw OCR text, images and camera frames stay out.
public struct LabelConflict:Codable,Equatable,Identifiable,Sendable {
    public let id:String
    public let title:String
    public let options:[String]
}

private extension LabelFacts {
    static func title(_ field:String)->String {
        switch field {
        case "vendor":return "Hersteller"
        case "material":return "Material"
        case "name":return "Produktname"
        case "weight":return "Netto (g)"
        case "diameter":return "Durchmesser (mm)"
        case "density":return "Dichte (g/cm³)"
        case "colorName":return "Farbname"
        case "code":return "Artikelcode"
        case "printedSN":return "Gedrucktes S/N"
        case "batch":return "Chargenaufdruck (lokal)"
        case "unclassifiedTemp":return "Temperatur-Aufdruck (nicht Düse/Bett zugeordnet)"
        case "sku":return "SKU"
        case "ean":return "EAN"
        case "filamentCode":return "Filament-Code"
        case "form":return "Packungsart"
        case "tolerance":return "Toleranz (mm)"
        case "spoolHeat":return "Spulenhitze unter (°C)"
        case "bed":return "Druckbett (°C)"
        case "drying":return "Trocknung"
        default:return "Düse (°C)"+(field=="nozzle" ? "":" · "+String(field.dropFirst(7))+" mm/s")
        }
    }
    var readings:[String:[String]] {
        var result=alternatives ?? [:]
        func add(_ field:String,_ value:String?){
            guard let v=value?.trimmingCharacters(in:.whitespacesAndNewlines),!v.isEmpty,
                  result[field]?.contains(where:{$0.caseInsensitiveCompare(v) == .orderedSame}) != true else{return}
            result[field,default:[]].append(v)
        }
        add("vendor",vendor);add("material",material);add("name",name);add("colorName",colorName)
        add("weight",netGrams.map{String($0)});add("diameter",diameter.map{String($0)})
        add("tolerance",toleranceMM.map{String($0)});add("density",density.map{String($0)})
        add("code",articleCode);add("printedSN",printedLabelSN)
        for v in articleCandidates{add("code",v)}
        for v in printedLabelSNCandidates ?? []{add("printedSN",v)}
        add("sku",sku);add("ean",ean);add("filamentCode",filamentCode);add("batch",printedBatch)
        if let a=unclassifiedTempMin,let b=unclassifiedTempMax{add("unclassifiedTemp","\(a)–\(b)")}
        if let isRefill{add("form",isRefill ? "Refill":"Komplettrolle")}
        if let a=bedMin,let b=bedMax{add("bed","\(a)–\(b)")}
        if let a=dryingC,let b=dryingHours{add("drying","\(a) °C / \(b) h")}
        if let a=spoolHeatBelow{add("spoolHeat",String(a))}
        for band in nozzleBands{add(Self.nozzleKey(band),"\(band.min)–\(band.max)")}
        if nozzleBands.isEmpty,let a=nozzleMin,let b=nozzleMax{add("nozzle","\(a)–\(b)")}
        return result
    }
    mutating func setReading(_ field:String,_ value:String) {
        func range(_ v:String)->(Int,Int)? {
            let pair=v.split(separator:"–")
            guard pair.count==2,let a=Int(pair[0]),let b=Int(pair[1]) else{return nil}
            return (a,b)
        }
        switch field {
        case "name":name=value
        case "material":material=value
        case "vendor":vendor=value
        case "colorName":colorName=value
        case "weight":netGrams=Double(value)
        case "diameter":diameter=Double(value)
        case "density":density=Double(value)
        case "tolerance":toleranceMM=Double(value)
        case "code":articleCode=value;articleCandidates=[value]
        case "printedSN":printedLabelSN=value;printedLabelSNCandidates=[value]
        case "batch":printedBatch=value
        case "unclassifiedTemp":if let (a,b)=range(value),a>=0,b<=450,a<=b{unclassifiedTempMin=a;unclassifiedTempMax=b}
        case "form":isRefill=(value=="Refill")
        case "sku":sku=value
        case "ean":ean=value
        case "filamentCode":filamentCode=value
        case "spoolHeat":spoolHeatBelow=Int(value)
        case "bed":if let (a,b)=range(value){bedMin=a;bedMax=b}
        case "drying":
            let parts=value.split(separator:" ")
            if parts.count==5,let c=Int(parts[0]),let h=Double(parts[3]){dryingC=c;dryingHours=h}
        default:
            guard field.hasPrefix("nozzle"),let (a,b)=range(value) else{return}
            let speed=range(String(field.dropFirst(7)))
            let band=LabelTemperatureBand(min:a,max:b,speedMin:speed?.0,speedMax:speed?.1)
            if let i=nozzleBands.firstIndex(where:{Self.nozzleKey($0)==field}){nozzleBands[i]=band}
            else{nozzleBands.append(band)}
            nozzleMin=nozzleBands.first?.min;nozzleMax=nozzleBands.first?.max
        }
    }
}

extension LabelFacts {
    internal static func nozzleKey(_ band:LabelTemperatureBand)->String {
        guard let a=band.speedMin,let b=band.speedMax else{return "nozzle"}
        return "nozzle \(a)–\(b)"
    }
}

public enum LabelTemperatureField:String,CaseIterable {case nozzleMin,nozzleMax,bedMin,bedMax,spoolHeat}

public struct EnrollmentDraft:Codable,Equatable {
    public let draftID:UUID
    public let origin:String
    public var serverID:String?
    public var code:String
    public var name:String
    public var material:String
    public var labelNet:String
    public var serial:String
    public var printedLabelSN:String?
    public var carrierKind:CarrierKind?
    public var location:String
    public var form:EnrollmentForm?
    public var productID:Int?
    public var vendor:String?
    public var color:EnrollmentDraftColor?
    public var manualColorEditorName:String?
    public var manualColorEditorHex:String?
    public var manualColorEditorExact:Bool?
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
    // Explicit user edits stay separate from the OCR source and survive draft persistence.
    public var manualTemperatureInput:[String:String]?
    public var deferredTemperatureKeys:[String]?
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
    var labelConflicts:[LabelConflict]{labelFacts?.unresolved ?? []}
    var preferredColorDescription:String? {
        [color?.name,labelFacts?.colorName,Optional(name)].compactMap{$0?.trimmingCharacters(in:.whitespacesAndNewlines)}.first{!$0.isEmpty && $0.count<=64}
    }
    var colorEditorSeed:(name:String,hex:String,exact:Bool) {
        (manualColorEditorName ?? preferredColorDescription ?? "",manualColorEditorHex ?? color?.hex ?? "",manualColorEditorExact ?? color?.exactHex ?? false)
    }
    mutating func editColorName(_ value:String){manualColorEditorName=value}
    mutating func editColorHex(_ value:String){manualColorEditorHex=value;manualColorEditorExact=false}
    mutating func confirmColorHexEvidence(_ confirmed:Bool){
        manualColorEditorExact=confirmed && EnrollmentDraftColor.custom(name:colorEditorSeed.name,hex:colorEditorSeed.hex,exact:false) != nil
    }
    mutating func confirmColorEditor()->Bool {
        let seed=colorEditorSeed
        guard let chosen=EnrollmentDraftColor.custom(name:seed.name,hex:seed.hex,exact:seed.exact) else{return false}
        color=chosen;manualColorEditorName=chosen.name;manualColorEditorHex=chosen.hex;manualColorEditorExact=chosen.exactHex;return true
    }
    mutating func chooseVisualSwatch(_ entry:EnrollmentDraftColor)->Bool {
        guard !entry.exactHex else{return false}
        let title=manualColorEditorName?.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let chosen=EnrollmentDraftColor.custom(name:(title?.isEmpty==false ? title:nil) ?? preferredColorDescription ?? entry.name,hex:entry.hex,exact:false) else{return false}
        color=chosen;manualColorEditorName=chosen.name;manualColorEditorHex=chosen.hex;manualColorEditorExact=false;return true
    }
    var temperatureInputValid:Bool { reviewedTemperatures().valid }
    func temperatureInput(_ field:LabelTemperatureField)->String {
        if let entered=manualTemperatureInput?[field.rawValue]{return entered}
        let facts=labelFacts
        let plain=facts?.nozzleBands.filter{$0.speedMin==nil && $0.speedMax==nil} ?? []
        let fallback=(facts?.nozzleBands.isEmpty ?? true)
        let skipped=deferredTemperatureKeys ?? []
        let value:Int?
        switch field {
        case .nozzleMin:value=skipped.contains("nozzle") ? nil : (plain.count==1 ? plain.first?.min : (fallback ? facts?.nozzleMin:nil))
        case .nozzleMax:value=skipped.contains("nozzle") ? nil : (plain.count==1 ? plain.first?.max : (fallback ? facts?.nozzleMax:nil))
        case .bedMin:value=skipped.contains("bed") ? nil:facts?.bedMin
        case .bedMax:value=skipped.contains("bed") ? nil:facts?.bedMax
        case .spoolHeat:value=skipped.contains("spoolHeat") ? nil:facts?.spoolHeatBelow
        }
        return value.map{String($0)} ?? ""
    }
    mutating func setTemperatureInput(_ field:LabelTemperatureField,_ value:String){
        // Freeze both endpoints at the first edit; later photos are evidence, not replacements.
        let related:[LabelTemperatureField]
        switch field {case .nozzleMin,.nozzleMax:related=[.nozzleMin,.nozzleMax];case .bedMin,.bedMax:related=[.bedMin,.bedMax];case .spoolHeat:related=[.spoolHeat]}
        let prior=related.map{($0.rawValue,temperatureInput($0))}
        var fields=manualTemperatureInput ?? [:]
        for (k,v) in prior where fields[k]==nil{fields[k]=v}
        fields[field.rawValue]=value;manualTemperatureInput=fields;confirmedLabelEvidence=false
    }
    mutating func resetTemperatureInput(){manualTemperatureInput=nil;confirmedLabelEvidence=false}
    mutating func deferTemperatureConflict(_ key:String){
        guard key=="bed" || key=="spoolHeat" || key=="unclassifiedTemp" || key=="nozzle" || key.hasPrefix("nozzle "),var facts=labelFacts,let conflict=facts.unresolved?.first(where:{$0.id==key}) else{return}
        var notes=facts.temperatureContextNotes ?? []
        for value in conflict.options {let line=LabelFacts.title(key)+": "+value;if !notes.contains(line),notes.count<24{notes.append(line)}}
        facts.temperatureContextNotes=notes;facts.unresolved?.removeAll{$0.id==key};if facts.unresolved?.isEmpty==true{facts.unresolved=nil};labelFacts=facts
        var keys=deferredTemperatureKeys ?? [];if !keys.contains(key){keys.append(key)};deferredTemperatureKeys=keys
        switch key{case "bed":setTemperatureInput(.bedMin,"");setTemperatureInput(.bedMax,"");case "nozzle":setTemperatureInput(.nozzleMin,"");setTemperatureInput(.nozzleMax,"");case "spoolHeat":setTemperatureInput(.spoolHeat,"");default:break}
        confirmedLabelEvidence=false
    }
    var labelSourceLines:[String] {
        guard let facts=labelFacts else{return []}
        let sources=facts.fieldSources ?? [:]
        return sources.keys.sorted().map{LabelFacts.title($0)+" · "+(sources[$0] ?? []).joined(separator:", ")}
    }
    private func enteredLabelValues()->[String:String] {
        var result=["name":name,"material":material,"vendor":vendor ?? "","code":code,
                    "printedSN":printedLabelSN ?? "","colorName":color?.name ?? ""]
        if let form{result["form"]=form == .refillPack ? "Refill":"Komplettrolle"}
        for (field,input) in [("diameter",diameterText),("weight",Optional(labelNet)),("density",densityText)] {
            if let input {result[field]=IntakeDraftPolicy.number(input).map{String($0)} ?? input}
        }
        return result.filter{!$0.value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    private mutating func applyLabelValue(_ field:String,_ value:String){
        switch field {
        case "name":name=value
        case "material":material=value
        case "vendor":vendor=value
        case "code":code=value
        case "printedSN":printedLabelSN=value
        case "diameter":diameterText=value
        case "density":densityText=value;densityProvenance=nil;confirmedDensityEstimate=false
        case "weight":labelNet=value;confirmedRemaining=false
        case "form":
            form=value=="Refill" ? .refillPack:.spool
            if form == .refillPack{carrierKind=nil}
        case "colorName":
            // Text never establishes an RGB value. A different explicit choice needs a fresh swatch.
            if let selected=color,selected.name.caseInsensitiveCompare(value) != .orderedSame{color=nil;manualColorEditorName=nil;manualColorEditorHex=nil;manualColorEditorExact=nil}
        default:break
        }
    }
    mutating func absorbLabel(_ facts:LabelFacts) {
        confirmedLabelEvidence=false
        var merged=labelFacts ?? LabelFacts()
        let current=enteredLabelValues()
        let prior=merged.readings
        let photo=(merged.photoCount ?? (labelFacts==nil ? 0:1))+1
        let source="Foto \(photo)"
        var sources=merged.fieldSources ?? [:]
        var conflicts=merged.unresolved ?? []
        let incoming=facts.readings
        for key in incoming.keys.sorted() {
            var options:[String]=[]
            func add(_ value:String){
                if !options.contains(where:{$0.caseInsensitiveCompare(value) == .orderedSame}){options.append(value)}
            }
            if let value=current[key]{
                add(value)
                if prior[key]?.contains(value) != true{sources[key]=["Eingabe"]}
            }
            if let pending=conflicts.first(where:{$0.id==key}){
                pending.options.forEach(add)
            }else if current[key]==nil{
                (prior[key] ?? []).forEach(add)
            }
            (incoming[key] ?? []).forEach(add)
            guard let chosen=options.first else{continue}
            if sources[key]==nil,prior[key] != nil{sources[key]=["Entwurf"]}
            sources[key,default:[]].append(source)
            if options.count>1 {
                conflicts.removeAll{$0.id==key}
                let title=LabelFacts.title(key)+" · "+(sources[key] ?? []).joined(separator:", ")
                conflicts.append(LabelConflict(id:key,title:title,options:options))
                continue
            }
            merged.setReading(key,chosen)
            if current[key]==nil,key != "form"{applyLabelValue(key,chosen)}
        }
        var tempNotes=merged.temperatureContextNotes ?? []
        for line in facts.temperatureContextNotes ?? [] where !tempNotes.contains(line) && tempNotes.count<24{tempNotes.append(line)}
        merged.temperatureContextNotes=tempNotes.isEmpty ? nil:tempNotes
        merged.fieldSources=sources;merged.photoCount=photo
        merged.unresolved=conflicts.isEmpty ? nil:conflicts
        merged.alternatives=nil
        labelFacts=merged
    }
    mutating func resolveLabelConflict(_ id:String,choosing value:String){
        guard var facts=labelFacts,let conflict=facts.unresolved?.first(where:{$0.id==id}),conflict.options.contains(value) else{return}
        facts.setReading(id,value)
        if enteredLabelValues()[id] != value{applyLabelValue(id,value)}
        facts.unresolved?.removeAll{$0.id==id}
        if facts.unresolved?.isEmpty==true{facts.unresolved=nil}
        facts.fieldSources?[id,default:[]].append("Auswahl bestätigt")
        deferredTemperatureKeys?.removeAll{$0==id}
        switch id {
        case "bed":manualTemperatureInput?.removeValue(forKey:LabelTemperatureField.bedMin.rawValue);manualTemperatureInput?.removeValue(forKey:LabelTemperatureField.bedMax.rawValue)
        case "nozzle":manualTemperatureInput?.removeValue(forKey:LabelTemperatureField.nozzleMin.rawValue);manualTemperatureInput?.removeValue(forKey:LabelTemperatureField.nozzleMax.rawValue)
        case "spoolHeat":manualTemperatureInput?.removeValue(forKey:LabelTemperatureField.spoolHeat.rawValue)
        default:break
        }
        labelFacts=facts
        confirmedLabelEvidence=false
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
        if color==nil,let hex=item.row.colorHex {color=EnrollmentDraftColor.custom(name:preferredColorDescription ?? name,hex:hex,exact:false)}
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


/// Successful enrollment handoff retained locally, never a new write authorization.
public struct EnrollmentContinuation:Codable,Equatable {
    public let origin:String,serverID:String,rowIdentity:String,operationID:String
    public let draftID:UUID
    public let spoolID:Int
    public init(origin:String,serverID:String,rowIdentity:String,operationID:String,draftID:UUID,spoolID:Int){self.origin=origin;self.serverID=serverID;self.rowIdentity=rowIdentity;self.operationID=operationID;self.draftID=draftID;self.spoolID=spoolID}
    public var valid:Bool{!origin.isEmpty && UUID(uuidString:serverID) != nil && UUID(uuidString:operationID) != nil && spoolID>0 && rowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
    public func matches(origin:String,serverID:String?,rowIdentity:String?,spoolID:Int)->Bool{valid && self.origin==origin && self.serverID==serverID && self.rowIdentity==rowIdentity && self.spoolID==spoolID}
}


/// One exact read-only catalog attempt per normalized draft signature. No fuzzy matching or identity changes.
public struct CatalogLookupAttemptKey:Hashable {
    public let draftID:UUID,origin:String,serverID:String?,key:String,vendor:String
    public static func make(draft:EnrollmentDraft,origin:String,serverID:String?)->Self? {
        guard draft.origin==origin,let key=draft.catalogFacts.catalogKey else{return nil}
        if let expected=draft.serverID,let serverID,expected != serverID{return nil}
        return Self(draftID:draft.draftID,origin:origin,serverID:serverID,key:key,vendor:LabelFacts.norm(draft.vendor ?? ""))
    }
}
