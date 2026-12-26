import SwiftUI
import VisionKit
import Vision

struct CodeScanner: View {
    let onCode:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var ticket=UUID()
    @State private var reason:String?
    @State private var delivered=false
    private func stop(_ message:String){
        ticket=UUID()
        reason=message
    }
    var body:some View {
        NavigationStack {
            Group {
                if delivered {Color.clear}
                else if let reason {
                    VStack(spacing:16){
                        Text(reason).multilineTextAlignment(.center)
                        Button("Kamera erneut starten"){ticket=UUID();self.reason=nil}.buttonStyle(.borderedProminent)
                    }.padding()
                }else if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    let current=ticket
                    ScannerController(onCode:{code in
                        guard current==ticket,!delivered,phase == .active else{return}
                        delivered=true;ticket=UUID()
                        onCode(code)
                    },onFailure:{
                        guard current==ticket,!delivered else{return}
                        stop("Kamera unterbrochen. Zugriff in den Einstellungen prüfen und erneut scannen.")
                    }).id(current).task(id:current){
                        do{try await Task.sleep(nanoseconds:30_000_000_000)}catch{return}
                        guard current==ticket,!delivered else{return}
                        stop("Kein Code erkannt. Aufkleber gut beleuchten und vollständig ins Bild halten.")
                    }
                }else{
                    Text("Scanner nicht verfügbar. Kamerazugriff prüfen oder eine vorhandene Rolle aus dem Bestand auswählen.").padding()
                }
            }
            .navigationTitle("Barcode / QR").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Schließen"){delivered=true;ticket=UUID();dismiss()}}}
        }.onDisappear{delivered=true;ticket=UUID()}
        .onChange(of:phase){if $0 == .background{stop("Scan unterbrochen. Kamera erneut starten.")}}
    }
}
private struct ScannerController: UIViewControllerRepresentable {
    let onCode:(String)->Void
    let onFailure:()->Void
    func makeCoordinator()->Coordinator{Coordinator(onCode,onFailure)}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let vc=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr,.ean8,.ean13,.upce,.code39,.code128,.dataMatrix,.pdf417,.aztec])],qualityLevel:.balanced,recognizesMultipleItems:false,isHighFrameRateTrackingEnabled:true,isPinchToZoomEnabled:true,isGuidanceEnabled:true,isHighlightingEnabled:true)
        vc.delegate=context.coordinator
        let coordinator=context.coordinator
        DispatchQueue.main.async{[weak vc,weak coordinator] in
            guard let vc,let coordinator,!coordinator.delivered else{return}
            do{try vc.startScanning()}catch{coordinator.failed()}
        }
        return vc
    }
    func updateUIViewController(_ vc:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ vc:DataScannerViewController,coordinator:Coordinator){coordinator.delivered=true;vc.delegate=nil;vc.stopScanning()}
    @MainActor final class Coordinator:NSObject,DataScannerViewControllerDelegate{
        let callback:(String)->Void;var delivered=false
        let onFailure:()->Void
        init(_ cb:@escaping(String)->Void,_ failure:@escaping()->Void){callback=cb;onFailure=failure}
        func failed(){guard !delivered else{return};delivered=true;onFailure()}
        func dataScanner(_ dataScanner:DataScannerViewController,becameUnavailableWithError error:DataScannerViewController.ScanningUnavailable){failed()}
        func dataScanner(_ dataScanner:DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]){
            guard !delivered else{return}
            for item in addedItems {if case .barcode(let b)=item,let str=b.payloadStringValue{delivered=true;dataScanner.stopScanning();callback(str);break}}
        }
    }
}
