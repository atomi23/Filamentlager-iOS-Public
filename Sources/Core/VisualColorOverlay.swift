import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let visualColorSchema="mobile-filament-visual-color-v1"
private let visualColorProvenance="USER_SELECTED_VISUAL_APPROXIMATION"
private func visualHash(_ value:String)->Bool {value.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil}
private func nativeColorValueValid(_ value:String?)->Bool {value.map{!$0.isEmpty && $0.count<=256} ?? true}

public struct VisualColorCapability:Decodable,Equatable {
    public let schema:String,serverID:String,enabled:Bool,fixtureOnly:Bool,visualOnly:Bool,paletteMax:Int,nativeColorChanged:Bool
    enum CodingKeys:String,CodingKey{case schema,enabled;case serverID="server_id",fixtureOnly="fixture_only",visualOnly="visual_only",paletteMax="palette_max",nativeColorChanged="native_color_changed"}
    public func permits(serverID:String)->Bool {schema==visualColorSchema && self.serverID==serverID && UUID(uuidString:serverID) != nil && enabled && !fixtureOnly && visualOnly && paletteMax==6 && nativeColorChanged==false}
}
public struct VisualColorChoice:Codable,Equatable {
    public let primaryHex:String,orderedPaletteHexes:[String]
    public init(primaryHex:String,orderedPaletteHexes:[String]){self.primaryHex=primaryHex;self.orderedPaletteHexes=orderedPaletteHexes}
    enum CodingKeys:String,CodingKey{case primaryHex="primary_hex",orderedPaletteHexes="ordered_palette_hexes"}
    public static func hexValid(_ value:String)->Bool{value.range(of:#"^[0-9A-F]{6}$"#,options:.regularExpression) != nil}
    public var valid:Bool {Self.hexValid(primaryHex) && (orderedPaletteHexes.isEmpty || ((2...6).contains(orderedPaletteHexes.count) && orderedPaletteHexes.contains(primaryHex))) && orderedPaletteHexes.allSatisfy(Self.hexValid) && Set(orderedPaletteHexes).count==orderedPaletteHexes.count}
    public var displayHexes:[String]{guard valid else{return []};return orderedPaletteHexes.isEmpty ? [primaryHex]:orderedPaletteHexes}
}
public struct VisualColorSnapshot:Decodable,Equatable {
    public let schema:String,serverID:String,productID:Int,spoolID:Int,productIdentity:String,spoolRowIdentity:String,bindingIdentity:String?,eligible:Bool,reason:String?
    public let nativeColorHex:String?,nativeMultiColorHexes:String?,expectedNativeColorHex:String?,expectedNativeMultiColorHexes:String?
    public let visual:VisualColorChoice?,provenance:String?,expectedVisualRevision:String?,snapshotToken:String?,visualOnly:Bool,nativeColorChanged:Bool,fixtureOnly:Bool
    enum CodingKeys:String,CodingKey{case schema,eligible,reason,visual,provenance;case serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity",bindingIdentity="binding_identity",nativeColorHex="native_color_hex",nativeMultiColorHexes="native_multi_color_hexes",expectedNativeColorHex="expected_native_color_hex",expectedNativeMultiColorHexes="expected_native_multi_color_hexes",expectedVisualRevision="expected_visual_revision",snapshotToken="snapshot_token",visualOnly="visual_only",nativeColorChanged="native_color_changed",fixtureOnly="fixture_only"}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        // Missing nullable authority keys are malformed, not equivalent to explicit JSON null.
        guard [CodingKeys.bindingIdentity,.reason,.nativeColorHex,.nativeMultiColorHexes,.expectedNativeColorHex,.expectedNativeMultiColorHexes,.visual,.provenance,.expectedVisualRevision,.snapshotToken].allSatisfy({c.contains($0)}) else{throw APIError.invalidData}
        schema=try c.decode(String.self,forKey:.schema);serverID=try c.decode(String.self,forKey:.serverID);productID=try c.decode(Int.self,forKey:.productID);spoolID=try c.decode(Int.self,forKey:.spoolID);productIdentity=try c.decode(String.self,forKey:.productIdentity);spoolRowIdentity=try c.decode(String.self,forKey:.spoolRowIdentity)
        bindingIdentity=try c.decodeIfPresent(String.self,forKey:.bindingIdentity);eligible=try c.decode(Bool.self,forKey:.eligible);reason=try c.decodeIfPresent(String.self,forKey:.reason)
        nativeColorHex=try c.decodeIfPresent(String.self,forKey:.nativeColorHex);nativeMultiColorHexes=try c.decodeIfPresent(String.self,forKey:.nativeMultiColorHexes);expectedNativeColorHex=try c.decodeIfPresent(String.self,forKey:.expectedNativeColorHex);expectedNativeMultiColorHexes=try c.decodeIfPresent(String.self,forKey:.expectedNativeMultiColorHexes)
        visual=try c.decodeIfPresent(VisualColorChoice.self,forKey:.visual);provenance=try c.decodeIfPresent(String.self,forKey:.provenance);expectedVisualRevision=try c.decodeIfPresent(String.self,forKey:.expectedVisualRevision);snapshotToken=try c.decodeIfPresent(String.self,forKey:.snapshotToken);visualOnly=try c.decode(Bool.self,forKey:.visualOnly);nativeColorChanged=try c.decode(Bool.self,forKey:.nativeColorChanged);fixtureOnly=try c.decode(Bool.self,forKey:.fixtureOnly)
    }
    public var eligibleValid:Bool {
        guard schema==visualColorSchema,UUID(uuidString:serverID) != nil,productID>0,spoolID>0,visualHash(productIdentity),visualHash(spoolRowIdentity),let bindingIdentity,visualHash(bindingIdentity),let snapshotToken,visualHash(snapshotToken),eligible,reason==nil,!fixtureOnly,visualOnly,nativeColorChanged==false,nativeColorValueValid(nativeColorHex),nativeColorValueValid(nativeMultiColorHexes),nativeColorHex==expectedNativeColorHex,nativeMultiColorHexes==expectedNativeMultiColorHexes else{return false}
        if let visual=visual{return visual.valid && provenance==visualColorProvenance && expectedVisualRevision.map(visualHash)==true}
        return provenance==nil && expectedVisualRevision==nil
    }
}
public extension VisualColorSnapshot {
    // A replacement read may have a new token. It must not silently rebase a
    // user-entered draft onto a different physical role, product or visual revision.
    func sameVisualEditState(as other:Self)->Bool {
        eligibleValid && other.eligibleValid && serverID==other.serverID && productID==other.productID && spoolID==other.spoolID &&
        productIdentity==other.productIdentity && spoolRowIdentity==other.spoolRowIdentity && bindingIdentity==other.bindingIdentity &&
        nativeColorHex==other.nativeColorHex && nativeMultiColorHexes==other.nativeMultiColorHexes &&
        expectedVisualRevision==other.expectedVisualRevision && visual==other.visual && provenance==other.provenance
    }
}
public struct VisualColorOperation:Codable,Equatable {
    public let operationID:String,serverID:String,productID:Int,spoolID:Int,productIdentity:String,spoolRowIdentity:String,bindingIdentity:String,snapshotToken:String,expectedVisualRevision:String?,expectedNativeColorHex:String?,expectedNativeMultiColorHexes:String?,confirmedVisualOnly:Bool,visual:VisualColorChoice
    enum CodingKeys:String,CodingKey{case visual;case operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity",bindingIdentity="binding_identity",snapshotToken="snapshot_token",expectedVisualRevision="expected_visual_revision",expectedNativeColorHex="expected_native_color_hex",expectedNativeMultiColorHexes="expected_native_multi_color_hexes",confirmedVisualOnly="confirmed_visual_only"}
    private init(operationID:String,serverID:String,productID:Int,spoolID:Int,productIdentity:String,spoolRowIdentity:String,bindingIdentity:String,snapshotToken:String,expectedVisualRevision:String?,expectedNativeColorHex:String?,expectedNativeMultiColorHexes:String?,confirmedVisualOnly:Bool,visual:VisualColorChoice){self.operationID=operationID;self.serverID=serverID;self.productID=productID;self.spoolID=spoolID;self.productIdentity=productIdentity;self.spoolRowIdentity=spoolRowIdentity;self.bindingIdentity=bindingIdentity;self.snapshotToken=snapshotToken;self.expectedVisualRevision=expectedVisualRevision;self.expectedNativeColorHex=expectedNativeColorHex;self.expectedNativeMultiColorHexes=expectedNativeMultiColorHexes;self.confirmedVisualOnly=confirmedVisualOnly;self.visual=visual}
    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        guard [CodingKeys.expectedVisualRevision,.expectedNativeColorHex,.expectedNativeMultiColorHexes].allSatisfy({c.contains($0)}) else{throw APIError.invalidData}
        operationID=try c.decode(String.self,forKey:.operationID);serverID=try c.decode(String.self,forKey:.serverID);productID=try c.decode(Int.self,forKey:.productID);spoolID=try c.decode(Int.self,forKey:.spoolID);productIdentity=try c.decode(String.self,forKey:.productIdentity);spoolRowIdentity=try c.decode(String.self,forKey:.spoolRowIdentity);bindingIdentity=try c.decode(String.self,forKey:.bindingIdentity);snapshotToken=try c.decode(String.self,forKey:.snapshotToken)
        expectedVisualRevision=try c.decodeIfPresent(String.self,forKey:.expectedVisualRevision);expectedNativeColorHex=try c.decodeIfPresent(String.self,forKey:.expectedNativeColorHex);expectedNativeMultiColorHexes=try c.decodeIfPresent(String.self,forKey:.expectedNativeMultiColorHexes);confirmedVisualOnly=try c.decode(Bool.self,forKey:.confirmedVisualOnly);visual=try c.decode(VisualColorChoice.self,forKey:.visual)
        guard valid else{throw APIError.invalidData}
    }
    public static func make(snapshot s:VisualColorSnapshot,capability cap:VisualColorCapability,visual:VisualColorChoice,confirmed:Bool)->Self? {
        guard confirmed,s.eligibleValid,cap.permits(serverID:s.serverID),visual.valid,visual != s.visual,let binding=s.bindingIdentity,let token=s.snapshotToken else{return nil}
        return Self(operationID:UUID().uuidString.lowercased(),serverID:s.serverID,productID:s.productID,spoolID:s.spoolID,productIdentity:s.productIdentity,spoolRowIdentity:s.spoolRowIdentity,bindingIdentity:binding,snapshotToken:token,expectedVisualRevision:s.expectedVisualRevision,expectedNativeColorHex:s.expectedNativeColorHex,expectedNativeMultiColorHexes:s.expectedNativeMultiColorHexes,confirmedVisualOnly:true,visual:visual)
    }
    public var valid:Bool {UUID(uuidString:operationID) != nil && UUID(uuidString:serverID) != nil && productID>0 && spoolID>0 && [productIdentity,spoolRowIdentity,bindingIdentity,snapshotToken].allSatisfy(visualHash) && (expectedVisualRevision.map(visualHash) ?? true) && nativeColorValueValid(expectedNativeColorHex) && nativeColorValueValid(expectedNativeMultiColorHexes) && confirmedVisualOnly && visual.valid}
    public func sameScope(_ s:VisualColorSnapshot)->Bool {valid && s.eligibleValid && s.serverID==serverID && s.productID==productID && s.spoolID==spoolID && s.productIdentity==productIdentity && s.spoolRowIdentity==spoolRowIdentity && s.bindingIdentity==bindingIdentity && s.nativeColorHex==expectedNativeColorHex && s.nativeMultiColorHexes==expectedNativeMultiColorHexes}
    public func matchesExpected(_ s:VisualColorSnapshot)->Bool {sameScope(s) && s.snapshotToken==snapshotToken && s.expectedVisualRevision==expectedVisualRevision}
    public func encode(to e:Encoder)throws {var c=e.container(keyedBy:CodingKeys.self);try c.encode(operationID,forKey:.operationID);try c.encode(serverID,forKey:.serverID);try c.encode(productID,forKey:.productID);try c.encode(spoolID,forKey:.spoolID);try c.encode(productIdentity,forKey:.productIdentity);try c.encode(spoolRowIdentity,forKey:.spoolRowIdentity);try c.encode(bindingIdentity,forKey:.bindingIdentity);try c.encode(snapshotToken,forKey:.snapshotToken);try c.encode(expectedVisualRevision,forKey:.expectedVisualRevision);try c.encode(expectedNativeColorHex,forKey:.expectedNativeColorHex);try c.encode(expectedNativeMultiColorHexes,forKey:.expectedNativeMultiColorHexes);try c.encode(confirmedVisualOnly,forKey:.confirmedVisualOnly);try c.encode(visual,forKey:.visual)}
    public func request(endpoint:ServerEndpoint,capability:VisualColorCapability)throws->URLRequest {guard valid,capability.permits(serverID:serverID) else{throw APIError.invalidData};var r=URLRequest(url:endpoint.url("/mobile/api/v1/product/visual-color"));r.httpMethod="POST";r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin");r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("application/json",forHTTPHeaderField:"Accept");r.httpBody=try JSONEncoder().encode(self);return r}
}
public struct VisualColorReceipt:Codable,Equatable {
    public let schema:String,status:String,operationID:String?,serverID:String?,productID:Int?,spoolID:Int?,productIdentity:String?,spoolRowIdentity:String?,bindingIdentity:String?,visualRevision:String?,visual:VisualColorChoice?,provenance:String?,nativeColorChanged:Bool?,ownershipChanged:Bool?,weightChanged:Bool?,profileChanged:Bool?,replayed:Bool?,reason:String?
    enum CodingKeys:String,CodingKey{case schema,status,visual,provenance,replayed,reason;case operationID="operation_id",serverID="server_id",productID="product_id",spoolID="spool_id",productIdentity="product_identity",spoolRowIdentity="spool_row_identity",bindingIdentity="binding_identity",visualRevision="visual_revision",nativeColorChanged="native_color_changed",ownershipChanged="ownership_changed",weightChanged="weight_changed",profileChanged="profile_changed"}
    public func matches(_ op:VisualColorOperation)->Bool {schema==visualColorSchema && status=="APPLIED" && op.valid && operationID==op.operationID && serverID==op.serverID && productID==op.productID && spoolID==op.spoolID && productIdentity==op.productIdentity && spoolRowIdentity==op.spoolRowIdentity && bindingIdentity==op.bindingIdentity && visualRevision.map(visualHash)==true && visual==op.visual && provenance==visualColorProvenance && nativeColorChanged==false && ownershipChanged==false && weightChanged==false && profileChanged==false && replayed != nil}
    public func readback(_ s:VisualColorSnapshot,operation op:VisualColorOperation)->Bool {matches(op) && op.sameScope(s) && s.expectedVisualRevision==visualRevision && s.visual==visual && s.provenance==visualColorProvenance}
    public func exactConflict(_ op:VisualColorOperation)->Bool {schema==visualColorSchema && status=="CONFLICT" && operationID==op.operationID && serverID==op.serverID && productID==op.productID && spoolID==op.spoolID && ["ROLE_NOT_ELIGIBLE","VISUAL_SNAPSHOT_CHANGED"].contains(reason ?? "") && replayed != nil}
}
public struct PendingVisualColor:Codable,Equatable,Identifiable {
    public let origin:String,operation:VisualColorOperation
    public var status:MobileQueueStatus,receipt:VisualColorReceipt?
    public var id:String {operation.operationID}
    public init(origin:String,operation:VisualColorOperation,status:MobileQueueStatus,receipt:VisualColorReceipt?=nil){self.origin=origin;self.operation=operation;self.status=status;self.receipt=receipt}
}

// A read-only presentation value, never an editor proof or a native/manufacturer color.
public struct VisualColorDisplayPin: Equatable {
    public let origin:String,serverID:String,carrierID:String,productID:Int,spoolID:Int,rowIdentity:String
    public let nativeColor:String?,nativeMulti:String?,choice:VisualColorChoice,productFingerprint:Data
    public static func make(origin:String,serverID:String,carrierID:String,productID:Int,spoolID:Int,rowIdentity:String,nativeColor:String?,nativeMulti:String?,productFingerprint:Data,capability:VisualColorCapability,snapshot:VisualColorSnapshot)->Self? {
        guard ServerEndpoint(origin)?.origin.absoluteString==origin,!carrierID.isEmpty,!productFingerprint.isEmpty,capability.permits(serverID:serverID),snapshot.eligibleValid,snapshot.serverID==serverID,snapshot.productID==productID,snapshot.spoolID==spoolID,snapshot.spoolRowIdentity==rowIdentity,snapshot.nativeColorHex==nativeColor,snapshot.nativeMultiColorHexes==nativeMulti,let choice=snapshot.visual else{return nil}
        return Self(origin:origin,serverID:serverID,carrierID:carrierID,productID:productID,spoolID:spoolID,rowIdentity:rowIdentity,nativeColor:nativeColor,nativeMulti:nativeMulti,choice:choice,productFingerprint:productFingerprint)
    }
    public func matches(origin:String,serverID:String,carrierID:String,productID:Int,spoolID:Int,rowIdentity:String,nativeColor:String?,nativeMulti:String?,productFingerprint:Data)->Bool {
        self.origin==origin && self.serverID==serverID && self.carrierID==carrierID && self.productID==productID && self.spoolID==spoolID && self.rowIdentity==rowIdentity && self.nativeColor==nativeColor && self.nativeMulti==nativeMulti && self.productFingerprint==productFingerprint && choice.valid
    }
    // One foreground refresh: at most eight role GETs, at most two urgent IDs;
    // rotate the others so larger inventories are not permanently starved.
    public static func batchIDs(eligible:[Int],priority:[Int],cursor:Int)->[Int] {
        let ids=Array(Set(eligible.filter{$0>0})).sorted()
        guard !ids.isEmpty else{return []}
        var selected:[Int]=[]
        for id in priority where ids.contains(id) && !selected.contains(id) {
            if selected.count==2{break}
            selected.append(id)
        }
        let start=max(0,cursor)%ids.count
        for offset in 0..<ids.count {
            let id=ids[(start+offset)%ids.count]
            if !selected.contains(id){selected.append(id)}
            if selected.count==8{break}
        }
        return selected
    }
}

// Tokens are scoped to a physical spool. The latest started read wins; a late
// older read can neither replace a display pin nor close an original receipt.
public struct VisualColorReadFence {
    private var tokens:[Int:UUID]=[:]
    private var priorities:[Int:Set<UUID>]=[:]
    public init(){}
    public mutating func begin(spoolID:Int)->UUID{let token=UUID();tokens[spoolID]=token;return token}
    public func accepts(spoolID:Int,token:UUID)->Bool{tokens[spoolID]==token}
    public mutating func invalidate(spoolID:Int){tokens.removeValue(forKey:spoolID)}
    public mutating func claimPriority(spoolID:Int,owner:UUID){priorities[spoolID,default:[]].insert(owner)}
    public mutating func releasePriority(spoolID:Int,owner:UUID){
        priorities[spoolID]?.remove(owner)
        if priorities[spoolID]?.isEmpty==true{priorities.removeValue(forKey:spoolID)}
    }
    public func hasPriority(spoolID:Int)->Bool{priorities[spoolID]?.isEmpty==false}
    public mutating func reset(){tokens.removeAll();priorities.removeAll()}
}

// Shared structural facts for presentation and edit proof. Freshness and pending
// mutation gates stay separately in Lager. No display of owned/assigned printer
// roles through this existing strictly unowned-shelf endpoint.
public enum VisualColorStructuralScope {
    public static func productFingerprint(_ product:Filament)->Data? {
        guard product.id != nil else{return nil}
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return try? encoder.encode(product)
    }
    public static func carrier(spoolID:Int,productID:Int,stock:[Spool],slots:SlotState?,carriers:CarrierState?,manualBlocked:Bool,aliasBlocked:Bool)->Carrier? {
        guard !manualBlocked,!aliasBlocked,
              stock.filter({$0.id==spoolID}).count==1,let spool=stock.first(where:{$0.id==spoolID && $0.archived != true && $0.filament?.id==productID}),
              stock.filter({$0.filament?.id==productID && $0.archived != true}).count==1,let place=spool.location,PlacementPolicy.ordinaryShelf(place),
              let slots=slots,let rows=slots.rows else{return nil}
        let hits=rows.filter{$0.id==spoolID}
        guard hits.count==1,let row=hits.first,!row.archived,!row.rfidProtected,row.nativeBambuTagged != true,
              row.nativePrinterID==nil,row.possiblyDeviceLocation != true,row.localManualSlot==nil,row.manualBambuSlot==nil,
              !slots.slots.contains(where:{$0.spoolID==spoolID}),
              let state=carriers,state.fixture==false,state.errors==[],state.carrierErrors==[],!state.packs.contains(where:{$0.fillID==spoolID}) else{return nil}
        let attached=state.carriers.filter{$0.currentFillID==spoolID}
        guard attached.count==1,let c=attached.first,c.active,c.epoch==1,c.attachmentStatus=="PERMANENT",
              c.packagingFoil==nil,c.aliasLabelID==nil,c.aliasGeneration==nil,c.aliasUpgradeRequired != true else{return nil}
        return c
    }
}
