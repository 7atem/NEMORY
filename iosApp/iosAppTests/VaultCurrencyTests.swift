import XCTest
@testable import iosApp

/// Totals built from the user's own items must never mix or guess currencies.
final class VaultCurrencyTests: XCTestCase {

    func testDetectsCodesAndSymbols() {
        XCTAssertEqual(VaultCurrency.detect("Total: AED 245.50"), "AED")
        XCTAssertEqual(VaultCurrency.detect("245.50 د.إ"), "AED")
        XCTAssertEqual(VaultCurrency.detect("EGP 1,200"), "EGP")
        XCTAssertEqual(VaultCurrency.detect("١٢٠ جنيه"), "EGP")
        XCTAssertEqual(VaultCurrency.detect("SAR 99"), "SAR")
        XCTAssertEqual(VaultCurrency.detect("€12.00"), "EUR")
        XCTAssertEqual(VaultCurrency.detect("£8"), "GBP")
        XCTAssertEqual(VaultCurrency.detect("$49.99"), "USD")
        XCTAssertEqual(VaultCurrency.detect("JPY"), "JPY")
    }

    func testNoMarkerMeansUnknownNotDollars() {
        XCTAssertNil(VaultCurrency.detect("245.50"))
        XCTAssertNil(VaultCurrency.detect(""))
    }

    func testFormatsKnownCurrencyWithItsCode() {
        let text = VaultCurrency.format(1234.5, code: "AED")
        XCTAssertTrue(text.contains("AED"), text)
        XCTAssertFalse(text.contains("$"), text)
    }

    func testFormatsUnknownCurrencyAsPlainNumber() {
        let text = VaultCurrency.format(12, code: nil)
        XCTAssertFalse(text.contains("$"), text)
        XCTAssertTrue(text.contains("12"), text)
    }

    func testDominantIgnoresUnknownAndPicksMostCommon() {
        XCTAssertEqual(VaultCurrency.dominant(["AED", nil, "USD", "AED"]), "AED")
        XCTAssertNil(VaultCurrency.dominant([nil, nil]))
        XCTAssertNil(VaultCurrency.dominant([]))
    }

    func testDominantTieIsStable() {
        let first = VaultCurrency.dominant(["USD", "AED"])
        XCTAssertEqual(first, VaultCurrency.dominant(["AED", "USD"]))
    }
}
