import Foundation
import UIKit
import shared
#if canImport(Vision)
import Vision
#endif
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// Structured analysis result extracted from a captured document image.
struct DocumentAnalysisResult: Sendable {
    let rawText: String
    let inferredTitle: String
    let inferredSummary: String
    let inferredLens: String // MONEY, HEALTH, TRAVEL, BUREAUCRACY, MEDIA
    let confidence: Float
    let metadata: [String: String]
    /// Normalized coordinates (x, y, width, height) in 0.0 - 1.0 range (UIKit top-left origin)
    let evidenceCoordinates: [String: [CGFloat]]
    let detectedExpiryDate: Date?

    var metadataJson: String {
        guard let data = try? JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    var coordinatesJson: String {
        guard let data = try? JSONSerialization.data(withJSONObject: evidenceCoordinates, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}

/// On-device, private computer vision and heuristic intelligence service.
/// Uses Apple's Vision framework for OCR, followed by regex and semantic extraction.
final class DocumentIntelligenceService: @unchecked Sendable {
    static let shared = DocumentIntelligenceService()

    private init() {}

    /// Order matters: Vision reads no Arabic at all when English is listed first, while Arabic first
    /// reads Arabic, English and mixed images correctly (measured on macOS Vision, OCR revision 3).
    nonisolated static let recognitionLanguages = ["ar-SA", "en-US"]

    /// Reads the text and barcodes in an image, names what it shows, and sorts it.
    func analyze(image: UIImage) async -> DocumentAnalysisResult {
        #if canImport(Vision)
        guard let cgImage = image.cgImage else {
            return photoResult(subject: nil)
        }

        let (blocks, barcode, labels) = await readImage(cgImage: cgImage, orientation: image.imageOrientation)
        let sortedBlocks = blocks.sorted { $0.normalizedRect.origin.y < $1.normalizedRect.origin.y }
        let fullText = sortedBlocks.map(\.text).joined(separator: "\n")
        let hasMuchText = fullText.unicodeScalars.filter(\.properties.isAlphabetic).count >= 40
        let subject = PhotoSubject.shared.name(labels: labels, hasMuchText: hasMuchText)
        let ruled = classify(fullText, photoLabels: labels)
        let reply = await AppleIntelligenceBridge.shared.refineDocument(
            ocrExcerpt: String(fullText.prefix(1200)),
            photoSubject: subject,
            image: cgImage,
            orientation: cgImageOrientation(from: image.imageOrientation)
        )
        let category = Self.resolveCategory(ruled: ruled, modelLens: reply?.lens, modelType: reply?.documentType)
        let result = blocks.isEmpty && barcode == nil
            ? photoResult(subject: subject)
            : processRecognizedBlocks(
                sortedBlocks,
                category: category,
                photoSubject: hasMuchText ? nil : subject,
                barcode: barcode
            )
        // The model writes no Arabic, so an Arabic document keeps its own words as its title.
        guard let reply, !AppleIntelligenceBridge.isMostlyArabicScript(fullText) else { return result }
        return applyWording(of: reply, to: result)
        #else
        return photoResult(subject: nil)
        #endif
    }

    /// Clear evidence in the text beats the language model; the model decides the unclear cases.
    /// Confidence always stays that of the text rules.
    nonisolated static func resolveCategory(
        ruled: (lens: String, docType: String, confidence: Float),
        modelLens: String?,
        modelType: String?
    ) -> (lens: String, docType: String, confidence: Float) {
        let allowed: Set<String> = ["MONEY", "TRAVEL", "HEALTH", "BUREAUCRACY", "MEDIA", "GENERAL"]
        guard let lens = modelLens?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              allowed.contains(lens), lens != ruled.lens else { return ruled }
        if ruled.lens != "GENERAL" && ruled.confidence >= 0.75 { return ruled }
        let type = modelType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (lens, lens == "GENERAL" || type.isEmpty || type.count > 30 ? "Document" : type, ruled.confidence)
    }

    #if canImport(Vision)
    private struct TextBlock: Sendable {
        let text: String
        let normalizedRect: CGRect // UIKit coordinate system (0,0 is top-left)
        let confidence: Float
    }

    private struct BarcodeInfo: Sendable {
        let payload: String
        let symbology: String
        let normalizedRect: CGRect
    }

    private func readImage(cgImage: CGImage, orientation: UIImage.Orientation) async -> ([TextBlock], BarcodeInfo?, [String]) {
        await withCheckedContinuation { continuation in
            let cgOrientation = cgImageOrientation(from: orientation)
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    let textRequest = VNRecognizeTextRequest()
                    textRequest.recognitionLevel = .accurate
                    textRequest.usesLanguageCorrection = true
                    textRequest.recognitionLanguages = Self.recognitionLanguages

                    let barcodeRequest = VNDetectBarcodesRequest()

                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: cgOrientation, options: [:])
                    // Separate passes, so one that is unavailable does not lose the others' results.
                    try? handler.perform([textRequest])
                    try? handler.perform([barcodeRequest])
                    let labels = Self.photoLabels(using: handler)

                    var blocks: [TextBlock] = []
                    if let observations = textRequest.results {
                        for obs in observations {
                            guard let candidate = obs.topCandidates(1).first else { continue }
                            let visionRect = obs.boundingBox
                            let uikitRect = CGRect(
                                x: visionRect.origin.x,
                                y: 1.0 - visionRect.origin.y - visionRect.size.height,
                                width: visionRect.size.width,
                                height: visionRect.size.height
                            )
                            let raw = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                            let text = Self.normalizeArabicNumerals(raw)
                            if !text.isEmpty {
                                blocks.append(TextBlock(text: text, normalizedRect: uikitRect, confidence: candidate.confidence))
                            }
                        }
                    }

                    var barcode: BarcodeInfo? = nil
                    if let firstBarcode = barcodeRequest.results?.first(where: { !($0.payloadStringValue ?? "").isEmpty }),
                       let payload = firstBarcode.payloadStringValue {
                        let vr = firstBarcode.boundingBox
                        let uikitRect = CGRect(
                            x: vr.origin.x,
                            y: 1.0 - vr.origin.y - vr.size.height,
                            width: vr.size.width,
                            height: vr.size.height
                        )
                        barcode = BarcodeInfo(
                            payload: String(payload.prefix(120)),
                            symbology: firstBarcode.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: ""),
                            normalizedRect: uikitRect
                        )
                    }

                    continuation.resume(returning: (blocks, barcode, labels))
                }
            }
        }
    }

    /// What Vision is sure the image shows. Empty when it cannot tell.
    nonisolated static func photoLabels(using handler: VNImageRequestHandler) -> [String] {
        let request = VNClassifyImageRequest()
        try? handler.perform([request])
        return (request.results ?? [])
            .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }
            .map(\.identifier)
    }

    private func processRecognizedBlocks(
        _ sortedBlocks: [TextBlock],
        category: (lens: String, docType: String, confidence: Float),
        photoSubject: String?,
        barcode: BarcodeInfo?
    ) -> DocumentAnalysisResult {
        let fullText = sortedBlocks.map(\.text).joined(separator: "\n")
        let (lens, docType, lensConfidence) = category
        // In a chat or a street sign, the first line is no issuer and a number is no price, so
        // document details are only taken from something recognised as a document.
        let isDocument = lens != "GENERAL" && lens != "MEDIA"

        // 1. Extract Named Entities via Apple NaturalLanguage neural NER (Organizations, People, Places)
        let (nlOrg, nlPerson, nlPlace) = extractNamedEntities(from: fullText)

        // 2. Extract Merchant / Issuer (noise-filtered for iPhone screenshots, enhanced with Apple NER)
        let (rawMerchant, merchantRect) = isDocument ? extractMerchant(from: sortedBlocks) : (nil, nil)
        let merchant = rawMerchant ?? (isDocument ? nlOrg : nil)

        // 3. Extract Amounts (Total, Subtotal, Tax)
        let (amountString, totalRect) = isDocument ? extractTotalAmount(from: sortedBlocks) : (nil, nil)
        let (subtotalString, taxString, subtotalRect, taxRect) = isDocument ? extractTaxAndSubtotal(from: sortedBlocks) : (nil, nil, nil, nil)

        // 4. Extract Dates (Document date & Expiry date — numeric, month-name, and next-line labels)
        let (dateString, expiryDate, dateRect, expiryRect) = extractDates(from: sortedBlocks)

        // 5. Extract Reference / ID / Policy / Tracking / IBAN Numbers
        let refInfo = extractReferenceNumber(from: sortedBlocks)
        let ibanInfo = extractIban(from: sortedBlocks)

        // 6. Extract Payment Method
        let paymentMethod = isDocument ? extractPaymentMethod(from: sortedBlocks) : nil

        // 7. Extract Contact Info (Phone, Email, Website)
        let (phone, email, website) = extractContactInfo(from: sortedBlocks)

        // 8. Extract Domain-Specific Details (Travel & Health)
        let (flight, seat, gate, route, flightRect) = lens == "TRAVEL" ? extractTravelDetails(from: sortedBlocks) : (nil, nil, nil, nil, nil)
        let (doctor, medication, doctorRect, medRect) = lens == "HEALTH" ? extractHealthDetails(from: sortedBlocks) : (nil, nil, nil, nil)

        // 10. Build structured metadata (maximum useful evidence for Home, Brain, Briefing & Lenses)
        var metadata: [String: String] = [:]
        metadata["Document Type"] = docType
        if let photoSubject { metadata["Photo Shows"] = photoSubject }
        if let merchant { metadata["Merchant / Issuer"] = merchant }
        if let amountString { metadata["Total Amount"] = amountString }
        if let subtotalString { metadata["Subtotal"] = subtotalString }
        if let taxString { metadata["Tax / VAT"] = taxString }
        if let dateString { metadata["Date"] = dateString }
        if let expiryDate {
            let df = DateFormatter()
            df.dateStyle = .medium
            metadata["Expiry Date"] = df.string(from: expiryDate)
        }
        if let ref = refInfo { metadata[ref.label] = ref.value }
        if let iban = ibanInfo { metadata["IBAN"] = iban.value }
        if let paymentMethod { metadata["Payment Method"] = paymentMethod }
        if let phone { metadata["Phone"] = phone }
        if let email { metadata["Email"] = email }
        if let website { metadata["Website"] = website }
        if let flight { metadata["Flight Number"] = flight }
        if let route { metadata["Route"] = route }
        if let seat { metadata["Seat"] = seat }
        if let gate { metadata["Gate"] = gate }
        if let doctor { metadata["Doctor"] = doctor }
        if let medication { metadata["Medication"] = medication }
        if let nlPerson, nlPerson != doctor, nlPerson != merchant { metadata["Person"] = nlPerson }
        if let nlPlace { metadata["Location"] = nlPlace }
        if let barcode { metadata["Barcode / QR"] = barcode.payload }

        // 10. Build verified evidence coordinate map (powers tap-to-highlight in Item Detail)
        var evidenceCoordinates: [String: [CGFloat]] = [:]
        func putRect(_ key: String, _ rect: CGRect?) {
            guard let r = rect else { return }
            evidenceCoordinates[key] = [r.origin.x, r.origin.y, r.size.width, r.size.height]
        }
        putRect("Merchant", merchantRect)
        putRect("Total", totalRect)
        putRect("Subtotal", subtotalRect)
        putRect("Tax", taxRect)
        putRect("Date", dateRect)
        putRect("Expiry", expiryRect)
        putRect("Ref #", refInfo?.rect)
        putRect("IBAN", ibanInfo?.rect)
        putRect("Flight", flightRect)
        putRect("Doctor", doctorRect)
        putRect("Medication", medRect)
        putRect("Barcode", barcode?.normalizedRect)
        if evidenceCoordinates["Merchant"] == nil, let first = sortedBlocks.first(where: { !isUiChromeNoise($0.text) }) {
            putRect("Title", first.normalizedRect)
        }

        // 11. Generate Clean, Intelligent Title
        let title: String
        if !isDocument {
            let header = sortedBlocks.first { !isUiChromeNoise($0.text) && $0.text.count >= 4 }?.text
            title = photoSubject.map(Self.subjectTitle) ?? header.map { String($0.prefix(48)) } ?? String(localized: "Photo")
        } else if let merchant {
            title = merchant.lowercased().contains(docType.lowercased()) ? merchant : "\(merchant) — \(docType)"
        } else if let flight, let route {
            title = "\(docType) \(flight) (\(route))"
        } else if let flight {
            title = "\(docType) \(flight)"
        } else if let doctor {
            title = "\(doctor) — \(docType)"
        } else if let cleanHeader = sortedBlocks.first(where: { !isUiChromeNoise($0.text) && $0.text.count >= 4 && $0.text.count <= 36 })?.text {
            title = "\(cleanHeader) — \(docType)"
        } else {
            title = docType
        }

        // 12. Generate Crisp, Human-Readable Summary (bullet-separated facts, zero robotic boilerplate)
        var summaryParts: [String] = []
        if let merchant {
            summaryParts.append("\(merchant) \(docType)")
        } else if isDocument || lens == "MEDIA" {
            summaryParts.append(docType)
        } else {
            // Nothing recognised: the text itself says more than a made-up description.
            let lines = sortedBlocks.map(\.text).filter { !isUiChromeNoise($0) && $0 != title }
            summaryParts.append(lines.isEmpty ? title : String(lines.prefix(3).joined(separator: " ").prefix(120)))
        }
        if let amountString { summaryParts.append(amountString) }
        if let flight { summaryParts.append("Flight \(flight)") }
        if let route { summaryParts.append(route) }
        if let seat { summaryParts.append("Seat \(seat)") }
        if let gate { summaryParts.append("Gate \(gate)") }
        if let doctor { summaryParts.append(doctor) }
        if let medication { summaryParts.append(medication) }
        if let ref = refInfo { summaryParts.append("\(ref.label): \(ref.value)") }
        if let expiryDate {
            let df = DateFormatter()
            df.dateStyle = .medium
            summaryParts.append("Expires \(df.string(from: expiryDate))")
        } else if let dateString {
            summaryParts.append(dateString)
        }
        if let paymentMethod { summaryParts.append(paymentMethod) }
        let summary = summaryParts.prefix(5).joined(separator: " • ")

        return DocumentAnalysisResult(
            rawText: fullText,
            inferredTitle: title,
            inferredSummary: summary,
            inferredLens: lens,
            confidence: lensConfidence,
            metadata: metadata,
            evidenceCoordinates: evidenceCoordinates,
            detectedExpiryDate: expiryDate
        )
    }

    private func extractNamedEntities(from text: String) -> (organization: String?, person: String?, place: String?) {
        #if canImport(NaturalLanguage)
        let sample = String(text.prefix(2000))
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sample
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        var org: String?
        var person: String?
        var place: String?

        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .nameType, options: options) { tag, range in
            guard let tag else { return true }
            let value = String(sample[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.count >= 3 && value.count <= 36 && !isUiChromeNoise(value) else { return true }
            switch tag {
            case .organizationName where org == nil:
                org = value
            case .personalName where person == nil:
                person = value
            case .placeName where place == nil:
                place = value
            default:
                break
            }
            return (org == nil || person == nil || place == nil)
        }
        return (org, person, place)
        #else
        return (nil, nil, nil)
        #endif
    }

    /// Sorts text with the rules shared with the Kotlin module, for every way of importing.
    func classifyTextOnly(_ rawText: String) -> (lens: String, docType: String, confidence: Float) {
        classify(rawText, photoLabels: [])
    }

    func classify(_ rawText: String, photoLabels: [String]) -> (lens: String, docType: String, confidence: Float) {
        let category = CaptureClassifier.shared.classify(text: rawText, photoLabels: photoLabels)
        return (category.lens, category.documentType, category.confidence)
    }

    /// Converts Arabic-Indic (٠-٩) and Extended Arabic-Indic (۰-۹) numerals plus Arabic decimal/thousands
    /// separators into ASCII equivalents so amount, date, expiry, IBAN, and ID extractors handle Arabic documents.
    nonisolated static func normalizeArabicNumerals(_ input: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(input.unicodeScalars.count)
        for scalar in input.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669:
                scalars.append(UnicodeScalar(0x30 + (scalar.value - 0x0660))!)
            case 0x06F0...0x06F9:
                scalars.append(UnicodeScalar(0x30 + (scalar.value - 0x06F0))!)
            case 0x066B: // Arabic decimal separator ٫
                scalars.append(UnicodeScalar(0x2E)!) // '.'
            case 0x066C: // Arabic thousands separator ٬
                scalars.append(UnicodeScalar(0x2C)!) // ','
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private func isUiChromeNoise(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        let noise: Set<String> = [
            "5g", "4g", "lte", "wi-fi", "wifi", "back", "done", "close", "cancel", "edit",
            "share", "search", "messages", "whatsapp", "safari", "chrome", "settings",
            "home", "today", "yesterday", "all photos", "camera", "screenshots", "icloud",
            "receipt", "invoice", "welcome", "tax invoice", "customer copy", "bill", "menu", "store", "cashier",
            "رجوع", "تم", "إلغاء", "بحث", "مشاركة", "تعديل", "إغلاق", "حفظ", "فاتورة", "إيصال"
        ]
        if noise.contains(lower) { return true }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") { return true }
        if t.range(of: #"^\d{1,2}:\d{2}(?:\s*[APap][Mm])?$"#, options: .regularExpression) != nil { return true }
        let letters = t.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return letters < 3
    }

    private func extractMerchant(from blocks: [TextBlock]) -> (String?, CGRect?) {
        // Look in top 35% of the document for store/merchant/issuer headers, skipping iPhone status bar chrome.
        let topBlocks = blocks.filter { $0.normalizedRect.origin.y < 0.35 }

        for b in topBlocks {
            let t = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = t.uppercased()
            if t.count >= 3 && t.count <= 34 && !isUiChromeNoise(t) && !upper.contains("TEL") && !upper.contains("PHONE") {
                return (t, b.normalizedRect)
            }
        }
        return (nil, nil)
    }

    private func extractTotalAmount(from blocks: [TextBlock]) -> (String?, CGRect?) {
        // Supports decimals AND whole-number amounts (e.g. EGP 1,500 / 250 ج.م / $45 / SAR 300)
        let amountPattern = #"(?:total|amount|due|balance|net|sum|paid|مجموع|المبلغ|الإجمالي|الاجمالي|المدفوع|صافي)?\s*[:=]?\s*([$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP|LE)?\s*([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{2}))\s*([$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP|LE|ر\.س|د\.إ|ج\.م|جنيه|ريال|درهم)?"#
        guard let regex = try? NSRegularExpression(pattern: amountPattern, options: [.caseInsensitive]) else {
            return (nil, nil)
        }

        // Search backward from bottom to find total
        for b in blocks.reversed() {
            let nsString = b.text as NSString
            let matches = regex.matches(in: b.text, range: NSRange(location: 0, length: nsString.length))
            for m in matches {
                let matchedText = nsString.substring(with: m.range)
                if matchedText.rangeOfCharacter(from: .decimalDigits) != nil {
                    let low = b.text.lowercased()
                    let isTotalLine = low.contains("total") ||
                                      low.contains("due") ||
                                      low.contains("amount") ||
                                      low.contains("paid") ||
                                      b.text.contains("المجموع") ||
                                      b.text.contains("الإجمالي") ||
                                      b.text.contains("الاجمالي") ||
                                      b.text.contains("المبلغ") ||
                                      b.text.contains("المدفوع") ||
                                      b.text.contains("صافي")
                    if isTotalLine {
                        return (matchedText.trimmingCharacters(in: .whitespacesAndNewlines), b.normalizedRect)
                    }
                }
            }
        }

        // Fallback: require an explicit currency symbol/code (supports both whole numbers and decimals)
        let strictCurrencyPattern = #"(?:([$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP|LE)\s*[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?\s*([$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP|LE|ر\.س|د\.إ|ج\.م|جنيه|ريال|درهم))"#
        if let strictRegex = try? NSRegularExpression(pattern: strictCurrencyPattern, options: [.caseInsensitive]) {
            for b in blocks.reversed() {
                let nsString = b.text as NSString
                if let first = strictRegex.firstMatch(in: b.text, range: NSRange(location: 0, length: nsString.length)) {
                    let matchedText = nsString.substring(with: first.range)
                    return (matchedText.trimmingCharacters(in: .whitespacesAndNewlines), b.normalizedRect)
                }
            }
        }

        return (nil, nil)
    }

    private func extractDates(from blocks: [TextBlock]) -> (dateString: String?, expiryDate: Date?, dateRect: CGRect?, expiryRect: CGRect?) {
        // Matches numeric dates (YYYY-MM-DD, DD/MM/YYYY) AND month-name dates (15 Oct 2026, Oct 15, 2026)
        let datePattern = #"\b(\d{1,2}[-\/\.]\d{1,2}[-\/\.]\d{2,4}|\d{4}[-\/\.]\d{1,2}[-\/\.]\d{1,2}|\d{1,2}\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{2,4}|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{1,2},?\s+\d{2,4})\b"#
        guard let regex = try? NSRegularExpression(pattern: datePattern, options: [.caseInsensitive]) else {
            return (nil, nil, nil, nil)
        }

        var foundDate: String?
        var foundDateRect: CGRect?
        var expiryDate: Date?
        var expiryRect: CGRect?
        var expectExpiryOnNextBlock = false

        for b in blocks {
            let lower = b.text.lowercased()
            let hasExpiryKeyword = lower.range(of: #"\bexp(?:iry|ires?|iration)?\b"#, options: .regularExpression) != nil || lower.contains("valid until") ||
                lower.contains("valid thru") || lower.contains("due") || lower.contains("انتهاء") || lower.contains("صالح حتى")
            let nsString = b.text as NSString
            let matches = regex.matches(in: b.text, range: NSRange(location: 0, length: nsString.length))

            if matches.isEmpty {
                expectExpiryOnNextBlock = hasExpiryKeyword
                continue
            }

            for m in matches {
                let dStr = nsString.substring(with: m.range)
                if (hasExpiryKeyword || expectExpiryOnNextBlock) && expiryDate == nil {
                    expiryDate = parseDateString(dStr)
                    expiryRect = b.normalizedRect
                } else if foundDate == nil {
                    foundDate = dStr
                    foundDateRect = b.normalizedRect
                }
            }
            expectExpiryOnNextBlock = false
        }

        return (foundDate, expiryDate, foundDateRect, expiryRect)
    }

    private func extractTaxAndSubtotal(from blocks: [TextBlock]) -> (subtotal: String?, tax: String?, subtotalRect: CGRect?, taxRect: CGRect?) {
        var subtotal: String?
        var subtotalRect: CGRect?
        var tax: String?
        var taxRect: CGRect?

        let amountPattern = #"(?:[$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP)?\s*([0-9]{1,3}(?:[,\.][0-9]{3})*(?:[,\.][0-9]{2}))\s*(?:[$€£¥₹]|SAR|AED|EGP|USD|EUR|GBP)?"#
        guard let regex = try? NSRegularExpression(pattern: amountPattern, options: [.caseInsensitive]) else {
            return (nil, nil, nil, nil)
        }

        for b in blocks {
            let lower = b.text.lowercased()
            let ns = b.text as NSString
            if (lower.contains("subtotal") || lower.contains("sub-total") || lower.contains("net amount")) && subtotal == nil {
                if let match = regex.firstMatch(in: b.text, range: NSRange(location: 0, length: ns.length)) {
                    subtotal = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
                    subtotalRect = b.normalizedRect
                }
            } else if (lower.contains("tax") || lower.contains("vat") || lower.contains("gst") || lower.contains("ضريبة")) && tax == nil {
                if let match = regex.firstMatch(in: b.text, range: NSRange(location: 0, length: ns.length)) {
                    tax = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
                    taxRect = b.normalizedRect
                }
            }
        }
        return (subtotal, tax, subtotalRect, taxRect)
    }

    private func extractReferenceNumber(from blocks: [TextBlock]) -> (label: String, value: String, rect: CGRect)? {
        let pattern = #"(?i)\b(invoice|receipt|order|policy|account|ticket|rx|booking|confirmation|ref|acc|etkt)[\s\.:#№_-]+([A-Z0-9-]{4,22})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        for b in blocks {
            let ns = b.text as NSString
            if let match = regex.firstMatch(in: b.text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges >= 3 {
                let prefix = ns.substring(with: match.range(at: 1)).capitalized
                let val = ns.substring(with: match.range(at: 2))
                let label = "\(prefix) Number"
                return (label, val, b.normalizedRect)
            }
        }
        return nil
    }

    private func extractIban(from blocks: [TextBlock]) -> (value: String, rect: CGRect)? {
        let pattern = #"\b([A-Z]{2}\d{2}[A-Z0-9]{11,30})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for b in blocks {
            let compact = b.text.replacingOccurrences(of: " ", with: "")
            let ns = compact as NSString
            if let m = regex.firstMatch(in: compact, range: NSRange(location: 0, length: ns.length)) {
                return (ns.substring(with: m.range), b.normalizedRect)
            }
        }
        return nil
    }

    private func extractPaymentMethod(from blocks: [TextBlock]) -> String? {
        for b in blocks {
            let lower = b.text.lowercased()
            if lower.contains("apple pay") { return "Apple Pay" }
            if lower.contains("instapay") { return "InstaPay" }
            if lower.contains("mada") { return "Mada" }
            if lower.contains("visa") {
                if let range = b.text.range(of: #"(?i)visa\s*(?:[*\.xX]{2,4}\s*)?(\d{4})?"#, options: .regularExpression) {
                    return String(b.text[range])
                }
                return "Visa"
            }
            if lower.contains("mastercard") || lower.contains("master card") { return "MasterCard" }
            if lower.contains("amex") || lower.contains("american express") { return "American Express" }
            if lower.contains("cash") && (lower.contains("paid") || lower.contains("tender") || lower.contains("change")) { return "Cash" }
            if lower.contains("debit") { return "Debit Card" }
        }
        return nil
    }

    private func extractContactInfo(from blocks: [TextBlock]) -> (phone: String?, email: String?, website: String?) {
        var phone: String?
        var email: String?
        var website: String?

        let emailPattern = #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#
        let phonePattern = #"(?:\+?\d{1,3}[\s-]?)?\(?\d{2,4}\)?[\s.-]?\d{3,4}[\s.-]?\d{3,4}"#
        let urlPattern = #"\b(?:https?:\/\/|www\.)[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?:\/[^\s]*)?\b"#

        let emailRegex = try? NSRegularExpression(pattern: emailPattern)
        let phoneRegex = try? NSRegularExpression(pattern: phonePattern)
        let urlRegex = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive])

        for b in blocks {
            let ns = b.text as NSString
            let len = ns.length
            if email == nil, let m = emailRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)) {
                email = ns.substring(with: m.range)
            }
            if website == nil, let m = urlRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)) {
                website = ns.substring(with: m.range)
            }
            if phone == nil && (b.text.lowercased().contains("tel") || b.text.lowercased().contains("phone") || b.text.lowercased().contains("call") || b.text.contains("+")) {
                if let m = phoneRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)) {
                    phone = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return (phone, email, website)
    }

    private func extractTravelDetails(from blocks: [TextBlock]) -> (flight: String?, seat: String?, gate: String?, route: String?, flightRect: CGRect?) {
        var flight: String?
        var seat: String?
        var gate: String?
        var route: String?
        var flightRect: CGRect?

        let flightPattern = #"(?i)\b(?:flight|flt)[\s#:]*([A-Z0-9]{2,3}\s*\d{2,4})\b"#
        let seatPattern = #"(?i)\b(?:seat)[\s#:]*([0-9]{1,2}[A-K])\b"#
        let gatePattern = #"(?i)\bgate[\s#:]+([A-Z]?[0-9]{1,3}[A-Z]?)\b"#
        let routePattern = #"\b([A-Z]{3})\s*(?:->|→|-|to|TO)\s*([A-Z]{3})\b"#

        let flightRegex = try? NSRegularExpression(pattern: flightPattern)
        let seatRegex = try? NSRegularExpression(pattern: seatPattern)
        let gateRegex = try? NSRegularExpression(pattern: gatePattern)
        let routeRegex = try? NSRegularExpression(pattern: routePattern)

        for b in blocks {
            let ns = b.text as NSString
            let len = ns.length
            if flight == nil, let m = flightRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 2 {
                flight = ns.substring(with: m.range(at: 1))
                flightRect = b.normalizedRect
            }
            if seat == nil, let m = seatRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 2 {
                seat = ns.substring(with: m.range(at: 1))
            }
            if gate == nil, let m = gateRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 2 {
                gate = ns.substring(with: m.range(at: 1))
            }
            if route == nil, let m = routeRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 3 {
                let c1 = ns.substring(with: m.range(at: 1))
                let c2 = ns.substring(with: m.range(at: 2))
                let nonAirportCodes: Set<String> = [
                    "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN",
                    "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC",
                    "USD", "EUR", "GBP", "EGP", "SAR", "AED", "KWD", "QAR", "BHD", "OMR", "JPY", "CAD", "AUD",
                    "TAX", "VAT", "PIN", "CVV", "ATM", "POS", "PDF", "JPG", "PNG", "SMS", "OTP", "REF"
                ]
                if c1 != c2 && !nonAirportCodes.contains(c1) && !nonAirportCodes.contains(c2) {
                    route = "\(c1) → \(c2)"
                }
            }
        }
        return (flight, seat, gate, route, flightRect)
    }

    private func extractHealthDetails(from blocks: [TextBlock]) -> (doctor: String?, medication: String?, doctorRect: CGRect?, medRect: CGRect?) {
        var doctor: String?
        var medication: String?
        var doctorRect: CGRect?
        var medRect: CGRect?

        // "Dr" needs a dot or space after it, or "drive" and "dress" become doctors.
        let doctorPattern = #"(?i)\b((?:Dr\.\s*|Dr\s+|د\.\s*)[A-Za-z\u0600-\u06FF]+(?:\s+[A-Za-z\u0600-\u06FF]+){0,2})"#
        let medPattern = #"(?i)\b([A-Za-z]{4,24}\s+\d{1,4}\s*(?:mg|mcg|ml))\b"#
        let doctorRegex = try? NSRegularExpression(pattern: doctorPattern)
        let medRegex = try? NSRegularExpression(pattern: medPattern)

        for b in blocks {
            let ns = b.text as NSString
            let len = ns.length
            if doctor == nil, let m = doctorRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 2 {
                doctor = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                doctorRect = b.normalizedRect
            }
            if medication == nil, let m = medRegex?.firstMatch(in: b.text, range: NSRange(location: 0, length: len)), m.numberOfRanges >= 2 {
                medication = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                medRect = b.normalizedRect
            }
        }
        return (doctor, medication, doctorRect, medRect)
    }

    private func parseDateString(_ s: String) -> Date? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
        let numeric = trimmed.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
        let formats = [
            "dd-MM-yyyy", "yyyy-MM-dd", "MM-dd-yyyy", "d-M-yy", "dd-MM-yy",
            "d MMM yyyy", "dd MMM yyyy", "MMM d yyyy", "MMMM d yyyy", "d MMMM yyyy"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for f in formats {
            df.dateFormat = f
            if let date = df.date(from: f.contains("MMM") ? trimmed : numeric) {
                return date
            }
        }
        return nil
    }

    private func cgImageOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
    #endif

    /// Uses the model's title and summary when they are usable.
    private func applyWording(
        of reply: AppleIntelligenceBridge.DocumentRefinementResult,
        to base: DocumentAnalysisResult
    ) -> DocumentAnalysisResult {
        let title = reply.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = reply.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return DocumentAnalysisResult(
            rawText: base.rawText,
            inferredTitle: (3...60).contains(title.count) ? title : base.inferredTitle,
            inferredSummary: (6...220).contains(summary.count) ? summary : base.inferredSummary,
            inferredLens: base.inferredLens,
            confidence: base.confidence,
            metadata: base.metadata,
            evidenceCoordinates: base.evidenceCoordinates,
            detectedExpiryDate: base.detectedExpiryDate
        )
    }

    /// A picture without text. It is General, not MEDIA: that lens is the films and books watchlist.
    private func photoResult(subject: String?) -> DocumentAnalysisResult {
        let df = DateFormatter()
        df.dateStyle = .medium
        let date = df.string(from: Date())
        let name = subject.map(Self.subjectTitle) ?? String(localized: "Photo")
        var metadata = ["Document Type": "Photo", "Date": date]
        if let subject { metadata["Photo Shows"] = subject }
        return DocumentAnalysisResult(
            rawText: "",
            inferredTitle: "\(name) \(date)",
            inferredSummary: name,
            inferredLens: "GENERAL",
            confidence: 0.5,
            metadata: metadata,
            evidenceCoordinates: [:],
            detectedExpiryDate: nil
        )
    }

    /// The user's language for a name from the shared `PhotoSubject`.
    static func subjectTitle(_ subject: String) -> String {
        switch subject {
        case "Receipt": return String(localized: "Receipt")
        case "Payment Card": return String(localized: "Payment Card")
        case "Passport": return String(localized: "Passport")
        case "Medicine": return String(localized: "Medicine")
        case "Ticket": return String(localized: "Ticket")
        case "Cat": return String(localized: "Cat")
        case "Dog": return String(localized: "Dog")
        case "Food": return String(localized: "Food")
        case "Drink": return String(localized: "Drink")
        case "People": return String(localized: "People")
        case "Animal": return String(localized: "Animal")
        case "Car": return String(localized: "Car")
        case "Vehicle": return String(localized: "Vehicle")
        case "Flowers": return String(localized: "Flowers")
        case "Handwritten Note": return String(localized: "Handwritten Note")
        case "Document": return String(localized: "Document")
        case "Artwork": return String(localized: "Artwork")
        case "Beach": return String(localized: "Beach")
        case "Sunset": return String(localized: "Sunset")
        case "Sea": return String(localized: "Sea")
        case "Mountains": return String(localized: "Mountains")
        case "City": return String(localized: "City")
        case "Home": return String(localized: "Home")
        case "Plants": return String(localized: "Plants")
        case "Landscape": return String(localized: "Landscape")
        default: return subject
        }
    }
}
