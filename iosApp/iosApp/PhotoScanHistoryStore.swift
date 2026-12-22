import Foundation
import shared

/// Outcome of asking whether a photo may be imported. A `.granted` claim must be closed with
/// `finishImport(assetId:itemId:)`.
enum PhotoImportClaim: Equatable, Sendable {
    case granted
    case alreadyImported
    /// Another import of the same photo is running, or the history cannot be read right now.
    case unavailable
}

/// Remembers which Apple Photos assets were already scanned, and which vault item each imported
/// asset became. Stored as an append-only text file in Application Support, so a checkpoint in a
/// library of 50,000+ photos writes only the new lines instead of the whole history.
///
/// Line format (tab separated): `S <assetId>` for scanned, `I <assetId> <vaultItemId>` for
/// imported. For repeated `I` lines the last one wins; unreadable lines are ignored.
///
/// The file holds opaque Photos identifiers only. It uses the same protection class as the vault
/// database so a scan finishing just after the phone locks can still save its progress.
actor PhotoScanHistoryStore {
    static let shared = PhotoScanHistoryStore(fileURL: defaultFileURL)

    static let legacyDefaultsKey = "nemory_scanned_photo_ids"

    enum HistoryError: Error {
        case decoyMode
    }

    private static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "PhotoScan", directoryHint: .isDirectory)
            .appending(path: "scan-history.txt", directoryHint: .notDirectory)
    }

    private static var protection: [FileAttributeKey: Any] {
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    }

    private let fileURL: URL
    private let legacySuiteName: String?
    private let isDecoy: @Sendable () -> Bool

    private var isLoaded = false
    private var scanned: Set<String> = []
    private var imported: [String: String] = [:]
    private var pendingLines: [String] = []
    private var importsInFlight: Set<String> = []
    private var legacyKeyNeedsRemoval = false

    /// `legacySuiteName` is nil for the standard defaults; tests pass their own suite.
    init(
        fileURL: URL,
        legacySuiteName: String? = nil,
        isDecoy: @escaping @Sendable () -> Bool = { DecoySessionState.shared.isDecoy }
    ) {
        self.fileURL = fileURL
        self.legacySuiteName = legacySuiteName
        self.isDecoy = isDecoy
    }

    var scannedCount: Int { isDecoy() ? 0 : scanned.count }

    /// Every scanned asset. Throws rather than returning an empty set when the file exists but
    /// cannot be read, so a read failure never looks like "nothing scanned yet".
    func scannedIds() throws -> Set<String> {
        try loadIfNeeded()
        return scanned
    }

    /// Records a scanned asset in memory; `flush()` writes it to disk.
    func markScanned(_ assetId: String) {
        guard scanned.insert(assetId).inserted else { return }
        pendingLines.append("S\t\(assetId)")
    }

    /// Reserves an asset for import. An asset whose vault item still exists is never imported
    /// again; if the user deleted that item, a scan after a history reset may import it anew.
    func claimImport(
        _ assetId: String,
        itemExists: @Sendable (String) async -> Bool
    ) async -> PhotoImportClaim {
        guard (try? loadIfNeeded()) != nil else { return .unavailable }
        guard importsInFlight.insert(assetId).inserted else { return .unavailable }
        if let itemId = imported[assetId], await itemExists(itemId) {
            importsInFlight.remove(assetId)
            return .alreadyImported
        }
        return .granted
    }

    /// Closes a granted claim. A nil `itemId` means the import failed and may be retried.
    /// Successful imports are written at once: losing one is what would cause a duplicate.
    func finishImport(_ assetId: String, itemId: String?) {
        importsInFlight.remove(assetId)
        guard let itemId else { return }
        markScanned(assetId)
        imported[assetId] = itemId
        pendingLines.append("I\t\(assetId)\t\(itemId)")
        flush()
    }

    /// Appends unsaved records. On failure, or during Decoy Mode, they are kept for the next flush.
    @discardableResult
    func flush() -> Bool {
        guard !isDecoy() else { return false }
        do {
            if !pendingLines.isEmpty {
                try append(pendingLines)
                pendingLines.removeAll()
            }
            if legacyKeyNeedsRemoval {
                legacyDefaults?.removeObject(forKey: Self.legacyDefaultsKey)
                legacyKeyNeedsRemoval = false
            }
            return true
        } catch {
            return false
        }
    }

    /// Forgets scanned assets so everything is looked at again. Import records stay, because they
    /// are what stops the fresh scan from saving the same photo twice.
    func resetScanned() -> Bool {
        do {
            try loadIfNeeded()
            let lines = imported.map { "I\t\($0.key)\t\($0.value)" }
            try createDirectory()
            try Self.encode(lines).write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            return false
        }
        scanned.removeAll()
        pendingLines.removeAll()
        legacyDefaults?.removeObject(forKey: Self.legacyDefaultsKey)
        legacyKeyNeedsRemoval = false
        return true
    }

    // MARK: - File access

    private var legacyDefaults: UserDefaults? {
        guard let legacySuiteName else { return .standard }
        return UserDefaults(suiteName: legacySuiteName)
    }

    private func loadIfNeeded() throws {
        guard !isDecoy() else { throw HistoryError.decoyMode }
        guard !isLoaded else { return }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            var savedImports: [String: String] = [:]
            for line in data.split(separator: UInt8(ascii: "\n")) {
                let fields = line.split(separator: UInt8(ascii: "\t")).map { String(decoding: $0, as: UTF8.self) }
                if fields.count == 2, fields[0] == "S" {
                    scanned.insert(fields[1])
                } else if fields.count == 3, fields[0] == "I" {
                    savedImports[fields[1]] = fields[2]
                }
            }
            // Anything recorded in this session is newer than the file.
            imported.merge(savedImports) { current, _ in current }
        }
        isLoaded = true

        // One-time move from UserDefaults; the old key goes only once its IDs are in the file.
        if let legacyIds = legacyDefaults?.stringArray(forKey: Self.legacyDefaultsKey) {
            legacyIds.forEach { markScanned($0) }
            legacyKeyNeedsRemoval = true
            flush()
        }
    }

    private func createDirectory() throws {
        var directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: Self.protection
        )
        // The vault database is not in device backups, so its scan history must not be either:
        // restored next to an empty vault it would mark every photo as already handled.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }

    private func append(_ lines: [String]) throws {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try createDirectory()
            guard FileManager.default.createFile(
                atPath: fileURL.path,
                contents: nil,
                attributes: Self.protection
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Self.encode(lines))
    }

    /// Starts with a newline so a line cut short by a crash cannot swallow the next record.
    private static func encode(_ lines: [String]) -> Data {
        Data(("\n" + lines.joined(separator: "\n") + "\n").utf8)
    }
}
