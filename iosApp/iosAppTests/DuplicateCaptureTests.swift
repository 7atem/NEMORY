import XCTest
import shared
@testable import iosApp

/// Importing a document that is already in the vault must not leave a second image behind, and
/// must leave the first item's image alone.
@MainActor
final class DuplicateCaptureTests: XCTestCase {

    private let bridge = IosVaultBridge.shared

    private func importDocument(text: String) async throws -> String? {
        let tempURL = FileManager.default.temporaryDirectory.appending(path: "duplicate-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: tempURL)
        return await withCheckedContinuation { continuation in
            bridge.importCapturedDocument(
                tempPath: tempURL.path,
                sourceName: "GALLERY",
                title: "Duplicate capture test",
                summary: nil,
                rawOcrText: text,
                parsedMetadataJson: "{}",
                lensTags: ["MONEY"],
                primaryLensId: "MONEY",
                expiryDateMillis: 0,
                evidenceCoordinatesJson: nil
            ) { itemId in
                continuation.resume(returning: itemId)
            }
        }
    }

    private func imagePath(of itemId: String) async -> String? {
        await withCheckedContinuation { continuation in
            bridge.loadItemDetail(id: itemId) { detail in
                continuation.resume(returning: detail?.capturedImageUri)
            }
        }
    }

    private func delete(_ itemId: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            bridge.deleteItem(id: itemId) { continuation.resume() }
        }
    }

    func testDuplicateImportLeavesOnlyTheOriginalImage() async throws {
        let text = "Unique receipt \(UUID().uuidString) with enough text to be compared"
        let firstResult = try await importDocument(text: text)
        let itemId = try XCTUnwrap(firstResult)
        let storedPath = await imagePath(of: itemId)
        let path = try XCTUnwrap(storedPath)
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: folder))

        let secondResult = try await importDocument(text: text)
        let after = try Set(FileManager.default.contentsOfDirectory(atPath: folder))
        await delete(itemId)
        let photoLeftBehind = FileManager.default.fileExists(atPath: path)
        try? FileManager.default.removeItem(atPath: path)

        XCTAssertEqual(secondResult, itemId)
        XCTAssertEqual(after, before)
        XCTAssertFalse(photoLeftBehind, "Deleting an item must delete its photo")
        XCTAssertTrue(before.contains(URL(fileURLWithPath: path).lastPathComponent))
    }
}
