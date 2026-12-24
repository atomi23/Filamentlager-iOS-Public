import SwiftUI
import Combine

@MainActor struct GuidedCarrierFinish:View {
    enum Page {case identity, printLabel, attach, write, read, activate}
    @ObservedObject var model:Lager
    @ObservedObject var nfc:NFCController
    let input:CarrierSetupInput
    let onPlacement:(Int)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var page:Page = .identity
    @State private var attached=false
    @State private var expected:URL?
    @State private var proof:URL?
    @State private var awaitingWrite=false
    @State private var awaitingRead=false
    @State private var camera=false
    @State private var cameraResult:String?
    @State private var working=false
    @State private var message=""
    private var carrier:Carrier? {model.carriers?.carriers.first(where:{$0.currentFillID==input.spoolID})}
    private var url:URL? {guard input.origin==model.origin,let c=carrier else{return nil};return model.pilotURL(c)}
    private var spool:Spool? {model.stock.first(where:{$0.id==input.spoolID})}
    var body:some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:18){
                if let s=spool{Text(s.hl+" · "+s.title).font(.headline);MaterialColorSwatches(colors:s.filament?.colors ?? [],vendor:s.filament?.vendor?.name)}
                if let c=carrier{Text(c.id).font(.caption.monospaced())}
                if input.origin != model.origin {Text("Server gewechselt. Vorgang neu starten.")}
                else if carrier?.active==true {Text("Träger bereits aktiv.").font(.title2.bold());big("Standort wählen"){onPlacement(input.spoolID)}}
                else {question}
                if working{ProgressView()}
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.orange)}
                if !model.onlineCarrierEdits.isEmpty{recovery}
                Spacer(minLength:0)
                Button("Später abschließen"){nfc.cancel();onPlacement(input.spoolID)}.buttonStyle(.bordered).disabled(working)
            }.padding(20).navigationTitle("Rolle etikettieren").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){nfc.cancel();dismiss()}.disabled(working)}}
        }.onAppear{if carrier != nil{page = .attach}}
        .onReceive(nfc.$verifiedWriteURL.compactMap{$0}){value in
            guard awaitingWrite,attached,value==expected,value==url else{return}
            awaitingWrite=false;proof=nil;page = .read;message="NFC mit derselben HC-ID verifiziert. Jetzt auf der Rolle erneut prüfen."
        }
        .onReceive(nfc.$result.compactMap{$0}){raw in
            guard awaitingRead,attached,let e=expected else{return};awaitingRead=false
            accept(raw,e)
        }
        .sheet(isPresented:$camera,onDismiss:{if let raw=cameraResult,let e=expected{cameraResult=nil;accept(raw,e)}}){CodeScanner{raw in cameraResult=raw;camera=false}}
        .interactiveDismissDisabled(working)
        .onDisappear{nfc.cancel()}
    }
    @ViewBuilder private var question:some View {
        switch page {
        case .identity:
            Text("Eigene Rolle etikettieren?").font(.largeTitle.bold())
            Text("Nur für eine eigene physische Rolle, keine Refill-Packung und kein geschützter Original-RFID. Es wird genau eine dauerhafte HC-ID ausgegeben.")
            big("Eigene Rolle bestätigen und HC ausgeben"){issue()}.disabled(!model.canStartCarrier(spoolID:input.spoolID) || working)
        case .printLabel:
            Text("QR-Sticker derselben ID").font(.title2.bold())
            if let u=url{NativeQRLabel(url:u)}
            big("Weiter: Etikett anbringen"){page = .attach}
        case .attach:
            Text("Klebt das Etikett auf der echten Rolle?").font(.largeTitle.bold())
            Text("Eigenen NFC-Aufkleber direkt auf die wiederverwendbare Rolle kleben. Den passenden QR darüber oder daneben anbringen. Nicht auf die Außenfolie. Einen beschädigten alten Sticker entfernen.")
            big("Ja, dauerhaft angebracht"){attached=true;proof=nil;page = .write}.disabled(url==nil || working)
            Button("QR derselben ID nachdrucken / anzeigen"){page = .printLabel}.buttonStyle(.bordered).disabled(url==nil)
        case .write:
            Text("NFC beschreiben?").font(.largeTitle.bold())
            Text("Nur eigener leerer oder bereits exakt passender HC-Tag. Fremde Inhalte werden nicht überschrieben.")
            big("Eigenen NFC prüfen / schreiben"){startWrite(false)}.disabled(url==nil || !NFCController.available || working)
            Button("Eigenen passenden Tag erneut beschreiben"){startWrite(true)}.buttonStyle(.bordered).disabled(url==nil || !NFCController.available || working)
            Text(nfc.status).font(.caption)
            Button("Nur QR verwenden"){nfc.cancel();awaitingWrite=false;page = .read}.buttonStyle(.bordered)
        case .read:
            Text("Aufgeklebtes Etikett prüfen").font(.largeTitle.bold())
            Text("Scanne jetzt den tatsächlich angebrachten HC-QR oder lies dessen NFC. Nur exakt diese HC-ID gilt.")
            big("QR mit Kamera prüfen"){nfc.cancel();awaitingRead=false;proof=nil;expected=url;cameraResult=nil;camera=true}.disabled(url==nil || !attached)
            Button("NFC erneut lesen"){nfc.cancel();proof=nil;expected=url;awaitingRead=true;nfc.read()}.buttonStyle(.bordered).disabled(url==nil || !attached || !NFCController.available)
            Button("NFC erneut schreiben"){page = .write}.buttonStyle(.bordered)
            Text(nfc.status).font(.caption)
        case .activate:
            Text("Träger aktivieren?").font(.largeTitle.bold())
            Text("Das aufgeklebte Etikett wurde exakt gelesen. Bestätige jetzt die dauerhafte Befestigung an genau dieser Rolle.")
            big("Ja, diese Rolle aktivieren"){activate()}.disabled(!attached || proof==nil || proof != url || working || model.carriers?.poolActivationPermitted != true)
            if model.carriers?.poolActivationPermitted != true{Text("Aktivierungslimit des Servers erreicht. Der Träger bleibt inaktiv.").font(.caption).foregroundStyle(.orange)}
        }
    }
    private func big(_ title:String,action:@escaping()->Void)->some View {Button(action:action){Text(title).frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).controlSize(.large)}
    private func issue(){guard carrier==nil,model.canStartCarrier(spoolID:input.spoolID),input.origin==model.origin else{return};working=true
        Task{await model.issueCarrier(spoolID:input.spoolID,confirmed:true);working=false
            if carrier != nil,model.onlineCarrierEdits.isEmpty,model.verifiedServerID != nil{page = .printLabel}else{message=model.mutationStatus}}
    }
    private func startWrite(_ rewrite:Bool){guard attached,let e=url else{return};nfc.cancel();expected=e;proof=nil;awaitingRead=false;awaitingWrite=true;nfc.write(e,rewriteOwnMatching:rewrite)}
    private func accept(_ raw:String,_ e:URL){guard GuidedFinishPolicy.exactAttachment(raw:raw,expected:e,current:url,attached:attached) else{proof=nil;message="Nicht die erwartete HC-ID. Bitte denselben Sticker prüfen.";return};proof=e;page = .activate;message="Exakte HC-ID gelesen."}
    private func activate(){guard attached,let c=carrier,let scanned=proof,scanned==url,model.carriers?.poolActivationPermitted==true else{return};working=true
        Task{await model.activateCarrier(c,verified:scanned,confirmed:attached);working=false
            if input.origin==model.origin,model.verifiedServerID != nil,model.onlineCarrierEdits.isEmpty,model.carriers?.carriers.contains(where:{$0.id==c.id && $0.currentFillID==input.spoolID && $0.active})==true{onPlacement(input.spoolID)}else{message=model.mutationStatus}}
    }
    private var recovery:some View {VStack(alignment:.leading){Text("Offener Vorgang: keine zweite ID erzeugen.").font(.caption)
        ForEach(model.onlineCarrierEdits){job in
            if job.status == .uncertain{Button("Denselben Vorgang online prüfen"){Task{await model.refresh();await model.retryCarrier(job)}}.buttonStyle(.bordered).disabled(working)}
            else{Button("Abgelehnten Vorgang abschließen"){model.discardCarrierConflict(job);message="Serverstand prüfen und erneut bestätigen."}.buttonStyle(.bordered)}
        }
    }}
}
