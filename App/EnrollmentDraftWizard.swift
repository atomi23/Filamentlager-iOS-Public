import SwiftUI
import UIKit

struct EnrollmentDraftWizard:View {
    @Binding var draft:EnrollmentDraft
    @Environment(\.dismiss) private var dismiss
    let knownVendors:[String]
    let initialStep:DraftFactStep?
    @State private var step:DraftFactStep?
    @State private var skipped:Set<DraftFactStep>=[]
    @State private var customName=""
    @State private var customHex=""
    @State private var pickerValue=Color.gray
    @State private var exactManufacturerHex=false
    @State private var note=""
    @State private var started=false
    @State private var colorOnly=false
    @State private var originalColor:EnrollmentDraftColor?
    private func dismissKeyboard(){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
    init(draft:Binding<EnrollmentDraft>,knownVendors:[String],initialStep:DraftFactStep?=nil){
        _draft=draft;self.knownVendors=knownVendors;self.initialStep=initialStep
    }
    var body:some View {
        NavigationStack {
            Form {
                if let step=step {
                    Section(step.title){field(step)}
                    Section {
                        Button(colorOnly ? "Farbe übernehmen":"Weiter"){advance(step)}.disabled(draft.missingFacts.contains(step))
                        Button(colorOnly ? "Abbrechen":"Fehlt – später ergänzen"){if colorOnly{draft.color=originalColor;dismiss()}else{skipped.insert(step);advance(step)}}
                    }
                }else{reviewSection}
                if !note.isEmpty{Text(note).font(.caption).foregroundStyle(.orange)}
            }.formEditingBoundary().scrollDismissesKeyboard(.interactively)
                .navigationTitle(colorOnly ? "Farbe auswählen":"Fehlende Produktdaten")
                .toolbar{
                    ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){dismissKeyboard()}}
                    ToolbarItem(placement:.cancellationAction){Button("Zum Entwurf zurück"){dismissKeyboard();dismiss()}}
                }
        }.onAppear {
            guard !started else{return};started=true;originalColor=draft.color;colorOnly=initialStep == .color;step=initialStep ?? draft.missingFacts.first
            if let color=draft.color{customName=color.name;customHex=color.hex;exactManufacturerHex=color.exactHex;pickerValue=swatch(color.hex)}
        }
    }
    @ViewBuilder private func field(_ step:DraftFactStep)->some View {
        switch step {
        case .vendor:
            TextField("Hersteller / Marke",text:Binding(get:{draft.vendor ?? ""},set:{draft.vendor=$0}))
            if !knownVendors.isEmpty {Menu("Vorhandenen Hersteller auswählen"){ForEach(knownVendors,id:\.self){name in Button(name){draft.vendor=name}}}}
        case .material:
            TextField("Material",text:$draft.material)
            Menu("Material auswählen"){ForEach(["PLA","PLA+","PETG","ABS","ASA","TPU","HIPS","PA","PC","PVA","PP"],id:\.self){name in Button(name){draft.material=name}}}
        case .name:TextField("Produktname laut Etikett",text:$draft.name)
        case .color:colorFields
        case .weight:TextField("Nettogewicht in g",text:$draft.labelNet).keyboardType(.decimalPad)
        case .diameter:TextField("Durchmesser in mm",text:Binding(get:{draft.diameterText ?? ""},set:{draft.diameterText=$0})).keyboardType(.decimalPad)
        case .density:
            TextField("Dichte in g/cm³",text:Binding(get:{draft.densityText ?? ""},set:{draft.densityText=$0})).keyboardType(.decimalPad)
            Text("Nur einen belegten Herstellerwert eintragen. Keine pauschale Dichte raten.").font(.caption)
        }
    }
    private var colorFields:some View {
        VStack(alignment:.leading,spacing:10){
            Text("Farbe selbst wählen · Standardfelder sind ungefähre Farbtöne, keine Herstellerfarbcodes.").font(.caption)
            standardSwatches
            chosenColorView
            customColorFields
        }
    }
    private var standardSwatches:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:74))],spacing:9){
            ForEach(EnrollmentDraftColor.swatches){color in standardSwatch(color)}
        }
    }
    private func standardSwatch(_ color:EnrollmentDraftColor)->some View {
        let selected=draft.color==color
        return Button {
            draft.color=color;customName=color.name;customHex=color.hex;exactManufacturerHex=false;pickerValue=swatch(color.hex);note=""
        }label:{
            VStack(spacing:4){
                RoundedRectangle(cornerRadius:5).fill(swatch(color.hex)).frame(height:30)
                    .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(selected ? Color.accentColor:Color.secondary,lineWidth:selected ? 3:1))
                Text(color.name).font(.caption)
            }
        }.buttonStyle(.borderless)
    }
    @ViewBuilder private var chosenColorView:some View {
        if let color=draft.color {
            HStack{RoundedRectangle(cornerRadius:4).fill(swatch(color.hex)).frame(width:28,height:22);Text("Gewählt: \(color.name) · #\(color.hex)").font(.caption)}
        }
    }
    private var customColorFields:some View {
        VStack(alignment:.leading,spacing:8){
            TextField("Eigener Farbname",text:$customName)
            ColorPicker("Eigenen Farbton auswählen",selection:$pickerValue,supportsOpacity:false)
            Button("Gewählten Farbton übernehmen"){
                if let hex=hexFromColor(pickerValue){customHex=hex;exactManufacturerHex=false;applyCustom()}
            }.buttonStyle(.borderless)
            TextField("HEX-Farbwert, z. B. D32F2F",text:$customHex).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Toggle("Exakter, belegter Hersteller-Farbcode",isOn:$exactManufacturerHex)
            Button("HEX-Wert übernehmen"){applyCustom()}.buttonStyle(.borderless)
            if draft.color != nil{Button("Farbe erneut offen lassen",role:.destructive){draft.color=nil}.buttonStyle(.borderless)}
        }
    }
    private var reviewSection:some View {
        Section("Entwurf prüfen"){
            Text("Hersteller: \(draft.vendor ?? "offen")")
            Text("Material / Name: \(draft.material) · \(draft.name)")
            Text("Farbe: \(draft.color?.name ?? "offen")")
            Text("Nettogewicht: \(draft.labelNet.isEmpty ? "offen":draft.labelNet+" g")")
            Text("Durchmesser: \(draft.diameterText ?? "offen") mm · Dichte: \(draft.densityText ?? "offen") g/cm³")
            if !draft.missingFacts.isEmpty{Text("Noch offen: "+draft.missingFacts.map(\.title).joined(separator:", ")).font(.caption)}
            Button("Zum Entwurf und passende Produkte suchen"){dismiss()}
        }
    }
    private func advance(_ current:DraftFactStep){
        if colorOnly{dismiss();return}
        let open=draft.missingFacts.filter{!skipped.contains($0)}
        step=open.first
    }
    private func swatch(_ hex:String)->Color {
        guard let c=FilamentColor.parse(hex) else{return .gray}
        return Color(red:Double(c.red)/255,green:Double(c.green)/255,blue:Double(c.blue)/255)
    }
    private func hexFromColor(_ color:Color)->String? {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a),a>=0.99 else{return nil}
        func channel(_ v:CGFloat)->Int {Int((max(0,min(1,v))*255).rounded())}
        return String(format:"%02X%02X%02X",channel(r),channel(g),channel(b))
    }
    private func applyCustom(){
        let name=customName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Eigener Farbton":customName
        guard let color=EnrollmentDraftColor.custom(name:name,hex:customHex,exact:exactManufacturerHex) else{note="Bitte gültigen RGB-HEX-Wert mit 6 Ziffern eingeben.";return}
        draft.color=color;note="";pickerValue=swatch(color.hex)
    }
}
