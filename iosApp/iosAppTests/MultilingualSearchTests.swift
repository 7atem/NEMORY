import XCTest
import shared
@testable import iosApp

/// Checks that the multilingual search table shipped with Android is also in the iOS bundle and
/// that the shared Kotlin code loads it and matches Arabic and English by meaning.
final class MultilingualSearchTests: XCTestCase {
    func testEmbeddingFilesAreBundled() {
        XCTAssertNotNil(Bundle.main.path(forResource: "multilingual_static_vocab", ofType: "txt"))
        XCTAssertNotNil(Bundle.main.path(forResource: "multilingual_static_100", ofType: "bin"))
    }

    func testSharedTableLoadsAndMatchesAcrossLanguages() throws {
        let table = try XCTUnwrap(IosEmbeddingAssets.shared.load())
        XCTAssertEqual(table.dimension, 100)
        let query = table.encode(text: "electricity bill")
        let arabicBill = table.encode(text: "فاتورة كهرباء شهر نوفمبر المبلغ المستحق 240 درهم")
        let arabicTitle = table.encode(text: "فاتورة كهرباء")
        let soup = table.encode(text: "Grandma's lentil soup recipe with cumin and lemon")
        let billScore = StaticEmbeddingTableKt.cosine(a: query, b: arabicBill)
        let titleScore = StaticEmbeddingTableKt.cosine(a: query, b: arabicTitle)
        let soupScore = StaticEmbeddingTableKt.cosine(a: query, b: soup)
        // Same scores the JVM computes for these texts (Android uses the same shared code), so
        // both apps rank a vault identically.
        XCTAssertEqual(billScore, 0.34447137, accuracy: 1e-5)
        XCTAssertEqual(titleScore, 0.69209653, accuracy: 1e-5)
        XCTAssertEqual(soupScore, 0.041516956, accuracy: 1e-5)
        XCTAssertGreaterThan(billScore, soupScore)
        // A short Arabic title clears the related-results threshold for an English query; long
        // documents can score below it and are then found by keyword search first.
        XCTAssertGreaterThanOrEqual(titleScore, SemanticSearch.companion.DEFAULT_MIN_SCORE)
        XCTAssertLessThan(soupScore, SemanticSearch.companion.DEFAULT_MIN_SCORE)
    }
}
