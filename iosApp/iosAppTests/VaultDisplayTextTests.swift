import XCTest
@testable import iosApp

/// Stored values are only reformatted when their meaning is certain.
final class VaultDisplayTextTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testISODateIsShownInTheUsersFormat() {
        XCTAssertEqual(VaultDisplayText.metadataValue("2026-12-01", locale: english), "Dec 1, 2026")
    }

    func testISODateIsNotShownRawInArabic() {
        let shown = VaultDisplayText.metadataValue("2026-12-01", locale: Locale(identifier: "ar_EG"))
        XCTAssertNotEqual(shown, "2026-12-01")
        XCTAssertFalse(shown.isEmpty)
    }

    func testAmbiguousImpossibleAndOrdinaryValuesAreUnchanged() {
        for value in ["03-04-2026", "2026-13-45", "2026-12-01 10:00", "EK 203", "245.50", ""] {
            XCTAssertEqual(VaultDisplayText.metadataValue(value, locale: english), value)
        }
    }

    func testSourceNamesAreReadable() {
        XCTAssertFalse(VaultDisplayText.source("SCREENSHOT_SHARE").contains("_"))
        XCTAssertNotEqual(VaultDisplayText.source("MANUAL"), "MANUAL")
        XCTAssertEqual(VaultDisplayText.source("NEW_KIND"), "New Kind")
    }
}
