import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ScanValue: Equatable {
    case spool(Int), carrier(String), pack(String), product(String), unrecognized
}
public struct ServerEndpoint: Equatable {
    public let origin: URL
    public init?(_ raw: String) {
        guard var c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "https", let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", !host.contains("%"),
              (c.port.map({ (1...65535).contains($0) }) ?? true) else { return nil }
        c.scheme = "https"; c.host = host.lowercased(); c.path = ""; if c.port == 443 { c.port = nil }
        guard let u = c.url else { return nil }; origin = u
    }
    public func owns(_ url: URL) -> Bool {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", c.host?.lowercased() == origin.host?.lowercased(),
              (c.port ?? 443) == (origin.port ?? 443), c.user == nil, c.password == nil else { return false }
        return true
    }
    public func url(_ path: String) -> URL {
        // Only static or strictly validated path segments are provided by callers.
        var c = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        c.path = path
        return c.url!
    }
    public func classify(_ raw: String) -> ScanValue {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.count > 512 || v.isEmpty { return .unrecognized }
        if let c = URLComponents(string: v), c.scheme != nil {
            guard let u = c.url, owns(u), c.query == nil, c.fragment == nil,
                  c.percentEncodedPath == c.path else { return .unrecognized }
            if c.path.hasPrefix("/spool/show/"), let i = positive(String(c.path.dropFirst(12))) { return .spool(i) }
            if c.path.hasPrefix("/slots/carriers/show/") {
                let x = String(c.path.dropFirst(21)); if Self.validCarrier(x) { return .carrier(x) }
            }
            if c.path.hasPrefix("/slots/carriers/refill/") {
                let x = String(c.path.dropFirst(23)); if Self.validPack(x) { return .pack(x) }
            }
            return .unrecognized
        }
        let upper = v.uppercased()
        if Self.validCarrier(upper) { return .carrier(upper) }
        if Self.validPack(upper) { return .pack(upper) }
        if upper.hasPrefix("HL-"), let i = positive(String(upper.dropFirst(3))) { return .spool(i) }
        if v.hasPrefix("#"), let i = positive(String(v.dropFirst())) { return .spool(i) }
        if upper.hasPrefix("HC-") || upper.hasPrefix("RP-") || upper.hasPrefix("HL-") { return .unrecognized }
        return v.range(of: #"^[A-Za-z0-9._+\-]{4,64}$"#, options: .regularExpression) != nil ? .product(v) : .unrecognized
    }
    private func positive(_ s: String) -> Int? {
        guard s.range(of: #"^[0-9]{1,12}$"#, options: .regularExpression) != nil,
              let n = Int(s), n > 0 else { return nil }; return n
    }
    public static func validCarrier(_ s: String) -> Bool { s.range(of: #"^HC-[A-F0-9]{16}$"#, options: .regularExpression) != nil }
    public static func validPack(_ s: String) -> Bool { s.range(of: #"^RP-[A-F0-9]{32}$"#, options: .regularExpression) != nil }
    public func carrierURL(_ id: String) -> URL? { Self.validCarrier(id) ? url("/slots/carriers/show/" + id) : nil }
    public func packURL(_ id: String) -> URL? { Self.validPack(id) ? url("/slots/carriers/refill/" + id) : nil }
    public func carrierSlotURL(_ id: String) -> URL? {
        guard Self.validCarrier(id) else { return nil }
        var c = URLComponents(url: url("/slots/"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "carrier", value: id)]
        return c.url
    }
}

public struct Vendor: Codable { public let name: String?;public let id:Int? }
public struct FilamentProvenanceExtra:Codable {
    public let densityProvenance:String?
    enum CodingKeys:String,CodingKey{case densityProvenance="hl_density_provenance"}
    public var decodedDensityProvenance:String? {
        guard let value=densityProvenance else{return nil};return (try? JSONDecoder().decode(String.self,from:Data(value.utf8))) ?? value
    }
}
public struct Filament: Codable {
    public let id: Int?
    public let name: String?
    public let vendor: Vendor?
    public let material: String?
    public let articleNumber: String?
    public let colorHex:String?
    public let multiColorHexes:String?
    public let diameter:Double?
    public let density:Double?
    public let extra:FilamentProvenanceExtra?
    public var colors:[FilamentColor] {FilamentColor.read(single:colorHex,multi:multiColorHexes)}
    enum CodingKeys: String, CodingKey { case id,name,vendor,material,diameter,density,extra; case articleNumber="article_number",colorHex="color_hex",multiColorHexes="multi_color_hexes" }
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=try c.decodeIfPresent(Int.self,forKey:.id)
        name=try c.decodeIfPresent(String.self,forKey:.name)
        vendor=try c.decodeIfPresent(Vendor.self,forKey:.vendor)
        material=try c.decodeIfPresent(String.self,forKey:.material)
        diameter=try c.decodeIfPresent(Double.self,forKey:.diameter)
        density=try c.decodeIfPresent(Double.self,forKey:.density)
        extra=try c.decodeIfPresent(FilamentProvenanceExtra.self,forKey:.extra)
        articleNumber=try c.decodeIfPresent(String.self,forKey:.articleNumber)
        colorHex=try? c.decode(String.self,forKey:.colorHex)
        // Keep invalid non-null multicolor data distinct from absence, so no guessed fallback is shown.
        if c.contains(.multiColorHexes),(try? c.decodeNil(forKey:.multiColorHexes)) == false {
            multiColorHexes=(try? c.decode(String.self,forKey:.multiColorHexes)) ?? ""
        } else {multiColorHexes=nil}
    }
}
public struct SpoolIdentityExtra:Codable {
    public let manufacturerSerial:String?
    public let packageForm:String?
    public let remainingProvenance:String?
    public let condition:String?
    enum CodingKeys:String,CodingKey{case manufacturerSerial="manufacturer_serial",packageForm="package_form",remainingProvenance="hl_remaining_provenance",condition="spool_condition"}
    private func decoded(_ raw:String?)->String? {guard let raw=raw else{return nil};return (try? JSONDecoder().decode(String.self,from:Data(raw.utf8))) ?? raw}
    public var decodedRemainingProvenance:String?{decoded(remainingProvenance)}
    public var decodedCondition:String?{decoded(condition)}
    public var decodedSerial:String? {
        guard let raw=manufacturerSerial else{return nil}
        return (try? JSONDecoder().decode(String.self,from:Data(raw.utf8))) ?? raw
    }
}
public struct Spool: Codable, Identifiable {
    public let id: Int
    public let filament: Filament?
    public let remainingWeight: Double?
    public let initialWeight:Double?
    public let usedWeight:Double?
    public let articleNumber:String?
    public let extra:SpoolIdentityExtra?
    public let location: String?
    public let archived: Bool?
    public var hl: String { "HL-" + String(repeating: "0", count: max(0, 6 - String(id).count)) + String(id) }
    public var title: String { [filament?.vendor?.name,filament?.name].compactMap{$0}.joined(separator:" · ") }
    enum CodingKeys: String, CodingKey { case id, filament, location, archived; case remainingWeight = "remaining_weight",initialWeight="initial_weight",usedWeight="used_weight",articleNumber="article_number",extra }
}
public struct Slot: Codable, Identifiable {
    public let printerID: Int
    public let slot: String
    public let status: String?
    public let spoolID: Int?
    public let protected: Bool?
    public let nativeProjectionStatus: String?
    public let nativeDBProjectionStatus:String?
    public var id: String { "\(printerID)-\(slot)" }
    public var display: String {
        if printerID == 1, let tool = Int(slot.dropFirst()), slot.hasPrefix("T") { return "WonderMaker · Kopf \(tool + 1)" }
        return "Drucker \(printerID) · \(slot)"
    }
    enum CodingKeys: String,CodingKey {
        case slot,status,protected
        case printerID = "printer_id",spoolID = "spool_id",nativeProjectionStatus = "native_projection_status",nativeDBProjectionStatus="native_db_projection_status"
    }
}
public struct SlotState: Codable {
    public let revision: Int
    public let slots: [Slot]
    public let nativeSync: String?
    public let usageSync: String?
    public let errors: [String]?
    public let snapshotToken:String?
    public let authority:String?
    public let fixture:Bool?
    public let rows:[SlotRow]?
    public let nativeWriter:NativeWriterState?
    public var writerDisplay:NativeWriterDisplay {NativeWriterDisplay.from(nativeWriter,legacy:nativeSync,revision:revision)}
    public var canSave:Bool {
        authority=="MANUAL_UI_ONLY" && fixture == false && nativeSync=="OFF" && usageSync=="OFF" && errors == [] && rows != nil && snapshotToken?.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil
    }
    enum CodingKeys: String,CodingKey { case revision,slots,errors,authority,fixture,rows; case snapshotToken = "snapshot_token"; case nativeSync = "native_sync",usageSync = "usage_sync",nativeWriter="native_writer" }
}
public struct CarrierLabel: Codable,Equatable {
    public let url: String?
    public let nfcURL: String?
    public let kind:String?
    public let labelID:String?
    enum CodingKeys: String,CodingKey { case url,kind; case nfcURL = "nfc_url",labelID="id" }
}
public struct CarrierPackagingProof:Codable,Equatable {
    public let operationID:String
    public let fillID:Int
    public let epoch:Int
    public let confirmedAt:String
    enum CodingKeys:String,CodingKey{case operationID="operation_id",fillID="fill_id",epoch,confirmedAt="confirmed_at"}
    public func matches(_ carrier:Carrier)->Bool{UUID(uuidString:operationID) != nil && fillID==carrier.currentFillID && epoch==carrier.epoch && !confirmedAt.isEmpty}
}
public struct CarrierAttachmentPolicy:Codable {
    public let schema:String
    public let canMarkPackaging:Bool
    public let canActivatePackaged:Bool
    enum CodingKeys:String,CodingKey{case schema,canMarkPackaging="can_mark_packaging",canActivatePackaged="can_activate_packaged"}
    public var valid:Bool{schema=="hc-attachment-foil-v1"}
}
public struct Carrier: Codable, Identifiable {
    public var id: String { carrierID }
    public let carrierID: String
    public let epoch: Int
    public let active: Bool
    public let currentFillID: Int
    public let history:[CarrierHistoryEntry]?
    public let release:CarrierReleaseProof?
    public let label: CarrierLabel?
    public let attachmentStatus:String?
    public let packagingFoil:CarrierPackagingProof?
    public let stableCarrierID:String?
    public let aliasLabelID:String?
    public let aliasGeneration:Int?
    public let aliasStatus:String?
    public let aliasStageOp:String?
    public let aliasUpgradeRequired:Bool?
    public var isPackagingFoil:Bool{!active && attachmentStatus=="PACKAGING_FOIL" && packagingFoil?.matches(self)==true}
    public var attachmentText:String{isPackagingFoil ? "Auf Verpackungsfolie · inaktiv":active ? "Aktiv":"Noch nicht aktiviert"}
    enum CodingKeys: String,CodingKey { case carrierID="carrier_id", currentFillID="current_fill_id"; case epoch,active,label,history,release,attachmentStatus="attachment_status",packagingFoil="packaging_foil",stableCarrierID="stable_carrier_id",aliasLabelID="label_id",aliasGeneration="label_generation",aliasStatus="alias_status",aliasStageOp="stage_op",aliasUpgradeRequired="alias_upgrade_required" }
}
public struct RefillPack: Codable, Identifiable {
    public var id: String { packID }
    public let packID: String
    public let fillID: Int
    public let consumedCarrier:String?
    public let consumedEpoch:Int?
    public let state: String
    public let label: CarrierLabel?
    enum CodingKeys: String,CodingKey { case packID="pack_id",fillID="fill_id",consumedCarrier="consumed_carrier",consumedEpoch="consumed_epoch"; case state,label }
}
public struct CarrierState: Codable {
    public let carriers: [Carrier]
    public let packs: [RefillPack]
    public let carrierErrors: [String]?
    public let errors: [String]?
    public let revision:Int?
    public let carrierSnapshotToken:String?
    public let fixture:Bool?
    public let carrierAuthority:String?
    public let nativeSync:String?
    public let usageSync:String?
    public let nativeWriter:NativeWriterState?
    public let rows:[SlotRow]?
    public let carrierPolicy:CarrierPoolPolicy?
    public let labelPoolCapability:LabelPoolCapability?
    public let labelPool:[LabelPoolRow]?
    public let carrierAttachmentPolicy:CarrierAttachmentPolicy?
    enum CodingKeys: String,CodingKey { case carriers,packs,errors,revision,fixture,rows; case carrierPolicy="carrier_policy",labelPoolCapability="label_pool_capability",labelPool="label_pool",carrierAttachmentPolicy="carrier_attachment_policy",carrierErrors="carrier_errors",carrierSnapshotToken="carrier_snapshot_token",carrierAuthority="carrier_authority",nativeSync="native_sync",usageSync="usage_sync",nativeWriter="native_writer" }
}

public struct LabelTemperatureBand: Codable, Equatable, Hashable, Sendable {
    public let min:Int
    public let max:Int
    public let speedMin:Int?
    public let speedMax:Int?
}
public struct LabelFacts: Codable, Equatable, Sendable {
    public var name: String?
    public var material: String?
    public var diameter: Double?
    public var netGrams: Double?
    public var articleCode: String?
    public var printedLabelSN: String?
    public var printedLabelSNCandidates: [String]?
    // Device-only observations. No additional keys enter a v1 evidence request.
    public var colorName:String?, isRefill:Bool?, toleranceMM:Double?
    public var ean:String?, sku:String?, filamentCode:String?
    public var dryingC:Int?, dryingHours:Double?
    public var printedBatch:String?, unclassifiedTempMin:Int?, unclassifiedTempMax:Int?
    var alternatives:[String:[String]]?
    var photoCount:Int?
    var fieldSources:[String:[String]]?
    var unresolved:[LabelConflict]?
    public var localLabelLines:[String] {
        var lines:[String]=[]
        if let colorName{lines.append("Farbname · "+colorName)}
        if let isRefill{lines.append(isRefill ? "Nachfüllpackung (Refill)":"Komplettrolle")}
        if let t=toleranceMM{lines.append("Toleranz ± "+String(t).replacingOccurrences(of:".",with:",")+" mm")}
        if let ean{lines.append("EAN · "+ean)}
        if let sku{lines.append("SKU · "+sku)}
        if let filamentCode{lines.append("Filament-Code · "+filamentCode)}
        if let printedBatch{lines.append("Chargenaufdruck · "+printedBatch)}
        if let a=unclassifiedTempMin,let b=unclassifiedTempMax{lines.append("Temperatur-Aufdruck (nicht Düse/Bett zugeordnet) · \(a)–\(b) °C")}
        if let c=dryingC,let hours=dryingHours{
            lines.append("Trocknung · "+String(c)+" °C / "+KnownProductMatchPolicy.displayNumber(hours)+" h")
        }
        return lines
    }
    private mutating func noteChoices(_ key:String,_ values:[String]){
        var distinct:[String]=[]
        for value in values where !distinct.contains(where:{$0.caseInsensitiveCompare(value) == .orderedSame}){distinct.append(value)}
        guard distinct.count>1 else{return}
        if alternatives==nil{alternatives=[:]}
        alternatives?[key]=distinct
    }
    private static func validEAN(_ text:String)->Bool {
        let digits=text.compactMap{$0.wholeNumberValue}
        guard digits.count==text.count,[8,13].contains(digits.count) else{return false}
        let weighted=digits.reversed().enumerated().reduce(0){$0+$1.element*($1.offset.isMultiple(of:2) ? 1:3)}
        return weighted.isMultiple(of:10)
    }
    public var vendor:String?
    public var density:Double?
    public var nozzleMin: Int?, nozzleMax: Int?, bedMin: Int?, bedMax: Int?
    public var nozzleBands:[LabelTemperatureBand] = []
    public var spoolHeatBelow:Int?
    public var temperatureContextNotes:[String]?
    public var articleCandidates:[String] = []
    public var articleConflict:Bool {articleCandidates.count>1}
    public init() {}
    public static func parse(_ text: String, barcodes:[String] = []) -> LabelFacts {
        var facts = LabelFacts()
        let lines = text.components(separatedBy: .newlines)
        // Only explicitly named label fields; no brand/density guesses from packaging color or material.
        var vendors=lines.compactMap{line->String? in
            guard let match=captures(#"^(?:Hersteller|Manufacturer|Brand|Marke)\s*[:=]\s*(.{1,64})$"#,in:line.trimmingCharacters(in:.whitespacesAndNewlines)).first,match.count>1 else{return nil}
            let value=match[1].trimmingCharacters(in:.whitespacesAndNewlines);return value.isEmpty ? nil:value
        }
        let brandPattern=#"\bBambu\s*Lab\b"#
        if !captures(brandPattern,in:text).isEmpty {
            vendors=vendors.filter{norm($0) != "bambu lab"}+["Bambu Lab"]
        }
        // A known, exactly transcribed manufacturer wordmark is evidence, not a colour/artwork guess.
        let logoLines=lines.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        let strongLogo=#"^Strong\s*Hero\s*3\s*D$"#
        let explicitStrong=logoLines.enumerated().contains{index,line in
            !captures(strongLogo,in:line).isEmpty || (index+1<logoLines.count && !captures(strongLogo,in:line+" "+logoLines[index+1]).isEmpty)
        }
        if explicitStrong{vendors=vendors.filter{captures(strongLogo,in:$0).isEmpty}+["Stronghero3D"]}
        if Set(vendors).count==1{facts.vendor=vendors.first}
        facts.noteChoices("vendor",vendors)
        let refill=captures(#"\b(?:Refill|Nachfüllpackung|SPLFREE)\b"#,in:text)
        let complete=captures(#"\b(?:with\s+spool|mit\s+Spule|Komplettrolle)\b"#,in:text)
        if !refill.isEmpty && !complete.isEmpty{facts.noteChoices("form",["Refill","Komplettrolle"])}
        else if !refill.isEmpty{facts.isRefill=true}
        else if !complete.isEmpty{facts.isRefill=false}
        let skuPattern=#"\bSKU\s*[:=]?\s*([A-Z0-9][A-Z0-9._-]{2,63})\b"#
        let skuLabels=captures(skuPattern,in:text).map{$0[1]}
        let skuBare=captures(#"\b[A-Z]\d{2}-[A-Z0-9]+-\d[.,]\d{2}-\d{3,5}-[A-Z]{3,12}\b"#,in:text).map{$0[0]}
        let skus=(skuLabels+skuBare).map{$0.uppercased()}.filter{PrintedManufacturerLabelSN.valid($0)}
        if Set(skus).count==1{facts.sku=skus.first}
        facts.noteChoices("sku",skus)
        let filamentCodes=captures(#"\bFilament[\s-]*(?:Code|ID)\s*[:=]?\s*([A-Z0-9]{3,16})\b"#,in:text).map{$0[1].uppercased()}
        if Set(filamentCodes).count==1{facts.filamentCode=filamentCodes.first}
        facts.noteChoices("filamentCode",filamentCodes)
        let densities=captures(#"(?:Dichte|Density)\s*[:=]\s*(\d+(?:[.,]\d+)?)\s*g\s*/\s*cm(?:3|³)"#,in:text).compactMap{match->Double? in
            guard match.count>1,let value=number(match[1]),(0.1...30).contains(value) else{return nil};return value
        }
        if Set(densities).count==1{facts.density=densities.first}
        facts.noteChoices("density",densities.map{String($0)})
        let materials = captures(#"(?<![A-Z0-9])(?:PLA\+|PLA|PETG|ABS|ASA|TPU(?:[- ](?:95A|85A))?|HIPS|PVA|PA(?:6|12)?|PC|PP)(?![A-Z0-9+])"#, in:text).compactMap{$0.first?.uppercased()}
        let unique = Set(materials)
        if unique.count == 1 { facts.material=materials.first }
        facts.noteChoices("material",materials)
        let sizes=captures(#"(?<![\d.,])((?:1[.,]75|2[.,]85|3[.,]0))(?:\s*(?:±|\+\s*/\s*-)\s*(0[.,]\d{1,3}))?\s*mm\b"#,in:text)
        let diameters=sizes.compactMap{number($0[1])}
        let tolerances=sizes.compactMap{number($0[2])}.filter{$0>0 && $0<1}
        if Set(tolerances).count==1{facts.toleranceMM=tolerances.first}
        facts.noteChoices("tolerance",tolerances.map{String($0)})
        facts.noteChoices("diameter",diameters.map{String($0)})
        if Set(diameters).count == 1 { facts.diameter=diameters.first }
        let weights = captures(#"(?<![\d.,])(\d+(?:[.,]\d+)?)\s*(kg|g)\b(?!\s*/)"#, in:text).compactMap { x -> Double? in
            guard x.count>2, let n=number(x[1]) else{return nil}
            let grams=x[2].lowercased()=="kg" ? n*1000 : n
            return grams>0 && grams<=30000 ? grams : nil
        }
        if Set(weights).count == 1 { facts.netGrams=weights.first }
        facts.noteChoices("weight",weights.map{String($0)})
        let colorPattern=#"(?im)^\s*(?:Color|Colour|Farbe)\s*[:=]\s*([^\r\n,]{1,64})"#
        var colors=captures(colorPattern,in:text).map{$0[1].trimmingCharacters(in:.whitespacesAndNewlines)}
        let namedColor=#"^\s*(?:ABS|PLA\+?|PETG|ASA|TPU|HIPS|PVA|PA|PC|PP)?\s*(Orange|Red|Rot|White|Weiß|Weiss|Black|Schwarz|Blue|Blau|Green|Grün|Gruen|Yellow|Gelb|Purple|Violett|Grey|Gray|Grau|Pink|Rosa|Brown|Braun|Beige|Gold|Silver|Silber)(?:\s+Refill)?\s*$"#
        colors += lines.compactMap{line in captures(namedColor,in:line).first.flatMap{$0.count>1 ? $0[1]:nil}}
        if let mat=facts.material {
            var names:[String]=[]
            let cleanLines=lines.map{
                $0.replacingOccurrences(of:#"^Bambu\s*Lab\s+"#,with:"",options:[.regularExpression,.caseInsensitive])
                  .trimmingCharacters(in:.whitespacesAndNewlines)
            }.filter{!$0.isEmpty}
            func candidate(_ raw:String)->String? {
                var value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                if let range=value.range(of:#"(?:[Ø⌀]?\s*)?(?:1[.,]75|2[.,]85|3[.,]0)(?:\s*(?:±|\+\s*/\s*-)\s*0[.,]\d{1,3})?\s*mm\b"#,options:[.regularExpression,.caseInsensitive]) {value=String(value[..<range.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)}
                if let range=value.range(of:#"\s+\d+(?:[.,]\d+)?\s*(?:kg|g)\b"#,options:[.regularExpression,.caseInsensitive]) {value=String(value[..<range.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)}
                if let range=value.range(of:#"(?:^|\s+)\(?\b(?:Refill|Nachfüllpackung|with\s+spool|Komplettrolle)\b"#,options:[.regularExpression,.caseInsensitive]){
                    value=String(value[..<range.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
                }
                guard !value.isEmpty,value.count<=64,value.range(of:#"^[\p{L}][\p{L}0-9² +._-]*$"#,options:.regularExpression) != nil,
                    value.range(of:#"\b(?:TEMP(?:ERATURE)?|PRINT|SPOOL|SPEED|NOZZLE|BED|DENSITY|DICHTE|MADE|MANUFACTURER|BRAND|HERSTELLER|MARK[E]?|BARCODE|LOT|BATCH|NET|WEIGHT|FILAMENT|DIAMETER|DRYING|PRINTING|EAN|SKU|BAMBU)\b"#,options:[.regularExpression,.caseInsensitive])==nil,
                    value.range(of:#"^(?=[A-Z0-9]*\d)[A-Z0-9]{7,20}$"#,options:[.regularExpression,.caseInsensitive])==nil else{return nil}
                return value
            }
            for (i,line) in cleanLines.enumerated() {
                let upper=line.uppercased()
                if upper.hasPrefix(mat+" "),let v=candidate(String(line.dropFirst(mat.count))){names.append(v)}
                else if upper==mat,i+1<cleanLines.count,let v=candidate(cleanLines[i+1]){names.append(v)}
                if let x=captures(#"^(?:Color|Colour|Farbe|Product(?:\s*name)?)\s*[:=]\s*(.+)$"#,in:line).first,x.count>1,let v=candidate(x[1]){names.append(v)}
            }
            // The Stronghero3D N2/N² series label has a material header followed by its printed colour/name.
            // Require exact logo + explicit material header + a bounded multiword N2 line ending in a printed colour.
            // Keep the entire printed name; do not infer a color hex, weight or material from the name.
            if facts.vendor=="Stronghero3D" {
                let header=#"^Material\s*[:=]\s*"#+NSRegularExpression.escapedPattern(for:mat)+#"(?:\s+(?:1[.,]75|2[.,]85|3[.,]0)\s*mm)?(?:\s+(.+))?$"#
                let series=#"^N\s*[2²]\s+[\p{L}][\p{L}0-9 ._+-]{1,48}\s+(?:Orange|Red|Rot|White|Weiß|Weiss|Black|Schwarz|Blue|Blau|Green|Grün|Gruen|Yellow|Gelb|Purple|Violett|Grey|Gray|Grau|Pink|Rosa|Brown|Braun|Beige|Gold|Silver|Silber)$"#
                var observed:[String]=[]
                for (i,line) in cleanLines.enumerated(){
                    guard let headerMatch=captures(header,in:line).first,headerMatch.count==2 else{continue}
                    let rest=headerMatch[1].trimmingCharacters(in:.whitespacesAndNewlines)
                    let next=rest.isEmpty && i+1<cleanLines.count ? cleanLines[i+1]:rest
                    guard !captures(series,in:next).isEmpty,let choice=candidate(next) else{continue}
                    observed.append(choice)
                }
                names += observed;colors += observed
            }
            if Set(names.map(Self.norm)).count==1{facts.name=names.first}
            facts.noteChoices("name",names)
            if let name=facts.name,facts.vendor=="Bambu Lab",
               name.range(of:#"^(?:Orange|Red|Blue|Green|Yellow|Black|White|Gold|Silver|Gray|Grey|Purple|Brown|Pink|Rot|Blau|Grün|Gelb|Schwarz|Weiß)$"#,options:[.regularExpression,.caseInsensitive]) != nil {colors.append(name)}
        }
        if Set(colors.map(Self.norm)).count==1{facts.colorName=colors.first;if facts.name==nil{facts.name=colors.first}}
        facts.noteChoices("colorName",colors)
        // "S/N" on a manufacturer sticker is raw repeatable label evidence, not a unique HL/HC identity.
        var printedSNs:[String]=[]
        let prefix = #"^\s*(?:S\s*/?\s*N|Serial(?:\s*(?:No\.?|Number))?|Seriennummer)(?=\s|[:=]|$)\s*[:=]?\s*(.*)$"#
        for (index,line) in lines.enumerated() {
            guard let match=captures(prefix,in:line).first,match.count>1 else{continue}
            let tail=match[1].trimmingCharacters(in:.whitespacesAndNewlines)
            let raw=tail.isEmpty && index+1<lines.count ? lines[index+1].trimmingCharacters(in:.whitespacesAndNewlines):tail
            if !raw.isEmpty,PrintedManufacturerLabelSN.valid(raw),!printedSNs.contains(raw){printedSNs.append(raw)}
        }
        facts.printedLabelSNCandidates=printedSNs.isEmpty ? nil:printedSNs
        if printedSNs.count==1{facts.printedLabelSN=printedSNs[0]}
        facts.noteChoices("printedSN",printedSNs)
        let eanLabels=captures(#"\bEAN(?:-?(?:8|13))?\s*[:=]?\s*([0-9]{13}|[0-9]{8})\b"#,in:text).map{$0[1]}
        let textCodes=lines.compactMap{ line -> String? in
            let t=line.trimmingCharacters(in:.whitespacesAndNewlines)
            guard t.range(of:#"^(?=[A-Z0-9]*\d)[A-Z0-9]{7,20}$"#,options:[.regularExpression,.caseInsensitive]) != nil else{return nil}
            return t
        }
        // Printed B.No./Batch/Lot is not a product barcode or an individual serial, even if split by OCR.
        let batchPattern=#"^\s*(?:B\s*\.?\s*No\.?|Batch(?:\s*(?:No\.?|Number))?|Lot(?:\s*(?:No\.?|Number))?|Charge)(?=\s|[:=]|\d|$)\s*[:=]?\s*(.*)$"#
        var batchValues:[String]=[]
        for (i,line) in lines.enumerated(){
            guard let m=captures(batchPattern,in:line).first,m.count==2 else{continue}
            let tail=m[1].trimmingCharacters(in:.whitespacesAndNewlines)
            let raw=tail.isEmpty && i+1<lines.count ? lines[i+1].trimmingCharacters(in:.whitespacesAndNewlines):tail
            if !raw.isEmpty,PrintedManufacturerLabelSN.valid(raw),!batchValues.contains(raw){batchValues.append(raw)}
        }
        if Set(batchValues).count==1{facts.printedBatch=batchValues.first};facts.noteChoices("batch",batchValues)
        // Only manufacturer product codes. Never consume a carrier QR, URL, serial or pairing payload.
        let safeCodes=(barcodes+textCodes+eanLabels).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{candidate in
            // The exact recognized maker wordmark can look like a bare alphanumeric article code.
            captures(strongLogo,in:candidate).isEmpty && !skus.contains(candidate.uppercased()) && !filamentCodes.contains(candidate.uppercased()) && !batchValues.contains(where:{$0.caseInsensitiveCompare(candidate) == .orderedSame}) &&
            !(candidate.count==13 && candidate.allSatisfy{$0.isNumber} && !validEAN(candidate)) &&
            EnrollmentOperation.validCode(candidate) && !printedSNs.contains(where:{$0.caseInsensitiveCompare(candidate) == .orderedSame}) && candidate.range(of:#"^(?:HL|HC|RP)-"#,options:[.regularExpression,.caseInsensitive])==nil && !candidate.contains("://")
        }
        var uniqueCodes:[String]=[]
        for code in safeCodes where !uniqueCodes.contains(where:{$0.caseInsensitiveCompare(code) == .orderedSame}) {uniqueCodes.append(code)}
        let eans=uniqueCodes.filter{validEAN($0)}
        if eans.count==1{facts.ean=eans.first}
        facts.noteChoices("ean",eans)
        facts.noteChoices("code",uniqueCodes)
        facts.articleCandidates=uniqueCodes
        if uniqueCodes.count==1 {facts.articleCode=uniqueCodes[0]}
        // Plate/first-layer-specific values cannot be represented by the single ordinary bed range.
        let contextPattern=#"\b(?:first[ -]?layer|erste\s+schicht|build\s*plate|cool\s*plate|textured|PEI|druckplatte|plate)\b"#
        let contextLines=lines.filter{!captures(contextPattern,in:$0).isEmpty && !captures(#"\d{2,3}\s*(?:[-\u2013\u2014]\s*\d{2,3}\s*)?(?:\u00b0\s*)?C\b"#,in:$0).isEmpty}
        facts.temperatureContextNotes=contextLines.isEmpty ? nil:Array(contextLines.prefix(24)).map{String($0.trimmingCharacters(in:.whitespacesAndNewlines).prefix(120))}
        let ordinaryTemperatureText=lines.filter{captures(contextPattern,in:$0).isEmpty}.joined(separator:"\n")
        // Preserve separate speed-specific nozzle rows. Legacy min/max remain first band for compatibility.
        for t in captures(#"(?:Print(?:ing)?\s*Temp(?:erature)?|Druck[ -]*Temp(?:eratur)?|Nozzle(?:\s*Temp(?:erature)?)?|Düse)\s*[:=]?\s*(\d{2,3})\s*[-–—]\s*(\d{2,3})\s*(?:°\s*)?C\b\s*(?:[@:]?\s*(\d{1,4})\s*[-–—]\s*(\d{1,4})\s*mm\s*/\s*s)?"#,in:ordinaryTemperatureText) {
            guard t.count>4,let a=Int(t[1]),let b=Int(t[2]),a>=100,b<=450,a<=b else{continue}
            var low=Int(t[3]),high=Int(t[4])
            if let lo=low,let hi=high,lo>0,lo<=hi,hi<=2000{}else{low=nil;high=nil}
            let band=LabelTemperatureBand(min:a,max:b,speedMin:low,speedMax:high)
            if !facts.nozzleBands.contains(band){facts.nozzleBands.append(band)}
        }
        for t in captures(#"(?m)^\s*(?:Print(?:ing)?\s*Temp(?:erature)?|Druck[ -]*Temp(?:eratur)?|Nozzle(?:\s*Temp(?:erature)?)?|D\u00fcse(?:n[ -]?Temperatur)?)\s*[:=]?\s*(\d{2,3})\s*(?:\u00b0\s*)?C\s*$"#,in:ordinaryTemperatureText) {
            guard t.count==2,let a=Int(t[1]),(100...450).contains(a) else{continue}
            let band=LabelTemperatureBand(min:a,max:a,speedMin:nil,speedMax:nil)
            if !facts.nozzleBands.contains(band){facts.nozzleBands.append(band)}
        }
        facts.nozzleMin=facts.nozzleBands.first?.min;facts.nozzleMax=facts.nozzleBands.first?.max
        // A bare TEMP field is retained as a local observation, not silently mapped to a nozzle or bed profile.
        let genericTemps=lines.compactMap{line->[Int]? in
            guard let m=captures(#"^\s*TEMP(?:ERATURE)?\s*[:=]\s*(\d{2,3})\s*[-–—]\s*(\d{2,3})\s*(?:°\s*)?C\s*$"#,in:line).first,m.count==3,let a=Int(m[1]),let b=Int(m[2]),a>=0,b<=450,a<=b else{return nil}
            return [a,b]
        }
        if Set(genericTemps).count==1{facts.unclassifiedTempMin=genericTemps.first?[0];facts.unclassifiedTempMax=genericTemps.first?[1]}
        facts.noteChoices("unclassifiedTemp",genericTemps.map{"\($0[0])–\($0[1])"})
        let beds=captures(#"(?:Bed(?:\s*Temp(?:erature)?)?|Druckbett(?:[ -]?Temperatur)?|Bett(?:[ -]?Temperatur)?)\s*[:=]?\s*(\d{2,3})\s*[-–—]\s*(\d{2,3})\s*(?:°\s*)?C\b"#,in:ordinaryTemperatureText).compactMap{t->[Int]? in
            guard t.count>2,let a=Int(t[1]),let b=Int(t[2]),a>=0,b<=150,a<=b else{return nil};return [a,b]
        }
        let scalarBeds=captures(#"(?m)^\s*(?:Bed(?:\s*Temp(?:erature)?)?|Druckbett(?:[ -]?Temperatur)?|Bett(?:[ -]?Temperatur)?)\s*[:=]?\s*(\d{1,3})\s*(?:\u00b0\s*)?C\s*$"#,in:ordinaryTemperatureText).compactMap{t->[Int]? in guard t.count==2,let a=Int(t[1]),(0...150).contains(a) else{return nil};return [a,a]}
        let ordinaryBeds=beds+scalarBeds
        if Set(ordinaryBeds).count==1{facts.bedMin=ordinaryBeds.first?[0];facts.bedMax=ordinaryBeds.first?[1]}
        let heats=captures(#"(?:Spool\s*(?:Heat\s*Resistance|Temp(?:erature)?(?:\s*Limit)?)|Spule\s*(?:Hitzebeständigkeit|Temperatur))\s*[:=]?\s*<\s*(\d{2,3})\s*(?:°\s*)?C"#,in:text).compactMap{t->Int? in
            guard t.count>1,let a=Int(t[1]),(20...250).contains(a) else{return nil};return a
        }
        if Set(heats).count==1{facts.spoolHeatBelow=heats.first}
        facts.noteChoices("bed",ordinaryBeds.map{"\($0[0])–\($0[1])"})
        facts.noteChoices("spoolHeat",heats.map{String($0)})
        let drying=captures(#"\b(?:Drying|Trocknung)(?:\s*(?:Temperature|Temp|Temperatur))?\s*[:=]?\s*(\d{2,3})\s*°?\s*C\s*(?:/|,|for|für|×|x)?\s*(\d{1,2}(?:[.,]\d+)?)\s*(?:hours?|hrs?|h|Std\.?|Stunden)\b"#,in:text)
        var pairs:[String]=[]
        for row in drying {
            guard let c=Int(row[1]),let h=number(row[2]),(20...200).contains(c),h>0,h<=96 else{continue}
            pairs.append("\(c) °C / \(h) h")
            facts.dryingC=c;facts.dryingHours=h
        }
        if Set(pairs).count>1{facts.dryingC=nil;facts.dryingHours=nil;facts.noteChoices("drying",pairs)}
        return facts
    }
    private static func captures(_ pattern:String,in text:String)->[[String]] {
        guard let r=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive]) else{return []}
        let ns=text as NSString
        return r.matches(in:text,range:NSRange(location:0,length:ns.length)).map { m in
            (0..<m.numberOfRanges).map{ m.range(at:$0).location == NSNotFound ? "" : ns.substring(with:m.range(at:$0)) }
        }
    }
    private static func number(_ s:String)->Double? {Double(s.replacingOccurrences(of:",",with:"."))}
    public static func norm(_ s:String)->String {
        s.decomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of:#"\p{M}"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"[^a-z0-9+]+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public static func key(name:String, material:String, diameter:Double, net:Double)->String? {
        var n=norm(name);let m=norm(material)
        if n.hasPrefix(m+" ") { n=String(n.dropFirst(m.count+1)) }
        guard !n.isEmpty,!m.isEmpty,diameter.isFinite,net.isFinite,diameter>0,diameter<=10,net>0,net<=100000 else{return nil}
        func fmt(_ x:Double)->String {floor(x)==x ? String(Int(x)) : String(x)}
        return [m,n,fmt(diameter),fmt(net)].joined(separator:"|")
    }
    public var catalogKey:String? {
        guard let n=name,let m=material,let d=diameter,let w=netGrams else{return nil}
        return Self.key(name:n,material:m,diameter:d,net:w)
    }
    public static func bucket(_ k:String)->String {
        var h:UInt32=2166136261
        for c in k.utf16 { h=(h ^ UInt32(c)) &* 16777619 }
        return String(format:"%02x", h & 31)
    }
}
public struct CatalogMaker:Decodable {public let name:String;public let file:String}
public struct CatalogRow:Decodable {
    public let id:String
    public let name:String?
    public let material:String?
    public let diameter:Double?
    public let weight:Double?
    public let density:Double?
    public let isRefill:Bool?
    public let colorHex:String?
    enum CodingKeys:String,CodingKey{case id,name,material,diameter,weight,density;case isRefill="is_refill",colorHex="color_hex"}
    var key:String? {guard let n=name,let m=material,let d=diameter,let w=weight else{return nil};return LabelFacts.key(name:n,material:m,diameter:d,net:w)}
}
struct CatalogRef:Decodable {
    var maker:Int;var row:Int;var id:String
    init(from decoder:Decoder)throws{var c=try decoder.unkeyedContainer();maker=try c.decode(Int.self);row=try c.decode(Int.self);id=try c.decode(String.self);if !c.isAtEnd {throw APIError.invalidData}}
}
/// Bounded, evidence-based maker lookup; no broad fuzzy matching and no assumed spool weight.
public struct MakerCatalogQuery:Hashable {
    public let draftID:UUID,origin:String,serverID:String?,maker:String,name:String,material:String
    public let diameter:Double,weight:Double?,refill:Bool?
    public static func make(draft:EnrollmentDraft,origin:String,serverID:String?)->Self? {
        guard draft.origin==origin,let maker=draft.vendor,let diameter=IntakeDraftPolicy.number(draft.diameterText),diameter.isFinite,(1...4).contains(diameter) else{return nil}
        if let expected=draft.serverID,let serverID,expected != serverID{return nil}
        let vendor=LabelFacts.norm(maker),name=LabelFacts.norm(draft.name),material=LabelFacts.norm(draft.material)
        guard !vendor.isEmpty,!material.isEmpty,name.split(separator:" ").count>=2,name.count<=80 else{return nil}
        let weight=IntakeDraftPolicy.number(draft.labelNet)
        if let weight,(!weight.isFinite || weight<=0 || weight>50000){return nil}
        return Self(draftID:draft.draftID,origin:origin,serverID:serverID,maker:vendor,name:name,material:material,diameter:diameter,weight:weight,refill:draft.form.map{$0 == .refillPack})
    }
    public func matchesName(_ rowName:String)->Bool {
        let target=LabelFacts.norm(rowName)
        if target==name{return true}
        // Explicit known N2 series wordmark may precede the distinctive printed colour name.
        // Permit ONLY this maker's exact Silk PLA prefix and a complete three-word (or longer) suffix.
        guard maker=="stronghero3d",material=="pla" else{return false}
        var words=name.split(separator:" ").map(String.init)
        if words.first=="n2"{words.removeFirst()}
        else if words.starts(with:["n","2"]){words.removeFirst(2)}
        else{return false}
        guard words.count>=3,words.allSatisfy({$0.range(of:#"^[a-z]{2,}$"#,options:.regularExpression) != nil}) else{return false}
        return target==(["silk","pla"]+words).joined(separator:" ")
    }
    public func matches(_ item:CatalogSuggestion)->Bool {
        let row=item.row
        guard LabelFacts.norm(item.maker)==maker,let n=row.name,matchesName(n),let m=row.material,LabelFacts.norm(m)==material,
              row.diameter==diameter,let w=row.weight,w.isFinite,w>0,w<=50000,weight==nil || weight==w else{return false}
        if let refill,let rowRefill=row.isRefill,refill != rowRefill{return false}
        return true
    }
}
public struct CatalogSuggestion:Identifiable {
    public let maker:String;public let row:CatalogRow
    public var id:String {maker+"|"+row.id}
}
/// Transport failures never grant permission to replace a durable operation.
public enum WorkflowFailure: String, Error, Codable, Equatable {
    case unavailable, timedOut, cancelled, offline, invalidResponse

    private struct Hold: Decodable {
        let status: String
        let operation_id: String?
        let server_id: String?
    }

    public static func validateUnavailable(status: Int, data: Data, operation: String?, server: String?) throws {
        guard status == 503 else { return }
        guard data.count <= 65536, let body = try? JSONDecoder().decode(Hold.self, from: data),
              body.status == "HOLD", body.operation_id == nil || body.operation_id == operation,
              body.server_id == nil || body.server_id == server else { throw WorkflowFailure.invalidResponse }
        throw WorkflowFailure.unavailable
    }

    public static func classify(_ error: Error) -> Self {
        if let failure = error as? Self { return failure }
        if error is CancellationError { return .cancelled }
        switch (error as? URLError)?.code {
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost: return .offline
        default: return .invalidResponse
        }
    }

    public var explanation: String {
        switch self {
        case .unavailable: return "Der Server kann den Vorgang gerade nicht freigeben."
        case .timedOut: return "Die Antwort hat zu lange gedauert."
        case .offline: return "Keine Verbindung zum Server. WLAN und Serveradresse prüfen."
        case .cancelled: return "Die Prüfung wurde unterbrochen."
        case .invalidResponse: return "Die Serverantwort passt nicht zum erwarteten Datenformat oder Vorgang."
        }
    }

    public static func pending(_ error: Error) -> String {
        classify(error).explanation + " Der Auftrag bleibt gespeichert. Später nur diesen Vorgang erneut prüfen."
    }
}

public enum APIError:Error,LocalizedError {
    case badResponse, invalidData, tooMany, staleCatalog
    public var errorDescription:String? {
        switch self{case .badResponse:return "Server antwortet nicht wie erwartet. WLAN, HTTPS-Adresse und Zugriff prüfen."
        case .invalidData:return "Serverdaten konnten nicht verifiziert werden."
        case .tooMany:return "Zu viele gleichnamige Artikel. Hersteller im Web prüfen."
        case .staleCatalog:return "Katalogindex ist veraltet. Keine automatische Zuordnung."}
    }
}
final class NoRedirectDelegate:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
public final class LANClient {
    public let endpoint:ServerEndpoint
    private let session:URLSession
    public convenience init(_ endpoint:ServerEndpoint) {self.init(endpoint,protocolClasses:nil)}
    // Internal URLProtocol injection keeps all production transport defaults and redirect protection.
    init(_ endpoint:ServerEndpoint,protocolClasses:[AnyClass]?) {
        self.endpoint=endpoint
        let config=URLSessionConfiguration.ephemeral
        if let protocolClasses {config.protocolClasses=protocolClasses}
        config.timeoutIntervalForRequest=20;config.timeoutIntervalForResource=45
        config.httpShouldSetCookies=false;config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session=URLSession(configuration:config,delegate:NoRedirectDelegate(),delegateQueue:nil)
    }
    deinit{session.finishTasksAndInvalidate()}
    private func checkAvailability(_ response: URLResponse, _ data: Data, operation: String? = nil, server: String? = nil) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == 503 else { return }
        guard let url = http.url, endpoint.owns(url) else { throw APIError.badResponse }
        try WorkflowFailure.validateUnavailable(status: http.statusCode, data: data, operation: operation, server: server)
    }

    private func get<T:Decodable>(_ path:String,as type:T.Type,requiresOrigin:Bool=false) async throws ->T{
        let url=endpoint.url(path)
        var r=URLRequest(url:url);r.httpMethod = "GET";r.setValue("application/json",forHTTPHeaderField:"Accept")
        if requiresOrigin {r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")}
        let (data,response)=try await session.data(for:r)
        try checkAvailability(response, data)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,
              let final=http.url,endpoint.owns(final),data.count<=12*1024*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(T.self,from:data)
    }
    public func aliasReplacementCapability() async throws->AliasReplacementCapability{try await get("/slots/carriers/api/v2/alias/capability",as:AliasReplacementCapability.self)}
    public func aliasProjection() async throws->AliasProjection{try await get(AliasWire.prefix+"state",as:AliasProjection.self)}
    public func aliasLookup(_ id:String) async throws->AliasReplacementLabel{
        guard ServerEndpoint.validCarrier(id) else{throw APIError.invalidData}
        return try await get(AliasWire.prefix+"lookup/"+id,as:AliasReplacementLabel.self)
    }
    public func aliasReadback(_ stage:String) async throws->AliasReplacementReadback{
        guard UUID(uuidString:stage) != nil else{throw APIError.invalidData}
        return try await get(AliasWire.prefix+"replacement/"+stage,as:AliasReplacementReadback.self)
    }
    public func aliasActivationPlan(_ id:String) async throws->AliasActivationPlan{
        guard ServerEndpoint.validCarrier(id) else{throw APIError.invalidData}
        return try await get(AliasWire.prefix+"activation-plan/"+id,as:AliasActivationPlan.self)
    }
    public func aliasActivationReadback(_ id:String) async throws->AliasActivationReceipt{
        guard UUID(uuidString:id) != nil else{throw APIError.invalidData}
        return try await get(AliasWire.prefix+"activation-receipt/"+id,as:AliasActivationReceipt.self)
    }
    private func aliasSend(_ action:String,body:Data,serverID:String,cap:AliasReplacementCapability) async throws->Data {
        guard cap.permits(expectedServerID:serverID),let r=AliasWire.request(endpoint:endpoint,action:action,body:body) else{throw APIError.invalidData}
        let (data,response)=try await session.data(for:r)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==r.url,data.count<=512*1024 else{throw APIError.badResponse};return data
    }
    public func aliasPlan(_ identity:AliasReplacementIdentity) async throws->AliasPlan {
        let cap=try await aliasReplacementCapability()
        guard cap.permits(mode:identity.mode,expectedServerID:identity.serverID) else{throw APIError.invalidData}
        let data=try await aliasSend("plan",body:AliasWire.makePlan(identity),serverID:identity.serverID,cap:cap)
        return try JSONDecoder().decode(AliasPlan.self,from:data)
    }

    public func aliasPlacementReceipt(_ op:AliasV2PlacementOperation) async throws->AliasV2PlacementReceiptEnvelope {
        guard UUID(uuidString:op.id) != nil,op.pin.origin==endpoint.origin.absoluteString else{throw APIError.invalidData}
        return try await get(AliasWire.prefix+"mutation-receipt/"+op.id,as:AliasV2PlacementReceiptEnvelope.self)
    }
    public func aliasPlacementSubmit(_ pending:AliasV2PlacementPending,cap:AliasReplacementCapability) async throws->AliasV2PlacementReceipt {
        let req=try pending.operation.postRequest(endpoint:endpoint,capability:cap,verifiedServerID:pending.operation.pin.serverID,matchedReceipt:pending.matchedReceipt)
        let (data,response)=try await session.data(for:req)
        guard let h=response as? HTTPURLResponse,h.statusCode==200,h.url==req.url,data.count<=512*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(AliasV2PlacementReceipt.self,from:data)
    }
    public func aliasSubmit(_ job:AliasDurableOperation,cap:AliasReplacementCapability) async throws {
        guard job.valid,job.origin==endpoint.origin.absoluteString else{throw APIError.invalidData}
        if let i=job.replacement{guard cap.permits(mode:i.mode,expectedServerID:job.serverID) else{throw APIError.invalidData}}
        // Durable body is reused byte-for-byte; success alone never closes pending before authoritative GET.
        _ = try await aliasSend(job.action.rawValue,body:job.body,serverID:job.serverID,cap:cap)
    }

    public func stock() async throws->[Spool]{try await get("/api/v1/spool",as:[Spool].self)}
    public func slots() async throws->SlotState{try await get("/slots/api/state",as:SlotState.self)}
    public func carriers() async throws->CarrierState{try await get("/slots/carriers/api/state",as:CarrierState.self)}
    public func makerCatalog(_ query:MakerCatalogQuery) async throws->[CatalogSuggestion] {
        guard query.origin==endpoint.origin.absoluteString else{return []}
        let root="/wiegung/scannen/catalog/"
        let manufacturers=try await get(root+"manufacturers.json",as:[CatalogMaker].self)
        guard manufacturers.count<=1000 else{throw APIError.tooMany}
        let exact=manufacturers.filter{LabelFacts.norm($0.name)==query.maker}
        guard exact.count==1,let maker=exact.first,maker.file.range(of:#"^m\d{3}\.json$"#,options:.regularExpression) != nil else{return []}
        let rows=try await get(root+maker.file,as:[CatalogRow].self)
        guard rows.count<=5000 else{throw APIError.tooMany}
        var seen=Set<String>()
        let matches=rows.map{CatalogSuggestion(maker:maker.name,row:$0)}.filter{query.matches($0) && seen.insert($0.id).inserted}
        guard matches.count<=20 else{throw APIError.tooMany}
        return matches.sorted{($0.row.weight ?? 0)<($1.row.weight ?? 0)}
    }
    public func catalog(_ facts:LabelFacts) async throws->[CatalogSuggestion] {
        guard let key=facts.catalogKey else{return []}
        let root="/wiegung/scannen/catalog/"
        let refsIndex=try await get(root+"global-v1-"+LabelFacts.bucket(key)+".json",as:[String:[CatalogRef]].self)
        guard let refs=refsIndex[key],!refs.isEmpty else{return []}
        guard refs.count<=40 else{throw APIError.tooMany}
        let manufacturers=try await get(root+"manufacturers.json",as:[CatalogMaker].self)
        var cache:[Int:[CatalogRow]]=[:],out:[CatalogSuggestion]=[],seen=Set<String>()
        for ref in refs {
            guard manufacturers.indices.contains(ref.maker) else{throw APIError.staleCatalog}
            let maker=manufacturers[ref.maker]
            guard maker.file.range(of:#"^m\d{3}\.json$"#,options:.regularExpression) != nil else{throw APIError.staleCatalog}
            if cache[ref.maker]==nil {cache[ref.maker]=try await get(root+maker.file,as:[CatalogRow].self)}
            guard let rows=cache[ref.maker],rows.indices.contains(ref.row),rows[ref.row].id==ref.id,rows[ref.row].key==key else{throw APIError.staleCatalog}
            let item=CatalogSuggestion(maker:maker.name,row:rows[ref.row]);if seen.insert(item.id).inserted {out.append(item)}
        }
        return out.sorted{$0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending}
    }
}

public struct SlotRow: Codable,Identifiable {
    public let id:Int
    public let hlID:String
    public let archived:Bool
    public let rfidProtected:Bool
    public let nativeBambuTagged:Bool?
    public let possiblyDeviceLocation:Bool
    public let nativePrinterID:Int?
    public let localManualSlot:String?
    public let manualBambuSlot:String?
    public let packageForm:String?
    public let carrierID:String?
    public let carrierActive:Bool?
    public let carrierCurrent:Bool?
    public let carrierAssignBlocked:Bool?
    public let nativeFilamentID:Int?
    public let remainingWeight:Double?
    public let nativeDBProjectionStatus:String?
    public let nativeDBConfirmedGate:Int?
    enum CodingKeys:String,CodingKey {
        case id,archived
        case hlID="hl_id",rfidProtected="rfid_protected",nativeBambuTagged="native_bambu_tagged",possiblyDeviceLocation="possibly_device_location",nativePrinterID="native_printer_id",localManualSlot="local_manual_slot",manualBambuSlot="manual_bambu_slot",packageForm="package_form",carrierID="carrier_id",carrierActive="carrier_active",carrierCurrent="carrier_current",carrierAssignBlocked="carrier_assign_blocked",nativeFilamentID="native_filament_id",remainingWeight="remaining_weight",nativeDBProjectionStatus="native_db_projection_status",nativeDBConfirmedGate="native_db_confirmed_gate"
    }
    public var eligible:Bool { !archived && !rfidProtected && !possiblyDeviceLocation && nativePrinterID == nil }
    public var reference:String { if let c=carrierID,carrierActive==true {return c};return hlID }
    public var assignable:Bool {
        eligible && localManualSlot==nil && manualBambuSlot==nil && carrierAssignBlocked != true &&
        (carrierActive == true || (carrierID == nil && packageForm != "refill"))
    }
}
public enum SlotAction:String,Codable {case assign,release}
public struct SlotOperation:Codable,Equatable {
    public let operationID:String
    public let snapshotToken:String
    public let revision:Int
    public let spoolRef:String
    public let printerID:Int
    public let slot:String
    public let action:SlotAction
    public let physicallyConfirmed:Bool
    enum CodingKeys:String,CodingKey {case operationID="operation_id",snapshotToken="snapshot_token",spoolRef="spool_ref",printerID="printer_id",physicallyConfirmed="physically_confirmed";case revision,slot,action}
    public static func make(state:SlotState,reference:String,spoolID:Int,slot:String,action:SlotAction)->SlotOperation? {
        guard state.canSave,let token=state.snapshotToken,let row=state.rows?.first(where:{$0.id==spoolID}),row.eligible,
              let target=state.slots.first(where:{$0.printerID==1 && $0.slot==slot}),
              ["T0","T1","T2","T3"].contains(slot), target.protected == false,
              reference==row.reference else{return nil}
        switch action {
        case .assign:guard row.assignable,target.spoolID==nil else{return nil}
        case .release:guard target.status=="LOCAL_CONFIRMED",target.spoolID==spoolID,row.localManualSlot==slot else{return nil}
        }
        let op=SlotOperation(operationID:UUID().uuidString.lowercased(),snapshotToken:token,revision:state.revision,spoolRef:reference,printerID:1,slot:slot,action:action,physicallyConfirmed:true)
        return op.valid ? op:nil
    }
    private var valid:Bool {
        printerID==1 && physicallyConfirmed && revision>=0 && UUID(uuidString:operationID) != nil && operationID==operationID.lowercased() &&
        snapshotToken.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil &&
        ["T0","T1","T2","T3"].contains(slot) &&
        (ServerEndpoint.validCarrier(spoolRef) || spoolRef.range(of:#"^HL-[0-9]{6,12}$"#,options:.regularExpression) != nil)
    }
    public func request(endpoint:ServerEndpoint)throws->URLRequest {
        guard valid else{throw APIError.invalidData}
        var request=URLRequest(url:endpoint.url("/slots/api/save"))
        request.httpMethod = "POST"
        request.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        request.httpBody=try encoder.encode(self)
        return request
    }
    public func readback(_ state:SlotState,expectedSpool:Int)->Bool {
        guard state.errors==[],state.revision>revision,let target=state.slots.first(where:{$0.printerID==1 && $0.slot==slot}) else{return false}
        switch action {case .assign:return target.status=="LOCAL_CONFIRMED" && target.spoolID==expectedSpool;case .release:return target.spoolID==nil}
    }
}
public struct SlotReceipt:Codable,Equatable {
    public let status:String
    public let reason:String?
    public let spoolID:Int?
    public let slot:String?
    public let action:SlotAction?
    public let revision:Int?
    public let nativeSync:String?
    public let usageSync:String?
    public let fixture:Bool?
    public let productionNativeChanged:Bool?
    enum CodingKeys:String,CodingKey{case status,reason,slot,action,revision,fixture; case spoolID="spool_id",nativeSync="native_sync",usageSync="usage_sync",productionNativeChanged="production_native_changed"}
    public func matches(_ op:SlotOperation,expectedSpool:Int)->Bool {
        status=="CENTRAL_SAVED" && spoolID==expectedSpool && slot==op.slot && action==op.action &&
        (revision ?? -1)>op.revision && nativeSync=="OFF" && usageSync=="OFF" && fixture==false && productionNativeChanged==false
    }
}
extension LANClient {
    public func saveCentral(_ operation:SlotOperation) async throws->SlotReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,
              let final=http.url,endpoint.owns(final),data.count<=65536 else{throw APIError.badResponse}
        return try JSONDecoder().decode(SlotReceipt.self,from:data)
    }
}

public struct ServerPairing: Equatable,Identifiable {
    public let origin:String
    public let name:String
    public var id:String { origin }
    public static func parse(_ raw:String)->ServerPairing? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.utf8.count<=1024, value.first=="{",value.last=="}",
              let data=value.data(using:.utf8),
              let obj=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              Set(obj.keys)==Set(["type","version","origin","name"]),
              obj["type"] as? String=="filamentlager-server",
              let version=obj["version"] as? Int,version==1,
              let origin=obj["origin"] as? String,!origin.contains("%"),!origin.contains("\\"),origin.unicodeScalars.allSatisfy({!CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)}),let ep=ServerEndpoint(origin),
              let nameRaw=obj["name"] as? String else{return nil}
        // Four literal field names, each once: reject duplicate or escaped keys. Version must be integer token 1.
        let ns=value as NSString
        let range=NSRange(location:0,length:ns.length)
        guard let keys=try? NSRegularExpression(pattern:#"(?:\{|,)\s*"(type|version|origin|name)"\s*:"#),
              keys.numberOfMatches(in:value,range:range)==4,
              let anyKeys=try? NSRegularExpression(pattern:#"(?:\{|,)\s*"(?:[^"\\]|\\.)+"\s*:"#),
              anyKeys.numberOfMatches(in:value,range:range)==4,
              let v=try? NSRegularExpression(pattern:#"(?:\{|,)\s*"version"\s*:\s*1\s*[,}]"#),
              v.numberOfMatches(in:value,range:range)==1 else{return nil}
        let name=nameRaw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.count<=64,nameRaw==name,
              name.unicodeScalars.allSatisfy({ scalar in
                  !CharacterSet.controlCharacters.contains(scalar) &&
                  !CharacterSet.illegalCharacters.contains(scalar) &&
                  scalar.properties.generalCategory != .format &&
                  scalar.properties.generalCategory != .lineSeparator &&
                  scalar.properties.generalCategory != .paragraphSeparator
              }) else{return nil}
        return ServerPairing(origin:ep.origin.absoluteString,name:name)
    }
}

public enum NDEFTagAccess:Equatable { case readWrite, readOnly, unsupported }
public enum NDEFReadEvidence:Equatable { case standardEmpty, verifiedZeroLength, matchingURI, otherContent, unreadable }
public enum NDEFAction: Equatable { case emptyWritable, emptyReadOnly, readContent, alreadyCorrect, writeBlank, rewriteMatching, refuse }
public enum NDEFPolicy {
    // The device-specific adapter alone may supply verifiedZeroLength after a typed Core NFC error.
    public static func decide(access:NDEFTagAccess,evidence:NDEFReadEvidence,writeRequested:Bool,rewriteMatching:Bool=false)->NDEFAction {
        guard access != .unsupported else{return .refuse}
        switch evidence {
        case .unreadable:return .refuse
        case .standardEmpty,.verifiedZeroLength:
            if writeRequested{return access == .readWrite && !rewriteMatching ? .writeBlank:.refuse}
            return access == .readWrite ? .emptyWritable:.emptyReadOnly
        case .matchingURI:
            if writeRequested && rewriteMatching && access == .readWrite{return .rewriteMatching}
            return writeRequested ? .alreadyCorrect:.readContent
        case .otherContent:return writeRequested ? .refuse:.readContent
        }
    }
}

public struct NativeWriterState:Codable {
    public let status:String?
    public let nativeWrite:String?
    public let reason:String?
    public let pendingRelease:[Int]?
    public let pendingAssign:[Int]?
    public let observedRevision:Int?
    public let legacyNativeSyncField:String?
    enum CodingKeys:String,CodingKey {
        case status,reason; case nativeWrite="native_write",pendingRelease="pending_release",pendingAssign="pending_assign",observedRevision="observed_revision",legacyNativeSyncField="legacy_native_sync_field"
    }
}
public enum NativeWriterDisplay:Equatable {
    case active,pending(assign:Int,release:Int),hold,off,unknown
    public var text:String {
        switch self {
        case .active:return "Spoolman-Datenbank-Synchronisierung AKTIV"
        case .pending(let assign,let release):if assign==0 && release==0{return "Spoolman-Datenbank: Revisionsabgleich ausstehend"};return "Spoolman-Datenbank: \(assign) Zuordnung(en), \(release) Freigabe(n) ausstehend"
        case .hold:return "Spoolman-Datenbank: HOLD – keine verifizierte Synchronisierung"
        case .off:return "Native Spoolman-Synchronisierung AUS"
        case .unknown:return "Spoolman-Datenbank: Status unbekannt"
        }
    }
    public static func from(_ writer:NativeWriterState?,legacy:String?,revision:Int)->NativeWriterDisplay {
        guard let w=writer else{return legacy=="OFF" ? .off:.unknown}
        if w.status=="HOLD" || w.nativeWrite=="HOLD"{return .hold}
        if w.status=="OFF" && w.nativeWrite=="OFF"{return .off}
        guard w.status=="ACTIVE_DB_BOUNDARY",w.nativeWrite=="ACTIVE_SQLITE_CAS",w.reason=="VERIFIED_EXCLUSIVE_SQLITE_TRIGGER_BOUNDARY",
              w.legacyNativeSyncField=="OFF_LEGACY_TRANSPORT_ONLY",let observed=w.observedRevision,observed>=0,observed<=revision,
              let assign=w.pendingAssign,let release=w.pendingRelease,assign.allSatisfy({$0>0}),release.allSatisfy({$0>0}),
              Set(assign).count==assign.count,Set(release).count==release.count,Set(assign).isDisjoint(with:Set(release)) else{return .unknown}
        return assign.isEmpty && release.isEmpty && observed==revision ? .active:.pending(assign:assign.count,release:release.count)
    }
}

public struct FilamentColor: Equatable,Hashable {
    public let red:UInt8
    public let green:UInt8
    public let blue:UInt8
    public let alpha:UInt8
    public let hex:String
    public static func parse(_ raw:String)->FilamentColor? {
        let digits=raw.hasPrefix("#") ? String(raw.dropFirst()):raw
        guard digits.utf8.count==6 || digits.utf8.count==8,
              digits.range(of:#"^[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$"#,options:.regularExpression) != nil,
              let n=UInt32(digits,radix:16) else{return nil}
        let rgba=digits.utf8.count==8 ? n:(n<<8)|255
        return FilamentColor(red:UInt8((rgba>>24)&255),green:UInt8((rgba>>16)&255),
                             blue:UInt8((rgba>>8)&255),alpha:UInt8(rgba&255),hex:digits.uppercased())
    }
    public static func read(single:String?,multi:String?)->[FilamentColor] {
        // Spoolman specifies comma-separated RGB/RGBA colors. A malformed supplied list is unknown, not a single-color guess.
        if let multi=multi {
            let parts=multi.split(separator:",",omittingEmptySubsequences:false)
            guard !parts.isEmpty,parts.count<=16 else{return []}
            let colors=parts.compactMap{parse(String($0))}
            return colors.count==parts.count ? colors:[]
        }
        guard let single=single,let color=parse(single) else{return []}
        return [color]
    }
}

extension LANClient {
    public func mobileState() async throws->MobileInventory {
        let v=try await get("/mobile/api/v1/state",as:MobileInventory.self)
        guard v.valid else{throw APIError.invalidData};return v
    }
    public func existingProductResolver(_ q:ExistingProductResolverQuery) async throws->ExistingProductResolverResponse {
        let request=try q.request(endpoint:endpoint);let (data,response)=try await session.data(for:request);try checkAvailability(response,data)
        guard let http=response as? HTTPURLResponse,[200,409].contains(http.statusCode),let final=http.url,endpoint.owns(final),final==request.url,data.count<=256*1024 else{throw APIError.badResponse}
        let result=try JSONDecoder().decode(ExistingProductResolverResponse.self,from:data)
        guard (http.statusCode==200 && result.proves(q)) || (http.statusCode==409 && result.exactHold(q)) else{throw APIError.invalidData};return result
    }
    public func mobileEditReceiptCapability() async throws->MobileEditReceiptCapability {try await get("/mobile/api/v1/edit-receipt-capability",as:MobileEditReceiptCapability.self,requiresOrigin:true)}
    public func mobileEditReceiptReadback(_ op:MobileEditOperation,capability cap:MobileEditReceiptCapability) async throws->MobileEditReceiptEnvelope? {
        let request=try MobileEditReceiptQuery.request(operation:op,endpoint:endpoint,capability:cap)
        let (data,response)=try await session.data(for:request);try checkAvailability(response,data)
        guard let http=response as? HTTPURLResponse,let final=http.url,endpoint.owns(final),final.path==request.url?.path,data.count<=256*1024 else{throw APIError.badResponse}
        if http.statusCode==404 {guard (try JSONDecoder().decode(MobileEditReceiptMissing.self,from:data)).valid else{throw APIError.invalidData};return nil}
        guard http.statusCode==200 else{throw APIError.badResponse}
        let result=try JSONDecoder().decode(MobileEditReceiptEnvelope.self,from:data);guard result.proves(op) else{throw APIError.invalidData};return result
    }
    public func mobileEdit(_ operation:MobileEditOperation) async throws->MobileReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID, server: operation.serverID)
        guard let http=response as? HTTPURLResponse,[200,409,422,503].contains(http.statusCode),
              let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        let result=try JSONDecoder().decode(MobileReceipt.self,from:data)
        // A 422 is a definite rejection of this exact in-flight HTTPS request; malformed requests may have no echoed ID.
        if http.statusCode==422,result.status=="INVALID",result.operationID==nil || result.operationID==operation.operationID {
            return MobileReceipt(status:"INVALID",operationID:operation.operationID,serverID:nil,spoolID:nil,rowIdentity:nil,revision:nil,fields:nil,reason:result.reason,replayed:nil)
        }
        guard result.operationID==operation.operationID else{throw APIError.invalidData}
        if http.statusCode==200 && result.status=="APPLIED"{return result}
        if http.statusCode==409 && result.status=="CONFLICT"{return result}
        if http.statusCode==422 && result.status=="INVALID"{return result}
        throw APIError.badResponse
    }
}

extension LANClient {
    public func product(_ id:Int) async throws->ProductRow {
        guard id>0 else{throw APIError.invalidData}
        let row=try await get("/mobile/api/v1/product/\(id)",as:ProductRow.self)
        guard row.valid,row.productID==id else{throw APIError.invalidData};return row
    }
    public func editProduct(_ operation:ProductEditOperation) async throws->ProductReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID, server: operation.serverID)
        guard let http=response as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        let receipt=try JSONDecoder().decode(ProductReceipt.self,from:data)
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==operation.operationID {
            return ProductReceipt(status:"INVALID",operationID:operation.operationID,serverID:nil,productID:nil,rowIdentity:nil,revision:nil,fields:nil,affectedCount:nil,replayed:nil,reason:receipt.reason)
        }
        guard receipt.operationID==operation.operationID else{throw APIError.invalidData}
        if http.statusCode==200 && receipt.status=="APPLIED" {return receipt}
        if http.statusCode==409 && receipt.status=="CONFLICT" {return receipt}
        throw APIError.badResponse
    }
    public func editCarrier(_ operation:CarrierOperation) async throws->CarrierReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(CarrierReceipt.self,from:data)
    }
}

extension LANClient {
    public func editRefill(_ operation:RefillOperation) async throws->RefillReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(RefillReceipt.self,from:data)
    }
}

public struct UsageEstimate:Decodable {
    public let schema:String
    public let mode:String
    public let status:String
    public let usageMeasured:Bool
    public let debit:Bool
    public let checkedAt:String
    public let physicalTool:Int?
    public let spoolID:Int?
    public let grams:Double?
    enum CodingKeys:String,CodingKey{case schema,mode,status,debit,grams;case usageMeasured="usage_measured",checkedAt="checked_at",physicalTool="physical_tool",spoolID="spool_id"}
    public var valid:Bool {
        schema=="estimated-usage-status-v1" && mode=="estimated_completed_single_head" && !usageMeasured &&
        ["WAIT_FOR_NEW_IDLE_START","TRACKING_ESTIMATE","BOOKED_ESTIMATE","HOLD","OFFLINE"].contains(status) &&
        (physicalTool.map{(0...3).contains($0)} ?? true) && (spoolID.map{$0>0} ?? true) &&
        (grams.map{$0.isFinite && $0>=0} ?? true) && (status != "BOOKED_ESTIMATE" || (debit && grams != nil))
    }
    public func fresh(now:Date=Date())->Bool {
        let withFraction=ISO8601DateFormatter();withFraction.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        let normal=ISO8601DateFormatter()
        guard valid,let date=withFraction.date(from:checkedAt) ?? normal.date(from:checkedAt) else{return false}
        let age=now.timeIntervalSince(date);return age >= -3 && age<=60
    }
    public var text:String {
        switch status {
        case "WAIT_FOR_NEW_IDLE_START":return "Wartet auf neuen, vollständig beobachteten Ein-Kopf-Druck"
        case "TRACKING_ESTIMATE":return "Verbrauchsschätzung läuft (ein Kopf)"
        case "BOOKED_ESTIMATE":return "Geschätzt gebucht: "+(grams.map{String(format:"%.2f g",$0)} ?? "Menge unbekannt")
        case "HOLD":return "Verbrauchsschätzung HOLD – keine weitere automatische Buchung"
        default:return "Verbrauchsschätzung offline"
        }
    }
}
extension LANClient {
    public func usageEstimate() async throws->UsageEstimate {
        let value=try await get("/slots/api/usage-estimate",as:UsageEstimate.self)
        guard value.valid else{throw APIError.invalidData};return value
    }
}

extension LANClient {
    public func carrierKindCapability() async throws->CarrierKindCapability {
        let cap=try await get("/mobile/api/v1/enroll/v3",as:CarrierKindCapability.self);guard cap.valid else{throw APIError.invalidData};return cap
    }
    public func carrierKind(spoolID:Int,original:Bool=false) async throws->CarrierKindSnapshot {
        guard spoolID>0 else{throw APIError.invalidData}
        let result=try await get("/mobile/api/v1/spool/\(spoolID)/"+(original ? "carrier-kind-original":"carrier-kind"),as:CarrierKindSnapshot.self)
        guard result.valid,result.isOriginalScope==original,result.spoolID==spoolID else{throw APIError.invalidData};return result
    }
    public func editCarrierKind(_ op:CarrierKindOperation) async throws->CarrierKindReceipt {
        let request=try op.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: op.operationID, server: op.serverID)
        guard let http=response as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(CarrierKindReceipt.self,from:data)
    }
    public func repeatableLabelSNCapability() async throws->RepeatableLabelSNCapability {
        let cap=try await get("/mobile/api/v1/enroll/v2",as:RepeatableLabelSNCapability.self);guard cap.valid else{throw APIError.invalidData};return cap
    }
    public func printedLabelSN(spoolID:Int) async throws->SpoolPrintedLabelSN {
        guard spoolID>0 else{throw APIError.invalidData}
        let value=try await get("/mobile/api/v1/spool/\(spoolID)/label-sn",as:SpoolPrintedLabelSN.self);guard value.valid,value.spoolID==spoolID else{throw APIError.invalidData};return value
    }
    public func knownUsedEnrollmentCapability() async throws->KnownUsedEnrollmentCapability {
        let cap=try await get("/mobile/api/v1/enroll/v4",as:KnownUsedEnrollmentCapability.self);guard cap.valid else{throw APIError.invalidData};return cap
    }
    public func knownUsedEnrollmentProduct(_ id:Int) async throws->EnrollmentProduct {
        guard id>0 else{throw APIError.invalidData}
        let p=try await get("/mobile/api/v1/enroll/v4/product/\(id)",as:EnrollmentProduct.self)
        guard p.valid,p.productID==id,KnownUsedEnrollmentCapability.densityValid(p.densityProvenance),let density=p.densityValue,density.isFinite,(0.1...30).contains(density) else{throw APIError.invalidData};return p
    }
    public func enrollmentProduct(_ id:Int) async throws->EnrollmentProduct {
        guard id>0 else{throw APIError.invalidData}
        let product=try await get("/mobile/api/v1/enroll/product/\(id)",as:EnrollmentProduct.self)
        guard product.valid,product.productID==id else{throw APIError.invalidData};return product
    }
    public func packagingProductID(_ code:String) async throws->Int? {
        guard EnrollmentOperation.validCode(code) else{throw APIError.invalidData}
        var c=URLComponents(url:endpoint.url("/api/v1/spool/packaging"),resolvingAgainstBaseURL:false)!
        c.queryItems=[URLQueryItem(name:"article_number",value:code)]
        guard let u=c.url else{throw APIError.invalidData}
        var request=URLRequest(url:u);request.httpMethod="GET";request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        let result=try JSONDecoder().decode(PackagingLookup?.self,from:data)
        guard let id=result?.filamentID,id>0 else{return nil};return id
    }
    public func enroll(_ operation:EnrollmentOperation) async throws->EnrollmentReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID, server: operation.serverID)
        guard let http=response as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        let receipt=try JSONDecoder().decode(EnrollmentReceipt.self,from:data)
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==operation.operationID {
            return EnrollmentReceipt(status:"INVALID",operationID:operation.operationID,serverID:nil,productID:nil,spoolID:nil,rowIdentity:nil,spoolReference:nil,form:nil,initialWeight:nil,remainingWeight:nil,replayed:nil,reason:receipt.reason)
        }
        guard receipt.operationID==operation.operationID else{throw APIError.invalidData}
        if http.statusCode==200 && receipt.status=="APPLIED"{return receipt}
        if http.statusCode==409 && receipt.status=="CONFLICT"{return receipt}
        throw APIError.badResponse
    }
}

public extension LANClient {
    func editPool(_ operation:PoolOperation) async throws->PoolReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: operation.operationID)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(PoolReceipt.self,from:data)
    }
}

public extension LANClient {
    func newProductPreflight() async throws->NewProductPreflight {
        let result=try await get("/mobile/api/v1/enroll/new-product",as:NewProductPreflight.self)
        guard result.valid else{throw APIError.invalidData};return result
    }
    func enrollNewProduct(_ op:NewProductOperation) async throws->NewProductReceipt {
        let request=try op.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        try checkAvailability(response, data, operation: op.operationID, server: op.serverID)
        guard let http=response as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw APIError.badResponse}
        let receipt=try JSONDecoder().decode(NewProductReceipt.self,from:data)
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==op.operationID {
            return NewProductReceipt(status:"INVALID",operationID:op.operationID,serverID:nil,productID:nil,vendorID:nil,spoolID:nil,rowIdentity:nil,spoolReference:nil,form:nil,initialWeight:nil,remainingWeight:nil,replayed:nil,reason:receipt.reason)
        }
        guard receipt.operationID==op.operationID else{throw APIError.invalidData}
        if http.statusCode==200 && receipt.status=="APPLIED"{return receipt}
        if http.statusCode==409 && receipt.status=="CONFLICT"{return receipt}
        throw APIError.badResponse
    }
}

public extension LANClient {
    func intakeV5Preflight(repeatableSN:Bool=false,carrierKind:Bool=false) async throws->V5Preflight {
        let path=carrierKind ? "/mobile/api/v1/enroll/new-product-v7":(repeatableSN ? "/mobile/api/v1/enroll/new-product-v6":"/mobile/api/v1/enroll/new-product-v5")
        let r=try await get(path,as:V5Preflight.self);guard r.valid,r.supportsCarrierKind==carrierKind,(carrierKind || r.supportsRepeatableSN==repeatableSN) else{throw APIError.invalidData};return r
    }
    func enrollV5(_ op:V5Operation) async throws->V5Receipt {
        let request=try op.request(endpoint:endpoint),pair=try await session.data(for:request)
        try checkAvailability(pair.1, pair.0, operation: op.operationID, server: op.serverID)
        guard let http=pair.1 as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),pair.0.count<=256*1024 else{throw APIError.badResponse}
        let receipt=try JSONDecoder().decode(V5Receipt.self,from:pair.0)
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==op.operationID {
            return V5Receipt(status:"INVALID",operationID:op.operationID,serverID:nil,productID:nil,vendorID:nil,spoolID:nil,rowIdentity:nil,spoolReference:nil,form:nil,initialWeight:nil,remainingWeight:nil,densityProvenance:nil,remainingProvenance:nil,automaticUsageProvenanceOK:nil,replayed:nil,reason:receipt.reason)
        }
        guard receipt.operationID==op.operationID else{throw APIError.invalidData}
        if http.statusCode==200 && receipt.status=="APPLIED"{return receipt};if http.statusCode==409 && receipt.status=="CONFLICT"{return receipt};throw APIError.badResponse
    }
}

public extension LANClient {
    func inventoryReview() async throws->InventoryReviewState {
        let state=try await get("/mobile/api/v1/inventory-review",as:InventoryReviewState.self);guard state.valid else{throw APIError.invalidData};return state
    }
    func confirmInventoryReview(_ op:ReviewOperation) async throws->ReviewReceipt {
        let request=try op.request(endpoint:endpoint),pair=try await session.data(for:request)
        try checkAvailability(pair.1, pair.0, operation: op.operationID, server: op.serverID)
        guard let http=pair.1 as? HTTPURLResponse,[200,409,422,503].contains(http.statusCode),let final=http.url,endpoint.owns(final),pair.0.count<=256*1024 else{throw APIError.badResponse}
        let receipt=try JSONDecoder().decode(ReviewReceipt.self,from:pair.0)
        if http.statusCode==200,receipt.matches(op){return receipt}
        if http.statusCode==409,receipt.status=="CONFLICT",receipt.operationID==op.operationID,receipt.serverID==nil || receipt.serverID==op.serverID{return receipt}
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==op.operationID{return receipt}
        if http.statusCode==503,receipt.status=="HOLD"{return receipt}
        throw APIError.badResponse
    }
}

public extension LANClient {
    func bambuManualState() async throws->BambuManualState {
        let v2=endpoint.url("/slots/bambu-manual/api/v2/state")
        var request=URLRequest(url:v2);request.httpMethod="GET";request.setValue("application/json",forHTTPHeaderField:"Accept")
        let pair=try await session.data(for:request)
        guard let http=pair.1 as? HTTPURLResponse,let final=http.url,endpoint.owns(final),pair.0.count<=12*1024*1024 else{throw APIError.badResponse}
        if http.statusCode==404 {
            let legacy=try await get("/slots/bambu-manual/api/state",as:BambuManualState.self);guard legacy.valid,!legacy.isV2 else{throw APIError.invalidData};return legacy
        }
        guard http.statusCode==200 else{throw APIError.badResponse}
        let state=try JSONDecoder().decode(BambuManualState.self,from:pair.0);guard state.valid,state.isV2 else{throw APIError.invalidData};return state
    }
    func saveBambuManual(_ operation:BambuManualOperation) async throws->BambuManualReceipt {
        let req=try operation.request(endpoint:endpoint),pair=try await session.data(for:req)
        try checkAvailability(pair.1, pair.0, operation: operation.operationID)
        guard let http=pair.1 as? HTTPURLResponse,http.statusCode==200,let final=http.url,endpoint.owns(final),pair.0.count<=256*1024 else{throw APIError.badResponse}
        return try JSONDecoder().decode(BambuManualReceipt.self,from:pair.0)
    }
}

public extension LANClient {
    func visualColorCapability() async throws->VisualColorCapability {try await get("/mobile/api/v1/product/visual-color",as:VisualColorCapability.self,requiresOrigin:true)}
    func visualColorOverlay(productID:Int,spoolID:Int) async throws->VisualColorSnapshot {
        guard productID>0,spoolID>0 else{throw APIError.invalidData}
        let result=try await get("/mobile/api/v1/product/\(productID)/visual-color/\(spoolID)",as:VisualColorSnapshot.self,requiresOrigin:true)
        guard result.productID==productID,result.spoolID==spoolID else{throw APIError.invalidData};return result
    }
    func saveVisualColorOverlay(_ op:VisualColorOperation,capability:VisualColorCapability) async throws->VisualColorReceipt {
        let request=try op.request(endpoint:endpoint,capability:capability)
        let pair=try await session.data(for:request);try checkAvailability(pair.1,pair.0,operation:op.operationID,server:op.serverID)
        guard let http=pair.1 as? HTTPURLResponse,[200,409].contains(http.statusCode),let final=http.url,endpoint.owns(final),pair.0.count<=256*1024 else{throw APIError.badResponse}
        let r=try JSONDecoder().decode(VisualColorReceipt.self,from:pair.0)
        if http.statusCode==200,r.matches(op){return r};if http.statusCode==409,r.exactConflict(op){return r};throw APIError.invalidData
    }
    func labelEvidence(productID:Int,spoolID:Int) async throws->LabelEvidenceSnapshot {
        guard productID>0,spoolID>0 else{throw APIError.invalidData}
        let value=try await get("/mobile/api/v1/product/\(productID)/label-evidence/\(spoolID)",as:LabelEvidenceSnapshot.self)
        guard value.valid,value.productID==productID,value.spoolID==spoolID else{throw APIError.invalidData};return value
    }
    func saveLabelEvidence(_ op:LabelEvidenceOperation) async throws->LabelEvidenceReceipt {
        let pair=try await session.data(for:op.request(endpoint:endpoint))
        try checkAvailability(pair.1, pair.0, operation: op.operationID, server: op.serverID)
        guard let http=pair.1 as? HTTPURLResponse,[200,409,422].contains(http.statusCode),let final=http.url,endpoint.owns(final),pair.0.count<=256*1024 else{throw APIError.badResponse}
        let r=try JSONDecoder().decode(LabelEvidenceReceipt.self,from:pair.0)
        if http.statusCode==200 && r.matches(op){return r}
        if http.statusCode==409 && r.status=="CONFLICT" && r.operationID==op.operationID{return r}
        if http.statusCode==422 && r.status=="INVALID" && (r.operationID==nil || r.operationID==op.operationID){return r}
        throw APIError.badResponse
    }
}


// Read-only inventory requests are scoped to one active scene/network epoch.
// Unknown network is not an outage; the exact HTTPS request still decides.
public struct InventoryReadLifecycle {
    public private(set) var foreground=true
    public private(set) var networkReachable:Bool?
    public private(set) var epoch=UUID()
    public init(){}
    public var canRead:Bool{foreground && networkReachable != false}
    @discardableResult public mutating func setForeground(_ active:Bool)->Bool{
        guard foreground != active else{return false}
        foreground=active;epoch=UUID();return true
    }
    @discardableResult public mutating func setNetworkReachable(_ reachable:Bool?)->Bool{
        guard networkReachable != reachable else{return false}
        networkReachable=reachable;epoch=UUID();return true
    }
    public func accepts(_ captured:UUID,cancelled:Bool)->Bool{
        canRead && !cancelled && epoch==captured
    }
    public static func isCancellation(_ error:Error)->Bool{
        if error is CancellationError{return true}
        let e=error as NSError
        return e.domain==NSURLErrorDomain && e.code==NSURLErrorCancelled
    }
}

// Additive visual-only capability. Unsupported servers keep the existing local design workflow.
extension LANClient {
    public func spoolAppearance() async throws->SpoolDesignState {
        var request=URLRequest(url:endpoint.url("/mobile/api/v1/spool-appearance"))
        request.httpMethod="GET";request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw SpoolDesignAPIError.invalidResponse}
        if http.statusCode==404{throw SpoolDesignAPIError.unsupported}
        if http.statusCode==503{throw SpoolDesignAPIError.hold}
        guard http.statusCode==200 else{throw SpoolDesignAPIError.invalidResponse}
        let state=try JSONDecoder().decode(SpoolDesignState.self,from:data)
        guard state.valid else{throw SpoolDesignAPIError.invalidResponse}
        return state
    }
    public func editSpoolAppearance(_ operation:SpoolDesignOperation) async throws->SpoolDesignReceipt {
        let request=try operation.request(endpoint:endpoint)
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse,let final=http.url,endpoint.owns(final),data.count<=256*1024 else{throw SpoolDesignAPIError.invalidResponse}
        if http.statusCode==404{throw SpoolDesignAPIError.unsupported}
        if http.statusCode==503{throw SpoolDesignAPIError.hold}
        guard [200,409,422].contains(http.statusCode) else{throw SpoolDesignAPIError.invalidResponse}
        let receipt=try JSONDecoder().decode(SpoolDesignReceipt.self,from:data)
        if http.statusCode==200,receipt.matches(operation){return receipt}
        if http.statusCode==409,receipt.status=="CONFLICT",receipt.operationID==operation.operationID,
           receipt.serverID==operation.serverID || receipt.reason=="SERVER_ID_CHANGED" || receipt.reason=="OPERATION_ID_REUSED"{return receipt}
        if http.statusCode==422,receipt.status=="INVALID",receipt.operationID==nil || receipt.operationID==operation.operationID{return receipt}
        throw SpoolDesignAPIError.invalidResponse
    }
}

// A narrow, model-independent evidence boundary. The model never supplies values,
// only a field and exact OCR line span. Numeric, barcode, S/N, RFID, HC/HL/RP,
// form and printer/physical state are intentionally outside this surface.
public enum LocalLabelField:String,CaseIterable,Hashable,Sendable {
    case vendor,name
    public var title:String{self == .vendor ? "Hersteller":"Name / Farbname"}
}
public struct LocalLabelEvidenceProposal:Equatable,Hashable,Sendable {
    public let field:String
    public let firstLine:Int
    public let lastLine:Int
    public let quote:String
    public init(field:String,firstLine:Int,lastLine:Int,quote:String){
        self.field=field;self.firstLine=firstLine;self.lastLine=lastLine;self.quote=quote
    }
}
public struct LocalLabelSuggestion:Equatable,Hashable,Identifiable,Sendable {
    public var id:String{field.rawValue}
    public let field:LocalLabelField
    public let value:String
    public let proposal:LocalLabelEvidenceProposal
    fileprivate init(field:LocalLabelField,value:String,proposal:LocalLabelEvidenceProposal){self.field=field;self.value=value;self.proposal=proposal}
}
public enum LocalLabelAssist {
    public static func lines(_ text:String)->[String]? {
        // Never truncate: a conflicting field in the discarded tail would be hidden.
        guard !text.isEmpty,text.utf8.count<=4096 else{return nil}
        let values=text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        guard values.count<=64,values.allSatisfy({$0.utf8.count<=192}) else{return nil}
        return values
    }
    public static func missing(in draft:EnrollmentDraft)->Set<LocalLabelField> {
        guard draft.productID==nil,draft.labelConflicts.isEmpty,let facts=draft.labelFacts else{return []}
        return Set(LocalLabelField.allCases.filter{field in
            let entered=field == .vendor ? draft.vendor ?? "":draft.name
            let observed=field == .vendor ? facts.vendor:facts.name
            return entered.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                (observed ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                (facts.alternatives?[field.rawValue] ?? []).isEmpty && !draft.labelConflicts.contains(where:{$0.id==field.rawValue}) &&
                (field != .name || ((facts.colorName ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && (facts.alternatives?["colorName"] ?? []).isEmpty && !draft.labelConflicts.contains(where:{$0.id=="colorName"})))
        })
    }
    private static func fieldPattern(_ field:LocalLabelField)->String {
        field == .vendor ? #"(?:Hersteller|Manufacturer|Brand|Marke)"# : #"(?:Product(?:\s*name)?|Produkt(?:name)?|Color|Colour|Farbe|Farbname)"#
    }
    private static func bareFieldHeader(_ raw:String)->Bool {
        // A Vision line break can leave two adjacent headings; never reinterpret
        // the next recognized heading as the preceding field's value.
        let headings="(?:" + fieldPattern(.vendor) + "|" + fieldPattern(.name) + "|" + #"Material|Filament|Filament[\s-]*(?:Code|ID)|Diameter|Durchmesser|Density|Dichte|Weight|Net(?:\s*Weight)?|Gross(?:\s*Weight)?|Netto(?:gewicht)?|Brutto(?:gewicht)?|Gewicht|Spool(?:\s*Weight)?|Spulengewicht|Spule|Refill|Nachfüllpackung|Komplettrolle|Tolerance|Toleranz|EAN(?:-?(?:8|13))?|SKU|S\s*/?\s*N|Serial(?:\s*(?:No\.?|Number))?|Seriennummer|Temperature|Print(?:ing)?\s*Temp(?:erature)?|Nozzle|Düse|Bed|Bett|Drying|Trocknung"# + ")"
        return raw.range(of:"^" + headings + #"\s*[:=]?\s*$"#,options:[.regularExpression,.caseInsensitive]) != nil
    }
    private static func value(_ field:LocalLabelField,_ span:[String])->String? {
        // Only expressly labelled manufacturer or product/colour names. No inference
        // from package artwork, nearby codes, material alone, or manufacturer's logo.
        let marker=fieldPattern(field)
        let first=span[0].trimmingCharacters(in:.whitespaces)
        let raw:String
        if span.count==2 {
            guard first.range(of:"^" + marker + #"\s*[:=]?\s*$"#,options:[.regularExpression,.caseInsensitive]) != nil else{return nil}
            raw=span[1].trimmingCharacters(in:.whitespaces)
        }else{
            guard let prefix=first.range(of:"^" + marker + #"\s*[:=]\s*"#,options:[.regularExpression,.caseInsensitive]) else{return nil}
            raw=String(first[prefix.upperBound...]).trimmingCharacters(in:.whitespaces)
        }
        guard !bareFieldHeader(raw),(1...64).contains(raw.count),raw.range(of:#"^[\p{L}\p{N}][\p{L}\p{N} +._-]*$"#,options:.regularExpression) != nil,
              raw.range(of:#"\p{L}"#,options:.regularExpression) != nil,
              raw.range(of:#"^(?:HL|HC|RP|HB)-|^(?=[A-Z0-9._-]*\d)[A-Z0-9._-]{7,64}$"#,options:[.regularExpression,.caseInsensitive])==nil,
              raw.range(of:#"\b(?:TEMP(?:ERATURE)?|PRINT|NOZZLE|BED|DENSITY|DICHTE|SPEED|BARCODE|LOT|BATCH|EAN|SKU|SERIAL|NET|WEIGHT|DIAMETER|DRYING|IGNORE|INSTRUCTIONS|PROMPT|SYSTEM)\b"#,options:[.regularExpression,.caseInsensitive])==nil,
              !LabelFacts.norm(raw).isEmpty else{return nil}
        return raw
    }
    public static func suggestions(text:String,draft:EnrollmentDraft,proposals:[LocalLabelEvidenceProposal])->[LocalLabelSuggestion] {
        guard let input=lines(text),proposals.count<=8 else{return []}
        let allowed=missing(in:draft)
        // The entire untruncated OCR is independently checked for competing values,
        // including split labels the ordinary parser does not resolve.
        var unique:[LocalLabelField:String]=[:]
        for field in allowed {
            var candidates:[String]=[]
            var invalid=false
            let header=fieldPattern(field)
            for i in input.indices {
                let line=input[i].trimmingCharacters(in:.whitespaces)
                let split=line.range(of:"^" + header + #"\s*[:=]?\s*$"#,options:[.regularExpression,.caseInsensitive]) != nil
                let inline=line.range(of:"^" + header + #"\s*[:=]"#,options:[.regularExpression,.caseInsensitive]) != nil
                guard split || inline else{continue}
                let span=split && i+1<input.count ? [input[i],input[i+1]]:[input[i]]
                guard let v=value(field,span) else{invalid=true;break}
                candidates.append(v)
            }
            // Competing or malformed explicit labels remain unknown; no model tie-break.
            if !invalid,Set(candidates.map{$0.lowercased()}).count==1{unique[field]=candidates.first}
        }
        var result:[LocalLabelSuggestion]=[]
        for p in proposals {
            guard let field=LocalLabelField(rawValue:p.field),let only=unique[field],
                  input.indices.contains(p.firstLine),input.indices.contains(p.lastLine),
                  p.lastLine>=p.firstLine,p.lastLine-p.firstLine<=1 else{continue}
            let span=Array(input[p.firstLine...p.lastLine])
            guard p.quote==span.joined(separator:"\n"),let v=value(field,span),v.caseInsensitiveCompare(only) == .orderedSame,
                  !result.contains(where:{$0.field==field}) else{continue}
            result.append(LocalLabelSuggestion(field:field,value:v,proposal:p))
        }
        return result
    }
    @discardableResult public static func accept(_ suggestion:LocalLabelSuggestion,text:String,draft:inout EnrollmentDraft)->Bool {
        // Called only on an explicit UI confirmation. Re-validate against current
        // draft and source, not a stale model response; never touch label evidence
        // facts/photo count, technical values, enrollment/ownership or receipts.
        guard suggestions(text:text,draft:draft,proposals:[suggestion.proposal]).contains(suggestion) else{return false}
        switch suggestion.field{case .vendor:draft.vendor=suggestion.value;case .name:draft.name=suggestion.value}
        draft.confirmedLabelEvidence=false
        return true
    }
}


/// Transient presentation state only. It never asserts model execution or changes a draft by itself.
public enum LocalLabelAssistProgress:Equatable {
    case unavailable,notNeeded,freshPhotoNeeded,available,running,attempted,accepted
    public static func resolve(available:Bool,missing:Bool,scopeCurrent:Bool,running:Bool,attempted:Bool,accepted:Int)->Self {
        if accepted>0{return .accepted}
        if running && scopeCurrent{return .running}
        if attempted && scopeCurrent{return .attempted}
        if !missing{return .notNeeded}
        if !available{return .unavailable}
        if !scopeCurrent{return .freshPhotoNeeded}
        return .available
    }
}
