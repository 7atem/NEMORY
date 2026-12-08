import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import CommonCrypto
import shared

// MARK: - Encrypted Backup File Document

struct EncryptedVaultBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Portable Encrypted Backup Payload

private struct BackupItemPayload: Codable, Sendable {
    let title: String
    let summary: String?
    let userNotes: String?
    let rawOcrText: String?
    let parsedMetadataJson: String
    let lensTags: [String]
    let primaryLensId: String
    let expiryDateMillis: Int64
    let imageBase64: String?
}

private struct VaultBackupArchivePayload: Codable, Sendable {
    let version: Int
    let exportedAtEpochMs: Int64
    let items: [BackupItemPayload]
}

// MARK: - CryptoKit + PBKDF2-HMAC-SHA256 Backup Engine

@MainActor
final class VaultBackupManager: ObservableObject {
    static let shared = VaultBackupManager()

    @Published var isBusy: Bool = false
    @Published var statusMessage: String?

    private nonisolated static let magic = Data("NMRYBK01".utf8) // 8 bytes
    private nonisolated static let saltLength = 16
    private nonisolated static let pbkdf2Iterations: UInt32 = 210_000
    private let bridge = IosVaultBridge.shared

    enum BackupError: LocalizedError {
        case decoyModeBlocked
        case weakPassphrase
        case invalidArchive
        case decryptionFailed

        var errorDescription: String? {
            switch self {
            case .decoyModeBlocked:
                return String(localized: "Backup and restore are unavailable in Decoy Mode.")
            case .weakPassphrase:
                return String(localized: "Passphrase must be at least 8 characters.")
            case .invalidArchive:
                return String(localized: "Invalid or corrupted Nemory backup file.")
            case .decryptionFailed:
                return String(localized: "Incorrect passphrase or corrupted backup.")
            }
        }
    }

    func exportEncryptedBackup(passphrase: String) async throws -> Data {
        guard !DecoySessionState.shared.isDecoy else {
            throw BackupError.decoyModeBlocked
        }
        guard passphrase.count >= 8 else {
            throw BackupError.weakPassphrase
        }

        isBusy = true
        statusMessage = String(localized: "Preparing encrypted backup…")
        defer { isBusy = false }

        let itemIds: [String] = await withCheckedContinuation { continuation in
            final class Once: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func claim() -> Bool {
                    lock.lock(); defer { lock.unlock() }
                    if done { return false }
                    done = true
                    return true
                }
            }
            let once = Once()
            bridge.startObservingItems { loaded in
                if once.claim() {
                    continuation.resume(returning: loaded.map { $0.id })
                }
            }
        }

        struct DetailSnapshot: Sendable {
            let title: String
            let summary: String?
            let userNotes: String?
            let rawOcrText: String?
            let parsedMetadataJson: String
            let lensTags: [String]
            let primaryLensId: String
            let expiryDateMillis: Int64
            let capturedImageUri: String?
        }

        var payloads: [BackupItemPayload] = []
        for itemId in itemIds {
            let snapshot: DetailSnapshot? = await withCheckedContinuation { continuation in
                bridge.loadItemDetail(id: itemId) { loaded in
                    guard let detail = loaded else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let snap = DetailSnapshot(
                        title: detail.title,
                        summary: detail.summary,
                        userNotes: detail.userNotes,
                        rawOcrText: detail.rawOcrText,
                        parsedMetadataJson: detail.parsedMetadataJson,
                        lensTags: detail.lensTags,
                        primaryLensId: detail.primaryLensId ?? detail.lensTags.first ?? "GENERAL",
                        expiryDateMillis: detail.expiryDateMillis,
                        capturedImageUri: detail.capturedImageUri
                    )
                    continuation.resume(returning: snap)
                }
            }
            guard let snapshot else { continue }
            let imagePath = snapshot.capturedImageUri

            let imageBase64: String? = await Task.detached(priority: .userInitiated) {
                guard let path = imagePath, !path.isEmpty,
                      let data = FileManager.default.contents(atPath: path) else {
                    return nil
                }
                return data.base64EncodedString()
            }.value

            payloads.append(BackupItemPayload(
                title: snapshot.title,
                summary: snapshot.summary,
                userNotes: snapshot.userNotes,
                rawOcrText: snapshot.rawOcrText,
                parsedMetadataJson: snapshot.parsedMetadataJson,
                lensTags: snapshot.lensTags,
                primaryLensId: snapshot.primaryLensId,
                expiryDateMillis: snapshot.expiryDateMillis,
                imageBase64: imageBase64
            ))
        }

        let archive = VaultBackupArchivePayload(
            version: 1,
            exportedAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            items: payloads
        )

        let encrypted = try await Task.detached(priority: .userInitiated) {
            let plaintext = try JSONEncoder().encode(archive)
            return try Self.encrypt(plaintext: plaintext, passphrase: passphrase)
        }.value

        statusMessage = String(localized: "Encrypted \(payloads.count) items successfully.")
        return encrypted
    }

    func importEncryptedBackup(from url: URL, passphrase: String) async throws -> Int {
        guard !DecoySessionState.shared.isDecoy else {
            throw BackupError.decoyModeBlocked
        }
        guard !passphrase.isEmpty else {
            throw BackupError.weakPassphrase
        }

        isBusy = true
        statusMessage = String(localized: "Decrypting backup…")
        defer { isBusy = false }

        let shouldStop = url.startAccessingSecurityScopedResource()
        defer {
            if shouldStop { url.stopAccessingSecurityScopedResource() }
        }

        let archive: VaultBackupArchivePayload = try await Task.detached(priority: .userInitiated) {
            let fileData = try Data(contentsOf: url)
            let plaintext = try Self.decrypt(archiveData: fileData, passphrase: passphrase)
            return try JSONDecoder().decode(VaultBackupArchivePayload.self, from: plaintext)
        }.value

        var restoredCount = 0
        for item in archive.items {
            let tempPath: String? = await Task.detached(priority: .userInitiated) {
                let bytes: Data
                if let b64 = item.imageBase64, let decoded = Data(base64Encoded: b64) {
                    bytes = decoded
                } else {
                    return nil
                }
                let path = NSTemporaryDirectory() + "restore-\(UUID().uuidString).jpg"
                guard FileManager.default.createFile(
                    atPath: path,
                    contents: bytes,
                    attributes: [.protectionKey: FileProtectionType.complete]
                ) else { return nil }
                return path
            }.value

            let finalPath: String
            if let tempPath {
                finalPath = tempPath
            } else {
                let card = DocumentCardRenderer.renderCard(
                    title: item.title,
                    category: item.primaryLensId,
                    metadata: [("Restored", "Encrypted Backup")],
                    accentColor: .systemTeal
                )
                guard let jpeg = card.jpegData(compressionQuality: 0.85) else { continue }
                let path = NSTemporaryDirectory() + "restore-card-\(UUID().uuidString).jpg"
                guard FileManager.default.createFile(
                    atPath: path,
                    contents: jpeg,
                    attributes: [.protectionKey: FileProtectionType.complete]
                ) else { continue }
                finalPath = path
            }

            let restoredId: String? = await withCheckedContinuation { continuation in
                bridge.importCapturedDocument(
                    tempPath: finalPath,
                    sourceName: "BACKUP_RESTORE",
                    title: item.title,
                    summary: item.summary,
                    rawOcrText: item.rawOcrText,
                    parsedMetadataJson: item.parsedMetadataJson,
                    lensTags: item.lensTags.isEmpty ? [item.primaryLensId] : item.lensTags,
                    primaryLensId: item.primaryLensId,
                    expiryDateMillis: item.expiryDateMillis,
                    evidenceCoordinatesJson: "{}"
                ) { itemId in
                    try? FileManager.default.removeItem(atPath: finalPath)
                    continuation.resume(returning: itemId)
                }
            }

            if let restoredId {
                restoredCount += 1
                if let notes = item.userNotes, !notes.isEmpty {
                    await withCheckedContinuation { continuation in
                        bridge.updateItemNotes(id: restoredId, notes: notes) {
                            continuation.resume()
                        }
                    }
                }
            }
        }

        statusMessage = String(localized: "Restored \(restoredCount) items from encrypted backup.")
        return restoredCount
    }

    private nonisolated static func deriveKey(passphrase: String, salt: Data) throws -> SymmetricKey {
        let passwordData = Data(passphrase.utf8)
        var derived = Data(count: 32)
        let status = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        pbkdf2Iterations,
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw BackupError.decryptionFailed }
        return SymmetricKey(data: derived)
    }

    private nonisolated static func encrypt(plaintext: Data, passphrase: String) throws -> Data {
        var saltBytes = [UInt8](repeating: 0, count: saltLength)
        guard SecRandomCopyBytes(kSecRandomDefault, saltLength, &saltBytes) == errSecSuccess else {
            throw BackupError.invalidArchive
        }
        let salt = Data(saltBytes)
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw BackupError.invalidArchive }
        var output = Data()
        output.append(magic)
        output.append(salt)
        output.append(combined)
        return output
    }

    private nonisolated static func decrypt(archiveData: Data, passphrase: String) throws -> Data {
        let headerSize = magic.count + saltLength
        guard archiveData.count > headerSize + 28 else { throw BackupError.invalidArchive }
        let fileMagic = archiveData.subdata(in: 0..<magic.count)
        guard fileMagic == magic else { throw BackupError.invalidArchive }
        let salt = archiveData.subdata(in: magic.count..<headerSize)
        let combined = archiveData.subdata(in: headerSize..<archiveData.count)
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw BackupError.decryptionFailed
        }
    }
}
