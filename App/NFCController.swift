import Foundation
import CoreNFC
import Combine

final class NFCController: NSObject, ObservableObject, NFCNDEFReaderSessionDelegate {
    static var available: Bool { NFCNDEFReaderSession.readingAvailable }
    @Published private(set) var status = "Bereit"
    @Published private(set) var result: String?
    private var session:NFCNDEFReaderSession?
    private var writeURL:URL?
    private var ending=false
    func read(){start(nil)}
    func write(_ url:URL){start(url)}
    func cancel(){session?.invalidate();session=nil;writeURL=nil;result=nil}
    private func start(_ url:URL?){
        guard Self.available, session==nil else {status="NFC nicht verfügbar oder bereits aktiv";return}
        ending=false;result=nil;writeURL=url
        let s=NFCNDEFReaderSession(delegate:self, queue:DispatchQueue.main,invalidateAfterFirstRead:false)
        s.alertMessage=url == nil ? "NFC-Aufkleber an das iPhone halten":"Nur den eigenen leeren Aufkleber anhalten"
        session=s;s.begin()
    }
    private func finish(_ s:NFCNDEFReaderSession,_ msg:String,ok:Bool=false){
        guard session === s else{return};ending=true;status=msg
        if ok{s.alertMessage=msg;s.invalidate()}else{s.invalidate(errorMessage:msg)}
    }
    func readerSession(_ session:NFCNDEFReaderSession,didInvalidateWithError error:Error){
        guard self.session === session else{return}
        if !ending{status=error.localizedDescription};self.session=nil;writeURL=nil
    }
    func readerSession(_ session:NFCNDEFReaderSession,didDetectNDEFs messages:[NFCNDEFMessage]){
        guard self.session === session,writeURL==nil else{return}
        receive(messages,session)
    }
    private func receive(_ messages:[NFCNDEFMessage],_ s:NFCNDEFReaderSession){
        let texts=messages.flatMap{$0.records}.compactMap{record -> String? in
            if let u=record.wellKnownTypeURIPayload(){return u.absoluteString}
            return record.wellKnownTypeTextPayload().0
        }
        guard texts.count==1,let text=texts.first else{finish(s,"Kein eindeutiger NDEF-Inhalt");return}
        result=text;finish(s,"NFC gelesen",ok:true)
    }
    func readerSession(_ s:NFCNDEFReaderSession,didDetect tags:[NFCNDEFTag]){
        guard self.session === s,tags.count==1,let tag=tags.first else {if self.session === s{s.alertMessage="Bitte nur einen Tag anhalten";s.restartPolling()}; return}
        s.connect(to:tag){[weak self] error in
            guard let self=self,self.session === s else{return}
            if let error=error{self.finish(s,error.localizedDescription);return}
            tag.queryNDEFStatus{state,capacity,error in
                guard self.session === s else{return}
                guard error==nil,state != .notSupported else{self.finish(s,"Kein unterstützter NDEF-Aufkleber");return}
                tag.readNDEF{message,error in
                    guard self.session === s else{return}
                    guard error==nil,let message=message else{self.finish(s,"Tag nicht eindeutig lesbar; nichts geschrieben");return}
                    guard let url=self.writeURL else{self.receive([message],s);return}
                    if message.records.count==1,message.records[0].wellKnownTypeURIPayload()==url{self.finish(s,"Dieser Aufkleber ist bereits richtig beschriftet",ok:true);return}
                    // Only a standard empty record or no records qualifies. Any other data is protected.
                    guard state == .readWrite,message.records.allSatisfy({$0.typeNameFormat == .empty && $0.payload.isEmpty && $0.type.isEmpty && $0.identifier.isEmpty}),
                          let payload=NFCNDEFPayload.wellKnownTypeURIPayload(url:url) else{self.finish(s,"Fremder oder geschützter Tag – nichts geschrieben");return}
                    let new=NFCNDEFMessage(records:[payload])
                    guard new.length<=capacity else{self.finish(s,"Aufkleber hat zu wenig Speicher");return}
                    tag.writeNDEF(new){error in
                        guard self.session === s else{return}
                        if let error=error{self.finish(s,error.localizedDescription);return}
                        tag.readNDEF{check,error in
                            guard self.session === s else{return}
                            if error==nil,check?.records.count==1,check?.records.first?.wellKnownTypeURIPayload()==url{self.finish(s,"Eigener NFC geschrieben und geprüft",ok:true)}
                            else{self.finish(s,"Schreibkontrolle fehlgeschlagen; erneut lesen")}
                        }
                    }
                }
            }
        }
    }
}
