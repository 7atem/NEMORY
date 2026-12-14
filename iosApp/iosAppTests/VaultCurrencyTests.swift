import XCTest
import shared
@testable import iosApp

/// Totals built from the user's own items must never mix or guess currencies. Detection and
/// totals are the shared Kotlin rules (tested in shared/commonTest); these tests check that the
/// iOS app reaches them through the framework and formats the result honestly.
final class VaultCurrencyTests: XCTestCase {

    func testDetectsCodesAndSymbolsThroughSharedRules() {
        let mapping = IosLensMapping.shared
        XCTAssertEqual(mapping.detectCurrency(text: "Total: AED 245.50"), "AED")
        XCTAssertEqual(mapping.detectCurrency(text: "245.50 د.إ"), "AED")
        XCTAssertEqual(mapping.detectCurrency(text: "١٢٠ جنيه"), "EGP")
        XCTAssertEqual(mapping.detectCurrency(text: "€12.00"), "EUR")
        XCTAssertEqual(mapping.detectCurrency(text: "$49.99"), "USD")
        XCTAssertEqual(mapping.detectCurrency(text: "JPY"), "JPY")
    }

    func testNoMarkerMeansUnknownNotDollars() {
        XCTAssertNil(IosLensMapping.shared.detectCurrency(text: "245.50"))
        XCTAssertNil(IosLensMapping.shared.detectCurrency(text: ""))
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

    func testMonthWindowContainsNow() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let window = IosLensInput.shared.monthWindow(nowMillis: now)
        XCTAssertTrue(window.isThisMonth(millis: now))
        XCTAssertFalse(window.isLastMonth(millis: now))
    }

    func testSharedBuildersReturnNothingForAnEmptyVault() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        XCTAssertNil(VaultMoneyInsights.shared.monthlySpend(items: [], window: IosLensInput.shared.monthWindow(nowMillis: now)))
        XCTAssertNil(VaultTripBuilder.shared.build(items: [], now: now, documents: []))
        XCTAssertTrue(VaultMedications.shared.from(items: [], now: now).isEmpty)
    }
}
