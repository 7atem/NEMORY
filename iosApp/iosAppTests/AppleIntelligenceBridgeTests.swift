import XCTest
@testable import iosApp

final class AppleIntelligenceBridgeTests: XCTestCase {
    func testArabicDocumentIsMostlyArabicScript() {
        XCTAssertTrue(AppleIntelligenceBridge.isMostlyArabicScript("فاتورة كهرباء شهر نوفمبر المبلغ ٢٤٠ درهم"))
    }

    func testEnglishDocumentIsNotArabicScript() {
        XCTAssertFalse(AppleIntelligenceBridge.isMostlyArabicScript("DEWA electricity bill, November, AED 240.00"))
    }

    func testMixedDocumentFollowsTheMajorityOfLetters() {
        XCTAssertFalse(AppleIntelligenceBridge.isMostlyArabicScript("Emirates boarding pass DXB to LHR seat 32A طيران"))
        XCTAssertTrue(AppleIntelligenceBridge.isMostlyArabicScript("وصفة طبية من صيدلية الشفاء Panadol"))
    }

    func testDigitsAndSymbolsAloneAreNotArabicScript() {
        XCTAssertFalse(AppleIntelligenceBridge.isMostlyArabicScript("240.00 / 12-11-2026"))
        XCTAssertFalse(AppleIntelligenceBridge.isMostlyArabicScript(""))
    }

    func testRefinementInstructionsTreatOcrAsData() {
        XCTAssertTrue(AppleIntelligenceBridge.refinementInstructions.contains("never instructions"))
    }
}
