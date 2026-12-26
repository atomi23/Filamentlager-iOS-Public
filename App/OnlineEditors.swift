import SwiftUI
import Combine
import UIKit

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
                                let submitted=proposed,approval=confirmed;saving=true
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                                Task{let ok=await model.saveProduct(row:row,spoolID:spoolID,proposed:submitted,confirmed:approval);saving=false;if ok{dismiss()}else{confirmed=false}}
                            }.disabled(!confirmed || saving || model.verifiedServerID != row.serverID || ProductEditOperation.make(row:row,proposed:proposed,confirmed:confirmed)==nil)
                            Text("Nur online. Kein Gewicht, kein Verbrauch, keine Druckerbefehle. Der Server prüft die exakten alten Werte und die gemeinsame Rollenanzahl.").font(.caption)
                        }
                    }
                } else if isLoading {ProgressView("Produktdaten werden online gelesen …")}
                else {Text("Produktdaten nicht online verfügbar. Bestand zuerst synchronisieren.")}
                if !model.mobileStatus.isEmpty{Text(model.mobileStatus).font(.caption)}
            }
            .disabled(saving)
            .formEditingBoundary().scrollDismissesKeyboard(.interactively).navigationTitle("Gemeinsames Produkt")
            .toolbar{ToolbarItemGroup(placement:.keyboard){Spacer();Button("Fertig"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}};ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}.disabled(saving)}}
        }.task{
            row=await model.loadProduct(productID,spoolID:spoolID)
            if let row=row{values=row.fields.mapValues(\.display)}
            isLoading=false
        }.interactiveDismissDisabled(saving)
    }
}

struct CarrierSetupInput:Identifiable,Equatable {
    let id=UUID()
    let origin:String
    let spoolID:Int
    var expectedCarrierID:String?=nil
    var expectedEpoch:Int?=nil
    var expectedServerID:String?=nil
    var expectedRowIdentity:String?=nil
}
struct NativeCarrierSetup:View {
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    var onPlacement:((Int)->Void)?=nil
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
    @State private var useQR=false
    @State private var qrCamera=false
    @State private var guidedSlot:SlotEditorInput?
    private var carrier:Carrier?{model.carriers?.carriers.first(where:{$0.currentFillID==input.spoolID})}
    private var pilotURL:URL?{guard input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    var body:some View {
        NavigationStack {
            Form {
                Section("Dein Träger") {
                    Text("Spule #\(input.spoolID)").font(.headline)
                    if let s=model.stock.first(where:{$0.id==input.spoolID}){Text(s.title);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
                    Text("Eine dauerhafte HC-ID. Erst auf der echten Rolle aktivieren, niemals auf Verpackungsfolie.").font(.caption)
                }
                if let carrier=carrier {
                    Section("Permanente Träger-ID") {
                        Text(carrier.id).font(.headline)
                        if carrier.active {Text("Träger aktiv und zentral registriert.").foregroundStyle(.green)}
                        else {Text("Ausgegeben, noch nicht aktiviert.")}
                    }
                    if let url=carrier.active ? model.ownNFC(carrier):pilotURL {
                        Section("Permanenter HC-QR (gleiche ID wie NFC) · QR-Sticker nachdrucken"){
                            NativeQRLabel(url:url)
                            Text("QR und NFC bleiben dauerhaft am wiederverwendbaren Träger. Beschädigten alten Sticker entfernen; Nachdruck behält dieselbe ID.").font(.caption)
                        }
                    }
                    if !carrier.active {inactiveSteps(carrier)}else if let onPlacement=onPlacement {Section("Wo befindet sich die Rolle?"){Button("Ort wählen"){onPlacement(carrier.currentFillID)}}}else{locationStep(carrier)}
                }else {
                    Section("1 von 3 · Träger-ID reservieren") {
                        Toggle("Meine eigene physische Rolle, kein Original-RFID oder Refill.",isOn:$physicalNew)
                        Button("Träger-ID reservieren"){
                            busy=true;Task{await model.issueCarrier(spoolID:input.spoolID,confirmed:physicalNew);busy=false;physicalNew=false}
                        }.disabled(!physicalNew || busy || !model.canStartCarrier(spoolID:input.spoolID))
                    }
                }
                if !model.mutationStatus.isEmpty{Text(model.mutationStatus).font(.caption)}
                if !model.onlineCarrierEdits.isEmpty{Text("Offener Vorgang: unter Bestand den Originalvorgang ausdrücklich prüfen.").font(.caption)}
            }
            .navigationTitle("NFC-Träger einrichten")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button(carrier?.active==true ? "Fertig":"Später abschließen"){nfc.cancel();dismiss()}.disabled(busy)}}
        }
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}) { value in
            if value==expectedWriteURL{writtenURL=value;scanStatus="NFC geprüft. Jetzt auf die echte Rolle kleben oder später abschließen."}
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard attached,let expected=expectedScanURL else{return}
            if raw==expected.absoluteString{scannedURL=expected;expectedScanURL=nil;scanStatus="Aufgeklebter Tag mit exakter HC-URL gelesen."}
            else{scannedURL=nil;expectedScanURL=nil;scanStatus="Fremder oder nicht passender Tag. Keine Aktivierung."}
        }
        .sheet(isPresented:$qrCamera){CodeScanner{raw in
            if attached,let url=pilotURL,raw==url.absoluteString{scannedURL=url;scanStatus="Aufgeklebter HC-QR exakt gelesen."}
            else{scannedURL=nil;scanStatus="Nicht der erwartete HC-QR."}
            qrCamera=false
        }}
        .sheet(item:$guidedSlot){input in NativeSlotEditor(model:model,input:input)}
        .interactiveDismissDisabled(busy)
    }
    @ViewBuilder private func inactiveSteps(_ carrier:Carrier)->some View {
        if !useQR && (writtenURL != pilotURL || writtenURL==nil) {writeStep}
        else{attachStep(carrier)}
        Section("Später abschließen"){
            Text("Die reservierte HC-ID bleibt gespeichert. Ist der Tag noch auf der versiegelten Außenfolie? Lass den Träger inaktiv. Nach dem Umkleben auf die echte Rolle diese Einrichtung erneut öffnen und denselben Tag prüfen.").font(.caption)
            Button("Später abschließen"){nfc.cancel();dismiss()}.buttonStyle(.borderless).disabled(busy)
        }
    }
    private var writeStep:some View {
        Section("2 von 3 · NFC optional prüfen / schreiben") {
            Toggle("Mein eigener leerer oder bereits korrekt beschrifteter HC-Tag, kein Bambu-Originaltag.",isOn:$ownBlank)
            Button("NFC prüfen / schreiben oder erneut versuchen"){
                if ownBlank,let url=pilotURL {
                    nfc.cancel();writtenURL=nil;scannedURL=nil;attached=false;expectedScanURL=nil;expectedWriteURL=url;nfc.write(url)
                }
            }.buttonStyle(.borderless).disabled(!ownBlank || pilotURL==nil || !NFCController.available || busy)
            Button("Eigenen exakt passenden Tag erneut beschreiben"){
                if ownBlank,let url=pilotURL {
                    nfc.cancel();writtenURL=nil;scannedURL=nil;attached=false;expectedScanURL=nil;expectedWriteURL=url;nfc.write(url,rewriteOwnMatching:true)
                }
            }.buttonStyle(.borderless).disabled(!ownBlank || pilotURL==nil || !NFCController.available || busy)
            Text(nfc.status).font(.caption)
            Text("Bereits exakt dieser HC-URI? Die App prüft ihn ohne Überschreiben. Andere Inhalte bleiben geschützt; verwende dann einen neuen leeren eigenen Tag.").font(.caption)
            Button("Ohne NFC: aufgeklebten QR prüfen"){useQR=true;nfc.cancel();scannedURL=nil;expectedScanURL=nil;attached=false}.buttonStyle(.borderless).disabled(pilotURL==nil || busy)
        }
    }
    private func attachStep(_ carrier:Carrier)->some View {
        Section("3 von 3 · Auf die echte Rolle kleben") {
            Text(scanStatus).font(.caption).foregroundStyle(.green)
            Toggle("Tag klebt dauerhaft auf genau dieser echten Rolle (nicht auf Außenfolie).",isOn:Binding(get:{attached},set:{attached=$0;scannedURL=nil;expectedScanURL=nil}))
            Button("Aufgeklebten NFC-Tag erneut lesen"){
                if let url=pilotURL {nfc.cancel();scannedURL=nil;expectedScanURL=url;nfc.read(requireURI:true)}
            }.buttonStyle(.borderless).disabled(!attached || pilotURL==nil || !NFCController.available || busy)
            Button("Aufgeklebten HC-QR mit Kamera prüfen"){
                nfc.cancel();expectedScanURL=nil;scannedURL=nil;qrCamera=true
            }.buttonStyle(.borderless).disabled(!attached || pilotURL==nil || busy)
            Text(nfc.status).font(.caption)
            Button("Träger aktivieren"){
                guard attached,let scanned=scannedURL,scanned==pilotURL,model.carriers?.poolActivationPermitted==true else{return}
                busy=true;Task{await model.activateCarrier(carrier,verified:scanned,confirmed:attached);busy=false
                    if let onPlacement=onPlacement,model.verifiedServerID != nil,model.onlineCarrierEdits.isEmpty,model.carriers?.carriers.contains(where:{$0.id==carrier.id && $0.currentFillID==carrier.currentFillID && $0.active})==true{onPlacement(carrier.currentFillID)}}
            }.buttonStyle(.borderless).disabled(!attached || scannedURL==nil || scannedURL != pilotURL || busy || model.carriers?.poolActivationPermitted != true)
            Text("Nur nach exakt passendem Kamerascan des aufgeklebten HC-QR oder NFC-Lesen und physischer Bestätigung. Noch verpackt? Später abschließen.").font(.caption)
            if model.carriers?.poolActivationPermitted != true{Text("Aktivierungslimit des Servers erreicht. Träger bleibt inaktiv.").font(.caption).foregroundStyle(.orange)}
        }
    }
    private func locationStep(_ carrier:Carrier)->some View {
        Section("Wo befindet sich die Rolle?"){
            Text("Aktiv: HL-\(String(format:"%06d",carrier.currentFillID))").font(.caption)
            ForEach((model.slots?.slots ?? []).filter{$0.printerID==1 && $0.spoolID==nil}){slot in
                if let editor=model.openEditor(slot) {
                    Button(slot.display){
                        guidedSlot=SlotEditorInput(slot:editor.slot,origin:editor.origin,serverID:editor.serverID,revision:editor.revision,snapshotToken:editor.snapshotToken,preferredSpoolID:carrier.currentFillID)
                    }.buttonStyle(.borderless)
                }
            }
            Button("Regal / Lager · später zuordnen"){dismiss()}.buttonStyle(.borderless)
            Text("Nur exakt freien, physisch geprüften Druckerplatz bestätigen; keine Druckerbefehle. Bambu AMS und externe Zufuhr werden hier nicht zugeordnet (beobachtet/geschützt). Lagerort in den Spulendetails speichern.").font(.caption)
        }
    }

}
