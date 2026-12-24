import Foundation
import Vision

enum LabelOCR {
    static func read(_ data:Data) async throws -> String {
        try await Task.detached(priority:.userInitiated){
            let request=VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages=["de-DE","en-US"]
            request.usesLanguageCorrection=false
            try VNImageRequestHandler(data:data,options:[:]).perform([request])
            return (request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
        }.value
    }
}
