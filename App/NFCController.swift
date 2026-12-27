import Foundation
import CoreNFC
import Combine

struct PlacementNFCReadResult:Equatable {
    let sessionID:UUID
    let uri:String
}

final class NFCController: NSObject, ObservableObject, NFCNDEFReaderSessionDelegate {
    static var available: Bool { NFCNDEFReaderSession.readingAvailable }
    @Published private(set) var status = "Bereit"
    @Published private(set) var result: String?
    @Published private(set) var verifiedWriteURL:URL?
    @Published private(set) var placementReadResult:PlacementNFCReadResult?
    private var placementReadID:UUID?
    private var session:NFCNDEFReaderSession?
    private var writeURL:URL?
    private var replacementOldURL:URL?
    private var ending=false
    private var rewriteMatching=false
    private var requireURIRead=false
    private var guardedSessionID:UUID?
    private var guardedGate:NFCWriteAuthorizationGate?
    private var guardedAuthorization:(@MainActor ()->Bool)?
    var hasGuardedWriteSession:Bool{guardedGate != nil && session != nil && !ending}
    func read(requireURI:Bool=false){start(nil,requireURI:requireURI)}
    /// Never adopt or cancel an unrelated shared session. A token exists only if a new URI read really started.
    func readPlacementURI()->UUID? {
        guard Self.available,session==nil else{return nil}
        let id=UUID()
        start(nil,requireURI:true,placementID:id)
        return session != nil && placementReadID==id ? id:nil
    }
    func cancelPlacementRead(_ id:UUID){
        guard placementReadID==id else{return}
        cancel()
    }
    func write(_ url:URL,rewriteOwnMatching:Bool=false){start(url,rewriteOwnMatching:rewriteOwnMatching)}
    @MainActor func writeGuarded(_ url:URL,rewriteOwnMatching:Bool=false,authorization:@escaping @MainActor ()->Bool){
        guard authorization() else{status="Rollenidentität nicht mehr aktuell. Nichts geschrieben.";return}
        start(url,rewriteOwnMatching:rewriteOwnMatching,authorization:authorization)
    }
    // Only called from a freshly verified alias transaction. Never a general foreign-tag overwrite.
    func replaceOwnURI(old:URL,new:URL){
        guard old != new,let parts=URLComponents(url:old,resolvingAgainstBaseURL:false),let host=parts.host,
              let base=ServerEndpoint("https://"+host+(parts.port.map{":\($0)"} ?? "")),
              case .carrier(let oldID)=base.classify(old.absoluteString),case .carrier(let newID)=base.classify(new.absoluteString),
              base.carrierURL(oldID)==old,base.carrierURL(newID)==new else{return}
        start(new,oldReplacement:old)
    }
    func cancel(){session?.invalidate();session=nil;placementReadID=nil;placementReadResult=nil;writeURL=nil;replacementOldURL=nil;result=nil;verifiedWriteURL=nil;guardedSessionID=nil;guardedGate=nil;guardedAuthorization=nil}
    private func start(_ url:URL?,rewriteOwnMatching:Bool=false,requireURI:Bool=false,oldReplacement:URL?=nil,authorization:(@MainActor ()->Bool)?=nil,placementID:UUID?=nil){
        guard Self.available, session==nil else {status="NFC nicht verfügbar oder bereits aktiv";return}
        ending=false;placementReadID=placementID;placementReadResult=nil;result=nil;verifiedWriteURL=nil;writeURL=url;replacementOldURL=oldReplacement;rewriteMatching=rewriteOwnMatching;requireURIRead=requireURI
        let s=NFCNDEFReaderSession(delegate:self, queue:DispatchQueue.main,invalidateAfterFirstRead:false)
        s.alertMessage=url == nil ? "NFC-Aufkleber an das iPhone halten":"Eigenen leeren oder bereits richtig beschrifteten HC-Tag anhalten"
        session=s
        guardedAuthorization=authorization
        if authorization != nil {
            let id=UUID();guardedSessionID=id;guardedGate=NFCWriteAuthorizationGate(sessionID:id,deadline:ProcessInfo.processInfo.systemUptime+30)
            DispatchQueue.main.asyncAfter(deadline:.now()+30){[weak self,weak s] in
                guard let self,let s,self.session === s,self.guardedSessionID==id,!self.ending else{return}
                self.revokeGuarded(s,mayHaveWritten:true)
            }
        }else{guardedSessionID=nil;guardedGate=nil}
        s.begin()
    }
    private func finish(_ s:NFCNDEFReaderSession,_ msg:String,ok:Bool=false){
        guard session === s else{return};ending=true;status=msg
        if ok{s.alertMessage=msg;s.invalidate()}else{s.invalidate(errorMessage:msg)}
    }
    @MainActor private func authorized(_ s:NFCNDEFReaderSession,mayHaveWritten:Bool=false)->Bool {
        guard session === s,!ending else{return false}
        guard let gate=guardedGate else{return true} // Existing read/legacy writers retain their own gates.
        guard let check=guardedAuthorization,gate.permits(sessionID:guardedSessionID,now:ProcessInfo.processInfo.systemUptime,identityCurrent:check()) else{revokeGuarded(s,mayHaveWritten:mayHaveWritten);return false}
        return true
    }
    private func revokeGuarded(_ s:NFCNDEFReaderSession,mayHaveWritten:Bool){
        guard session === s,!ending,guardedGate != nil else{return}
        verifiedWriteURL=nil;result=nil
        finish(s,mayHaveWritten ? "Rollenprüfung abgelaufen. NFC nicht als bestätigt anzeigen; denselben Sticker nach frischer Prüfung erneut lesen.":"Rollenprüfung nicht mehr aktuell. Nichts geschrieben.")
    }
    func invalidateGuardedWrite(){if let s=session,hasGuardedWriteSession{revokeGuarded(s,mayHaveWritten:true)}else if guardedGate != nil{verifiedWriteURL=nil;result=nil}}
    private func isZeroLength(_ error:Error)->Bool {
        // Apple documents this exact typed Core NFC error as absence of an NDEF message.
        // Never reinterpret a generic error, missing callback data, or foreign domain as blank.
        guard (error as NSError).domain==NFCErrorDomain,let nfc=error as? NFCReaderError else{return false}
        return nfc.code == .ndefReaderSessionErrorZeroLengthMessage
    }
    private func diagnostic(_ action:String,_ error:Error?)->String {
        guard let err=error else{return action+" – keine eindeutige NDEF-Antwort"}
        let ns=err as NSError
        if ns.domain==NFCErrorDomain,let nfc=err as? NFCReaderError {
            // A stable system error case/code, not userInfo or raw tag diagnostics/UIDs.
            switch nfc.code {
            case .readerSessionInvalidationErrorUserCanceled:return "NFC abgebrochen. Bei Bedarf denselben Tag erneut prüfen."
            case .readerSessionInvalidationErrorSessionTimeout:return "Zeit abgelaufen. Vorgang erneut starten und denselben Tag an die obere iPhone-Kante halten."
            case .readerSessionInvalidationErrorSystemIsBusy:return "NFC ist belegt. Andere Lesesitzung beenden und erneut versuchen."
            case .readerTransceiveErrorTagConnectionLost:return "Kontakt zum Tag verloren. Denselben Tag ruhig halten und erneut lesen."
            default:break
            }
            if nfc.code.rawValue==401 {return "NFC unterbrochen. Tag ruhig an die obere iPhone-Kante halten und erneut versuchen (401). Nichts wird ungeprüft überschrieben."}
            return action+". Tag ruhig halten und erneut versuchen (Code \(nfc.code.rawValue))."
        }
        return action+" – Antwort fehlt. Denselben Tag erneut lesen (Code \(ns.code))"
    }
    private func access(_ state:NFCNDEFStatus)->NDEFTagAccess {
        switch state {
        case .readWrite:return .readWrite
        case .readOnly:return .readOnly
        case .notSupported:return .unsupported
        @unknown default:return .unsupported
        }
    }
    private func evidence(_ message:NFCNDEFMessage?,error:Error?,url:URL?)->NDEFReadEvidence {
        if let error=error {
            return message == nil && isZeroLength(error) ? .verifiedZeroLength:.unreadable
        }
        guard let msg=message else{return .unreadable}
        if let url=url,msg.records.count==1,msg.records.first?.wellKnownTypeURIPayload()==url{return .matchingURI}
        if msg.records.allSatisfy({$0.typeNameFormat == .empty && $0.payload.isEmpty && $0.type.isEmpty && $0.identifier.isEmpty}) {return .standardEmpty}
        return .otherContent
    }
    func readerSession(_ session:NFCNDEFReaderSession,didInvalidateWithError error:Error){
        guard self.session === session else{return}
        if !ending{status=diagnostic("NFC-Sitzung beendet",error)};self.session=nil;placementReadID=nil;writeURL=nil;replacementOldURL=nil;guardedSessionID=nil;guardedGate=nil;guardedAuthorization=nil
    }
    func readerSession(_ session:NFCNDEFReaderSession,didDetectNDEFs messages:[NFCNDEFMessage]){
        guard self.session === session,!ending,writeURL==nil else{return}
        if !messages.isEmpty && messages.allSatisfy({evidence($0,error:nil,url:nil) == .standardEmpty}) {
            finish(session,"NDEF leer; Schreibstatus unbekannt",ok:true);return
        }
        receive(messages,session)
    }
    private func receive(_ messages:[NFCNDEFMessage],_ s:NFCNDEFReaderSession){
        guard messages.count==1,let message=messages.first,message.records.count==1,let record=message.records.first else{
            finish(s,"Kein eindeutiger einzelner NDEF-Inhalt");return
        }
        let text=record.wellKnownTypeURIPayload()?.absoluteString ?? (requireURIRead ? nil:record.wellKnownTypeTextPayload().0)
        guard let text else{finish(s,"Kein unterstützter eindeutiger NDEF-Inhalt");return}
        if let id=placementReadID{placementReadResult=PlacementNFCReadResult(sessionID:id,uri:text)}else{result=text};finish(s,"NFC gelesen",ok:true)
    }
    func readerSession(_ s:NFCNDEFReaderSession,didDetect tags:[NFCNDEFTag]){
        guard !ending else{return}
        guard self.session === s,tags.count==1,let tag=tags.first else {if self.session === s{s.alertMessage="Bitte nur einen Tag anhalten";s.restartPolling()}; return}
        s.connect(to:tag){[weak self] error in
            guard let self=self,self.session === s else{return}
            if let error=error{self.finish(s,self.diagnostic("NFC-Verbindung fehlgeschlagen",error));return}
            tag.queryNDEFStatus{state,capacity,error in
                guard self.session === s,!self.ending else{return}
                if let error=error{self.finish(s,self.diagnostic("NDEF-Status nicht lesbar",error));return}
                let access=self.access(state)
                guard access != .unsupported else{self.finish(s,"Kein unterstützter NDEF-Aufkleber – nichts geschrieben");return}
                tag.readNDEF{message,error in
                    guard self.session === s,!self.ending else{return}
                    let url=self.writeURL
                    let observed=self.evidence(message,error:error,url:url)
                    let action=NDEFPolicy.decide(access:access,evidence:observed,writeRequested:url != nil,rewriteMatching:self.rewriteMatching)
                    let exactOld=self.replacementOldURL.map{old in error==nil && message?.records.count==1 && message?.records.first?.wellKnownTypeURIPayload()==old}==true
                    let verifiedAction:NDEFAction=(url != nil && exactOld && access == .readWrite) ? .rewriteMatching:action
                    switch verifiedAction {
                    case .emptyWritable:self.finish(s,"NFC-Aufkleber leer und beschreibbar",ok:true)
                    case .emptyReadOnly:self.finish(s,"NFC-Aufkleber leer, jedoch schreibgeschützt",ok:true)
                    case .readContent:
                        if let msg=message{self.receive([msg],s)}else{self.finish(s,"NDEF-Inhalt nicht eindeutig")}
                    case .alreadyCorrect:
                        Task { @MainActor in
                            guard self.authorized(s) else{return}
                            self.verifiedWriteURL=url;self.finish(s,access == .readOnly && self.rewriteMatching ? "Tag ist schreibgeschützt, aber die HC-URI stimmt exakt. Geprüft, nicht überschrieben.":"Dieser eigene HC-Tag ist bereits richtig beschriftet. Geprüft; kein erneutes Schreiben nötig.",ok:true)
                        }
                    case .refuse:
                        if observed == .unreadable{self.finish(s,self.diagnostic("Tag nicht eindeutig lesbar; nichts geschrieben",error))}
                        else if self.rewriteMatching && (observed == .standardEmpty || observed == .verifiedZeroLength){self.finish(s,"Tag ist leer. Bitte die normale Funktion NFC prüfen / schreiben verwenden.")}
                        else{self.finish(s,"Dieser Tag enthält andere oder geschützte Daten. Nicht überschrieben. Verwende einen eigenen leeren Tag oder den exakt passenden HC-Tag.")}
                    case .writeBlank,.rewriteMatching:
                        guard let url=url,let payload=NFCNDEFPayload.wellKnownTypeURIPayload(url:url) else{self.finish(s,"Keine bestätigte Träger-URL; nichts geschrieben");return}
                        let new=NFCNDEFMessage(records:[payload])
                        guard capacity>0,new.length<=capacity else{self.finish(s,"Aufkleber hat zu wenig Speicher");return}
                        Task { @MainActor in
                            // No await or queue hop between the exact authorization and the physical write.
                            guard self.authorized(s) else{return}
                            tag.writeNDEF(new){error in
                                Task { @MainActor in
                                    guard self.authorized(s,mayHaveWritten:true) else{return}
                                    if let error=error{self.finish(s,self.diagnostic("NFC-Schreibvorgang fehlgeschlagen",error));return}
                                    tag.readNDEF{check,error in
                                        Task { @MainActor in
                                            guard self.authorized(s,mayHaveWritten:true) else{return}
                                            if error==nil,check?.records.count==1,check?.records.first?.wellKnownTypeURIPayload()==url{self.verifiedWriteURL=url;self.finish(s,"Eigener NFC geschrieben und geprüft",ok:true)}
                                            else{self.finish(s,self.diagnostic("Schreibkontrolle fehlgeschlagen; erneut lesen",error))}
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
