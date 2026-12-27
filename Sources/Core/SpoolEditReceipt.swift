import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let spoolReceiptSchema="mobile-spool-edit-receipt-v1"
private let spoolReceiptDigest="sha256-python-jsoncanon-ascii-scope-spool-v1"

public struct MobileEditReceiptCapability:Decodable,Equatable {
    public let schema:String,serverID:String,readOnly:Bool,digest:String
    enum CodingKeys:String,CodingKey{case schema,digest;case serverID="server_id",readOnly="read_only"}
    public func permits(serverID:String)->Bool {schema==spoolReceiptSchema && self.serverID==serverID && UUID(uuidString:serverID) != nil && readOnly && digest==spoolReceiptDigest}
}

public enum MobileEditReceiptQuery {
    // Python json.dumps(ensure_ascii=True,sort_keys=True,separators=(',',':')) for the
    // exact MobileEditOperation envelope (known ASCII keys, integer ID, nullable text).
    private static func quote(_ text:String?)->String {
        guard let text else{return "null"}
        var out="\""
        for unit in text.utf16 {
            switch unit {
            case 0x22:out += "\\\""
            case 0x5C:out += "\\\\"
            case 0x08:out += "\\b"
            case 0x0C:out += "\\f"
            case 0x0A:out += "\\n"
            case 0x0D:out += "\\r"
            case 0x09:out += "\\t"
            case 0x20...0x7E:out += String(UnicodeScalar(UInt32(unit))!)
            default:out += String(format:"\\u%04x",UInt32(unit))
            }
        }
        return out+"\""
    }
    public static func digest(_ op:MobileEditOperation)throws->String {
        guard op.valid,op.spoolID<=9_007_199_254_740_991,op.operationID.count==36,op.serverID.count==36 else{throw APIError.invalidData}
        let changes=op.changes.keys.sorted().map{key in let v=op.changes[key]!;return "\(quote(key)):{\"expected\":\(quote(v.expected)),\"value\":\(quote(v.value))}"}.joined(separator:",")
        let canon="{\"request\":{\"changes\":{\(changes)},\"operation_id\":\(quote(op.operationID)),\"row_identity\":\(quote(op.rowIdentity)),\"server_id\":\(quote(op.serverID)),\"spool_id\":\(op.spoolID)},\"scope\":\"spool\"}"
        let data=Data(canon.utf8);guard data.count<=65536 else{throw APIError.invalidData}
        return SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public static func request(operation op:MobileEditOperation,endpoint:ServerEndpoint,capability cap:MobileEditReceiptCapability)throws->URLRequest {
        guard cap.permits(serverID:op.serverID) else{throw APIError.invalidData}
        let hash=try digest(op)
        var r=URLRequest(url:endpoint.url("/mobile/api/v1/edit-receipt/\(op.operationID)"));r.httpMethod="GET";r.setValue("application/json",forHTTPHeaderField:"Accept");r.setValue(endpoint.origin.absoluteString,forHTTPHeaderField:"Origin")
        r.setValue(op.serverID,forHTTPHeaderField:"X-Mobile-Receipt-Server");r.setValue(String(op.spoolID),forHTTPHeaderField:"X-Mobile-Receipt-Spool");r.setValue(op.rowIdentity,forHTTPHeaderField:"X-Mobile-Receipt-Row");r.setValue(hash,forHTTPHeaderField:"X-Mobile-Receipt-Digest");return r
    }
}

public struct MobileEditReceiptEnvelope:Decodable,Equatable {
    public let schema:String,serverID:String,spoolID:Int,rowIdentity:String,operationID:String,payloadSHA256:String,originalHTTPStatus:Int,receipt:MobileReceipt,currentRowIdentityMatches:Bool,currentFieldsMatch:Bool
    enum CodingKeys:String,CodingKey{case schema,receipt;case serverID="server_id",spoolID="spool_id",rowIdentity="row_identity",operationID="operation_id",payloadSHA256="payload_sha256",originalHTTPStatus="original_http_status",currentRowIdentityMatches="current_row_identity_matches",currentFieldsMatch="current_fields_match"}
    // Historical exact receipt proof and present values are separate. No state match alone can prove APPLIED.
    public func proves(_ op:MobileEditOperation)->Bool {
        guard op.valid,schema==spoolReceiptSchema,serverID==op.serverID,spoolID==op.spoolID,rowIdentity==op.rowIdentity,operationID==op.operationID,let digest=try? MobileEditReceiptQuery.digest(op),payloadSHA256==digest,receipt.operationID==op.operationID,receipt.replayed==false,(!currentFieldsMatch || currentRowIdentityMatches) else{return false}
        if originalHTTPStatus==200{return receipt.matches(op)}
        return originalHTTPStatus==409 && receipt.status=="CONFLICT" && receipt.reason != nil && (receipt.serverID==nil || receipt.serverID==op.serverID) && !currentFieldsMatch
    }
}

struct MobileEditReceiptMissing:Decodable {let schema:String,status:String;var valid:Bool {schema==spoolReceiptSchema && status=="NOT_FOUND"}}
