import SwiftUI
import Network
import Combine

struct MobileEditorInput:Identifiable {
    let id=UUID()
    let origin:String
    let spool:Spool
    let row:MobileRow?
    let baselineAt:Date?
}

final class ConnectivityObserver:ObservableObject {
    @Published private(set) var reachable=false
    private let monitor=NWPathMonitor()
    init(){
        monitor.pathUpdateHandler={[weak self] path in
            DispatchQueue.main.async{self?.reachable=(path.status == .satisfied)}
        }
        monitor.start(queue:DispatchQueue(label:"Filamentlager.NetworkObserver"))
    }
    deinit{monitor.cancel()}
}

struct NativeMobileEditor:View {
    @ObservedObject var model:Lager
    let input:MobileEditorInput
    @Environment(\.dismiss) private var dismiss
    @State private var location:String
    @State private var comment:String
    @State private var lot:String
    @State private var saving=false
    @State private var showProduct=false
    init(model:Lager,input:MobileEditorInput){
        self.model=model;self.input=input
        _location=State(initialValue:input.row?.fields.location ?? "")
        _comment=State(initialValue:input.row?.fields.comment ?? "")
        _lot=State(initialValue:input.row?.fields.lotNumber ?? "")
    }
    private func revised(_ text:String,original:String?)->String? {
        text == (original ?? "") ? original : (text.isEmpty ? nil:text)
    }
    private var proposed:MobileFields {
        MobileFields(location:revised(location,original:input.row?.fields.location),comment:revised(comment,original:input.row?.fields.comment),lotNumber:revised(lot,original:input.row?.fields.lotNumber))
    }
    private var canSave:Bool {
        guard let row=input.row,let base=model.baseline?.inventory,
              base.rows.contains(row),model.origin==input.origin,!saving,!model.dataMutationBusy,!model.mutationBusy,
              !model.queuedEdits.contains(where:{$0.operation.spoolID==input.spool.id}) else{return false}
        return MobileEditOperation.make(serverID:base.serverID,row:row,proposed:proposed) != nil
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Spule") {
                    Text(input.spool.title).font(.headline)
                    Text(input.spool.hl)
                    Text(input.spool.filament?.material ?? "Material unbekannt")
                    MaterialColorSwatches(colors:input.spool.filament?.colors ?? [])
                    Text(input.spool.remainingWeight.map{String(format:"%.0f g Restbestand",$0)} ?? "Restbestand unbekannt")
                    Text(input.spool.location ?? "Lagerort unbekannt")
                    if let date=input.baselineAt{Text("Bearbeitungsstand: "+date.formatted()).font(.caption)}
                }
                if let row=input.row {
                    Section("Daten bearbeiten") {
                        TextField("Lagerort (Regal / Fach)",text:$location).disabled(!row.allows(.location))
                        TextField("Chargennummer",text:$lot).disabled(!row.allows(.lotNumber))
                        Text("Notiz")
                        TextEditor(text:$comment).frame(minHeight:100).disabled(!row.allows(.comment))
                        if !row.editable {Text(row.reason ?? "Diese Spule ist geschützt oder einem Drucker zugeordnet.").font(.caption)}
                        if let pending=model.queuedEdits.first(where:{$0.operation.spoolID==input.spool.id}) {
                            Text("Ein Vorgang für diese Spule ist bereits offen: "+pending.status.rawValue).font(.caption)
                        }
                        Button(model.lastSync == nil ? "Offline vormerken":"Änderungen speichern"){
                            saving=true
                            Task {
                                let ok=await model.queueEdit(input,proposed:proposed)
                                saving=false
                                if ok{dismiss()}
                            }
                        }.disabled(!canSave)
                        Text("Nur freigegebene Spulendaten, keine geschützten Bambu-Tags, kein Verbrauch und keine Druckerbefehle. Offline vorgemerkte Änderungen werden mit der ursprünglichen Vorgangs-ID und exakt den alten Feldwerten synchronisiert.").font(.caption)
                    }
                } else {
                    Section("Bearbeitung") {Text("Noch kein bestätigter Bearbeitungsstand. Zuerst einmal online synchronisieren.")}
                }
                if let productID=input.spool.filament?.id,productID>0 {
                    Section("Gemeinsames Produkt") {
                        Button("Produktdaten online bearbeiten"){showProduct=true}
                            .disabled(model.verifiedServerID==nil || model.dataMutationBusy || model.mutationBusy)
                    }
                }
                if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
                if !model.offlineError.isEmpty{Text(model.offlineError).font(.caption).foregroundStyle(.red)}
            }
            .navigationTitle("Spulendetails")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }.sheet(isPresented:$showProduct){if let productID=input.spool.filament?.id{NativeProductEditor(model:model,productID:productID,spoolID:input.spool.id)}}.interactiveDismissDisabled(saving)
    }
}
