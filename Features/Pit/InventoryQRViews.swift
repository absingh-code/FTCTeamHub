import SwiftUI
import SwiftData
import VisionKit
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import AVFoundation

enum InventoryQR {
    static let prefix = "ftcteamhub:item:"
    static func payload(_ id: UUID) -> String { prefix + id.uuidString }
    static func identifier(_ value: String) -> UUID? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return UUID(uuidString: clean.hasPrefix(prefix) ? String(clean.dropFirst(prefix.count)) : clean)
    }
}

struct InventoryQRLabel: View {
    let item: InventoryItem
    private var image: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(InventoryQR.payload(item.id).utf8)
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output.transformed(by: CGAffineTransform(scaleX: 12, y: 12)), from: output.extent.applying(CGAffineTransform(scaleX: 12, y: 12))) else { return nil }
        return UIImage(cgImage: cg)
    }
    var body: some View {
        VStack(spacing: 12) {
            if let image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 180, height: 180).padding(18).background(.white)
                    .accessibilityLabel("QR label for \(item.name)")
                ShareLink(item: Image(uiImage: image), preview: SharePreview(item.name, image: Image(uiImage: image))) {
                    Label("Share QR Label", systemImage: "square.and.arrow.up")
                }
            }
            Text(item.name).font(.headline)
            ShareLink(item: InventoryQR.payload(item.id)) { Label("Share Part Code", systemImage: "qrcode") }
        }.frame(maxWidth: .infinity)
    }
}

struct InventoryQRLookupView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var items: [InventoryItem]
    @State private var selected: InventoryItem?
    @State private var manualCode = ""
    @State private var message: String?
    @State private var cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    var body: some View {
        NavigationStack {
            Form {
                if let item = selected {
                    Section("Part found") {
                        LabeledContent("Part", value: item.name)
                        LabeledContent("In stock", value: String(item.quantity))
                        LabeledContent("Location", value: item.location.isEmpty ? "Not set" : item.location)
                        NavigationLink("Open Part / Update Stock") { InventoryEditor(item: item) }
                        Button("Scan Another") { selected = nil; message = nil; manualCode = "" }
                    }
                } else {
                    Section("Scan a label") {
                        if cameraAuthorized && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                            InventoryCameraScanner(onCode: lookup, onError: { message = $0 })
                                .frame(height: 260)
                        } else {
                            Text("Camera unavailable. Enter the part code below.").foregroundStyle(.secondary)
                            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                                Button("Enable Camera") {
                                    Task { cameraAuthorized = await AVCaptureDevice.requestAccess(for: .video) }
                                }
                            }
                        }
                    }
                    Section("Manual lookup") {
                        TextField("Part code or UUID", text: $manualCode)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Find Part") { lookup(manualCode) }.disabled(manualCode.isEmpty)
                    }
                    FormSaveError(message: message)
                }
            }.navigationTitle("Scan Inventory")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
    private func lookup(_ code: String) {
        guard selected == nil else { return }
        guard let id = InventoryQR.identifier(code), let item = items.first(where: { $0.id == id }) else {
            message = "No matching part in this workspace. Check the label or wait for inventory to sync."
            return
        }
        message = nil
        selected = item
    }
}

private struct InventoryCameraScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() }
        catch { DispatchQueue.main.async { onError("Unable to start camera. Check permission in Settings.") } }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) { controller.stopScanning() }
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let code = barcode.payloadStringValue { onCode(code); break }
            }
        }
    }
}
