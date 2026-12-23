import XCTest
@testable import iosApp

/// Reads images drawn here with the app's own recognition, from picture to category.
final class PhotoRecognitionTests: XCTestCase {
    private func picture(_ lines: [String]) -> UIImage {
        let size = CGSize(width: 900, height: 90 + lines.count * 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (index, line) in lines.enumerated() {
                let style = NSMutableParagraphStyle()
                style.alignment = AppleIntelligenceBridge.isMostlyArabicScript(line) ? .right : .left
                (line as NSString).draw(
                    in: CGRect(x: 40, y: 40 + index * 60, width: 820, height: 56),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black, .paragraphStyle: style]
                )
            }
        }
    }

    private func requireTextRecognition() async throws {
        let sample = await PhotoLibraryScanner.readText(in: picture(["Hello world"]))
        try XCTSkipIf(sample.isEmpty, "Text recognition is not available on this simulator")
    }

    func testArabicBillIsReadAndFiledUnderMoney() async throws {
        try await requireTextRecognition()
        let result = await DocumentIntelligenceService.shared.analyze(
            image: picture(["شركة الكهرباء", "المبلغ المستحق ٢٥٠ جنيه", "تاريخ الاستحقاق ٢٠٢٦/١٢/٣٠"])
        )
        XCTAssertTrue(result.rawText.contains("الكهرباء"), result.rawText)
        XCTAssertEqual(result.inferredLens, "MONEY")
        XCTAssertEqual(result.metadata["Document Type"], "Utility Bill")
    }

    func testMixedScreenshotKeepsBothLanguages() async throws {
        try await requireTextRecognition()
        let text = await PhotoLibraryScanner.readText(in: picture(["InstaPay", "عملية ناجحة", "Transfer to Ahmed Ali"]))
        XCTAssertTrue(text.contains("InstaPay") && text.contains("ناجحة"), text)
    }

    func testChatIsNotTurnedIntoADocument() async throws {
        try await requireTextRecognition()
        let result = await DocumentIntelligenceService.shared.analyze(
            image: picture(["Drive safe, see you at the table tonight", "Bring the phone charger please", "Your battery is always empty"])
        )
        XCTAssertEqual(result.inferredLens, "GENERAL")
        for key in ["Doctor", "Medication", "Merchant / Issuer", "Gate", "Route", "Total Amount"] {
            XCTAssertNil(result.metadata[key], key)
        }
    }

    func testPictureWithoutTextIsNotFiledInTheWatchlist() async {
        let blank = picture([])
        let result = await DocumentIntelligenceService.shared.analyze(image: blank)
        XCTAssertEqual(result.inferredLens, "GENERAL")
        XCTAssertTrue(result.rawText.isEmpty)
    }

    func testAStalledReaderIsGivenUpOn() async {
        let stalled = await TextReader.withTimeLimit(0.2) { () async -> Int in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return 1
        }
        guard case .timedOut = stalled else { return XCTFail("should have timed out") }
        let quick = await TextReader.withTimeLimit(5) { () async -> Int in 2 }
        guard case .finished(2) = quick else { return XCTFail("should have finished") }
    }

    func testModelDecidesOnlyUnclearCases() {
        let clear = (lens: "MONEY", docType: "Receipt", confidence: Float(0.85))
        let weak = (lens: "MONEY", docType: "Receipt", confidence: Float(0.65))
        let none = (lens: "GENERAL", docType: "Document", confidence: Float(0.5))
        let resolve = DocumentIntelligenceService.resolveCategory

        XCTAssertEqual(resolve(clear, "HEALTH", "Prescription").lens, "MONEY")
        XCTAssertEqual(resolve(weak, "GENERAL", "Chat").docType, "Document")
        XCTAssertEqual(resolve(none, "travel", "Boarding Pass").docType, "Boarding Pass")
        XCTAssertEqual(resolve(none, "TRAVEL", "Boarding Pass").confidence, 0.5)
        XCTAssertEqual(resolve(weak, "NONSENSE", nil).docType, "Receipt")
        XCTAssertEqual(resolve(weak, nil, nil).lens, "MONEY")
    }
}
