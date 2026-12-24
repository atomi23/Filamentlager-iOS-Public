import SwiftUI
import VisionKit
import Vision

struct CodeScanner: View {
    let onCode:(String)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            Group { if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                ScannerController(onCode:onCode)
            } else { ContentUnavailableViewCompat() } }
            .navigationTitle("Barcode / QR").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Schließen"){dismiss()}}}
        }
    }
}
private struct ContentUnavailableViewCompat:View {
    var body:some View { VStack(spacing:16){Image(systemName:"camera.fill").font(.largeTitle);Text("Kamera-Scanner nicht verfügbar. Kamera in Einstellungen erlauben oder Code manuell eingeben.").multilineTextAlignment(.center)}.padding() }
}
private struct ScannerController: UIViewControllerRepresentable {
    let onCode:(String)->Void
    func makeCoordinator()->Coordinator{Coordinator(onCode)}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let vc=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr,.ean8,.ean13,.upce,.code39,.code128,.dataMatrix,.pdf417,.aztec])],qualityLevel:.balanced,recognizesMultipleItems:false,isHighFrameRateTrackingEnabled:true,isPinchToZoomEnabled:true,isGuidanceEnabled:true,isHighlightingEnabled:true)
        vc.delegate=context.coordinator
        DispatchQueue.main.async{do{try vc.startScanning()}catch{let a=UIAlertController(title:"Scanner nicht verfügbar",message:error.localizedDescription,preferredStyle:.alert);a.addAction(UIAlertAction(title:"OK",style:.default));vc.present(a,animated:true)}}
        return vc
    }
    func updateUIViewController(_ vc:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ vc:DataScannerViewController,coordinator:Coordinator){vc.stopScanning()}
    final class Coordinator:NSObject,DataScannerViewControllerDelegate{
        let callback:(String)->Void;var delivered=false
        init(_ cb:@escaping(String)->Void){callback=cb}
        func dataScanner(_ dataScanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]){
            guard !delivered else{return}
            for item in addedItems {if case .barcode(let b)=item,let str=b.payloadStringValue{delivered=true;dataScanner.stopScanning();callback(str);break}}
        }
    }
}
