import SwiftUI
import Combine

@MainActor struct NativeInventoryReview:View {
    @ObservedObject var model:Lager
    let origin:String
    var initialSpoolID:Int?=nil
    var expectedServerID:String?=nil
    var expectedRowIdentity:String?=nil
    var onConfirmedExisting:((Int)->Void)?=nil
    @StateObject private var nfc=NFCController()
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID:Int?
    @State private var camera=false
    @State private var cameraValue:String?
    @State private var awaiting=false
    @State private var list=false
    @State private var query=""
    @State private var notice=""
    @State private var sending=false
    @State private var reviewedLabelInput:AssignmentInput?
    private var selected:InventoryReviewRow? {model.reviewState?.rows.first(where:{$0.id==selectedID})}
    private var boundRoleMatches:Bool{guard let id=initialSpoolID else{return true};return expectedServerID != nil && model.verifiedServerID==expectedServerID && expectedRowIdentity != nil && model.reviewState?.rows.contains(where:{$0.id==id && $0.rowIdentity==expectedRowIdentity && !$0.archived})==true}
    private var active:Bool{model.reviewFresh && model.reviewState?.scopeActive==true}
    private var matchingReviewJobs:[PendingReview] {
        model.onlineReviewEdits.filter{initialSpoolID == nil || ($0.operation.spoolID == initialSpoolID && $0.operation.serverID == expectedServerID && $0.operation.rowIdentity == expectedRowIdentity)}
    }
    private var needs:[Spool]{model.stock.filter{model.reviewNeedsIDs.contains($0.id) && (query.isEmpty || $0.hl.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query))}}
    var body:some View {
        NavigationStack {
            ScrollView{VStack(alignment:.leading,spacing:16){
                if origin != model.origin{Text("Server gewechselt. Bitte neu öffnen.")}
                else if !boundRoleMatches{Text("Vorausgewählte Rollenidentität nicht frisch bestätigt. Nichts geändert.");Button("Zur Rollenauswahl"){dismiss()}.buttonStyle(.bordered)}
                else if !matchingReviewJobs.isEmpty{recovery}
                else if initialSpoolID != nil && !model.onlineReviewEdits.isEmpty {
                    Text("Ein anderer Prüfvorgang ist offen. Diese Rolle bleibt unverändert.").font(.title3.bold())
                    Text("Öffne den Vorgangsbereich, um den ursprünglichen Vorgang zu prüfen.").font(.caption)
                    Button("Schließen"){dismiss()}.buttonStyle(.borderedProminent)
                }
                else if let row=selected{confirmation(row)}
                else if initialSpoolID != nil{Text("Dieselbe vorausgewählte Rolle wird geprüft. Zur Auswahl einer anderen Rolle zurückgehen.");Button("Zur Rollenauswahl"){dismiss()}.buttonStyle(.bordered)}
                else if list{listPage}
                else{start}
                if sending || model.busy{ProgressView()}
                if !notice.isEmpty{Text(notice).font(.caption)}
                if !model.reviewStatus.isEmpty{Text(model.reviewStatus).font(.caption)}
                if !model.reviewFresh{Button("Serverstand aktualisieren"){Task{await model.userRefresh()}}.buttonStyle(.bordered).disabled(model.busy || sending)}
                Spacer(minLength:0)
            }.padding(20)}.formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Bestand prüfen").navigationBarTitleDisplayMode(.inline).toolbar{
                ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}}
                ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil);dismiss()}.disabled(sending)}
            }
        }.sheet(isPresented:$camera,onDismiss:{if let v=cameraValue{cameraValue=nil;scan(v)}}){CodeScanner{value in cameraValue=value;camera=false}}
        .sheet(item:$reviewedLabelInput,onDismiss:{Task{await model.userRefresh()}}){input in NativeAssignmentWizard(model:model,nfc:nfc,input:input)}
        .onReceive(nfc.$result.compactMap{$0}){raw in guard awaiting else{return};awaiting=false;scan(raw)}
        .task{await model.userRefresh();if boundRoleMatches,let id=initialSpoolID,model.reviewState?.rows.contains(where:{$0.id==id && !$0.archived})==true{selectedID=id}}.onDisappear{nfc.cancel()}.interactiveDismissDisabled(sending)
    }
    private var start:some View {VStack(alignment:.leading,spacing:12){
        Text("Vorhandene Rollen bestätigen").font(.largeTitle.bold())
        if let state=model.reviewState,state.scopeActive {Text("\(state.confirmedIDs.count) bestätigt · \(state.needsReviewIDs.count) zu prüfen")}
        else{Text(model.reviewState==nil ? "Prüfstatus nicht verfügbar.":"Kein aktiver Prüfbereich.")}
        Text("Nur bestehende physische Rollen bestätigen. Kein neuer Artikel, kein doppelter Bestand.")
        big("QR lesen"){awaiting=false;nfc.cancel();cameraValue=nil;camera=true}.disabled(!active)
        big("NFC lesen"){nfc.cancel();awaiting=true;nfc.read()}.disabled(!active || !NFCController.available)
        Text(nfc.status).font(.caption)
        Button("Vorhandene Rolle auswählen"){list=true}.buttonStyle(.bordered).disabled(!active)
    }}
    private var listPage:some View {VStack(alignment:.leading,spacing:10){
        Text("Welche vorhandene Rolle?").font(.title2.bold());TextField("HL-ID, Material oder Farbe",text:$query).textFieldStyle(.roundedBorder)
        ScrollView{VStack(alignment:.leading){ForEach(needs){s in Button{selectedID=s.id;list=false}label:{HStack{VStack(alignment:.leading){Text(s.hl).font(.headline);Text(s.title).font(.caption);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))};Spacer();Image(systemName:"chevron.right")}}.buttonStyle(.bordered)}}}.frame(maxHeight:320)
        Button("Zurück"){list=false}.buttonStyle(.bordered)
    }}
    private func confirmation(_ row:InventoryReviewRow)->some View {VStack(alignment:.leading,spacing:12){
        if let s=model.stock.first(where:{$0.id==row.id}){Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s));Text(RollInfoPolicy.weightDescription(s)).font(.caption)}
        if row.reviewStatus=="CONFIRMED"{
            Label("Bestehende Rolle bestätigt",systemImage:"checkmark.circle.fill").font(.title2.bold()).foregroundStyle(.green)
            if let onConfirmedExisting{big("Mit dieser vorhandenen Rolle weiter"){continueConfirmedExisting(row,onComplete:onConfirmedExisting)}}
            else {
                if let pin=reviewLabelPin(row),model.reviewLabelAllowed(pin){
                    big("QR-Etikett jetzt zuordnen (optional)"){openReviewedLabel(pin)}.disabled(sending || model.busy || reviewedLabelInput != nil)
                    Text("Dieselbe vorhandene Rolle; Folie oder direkt auf der Rolle. NFC nur wenn passend und gewünscht.").font(.caption)
                }else if !row.rfidProtected && !row.carrierActive && row.localSlot==nil && !(model.carriers?.carriers.contains(where:{$0.currentFillID==row.id}) ?? false){
                    Text("QR-Zuordnung erst bei exakt bestätigter freier Rolle und aktuellem Etikettenstatus möglich.").font(.caption).foregroundStyle(.secondary)
                }
                big("Nächste Rolle prüfen"){selectedID=nil;notice=""}
            }
        }
        else {Text("Ist genau diese vorhandene Rolle tatsächlich da?").font(.largeTitle.bold());Text("Die vorhandene HL-ID, Gewicht und Druckerzuordnung bleiben gleich.")
            big("Ja, diese vorhandene Rolle bestätigen"){guard !sending,boundRoleMatches,initialSpoolID==nil || initialSpoolID==row.id else{return};sending=true;Task{guard boundRoleMatches else{sending=false;return};await model.confirmReview(row,confirmed:true);sending=false}}.disabled(!model.reviewFresh || row.reviewStatus != "NEEDS_REVIEW" || sending)
            Button("Andere Rolle wählen"){if initialSpoolID != nil{dismiss()}else{selectedID=nil}}.buttonStyle(.bordered)
        }
    }}
    private func reviewLabelPin(_ row:InventoryReviewRow)->ReviewedLabelPin? {
        guard initialSpoolID==nil,origin==model.origin,model.reviewFresh,let state=model.reviewState,let mobile=model.mobileRow(row.id),state.serverID==model.verifiedServerID else{return nil}
        return ReviewedLabelPin.make(origin:origin,state:state,row:row,mobileRowIdentity:mobile.rowIdentity)
    }
    private func openReviewedLabel(_ pin:ReviewedLabelPin){
        guard !sending,reviewedLabelInput==nil,selectedID==pin.spoolID,model.reviewLabelAllowed(pin) else{notice="Rolle oder Etikettenstatus nicht mehr exakt bestätigt. Nichts geändert.";return}
        awaiting=false;nfc.cancel()
        reviewedLabelInput=AssignmentInput(origin:pin.origin,intent:.placement,preferredSpoolID:pin.spoolID,reviewedLabelPin:pin)
    }
    private func continueConfirmedExisting(_ row:InventoryReviewRow,onComplete:@escaping(Int)->Void){
        guard boundRoleMatches,!sending,!model.busy,origin==model.origin,initialSpoolID==nil || initialSpoolID==row.id,let sid=model.verifiedServerID,row.markerValid,!row.archived else{notice="Serverstand noch nicht sicher. Bitte dieselbe Rolle prüfen.";return}
        sending=true;notice=""
        Task{
            if !model.reviewFresh{await model.userRefresh()};sending=false
            guard origin==model.origin,model.verifiedServerID==sid,model.reviewFresh,
                  model.reviewState?.rows.contains(where:{$0.id==row.id && $0.rowIdentity==row.rowIdentity && !$0.archived && $0.markerValid && $0.reviewStatus=="CONFIRMED"})==true else{
                notice="Bestätigte Rolle nicht exakt zurückgelesen. Bitte denselben Serverstand prüfen.";return
            }
            onComplete(row.id)
        }
    }
    private var recovery:some View {VStack(alignment:.leading,spacing:12){
        Text("Offener Prüfvorgang").font(.title2.bold())
        ForEach(matchingReviewJobs){job in Text(job.message ?? "Antwort nicht eindeutig").font(.caption)
            if job.status == .uncertain{big("Denselben Vorgang online prüfen"){guard !sending else{return};sending=true;Task{if !model.reviewFresh{await model.userRefresh()};await model.retryReview(job);sending=false}}.disabled(sending)}
            else{Button("Abgelehnten Vorgang abschließen"){model.discardReview(job);selectedID=nil;Task{await model.userRefresh()}}.buttonStyle(.bordered).disabled(sending)}
        }
    }}
    private func big(_ s:String,action:@escaping()->Void)->some View{Button(action:action){Text(s).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func scan(_ raw:String){
        guard origin==model.origin,let ep=model.endpoint,model.reviewFresh else{return}
        let result=RollInfoPolicy.resolve(raw,endpoint:ep,stock:model.stock,carriers:model.carriers)
        let id:Int?
        switch result{case .spool(let sid),.carrier(_,let sid,_),.pack(_,let sid,false):id=sid;default:id=nil}
        guard let id=id,initialSpoolID==nil || initialSpoolID==id,model.reviewState?.rows.contains(where:{$0.id==id && !$0.archived})==true else{notice="Keine eindeutige vorhandene Rolle. Kein neuer Bestand angelegt.";return}
        selectedID=id;notice=""
    }
}
