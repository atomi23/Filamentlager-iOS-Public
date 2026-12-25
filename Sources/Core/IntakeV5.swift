import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum IntakeCondition:String,Codable,Equatable {case sealed,used,unknown}
public enum DensityProvenance:String,Codable,Equatable {case manufacturerValue="manufacturer_value",userApprovedMaterialEstimate="user_approved_material_estimate"}
public enum RemainingProvenance:String,Codable,Equatable {case labelNominal="label_nominal",userEstimate="user_estimate",measuredNet="measured_net"}
public enum AutomaticDensitySource:Equatable {
    case manufacturerLabel,catalogEstimate,materialEstimate
    public var provenance:DensityProvenance{self == .manufacturerLabel ? .manufacturerValue:.userApprovedMaterialEstimate}
    public var display:String{switch self{case .manufacturerLabel:return "Herstelleretikett";case .catalogEstimate:return "Katalogwert (geschätzt)";case .materialEstimate:return "Materialrichtwert (geschätzt)"}}
}
public struct AutomaticDensitySuggestion:Equatable {
    public let value:Double
    public let source:AutomaticDensitySource
}
public enum IntakeDraftPolicy {
    public static func number(_ text:String?)->Double? {
        guard let text=text,let value=Double(text.replacingOccurrences(of:",",with:".")),value.isFinite else{return nil};return value
    }
    public static func materialDensityReference(_ material:String)->Double? {
        switch material.trimmingCharacters(in:.whitespacesAndNewlines).uppercased(){case "PETG":return 1.27;case "PLA":return 1.24;case "ABS":return 1.04;default:return nil}
    }
    /// Never change an existing product or an explicitly confirmed density.
    /// Only plain material classes may use their established approximate reference without a separate prompt.
    public static func automaticDensity(_ draft:EnrollmentDraft)->AutomaticDensitySuggestion? {
        guard draft.productID==nil else{return nil}
        let current=number(draft.densityText)
        if draft.confirmedLabelEvidence==true,let label=draft.labelFacts?.density,label.isFinite,(0.1...30).contains(label),
           current==nil || current==label {
            return AutomaticDensitySuggestion(value:label,source:.manufacturerLabel)
        }
        let material=draft.material.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        guard let reference=materialDensityReference(material) else{return nil}
        let name=draft.name.lowercased()
        // Material often says PLA/PETG even on specialty packages; do not infer a base-polymer density.
        let special=["pla+","pla +","petg+","abs+","plus","silk","matte","matt","wood","holz","carbon","fiber","fibre","glas","glass","glow","metal","metall","marble","marmor","stone","stein","foam","schaum","lightweight","lw-","tough","high speed","high-speed","blend","reinforced","filled","gefüllt","verbund","esd","conductive","flamm","htpla","hyper","rapid","cf "," gf","-cf","-gf"]
        let tokens=Set(name.split(whereSeparator:{!$0.isLetter && !$0.isNumber}).map(String.init))
        guard !special.contains(where:{name.contains($0)}),!tokens.contains("cf"),!tokens.contains("gf") else{return nil}
        let suggestion:AutomaticDensitySuggestion
        if let hint=draft.catalogDensityHint,hint.isFinite,(0.1...30).contains(hint){
            suggestion=AutomaticDensitySuggestion(value:hint,source:.catalogEstimate)
        }else{suggestion=AutomaticDensitySuggestion(value:reference,source:.materialEstimate)}
        guard current==nil || current==suggestion.value else{return nil}
        return suggestion
    }
    public static func prepareAutomaticDensity(_ draft:inout EnrollmentDraft)->Bool {
        guard !densityValid(draft),let suggestion=automaticDensity(draft) else{return false}
        draft.densityText=String(suggestion.value);draft.densityProvenance=suggestion.source.provenance
        // Estimates become approved only on the final physical-role confirmation.
        draft.confirmedDensityEstimate=false
        return true
    }
    public static func confirmAutomaticDensity(_ draft:inout EnrollmentDraft)->Bool {
        if densityValid(draft){return true}
        guard let suggestion=automaticDensity(draft),suggestion.source.provenance == .userApprovedMaterialEstimate,
              draft.densityProvenance==suggestion.source.provenance,number(draft.densityText)==suggestion.value else{return false}
        draft.confirmedDensityEstimate=true
        return true
    }
    public static func remainingValid(_ draft:EnrollmentDraft)->Bool {
        guard let condition=draft.condition,let nominal=number(draft.labelNet),nominal>0,let value=number(draft.remainingText),value>=0,value<=nominal,
              let provenance=draft.remainingProvenance,draft.confirmedRemaining==true else{return false}
        switch condition {
        case .sealed:return value==nominal && provenance == .labelNominal
        case .used:return draft.form == .spool && (provenance == .userEstimate || provenance == .measuredNet)
        case .unknown:return false
        }
    }
    public static func densityValid(_ draft:EnrollmentDraft)->Bool {
        guard let density=number(draft.densityText),(0.1...30).contains(density),let provenance=draft.densityProvenance else{return false}
        return draft.confirmedDensityEstimate == (provenance == .userApprovedMaterialEstimate)
    }
}
public struct V5Preflight:Decodable {
    public let schema:String
    public let serverID:String
    public let catalogIdentity:String
    public let capability:String
    public var manufacturerLabelSNMaxLength:Int?=nil
    public var carrierKinds:[CarrierKind]?=nil
    public var retirementEnabled:Bool?=nil
    enum CodingKeys:String,CodingKey{case schema,capability;case serverID="server_id",catalogIdentity="catalog_identity",manufacturerLabelSNMaxLength="manufacturer_label_sn_max_length",carrierKinds="carrier_kinds",retirementEnabled="retirement_enabled"}
    public var supportsCarrierKind:Bool{capability=="confirmed-new-product-v4-carrier-kind" && manufacturerLabelSNMaxLength==64 && carrierKinds?.count==3 && Set(carrierKinds ?? [])==Set(CarrierKind.allCases) && retirementEnabled==false}
    public var supportsRepeatableSN:Bool{(capability=="confirmed-new-product-v3-provenance-repeatable-label-sn" && manufacturerLabelSNMaxLength==64) || supportsCarrierKind}
    public var valid:Bool {schema=="mobile-inventory-edit-v1" && (capability=="confirmed-new-product-v2-provenance" || supportsRepeatableSN) && UUID(uuidString:serverID) != nil && catalogIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
}
public struct V5Operation:Codable,Equatable {
    public let base:NewProductOperation
    public let densityProvenance:DensityProvenance
    public let confirmedDensityEstimate:Bool
    public let condition:IntakeCondition
    public let remainingGrams:Double
    public let remainingProvenance:RemainingProvenance
    public let confirmedRemaining:Bool
    public var operationID:String{base.operationID}
    public var serverID:String{base.serverID}
    public static func make(preflight:V5Preflight,draft:EnrollmentDraft,productConfirmed:Bool,physicalConfirmed:Bool,createVendor:Bool)->V5Operation? {
        guard preflight.valid,preflight.supportsCarrierKind==(draft.carrierKind != nil),(preflight.supportsCarrierKind || preflight.supportsRepeatableSN==(PrintedManufacturerLabelSN.clean(draft.printedLabelSN) != nil)),IntakeDraftPolicy.densityValid(draft),IntakeDraftPolicy.remainingValid(draft),
              let density=draft.densityProvenance,let estimated=draft.confirmedDensityEstimate,let condition=draft.condition,
              let remaining=IntakeDraftPolicy.number(draft.remainingText),let remainingSource=draft.remainingProvenance,
              let base=NewProductOperation.makeConfirmedDraft(serverID:preflight.serverID,catalogIdentity:preflight.catalogIdentity,draft:draft,productConfirmed:productConfirmed,physicalConfirmed:physicalConfirmed,createVendor:createVendor) else{return nil}
        let op=V5Operation(base:base,densityProvenance:density,confirmedDensityEstimate:estimated,condition:condition,remainingGrams:remaining,remainingProvenance:remainingSource,confirmedRemaining:true)
        return op.valid ? op:nil
    }
    public var valid:Bool {
        guard base.valid,confirmedRemaining,remainingGrams.isFinite,remainingGrams>=0,remainingGrams<=base.confirmedLabelNetGrams,
              confirmedDensityEstimate==(densityProvenance == .userApprovedMaterialEstimate) else{return false}
        switch condition{case .sealed:return remainingProvenance == .labelNominal && remainingGrams==base.confirmedLabelNetGrams
        case .used:return base.form == .spool && (remainingProvenance == .userEstimate || remainingProvenance == .measuredNet)
        case .unknown:return false}
    }
    public func request(endpoint ep:ServerEndpoint)throws->URLRequest {
        guard valid,var body=try JSONSerialization.jsonObject(with:JSONEncoder().encode(base)) as? [String:Any] else{throw APIError.invalidData}
        body["density_provenance"]=densityProvenance.rawValue;body["confirmed_density_estimate"]=confirmedDensityEstimate;body["condition"]=condition.rawValue
        body["remaining_grams"]=remainingGrams;body["remaining_provenance"]=remainingProvenance.rawValue;body["confirmed_remaining"]=confirmedRemaining
        let path=base.carrierKind != nil ? "/mobile/api/v1/enroll/new-product-v7":(base.manufacturerLabelSN == nil ? "/mobile/api/v1/enroll/new-product-v5":"/mobile/api/v1/enroll/new-product-v6");var r=URLRequest(url:ep.url(path));r.httpMethod = "POST";r.setValue(ep.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.httpBody=try JSONSerialization.data(withJSONObject:body,options:[.sortedKeys]);return r
    }
}
public struct V5Receipt:Decodable {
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
    public let densityProvenance:DensityProvenance?
    public let remainingProvenance:RemainingProvenance?
    public let automaticUsageProvenanceOK:Bool?
    public let replayed:Bool?
    public let reason:String?
    public var manufacturerLabelSN:String?=nil
    public var manufacturerLabelSNProvenance:String?=nil
    public var carrierKind:CarrierKind?=nil
    public var carrierKindSource:String?=nil
    public var carrierKindRevision:String?=nil
    enum CodingKeys:String,CodingKey{case status,form,replayed,reason;case manufacturerLabelSN="manufacturer_label_sn",manufacturerLabelSNProvenance="manufacturer_label_sn_provenance",carrierKind="carrier_kind",carrierKindSource="carrier_kind_source",carrierKindRevision="carrier_kind_revision",operationID="operation_id",serverID="server_id",productID="product_id",vendorID="vendor_id",spoolID="spool_id",rowIdentity="row_identity",spoolReference="spool_reference",initialWeight="initial_weight",remainingWeight="remaining_weight",densityProvenance="density_provenance",remainingProvenance="remaining_provenance",automaticUsageProvenanceOK="automatic_usage_provenance_ok"}
    public func matches(_ op:V5Operation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,let product=productID,product>0,let vendor=vendorID,vendor>0,let id=spoolID,id>0,
              let identity=rowIdentity,identity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              form==op.base.form,initialWeight==op.base.confirmedLabelNetGrams,remainingWeight==op.remainingGrams,densityProvenance==op.densityProvenance,remainingProvenance==op.remainingProvenance,automaticUsageProvenanceOK == (op.densityProvenance == .manufacturerValue && op.remainingProvenance != .userEstimate),replayed != nil,manufacturerLabelSN==op.base.manufacturerLabelSN,manufacturerLabelSNProvenance==(op.base.manufacturerLabelSN == nil ? nil:"printed_label_repeatable"),carrierKind==op.base.carrierKind,carrierKindSource==op.base.carrierKind.flatMap(CarrierKind.source),carrierKindRevision==(op.base.carrierKind == nil ? nil:op.operationID) else{return false}
        return spoolReference=="HL-"+String(repeating:"0",count:max(0,6-String(id).count))+String(id)
    }
}
public struct PendingV5:Codable,Identifiable,Equatable {
    public var id:String{operation.operationID}
    public let origin:String
    public let draftID:UUID
    public let operation:V5Operation
    public var status:MobileQueueStatus
    public var message:String?
    public var kindSupersession:EnrollmentKindSupersession?=nil
}

/// One explicit user confirmation either starts one operation or rechecks its durable original.
public enum IntakeSubmitDecision:Equatable {
    case blocked,newOperation,retryEnrollment,retryV5
    public static func choose(busy:Bool,handedOff:Bool,active:Bool,remainingValid:Bool,enrollment:MobileQueueStatus?,v5:MobileQueueStatus?)->Self {
        guard !busy,!handedOff,active else{return .blocked}
        if enrollment != nil && v5 != nil{return .blocked}
        if let status=enrollment{return status == .uncertain ? .retryEnrollment:.blocked}
        if let status=v5{return status == .uncertain ? .retryV5:.blocked}
        return remainingValid ? .newOperation:.blocked
    }
}
