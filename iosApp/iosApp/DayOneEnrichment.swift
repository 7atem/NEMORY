import SwiftUI
import UIKit
@preconcurrency import Photos
@preconcurrency import Contacts
@preconcurrency import PDFKit
import Vision
import ImageIO
import UniformTypeIdentifiers
import shared

// MARK: - Models

struct DiscoveredDocument: Identifiable, Sendable {
    let id: String
    let assetLocalIdentifier: String?
    let title: String
    let category: String
    let lens: String
    let detectedDate: String?
    let detectedAmount: String?
    let rawOcrText: String
    let metadata: [(String, String)]
    let isSelected: Bool
}

struct StarterPackItem: Identifiable, Sendable {
    let id: String
    let title: String
    let category: String
    let lens: String
    let summary: String
    let rawText: String
    let metadata: [(String, String)]
    let expiryDaysFromNow: Int?
    let accentColor: UIColor
}

struct StarterPack: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let gradient: [Color]
    let items: [StarterPackItem]
}

struct LifeAdminContact: Identifiable, Sendable {
    let id: String
    let name: String
    let role: String
    let phone: String?
    let email: String?
    let organization: String?
}

// MARK: - 1. Photo Library Document Scanner

/// Result of importing one discovered document.
enum PhotoImportOutcome: Sendable {
    case imported
    case alreadyImported
    case failed
}

/// Why photo scanning should wait. OCR over a large library is sustained heavy work.
enum PhotoScanPauseReason: Equatable, Sendable {
    case lowPowerMode
    case overheating

    static func evaluate(
        thermalState: ProcessInfo.ThermalState,
        isLowPowerModeEnabled: Bool
    ) -> PhotoScanPauseReason? {
        if thermalState == .serious || thermalState == .critical { return .overheating }
        return isLowPowerModeEnabled ? .lowPowerMode : nil
    }

    static var current: PhotoScanPauseReason? {
        evaluate(
            thermalState: ProcessInfo.processInfo.thermalState,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }

    var message: String {
        switch self {
        case .lowPowerMode:
            return String(localized: "Scan paused because Low Power Mode is on. Progress is saved — turn it off, then tap Scan to continue.")
        case .overheating:
            return String(localized: "Scan paused to let your device cool down. Progress is saved — tap Scan to continue later.")
        }
    }
}

@MainActor
final class PhotoLibraryScanner: ObservableObject {
    static let shared = PhotoLibraryScanner()

    @Published var candidates: [DiscoveredDocument] = []
    @Published var isScanning: Bool = false
    @Published var scanProgress: Double = 0
    @Published var statusMessage: String = String(localized: "Ready to discover documents")
    @Published var authorizationStatus: String = "Checking..."
    @Published var isAuthorized: Bool = false
    @Published var isAccessDenied: Bool = false
    @Published var isLimitedAccess: Bool = false
    @Published var scannedHistoryCount: Int = 0
    @Published var hasMoreToScan: Bool = false
    @Published var isIngestingAll: Bool = false
    /// "Auto-import discovered documents". Persisted so turning it off survives relaunch;
    /// the silent on-open scan honours it too. Defaults to on, as before.
    @Published var autoImportEnabled: Bool =
        UserDefaults.standard.object(forKey: PhotoLibraryScanner.autoImportKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoImportEnabled, forKey: Self.autoImportKey) }
    }
    @Published var autoImportedCount: Int = 0

    nonisolated static let autoImportKey = "nemory_auto_import_photos"
    /// Scanned photos between history checkpoints; a crash repeats at most this many.
    private static let checkpointInterval = 25
    /// Photos resolved from their identifiers at a time during a full scan.
    private static let assetPageSize = 100
    private let bridge = IosVaultBridge.shared
    private let history: PhotoScanHistoryStore
    private var scanCancelled = false
    /// Identifies the running full scan. Decoy Mode moves it on, so an older scan that is still
    /// winding down can no longer publish anything, even after Decoy Mode ends.
    private(set) var scanGeneration = 0
    private var scanTask: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    init(history: PhotoScanHistoryStore = .shared) {
        self.history = history
        checkAuthorization()
        refreshScanHistoryCount()
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { @Sendable _ in
            Task { await history.flush() }
        }
    }

    func refreshScanHistoryCount() {
        Task { [weak self] in
            _ = await self?.loadScannedIds()
        }
    }

    /// Stops any scan and removes everything learned from the user's photos from the screen.
    func clearForDecoyMode() {
        scanGeneration += 1
        scanTask?.cancel()
        scanTask = nil
        endBackgroundGraceWindow()
        isScanning = false
        candidates = []
        scanProgress = 0
        scannedHistoryCount = 0
        autoImportedCount = 0
        hasMoreToScan = false
        statusMessage = String(localized: "Ready to discover documents")
    }

    private func isCurrentScan(_ scan: Int) -> Bool {
        scan == scanGeneration && !DecoySessionState.shared.isDecoy
    }

    /// Nil when the history cannot be read; scanning then has to wait, because treating it as
    /// empty would scan the whole library again.
    private func loadScannedIds() async -> Set<String>? {
        guard !DecoySessionState.shared.isDecoy else { return nil }
        await resetTask?.value
        let ids = try? await history.scannedIds()
        // Decoy Mode may have started while the file was being read.
        guard let ids, !DecoySessionState.shared.isDecoy else { return nil }
        scannedHistoryCount = ids.count
        return ids
    }

    private func saveScanProgress() async {
        guard !DecoySessionState.shared.isDecoy else { return }
        await history.flush()
        let count = await history.scannedCount
        guard !DecoySessionState.shared.isDecoy else { return }
        scannedHistoryCount = count
    }

    func resetScanHistory() {
        guard !isScanning, !DecoySessionState.shared.isDecoy else { return }
        let previousReset = resetTask
        resetTask = Task {
            await previousReset?.value
            let didReset = await history.resetScanned()
            guard !DecoySessionState.shared.isDecoy else { return }
            guard didReset else {
                statusMessage = String(localized: "Couldn't clear the scan history. Try again.")
                return
            }
            scannedHistoryCount = 0
            hasMoreToScan = false
            candidates = []
            statusMessage = String(localized: "Scan history cleared. Ready for a fresh scan.")
        }
    }

    func checkAuthorization() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        applyAuthorizationStatus(status)
    }

    private func applyAuthorizationStatus(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized:
            isAuthorized = true
            isAccessDenied = false
            isLimitedAccess = false
            authorizationStatus = "Authorized"
        case .limited:
            isAuthorized = true
            isAccessDenied = false
            isLimitedAccess = true
            authorizationStatus = "Limited"
        case .denied, .restricted:
            isAuthorized = false
            isAccessDenied = true
            isLimitedAccess = false
            authorizationStatus = "Access Denied"
        case .notDetermined:
            isAuthorized = false
            isAccessDenied = false
            isLimitedAccess = false
            authorizationStatus = "Not Determined"
        @unknown default:
            isAuthorized = false
            isAccessDenied = false
            isLimitedAccess = false
            authorizationStatus = "Unknown"
        }
    }

    func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        applyAuthorizationStatus(status)
        return isAuthorized
    }

    func startScan() {
        guard !isScanning else { return }
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            await self?.scanRecentPhotos()
        }
    }

    func cancelScan() {
        guard isScanning else { return }
        scanCancelled = true
        scanTask?.cancel()
        statusMessage = String(localized: "Stopping scan…")
    }

    /// Silently checks the newest unscanned camera photos & screenshots (already authorized only — never prompts)
    /// and automatically imports recognized documents (receipts, boarding passes, prescriptions, orders, IDs) into Room.
    /// Lets users keep using their native iPhone Camera and Screenshots with zero extra steps.
    func scanLatestPhotosSilently(maxAssets: Int = 15) async -> Int {
        guard !DecoySessionState.shared.isDecoy else { return 0 }
        // The user's "Auto-import discovered documents" switch must stop silent imports too.
        guard autoImportEnabled else { return 0 }
        guard !isScanning else { return 0 }
        guard PhotoScanPauseReason.current == nil else { return 0 }

        checkAuthorization()
        guard isAuthorized else { return 0 }

        guard let alreadyScannedSnapshot = await loadScannedIds() else { return 0 }
        let cutoffDate = Date().addingTimeInterval(-14 * 86400)

        let recentBatch: [(asset: PHAsset, isScreenshot: Bool)] = await Task.detached(priority: .utility) {
            var collected: [(PHAsset, Bool)] = []
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "creationDate >= %@",
                cutoffDate as NSDate
            )
            options.fetchLimit = maxAssets * 2
            let assets = PHAsset.fetchAssets(with: .image, options: options)
            assets.enumerateObjects { asset, _, stop in
                let id = asset.localIdentifier
                if alreadyScannedSnapshot.contains(id) { return }
                let isSS = asset.mediaSubtypes.contains(.photoScreenshot)
                collected.append((asset, isSS))
                if collected.count >= maxAssets {
                    stop.pointee = true
                }
            }
            return collected
        }.value

        guard !recentBatch.isEmpty else { return 0 }

        var imported = 0
        for entry in recentBatch {
            if DecoySessionState.shared.isDecoy || isScanning || Task.isCancelled { break }
            if PhotoScanPauseReason.current != nil { break }
            let asset = entry.asset
            let assetId = asset.localIdentifier
            let creationDate = asset.creationDate

            let reading: PhotoReading? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                guard let image = await Self.loadImageForReading(asset) else {
                    return nil
                }
                guard !Task.isCancelled else { return nil }
                return Self.readPhoto(image)
            }.value

            if let reading {
                if let doc = analyzeOcrForDocument(
                    id: assetId,
                    text: reading.text,
                    photoLabels: reading.labels,
                    isScreenshot: entry.isScreenshot,
                    creationDate: creationDate
                ) {
                    if await ingestCandidate(doc) == .imported { imported += 1 }
                } else {
                    await history.markScanned(assetId)
                }
            }
            await Task.yield()
        }

        await saveScanProgress()
        // The caller shows this count in a banner, which must not appear in Decoy Mode.
        return DecoySessionState.shared.isDecoy ? 0 : imported
    }

    private func beginBackgroundGraceWindow() {
        endBackgroundGraceWindow()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "NemoryPhotoScan") { [weak self] in
            Task { @MainActor in
                self?.cancelScan()
                await self?.saveScanProgress()
                self?.endBackgroundGraceWindow()
            }
        }
    }

    private func endBackgroundGraceWindow() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    func scanRecentPhotos() async {
        guard !DecoySessionState.shared.isDecoy else {
            self.candidates = []
            self.statusMessage = ""
            return
        }
        let isDemoMode = UserDefaults.standard.bool(forKey: "nemory_demo_mode")

        // Always re-check live authorization status in case the user changed Settings.
        checkAuthorization()
        if !isAuthorized {
            let granted = await requestAccess()
            guard !DecoySessionState.shared.isDecoy else { return }
            guard granted else {
                if isDemoMode {
                    self.candidates = demoDiscoveredCandidates()
                    self.statusMessage = String(localized: "Demo candidates loaded (Photos permission not granted)")
                } else {
                    self.candidates = []
                    self.statusMessage = String(localized: "Photos access is denied. Enable Photos access in Settings to scan your library.")
                }
                return
            }
        }

        isScanning = true
        scanCancelled = false
        scanProgress = 0
        autoImportedCount = 0
        statusMessage = String(localized: "Collecting unscanned screenshots and photos…")
        beginBackgroundGraceWindow()

        scanGeneration += 1
        let scan = scanGeneration
        await runFullScan(scan, isDemoMode: isDemoMode)

        await saveScanProgress()
        guard scan == scanGeneration else { return }
        endBackgroundGraceWindow()
        isScanning = false
        scanCancelled = false
        scanTask = nil
    }

    private func runFullScan(_ scan: Int, isDemoMode: Bool) async {
        // Let SwiftUI render the scanning state and Stop button before PhotoKit work starts.
        await Task.yield()
        guard isCurrentScan(scan) else { return }

        if let reason = PhotoScanPauseReason.current {
            hasMoreToScan = true
            statusMessage = reason.message
            return
        }

        let loadedIds = await loadScannedIds()
        guard isCurrentScan(scan) else { return }
        guard let alreadyScanned = loadedIds else {
            hasMoreToScan = true
            statusMessage = String(localized: "Couldn't read the scan history. Try again.")
            return
        }

        // Only identifiers are kept for the whole library; the assets are fetched a page at a time.
        // Documents already waiting for a decision need no second look, unless auto-import was turned
        // on since and can now save them.
        let undecidedIds = autoImportEnabled ? [] : candidates.compactMap(\.assetLocalIdentifier)
        let scanQueue = await Self.collectUnscannedPhotos(excluding: alreadyScanned.union(undecidedIds))
        guard isCurrentScan(scan) else { return }

        if scanCancelled || Task.isCancelled {
            hasMoreToScan = true
            statusMessage = String(localized: "Scan paused — progress saved.")
            return
        }

        hasMoreToScan = false

        if scanQueue.isEmpty {
            if !undecidedIds.isEmpty {
                self.statusMessage = String(localized: "All photos scanned — import or dismiss the documents below.")
            } else if !alreadyScanned.isEmpty {
                self.statusMessage = String(localized: "All photos in your library have been scanned.")
            } else if isDemoMode {
                self.candidates = demoDiscoveredCandidates()
                self.statusMessage = String(localized: "Found 3 demo candidate documents ready for ingestion")
            } else if isLimitedAccess {
                self.statusMessage = String(localized: "No photos selected. Allow Full Photos access in Settings or select photos to scan.")
            } else {
                self.statusMessage = String(localized: "No photos found in your Apple Photos library.")
            }
            return
        }

        let total = scanQueue.count
        var loadedImagesCount = 0
        var page: [String: PHAsset] = [:]
        var pauseReason: PhotoScanPauseReason?

        for (index, entry) in scanQueue.enumerated() {
            if scanCancelled || Task.isCancelled { break }
            pauseReason = PhotoScanPauseReason.current
            if pauseReason != nil { break }
            if index % Self.assetPageSize == 0 {
                let pageIds = scanQueue[index..<min(index + Self.assetPageSize, total)].map(\.id)
                page = await Self.fetchAssets(withIds: pageIds)
                guard isCurrentScan(scan) else { return }
            }
            scanProgress = Double(index) / Double(total)
            if autoImportEnabled && autoImportedCount > 0 {
                statusMessage = String(localized: "Scanning \(index + 1) of \(total) • \(autoImportedCount) saved to vault")
            } else {
                statusMessage = String(localized: "Scanning photo \(index + 1) of \(total)…")
            }
            await Task.yield()
            guard isCurrentScan(scan) else { return }

            // Missing when the photo was deleted after the scan started.
            guard let asset = page[entry.id] else { continue }
            let isScreenshot = entry.isScreenshot
            let assetId = entry.id
            let creationDate = asset.creationDate

            let reading: PhotoReading? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                guard let image = await Self.loadImageForReading(asset) else {
                    return nil
                }
                guard !Task.isCancelled else { return nil }
                return Self.readPhoto(image)
            }.value

            guard isCurrentScan(scan) else { return }
            if scanCancelled || Task.isCancelled { break }

            if let reading {
                loadedImagesCount += 1
                let document = analyzeOcrForDocument(
                    id: assetId,
                    text: reading.text,
                    photoLabels: reading.labels,
                    isScreenshot: isScreenshot,
                    creationDate: creationDate
                )
                await recordScannedPhoto(assetId, document: document, scan: scan)
                guard isCurrentScan(scan) else { return }
                if loadedImagesCount % Self.checkpointInterval == 0 {
                    await saveScanProgress()
                    guard isCurrentScan(scan) else { return }
                }
            }
        }

        if let pauseReason {
            hasMoreToScan = true
            statusMessage = pauseReason.message
            return
        }

        scanProgress = 1.0
        if scanCancelled || Task.isCancelled {
            hasMoreToScan = true
            self.statusMessage = String(localized: "Scan paused after \(loadedImagesCount) photos — tap Scan to continue.")
            return
        }

        if autoImportEnabled {
            if autoImportedCount > 0 {
                self.statusMessage = String(localized: "Finished scanning \(loadedImagesCount) photos — automatically saved \(autoImportedCount) documents to your vault.")
            } else if loadedImagesCount == 0 {
                self.statusMessage = String(localized: "Could not load images from Photos (check iCloud connection or Photos permission).")
            } else {
                self.statusMessage = String(localized: "Scanned \(loadedImagesCount) photos — no document text detected.")
            }
        } else if candidates.isEmpty {
            if isDemoMode {
                self.candidates = demoDiscoveredCandidates()
                self.statusMessage = String(localized: "Found 3 demo candidate documents ready for ingestion")
            } else if loadedImagesCount == 0 {
                self.statusMessage = String(localized: "Could not load images from Photos (check iCloud connection or Photos permission).")
            } else {
                self.statusMessage = String(localized: "Scanned \(loadedImagesCount) photos — no document text detected.")
            }
        } else {
            self.statusMessage = String(localized: "Discovered \(candidates.count) document candidates from \(loadedImagesCount) photos")
        }
    }

    /// Applies the result of reading one photo during a full scan.
    func recordScannedPhoto(_ assetId: String, document: DiscoveredDocument?, scan: Int) async {
        guard isCurrentScan(scan) else { return }
        guard let document else {
            await history.markScanned(assetId)
            return
        }
        if autoImportEnabled {
            let outcome = await ingestCandidate(document)
            guard isCurrentScan(scan) else { return }
            if outcome == .imported { autoImportedCount += 1 }
        } else if !candidates.contains(where: { $0.id == document.id }) {
            // Not marked as scanned until it is imported or dismissed: candidates live only in
            // memory, so after a restart the next scan has to find this photo again.
            candidates.append(document)
        }
    }

    /// The user does not want this document; its photo is not offered again unless history is reset.
    func dismissCandidate(_ candidate: DiscoveredDocument) async {
        candidates.removeAll { $0.id == candidate.id }
        guard let assetId = candidate.assetLocalIdentifier else { return }
        await history.markScanned(assetId)
        await saveScanProgress()
    }

    private struct QueuedPhoto: Sendable {
        let id: String
        let isScreenshot: Bool
    }

    /// Unscanned photos off the main thread: the Screenshots album first, then the camera roll,
    /// both newest to oldest.
    private nonisolated static func collectUnscannedPhotos(excluding scanned: Set<String>) async -> [QueuedPhoto] {
        let task: Task<[QueuedPhoto], Never> = Task.detached(priority: .utility) {
            var queue: [QueuedPhoto] = []
            var seenIds = Set<String>()

            func collect(_ assets: PHFetchResult<PHAsset>, allScreenshots: Bool) {
                for index in 0..<assets.count {
                    if Task.isCancelled { return }
                    autoreleasepool {
                        let asset = assets.object(at: index)
                        let id = asset.localIdentifier
                        guard !scanned.contains(id), seenIds.insert(id).inserted else { return }
                        let isScreenshot = allScreenshots || asset.mediaSubtypes.contains(.photoScreenshot)
                        queue.append(QueuedPhoto(id: id, isScreenshot: isScreenshot))
                    }
                }
            }

            let newestFirst = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let screenshotAlbums = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum,
                subtype: .smartAlbumScreenshots,
                options: nil
            )
            if let screenshotsAlbum = screenshotAlbums.firstObject {
                let options = PHFetchOptions()
                options.sortDescriptors = newestFirst
                options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
                collect(PHAsset.fetchAssets(in: screenshotsAlbum, options: options), allScreenshots: true)
            }

            let options = PHFetchOptions()
            options.sortDescriptors = newestFirst
            collect(PHAsset.fetchAssets(with: .image, options: options), allScreenshots: false)
            return queue
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private nonisolated static func fetchAssets(withIds ids: [String]) async -> [String: PHAsset] {
        await Task.detached(priority: .utility) {
            var assets: [String: PHAsset] = [:]
            PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
                assets[asset.localIdentifier] = asset
            }
            return assets
        }.value
    }

    /// Full quality first: the quick preview can be too small to read. The preview is the fallback
    /// when the photo is in iCloud and does not arrive in time.
    private nonisolated static func loadImageForReading(_ asset: PHAsset) async -> UIImage? {
        let size = CGSize(width: 1200, height: 1600)
        if let image = await loadImage(for: asset, targetSize: size) { return image }
        guard !Task.isCancelled else { return nil }
        return await loadImage(for: asset, targetSize: size, fastDelivery: true)
    }

    private nonisolated static func loadImage(
        for asset: PHAsset,
        targetSize: CGSize,
        fastDelivery: Bool = false,
        timeoutSeconds: Double = 5.0
    ) async -> UIImage? {
        final class RequestState: @unchecked Sendable {
            private let lock = NSLock()
            private var resumed = false
            private var requestID: PHImageRequestID = PHInvalidImageRequestID
            private var continuation: CheckedContinuation<UIImage?, Never>?

            @discardableResult
            func attach(continuation: CheckedContinuation<UIImage?, Never>) -> Bool {
                lock.lock()
                if resumed {
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return false
                }
                self.continuation = continuation
                lock.unlock()
                return true
            }

            func setRequestID(_ id: PHImageRequestID) {
                lock.lock()
                let alreadyDone = resumed
                if !alreadyDone { requestID = id }
                lock.unlock()
                if alreadyDone && id != PHInvalidImageRequestID {
                    PHImageManager.default().cancelImageRequest(id)
                }
            }

            func finish(with image: UIImage?) {
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                resumed = true
                let cont = continuation
                continuation = nil
                let id = requestID
                requestID = PHInvalidImageRequestID
                lock.unlock()

                if image == nil && id != PHInvalidImageRequestID {
                    PHImageManager.default().cancelImageRequest(id)
                }
                cont?.resume(returning: image)
            }
        }

        let state = RequestState()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard state.attach(continuation: continuation) else { return }

                let options = PHImageRequestOptions()
                options.isSynchronous = false
                options.deliveryMode = fastDelivery ? .fastFormat : .highQualityFormat
                options.resizeMode = .fast
                options.isNetworkAccessAllowed = true

                let reqID = PHImageManager.default().requestImage(
                    for: asset,
                    targetSize: targetSize,
                    contentMode: .aspectFit,
                    options: options
                ) { image, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let hasError = info?[PHImageErrorKey] != nil
                    if !fastDelivery && isDegraded && !isCancelled && !hasError {
                        return
                    }
                    state.finish(with: image)
                }
                state.setRequestID(reqID)

                // Hard timeout so stalled iCloud Photos requests never hang the scanner.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                    state.finish(with: nil)
                }
            }
        } onCancel: {
            state.finish(with: nil)
        }
    }

    private struct PhotoReading: Sendable {
        let text: String
        let labels: [String]
    }

    /// Photos without text cannot be documents, so they are not looked at any further.
    private nonisolated static func readPhoto(_ image: UIImage) -> PhotoReading {
        let text = performFastOcr(on: image)
        guard !text.isEmpty, let cgImage = image.cgImage else { return PhotoReading(text: text, labels: []) }
        let labels = autoreleasepool {
            DocumentIntelligenceService.photoLabels(using: VNImageRequestHandler(
                cgImage: cgImage,
                orientation: cgImageOrientation(from: image.imageOrientation),
                options: [:]
            ))
        }
        return PhotoReading(text: text, labels: labels)
    }

    func performFastOcr(on image: UIImage) -> String {
        Self.performFastOcr(on: image)
    }

    nonisolated static func performFastOcr(on image: UIImage) -> String {
        autoreleasepool {
            guard let cgImage = image.cgImage else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = DocumentIntelligenceService.recognitionLanguages

            let orientation = cgImageOrientation(from: image.imageOrientation)
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
                guard let observations = request.results else { return "" }
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                return lines.joined(separator: "\n")
            } catch {
                return ""
            }
        }
    }

    private nonisolated static func cgImageOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private func analyzeOcrForDocument(
        id: String,
        text: String,
        photoLabels: [String] = [],
        isScreenshot: Bool = false,
        creationDate: Date? = nil
    ) -> DiscoveredDocument? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let lower = trimmed.lowercased()
        let fallbackDate = creationDate?.formatted(date: .abbreviated, time: .omitted)

        let classified = DocumentIntelligenceService.shared.classify(trimmed, photoLabels: photoLabels)
        let detectedDate = extractDate(from: trimmed) ?? fallbackDate
        let detectedAmount = extractPrice(from: trimmed)

        if classified.lens != "GENERAL" && classified.lens != "MEDIA" {
            var meta: [(String, String)] = [
                ("Document Type", classified.docType),
                ("Lens", classified.lens)
            ]
            if let amt = detectedAmount { meta.append(("Total Amount", amt)) }
            if let dt = detectedDate { meta.append(("Date", dt)) }

            let category: String
            switch classified.lens {
            case "TRAVEL": category = "Travel"
            case "HEALTH": category = "Health"
            case "BUREAUCRACY": category = "Document"
            default: category = "Receipt"
            }

            return DiscoveredDocument(
                id: id,
                assetLocalIdentifier: id,
                title: extractMerchantOrTitle(from: trimmed, fallback: classified.docType),
                category: category,
                lens: classified.lens,
                detectedDate: detectedDate,
                detectedAmount: detectedAmount,
                rawOcrText: trimmed,
                metadata: meta,
                isSelected: true
            )
        } else if isScreenshot && trimmed.count >= 40 && [
            "confirmation", "reference", "ref #", "order #", "booking", "account", "policy",
            "member id", "serial", "tracking", "shipment", "delivered", "appointment",
            "رقم الطلب", "رقم المرجع", "تأكيد", "شحنة", "موعد", "حساب"
        ].filter({ lower.contains($0) }).count >= 2 {
            var meta: [(String, String)] = [("Document Type", "Document Screenshot"), ("Lens", "GENERAL")]
            if let dt = detectedDate { meta.append(("Date", dt)) }
            return DiscoveredDocument(
                id: id,
                assetLocalIdentifier: id,
                title: extractMerchantOrTitle(from: trimmed, fallback: String(localized: "Saved Document")),
                category: "Document",
                lens: "GENERAL",
                detectedDate: detectedDate,
                detectedAmount: nil,
                rawOcrText: trimmed,
                metadata: meta,
                isSelected: true
            )
        }

        return nil
    }

    private func extractPrice(from text: String) -> String? {
        let normalized = DocumentIntelligenceService.normalizeArabicNumerals(text)
        let pattern = #"(?:(?:\$|€|£|USD|EUR|GBP|SAR|AED|EGP)\s*[0-9]+(?:[.,][0-9]{2})?|[0-9]+(?:[.,][0-9]{2})\s*(?:USD|EUR|GBP|SAR|AED|EGP|ر\.س|د\.إ|ج\.م))"#
        if let match = normalized.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(normalized[match]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func extractDate(from text: String) -> String? {
        let normalized = DocumentIntelligenceService.normalizeArabicNumerals(text)
        if let match = normalized.range(of: #"\b(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}[-/]\d{1,2}[-/]\d{2,4})\b"#, options: [.regularExpression]) {
            return String(normalized[match])
        }
        return nil
    }

    private static let uiChromeNoise: Set<String> = [
        "5g", "4g", "lte", "wi-fi", "wifi", "back", "done", "close", "cancel", "edit",
        "share", "search", "messages", "whatsapp", "safari", "chrome", "settings",
        "home", "today", "yesterday", "all photos", "camera", "screenshots", "icloud",
        "ok", "yes", "no", "next", "continue", "skip", "more", "menu", "copy", "save",
        "رجوع", "تم", "إلغاء", "بحث", "مشاركة", "تعديل", "إغلاق", "حفظ", "التالي"
    ]

    private func meaningfulOcrLines(from text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard line.count >= 4 && line.count <= 70 else { return false }
                let lower = line.lowercased()
                if Self.uiChromeNoise.contains(lower) { return false }
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") { return false }
                // Skip time-of-day status bar strings like "10:42 AM" or "22:15"
                if line.range(of: #"^\d{1,2}:\d{2}(?:\s*[APap][Mm])?$"#, options: .regularExpression) != nil { return false }
                // Require at least 3 letters (Latin or Arabic) so pure numbers/codes/symbols aren't picked as titles
                let letterCount = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                return letterCount >= 3
            }
    }

    private func extractMerchantOrTitle(from text: String, fallback: String) -> String {
        let lines = meaningfulOcrLines(from: text)
        // Prefer concise header-like lines (4..38 chars) near the top of the document.
        if let header = lines.prefix(6).first(where: { $0.count >= 4 && $0.count <= 38 }) {
            if header.lowercased() == fallback.lowercased() { return fallback }
            return "\(header) — \(fallback)"
        }
        if let first = lines.first {
            return String(first.prefix(38))
        }
        return fallback
    }

    private func buildCleanSummary(for candidate: DiscoveredDocument) -> String {
        var parts: [String] = [candidate.category]
        if let amt = candidate.detectedAmount, !amt.isEmpty {
            parts.append(amt)
        }
        if let dt = candidate.detectedDate, !dt.isEmpty {
            parts.append(dt)
        }
        let header = parts.joined(separator: " • ")
        let lines = meaningfulOcrLines(from: candidate.rawOcrText)
        let titleBase = candidate.title.components(separatedBy: " — ").first?.lowercased() ?? ""
        if let detail = lines.first(where: { $0.lowercased() != titleBase && $0.count >= 8 }) {
            return "\(header) — \(String(detail.prefix(80)))"
        }
        return header
    }

    /// Imports a document unless its photo already has an item in the vault. The photo counts as
    /// scanned once it is in the vault; a failed import stays unscanned so a later scan retries it.
    func ingestCandidate(_ candidate: DiscoveredDocument) async -> PhotoImportOutcome {
        guard !DecoySessionState.shared.isDecoy else { return .failed }
        guard let assetId = candidate.assetLocalIdentifier else {
            return await importCandidate(candidate) == nil ? .failed : .imported
        }
        switch await history.claimImport(assetId, itemExists: { await Self.vaultItemExists($0) }) {
        case .unavailable:
            return .failed
        case .alreadyImported:
            await history.markScanned(assetId)
            await saveScanProgress()
            candidates.removeAll { $0.id == candidate.id }
            return .alreadyImported
        case .granted:
            let itemId = await importCandidate(candidate)
            await history.finishImport(assetId, itemId: itemId)
            await saveScanProgress()
            return itemId == nil ? .failed : .imported
        }
    }

    private static func vaultItemExists(_ itemId: String) async -> Bool {
        await withCheckedContinuation { continuation in
            IosVaultBridge.shared.loadItemDetail(id: itemId) { detail in
                continuation.resume(returning: detail != nil)
            }
        }
    }

    /// Returns the vault item id, or nil when the import failed.
    private func importCandidate(_ candidate: DiscoveredDocument) async -> String? {
        let metadataPairs = candidate.metadata
        var metaDict: [String: String] = [:]
        for (k, v) in metadataPairs { metaDict[k] = v }
        let metaData = (try? JSONSerialization.data(withJSONObject: metaDict, options: [])) ?? Data()
        let metaJson = String(data: metaData, encoding: .utf8) ?? "{}"

        // Prefer saving the user's real photo/screenshot from Apple Photos; fall back to rendered card only for demo items.
        var resolvedImage: UIImage? = nil
        if let localId = candidate.assetLocalIdentifier {
            resolvedImage = await Task.detached(priority: .utility) {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil)
                guard let asset = assets.firstObject else { return nil }
                return await Self.loadImage(for: asset, targetSize: CGSize(width: 1400, height: 1900))
            }.value
        }

        let finalImage = resolvedImage ?? DocumentCardRenderer.renderCard(
            title: candidate.title,
            category: candidate.category,
            metadata: metadataPairs,
            accentColor: candidate.lens == "TRAVEL" ? .systemBlue : (candidate.lens == "HEALTH" ? .systemRed : .systemGreen)
        )

        let tempPath: String? = await Task.detached(priority: .utility) {
            guard let jpeg = finalImage.jpegData(compressionQuality: 0.85) else { return nil }
            let path = NSTemporaryDirectory() + "discovered-\(UUID().uuidString).jpg"
            guard FileManager.default.createFile(
                atPath: path,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { return nil }
            return path
        }.value

        guard let tempPath else { return nil }

        // Run full Vision AI intelligence (same engine as the Vision AI button) on the discovered
        // document so imported photos get rich titles, summaries, metadata, expiry dates, and
        // evidence bounding-box highlights automatically.
        var finalTitle = candidate.title
        var finalSummary = buildCleanSummary(for: candidate)
        var finalRawOcr = candidate.rawOcrText
        var finalMetaJson = metaJson
        var finalLens = candidate.lens
        var finalExpiryMs: Int64 = 0
        var finalCoordsJson = "{}"
        var detectedExpiryDate: Date? = nil

        if resolvedImage != nil {
            let visionResult = await DocumentIntelligenceService.shared.analyze(image: finalImage)
            if !visionResult.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finalRawOcr = visionResult.rawText
            }
            if !visionResult.inferredTitle.isEmpty &&
                visionResult.inferredTitle != "Document" &&
                visionResult.inferredTitle != "Photo" {
                finalTitle = visionResult.inferredTitle
            }
            if !visionResult.inferredSummary.isEmpty {
                finalSummary = visionResult.inferredSummary
            }
            if !visionResult.metadata.isEmpty {
                finalMetaJson = visionResult.metadataJson
            }
            if !visionResult.inferredLens.isEmpty {
                finalLens = visionResult.inferredLens
            }
            if !visionResult.evidenceCoordinates.isEmpty {
                finalCoordsJson = visionResult.coordinatesJson
            }
            if let expiry = visionResult.detectedExpiryDate {
                detectedExpiryDate = expiry
                finalExpiryMs = Int64(expiry.timeIntervalSince1970 * 1000)
            }
        }

        let importedItemId: String? = await withCheckedContinuation { continuation in
            bridge.importCapturedDocument(
                tempPath: tempPath,
                sourceName: "GALLERY",
                title: finalTitle,
                summary: finalSummary,
                rawOcrText: finalRawOcr,
                parsedMetadataJson: finalMetaJson,
                lensTags: [finalLens],
                primaryLensId: finalLens,
                expiryDateMillis: finalExpiryMs,
                evidenceCoordinatesJson: finalCoordsJson
            ) { itemId in
                try? FileManager.default.removeItem(atPath: tempPath)
                continuation.resume(returning: itemId)
            }
        }
        if let importedItemId {
            if let expiry = detectedExpiryDate {
                VaultNotificationScheduler.syncAlerts(itemId: importedItemId, expiryDate: expiry, alertDate: nil)
            }
            candidates.removeAll { $0.id == candidate.id }
        }
        return importedItemId
    }

    func ingestAllCandidates() async -> Int {
        guard !isIngestingAll, !DecoySessionState.shared.isDecoy else { return 0 }
        isIngestingAll = true
        defer { isIngestingAll = false }

        let snapshot = candidates
        let total = snapshot.count
        var count = 0
        for (index, c) in snapshot.enumerated() {
            guard !DecoySessionState.shared.isDecoy else { return count }
            self.statusMessage = String(localized: "Importing \(index + 1) of \(total)…")
            if await ingestCandidate(c) == .imported {
                count += 1
            }
        }
        guard !DecoySessionState.shared.isDecoy else { return count }
        self.statusMessage = String(localized: "Ingested \(count) documents into your encrypted vault!")
        return count
    }

    private func demoDiscoveredCandidates() -> [DiscoveredDocument] {
        return [
            DiscoveredDocument(
                id: "demo-photo-1",
                assetLocalIdentifier: nil,
                title: "Whole Foods Market Receipt",
                category: "Grocery Receipt",
                lens: "MONEY",
                detectedDate: "Yesterday",
                detectedAmount: "$48.20",
                rawOcrText: "WHOLE FOODS MARKET\nOrganic Produce, Bakery, Dairy\nTOTAL: $48.20\nVISA Ending in 4102\nThank you for shopping!",
                metadata: [
                    ("Document Type", "Receipt"),
                    ("Merchant", "Whole Foods Market"),
                    ("Total Amount", "$48.20"),
                    ("Payment", "Apple Pay (Visa)")
                ],
                isSelected: true
            ),
            DiscoveredDocument(
                id: "demo-photo-2",
                assetLocalIdentifier: nil,
                title: "Emirates Airline E-Ticket",
                category: "Flight E-Ticket",
                lens: "TRAVEL",
                detectedDate: "Next Week",
                detectedAmount: "$840.00",
                rawOcrText: "EMIRATES AIRLINES\nPASSENGER: MORGAN / ALEX\nFLIGHT: EK 203\nFROM: DUBAI TO: NEW YORK\nETKT: 1762849102847",
                metadata: [
                    ("Document Type", "E-Ticket"),
                    ("Airline", "Emirates"),
                    ("Route", "DXB -> JFK"),
                    ("Flight", "EK 203")
                ],
                isSelected: true
            ),
            DiscoveredDocument(
                id: "demo-photo-3",
                assetLocalIdentifier: nil,
                title: "Metropolitan Clinic Prescription",
                category: "Prescription",
                lens: "HEALTH",
                detectedDate: "Oct 15, 2026",
                detectedAmount: nil,
                rawOcrText: "METROPOLITAN CLINIC\nDr. Marcus Vance, MD\nRx: Amoxicillin 500mg\nSig: 1 Cap 3x daily\nRefills: 2",
                metadata: [
                    ("Document Type", "Prescription"),
                    ("Doctor", "Dr. Marcus Vance, MD"),
                    ("Medication", "Amoxicillin 500mg"),
                    ("Refills", "2 Remaining")
                ],
                isSelected: true
            )
        ]
    }
}

// MARK: - 2. Batch Files & PDF Importer

@MainActor
final class BatchFilesImporter: ObservableObject {
    static let shared = BatchFilesImporter()

    @Published var isImporting: Bool = false
    @Published var importMessage: String = ""

    private let bridge = IosVaultBridge.shared

    func importFiles(urls: [URL]) async -> Int {
        isImporting = true
        importMessage = String(localized: "Importing \(urls.count) files…")
        defer { isImporting = false }

        var successCount = 0

        for (index, url) in urls.enumerated() {
            let shouldStop = url.startAccessingSecurityScopedResource()
            defer {
                if shouldStop { url.stopAccessingSecurityScopedResource() }
            }

            importMessage = String(localized: "Processing \(index + 1) of \(urls.count): \(url.lastPathComponent)…")

            let ext = url.pathExtension.lowercased()
            let title = url.deletingPathExtension().lastPathComponent

            if ext == "pdf" {
                let extracted: (text: String, thumb: UIImage)? = await Task.detached(priority: .userInitiated) {
                    guard let doc = PDFDocument(url: url) else { return nil }
                    let pageCount = doc.pageCount
                    var text = (0..<min(3, pageCount))
                        .compactMap { doc.page(at: $0)?.string }
                        .joined(separator: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let thumb = doc.page(at: 0)?.thumbnail(of: CGSize(width: 1000, height: 1400), for: .mediaBox) ?? UIImage()
                    if text.count < 15 {
                        // Scanned PDF without embedded text layer: run bilingual Vision OCR on page 1.
                        let ocr = PhotoLibraryScanner.performFastOcr(on: thumb)
                        if !ocr.isEmpty { text = ocr }
                    }
                    return (text, thumb)
                }.value
                if let extracted {
                    let analysis = await DocumentIntelligenceService.shared.analyze(image: extracted.thumb)
                    let finalTitle = (analysis.inferredTitle.isEmpty || analysis.inferredTitle == "Document" || analysis.inferredTitle == "Photo") ? title : analysis.inferredTitle
                    let finalText = extracted.text.count >= analysis.rawText.count ? extracted.text : analysis.rawText
                    let finalLens = analysis.inferredLens.isEmpty ? inferLensFromText(finalText.isEmpty ? title : finalText) : analysis.inferredLens
                    if await saveImportedFile(
                        title: finalTitle,
                        summary: analysis.inferredSummary,
                        text: finalText,
                        thumbnail: extracted.thumb,
                        lens: finalLens,
                        metadataJson: analysis.metadata.isEmpty ? nil : analysis.metadataJson,
                        coordinatesJson: analysis.evidenceCoordinates.isEmpty ? "{}" : analysis.coordinatesJson,
                        expiryDate: analysis.detectedExpiryDate,
                        source: "FILES_PDF"
                    ) {
                        successCount += 1
                    }
                }
            } else if ["jpg", "jpeg", "png", "heic", "webp"].contains(ext) {
                let image: UIImage? = await Task.detached(priority: .userInitiated) {
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return UIImage(data: data)
                }.value
                if let image {
                    let analysis = await DocumentIntelligenceService.shared.analyze(image: image)
                    let finalTitle = (analysis.inferredTitle.isEmpty || analysis.inferredTitle == "Document" || analysis.inferredTitle == "Photo") ? title : analysis.inferredTitle
                    if await saveImportedFile(
                        title: finalTitle,
                        summary: analysis.inferredSummary,
                        text: analysis.rawText,
                        thumbnail: image,
                        lens: analysis.inferredLens,
                        metadataJson: analysis.metadata.isEmpty ? nil : analysis.metadataJson,
                        coordinatesJson: analysis.evidenceCoordinates.isEmpty ? "{}" : analysis.coordinatesJson,
                        expiryDate: analysis.detectedExpiryDate,
                        source: "FILES_IMAGE"
                    ) {
                        successCount += 1
                    }
                }
            } else if ["txt", "csv", "json"].contains(ext) {
                let text: String? = await Task.detached(priority: .userInitiated) {
                    try? String(contentsOf: url, encoding: .utf8)
                }.value
                if let text {
                    let lens = inferLensFromText(text)
                    let thumb = DocumentCardRenderer.renderCard(
                        title: title,
                        category: ext.uppercased(),
                        metadata: [("Type", ext.uppercased()), ("Characters", "\(text.count)")],
                        accentColor: .systemTeal
                    )
                    if await saveImportedFile(
                        title: title,
                        summary: nil,
                        text: text,
                        thumbnail: thumb,
                        lens: lens,
                        metadataJson: nil,
                        coordinatesJson: "{}",
                        expiryDate: nil,
                        source: "FILES_TEXT"
                    ) {
                        successCount += 1
                    }
                }
            }
        }

        importMessage = String(localized: "Successfully imported \(successCount) documents!")
        return successCount
    }

    private func inferLensFromText(_ text: String) -> String {
        DocumentIntelligenceService.shared.classifyTextOnly(text).lens
    }

    private func saveImportedFile(
        title: String,
        summary: String?,
        text: String,
        thumbnail: UIImage,
        lens: String,
        metadataJson: String?,
        coordinatesJson: String,
        expiryDate: Date?,
        source: String
    ) async -> Bool {
        let tempPath: String? = await Task.detached(priority: .utility) {
            guard let jpeg = thumbnail.jpegData(compressionQuality: 0.85) else { return nil }
            let path = NSTemporaryDirectory() + "batch-\(UUID().uuidString).jpg"
            guard FileManager.default.createFile(
                atPath: path,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { return nil }
            return path
        }.value
        guard let tempPath else { return false }

        let resolvedMetaJson: String
        if let metadataJson {
            resolvedMetaJson = metadataJson
        } else {
            let metaDict: [String: String] = [
                "Document Type": "Imported File",
                "File Name": title,
                "Date": Date().formatted(date: .abbreviated, time: .shortened),
                "Lens": lens
            ]
            let metaData = (try? JSONSerialization.data(withJSONObject: metaDict, options: [])) ?? Data()
            resolvedMetaJson = String(data: metaData, encoding: .utf8) ?? "{}"
        }
        let expiryMs = expiryDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0

        let itemId: String? = await withCheckedContinuation { continuation in
            bridge.importCapturedDocument(
                tempPath: tempPath,
                sourceName: "MANUAL",
                title: title,
                summary: summary ?? "Imported document: \(title)",
                rawOcrText: text.isEmpty ? "Imported document \(title)" : text,
                parsedMetadataJson: resolvedMetaJson,
                lensTags: [lens],
                primaryLensId: lens,
                expiryDateMillis: expiryMs,
                evidenceCoordinatesJson: coordinatesJson
            ) { id in
                try? FileManager.default.removeItem(atPath: tempPath)
                continuation.resume(returning: id)
            }
        }
        if let itemId, let expiryDate {
            VaultNotificationScheduler.syncAlerts(itemId: itemId, expiryDate: expiryDate, alertDate: nil)
        }
        return itemId != nil
    }
}

// MARK: - 3. Curated Life Starter Packs Engine

@MainActor
final class LifeStarterPacksEngine: ObservableObject {
    static let shared = LifeStarterPacksEngine()

    @Published var availablePacks: [StarterPack] = []
    @Published var isDeploying: Bool = false
    @Published var deployedPackMessage: String? = nil

    private let bridge = IosVaultBridge.shared

    init() {
        self.availablePacks = [
            buildTravelerPack(),
            buildVehiclePack(),
            buildHomePack(),
            buildHealthPack()
        ]
    }

    func deployPack(_ pack: StarterPack) async -> Int {
        isDeploying = true
        deployedPackMessage = String(localized: "Deploying \(pack.title)…")
        defer { isDeploying = false }

        var count = 0
        for item in pack.items {
            let cardImage = DocumentCardRenderer.renderCard(
                title: item.title,
                category: item.category,
                metadata: item.metadata,
                accentColor: item.accentColor
            )

            guard let jpeg = cardImage.jpegData(compressionQuality: 0.85) else { continue }
            let tempPath = NSTemporaryDirectory() + "pack-\(UUID().uuidString).jpg"
            FileManager.default.createFile(atPath: tempPath, contents: jpeg, attributes: [.protectionKey: FileProtectionType.complete])

            var metaDict: [String: String] = [:]
            for (k, v) in item.metadata { metaDict[k] = v }
            let metaData = (try? JSONSerialization.data(withJSONObject: metaDict, options: [])) ?? Data()
            let metaJson = String(data: metaData, encoding: .utf8) ?? "{}"

            let expiryMillis: Int64 = (item.expiryDaysFromNow != nil)
                ? Int64(Date().addingTimeInterval(Double(item.expiryDaysFromNow!) * 86400).timeIntervalSince1970 * 1000)
                : 0

            let success = await withCheckedContinuation { continuation in
                bridge.importCapturedDocument(
                    tempPath: tempPath,
                    sourceName: "MANUAL",
                    title: item.title,
                    summary: item.summary,
                    rawOcrText: item.rawText,
                    parsedMetadataJson: metaJson,
                    lensTags: [item.lens],
                    primaryLensId: item.lens,
                    expiryDateMillis: expiryMillis,
                    evidenceCoordinatesJson: "{}"
                ) { itemId in
                    try? FileManager.default.removeItem(atPath: tempPath)
                    continuation.resume(returning: itemId != nil)
                }
            }

            if success { count += 1 }
        }

        deployedPackMessage = String(localized: "Deployed \(count) items from \(pack.title)!")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return count
    }

    private func buildTravelerPack() -> StarterPack {
        StarterPack(
            id: "pack-traveler",
            title: "Traveler & Explorer Pack",
            subtitle: "Passport tracker, flight boarding pass, and travel insurance",
            icon: "airplane.circle.fill",
            gradient: [Color.blue, Color.cyan],
            items: [
                StarterPackItem(
                    id: "item-passport",
                    title: "International Passport Record",
                    category: "Passport & ID",
                    lens: "BUREAUCRACY",
                    summary: "Primary passport valid for international travel. Tracks 6-month entry validity window.",
                    rawText: "PASSPORT / PASSEPORT\nType: P  Country: USA\nName: MORGAN, ALEX\nNationality: UNITED STATES\nDate of Expiry: 14 NOV 2030",
                    metadata: [
                        ("Document Type", "Passport"),
                        ("Nationality", "United States"),
                        ("Validity", "Valid (>6 months)"),
                        ("Alert Window", "6 Months Prior")
                    ],
                    expiryDaysFromNow: 1460,
                    accentColor: .systemPurple
                ),
                StarterPackItem(
                    id: "item-flight",
                    title: "Emirates Flight EK 203 Boarding Pass",
                    category: "Boarding Pass",
                    lens: "TRAVEL",
                    summary: "Upcoming flight Dubai (DXB) to New York (JFK). Seat 14A, Gate B22.",
                    rawText: "EMIRATES AIRLINES\nPASSENGER: MORGAN / ALEX\nFLIGHT: EK 203\nFROM: DUBAI (DXB) TO: NEW YORK (JFK)\nSEAT: 14A  GATE: B22\nETKT: 1762849102847",
                    metadata: [
                        ("Document Type", "Boarding Pass"),
                        ("Airline", "Emirates"),
                        ("Flight #", "EK 203"),
                        ("Seat", "14A (Business)"),
                        ("Departure", "DXB Terminal 3")
                    ],
                    expiryDaysFromNow: 14,
                    accentColor: .systemBlue
                ),
                StarterPackItem(
                    id: "item-travel-insurance",
                    title: "Allianz Global Travel Insurance",
                    category: "Insurance Policy",
                    lens: "MONEY",
                    summary: "Comprehensive multi-trip travel protection policy with medical coverage up to $500,000.",
                    rawText: "ALLIANZ GLOBAL ASSISTANCE\nPolicy #: ALZ-89210-TRV\nCoverage: Medical Emergency ($500k), Trip Cancellation\nEmergency Hotline: +1-800-555-0199",
                    metadata: [
                        ("Document Type", "Insurance Policy"),
                        ("Insurer", "Allianz Global"),
                        ("Policy Number", "ALZ-89210-TRV"),
                        ("Coverage", "Worldwide Comprehensive")
                    ],
                    expiryDaysFromNow: 300,
                    accentColor: .systemTeal
                )
            ]
        )
    }

    private func buildVehiclePack() -> StarterPack {
        StarterPack(
            id: "pack-vehicle",
            title: "Vehicle & Driver Pack",
            subtitle: "Registration card, auto insurance, and service schedule",
            icon: "car.circle.fill",
            gradient: [Color.green, Color.teal],
            items: [
                StarterPackItem(
                    id: "item-registration",
                    title: "Vehicle Registration Certificate",
                    category: "Registration",
                    lens: "BUREAUCRACY",
                    summary: "State DMV vehicle registration certificate with renewal date tracking.",
                    rawText: "DEPARTMENT OF MOTOR VEHICLES\nVEHICLE REGISTRATION\nMAKE: TESLA  MODEL: MODEL 3  YEAR: 2024\nPLATE: 7XYZ892  VIN: 5YJ3E1EB9PF184920\nEXPIRY: NOV 2027",
                    metadata: [
                        ("Document Type", "Vehicle Registration"),
                        ("Make & Model", "Tesla Model 3"),
                        ("Plate", "7XYZ892"),
                        ("Renewal Period", "Annual")
                    ],
                    expiryDaysFromNow: 365,
                    accentColor: .systemGreen
                ),
                StarterPackItem(
                    id: "item-auto-insurance",
                    title: "GEICO Auto Insurance Card",
                    category: "Auto Insurance",
                    lens: "MONEY",
                    summary: "Active full-coverage auto insurance policy with roadside assistance.",
                    rawText: "GEICO AUTO INSURANCE\nPolicyholder: Alex Morgan\nPolicy #: GEC-49102-09\nCoverage: Comprehensive & Collision\nRoadside Assistance: 1-800-841-3000",
                    metadata: [
                        ("Document Type", "Auto Insurance"),
                        ("Insurer", "GEICO"),
                        ("Policy Number", "GEC-49102-09"),
                        ("Status", "Active")
                    ],
                    expiryDaysFromNow: 180,
                    accentColor: .systemTeal
                ),
                StarterPackItem(
                    id: "item-service-log",
                    title: "Vehicle Maintenance & Inspection Log",
                    category: "Maintenance",
                    lens: "MONEY",
                    summary: "Log of annual inspection, brake check, tire rotation, and battery health.",
                    rawText: "CERTIFIED AUTO SERVICE\nAnnual State Inspection Passed\nTire Rotation & Brake Check: OK\nNext Service Due: In 6 Months / 10,000 Miles",
                    metadata: [
                        ("Document Type", "Inspection Report"),
                        ("Service Facility", "Certified Auto Center"),
                        ("Status", "Passed"),
                        ("Next Service", "6 Months")
                    ],
                    expiryDaysFromNow: 180,
                    accentColor: .systemOrange
                )
            ]
        )
    }

    private func buildHomePack() -> StarterPack {
        StarterPack(
            id: "pack-home",
            title: "Home & Tenant Pack",
            subtitle: "Residential lease, utility bill tracker, and home insurance",
            icon: "house.circle.fill",
            gradient: [Color.orange, Color.yellow],
            items: [
                StarterPackItem(
                    id: "item-lease",
                    title: "Residential Lease Agreement",
                    category: "Rental Lease",
                    lens: "BUREAUCRACY",
                    summary: "12-month residential apartment lease agreement with landlord details and security deposit.",
                    rawText: "RESIDENTIAL LEASE AGREEMENT\nTenant: Alex Morgan\nProperty: 142 Park Avenue, Apt 4B\nMonthly Rent: $2,450  Due: 1st of month\nDeposit: $2,450  Term: 12 Months",
                    metadata: [
                        ("Document Type", "Lease Contract"),
                        ("Monthly Rent", "$2,450"),
                        ("Rent Due Date", "1st of Every Month"),
                        ("Deposit Paid", "$2,450")
                    ],
                    expiryDaysFromNow: 240,
                    accentColor: .systemOrange
                ),
                StarterPackItem(
                    id: "item-utility",
                    title: "ConEdison Electric & Gas Bill",
                    category: "Utility Bill",
                    lens: "MONEY",
                    summary: "Monthly electric and gas utility statement with account number and automatic payment record.",
                    rawText: "CON EDISON ENERGY\nAccount #: 904-1829-410\nBilling Period: Recent Month\nTotal Due: $118.45  Status: Paid via Autopay",
                    metadata: [
                        ("Document Type", "Utility Statement"),
                        ("Provider", "ConEdison"),
                        ("Account #", "904-1829-410"),
                        ("Recent Bill", "$118.45")
                    ],
                    expiryDaysFromNow: 30,
                    accentColor: .systemYellow
                ),
                StarterPackItem(
                    id: "item-home-insurance",
                    title: "Lemonade Renters Insurance Policy",
                    category: "Renters Insurance",
                    lens: "MONEY",
                    summary: "Personal property and personal liability renters insurance policy.",
                    rawText: "LEMONADE INSURANCE COMPANY\nRenters Insurance Policy\nPolicy #: LEM-918204-NYC\nPersonal Property: $40,000  Liability: $100,000",
                    metadata: [
                        ("Document Type", "Renters Insurance"),
                        ("Provider", "Lemonade"),
                        ("Policy Number", "LEM-918204-NYC"),
                        ("Personal Property", "$40,000")
                    ],
                    expiryDaysFromNow: 320,
                    accentColor: .systemPurple
                )
            ]
        )
    }

    private func buildHealthPack() -> StarterPack {
        StarterPack(
            id: "pack-health",
            title: "Family Health & Medical Pack",
            subtitle: "Health insurance, prescription tracker, and vaccine record",
            icon: "cross.circle.fill",
            gradient: [Color.red, Color.pink],
            items: [
                StarterPackItem(
                    id: "item-health-card",
                    title: "BlueCross BlueShield Medical Insurance",
                    category: "Health Insurance",
                    lens: "HEALTH",
                    summary: "Comprehensive health insurance card with copay and member identification.",
                    rawText: "BLUECROSS BLUESHIELD\nMember Name: Alex Morgan\nMember ID: BCB-89210-94\nGroup #: 49210  RxBIN: 004336\nCopay: Primary $20 / Specialist $40",
                    metadata: [
                        ("Document Type", "Insurance Card"),
                        ("Insurer", "BlueCross BlueShield"),
                        ("Member ID", "BCB-89210-94"),
                        ("Primary Copay", "$20")
                    ],
                    expiryDaysFromNow: 365,
                    accentColor: .systemRed
                ),
                StarterPackItem(
                    id: "item-rx",
                    title: "Prescription & Medication Record",
                    category: "Prescription",
                    lens: "HEALTH",
                    summary: "Active medication record with dosage, frequency, prescribing doctor, and refills.",
                    rawText: "HEALTH CLINIC PRESCRIPTION\nDoctor: Dr. Marcus Vance, MD\nMedication: Amoxicillin 500mg\nInstructions: 1 Capsule 3x daily\nRefills Remaining: 2",
                    metadata: [
                        ("Document Type", "Prescription"),
                        ("Prescribing Doctor", "Dr. Marcus Vance, MD"),
                        ("Medication", "Amoxicillin 500mg"),
                        ("Refills", "2 Remaining")
                    ],
                    expiryDaysFromNow: 60,
                    accentColor: .systemPink
                ),
                StarterPackItem(
                    id: "item-vaccine",
                    title: "Official Immunization & Vaccine Card",
                    category: "Immunization",
                    lens: "HEALTH",
                    summary: "Immunization record tracking annual flu, tetanus booster, and international travel vaccines.",
                    rawText: "OFFICIAL IMMUNIZATION RECORD\nPatient: Alex Morgan\nVaccines: Annual Influenza, Tdap Booster, COVID-19 mRNA\nClinic: City Health Immunization Center",
                    metadata: [
                        ("Document Type", "Immunization Record"),
                        ("Status", "Up to Date"),
                        ("Provider", "City Health Center")
                    ],
                    expiryDaysFromNow: 300,
                    accentColor: .systemIndigo
                )
            ]
        )
    }
}

// MARK: - 4. Contacts Life Admin Scanner

@MainActor
final class ContactsLifeAdminScanner: ObservableObject {
    static let shared = ContactsLifeAdminScanner()

    @Published var contacts: [LifeAdminContact] = []
    @Published var isScanning: Bool = false
    @Published var isSavingToVault: Bool = false
    @Published var isAuthorized: Bool = false
    @Published var statusMessage: String = "Ready to discover contacts"

    private let store = CNContactStore()

    init() {
        checkAuthorization()
    }

    func checkAuthorization() {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if #available(iOS 18.0, *) {
            self.isAuthorized = (status == .authorized || status == .limited)
        } else {
            self.isAuthorized = (status == .authorized)
        }
    }

    func scanLifeAdminContacts() async {
        guard !DecoySessionState.shared.isDecoy else {
            self.contacts = []
            self.statusMessage = ""
            return
        }
        let isDemoMode = UserDefaults.standard.bool(forKey: "nemory_demo_mode")
        checkAuthorization()
        if !isAuthorized {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            checkAuthorization()
            guard granted || isAuthorized else {
                if isDemoMode {
                    self.contacts = demoContacts()
                    self.statusMessage = String(localized: "Demo Life Directory loaded (Contacts access not granted)")
                } else {
                    self.contacts = []
                    self.statusMessage = String(localized: "Contacts access not granted.")
                }
                return
            }
        }

        isScanning = true
        statusMessage = String(localized: "Searching contacts for doctors, insurers, landlords…")
        defer { isScanning = false }

        let scanResult: Result<[LifeAdminContact], Error> = await Task.detached(priority: .userInitiated) {
            let bgStore = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactJobTitleKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var found: [LifeAdminContact] = []
            let adminKeywords = [
                "dr.", "dr ", "doctor", "dentist", "clinic", "hospital", "insurance",
                "landlord", "realtor", "accountant", "cpa", "mechanic", "pharmacy",
                "lawyer", "attorney", "bank", "plumber", "electrician",
                "دكتور", "د.", "طبيب", "عيادة", "مستشفى", "صيدلية", "تأمين",
                "محامي", "محاسب", "عقار", "مالك", "ميكانيكي", "بنك", "صيانة"
            ]
            do {
                try bgStore.enumerateContacts(with: request) { contact, _ in
                    let fullName = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces)
                    let org = contact.organizationName
                    let job = contact.jobTitle
                    let searchable = "\(fullName) \(org) \(job)".lowercased()

                    if adminKeywords.contains(where: { searchable.contains($0) }) {
                        let phone = contact.phoneNumbers.first?.value.stringValue
                        let email = contact.emailAddresses.first?.value as String?
                        let role = !job.isEmpty ? job : (!org.isEmpty ? org : "Life Admin")
                        found.append(LifeAdminContact(
                            id: contact.identifier,
                            name: fullName.isEmpty ? org : fullName,
                            role: role,
                            phone: phone,
                            email: email,
                            organization: org.isEmpty ? nil : org
                        ))
                    }
                }
                return .success(found)
            } catch {
                return .failure(error)
            }
        }.value

        switch scanResult {
        case .success(let results):
            if results.isEmpty {
                if isDemoMode {
                    self.contacts = demoContacts()
                    self.statusMessage = String(localized: "Loaded 4 demo Life Directory contacts")
                } else {
                    self.contacts = []
                    self.statusMessage = String(localized: "No matching life-admin contacts found.")
                }
            } else {
                self.contacts = results
                self.statusMessage = String(localized: "Discovered \(results.count) life admin contacts")
            }
        case .failure:
            self.contacts = []
            self.statusMessage = String(localized: "Unable to read contacts.")
        }
    }

    func saveAllContactsToVault() async -> Int {
        guard !DecoySessionState.shared.isDecoy, !isSavingToVault else { return 0 }
        isSavingToVault = true
        defer { isSavingToVault = false }

        let bridge = IosVaultBridge.shared
        let snapshot = contacts
        var saved = 0
        for contact in snapshot {
            var meta: [(String, String)] = [("Role", contact.role)]
            if let org = contact.organization { meta.append(("Organization", org)) }
            if let phone = contact.phone { meta.append(("Phone", phone)) }
            if let email = contact.email { meta.append(("Email", email)) }

            let card = DocumentCardRenderer.renderCard(
                title: contact.name,
                category: contact.role,
                metadata: meta,
                accentColor: .systemTeal
            )
            guard let jpeg = card.jpegData(compressionQuality: 0.85) else { continue }
            let tempPath = NSTemporaryDirectory() + "contact-\(UUID().uuidString).jpg"
            guard FileManager.default.createFile(
                atPath: tempPath,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { continue }

            let metaDict = Dictionary(uniqueKeysWithValues: meta)
            let metaJsonData = (try? JSONSerialization.data(withJSONObject: metaDict)) ?? Data()
            let metaJson = String(data: metaJsonData, encoding: .utf8) ?? "{}"
            let summary = [contact.role, contact.organization, contact.phone, contact.email]
                .compactMap { $0 }
                .joined(separator: " • ")

            let ok: Bool = await withCheckedContinuation { continuation in
                bridge.importCapturedDocument(
                    tempPath: tempPath,
                    sourceName: "MANUAL",
                    title: contact.name,
                    summary: summary,
                    rawOcrText: summary,
                    parsedMetadataJson: metaJson,
                    lensTags: ["BUREAUCRACY"],
                    primaryLensId: "BUREAUCRACY",
                    expiryDateMillis: 0,
                    evidenceCoordinatesJson: "{}"
                ) { itemId in
                    try? FileManager.default.removeItem(atPath: tempPath)
                    continuation.resume(returning: itemId != nil)
                }
            }
            if ok { saved += 1 }
        }
        statusMessage = String(localized: "Saved \(saved) contacts into your encrypted vault.")
        return saved
    }

    private func demoContacts() -> [LifeAdminContact] {
        return [
            LifeAdminContact(
                id: "c-1",
                name: "Dr. Marcus Vance, MD",
                role: "Primary Care Physician",
                phone: "(212) 555-0198",
                email: "dr.vance@metropolitanhealth.org",
                organization: "Metropolitan Health Clinic"
            ),
            LifeAdminContact(
                id: "c-2",
                name: "Sarah Jenkins, CPA",
                role: "Tax & Financial Accountant",
                phone: "(212) 555-0144",
                email: "sjenkins@apexaccounting.com",
                organization: "Apex Financial & Tax Partners"
            ),
            LifeAdminContact(
                id: "c-3",
                name: "Park Avenue Properties",
                role: "Residential Landlord / Management",
                phone: "(212) 555-0177",
                email: "leasing@parkaveprops.com",
                organization: "Park Ave Management LLC"
            ),
            LifeAdminContact(
                id: "c-4",
                name: "Allianz Travel Hotline",
                role: "24/7 Global Medical Assistance",
                phone: "1-800-555-0199",
                email: "claims@allianz-assistance.com",
                organization: "Allianz Global Assistance"
            )
        ]
    }
}

// MARK: - 5. Interactive Day-One Hub View

struct DayOneHubView: View {
    @AppStorage("nemory_demo_mode") private var isDemoMode = false
    @StateObject private var starterPacks = LifeStarterPacksEngine.shared
    @StateObject private var photosScanner = PhotoLibraryScanner.shared
    @StateObject private var filesImporter = BatchFilesImporter.shared
    @StateObject private var contactsScanner = ContactsLifeAdminScanner.shared
    @StateObject private var calendarConnector = CalendarConnector.shared
    @StateObject private var remindersConnector = RemindersConnector.shared

    @State private var selectedTab: Int = 0
    @State private var showingFilePicker = false
    @State private var feedbackBanner: String? = nil
    @State private var discoveredReminders: [RemindersConnector.ImportedReminder] = []
    @State private var isSyncingSchedule = false
    @State private var isImportingSchedule = false
    @State private var scheduleStatusMessage: String = String(localized: "Sync upcoming flights, appointments, renewals, and due reminders.")
    @Environment(\.dismiss) private var dismiss

    var body: some View {
            VStack(spacing: 0) {
                // Real-data-first Segmented Control Header
                Picker("Category", selection: $selectedTab) {
                    Text("Photos").tag(0)
                    Text("Files").tag(1)
                    Text("Schedule").tag(2)
                    Text("Contacts").tag(3)
                    if isDemoMode {
                        Text("Packs").tag(4)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)

                if let feedback = feedbackBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(feedback)
                            .font(.caption.weight(.semibold))
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.green.opacity(0.12))
                    .transition(.opacity)
                }

                ScrollView {
                    VStack(spacing: 20) {
                        switch selectedTab {
                        case 0:
                            photoDiscoverySection
                        case 1:
                            batchFilesSection
                        case 2:
                            scheduleSyncSection
                        case 3:
                            contactsDirectorySection
                        case 4 where isDemoMode:
                            starterPacksSection
                        default:
                            photoDiscoverySection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                    .readableWidth()
                }
            }
            .navigationTitle("Day-One Enrichment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingFilePicker) {
                DocumentPickerWrapper { urls in
                    Task {
                        let count = await filesImporter.importFiles(urls: urls)
                        showFeedback(String(localized: "Imported \(count) files from iCloud / Files!"))
                    }
                }
            }
    }

    private func showFeedback(_ text: String) {
        feedbackBanner = text
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            feedbackBanner = nil
        }
    }

    // MARK: - Sections

    private var starterPacksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Instant Life Starter Packs")
                    .font(.headline)
                Text("Pre-configured, structured document packs to populate your vault instantly on Day 1.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(starterPacks.availablePacks) { pack in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: pack.icon)
                            .font(.title2)
                            .foregroundStyle(LinearGradient(colors: pack.gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.title)
                                .font(.subheadline.weight(.bold))
                            Text(pack.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    Divider()

                    VStack(spacing: 6) {
                        ForEach(pack.items) { item in
                            HStack {
                                Circle()
                                    .fill(Color(uiColor: item.accentColor))
                                    .frame(width: 6, height: 6)
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text(item.category)
                                    .scaledFont(size: 9, weight: .semibold)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                        }
                    }

                    Button {
                        Task {
                            let count = await starterPacks.deployPack(pack)
                            showFeedback(String(localized: "Deployed \(count) documents from \(pack.title)!"))
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text("Deploy \(pack.title)")
                                .font(.subheadline.weight(.semibold))
                            Image(systemName: "arrow.down.circle.fill")
                            Spacer()
                        }
                        .padding(.vertical, 10)
                        .background(
                            LinearGradient(colors: pack.gradient, startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(starterPacks.isDeploying)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
        }
    }

    private var photoDiscoverySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Camera Roll Document Discovery")
                    .font(.headline)
                Text("Continuously scans screenshots and photos locally while open, saving real documents with clean titles and summaries.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Toggle("Auto-import discovered documents", isOn: $photosScanner.autoImportEnabled)
                .font(.subheadline)
                .disabled(photosScanner.isScanning)

            HStack(spacing: 10) {
                Button {
                    photosScanner.startScan()
                } label: {
                    HStack {
                        Image(systemName: "photo.stack.fill")
                        Group {
                            if photosScanner.isScanning {
                                Text("Scanning Photos…")
                            } else if photosScanner.hasMoreToScan {
                                Text("Resume Camera Roll Scan")
                            } else {
                                Text("Scan Camera Roll for Documents")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        Spacer()
                        if photosScanner.isScanning {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                        }
                    }
                    .padding(14)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(photosScanner.isScanning)

                if photosScanner.isScanning {
                    Button(role: .destructive) {
                        photosScanner.cancelScan()
                    } label: {
                        Text("Stop")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 14)
                            .background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }

            if photosScanner.isScanning {
                ProgressView(value: photosScanner.scanProgress)
                    .tint(Color.accentColor)
            }

            Text(photosScanner.statusMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !photosScanner.isScanning && photosScanner.scannedHistoryCount > 0 {
                HStack {
                    Text("\(photosScanner.scannedHistoryCount) photos checked so far")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset History") {
                        photosScanner.resetScanHistory()
                    }
                    .font(.caption2.weight(.semibold))
                    .frame(minHeight: NemoryLayout.minTouchTarget)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }

            if photosScanner.isAccessDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("Open Photos Settings", systemImage: "gear")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }

            if !photosScanner.candidates.isEmpty {
                Button {
                    Task {
                        let count = await photosScanner.ingestAllCandidates()
                        guard !DecoySessionState.shared.isDecoy else { return }
                        showFeedback(String(localized: "Imported \(count) documents into your vault!"))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Spacer()
                        if photosScanner.isIngestingAll {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                            Text("Importing…")
                                .font(.subheadline.weight(.bold))
                        } else {
                            Image(systemName: "tray.and.arrow.down.fill")
                            Text("Import All (\(photosScanner.candidates.count))")
                                .font(.subheadline.weight(.bold))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 12)
                    .background(Color.green, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(photosScanner.isIngestingAll || photosScanner.isScanning)

                ForEach(photosScanner.candidates) { doc in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(doc.category.uppercased())
                                    .scaledFont(size: 9, weight: .bold)
                                    .foregroundStyle(Color.accentColor)
                                if let amt = doc.detectedAmount {
                                    Text("• \(amt)")
                                        .scaledFont(size: 9, weight: .bold)
                                        .foregroundStyle(.green)
                                }
                            }
                            Text(doc.title)
                                .font(.subheadline.weight(.semibold))
                            if let dt = doc.detectedDate {
                                Text("Date: \(dt)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            Task {
                                let outcome = await photosScanner.ingestCandidate(doc)
                                guard !DecoySessionState.shared.isDecoy else { return }
                                switch outcome {
                                case .imported:
                                    showFeedback(String(localized: "Imported \(doc.title)!"))
                                case .alreadyImported:
                                    showFeedback(String(localized: "This photo is already in your vault."))
                                case .failed:
                                    photosScanner.statusMessage = String(localized: "Couldn't import this document. Try again.")
                                }
                            }
                        } label: {
                            Text("Import")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: NemoryLayout.minTouchTarget)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .disabled(photosScanner.isIngestingAll)
                        Button {
                            Task { await photosScanner.dismissCandidate(doc) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .minTouchTarget()
                        }
                        .buttonStyle(.plain)
                        .disabled(photosScanner.isIngestingAll)
                        .accessibilityLabel(Text("Dismiss \(doc.title)"))
                    }
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var batchFilesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Batch Files & PDF Ingestion")
                    .font(.headline)
                Text("Multi-select PDFs, contracts, and images from Apple Files or iCloud Drive.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                showingFilePicker = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.badge.plus")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Select Documents from Files")
                            .font(.subheadline.weight(.semibold))
                        Text("PDFs, Scans, Images, CSVs")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer()
                    if filesImporter.isImporting {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "chevron.right")
                            .flipsForRightToLeftLayoutDirection(true)
                    }
                }
                .padding(14)
                .background(
                    LinearGradient(colors: [Color.indigo, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(filesImporter.isImporting)

            if !filesImporter.importMessage.isEmpty {
                Text(filesImporter.importMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var scheduleSyncSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Calendar & Reminders Sync")
                    .font(.headline)
                Text("Pulls real upcoming flights, appointments, renewals, and due reminders from Apple Calendar & Reminders.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await syncScheduleSources()
                }
            } label: {
                HStack {
                    Image(systemName: "calendar.badge.clock")
                    Text(isSyncingSchedule ? LocalizedStringKey("Syncing Schedule…") : LocalizedStringKey("Sync Calendar & Reminders"))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if isSyncingSchedule {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    }
                }
                .padding(14)
                .background(Color.blue, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(isSyncingSchedule)

            Text(scheduleStatusMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)

            let totalScheduleCount = calendarConnector.upcomingEvents.count + discoveredReminders.count
            if totalScheduleCount > 0 {
                Button {
                    Task {
                        let count = await importScheduleItemsToVault()
                        showFeedback(String(localized: "Saved \(count) schedule items to your vault!"))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Spacer()
                        if isImportingSchedule {
                            ProgressView().tint(.white).scaleEffect(0.85)
                            Text("Importing…").font(.subheadline.weight(.bold))
                        } else {
                            Image(systemName: "tray.and.arrow.down.fill")
                            Text("Import All (\(totalScheduleCount))")
                                .font(.subheadline.weight(.bold))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 12)
                    .background(Color.green, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(isImportingSchedule)

                ForEach(calendarConnector.upcomingEvents) { event in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.matchedCategory.uppercased())
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.blue)
                            Text(event.title)
                                .font(.subheadline.weight(.semibold))
                            Text(event.startDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }

                ForEach(discoveredReminders) { rem in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("REMINDER")
                                .scaledFont(size: 9, weight: .bold)
                                .foregroundStyle(.orange)
                            Text(rem.title)
                                .font(.subheadline.weight(.semibold))
                            if let due = rem.dueDate {
                                Text(due.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private func syncScheduleSources() async {
        guard !DecoySessionState.shared.isDecoy else { return }
        isSyncingSchedule = true
        defer { isSyncingSchedule = false }

        _ = await calendarConnector.requestAccess()
        let events = await calendarConnector.fetchUpcomingEvents()
        _ = await remindersConnector.requestAccess()
        let reminders = await remindersConnector.fetchLifeAdminReminders()
        discoveredReminders = reminders.filter { !$0.isCompleted }
        LifePulseEngine.shared.refresh(calendarEvents: events, reminders: reminders, expiringCount: 0)

        let total = events.count + discoveredReminders.count
        if total == 0 {
            scheduleStatusMessage = String(localized: "No upcoming life-admin events or reminders found.")
        } else {
            scheduleStatusMessage = String(localized: "Found \(events.count) upcoming events and \(discoveredReminders.count) active reminders.")
        }
    }

    private func importScheduleItemsToVault() async -> Int {
        guard !DecoySessionState.shared.isDecoy, !isImportingSchedule else { return 0 }
        isImportingSchedule = true
        defer { isImportingSchedule = false }

        let bridge = IosVaultBridge.shared
        var saved = 0

        for event in calendarConnector.upcomingEvents {
            let expiryMs = Int64(event.startDate.timeIntervalSince1970 * 1000)
            var meta: [(String, String)] = [
                ("Category", event.matchedCategory),
                ("Date", event.startDate.formatted(date: .abbreviated, time: .shortened))
            ]
            if let loc = event.location, !loc.isEmpty { meta.append(("Location", loc)) }

            let card = DocumentCardRenderer.renderCard(
                title: event.title,
                category: event.matchedCategory,
                metadata: meta,
                accentColor: .systemBlue
            )
            guard let jpeg = card.jpegData(compressionQuality: 0.85) else { continue }
            let tempPath = NSTemporaryDirectory() + "cal-\(UUID().uuidString).jpg"
            guard FileManager.default.createFile(
                atPath: tempPath,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { continue }

            let metaJson = (try? String(data: JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: meta)), encoding: .utf8)) ?? "{}"
            let summary = "\(event.matchedCategory) • \(event.startDate.formatted(date: .abbreviated, time: .shortened))"

            let ok: Bool = await withCheckedContinuation { continuation in
                bridge.importCapturedDocument(
                    tempPath: tempPath,
                    sourceName: "MANUAL",
                    title: event.title,
                    summary: summary,
                    rawOcrText: summary,
                    parsedMetadataJson: metaJson,
                    lensTags: [event.suggestedLens],
                    primaryLensId: event.suggestedLens,
                    expiryDateMillis: expiryMs,
                    evidenceCoordinatesJson: "{}"
                ) { itemId in
                    try? FileManager.default.removeItem(atPath: tempPath)
                    continuation.resume(returning: itemId != nil)
                }
            }
            if ok { saved += 1 }
        }

        for rem in discoveredReminders {
            let expiryMs = rem.dueDate.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
            let dueStr = rem.dueDate?.formatted(date: .abbreviated, time: .shortened) ?? ""
            let meta: [(String, String)] = dueStr.isEmpty ? [("Source", "Apple Reminders")] : [("Due", dueStr), ("Source", "Apple Reminders")]

            let card = DocumentCardRenderer.renderCard(
                title: rem.title,
                category: "Reminder",
                metadata: meta,
                accentColor: .systemOrange
            )
            guard let jpeg = card.jpegData(compressionQuality: 0.85) else { continue }
            let tempPath = NSTemporaryDirectory() + "rem-\(UUID().uuidString).jpg"
            guard FileManager.default.createFile(
                atPath: tempPath,
                contents: jpeg,
                attributes: [.protectionKey: FileProtectionType.complete]
            ) else { continue }

            let metaJson = (try? String(data: JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: meta)), encoding: .utf8)) ?? "{}"
            let ok: Bool = await withCheckedContinuation { continuation in
                bridge.importCapturedDocument(
                    tempPath: tempPath,
                    sourceName: "MANUAL",
                    title: rem.title,
                    summary: dueStr.isEmpty ? "Apple Reminder" : "Due \(dueStr)",
                    rawOcrText: rem.title,
                    parsedMetadataJson: metaJson,
                    lensTags: ["BUREAUCRACY"],
                    primaryLensId: "BUREAUCRACY",
                    expiryDateMillis: expiryMs,
                    evidenceCoordinatesJson: "{}"
                ) { itemId in
                    try? FileManager.default.removeItem(atPath: tempPath)
                    continuation.resume(returning: itemId != nil)
                }
            }
            if ok { saved += 1 }
        }
        return saved
    }

    private var contactsDirectorySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Life Admin Contacts Directory")
                    .font(.headline)
                Text("Finds doctors, dentists, insurers, accountants, and landlords in your iPhone Contacts.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await contactsScanner.scanLifeAdminContacts()
                }
            } label: {
                HStack {
                    Image(systemName: "person.crop.circle.badge.magnifyingglass")
                    Text("Discover Life Admin Contacts")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if contactsScanner.isScanning {
                        ProgressView().scaleEffect(0.8)
                    }
                }
                .padding(14)
                .background(Color.teal, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(contactsScanner.isScanning)

            Text(contactsScanner.statusMessage)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !contactsScanner.contacts.isEmpty {
                Button {
                    Task {
                        let count = await contactsScanner.saveAllContactsToVault()
                        showFeedback(String(localized: "Saved \(count) contacts to your vault!"))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Spacer()
                        if contactsScanner.isSavingToVault {
                            ProgressView().tint(.white).scaleEffect(0.85)
                            Text("Saving…").font(.subheadline.weight(.bold))
                        } else {
                            Image(systemName: "tray.and.arrow.down.fill")
                            Text("Save All to Vault (\(contactsScanner.contacts.count))")
                                .font(.subheadline.weight(.bold))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 12)
                    .background(Color.green, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(contactsScanner.isSavingToVault)

                ForEach(contactsScanner.contacts) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(c.name)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(c.role)
                                .scaledFont(size: 9, weight: .bold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.teal.opacity(0.15), in: Capsule())
                                .foregroundStyle(Color.teal)
                        }

                        if let org = c.organization {
                            Text(org)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 12) {
                            if let phone = c.phone {
                                Label(phone, systemImage: "phone")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let email = c.email {
                                Label(email, systemImage: "envelope")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}

// MARK: - Document Picker UIViewControllerRepresentable

struct DocumentPickerWrapper: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.pdf, .image, .plainText, .data]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
    }
}
