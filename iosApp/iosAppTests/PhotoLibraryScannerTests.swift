import XCTest
import shared
@testable import iosApp

@MainActor
final class PhotoLibraryScannerTests: XCTestCase {

    private func makeHistory() -> PhotoScanHistoryStore {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "scanner-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { @Sendable in try? FileManager.default.removeItem(at: directory) }
        return PhotoScanHistoryStore(
            fileURL: directory.appending(path: "history.txt"),
            legacySuiteName: directory.lastPathComponent
        )
    }

    private func document(_ id: String) -> DiscoveredDocument {
        DiscoveredDocument(
            id: id,
            assetLocalIdentifier: id,
            title: "Receipt",
            category: "Receipt",
            lens: "MONEY",
            detectedDate: nil,
            detectedAmount: nil,
            rawOcrText: "Receipt total 12.00",
            metadata: [],
            isSelected: true
        )
    }

    private func turnOffAutoImport(_ scanner: PhotoLibraryScanner) {
        let previous = UserDefaults.standard.object(forKey: PhotoLibraryScanner.autoImportKey) as? Bool
        scanner.autoImportEnabled = false
        addTeardownBlock { @Sendable in
            if let previous {
                UserDefaults.standard.set(previous, forKey: PhotoLibraryScanner.autoImportKey)
            } else {
                UserDefaults.standard.removeObject(forKey: PhotoLibraryScanner.autoImportKey)
            }
        }
    }

    func testEnteringDecoyModeClearsDiscoveriesAtOnce() {
        let scanner = PhotoLibraryScanner.shared
        defer { VaultSecurityLockManager.shared.setDecoyMode(false) }
        scanner.candidates = [document("A")]
        scanner.scannedHistoryCount = 40
        scanner.autoImportedCount = 3
        scanner.hasMoreToScan = true
        scanner.isScanning = true
        scanner.statusMessage = "Discovered 1 document"

        VaultSecurityLockManager.shared.setDecoyMode(true)

        XCTAssertTrue(scanner.candidates.isEmpty)
        XCTAssertEqual(scanner.scannedHistoryCount, 0)
        XCTAssertEqual(scanner.autoImportedCount, 0)
        XCTAssertFalse(scanner.hasMoreToScan)
        XCTAssertFalse(scanner.isScanning)
        XCTAssertEqual(scanner.statusMessage, String(localized: "Ready to discover documents"))
    }

    func testScanStartedBeforeDecoyModeCannotRepopulateDiscoveries() async {
        let scanner = PhotoLibraryScanner(history: makeHistory())
        turnOffAutoImport(scanner)
        let oldScan = scanner.scanGeneration
        await scanner.recordScannedPhoto("A", document: document("A"), scan: oldScan)
        XCTAssertEqual(scanner.candidates.map(\.id), ["A"])

        DecoySessionState.shared.enterDecoyMode()
        scanner.clearForDecoyMode()
        await scanner.recordScannedPhoto("B", document: document("B"), scan: scanner.scanGeneration)
        XCTAssertTrue(scanner.candidates.isEmpty)
        DecoySessionState.shared.exitDecoyMode()

        await scanner.recordScannedPhoto("C", document: document("C"), scan: oldScan)
        XCTAssertTrue(scanner.candidates.isEmpty)
    }

    func testUndecidedDocumentIsFoundAgainAfterRestart() async throws {
        let history = makeHistory()
        let scanner = PhotoLibraryScanner(history: history)
        turnOffAutoImport(scanner)

        await scanner.recordScannedPhoto("PLAIN", document: nil, scan: scanner.scanGeneration)
        await scanner.recordScannedPhoto("DOC", document: document("DOC"), scan: scanner.scanGeneration)
        XCTAssertEqual(scanner.candidates.map(\.id), ["DOC"])
        let beforeDecision = try await history.scannedIds()
        XCTAssertEqual(beforeDecision, ["PLAIN"])

        await scanner.dismissCandidate(document("DOC"))
        XCTAssertTrue(scanner.candidates.isEmpty)
        let afterDecision = try await history.scannedIds()
        XCTAssertEqual(afterDecision, ["PLAIN", "DOC"])
    }
}
