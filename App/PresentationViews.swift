import SwiftUI

/// Original vector abstractions, not a promise of exact spool hardware for any SKU.
struct SpoolGlyph:View {
    let colors:[FilamentColor]
    let vendor:String?
    @AppStorage("filamentlager.spoolShape") private var shapePreference="automatic"
    private var style:Int {
        if let n=Int(shapePreference),[3,4,5,6].contains(n){return n}
        let v=vendor?.lowercased() ?? ""
        if v.contains("bambu"){return 3}
        if v.contains("sunlu"){return 5}
        if v.contains("eono"){return 6}
        return 4
    }
    private var hues:[Color]{colors.map{Color(.sRGB,red:Double($0.red)/255,green:Double($0.green)/255,blue:Double($0.blue)/255,opacity:1)}}
    var body:some View {
        ZStack {
            Circle().fill(Color.secondary.opacity(0.13))
            if hues.isEmpty{Circle().stroke(Color.secondary,style:StrokeStyle(lineWidth:6,dash:[3,3]));Image(systemName:"questionmark").font(.caption.bold()).foregroundStyle(.secondary)}
            else {
                Circle().strokeBorder(AngularGradient(colors:hues+Array(hues.prefix(1)),center:.center),lineWidth:10)
                Circle().strokeBorder(Color.primary.opacity(0.55),lineWidth:1)
                ForEach(0..<style,id:\.self){index in
                    Capsule().fill(Color.secondary.opacity(0.8)).frame(width:style==3 ? 5:3,height:14).offset(y:-8).rotationEffect(.degrees(Double(index)*360/Double(style)))
                }
                Circle().fill(Color.primary.opacity(0.72)).frame(width:11,height:11)
                Circle().fill(Color(uiColor:.systemBackground)).frame(width:5,height:5)
            }
        }.frame(width:38,height:38).accessibilityLabel(colors.isEmpty ? "Spule, Farbe unbekannt":"Spule, Filamentfarbe "+colors.map{$0.hex}.joined(separator:", "))
    }
}

/// Simplified visual printer categories, original vector icons, no manufacturer logos.
struct PrinterGlyph:View {
    let bambu:Bool
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:7).fill(Color.secondary.opacity(0.12)).frame(width:64,height:50).offset(y:6)
            RoundedRectangle(cornerRadius:7).strokeBorder(Color.primary.opacity(0.7),lineWidth:1.6).frame(width:64,height:50).offset(y:6)
            if bambu {
                RoundedRectangle(cornerRadius:5).fill(Color.accentColor.opacity(0.2)).frame(width:58,height:18).offset(y:-29)
                HStack(spacing:4){ForEach(0..<4){_ in Circle().strokeBorder(Color.accentColor,lineWidth:2).frame(width:9,height:9)}}.offset(y:-29)
                RoundedRectangle(cornerRadius:2).strokeBorder(Color.secondary,lineWidth:1.5).frame(width:45,height:33).offset(y:9)
                Rectangle().fill(Color.secondary).frame(width:32,height:2).offset(y:18)
            }else{
                HStack(spacing:5){ForEach(0..<4){_ in VStack(spacing:1){RoundedRectangle(cornerRadius:2).fill(Color.accentColor).frame(width:9,height:12);Rectangle().fill(Color.primary).frame(width:3,height:4)}}}.offset(y:-4)
                Rectangle().fill(Color.secondary).frame(width:45,height:2).offset(y:18)
            }
        }.frame(width:80,height:80).accessibilityLabel(bambu ? "Bambu mit AMS, schematisch":"WonderMaker mit vier Köpfen, schematisch")
    }
}

struct DashboardStatus:View {
    let name:String
    let fresh:Bool
    let count:Int?
    let needsReview:Int?
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack{Label(fresh ? "Verbunden":"Offline / nicht bestätigt",systemImage:fresh ? "checkmark.circle.fill":"wifi.slash").font(.caption.bold()).foregroundStyle(fresh ? Color.green:Color.orange);Spacer();Text(name).font(.caption).lineLimit(1)}
            HStack(alignment:.firstTextBaseline,spacing:6){Text(count.map{String($0)} ?? "–").font(.system(.largeTitle,design:.rounded).bold());Text("Rollen im Bestand").font(.subheadline)}
            if let needs=needsReview{Label("\(needs) zu prüfen",systemImage:"checklist").font(.caption)}
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(Color.accentColor.opacity(0.10),in:RoundedRectangle(cornerRadius:18)).accessibilityElement(children:.combine)
    }
}
