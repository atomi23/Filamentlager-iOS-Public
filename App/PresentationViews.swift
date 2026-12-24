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
    private var bandColors:[Color] {
        if hues.isEmpty{return [Color.secondary.opacity(0.20),Color.secondary.opacity(0.36)]}
        return hues.count==1 ? [hues[0],hues[0]]:hues
    }
    private var rearFlange:some View {
        Ellipse().fill(Color(uiColor:.secondarySystemBackground))
            .overlay(Ellipse().strokeBorder(Color.primary.opacity(0.55),lineWidth:1))
            .overlay(Ellipse().strokeBorder(Color.secondary.opacity(0.25),lineWidth:2).padding(2))
            .frame(width:24,height:32).offset(x:7,y:-2)
    }
    private var woundBand:some View {
        ZStack {
            RoundedRectangle(cornerRadius:7).fill(LinearGradient(colors:bandColors,startPoint:.top,endPoint:.bottom))
            RoundedRectangle(cornerRadius:7).fill(LinearGradient(colors:[.white.opacity(0.23),.clear,.black.opacity(0.22)],startPoint:.topLeading,endPoint:.bottomTrailing))
            VStack(spacing:3){ForEach(0..<6){_ in Rectangle().fill(Color.primary.opacity(0.10)).frame(height:0.6)}}.padding(3).mask(RoundedRectangle(cornerRadius:7))
            RoundedRectangle(cornerRadius:7).strokeBorder(Color.primary.opacity(0.40),lineWidth:0.8)
        }.frame(width:25,height:27).offset(x:3,y:0)
    }
    @ViewBuilder private var flangeColor:some View {
        if hues.isEmpty{Circle().strokeBorder(Color.secondary.opacity(0.50),style:StrokeStyle(lineWidth:6,dash:[2,2]))}
        else{Circle().strokeBorder(AngularGradient(colors:hues+Array(hues.prefix(1)),center:.center),lineWidth:6)}
    }
    private var frontFlange:some View {
        ZStack {
            Circle().fill(Color(uiColor:.secondarySystemBackground))
            flangeColor
            Circle().strokeBorder(Color.primary.opacity(0.64),lineWidth:1)
            Circle().strokeBorder(Color.white.opacity(0.27),lineWidth:0.8).padding(1.8)
            if hues.isEmpty {Image(systemName:"questionmark").font(.system(size:12,weight:.bold)).foregroundStyle(.secondary)}
            else {
                ForEach(0..<style,id:\.self){index in
                    Capsule().fill(Color.primary.opacity(0.54)).frame(width:style==3 ? 4.5:2.8,height:11).offset(y:-6).rotationEffect(.degrees(Double(index)*360/Double(style)))
                }
                Circle().fill(Color.primary.opacity(0.76)).frame(width:10,height:10)
                Circle().fill(Color(uiColor:.systemBackground)).frame(width:4.5,height:4.5)
            }
        }.frame(width:33,height:33).scaleEffect(x:0.73,y:1).offset(x:-6,y:2)
    }
    var body:some View {
        ZStack {
            Ellipse().fill(Color.black.opacity(0.13)).frame(width:28,height:5).blur(radius:1).offset(x:1,y:15)
            ZStack{rearFlange;woundBand;frontFlange}.rotationEffect(.degrees(-11))
        }.frame(width:38,height:38).accessibilityElement(children:.ignore).accessibilityLabel(colors.isEmpty ? "Spule, Farbe unbekannt":"Spule, Filamentfarbe "+colors.map{$0.hex}.joined(separator:", "))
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
        VStack(alignment:.leading,spacing:4){
            HStack{Label(fresh ? "Verbunden":"Noch nicht bestätigt",systemImage:fresh ? "checkmark.circle.fill":"wifi.slash").font(.caption.bold()).foregroundStyle(fresh ? Color.green:Color.orange);Spacer();Text(name).font(.caption).lineLimit(1)}
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.firstTextBaseline,spacing:6){countLabel;Spacer();reviewLabel}
                VStack(alignment:.leading,spacing:3){countLabel;reviewLabel}
            }
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Color.accentColor.opacity(0.10),in:RoundedRectangle(cornerRadius:14)).accessibilityElement(children:.combine)
    }
    private var countLabel:some View {HStack(alignment:.firstTextBaseline,spacing:5){Text(count.map{String($0)} ?? "–").font(.system(.title2,design:.rounded).bold());Text("Rollen im Bestand").font(.caption)}}
    @ViewBuilder private var reviewLabel:some View {if let needs=needsReview{Label("\(needs) zu prüfen",systemImage:"checklist").font(.caption)}}
}

#if DEBUG
struct SpoolGlyph_Previews:PreviewProvider {
    static var previews:some View {
        Group {
            HStack(spacing:14){SpoolGlyph(colors:FilamentColor.read(single:"E64B35",multi:nil),vendor:"Bambu Lab");SpoolGlyph(colors:FilamentColor.read(single:nil,multi:"FFFFFF,333333"),vendor:"SUNLU");SpoolGlyph(colors:[],vendor:nil)}.padding().previewLayout(.sizeThatFits).preferredColorScheme(.light)
            HStack(spacing:14){SpoolGlyph(colors:FilamentColor.read(single:"FFFFFF",multi:nil),vendor:"Eono");SpoolGlyph(colors:FilamentColor.read(single:"111111",multi:nil),vendor:nil);SpoolGlyph(colors:[],vendor:nil)}.padding().previewLayout(.sizeThatFits).preferredColorScheme(.dark)
        }
    }
}
#endif
