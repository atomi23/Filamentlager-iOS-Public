import SwiftUI
import Combine

struct NativeProductEditor:View {
    @ObservedObject var model:Lager
    let productID:Int
    let spoolID:Int
    @Environment(\.dismiss) private var dismiss
    @State private var row:ProductRow?
    @State private var values:[String:String]=[:]
    @State private var confirmed=false
    @State private var isLoading=true
    @State private var saving=false
    private func binding(_ field:ProductField)->Binding<String>{
        Binding(get:{values[field.rawValue] ?? ""},set:{values[field.rawValue]=$0;confirmed=false})
    }
    private var proposed:[String:ProductValue] {
        guard let row=row else{return [:]}
        var result=row.fields
        for field in ProductField.allCases {
            let text=values[field.rawValue] ?? ""
            let original=row.fields[field.rawValue] ?? .null
            if text==original.display {continue}
            if field == .nozzle || field == .bed {
                result[field.rawValue]=text.isEmpty ? ProductValue.null : (Int(text).map{ProductValue.integer($0)} ?? ProductValue.text(text))
            } else {result[field.rawValue]=text.isEmpty && field == .comment ? .null:.text(text)}
        }
        return result
    }
    var body:some View {
        NavigationStack {
            Form {
                if let row=row {
                    Section("Gemeinsame Produktdaten") {
                        Text("Produkt #\(row.productID) · betrifft \(row.affectedCount) Rollen").font(.headline)
                        Text(row.affectedSpoolIDs.sorted().map{ "HL-"+String(repeating:"0",count:max(0,6-String($0).count))+String($0) }.joined(separator:", ")).font(.caption)
                        if !row.editable {Text(row.reason ?? "Produkt ist geschützt.").font(.caption)}
                    }
                    Section("Material und Temperaturen") {
                        TextField("Produktname",text:binding(.name)).disabled(!row.allows(.name))
                        TextField("Material",text:binding(.material)).disabled(!row.allows(.material))
                        TextField("Düse (°C)",text:binding(.nozzle)).keyboardType(.numberPad).disabled(!row.allows(.nozzle))
                        TextField("Bett (°C)",text:binding(.bed)).keyboardType(.numberPad).disabled(!row.allows(.bed))
                        Text("Produktnotiz")
                        TextEditor(text:binding(.comment)).frame(minHeight:90).disabled(!row.allows(.comment))
                    }
                    if row.editable {
                        Section("Auswirkung ausdrücklich bestätigen") {
                            Toggle("Ich bestätige die Änderung für alle \(row.affectedCount) Rollen.",isOn:$confirmed)
                            Button("Gemeinsame Produktdaten online speichern") {
                                saving=true
                                Task{await model.saveProduct(row:row,spoolID:spoolID,proposed:proposed,confirmed:confirmed);saving=false;dismiss()}
                            }.disabled(!confirmed || saving || model.verifiedServerID != row.serverID || ProductEditOperation.make(row:row,proposed:proposed,confirmed:confirmed)==nil)
                            Text("Nur online. Kein Gewicht, kein Verbrauch, keine Druckerbefehle. Der Server prüft die exakten alten Werte und die gemeinsame Rollenanzahl.").font(.caption)
                        }
                    }
                } else if isLoading {ProgressView("Produktdaten werden online gelesen …")}
                else {Text("Produktdaten nicht online verfügbar. Bestand zuerst synchronisieren.")}
                if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
            }
            .navigationTitle("Gemeinsames Produkt")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }.task{
            row=await model.loadProduct(productID,spoolID:spoolID)
            if let row=row{values=row.fields.mapValues(\.display)}
            isLoading=false
        }.interactiveDismissDisabled(saving)
    }
}

struct CarrierSetupInput:Identifiable {
    let id=UUID()
    let origin:String
    let spoolID:Int
}
struct NativeCarrierSetup:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    @Environment(\.dismiss) private var dismiss
    @State private var physicalNew=false
    @State private var ownBlank=false
    @State private var attached=false
    @State private var writtenURL:URL?
    @State private var expectedWriteURL:URL?
    @State private var expectedScanURL:URL?
    @State private var scannedURL:URL?
    @State private var busy=false
    @State private var scanStatus=""
    private var carrier:Carrier?{model.carriers?.carriers.first(where:{$0.currentFillID==input.spoolID})}
    private var pilotURL:URL?{guard input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    var body:some View {
        NavigationStack {
            Form {
                Section("Pilot-Träger") {
                    Text("Spule #\(input.spoolID)").font(.headline)
                    if let s=model.stock.first(where:{$0.id==input.spoolID}){Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [])}
                    Text("Server erlaubt derzeit genau einen Pilot-Träger. Keine automatische Ausgabe und keine Offline-Aktivierung.").font(.caption)
                }
                if let carrier=carrier {
                    Section("Permanente Träger-ID") {
                        Text(carrier.id).font(.headline)
                        if carrier.active {Text("Träger aktiv und zentral registriert.").foregroundStyle(.green)}
                        else {Text("Ausgegeben, noch nicht aktiviert.")}
                    }
                    if let url=carrier.active ? model.ownNFC(carrier):pilotURL {
                        Section("Permanenter HC-QR (gleiche ID wie NFC)"){
                            NativeQRLabel(url:url)
                            Text("QR und NFC bleiben dauerhaft am wiederverwendbaren Träger.").font(.caption)
                        }
                    }
                    if !carrier.active {inactiveSteps(carrier)}
                }else {
                    Section("1 · Träger ausdrücklich ausgeben") {
                        Toggle("Ich habe diese physische eigene Rolle vor mir; kein geschützter Original-RFID und keine Nachfüllpackung.",isOn:$physicalNew)
                        Button("Permanente HC-ID ausgeben"){
                            busy=true;Task{await model.issueCarrier(spoolID:input.spoolID,confirmed:physicalNew);busy=false;physicalNew=false}
                        }.disabled(!physicalNew || busy || !model.canStartCarrier(spoolID:input.spoolID))
                    }
                }
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !model.onlineCarrierEdits.isEmpty{Text("Offener Vorgang: unter Bestand den Originalvorgang ausdrücklich prüfen.").font(.caption)}
            }
            .navigationTitle("NFC-Träger einrichten")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(busy)}}
        }
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}) { value in
            if value==expectedWriteURL{writtenURL=value;scanStatus="Eigener Tag geschrieben und exakt zurückgelesen."}
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard attached,let expected=expectedScanURL else{return}
            if raw==expected.absoluteString{scannedURL=expected;scanStatus="Aufgeklebter Tag mit exakter HC-URL gelesen."}
            else{scannedURL=nil;scanStatus="Fremder oder nicht passender Tag. Keine Aktivierung."}
        }
        .interactiveDismissDisabled(busy)
    }
    @ViewBuilder private func inactiveSteps(_ carrier:Carrier)->some View {
        Section("2 · Eigenen NFC-Aufkleber beschreiben") {
            if let url=pilotURL{Text(url.absoluteString).font(.caption).textSelection(.enabled)}
            Toggle("Nur mein eigener leerer NFC-Aufkleber, kein Bambu-Originaltag.",isOn:$ownBlank)
            Button("Permanente NFC-URL schreiben"){
                if ownBlank,let url=pilotURL{writtenURL=nil;scannedURL=nil;attached=false;expectedWriteURL=url;nfc.write(url)}
            }.disabled(!ownBlank || pilotURL==nil || !NFCController.available || busy)
            if let written=writtenURL,written==pilotURL{Text("Schreibkontrolle bestanden").font(.caption).foregroundStyle(.green)}
            Text(nfc.status).font(.caption)
        }
        Section("3 · Aufkleben, erneut lesen und aktivieren") {
            Toggle("Aufkleber ist jetzt auf genau dieser physischen Rolle angebracht.",isOn:Binding(get:{attached},set:{attached=$0;scannedURL=nil}))
            Button("Aufgeklebten Tag erneut lesen"){if let url=pilotURL{scannedURL=nil;expectedScanURL=url;nfc.read()}}
                .disabled(!attached || pilotURL==nil || !NFCController.available || busy)
            if !scanStatus.isEmpty{Text(scanStatus).font(.caption)}
            Button("Träger zentral aktivieren"){
                guard attached,let scanned=scannedURL,scanned==pilotURL else{return}
                busy=true;Task{await model.activateCarrier(carrier,verified:scanned,confirmed:attached);busy=false}
            }.disabled(!attached || scannedURL==nil || scannedURL != pilotURL || busy)
            Text("Aktivierung nur nach exaktem erneutem Lesen und physischer Bestätigung. Kein Offline-Vorgang.").font(.caption)
        }
    }
}
