import SwiftUI
import UIKit
import PhotosUI
@preconcurrency import CoreLocation
import UniformTypeIdentifiers
import shared

#if canImport(VisionKit)
import VisionKit
#endif

// MARK: - Capture sheet

struct PendingCaptureReview: Identifiable {
    let id = UUID()
    let image: UIImage
    let source: String
}

/// Entry point for adding real captures to the vault: smart document scanner,
/// standard camera, or photo library.
/// Images are analyzed on-device with Apple VisionKit OCR and reviewed before saving.
struct CaptureSheet: View {
    private let bridge = IosVaultBridge.shared
    @Environment(\.dismiss) private var dismiss

    enum ActiveCaptureModal: Identifiable {
        case documentScanner
        case camera
        case gallery
        case review(UIImage, String)

        var id: String {
            switch self {
            case .documentScanner: return "scanner"
            case .camera: return "camera"
            case .gallery: return "gallery"
            case .review: return "review"
            }
        }
    }

    @State private var activeModal: ActiveCaptureModal? = nil
    @State private var importFailed = false
    /// Off until the user asks for it, then remembered.
    @AppStorage("nemory_capture_attach_location") private var includeLocation = false
    @State private var importProgress: ImportProgress?

    private struct ImportProgress {
        let current: Int
        let total: Int
    }

    var body: some View {
        let cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let importProgress {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: Double(importProgress.current - 1), total: Double(importProgress.total))
                            Text("Reading and saving \(importProgress.current) of \(importProgress.total)…")
                                .font(.subheadline.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("captureImportProgress")
                    }

                    #if canImport(VisionKit)
                    if VNDocumentCameraViewController.isSupported {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            activeModal = .documentScanner
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.viewfinder")
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Scan Document")
                                        .font(.headline)
                                    Text("Finds the edges and straightens the page")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.7))
                                    .flipsForRightToLeftLayoutDirection(true)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity)
                            .background(
                                LinearGradient(
                                    colors: [Color.accentColor, Color.accentColor.opacity(0.85)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 16)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(Color.white.opacity(0.2), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("captureScanDocument")
                    }
                    #endif

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeModal = .camera
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "camera")
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Take Photo")
                                    .font(.headline)
                                if cameraAvailable {
                                    Text("Use the camera without edge detection")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("Camera unavailable on this device")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .opacity(cameraAvailable ? 1 : 0.5)
                    .accessibilityIdentifier("captureCamera")
                    .disabled(!cameraAvailable)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeModal = .gallery
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Choose from Library")
                                    .font(.headline)
                                Text("Pick one or more photos you already have")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("captureGallery")

                    NavigationLink {
                        DayOneHubView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles.rectangle.stack")
                                .font(.title3)
                                .foregroundStyle(Color.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import Many at Once")
                                    .font(.headline)
                                Text("Files, a photo library scan, or starter packs")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .flipsForRightToLeftLayoutDirection(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.purple.opacity(0.18), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)

                    if importFailed {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("Some photos could not be saved. Please try them again.")
                        }
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.top, 4)
                    }

                    Toggle(isOn: $includeLocation) {
                        Label("Attach current location", systemImage: "location.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    .accessibilityIdentifier("captureIncludeLocation")
                }
                .padding()
                .readableWidth(NemoryLayout.maxFormWidth)
                // A second import, or leaving mid-way, would hide what is still being saved.
                .disabled(importProgress != nil)
            }
            .navigationTitle("Add Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(importProgress != nil)
                }
            }
            .sheet(item: $activeModal) { modal in
                switch modal {
                #if canImport(VisionKit)
                case .documentScanner:
                    DocumentScannerPicker { images in
                        activeModal = nil
                        if images.count > 1 {
                            importImages(images, source: "CAMERA")
                        } else if let first = images.first {
                            let safeImage = first.nemoryDownsampled(maxDimension: 2048)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                activeModal = .review(safeImage, "CAMERA")
                            }
                        }
                    } onCancel: {
                        activeModal = nil
                    }
                #endif
                case .camera:
                    CameraPicker { image in
                        let safeImage = image.nemoryDownsampled(maxDimension: 2048)
                        activeModal = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            activeModal = .review(safeImage, "CAMERA")
                        }
                    } onCancel: {
                        activeModal = nil
                    }
                case .gallery:
                    GalleryPicker { images in
                        activeModal = nil
                        if images.count > 1 {
                            importImages(images, source: "GALLERY")
                        } else if let first = images.first {
                            let safeImage = first.nemoryDownsampled(maxDimension: 2048)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                activeModal = .review(safeImage, "GALLERY")
                            }
                        }
                    }
                case .review(let image, let source):
                    CaptureReviewView(
                        image: image,
                        sourceName: source,
                        attachLocation: includeLocation,
                        onSaveCompleted: {
                            activeModal = nil
                            dismiss()
                        },
                        onCancel: {
                            activeModal = nil
                        }
                    )
                }
            }
        }
        .interactiveDismissDisabled(importProgress != nil)
        .presentationDetents([.medium, .large])
    }

    private func importImages(_ images: [UIImage], source: String) {
        guard !images.isEmpty else { return }
        importFailed = false
        importProgress = ImportProgress(current: 1, total: images.count)
        Task {
            defer { importProgress = nil }
            var failures = 0
            var importedIds: [String] = []

            for (index, rawImage) in images.enumerated() {
                importProgress = ImportProgress(current: index + 1, total: images.count)
                let image = rawImage.nemoryDownsampled(maxDimension: 2048)
                let tempPath: String? = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
                        let path = NSTemporaryDirectory() + "nemory-import-\(UUID().uuidString).jpg"
                        guard FileManager.default.createFile(
                            atPath: path,
                            contents: jpeg,
                            attributes: [.protectionKey: FileProtectionType.complete]
                        ) else { return nil }
                        return path
                    }
                }.value

                guard let tempPath else {
                    failures += 1
                    continue
                }

                let analysis = await DocumentIntelligenceService.shared.analyze(image: image)
                let expiryMs = analysis.detectedExpiryDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0

                let itemId: String? = await withCheckedContinuation { continuation in
                    bridge.importCapturedDocument(
                        tempPath: tempPath,
                        sourceName: source,
                        title: analysis.inferredTitle,
                        summary: analysis.inferredSummary,
                        rawOcrText: analysis.rawText,
                        parsedMetadataJson: analysis.metadataJson,
                        lensTags: [analysis.inferredLens],
                        primaryLensId: analysis.inferredLens,
                        expiryDateMillis: expiryMs,
                        evidenceCoordinatesJson: analysis.coordinatesJson
                    ) { id in
                        try? FileManager.default.removeItem(atPath: tempPath)
                        continuation.resume(returning: id)
                    }
                }
                if let itemId {
                    if let expiry = analysis.detectedExpiryDate {
                        VaultNotificationScheduler.syncAlerts(itemId: itemId, expiryDate: expiry, alertDate: nil)
                    }
                    importedIds.append(itemId)
                } else {
                    failures += 1
                }
            }

            importFailed = failures > 0
            if failures == 0 {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if includeLocation && !importedIds.isEmpty {
                    attachLocation(to: importedIds) { dismiss() }
                } else {
                    dismiss()
                }
            }
        }
    }

    private func attachLocation(to itemIds: [String], completion: @escaping () -> Void) {
        LocationFetcher().requestOnce { location in
            guard let location else {
                completion()
                return
            }
            let name = String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
            let group = DispatchGroup()
            for id in itemIds {
                group.enter()
                bridge.setItemLocation(id: id, latitude: location.coordinate.latitude,
                                       longitude: location.coordinate.longitude, locationName: name) {
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                completion()
            }
        }
    }
}

// MARK: - VisionKit Document Scanner

#if canImport(VisionKit)
struct DocumentScannerPicker: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onScan: onScan, onCancel: onCancel)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let onScan: ([UIImage]) -> Void
        let onCancel: () -> Void

        init(onScan: @escaping ([UIImage]) -> Void, onCancel: @escaping () -> Void) {
            self.onScan = onScan
            self.onCancel = onCancel
        }

        nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            for i in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: i))
            }
            Task { @MainActor in
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                controller.dismiss(animated: true) {
                    self.onScan(images)
                }
            }
        }

        nonisolated func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            Task { @MainActor in
                controller.dismiss(animated: true)
                self.onCancel()
            }
        }

        nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            Task { @MainActor in
                controller.dismiss(animated: true)
                self.onCancel()
            }
        }
    }
}
#endif

// MARK: - One-shot location

@MainActor
final class LocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var completion: ((CLLocation?) -> Void)?
    private var retainedSelf: LocationFetcher?

    func requestOnce(_ completion: @escaping (CLLocation?) -> Void) {
        self.completion = completion
        self.retainedSelf = self
        manager.delegate = self

        let status = manager.authorizationStatus
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            finish(with: nil)
            return
        }

        // Fail-safe timeout so the capture sheet never stalls waiting for GPS.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            self?.finish(with: nil)
        }
    }

    private func finish(with location: CLLocation?) {
        guard let cb = completion else { return }
        completion = nil
        retainedSelf = nil
        cb(location)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard self.completion != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.finish(with: nil)
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let first = locations.first
        Task { @MainActor in
            self.finish(with: first)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: nil)
        }
    }
}

// MARK: - Camera picker

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, onCancel: onCancel)
    }

    @MainActor
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onImage: (UIImage) -> Void
        let onCancel: () -> Void

        init(onImage: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onImage = onImage
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            picker.dismiss(animated: true)
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            onCancel()
        }
    }
}

// MARK: - Gallery picker

private final class SafeImageAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UIImage] = []

    func append(_ image: UIImage) {
        lock.lock()
        defer { lock.unlock() }
        items.append(image)
    }

    func getAll() -> [UIImage] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

struct GalleryPicker: UIViewControllerRepresentable {
    let onImages: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 0 // unlimited
        configuration.filter = .images
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImages: onImages)
    }

    @MainActor
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onImages: ([UIImage]) -> Void

        init(onImages: @escaping ([UIImage]) -> Void) {
            self.onImages = onImages
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else { return }

            let group = DispatchGroup()
            let accumulator = SafeImageAccumulator()

            for result in results {
                let provider = result.itemProvider
                if provider.canLoadObject(ofClass: UIImage.self) {
                    group.enter()
                    provider.loadObject(ofClass: UIImage.self) { @Sendable object, _ in
                        if let image = object as? UIImage {
                            accumulator.append(image.nemoryDownsampled(maxDimension: 2048))
                        }
                        group.leave()
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    group.enter()
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { @Sendable data, _ in
                        if let data, let image = UIImage(data: data) {
                            accumulator.append(image.nemoryDownsampled(maxDimension: 2048))
                        }
                        group.leave()
                    }
                }
            }

            group.notify(queue: .main) {
                self.onImages(accumulator.getAll())
            }
        }
    }
}

extension UIImage {
    /// Caps high-resolution camera/gallery images (e.g. 48MP iPhone 16 Pro photos) to at most
    /// `maxDimension` px on the longest side so OCR, preview rendering, and JPEG encoding stay
    /// well within iOS Jetsam memory limits.
    func nemoryDownsampled(maxDimension: CGFloat) -> UIImage {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let longest = max(pixelWidth, pixelHeight)
        guard longest > maxDimension, longest > 0 else { return self }
        let ratio = maxDimension / longest
        let targetSize = CGSize(
            width: max(1, floor(pixelWidth * ratio)),
            height: max(1, floor(pixelHeight * ratio))
        )
        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            return renderer.image { _ in
                self.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        }
    }
}
