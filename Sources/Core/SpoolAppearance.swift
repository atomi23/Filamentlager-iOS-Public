import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func designUUID(_ value:String)->Bool {value==value.lowercased() && UUID(uuidString:value) != nil}
private func designHash(_ value:String)->Bool {value.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
private func designHC(_ value:String)->Bool {value.range(of:#"^HC-[A-F0-9]{16}$"#,options:.regularExpression) != nil}

public enum SpoolBodyStyle:String,Codable,CaseIterable,Equatable {
    case opaque,translucent,clear
    public var opacity:Double {switch self{case .opaque:return 1;case .translucent:return 0.55;case .clear:return 0.18}}
    public var display:String {switch self{case .opaque:return "Deckend";case .translucent:return "Durchscheinend";case .clear:return "Transparent"}}
}
/// Appearance only. Never infer material from opacity, vendor or disposable/refill status.
public enum SpoolBodyMaterial:String,Codable,CaseIterable,Equatable {
    case unknown,plastic,cardboard
    public var display:String {switch self{case .unknown:return "Unbekannt";case .plastic:return "Kunststoff";case .cardboard:return "Pappe"}}
}
public struct SpoolDesignVendor:Codable,Identifiable,Equatable {
    public let vendorID:Int,vendorIdentity:String,name:String
    public var id:String{"\(vendorID):\(vendorIdentity)"}
    enum CodingKeys:String,CodingKey{case vendorID="vendor_id",vendorIdentity="vendor_identity",name}
}
public struct SpoolDesignProfile:Codable,Identifiable,Equatable {
    public let profileID:String,vendorID:Int,vendorIdentity:String,name:String,bodyHex:String,bodyStyle:SpoolBodyStyle,spokes:Int?
    public let bodyMaterial:SpoolBodyMaterial?
    public var materialDisplay:String{(bodyMaterial ?? .unknown).display}
    public var id:String{profileID}
    enum CodingKeys:String,CodingKey{case profileID="profile_id",vendorID="vendor_id",vendorIdentity="vendor_identity",name,bodyHex="body_hex",bodyStyle="body_style",spokes,bodyMaterial="body_material"}
    public init(profileID:String=UUID().uuidString.lowercased(),vendorID:Int,vendorIdentity:String,name:String,bodyHex:String,bodyStyle:SpoolBodyStyle,spokes:Int?,bodyMaterial:SpoolBodyMaterial?=nil){
        self.profileID=profileID;self.vendorID=vendorID;self.vendorIdentity=vendorIdentity;self.name=name;self.bodyHex=bodyHex;self.bodyStyle=bodyStyle;self.spokes=spokes;self.bodyMaterial=bodyMaterial
    }
    /// For an old queued upsert, omitted material was not part of the user's intent.
    /// Explicit values (including .unknown) must still read back exactly.
    public func matchesUpsert(_ expected:Self)->Bool {
        profileID==expected.profileID && vendorID==expected.vendorID && vendorIdentity==expected.vendorIdentity && name==expected.name && bodyHex==expected.bodyHex && bodyStyle==expected.bodyStyle && spokes==expected.spokes && (expected.bodyMaterial==nil || bodyMaterial==expected.bodyMaterial)
    }
    public static func normalizedName(_ value:String)->String {
        value.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").precomposedStringWithCanonicalMapping
    }
    public var valid:Bool {
        designUUID(profileID) && vendorID>0 && designHash(vendorIdentity) && name==Self.normalizedName(name) && !name.isEmpty && name.unicodeScalars.count<=48 &&
        name.unicodeScalars.allSatisfy{!CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format} &&
        bodyHex.range(of:#"^[A-F0-9]{6}$"#,options:.regularExpression) != nil && (spokes==nil || [3,4,5,6].contains(spokes ?? 0))
    }
    public func encode(to e:Encoder)throws {
        var c=e.container(keyedBy:CodingKeys.self)
        try c.encode(profileID,forKey:.profileID);try c.encode(vendorID,forKey:.vendorID);try c.encode(vendorIdentity,forKey:.vendorIdentity);try c.encode(name,forKey:.name)
        try c.encode(bodyHex,forKey:.bodyHex);try c.encode(bodyStyle,forKey:.bodyStyle);try c.encode(spokes,forKey:.spokes);try c.encodeIfPresent(bodyMaterial,forKey:.bodyMaterial)
    }
}
public struct SpoolDesignVisual:Equatable {
    public let profile:SpoolDesignProfile
    public let vendorName:String
    public init(profile:SpoolDesignProfile,vendorName:String){self.profile=profile;self.vendorName=vendorName}
}
public struct SpoolDesignDefault:Codable,Equatable {
    public let vendorID:Int,vendorIdentity:String,profileID:String
    enum CodingKeys:String,CodingKey{case vendorID="vendor_id",vendorIdentity="vendor_identity",profileID="profile_id"}
}
public struct SpoolDesignOverride:Codable,Equatable {
    public let targetKind:String,carrierID:String?,spoolID:Int?,rowIdentity:String?,profileID:String
    enum CodingKeys:String,CodingKey{case targetKind="target_kind",carrierID="carrier_id",spoolID="spool_id",rowIdentity="row_identity",profileID="profile_id"}
    public var valid:Bool {
        guard designUUID(profileID) else{return false}
        if targetKind=="carrier"{return carrierID.map(designHC)==true && spoolID==nil && rowIdentity==nil}
        return targetKind=="spool" && carrierID==nil && (spoolID ?? 0)>0 && rowIdentity.map(designHash)==true
    }
    public var key:String {
        targetKind=="carrier" ? "carrier:\(carrierID ?? "")":"spool:\(spoolID ?? 0):\(rowIdentity ?? "")"
    }
}
public struct SpoolDesignCapability:Codable,Equatable {
    public let maxProfiles:Int,maxProfilesPerVendor:Int,maxOverrides:Int,maxNameChars:Int,bodyStyles:[String],spokes:[Int],bodyHexFormat:String
    public let bodyMaterials:[String]?
    public var supportsBodyMaterial:Bool{bodyMaterials==["unknown","plastic","cardboard"]}
    enum CodingKeys:String,CodingKey{case maxProfiles="max_profiles",maxProfilesPerVendor="max_profiles_per_vendor",maxOverrides="max_overrides",maxNameChars="max_name_chars",bodyStyles="body_styles",spokes,bodyHexFormat="body_hex_format",bodyMaterials="body_materials"}
    public var valid:Bool{maxProfiles==64 && maxProfilesPerVendor==16 && maxOverrides==128 && maxNameChars==48 && bodyStyles==["opaque","translucent","clear"] && spokes==[3,4,5,6] && bodyHexFormat=="RRGGBB" && (bodyMaterials==nil || supportsBodyMaterial)}
}
public struct SpoolDesignState:Codable,Equatable {
    public let schema:String,serverID:String,revision:Int,vendors:[SpoolDesignVendor],profiles:[SpoolDesignProfile],defaults:[SpoolDesignDefault],overrides:[SpoolDesignOverride],capability:SpoolDesignCapability
    enum CodingKeys:String,CodingKey{case schema,serverID="server_id",revision,vendors,profiles,defaults,overrides,capability}
    public var valid:Bool {
        guard schema=="mobile-spool-appearance-v1",designUUID(serverID),revision>=0,revision<=9_007_199_254_740_991,capability.valid,
              profiles.count<=64,defaults.count<=64,overrides.count<=128,
              Set(vendors.map(\.vendorID)).count==vendors.count,vendors.allSatisfy({$0.vendorID>0 && designHash($0.vendorIdentity) && !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}),
              Set(profiles.map(\.profileID)).count==profiles.count,profiles.allSatisfy({$0.valid && ($0.bodyMaterial==nil || capability.supportsBodyMaterial)}),overrides.allSatisfy({$0.valid}),
              Set(overrides.map(\.key)).count==overrides.count,
              Set(defaults.map{"\($0.vendorID):\($0.vendorIdentity)"}).count==defaults.count else{return false}
        let groups=Dictionary(grouping:profiles){"\($0.vendorID):\($0.vendorIdentity)"}
        guard groups.values.allSatisfy({$0.count<=16 && Set($0.map{$0.name.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))}).count==$0.count}) else{return false}
        return defaults.allSatisfy{d in profiles.contains{$0.profileID==d.profileID && $0.vendorID==d.vendorID && $0.vendorIdentity==d.vendorIdentity}} &&
               overrides.allSatisfy{o in profiles.contains{$0.profileID==o.profileID}}
    }
    public func liveProfile(_ id:String?)->SpoolDesignProfile? {
        guard let id=id,let p=profiles.first(where:{$0.profileID==id}),vendors.contains(where:{$0.vendorID==p.vendorID && $0.vendorIdentity==p.vendorIdentity}) else{return nil}
        return p
    }
    public func profiles(for vendor:SpoolDesignVendor)->[SpoolDesignProfile] {
        profiles.filter{$0.vendorID==vendor.vendorID && $0.vendorIdentity==vendor.vendorIdentity && liveProfile($0.profileID) != nil}
    }
    public func defaultProfile(vendorID:Int?)->SpoolDesignProfile? {
        guard let v=vendors.first(where:{$0.vendorID==vendorID}),let d=defaults.first(where:{$0.vendorID==v.vendorID && $0.vendorIdentity==v.vendorIdentity}) else{return nil}
        return liveProfile(d.profileID)
    }
    public func overrideProfile(target:SpoolDesignTarget)->SpoolDesignProfile? {
        liveProfile(overrides.first(where:{$0.key==target.key})?.profileID)
    }
    /// A physical HC override intentionally survives refills; do not copy old loose-spool overrides to a new HC.
    public func resolve(vendorID:Int?,carrierID:String?,spoolID:Int?,rowIdentity:String?)->SpoolDesignProfile? {
        if let carrierID=carrierID {
            if designHC(carrierID),let p=liveProfile(overrides.first(where:{$0.targetKind=="carrier" && $0.carrierID==carrierID})?.profileID){return p}
            return defaultProfile(vendorID:vendorID)
        }
        if let spoolID=spoolID,let rowIdentity=rowIdentity,designHash(rowIdentity),
           let p=liveProfile(overrides.first(where:{$0.targetKind=="spool" && $0.spoolID==spoolID && $0.rowIdentity==rowIdentity})?.profileID){return p}
        return defaultProfile(vendorID:vendorID)
    }
    public func matches(_ op:SpoolDesignOperation)->Bool {
        guard serverID==op.serverID,valid else{return false}
        switch op.action {
        case .upsertProfile:guard let profile=op.profile else{return false};return profiles.contains{$0.matchesUpsert(profile)}
        case .setDefault:return defaults.first(where:{$0.vendorID==op.vendorID && $0.vendorIdentity==op.vendorIdentity})?.profileID==op.profileID
        case .setOverride:return overrides.first(where:{$0.key==op.target?.key})?.profileID==op.profileID
        case .deleteProfile:return !profiles.contains{$0.profileID==op.profileID}
        }
    }
}
public struct SpoolDesignTarget:Codable,Equatable {
    public let kind:String,carrierID:String?,expectedEpoch:Int?,expectedFillID:Int?,spoolID:Int?,rowIdentity:String?
    enum CodingKeys:String,CodingKey{case kind,carrierID="carrier_id",expectedEpoch="expected_epoch",expectedFillID="expected_fill_id",spoolID="spool_id",rowIdentity="row_identity"}
    public static func carrier(id:String,epoch:Int,fillID:Int)->Self? {
        guard designHC(id),epoch>0,fillID>0 else{return nil}
        return Self(kind:"carrier",carrierID:id,expectedEpoch:epoch,expectedFillID:fillID,spoolID:nil,rowIdentity:nil)
    }
    public static func spool(id:Int,rowIdentity:String)->Self? {
        guard id>0,designHash(rowIdentity) else{return nil}
        return Self(kind:"spool",carrierID:nil,expectedEpoch:nil,expectedFillID:nil,spoolID:id,rowIdentity:rowIdentity)
    }
    public var valid:Bool {
        if kind=="carrier"{return carrierID.map(designHC)==true && (expectedEpoch ?? 0)>0 && (expectedFillID ?? 0)>0 && spoolID==nil && rowIdentity==nil}
        return kind=="spool" && carrierID==nil && expectedEpoch==nil && expectedFillID==nil && (spoolID ?? 0)>0 && rowIdentity.map(designHash)==true
    }
    public var key:String {kind=="carrier" ? "carrier:\(carrierID ?? "")":"spool:\(spoolID ?? 0):\(rowIdentity ?? "")"}
    public func encode(to e:Encoder)throws {
        var c=e.container(keyedBy:CodingKeys.self);try c.encode(kind,forKey:.kind)
        if kind=="carrier"{try c.encode(carrierID,forKey:.carrierID);try c.encode(expectedEpoch,forKey:.expectedEpoch);try c.encode(expectedFillID,forKey:.expectedFillID)}
        else{try c.encode(spoolID,forKey:.spoolID);try c.encode(rowIdentity,forKey:.rowIdentity)}
    }
}
public enum SpoolDesignAction:String,Codable,Equatable {case upsertProfile="upsert_profile",setDefault="set_default",setOverride="set_override",deleteProfile="delete_profile"}
public struct SpoolDesignOperation:Codable,Equatable {
    public let operationID:String,serverID:String,expectedRevision:Int,action:SpoolDesignAction
    public let profile:SpoolDesignProfile?,vendorID:Int?,vendorIdentity:String?,profileID:String?,target:SpoolDesignTarget?
    enum CodingKeys:String,CodingKey{case operationID="operation_id",serverID="server_id",expectedRevision="expected_revision",action,profile,vendorID="vendor_id",vendorIdentity="vendor_identity",profileID="profile_id",target}
    public static func make(state:SpoolDesignState,action:SpoolDesignAction,profile:SpoolDesignProfile?=nil,vendor:SpoolDesignVendor?=nil,profileID:String?=nil,target:SpoolDesignTarget?=nil)->Self? {
        guard state.valid,profile?.bodyMaterial==nil || state.capability.supportsBodyMaterial else{return nil}
        let op=Self(operationID:UUID().uuidString.lowercased(),serverID:state.serverID,expectedRevision:state.revision,action:action,profile:profile,vendorID:vendor?.vendorID,vendorIdentity:vendor?.vendorIdentity,profileID:profileID,target:target)
        return op.valid ? op:nil
    }
    public var valid:Bool {
        guard designUUID(operationID),designUUID(serverID),expectedRevision>=0,expectedRevision<=9_007_199_254_740_991 else{return false}
        switch action {
        case .upsertProfile:return profile?.valid==true && vendorID==nil && vendorIdentity==nil && profileID==nil && target==nil
        case .setDefault:return profile==nil && (vendorID ?? 0)>0 && vendorIdentity.map(designHash)==true && (profileID==nil || profileID.map(designUUID)==true) && target==nil
        case .setOverride:return profile==nil && vendorID==nil && vendorIdentity==nil && (profileID==nil || profileID.map(designUUID)==true) && target?.valid==true
        case .deleteProfile:return profile==nil && vendorID==nil && vendorIdentity==nil && profileID.map(designUUID)==true && target==nil
        }
    }
    public func encode(to e:Encoder)throws {
        var c=e.container(keyedBy:CodingKeys.self)
        try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(expectedRevision,forKey:.expectedRevision);try c.encode(action,forKey:.action)
        switch action {
        case .upsertProfile:try c.encode(profile,forKey:.profile)
        case .setDefault:try c.encode(vendorID,forKey:.vendorID);try c.encode(vendorIdentity,forKey:.vendorIdentity);try c.encode(profileID,forKey:.profileID)
        case .setOverride:try c.encode(target,forKey:.target);try c.encode(profileID,forKey:.profileID)
        case .deleteProfile:try c.encode(profileID,forKey:.profileID)
        }
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest{
        guard valid else{throw APIError.invalidData}
        var r=URLRequest(url:endpoint.url("/mobile/api/v1/spool-appearance"));r.httpMethod="POST"
        r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.httpBody=try JSONEncoder().encode(self);return r
    }
}
public struct SpoolDesignReceipt:Codable,Equatable {
    public let status:String,operationID:String?,serverID:String?,revision:Int?,changed:Bool?,replayed:Bool?,reason:String?
    enum CodingKeys:String,CodingKey{case status,operationID="operation_id",serverID="server_id",revision,changed,replayed,reason}
    public func matches(_ op:SpoolDesignOperation)->Bool {
        guard status=="APPLIED",operationID==op.operationID,serverID==op.serverID,let changed=changed,replayed != nil else{return false}
        return revision==op.expectedRevision+(changed ? 1:0)
    }
    public var conflictDescription:String {
        switch reason {
        case "PROFILE_REFERENCED":return "Design wird noch verwendet. Zuerst Standard oder Rollen-Zuordnung ändern."
        case "REVISION_CHANGED":return "Ein anderes Gerät hat Designs geändert. Neu laden und bewusst erneut auswählen."
        case "PROFILE_NAME_EXISTS":return "Dieser Designname existiert beim Hersteller bereits."
        case "TARGET_CHANGED","TARGET_HAS_CARRIER_OR_PACK":return "Die physische Rolle oder der Träger hat sich geändert. Neu prüfen."
        case "VENDOR_CHANGED","PROFILE_VENDOR_CHANGED","PROFILE_VENDOR_MISMATCH":return "Herstelleridentität hat sich geändert. Bitte neu auswählen."
        default:return "Server hat die Änderung abgelehnt. Keine automatische Überschreibung."
        }
    }
}
public struct PendingSpoolDesign:Codable,Equatable {
    public let operation:SpoolDesignOperation
    public var receipt:SpoolDesignReceipt?
    public var conflicted:Bool=false
    public var conflictMessage:String?
    public init(operation:SpoolDesignOperation){self.operation=operation}
}
public enum SpoolDesignAPIError:Error {case unsupported,hold,invalidResponse}
