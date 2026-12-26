import Foundation

/// Exact read-only projection of an existing HC and its current physical role.
public struct ExistingBoundLabel:Equatable {
    public let carrierID:String
    public let spoolID:Int
    public let epoch:Int
    public let active:Bool
    public let canonicalURL:String
}
/// Immutable local proof of the specific manual lookup, not evidence that the label was camera scanned.
public struct ManualPoolClaimBinding:Equatable {
    public let serverID:String,carrierID:String,rowIdentity:String,batchID:String,canonicalURL:URL
    public let spoolID:Int,ordinal:Int
    public static func make(serverID:String,spoolID:Int,rowIdentity:String,raw:String,endpoint:ServerEndpoint,state:CarrierState)->ManualPoolClaimBinding? {
        guard UUID(uuidString:serverID) != nil,spoolID>0,rowIdentity.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              let url=PlacementPolicy.manualReservedLabel(raw,endpoint:endpoint,state:state),case .carrier(let ref)=endpoint.classify(url.absoluteString),
              let row=state.labelPool?.first(where:{$0.id==ref}) else{return nil}
        return ManualPoolClaimBinding(serverID:serverID,carrierID:ref,rowIdentity:rowIdentity,batchID:row.batchID,canonicalURL:url,spoolID:spoolID,ordinal:row.ordinal)
    }
    public func matches(serverID:String?,spoolID:Int,rowIdentity:String?,endpoint:ServerEndpoint,state:CarrierState)->Bool {
        guard self.serverID==serverID,self.spoolID==spoolID,self.rowIdentity==rowIdentity else{return false}
        return Self.make(serverID:self.serverID,spoolID:spoolID,rowIdentity:self.rowIdentity,raw:carrierID,endpoint:endpoint,state:state)==self
    }
}
/// A read-only recommendation for the next existing protected workflow; never grants permission to mutate.
public enum GuidedRoleRoute:Equatable {
    case pendingLabel,pendingCarrier,pendingOther,protectedOriginal,packagingFoil,inactiveCarrier,activeCarrier,unbound,refillPack,locationOnly,held
}
public enum GuidedRolePolicy {
    public static func classify(fresh:Bool,stock:[Spool],spoolID:Int,endpoint:ServerEndpoint,slots:SlotState?,carriers:CarrierState?,pendingLabel:Bool,pendingCarrier:Bool,pendingOther:Bool)->GuidedRoleRoute {
        guard fresh,stock.filter({$0.id==spoolID && $0.archived != true}).count==1,let slots,slots.fixture==false,slots.errors==[] else{return .held}
        let rows=(slots.rows ?? []).filter{$0.id==spoolID}
        guard rows.count==1,let row=rows.first,!row.archived else{return .held}
        if row.rfidProtected || row.nativeBambuTagged==true{return .protectedOriginal}
        if pendingOther{return .pendingOther}
        if pendingLabel{return .pendingLabel}
        if pendingCarrier{return .pendingCarrier}
        guard let carriers,carriers.canPilot else{return .held}
        let holders=carriers.carriers.filter{$0.currentFillID==spoolID}
        if !holders.isEmpty{
            guard holders.count==1,let c=holders.first,row.carrierID==c.id,row.carrierActive==c.active,let u=endpoint.carrierURL(c.id),
                  PlacementPolicy.exactBoundLabel(raw:u.absoluteString,endpoint:endpoint,stock:stock,state:carriers)?.spoolID==spoolID else{return .held}
            if c.active{return .activeCarrier}
            return c.isPackagingFoil ? .packagingFoil:.inactiveCarrier
        }
        let packs=carriers.packs.filter{$0.fillID==spoolID && $0.state=="ready"}
        if !packs.isEmpty{
            guard packs.count==1,row.carrierID==nil,let p=packs.first,let u=endpoint.packURL(p.id),RollInfoPolicy.resolve(u.absoluteString,endpoint:endpoint,stock:stock,carriers:carriers) == .pack(p.id,spoolID,false) else{return .held}
            return .refillPack
        }
        if row.carrierID==nil,row.localManualSlot==nil,row.manualBambuSlot==nil,PlacementPolicy.verifiedWithoutCarrier(state:carriers,stock:stock,spoolID:spoolID) && PlacementPolicy.offerExistingLabel(state:carriers,spoolID:spoolID){return .unbound}
        if row.localManualSlot != nil || row.manualBambuSlot != nil{return .locationOnly}
        return .held
    }
}
/// Volatile evidence from a camera scan only after explicit physical placement.
public enum AttachedQRSurface:Equatable {case foil,direct}
public struct InitialAttachedQRProof:Equatable {
    public let origin:String,serverID:String,rowIdentity:String,carrierID:String
    public let spoolID:Int,url:URL,surface:AttachedQRSurface,capturedAt:TimeInterval
    public init(origin:String,serverID:String,rowIdentity:String,carrierID:String,spoolID:Int,url:URL,surface:AttachedQRSurface,capturedAt:TimeInterval){
        self.origin=origin;self.serverID=serverID;self.rowIdentity=rowIdentity;self.carrierID=carrierID;self.spoolID=spoolID;self.url=url;self.surface=surface;self.capturedAt=capturedAt
    }
    public func matches(origin:String,serverID:String?,rowIdentity:String?,bound:ExistingBoundLabel?,surface:AttachedQRSurface,now:TimeInterval,fresh:Bool,foreground:Bool,pending:Bool)->Bool {
        guard fresh,foreground,!pending,now.isFinite,capturedAt.isFinite,now>=capturedAt,now-capturedAt<=90,
              self.origin==origin,self.serverID==serverID,self.rowIdentity==rowIdentity,self.surface==surface,
              let bound,bound.carrierID==carrierID,bound.spoolID==spoolID,bound.epoch==1,!bound.active,bound.canonicalURL==url.absoluteString else{return false}
        return true
    }
}
/// Post-storage presentation only; never authorizes a carrier, tag, or location mutation.
public enum GuidedShelfLabelDecision:Equatable {
    case qr,attachment,foil,active,refill,finish,hold
    public static func resolve(verified:Bool,route:GuidedRoleRoute,qrDeferred:Bool,attachmentFinished:Bool=false)->Self {
        guard verified else{return .hold}
        switch route {
        case .unbound:return qrDeferred ? .finish:.qr
        case .inactiveCarrier:return .attachment
        case .packagingFoil:return .foil
        case .activeCarrier:return attachmentFinished ? .finish:.active
        case .refillPack:return .refill
        default:return .hold
        }
    }
}
/// Guided assignment only projects existing identities and the same exact legacy SlotOperation gates.
public enum PlacementPolicy {
    public static func resolvedSpool(_ scan:ScanValue,stock:[Spool],carriers:CarrierState?)->Int? {
        let id:Int?
        switch scan {
        case .spool(let sid):id=sid
        case .carrier(let ref):id=carriers?.carriers.first(where:{$0.id==ref})?.currentFillID
        case .pack,.product,.unrecognized:id=nil
        }
        guard let id=id,stock.contains(where:{$0.id==id && $0.archived != true}) else{return nil};return id
    }
    public static func exactBoundLabel(raw:String,endpoint:ServerEndpoint,stock:[Spool],state:CarrierState)->ExistingBoundLabel? {
        guard state.canPilot,case .carrier(let ref,let id,let active)=RollInfoPolicy.resolve(raw,endpoint:endpoint,stock:stock,carriers:state),
              let canonical=endpoint.carrierURL(ref),raw==canonical.absoluteString else{return nil}
        let carriers=state.carriers.filter{$0.id==ref}
        let rows=(state.rows ?? []).filter{$0.id==id}
        guard carriers.count==1,let carrier=carriers.first,carrier.currentFillID==id,carrier.epoch>0,carrier.active==active,
              rows.count==1,let row=rows.first,!row.archived,row.carrierID==ref,row.carrierActive==active else{return nil}
        return ExistingBoundLabel(carrierID:ref,spoolID:id,epoch:carrier.epoch,active:active,canonicalURL:canonical.absoluteString)
    }
    /// Typed lookup may identify only one exact, still-free server reservation; it is not camera evidence.
    public static func manualReservedLabel(_ raw:String,endpoint:ServerEndpoint,state:CarrierState)->URL? {
        let v=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard state.poolAvailable,case .carrier(let ref)=endpoint.classify(v),let u=endpoint.carrierURL(ref),
              v.uppercased()==ref || v==u.absoluteString,
              !state.carriers.contains(where:{$0.id==ref}) else{return nil}
        let hits=(state.labelPool ?? []).filter{$0.id==ref}
        guard hits.count==1,let row=hits.first,row.state=="reserved",row.claimedFillID==nil,row.exactURL(endpoint)==u else{return nil}
        return u
    }
    public static func permitsNoCarrierShelf(fresh:Bool,busy:Bool,pending:Bool,state:CarrierState?,stock:[Spool],spoolID:Int)->Bool{
        fresh && !busy && !pending && verifiedWithoutCarrier(state:state,stock:stock,spoolID:spoolID)
    }
    public static func verifiedWithoutCarrier(state:CarrierState?,stock:[Spool],spoolID:Int)->Bool {
        guard let state,state.canPilot,stock.filter({$0.id==spoolID && $0.archived != true}).count==1 else{return false}
        let rows=(state.rows ?? []).filter{$0.id==spoolID}
        guard rows.count==1,let row=rows.first,row.eligible,row.nativeBambuTagged != true,row.carrierID==nil,row.carrierActive != true,
              row.localManualSlot==nil,row.manualBambuSlot==nil,row.packageForm != "refill",
              row.nativeDBProjectionStatus==nil || row.nativeDBProjectionStatus=="OFF" else{return false}
        return !state.carriers.contains(where:{$0.currentFillID==spoolID || $0.history?.contains(where:{$0.fillID==spoolID})==true}) &&
            !state.packs.contains(where:{$0.fillID==spoolID})
    }
    public static func offerExistingLabel(state:CarrierState?,spoolID:Int)->Bool {
        guard spoolID>0 else{return false}
        guard let state else{return true} // Missing snapshot: show guided read-only check, never claim.
        if state.carriers.contains(where:{$0.currentFillID==spoolID || $0.history?.contains(where:{$0.fillID==spoolID})==true}) ||
           state.packs.contains(where:{$0.fillID==spoolID}){return false}
        guard let rows=state.rows else{return true}
        let matches=rows.filter{$0.id==spoolID}
        guard !matches.isEmpty else{return true}
        guard matches.count==1,let row=matches.first else{return false}
        return row.eligible && row.nativeBambuTagged != true && row.carrierID==nil &&
            row.localManualSlot==nil && row.manualBambuSlot==nil && row.packageForm != "refill" && row.carrierAssignBlocked != true
    }
    public static func exactPendingClaim(_ jobs:[PendingPool],origin:String,serverID:String?,carrierID:String,spoolID:Int?)->PendingPool? {
        guard jobs.count==1,let job=jobs.first,job.origin==origin,sameServerBinding(expected:job.serverID,current:serverID),
              job.operation.valid,job.operation.action == .claimCarrier,job.operation.carrierRef==carrierID,
              let fill=job.operation.fillID,fill>0,(spoolID==nil || spoolID==fill) else{return nil}
        return job
    }
    public static func sameServerBinding(expected:String?,current:String?)->Bool {
        guard let expected,UUID(uuidString:expected) != nil else{return false}
        return expected==current
    }
    public static func boundMatchesSelection(boundFillID:Int,preferredSpoolID:Int?,selectedSpoolID:Int?)->Bool {
        boundFillID>0 && (preferredSpoolID==nil || preferredSpoolID==boundFillID) &&
           (selectedSpoolID==nil || selectedSpoolID==boundFillID)
    }
    public static func currentLocalSlot(state:SlotState,spoolID:Int)->Slot? {
        guard let row=state.rows?.first(where:{$0.id==spoolID}),row.eligible,row.manualBambuSlot==nil,let local=row.localManualSlot else{return nil}
        return state.slots.first(where:{$0.slot==local && $0.printerID==1 && $0.protected==false && $0.status=="LOCAL_CONFIRMED" && $0.spoolID==spoolID})
    }
    public static func eligibleTargets(state:SlotState,spoolID:Int)->[Slot] {
        guard let row=state.rows?.first(where:{$0.id==spoolID}),row.assignable,!state.slots.contains(where:{$0.spoolID==spoolID}) else{return []}
        return state.slots.filter{slot in
            slot.printerID==1 && slot.spoolID==nil && slot.protected==false && SlotOperation.make(state:state,reference:row.reference,spoolID:spoolID,slot:slot.slot,action:.assign) != nil
        }
    }
    public static func shelfAllowed(row:SlotRow?,mobile:MobileRow?,reportedPlacement:Bool,pending:Bool)->Bool {
        guard !reportedPlacement,!pending,let row=row,row.eligible,row.localManualSlot==nil,row.manualBambuSlot==nil,let mobile=mobile,mobile.spoolID==row.id,mobile.allows(.location) else{return false}
        // Current HC may be inactive (foil) or active; the server's field-specific CAS grants only storage.
        return true
    }
    public static func ordinaryShelf(_ value:String)->Bool {
        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed==value && MobileEditOperation.validValue(value,field:.location) && !value.localizedCaseInsensitiveContains("Externe Zufuhr") && !value.localizedCaseInsensitiveContains("External") && !["A1","A2","A3","A4"].contains(value.uppercased())
    }
}

/// One visible primary action. A missing pilot URL is never proof of a different role.
public enum CarrierFinishRoute: Equatable {
    case changed, waiting, refresh, recovery, storage, issue, attachment, restricted

    public static func resolve(changed:Bool, busy:Bool, verified:Bool, ownPending:Bool,
                               active:Bool?, permitted:Bool)->Self {
        if changed {return .changed}
        if busy {return .waiting}
        guard verified else{return .refresh}
        if ownPending {return .recovery}
        if active==true {return .storage}
        guard permitted else{return .restricted}
        return active==nil ? .issue : .attachment
    }
}

/// Completion UI never substitutes an inferred or stale identity for fresh readback.
public enum GuidedFinishPolicy {
    /// A chooser reopened for an existing carrier must never act on a different server, epoch or fill.
    public static func existingIdentityMatches(expectedServerID:String?,expectedCarrierID:String?,expectedEpoch:Int?,expectedFillID:Int,currentServerID:String?,currentCarrier:Carrier?)->Bool {
        guard let id=expectedCarrierID else{return expectedServerID==nil && expectedEpoch==nil}
        guard let sid=expectedServerID,let epoch=expectedEpoch,let current=currentCarrier else{return false}
        return currentServerID==sid && current.id==id && current.epoch==epoch && current.currentFillID==expectedFillID
    }
    /// Local NFC write/readback merely unlocks final attachment verification; it cannot activate a carrier.
    public static func canAdvanceVerifiedWrite(value:URL,expected:URL?,currentURL:URL?,foreground:Bool,attached:Bool,expectedServerID:String?,expectedCarrierID:String?,expectedEpoch:Int?,fillID:Int,currentServerID:String?,carrier:Carrier?)->Bool {
        foreground && attached && value==expected && currentURL==value && expectedCarrierID != nil && carrier?.active==false && existingIdentityMatches(expectedServerID:expectedServerID,expectedCarrierID:expectedCarrierID,expectedEpoch:expectedEpoch,expectedFillID:fillID,currentServerID:currentServerID,currentCarrier:carrier)
    }
    public static func exactAttachment(raw:String,expected:URL,current:URL?,attached:Bool)->Bool {
        attached && current==expected && raw==expected.absoluteString
    }
    /// On sealed foil only a camera scan of this exact preprinted QR is evidence; never NFC or activation.
    public static func temporaryFoilQRVerified(raw:String,expected:URL,current:URL?,packaged:Bool,active:Bool,cameraEvidence:Bool)->Bool {
        packaged && !active && cameraEvidence && exactAttachment(raw:raw,expected:expected,current:current,attached:true)
    }
    public static func slotVerified(fresh:Bool,state:SlotState?,spoolID:Int,slot:String)->Bool {
        guard fresh,let state=state else{return false}
        return PlacementPolicy.currentLocalSlot(state:state,spoolID:spoolID)?.slot==slot
    }
    public static func shelfVerified(fresh:Bool,reportedPlacement:Bool,eligible:Bool,pending:Bool,stockLocation:String?,mobileLocation:String?,expected:String)->Bool {
        fresh && !reportedPlacement && eligible && !pending && PlacementPolicy.ordinaryShelf(expected) && stockLocation==expected && mobileLocation==expected
    }
}

/// Read-only identity resolution: product barcodes never select a physical roll.
public enum RollInfoIdentity:Equatable {
    case spool(Int),carrier(String,Int,Bool),freeCarrier(String),pack(String,Int,Bool),unknown
}
public enum RollInfoPolicy {
    private static func exactCarrier(_ c:Carrier,_ ep:ServerEndpoint)->Bool {
        guard let u=ep.carrierURL(c.id) else{return false}
        return c.label?.kind=="carrier" && c.label?.labelID==c.id && c.label?.url==u.absoluteString && c.label?.nfcURL==u.absoluteString
    }
    public static func resolve(_ raw:String,endpoint:ServerEndpoint,stock:[Spool],carriers:CarrierState?)->RollInfoIdentity {
        func validStock(_ id:Int)->Bool {stock.filter{$0.id==id && $0.archived != true}.count==1}
        switch endpoint.classify(raw) {
        case .spool(let id):return validStock(id) ? .spool(id):.unknown
        case .carrier(let ref):
            let matches=carriers?.carriers.filter{$0.id==ref} ?? []
            let pool=carriers?.labelPool?.filter{$0.id==ref} ?? []
            guard matches.count<=1,pool.count<=1 else{return .unknown}
            if let c=matches.first,exactCarrier(c,endpoint),validStock(c.currentFillID),pool.first.map({row in row.state=="claimed" && (row.claimedFillID==c.currentFillID || c.history?.contains(where:{entry in entry.fillID==row.claimedFillID})==true) && row.exactURL(endpoint) != nil}) ?? true {return .carrier(ref,c.currentFillID,c.active)}
            if matches.isEmpty,let p=pool.first,p.state=="reserved",p.claimedFillID==nil,p.exactURL(endpoint) != nil{return .freeCarrier(ref)}
            return .unknown
        case .pack(let ref):
            let matches=carriers?.packs.filter{$0.id==ref} ?? []
            guard matches.count==1,let p=matches.first,let u=endpoint.packURL(ref),p.label?.kind=="pack",p.label?.labelID==ref,p.label?.url==u.absoluteString,p.label?.nfcURL==nil,validStock(p.fillID) else{return .unknown}
            if p.state=="ready",p.consumedCarrier==nil,p.consumedEpoch==nil{return .pack(ref,p.fillID,false)}
            if p.state=="consumed",let hc=p.consumedCarrier,ServerEndpoint.validCarrier(hc),p.consumedEpoch.map({$0>0})==true{return .pack(ref,p.fillID,true)}
            return .unknown
        default:return .unknown
        }
    }
    public static func weightDescription(_ spool:Spool)->String {
        guard let g=spool.remainingWeight,g.isFinite,g>=0 else{return "Restgewicht unbekannt"}
        let prefix:String
        switch spool.extra?.decodedRemainingProvenance {
        case "user_estimate":prefix="Geschätzter Rest"
        case "measured_net":prefix="Bestand (Basis: gemessenes Netto)"
        case "label_nominal":prefix="Bestand (Etikett-Nennwert als Ausgangspunkt)"
        default:prefix="Erfasster Rest (Mess-/Schätzquelle unbekannt)"
        }
        return prefix+": "+String(format:"%.0f g",g)
    }
}

/// An original Bambu fill receives only a local HL alias, never a new HC identity.
public enum BambuAliasPolicy {
    public static func label(endpoint:ServerEndpoint,stock:[Spool],state:SlotState?,spoolID:Int,fresh:Bool,reviewConfirmed:Bool=false)->BatchLabel? {
        guard fresh,let state=state,state.fixture==false,state.errors==[],spoolID>0 else{return nil}
        let matches=stock.filter{$0.id==spoolID && $0.archived != true}
        let rows=state.rows?.filter{$0.id==spoolID} ?? []
        guard matches.count==1,let spool=matches.first,rows.count==1,let row=rows.first,row.hlID==spool.hl,!row.archived,row.rfidProtected,row.carrierID==nil,row.localManualSlot==nil else{return nil}
        let observedOriginal=state.slots.contains{$0.printerID != 1 && ["A1","A2","A3","A4"].contains($0.slot) && $0.spoolID==spoolID && $0.protected==true}
        guard row.nativeBambuTagged==true || observedOriginal || reviewConfirmed else{return nil}
        guard spool.filament?.vendor?.name?.caseInsensitiveCompare("Bambu Lab") == .orderedSame || spool.filament?.vendor?.name?.caseInsensitiveCompare("Bambu") == .orderedSame else{return nil}
        let url=endpoint.url("/spool/show/"+String(spoolID))
        guard endpoint.classify(url.absoluteString) == .spool(spoolID) else{return nil}
        return BatchLabel(id:spool.hl,url:url,spoolID:spoolID,kind:"HL")
    }
    public static func exactReadback(_ raw:String,label:BatchLabel,current:BatchLabel?)->Bool {
        label.kind=="HL" && current==label && raw==label.url.absoluteString
    }
}

/// Volatile camera context. Never serialized as a claim or activation.
public struct DeferredLabelScan:Equatable {
    public let raw:String,origin:String,serverID:String
    public let spoolID:Int
    public let rowIdentity:String,carrierID:String
    public let epoch:Int?,fill:Int?
    public func matches(origin:String,serverID:String,spoolID:Int,rowIdentity:String?,carriers:[Carrier])->Bool{
        guard self.origin==origin,self.serverID==serverID,self.spoolID==spoolID,self.rowIdentity==rowIdentity,
              let ep=ServerEndpoint(origin),ep.carrierURL(carrierID)?.absoluteString==raw else{return false}
        let found=carriers.filter{$0.id==carrierID}
        guard found.count<=1 else{return false}
        if let epoch,let fill{return epoch>0 && found.first?.epoch==epoch && found.first?.currentFillID==fill}
        return epoch==nil && fill==nil && (found.isEmpty || (found.first?.currentFillID==spoolID && (found.first?.epoch ?? 0)>0))
    }
}


/// A successful shelf readback carried into a local optional-label round trip. It is not a new edit or proof of current location.
public struct GuidedShelfReturn:Equatable {
    public let origin:String,serverID:String
    public let spoolID:Int
    public let rowIdentity:String,location:String
    public init(origin:String,serverID:String,spoolID:Int,rowIdentity:String,location:String){self.origin=origin;self.serverID=serverID;self.spoolID=spoolID;self.rowIdentity=rowIdentity;self.location=location}
    public func matches(origin:String,serverID:String?,spoolID:Int,rowIdentity:String?)->Bool {
        self.origin==origin && self.serverID==serverID && self.spoolID==spoolID && self.rowIdentity==rowIdentity && PlacementPolicy.ordinaryShelf(location)
    }
}
/// A local NFC session is tied to an already active legacy carrier and exact physical stock row.
public struct GuidedActiveNFCIdentity:Equatable {
    public let origin:String,serverID:String,rowIdentity:String,carrierID:String
    public let spoolID:Int,epoch:Int
    public let url:URL
    public init(origin:String,serverID:String,rowIdentity:String,carrierID:String,spoolID:Int,epoch:Int,url:URL){self.origin=origin;self.serverID=serverID;self.rowIdentity=rowIdentity;self.carrierID=carrierID;self.spoolID=spoolID;self.epoch=epoch;self.url=url}
}


/// The exact permanent QR always offers the optional NFC decision; the pre-unpack foil branch never calls this policy.
public enum GuidedPermanentReadNext:Equatable {
    case offerNFC,activate,hold
    public static func resolve(cameraEvidence:Bool,packaged:Bool,verifiedQR:Bool)->Self {
        if cameraEvidence{return .offerNFC}
        if packaged && !verifiedQR{return .hold}
        return .activate
    }
}
