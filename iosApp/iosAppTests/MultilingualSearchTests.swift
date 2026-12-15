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
        let soup = table.encode(text: "Grandma's lentil soup recipe with cumin and lemon")
        let billScore = StaticEmbeddingTableKt.cosine(a: query, b: arabicBill)
        let soupScore = StaticEmbeddingTableKt.cosine(a: query, b: soup)
        XCTAssertGreaterThan(billScore, soupScore)
        XCTAssertGreaterThanOrEqual(billScore, SemanticSearch.companion.DEFAULT_MIN_SCORE)
    }
}
