import XCTest
@testable import iosApp

/// The scan history decides which photos are looked at again and which may be imported, so it
/// must survive relaunches in full and never lose track of an imported photo.
final class PhotoScanHistoryStoreTests: XCTestCase {

    private struct Location: Sendable {
        let fileURL: URL
        let suiteName: String

        func store(isDecoy: Bool = false) -> PhotoScanHistoryStore {
            PhotoScanHistoryStore(fileURL: fileURL, legacySuiteName: suiteName, isDecoy: { isDecoy })
        }

        func legacyIds() -> [String]? {
            UserDefaults(suiteName: suiteName)?.stringArray(forKey: PhotoScanHistoryStore.legacyDefaultsKey)
        }

        func setLegacyIds(_ ids: [String]) {
            UserDefaults(suiteName: suiteName)?.set(ids, forKey: PhotoScanHistoryStore.legacyDefaultsKey)
        }
    }

    private func makeLocation() -> Location {
        let name = "scan-history-tests-\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        }
        return Location(fileURL: directory.appending(path: "history.txt"), suiteName: name)
    }

    private func assetIds(_ range: Range<Int>) -> [String] {
        range.map { "ASSET-\($0)/L0/001" }
    }

    // MARK: - Large libraries

    func testKeepsEveryIdAboveTheOldFiveThousandLimitAcrossRelaunch() async throws {
        let location = makeLocation()
        let ids = assetIds(0..<12_000)

        let first = location.store()
        for id in ids { await first.markScanned(id) }
        let saved = await first.flush()
        XCTAssertTrue(saved)

        let reloaded = try await location.store().scannedIds()
        XCTAssertEqual(reloaded, Set(ids))
    }

    func testCheckpointAppendsOnlyNewIds() async throws {
        let location = makeLocation()
        let store = location.store()
        for id in assetIds(0..<6_000) { await store.markScanned(id) }
        await store.flush()
        let sizeBefore = try Data(contentsOf: location.fileURL).count

        await store.markScanned("ASSET-0/L0/001") // already known
        await store.markScanned("NEW")
        await store.flush()

        let sizeAfter = try Data(contentsOf: location.fileURL).count
        XCTAssertEqual(sizeAfter - sizeBefore, "\nS\tNEW\n".utf8.count)
    }

    func testRecordCutShortByACrashDoesNotDamageLaterRecords() async throws {
        let location = makeLocation()
        let store = location.store()
        await store.markScanned("ONE")
        await store.flush()

        let handle = try FileHandle(forWritingTo: location.fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("S\tTW".utf8))
        try handle.close()

        let relaunched = location.store()
        _ = try await relaunched.scannedIds()
        await relaunched.markScanned("THREE")
        await relaunched.flush()

        let ids = try await location.store().scannedIds()
        XCTAssertTrue(ids.isSuperset(of: ["ONE", "THREE"]))
    }

    func testUnreadableHistoryIsAnErrorNotAnEmptyHistory() async throws {
        let location = makeLocation()
        // A directory at the file's path exists but cannot be read as a file.
        try FileManager.default.createDirectory(at: location.fileURL, withIntermediateDirectories: true)
        let store = location.store()

        do {
            _ = try await store.scannedIds()
            XCTFail("An unreadable history must not look empty")
        } catch {}
        let claim = await store.claimImport("A", itemExists: { _ in false })
        XCTAssertEqual(claim, .unavailable)
    }

    func testHistoryFolderIsExcludedFromDeviceBackup() async throws {
        let location = makeLocation()
        let store = location.store()
        await store.markScanned("A")
        await store.flush()

        let values = try location.fileURL.deletingLastPathComponent()
            .resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    // MARK: - Migration

    func testMigratesTheUserDefaultsKeyOnce() async throws {
        let location = makeLocation()
        let legacy = assetIds(0..<5_000)
        location.setLegacyIds(legacy)

        let migrated = try await location.store().scannedIds()
        XCTAssertEqual(migrated, Set(legacy))
        XCTAssertNil(location.legacyIds(), "The old key is removed once its IDs are in the file")

        let reloaded = try await location.store().scannedIds()
        XCTAssertEqual(reloaded, Set(legacy))
    }

    func testMigrationMergesWithAnExistingFile() async throws {
        let location = makeLocation()
        let store = location.store()
        await store.markScanned("FILE")
        await store.flush()
        location.setLegacyIds(["LEGACY", "FILE"])

        let ids = try await location.store().scannedIds()
        XCTAssertEqual(ids, ["FILE", "LEGACY"])
    }

    // MARK: - Duplicate prevention

    func testImportedPhotoIsNotImportedAgainAfterRelaunch() async throws {
        let location = makeLocation()
        let store = location.store()
        let first = await store.claimImport("A", itemExists: { _ in true })
        XCTAssertEqual(first, .granted)
        await store.finishImport("A", itemId: "item-1")

        // No explicit flush: a finished import is saved at once.
        let second = await location.store().claimImport("A", itemExists: { $0 == "item-1" })
        XCTAssertEqual(second, .alreadyImported)
        let ids = try await location.store().scannedIds()
        XCTAssertEqual(ids, ["A"], "An imported photo also counts as scanned")
    }

    func testSamePhotoCannotBeImportedTwiceAtTheSameTime() async {
        let store = makeLocation().store()
        let first = await store.claimImport("A", itemExists: { _ in true })
        let concurrent = await store.claimImport("A", itemExists: { _ in true })
        XCTAssertEqual(first, .granted)
        XCTAssertEqual(concurrent, .unavailable)
    }

    func testFailedImportCanBeRetried() async {
        let store = makeLocation().store()
        _ = await store.claimImport("A", itemExists: { _ in true })
        await store.finishImport("A", itemId: nil)
        let retry = await store.claimImport("A", itemExists: { _ in true })
        XCTAssertEqual(retry, .granted)
    }

    func testPhotoWhoseItemWasDeletedCanBeImportedAgain() async {
        let store = makeLocation().store()
        _ = await store.claimImport("A", itemExists: { _ in true })
        await store.finishImport("A", itemId: "item-1")
        let claim = await store.claimImport("A", itemExists: { _ in false })
        XCTAssertEqual(claim, .granted)
    }

    func testResetForgetsScansButStillPreventsDuplicates() async throws {
        let location = makeLocation()
        location.setLegacyIds(["LEGACY"])
        let store = location.store()
        await store.markScanned("A")
        _ = await store.claimImport("A", itemExists: { _ in true })
        await store.finishImport("A", itemId: "item-1")

        let didReset = await store.resetScanned()
        XCTAssertTrue(didReset)

        let relaunched = location.store()
        let ids = try await relaunched.scannedIds()
        XCTAssertTrue(ids.isEmpty)
        let claim = await relaunched.claimImport("A", itemExists: { $0 == "item-1" })
        XCTAssertEqual(claim, .alreadyImported)
    }

    // MARK: - Decoy Mode

    func testDecoyModeNeitherReadsNorChangesTheHistory() async throws {
        let location = makeLocation()
        let store = location.store()
        await store.markScanned("REAL")
        await store.flush()
        location.setLegacyIds(["LEGACY"])
        let before = try Data(contentsOf: location.fileURL)

        let decoy = location.store(isDecoy: true)
        await decoy.markScanned("DECOY")
        let saved = await decoy.flush()
        let didReset = await decoy.resetScanned()
        let count = await decoy.scannedCount
        let claim = await decoy.claimImport("A", itemExists: { _ in false })

        XCTAssertFalse(saved)
        XCTAssertFalse(didReset)
        XCTAssertEqual(count, 0)
        XCTAssertEqual(claim, .unavailable)
        XCTAssertEqual(try Data(contentsOf: location.fileURL), before)
        XCTAssertEqual(location.legacyIds(), ["LEGACY"])
    }

    // MARK: - Heat and power

    func testScanPausesForHeatAndLowPowerModeOnly() {
        typealias Reason = PhotoScanPauseReason
        XCTAssertNil(Reason.evaluate(thermalState: .nominal, isLowPowerModeEnabled: false))
        XCTAssertNil(Reason.evaluate(thermalState: .fair, isLowPowerModeEnabled: false))
        XCTAssertEqual(Reason.evaluate(thermalState: .serious, isLowPowerModeEnabled: false), .overheating)
        XCTAssertEqual(Reason.evaluate(thermalState: .critical, isLowPowerModeEnabled: true), .overheating)
        XCTAssertEqual(Reason.evaluate(thermalState: .fair, isLowPowerModeEnabled: true), .lowPowerMode)
    }
}
