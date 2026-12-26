import SwiftUI

struct EnrollmentChoice:Identifiable,Equatable {
    var id:Int{productID}
    let productID:Int
    let title:String
    let article:String?
}
struct VerifiedEnrollmentResult {
    let origin:String
    let serverID:String
    let draftID:UUID
    let spoolID:Int
}
struct EnrollmentInput:Identifiable {
    let id=UUID()
    let draft:EnrollmentDraft
    var guided:Bool=false
}
struct NativeEnrollmentEditor:View {
    @ObservedObject var model:Lager
    @Environment(\.dismiss) private var dismiss
    @State private var draft:EnrollmentDraft
    @State private var physicalIntent:IntakePhysicalRoleIntent = .undecided
    @State private var choices:[EnrollmentChoice]=[]
    @State private var product:EnrollmentProduct?
    @State private var searching=false
    @State private var saving=false
    @State private var confirmed=false
    @State private var note=""
    @State private var factWizard=false
    @State private var factStart:DraftFactStep?
    @State private var newPreflight:NewProductPreflight?
    @State private var newProductConfirmed=false
    @State private var newPhysicalConfirmed=false
    @State private var createVendor=false
    @State private var preflightChecking=false
    private func dismissKeyboard(){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
    private let guided:Bool
    private let onVerified:((Int)->Void)?
    init(model:Lager,input:EnrollmentInput,onVerified:((Int)->Void)?=nil){
        self.model=model;self.onVerified=onVerified;guided=input.guided;_draft=State(initialValue:input.draft)
    }
    private var canEnroll:Bool {
        guard PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:confirmed),!saving,!model.dataMutationBusy,!model.mutationBusy,draft.origin==model.origin,confirmed,
              let product=product,model.verifiedServerID==product.serverID,colorCompatible(product),let form=draft.form,
              let net=Double(draft.labelNet.replacingOccurrences(of:",",with:".")),
              !model.onlineEnrollments.contains(where:{$0.operation.productID==product.productID}) else{return false}
        return EnrollmentOperation.make(product:product,confirmed:confirmed,labelNet:net,form:form,article:draft.code.isEmpty ? nil:draft.code,serial:draft.serial.isEmpty ? nil:draft.serial,location:draft.location.isEmpty ? nil:draft.location,manufacturerLabelSN:PrintedManufacturerLabelSN.clean(draft.printedLabelSN),carrierKind:draft.carrierKind) != nil
    }
    var body:some View {
        NavigationStack {
            Form {
                if physicalIntent != .additional {
                    Section("Welche physische Rolle?"){
                        Button("Vorhandene physische Rolle"){dismiss()}
                        Text("Vorhandene Rolle im Assistenten auswählen; keine neue HL-ID.").font(.caption)
                        Button("Weitere physische Rolle hinzufügen"){physicalIntent = .additional;confirmed=false;newPhysicalConfirmed=false}
                    }
                }else{
                if !guided || product==nil{labelSection;productChoices;manualFactsSection}
                if let product=product{
                    productSection(product)
                    manualFactsSection
                    physicalSection(product)
                    if guided{Section{Button("Anderes Produkt wählen"){self.product=nil;draft.productID=nil;confirmed=false}}}
                }
                else{newProductSection}
                draftSection
                }
            }
            .formEditingBoundary().scrollDismissesKeyboard(.interactively)
            .navigationTitle("Neue physische Rolle")
            .toolbar{
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){dismissKeyboard()}}
                ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismissKeyboard();dismiss()}.disabled(saving)}
            }
        }
        .task {
            if let id=draft.productID{await choose(id)}
            else if !draft.code.isEmpty{await lookup()}
            else{let matched=model.enrollmentDraftChoices(draft);choices=matched.isEmpty ? model.enrollmentChoices(query:draft.name):matched}
        }
        .sheet(isPresented:$factWizard,onDismiss:factsChanged){EnrollmentDraftWizard(draft:$draft,knownVendors:knownVendors,initialStep:factStart)}
        .interactiveDismissDisabled(saving)
    }
    private func existingColors(_ product:EnrollmentProduct)->[FilamentColor] {
        model.stock.first(where:{$0.filament?.id==product.productID})?.filament?.colors ?? []
    }
    private func colorCompatible(_ product:EnrollmentProduct)->Bool {
        guard let chosen=draft.color else{return true}
        let known=existingColors(product)
        guard !known.isEmpty else{return false}
        return !chosen.exactHex || chosen.matchesExact(known)
    }
    private var knownVendors:[String] {
        Array(Set(model.stock.compactMap{$0.filament?.vendor?.name})).sorted()
    }
    private var manualFactsSection:some View {
        Section("Produktdaten selbst ergänzen"){
            if let color=draft.color {
                HStack{MaterialColorSwatches(colors:FilamentColor.parse(color.hex).map{[$0]} ?? []);Text(color.name).font(.caption)}
                Text("Manuell gewählter Entwurfsfarbton. Bestehende Produkte werden nicht umgefärbt.").font(.caption)
                if let product=product,!colorCompatible(product){Text("Die gewählte Farbe ist in diesem bestehenden Produkt nicht exakt belegt oder dort fehlt eine Farbe. Entwurf speichern oder passende Variante auswählen.").font(.caption).foregroundStyle(.orange)}
            }
            Button("Farbe selbst wählen"){factStart = .color;factWizard=true}.buttonStyle(.borderless)
            if !draft.missingFacts.isEmpty{Button("Fehlende Angaben Schritt für Schritt"){factStart=nil;factWizard=true}.buttonStyle(.borderless)}
        }
    }
    private func factsChanged(){
        confirmed=false;resetNewProductReview()
        let matches=model.enrollmentDraftChoices(draft)
        if !matches.isEmpty{choices=matches;note="Passende vorhandene Hersteller-/Material-/Produktdaten; bitte genaue Variante bestätigen."}
        else if product==nil{note="Noch kein eindeutiger Treffer. Entwurf bleibt lokal gespeichert, bis das Produkt bestätigt werden kann."}
    }
    private func resetNewProductReview(){newPreflight=nil;newProductConfirmed=false;newPhysicalConfirmed=false;createVendor=false}
    private var newProductSection:some View {
        Section("Neues Produkt und neue Rolle"){
            if !draft.missingFacts.isEmpty {
                Text("Noch offen: "+draft.missingFacts.map(\.title).joined(separator:", ")).font(.caption)
                Button("Fehlende Angaben ergänzen"){factStart=nil;factWizard=true}.buttonStyle(.borderless)
            }else{
                if guided{Text("Komplettrolle · freier HC-QR")}else{
                    Picker("Kaufart",selection:$draft.form){Text("Auswählen").tag(EnrollmentForm?.none);ForEach(EnrollmentForm.allCases,id:\.self){type in Text(type.display).tag(Optional(type))}}.onChange(of:draft.form){_ in resetNewProductReview()}
                }
                TextField("Individuell bestätigte Einzelseriennummer (optional)",text:$draft.serial).onChange(of:draft.serial){_ in resetNewProductReview()}
                TextField("Lagerort (optional)",text:$draft.location).onChange(of:draft.location){_ in resetNewProductReview()}
                Button("Neues Produkt online prüfen"){
                    preflightChecking=true;resetNewProductReview();Task{newPreflight=await model.loadNewProductPreflight();preflightChecking=false}
                }.buttonStyle(.borderless).disabled(preflightChecking || draft.form==nil || saving)
                if preflightChecking{ProgressView("Katalog wird geprüft …")}
                if let preflight=newPreflight{newProductReview(preflight)}
            }
            Text("Neue Produkte nach vollständiger Bestätigung online anlegen, sofern der Server dies freigibt. Ohne Freigabe oder fehlende Angaben bleibt ein lokaler Entwurf.").font(.caption)
        }
    }
    private func newProductReview(_ preflight:NewProductPreflight)->some View {
        VStack(alignment:.leading,spacing:9){
            Text("\(draft.vendor ?? "") · \(draft.name)").font(.headline)
            Text("\(draft.material) · \(draft.labelNet) g · \(draft.diameterText ?? "") mm")
            Text("Dichte: \(draft.densityText ?? "") g/cm³")
            if let color=draft.color{HStack{MaterialColorSwatches(colors:FilamentColor.parse(color.hex).map{[$0]} ?? []);Text(color.name).font(.caption)}}
            Toggle("Produktdaten geprüft und bestätigt.",isOn:$newProductConfirmed)
            Toggle("Genau eine neue, versiegelte physische Rolle vor mir.",isOn:$newPhysicalConfirmed)
            Toggle("Hersteller anlegen, falls noch nicht vorhanden.",isOn:$createVendor)
            Button("Neues Produkt und Rolle verbindlich aufnehmen"){
                saving=true;Task{
                    await model.saveNewProduct(preflight:preflight,draft:draft,productConfirmed:newProductConfirmed,physicalConfirmed:newPhysicalConfirmed,physicalIntent:physicalIntent,createVendor:createVendor)
                    saving=false
                    if let result=model.verifiedEnrollmentResult,result.draftID==draft.draftID,result.origin==model.origin,result.serverID==model.verifiedServerID {if let onVerified=onVerified{onVerified(result.spoolID)}else{dismiss()}}
                }
            }.buttonStyle(.borderless).disabled(!canCreateProduct(preflight))
        }
    }
    private func canCreateProduct(_ preflight:NewProductPreflight)->Bool {
        guard PhysicalRoleIntakePolicy.permitsNew(intent:physicalIntent,physicalConfirmed:newPhysicalConfirmed),!saving,!model.busy,!model.dataMutationBusy,!model.mutationBusy,model.onlineNewProductEdits.isEmpty,model.verifiedServerID==preflight.serverID else{return false}
        return NewProductOperation.make(preflight:preflight,draft:draft,productConfirmed:newProductConfirmed,physicalConfirmed:newPhysicalConfirmed,createVendor:createVendor) != nil
    }
    private var draftSection:some View {
                Section("Lokaler Entwurf"){
                    Button("Entwurf lokal speichern"){
                        if model.saveEnrollmentDraft(draft){dismiss()}else{note="Entwurf konnte nicht sicher gespeichert werden."}
                    }
                    if !note.isEmpty{Text(note).font(.caption)}
                    if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                }
    }
    private var labelSection:some View {
        Section("1 · Aufdruck / Produkt suchen") {
            TextField("Artikelcode vom Etikett",text:$draft.code).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of:draft.code){_ in product=nil;draft.productID=nil;confirmed=false;resetNewProductReview()}
            Button("Exakten Artikelcode suchen"){Task{await lookup()}}.disabled(searching || draft.code.isEmpty)
            TextField("Produktname",text:$draft.name).onChange(of:draft.name){_ in resetNewProductReview()}
            TextField("Material",text:$draft.material).onChange(of:draft.material){_ in resetNewProductReview()}
            Button("Vorhandene Produkte auswählen"){
                let matched=model.enrollmentDraftChoices(draft);choices=matched.isEmpty ? model.enrollmentChoices(query:draft.name.isEmpty ? draft.material:draft.name):matched
                note=choices.isEmpty ? "Keine passenden vorhandenen Produkte. Suchbegriff kürzen oder Entwurf speichern.":"Bitte genau passendes Produkt auswählen."
            }
            if searching{ProgressView("Produkt wird geprüft …")}
        }
    }
    private var productChoices:some View {
        Section("2 · Vorhandenes Produkt auswählen"){
            if choices.isEmpty{Text("Noch kein eindeutiger Produktvorschlag. Suche oder Auswahl möglich.").font(.caption)}
            ForEach(choices){choice in
                Button{Task{await choose(choice.id)}}label:{
                    HStack{
                        VStack(alignment:.leading){Text(choice.title);Text(choiceSubtitle(choice)).font(.caption)}
                        Spacer()
                        if draft.productID==choice.id{Image(systemName:"checkmark")}
                    }
                }.disabled(searching)
            }
        }
    }
    private func choiceSubtitle(_ choice:EnrollmentChoice)->String {
        let article:String=choice.article.map{" · "+$0} ?? ""
        return "#\(choice.id)\(article)"
    }
    private func productSection(_ product:EnrollmentProduct)->some View {
        let fields=product.product
        let title:String="\(fields.vendor) · \(fields.name)"
        let properties:String="\(fields.material) · \(fields.diameter) mm · \(fields.netGrams) g"
        let ids=product.existingSpoolIDs.sorted().map{String(format:"HL-%06d",$0)}
        let existing:String=ids.isEmpty ? "keine":ids.joined(separator:", ")
        return Section("Serverdaten prüfen"){
            Text(title).font(.headline)
            Text(properties)
            MaterialColorSwatches(colors:existingColors(product))
            Text("Artikelcode: \(fields.articleNumber ?? "Kein hinterlegter Code")")
            Text("Bereits erfasste Rollen: \(existing)").font(.caption)
            if !product.eligible{Text(product.reason ?? "Dieses Produkt ist für neue Rollen nicht freigegeben.").foregroundStyle(.orange)}
        }
    }
    private func physicalSection(_ product:EnrollmentProduct)->some View {
        Section("3 · Tatsächliche neue Rolle bestätigen"){
            if guided{Text("Komplettrolle · HC-QR")}else{Picker("Kaufart",selection:$draft.form){
                Text("Auswählen").tag(EnrollmentForm?.none)
                ForEach(EnrollmentForm.allCases,id:\.self){form in Text(form.display).tag(Optional(form))}
            }.onChange(of:draft.form){_ in confirmed=false}}
            TextField("Nettogewicht auf Label (g)",text:$draft.labelNet).keyboardType(.decimalPad).onChange(of:draft.labelNet){_ in confirmed=false}
            TextField("Individuell bestätigte Einzelseriennummer (optional)",text:$draft.serial).textInputAutocapitalization(.never).autocorrectionDisabled().onChange(of:draft.serial){_ in confirmed=false}
            TextField("Lagerort (optional)",text:$draft.location).onChange(of:draft.location){_ in confirmed=false}
            Toggle("Genau eine neue, versiegelte physische Rolle/Packung vor mir. Produkt, Kaufart, vorhandene Rollen und aufgedrucktes Nettogewicht abgeglichen.",isOn:$confirmed)
            Button("Neue Rolle online aufnehmen"){
                saving=true
                Task{await model.saveEnrollment(product:product,draft:draft,confirmed:confirmed,physicalIntent:physicalIntent);saving=false
                    if let onVerified=onVerified{if let result=model.verifiedEnrollmentResult,result.draftID==draft.draftID,result.origin==model.origin,result.serverID==model.verifiedServerID{onVerified(result.spoolID)}}else{dismiss()}}
            }.disabled(!canEnroll)
            Text("Keine gebrauchte Rolle oder geschätzte Menge. Bei unklarer Antwort bleibt genau derselbe Vorgang gespeichert. Refill-Packungen anschließend mit eigenem RP-QR etikettieren; NFC gehört nur an HC-Träger.").font(.caption)
        }
    }
    private func lookup() async {
        searching=true;confirmed=false;product=nil;draft.productID=nil
        choices=await model.enrollmentMatches(code:draft.code)
        searching=false
        if choices.count==1{await choose(choices[0].id)}
        else{note=choices.isEmpty ? "Kein eindeutig bekannter Artikelcode. Vorhandenes Produkt manuell auswählen oder Entwurf speichern.":"Mehrere passende Produkte. Bitte Auswahl bestätigen."}
    }
    private func choose(_ id:Int) async {
        draft.productID=id;confirmed=false;product=nil;searching=true
        product=await model.loadEnrollmentProduct(id)
        searching=false
        if let product=product {
            draft.serverID=product.serverID
            if guided{draft.form = .spool}else if draft.form==nil{draft.form=product.product.packageForm}
            note="Bitte tatsächlichen Aufdruck und bestehende Rollen vergleichen."
        }else{note="Produkt noch nicht frisch online bestätigt. Als Entwurf speichern oder nach Wiederverbindung erneut prüfen."}
    }
}
