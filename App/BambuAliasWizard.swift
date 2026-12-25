import SwiftUI
import Combine

/// Prints/writes a direct HL alias for an existing protected fill; no server mutation, no HC.
@MainActor struct BambuAliasWizard:View {
    enum Page {case confirm,printQR,readQR,ownNFC,readNFC,attach,done}
    @ObservedObject var model:Lager
    let origin:String
    let serverID:String
    let spoolID:Int
    let onDone:()->Void
    @StateObject private var nfc=NFCController()
    @Environment(\.scenePhase) private var scenePhase
    @State private var page:Page = .confirm
    @State private var pinned:BatchLabel?
    @State private var pdf:URL?
    @State private var camera=false
    @State private var cameraValue:String?
    @State private var awaitingWrite=false
    @State private var awaitingRead=false
    @State private var verifiedQR=false
    @State private var verifiedNFC=false
    @State private var note=""
    private var current:BatchLabel? {
        guard model.origin==origin,model.verifiedServerID==serverID,let ep=model.endpoint else{return nil}
        return BambuAliasPolicy.label(endpoint:ep,stock:model.stock,state:model.slots,spoolID:spoolID,fresh:model.freshPhysical,reviewConfirmed:model.reviewFresh && model.reviewState?.confirmedIDs.contains(spoolID)==true)
    }
    private var ready:Bool{pinned != nil && current==pinned}
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            Text(pinned?.id ?? current?.id ?? "Original-Bambu-Rolle").font(.headline.monospaced())
            if let s=model.stock.first(where:{$0.id==spoolID}){Text(s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name,spoolDesign:model.spoolDesign(for:s))}
            if current==nil || (pinned != nil && !ready){Text("Identität oder aktueller Serverstand nicht eindeutig. Nichts beschreiben oder zuordnen.").font(.caption).foregroundStyle(.orange);Button("Serverstand aktualisieren"){Task{await model.refresh(allowReplay:false)}}.buttonStyle(.bordered).disabled(model.busy)}
            question
            if !note.isEmpty{Text(note).font(.caption)}
            Button("Abbrechen / zurück",action:cancel).buttonStyle(.bordered)
        }.sheet(isPresented:$camera,onDismiss:{if let v=cameraValue{cameraValue=nil;acceptQR(v)}}){CodeScanner{value in cameraValue=value;camera=false}}
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}){u in
            guard awaitingWrite,ready,u==pinned?.url else{return};awaitingWrite=false;page = .readNFC;note="Eigener Aufkleber geprüft. Jetzt denselben losen NFC nochmals lesen."
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingRead,let label=pinned else{return};awaitingRead=false
            if BambuAliasPolicy.exactReadback(raw,label:label,current:current){verifiedNFC=true;page = .attach;note="HL-URI exakt gelesen."}
            else{verifiedNFC=false;note="Nicht die erwartete HL-ID. Keine Bestätigung."}
        }
        .onChange(of:scenePhase){phase in if phase == .background{awaitingWrite=false;awaitingRead=false;nfc.cancel()}}
        .onDisappear{nfc.cancel();if let f=pdf{try? FileManager.default.removeItem(at:f)}}
    }
    @ViewBuilder private var question:some View {
        switch page {
        case .confirm:
            Text("Original-Bambu-Rolle kennzeichnen?").font(.title2.bold())
            Text("Dein zusätzlicher Sticker zeigt nur auf diese vorhandene HL-Füllung. Original-RFID bleibt unverändert. Bei einem Filamentwechsel alten HL-Sticker entfernen. Keine neue HC-ID.")
            big("Ja, genau diese physische Rolle"){guard let label=current else{return};pinned=label;page = .printQR}.disabled(current==nil)
        case .printQR:
            Text("QR-Sticker drucken").font(.title2.bold())
            Text("40-mm-Rundetikett, erstes Feld auf A4. Originalgröße 100 %. Nur dieselbe HL-ID nachdrucken.")
            big("A4-PDF vorbereiten"){prepare()}.disabled(!ready)
            if let f=pdf,ready {ShareLink(item:f){Label("PDF teilen / drucken",systemImage:"square.and.arrow.up")}.buttonStyle(.bordered)}
            big("Vorhandenen / gedruckten QR prüfen"){page = .readQR}.disabled(!ready)
        case .readQR:
            Text("Gedruckten QR lesen").font(.title2.bold())
            Text("Scanne den echten Aufkleber. Es muss exakt die HL-URL dieser Rolle sein.")
            big("QR mit Kamera prüfen"){cameraValue=nil;camera=true}.disabled(!ready)
        case .ownNFC:
            Text("Zusätzlich eigenen NFC-Sticker?").font(.title2.bold())
            Text("Nimm genau einen eigenen leeren, ablösbaren NFC-Sticker. Ist schon ein eigener HL-Sticker vorhanden, verwende denselben oder entferne ihn zuerst; keinen zweiten anbringen. Rolle, AMS und sämtliche Original-RFID-Tags weit weg vom iPhone legen. Niemals den Originaltag beschreiben. Der neue NFC darf noch nicht auf der Rolle kleben.")
            big("Eigenen losen NFC prüfen / schreiben"){write()}.disabled(!ready || !verifiedQR || !NFCController.available)
            Text(nfc.status).font(.caption)
            Button("Nur QR, ohne zusätzlichen NFC"){nfc.cancel();awaitingWrite=false;verifiedNFC=false;page = .attach}.buttonStyle(.bordered).disabled(!ready || !verifiedQR)
        case .readNFC:
            Text("Eigenen losen NFC nochmals lesen").font(.title2.bold())
            Text("Die Originalrolle weiterhin fernhalten. Nur derselbe neu beschriebene Tag darf am iPhone sein.")
            big("NFC lesen"){nfc.cancel();awaitingRead=true;nfc.read(requireURI:true)}.disabled(!ready || !verifiedQR || !NFCController.available)
            Text(nfc.status).font(.caption)
            Button("Schreiben erneut prüfen"){nfc.cancel();awaitingRead=false;page = .ownNFC}.buttonStyle(.bordered)
        case .attach:
            Text("Sticker anbringen").font(.title2.bold())
            Text(verifiedNFC ? "Nur den verifizierten eigenen Tag und QR anbringen, mit Abstand zum Original-RFID. Ablösbar befestigen; zwei Tags können den AMS-Empfang stören.":"Nur den geprüften QR anbringen. Kein neuer NFC am Original-RFID.")
            big("Sticker angebracht – AMS prüfen"){page = .done}.disabled(!ready || !verifiedQR)
        case .done:
            Text("Etikett lokal vorbereitet und gelesen").font(.title2.bold())
            Text("Prüfe am Bambu selbst, ob der originale AMS-RFID weiterhin korrekt erkannt wird. Bei Störung den zusätzlichen NFC sofort entfernen; QR allein bleibt nutzbar. Die App hat keine AMS-Erkennung oder Serveränderung ausgeführt.")
            big("Fertig",action:cancel)
        }
    }
    private func big(_ title:String,action:@escaping()->Void)->some View{Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func prepare(){guard ready,let label=pinned else{return};if let f=pdf{try? FileManager.default.removeItem(at:f);pdf=nil};do{pdf=try BatchPDF.render([label]);note="PDF vorbereitet; Ausdruck ist noch nicht bestätigt."}catch{note="PDF konnte nicht erstellt werden."}}
    private func acceptQR(_ raw:String){guard let label=pinned,BambuAliasPolicy.exactReadback(raw,label:label,current:current) else{verifiedQR=false;note="Der QR passt nicht eindeutig zu dieser HL-ID.";return};verifiedQR=true;page = .ownNFC;note="Gedruckter QR exakt gelesen."}
    private func write(){guard ready,verifiedQR,let label=pinned else{return};nfc.cancel();awaitingRead=false;awaitingWrite=true;verifiedNFC=false;nfc.write(label.url,rewriteOwnMatching:false)}
    private func cancel(){nfc.cancel();onDone()}
}
