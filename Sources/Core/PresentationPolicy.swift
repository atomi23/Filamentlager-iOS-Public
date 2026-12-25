import Foundation

/// Pure arithmetic used by the measured SwiftUI home layout. Every row occupies its tallest child.
public struct DashboardCellFrame: Equatable {
    public let x:Double
    public let y:Double
    public let width:Double
    public let height:Double
}
public struct DashboardLayoutMetrics {
    public let width:Double
    public let columns:Int
    public let columnWidth:Double
    public let rowHeights:[Double]
    public let height:Double
    private let count:Int
    private let spacing:Double

    public static func columnCount(width:Double,singleColumn:Bool)->Int {
        return singleColumn || width < 280 ? 1:2
    }
    public static func columnWidth(width:Double,singleColumn:Bool,spacing:Double)->Double {
        let safeWidth=width.isFinite ? max(0,width):0
        let gap=spacing.isFinite ? max(0,spacing):0
        let count=columnCount(width:safeWidth,singleColumn:singleColumn)
        return max(0,(safeWidth-Double(count-1)*gap)/Double(count))
    }
    public init(width:Double,singleColumn:Bool,spacing:Double,measuredHeights:[Double]) {
        let safeWidth=width.isFinite ? max(0,width):0
        let gap=spacing.isFinite ? max(0,spacing):0
        let number=Self.columnCount(width:safeWidth,singleColumn:singleColumn)
        var rows:[Double]=[]
        for (index,value) in measuredHeights.enumerated() {
            let h=value.isFinite ? max(0,value):0
            if index%number==0 {rows.append(h)}
            else {rows[rows.count-1]=max(rows[rows.count-1],h)}
        }
        self.width=safeWidth
        self.columns=number
        self.columnWidth=Self.columnWidth(width:safeWidth,singleColumn:singleColumn,spacing:gap)
        self.rowHeights=rows
        self.height=rows.reduce(0,+)+Double(max(0,rows.count-1))*gap
        self.count=measuredHeights.count
        self.spacing=gap
    }
    public func frame(at index:Int)->DashboardCellFrame? {
        guard index>=0,index<count else{return nil}
        let row=index/columns
        return DashboardCellFrame(x:Double(index%columns)*(columnWidth+spacing),
                                  y:rowHeights.prefix(row).reduce(0,+)+Double(row)*spacing,
                                  width:columnWidth,height:rowHeights[row])
    }
}

/// These are user-selectable visual presets, NOT evidence of a manufacturer's real spool material or color.
public enum SpoolBodyPreset:String,CaseIterable,Hashable {
    case automatic, white, black, blue, gray, clear
    public var label:String {
        switch self {
        case .automatic:return "Neutral (nicht hinterlegt)"
        case .white:return "Weiß / hell"
        case .black:return "Schwarz / dunkel"
        case .blue:return "Blau"
        case .gray:return "Grau"
        case .clear:return "Transparent / natur"
        }
    }
}
public enum SpoolBodyAppearance {
    public static let realisticMode="realistic"
    public static let filamentTintedMode="filament"
    public static func isFilamentTinted(_ mode:String)->Bool {mode==filamentTintedMode}
    public static func vendorKey(_ vendor:String?)->String? {
        guard let vendor=vendor else{return nil}
        let clean=vendor.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").lowercased()
        return clean.isEmpty ? nil:clean
    }
    private static func overrides(_ encoded:String)->[String:String] {
        guard let bytes=encoded.data(using:.utf8),let decoded=try? JSONDecoder().decode([String:String].self,from:bytes) else{return [:]}
        return decoded
    }
    public static func preset(for vendor:String?,encoded:String)->SpoolBodyPreset {
        guard let key=vendorKey(vendor),let raw=overrides(encoded)[key],let preset=SpoolBodyPreset(rawValue:raw) else{return .automatic}
        return preset
    }
    public static func updating(_ preset:SpoolBodyPreset,for vendor:String?,encoded:String)->String {
        guard let key=vendorKey(vendor) else{return encoded}
        var values=overrides(encoded)
        if preset == .automatic {values.removeValue(forKey:key)}else{values[key]=preset.rawValue}
        let writer=JSONEncoder();writer.outputFormatting=[.sortedKeys]
        guard let bytes=try? writer.encode(values),let result=String(data:bytes,encoding:.utf8) else{return encoded}
        return result
    }
    /// A known vendor may have several different physical spool models; overrides are visual preferences only.
    public static func vendorChoices(_ names:[String])->[String] {
        var firstByKey:[String:String]=[:]
        for name in names {
            guard let key=vendorKey(name),firstByKey[key]==nil else{continue}
            firstByKey[key]=name.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        }
        return firstByKey.keys.sorted().compactMap{firstByKey[$0]}
    }
}

public enum InventoryPresentation {
    public static func sorted(_ rows:[Spool],choice:String)->[Spool] {
        func key(_ spool:Spool)->String {
            switch choice {
            case "material":return spool.filament?.material ?? ""
            case "manufacturer":return spool.filament?.vendor?.name ?? ""
            default:return spool.filament?.name ?? spool.title
            }
        }
        return rows.sorted { a,b in
            if choice=="remaining" {
                let x=a.remainingWeight ?? -1,y=b.remainingWeight ?? -1
                return x==y ? a.id<b.id : x>y
            }
            let order=key(a).localizedStandardCompare(key(b))
            return order == .orderedSame ? a.id<b.id : order == .orderedAscending
        }
    }
    public static func group(_ spool:Spool,choice:String)->String {
        let value=choice=="material" ? spool.filament?.material : spool.filament?.vendor?.name
        let trimmed=value?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unbekannt" : trimmed
    }
}
