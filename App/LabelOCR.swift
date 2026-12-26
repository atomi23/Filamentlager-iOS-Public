import Foundation
import Vision
import ImageIO

enum LabelOCR {
    struct Result:Sendable {let text:String;let facts:LabelFacts}
    static func recognize(_ data:Data) async throws -> Result {
        try await Task.detached(priority:.userInitiated){
            let textRequest=VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.recognitionLanguages=["de-DE","en-US"]
            textRequest.usesLanguageCorrection=false
            let barcodeRequest=VNDetectBarcodesRequest()
            barcodeRequest.symbologies=[.code128,.code39,.ean8,.ean13,.upce,.itf14]
            let orientation:CGImagePropertyOrientation = {
                guard let imageSource=CGImageSourceCreateWithData(data as CFData,nil),
                      let props=CGImageSourceCopyPropertiesAtIndex(imageSource,0,nil) as? [CFString:Any],
                      let raw=props[kCGImagePropertyOrientation] as? NSNumber,
                      let orientation=CGImagePropertyOrientation(rawValue:raw.uint32Value) else{return .up}
                return orientation
            }()
            try VNImageRequestHandler(data:data,orientation:orientation,options:[:]).perform([textRequest,barcodeRequest])
            let observations=(textRequest.results ?? []).sorted{left,right in
                let ly=Int(left.boundingBox.midY*80),ry=Int(right.boundingBox.midY*80)
                return ly==ry ? left.boundingBox.minX<right.boundingBox.minX:ly>ry
            }
            let text=observations.compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
            let codes=(barcodeRequest.results ?? []).compactMap{$0.payloadStringValue}
            return Result(text:text,facts:LabelFacts.parse(text,barcodes:codes))
        }.value
    }
    static func read(_ data:Data) async throws -> String {try await recognize(data).text}
}
