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
    @State private var choices:[EnrollmentChoice]=[]
    @State private var product:EnrollmentProduct?
    @State private var searching=false
    @State private var saving=false
    @State private var confirmed=false
    @State private var note=""
    private let guided:Bool
    init(model:Lager,input:EnrollmentInput){
        self.model=model;guided=input.guided;_draft=State(initialValue:input.draft)
    }
    private var canEnroll:Bool {
        guard !saving,!model.dataMutationBusy,!model.mutationBusy,draft.origin==model.origin,confirmed,
              let product=product,model.verifiedServerID==product.serverID,let form=draft.form,
              let net=Double(draft.labelNet.replacingOccurrences(of:",",with:".")),
              !model.onlineEnrollments.contains(where:{$0.operation.productID==product.productID}) else{return false}
        return EnrollmentOperation.make(product:product,confirmed:confirmed,labelNet:net,form:form,article:draft.code.isEmpty ? nil:draft.code,serial:draft.serial.isEmpty ? nil:draft.serial,location:draft.location.isEmpty ? nil:draft.location) != nil
    }
    var body:some View {
        NavigationStack {
            Form {
                if !guided || product==nil{labelSection;productChoices}
                if let product=product{
                    productSection(product)
                    physicalSection(product)
                    if guided{Section{Button("Anderes Produkt wählen"){self.product=nil;draft.productID=nil;confirmed=false}}}
                }
                else{Text("Neue oder unklare Produkte werden nicht automatisch angelegt. Du kannst einen lokalen Entwurf speichern und später ein tatsächlich passendes vorhandenes Produkt auswählen.").font(.caption)}
                draftSection
            }
            .navigationTitle("Neue physische Rolle")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }
        .task {
            if let id=draft.productID{await choose(id)}
            else if !draft.code.isEmpty{await lookup()}
            else{choices=model.enrollmentChoices(query:draft.name)}
        }
        .interactiveDismissDisabled(saving)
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
                .onChange(of:draft.code){_ in product=nil;draft.productID=nil;confirmed=false}
            Button("Exakten Artikelcode suchen"){Task{await lookup()}}.disabled(searching || draft.code.isEmpty)
            TextField("Produktname / Farbe",text:$draft.name)
            TextField("Material",text:$draft.material)
            Button("Vorhandene Produkte auswählen"){
                choices=model.enrollmentChoices(query:draft.name.isEmpty ? draft.material:draft.name)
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
            TextField("Hersteller-Seriennummer (optional)",text:$draft.serial).textInputAutocapitalization(.never).autocorrectionDisabled().onChange(of:draft.serial){_ in confirmed=false}
            TextField("Lagerort (optional)",text:$draft.location).onChange(of:draft.location){_ in confirmed=false}
            Toggle("Genau eine neue, versiegelte physische Rolle/Packung vor mir. Produkt, Kaufart, vorhandene Rollen und aufgedrucktes Nettogewicht abgeglichen.",isOn:$confirmed)
            Button("Neue Rolle online aufnehmen"){
                saving=true
                Task{await model.saveEnrollment(product:product,draft:draft,confirmed:confirmed);saving=false;dismiss()}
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
