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

    /// Analyzes an image asynchronously using Apple Vision OCR and heuristic document parsers.
    func analyze(image: UIImage) async -> DocumentAnalysisResult {
        #if canImport(Vision)
        guard let cgImage = image.cgImage else {
            return fallbackResult(for: "Document")
        }

        // Perform text + barcode recognition in one Vision pass
        let (recognizedBlocks, barcodeInfo) = await recognizeTextAndBarcodes(cgImage: cgImage, orientation: image.imageOrientation)
        if recognizedBlocks.isEmpty && barcodeInfo == nil {
            return fallbackResult(for: "Photo")
        }

        var result = processRecognizedBlocks(
            recognizedBlocks,
            barcode: barcodeInfo,
            imageSize: CGSize(width: cgImage.width, height: cgImage.height)
        )
        if !DecoySessionState.shared.isDecoy &&
            AppleIntelligenceBridge.shared.isAvailable() &&
            result.rawText.count >= 20 {
            result = await refineWithAppleIntelligence(result)
        }
        return result
        #else
        return fallbackResult(for: "Document")
        #endif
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

    private func recognizeTextAndBarcodes(cgImage: CGImage, orientation: UIImage.Orientation) async -> ([TextBlock], BarcodeInfo?) {
        await withCheckedContinuation { continuation in
            let cgOrientation = cgImageOrientation(from: orientation)
            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    let textRequest = VNRecognizeTextRequest()
                    textRequest.recognitionLevel = .accurate
                    textRequest.usesLanguageCorrection = true
                    textRequest.recognitionLanguages = ["en-US", "ar-SA"]

                    let barcodeRequest = VNDetectBarcodesRequest()

                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: cgOrientation, options: [:])
                    do {
                        try handler.perform([textRequest, barcodeRequest])
                    } catch {
                        continuation.resume(returning: ([], nil))
                        return
                    }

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

                    continuation.resume(returning: (blocks, barcode))
                }
            }
        }
    }

    private func processRecognizedBlocks(_ blocks: [TextBlock], barcode: BarcodeInfo?, imageSize: CGSize) -> DocumentAnalysisResult {
        let sortedBlocks = blocks.sorted { $0.normalizedRect.origin.y < $1.normalizedRect.origin.y }
        let fullText = sortedBlocks.map(\.text).joined(separator: "\n")
        let lower = fullText.lowercased()

        // 1. Extract Named Entities via Apple NaturalLanguage neural NER (Organizations, People, Places)
        let (nlOrg, nlPerson, nlPlace) = extractNamedEntities(from: fullText)

        // 2. Extract Merchant / Issuer (noise-filtered for iPhone screenshots, enhanced with Apple NER)
        let (rawMerchant, merchantRect) = extractMerchant(from: sortedBlocks)
        let merchant = rawMerchant ?? nlOrg

        // 3. Extract Amounts (Total, Subtotal, Tax)
        let (amountString, totalRect) = extractTotalAmount(from: sortedBlocks)
        let (subtotalString, taxString, subtotalRect, taxRect) = extractTaxAndSubtotal(from: sortedBlocks)

        // 4. Extract Dates (Document date & Expiry date — numeric, month-name, and next-line labels)
        let (dateString, expiryDate, dateRect, expiryRect) = extractDates(from: sortedBlocks)

        // 5. Extract Reference / ID / Policy / Tracking / IBAN Numbers
        let refInfo = extractReferenceNumber(from: sortedBlocks)
        let ibanInfo = extractIban(from: sortedBlocks)

        // 6. Extract Payment Method
        let paymentMethod = extractPaymentMethod(from: sortedBlocks)

        // 7. Extract Contact Info (Phone, Email, Website)
        let (phone, email, website) = extractContactInfo(from: sortedBlocks)

        // 8. Extract Domain-Specific Details (Travel & Health)
        let (flight, seat, gate, route, flightRect) = extractTravelDetails(from: sortedBlocks)
        let (doctor, medication, doctorRect, medRect) = extractHealthDetails(from: sortedBlocks)

        // 9. Detect Lens and Document Type using KMP KeywordDictionary + Bilingual Signals + Structural Evidence
        let (lens, docType, lensConfidence) = classifyDocument(
            fullText: fullText,
            lower: lower,
            hasAmount: amountString != nil || ibanInfo != nil || paymentMethod != nil,
            hasTravel: flight != nil || route != nil || seat != nil || gate != nil,
            hasHealth: doctor != nil || medication != nil,
            hasExpiry: expiryDate != nil
        )

        // 10. Build structured metadata (maximum useful evidence for Home, Brain, Briefing & Lenses)
        var metadata: [String: String] = [:]
        metadata["Document Type"] = docType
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
        if let merchant {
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
        } else {
            summaryParts.append(docType)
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
            confidence: max(0.60, lensConfidence),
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

    /// Fast, synchronous text-only classification entry point shared by PhotoLibraryScanner,
    /// BatchFilesImporter, and Email import so every ingestion path uses the same whole-word,
    /// Arabic-proclitic, Tier-1 disambiguation, and currency rules.
    func classifyTextOnly(_ rawText: String) -> (lens: String, docType: String, confidence: Float) {
        let normalized = Self.normalizeArabicNumerals(rawText)
        let lines = normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // Plain text has no OCR geometry or confidence; treat every line as certain.
        let blocks = lines.map { TextBlock(text: $0, normalizedRect: .zero, confidence: 1.0) }
        let fullText = lines.joined(separator: "\n")
        let lower = fullText.lowercased()

        let (amount, _) = extractTotalAmount(from: blocks)
        let (_, expiry, _, _) = extractDates(from: blocks)
        let (flight, seat, gate, route, _) = extractTravelDetails(from: blocks)
        let (doctor, medication, _, _) = extractHealthDetails(from: blocks)

        return classifyDocument(
            fullText: fullText,
            lower: lower,
            hasAmount: amount != nil,
            hasTravel: flight != nil || route != nil || seat != nil || gate != nil,
            hasHealth: doctor != nil || medication != nil,
            hasExpiry: expiry != nil
        )
    }

    private func normalizeArabic(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x064B...0x065F, 0x0670, 0x0640: // tashkeel & tatweel
                continue
            case 0x0622, 0x0623, 0x0625: // آ أ إ -> ا
                out.append("\u{0627}")
            case 0x0649: // ى -> ي
                out.append("\u{064A}")
            case 0x0629: // ة -> ه
                out.append("\u{0647}")
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private func matchesWord(_ text: String, _ word: String) -> Bool {
        let isLatin = word.unicodeScalars.allSatisfy { $0.isASCII }
        if isLatin {
            let escaped = NSRegularExpression.escapedPattern(for: word)
            let pattern = "(?i)(?:^|[^a-z0-9])\(escaped)(?:$|[^a-z0-9])"
            return text.range(of: pattern, options: .regularExpression) != nil
        }
        // Normalize Arabic orthography and allow optional proclitics + definite article (ال / بال / لل / وال / فال / كال)
        let normText = normalizeArabic(text)
        let normWord = normalizeArabic(word)
        let escaped = NSRegularExpression.escapedPattern(for: normWord)
        let pattern = "(?:^|[\\s\\p{P}])(?:[وفبكل]?ال|[وفبكل])?\(escaped)(?:$|[\\s\\p{P}])"
        return normText.range(of: pattern, options: .regularExpression) != nil
    }

    private func matchesAnyWord(_ text: String, _ words: [String]) -> Bool {
        words.contains { matchesWord(text, $0) }
    }

    private func countWordMatches(_ text: String, _ words: [String]) -> Int {
        words.reduce(0) { $0 + (matchesWord(text, $1) ? 1 : 0) }
    }

    private func classifyDocument(
        fullText: String,
        lower: String,
        hasAmount: Bool,
        hasTravel: Bool,
        hasHealth: Bool,
        hasExpiry: Bool
    ) -> (lens: String, docType: String, confidence: Float) {
        // Tier 1: High-precision disambiguation rules (prevents cross-lens traps like
        // flight invoices, insurance premiums, and visa fees being misclassified as MONEY).
        let isBoardingPass = matchesAnyWord(lower, ["boarding pass", "بطاقة صعود"]) ||
            (hasTravel && matchesAnyWord(lower, ["boarding", "gate", "seat", "terminal", "airline", "flight", "pnr", "طيران", "بوابة"]))
        if isBoardingPass {
            return ("TRAVEL", "Boarding Pass", 0.94)
        }

        let isHotelBooking = matchesAnyWord(lower, ["hotel", "resort", "airbnb", "booking.com", "فندق"]) &&
            matchesAnyWord(lower, ["check-in", "check in", "check-out", "check out", "reservation", "booking", "nights", "room", "حجز"])
        if isHotelBooking {
            return ("TRAVEL", "Hotel Booking", 0.92)
        }

        let isFlightTicket = matchesAnyWord(lower, ["e-ticket", "etkt", "flight", "airline", "itinerary", "departure", "arrival", "airport", "طيران", "تذكرة طيران", "رحلة طيران"]) &&
            (hasTravel || matchesAnyWord(lower, ["passenger", "pnr", "booking", "airport", "terminal", "مطار", "مسافر", "حجز"]))
        if isFlightTicket {
            return ("TRAVEL", "Flight Ticket", 0.91)
        }

        // Check Travel Visa BEFORE Passport (real visas almost always mention "Passport No."),
        // and exclude Visa credit/debit cards.
        let isPaymentCard = matchesAnyWord(lower, ["credit card", "debit card", "mastercard", "contactless", "card ending", "pin entry", "visa debit", "visa credit"])
            || lower.range(of: #"visa\s*\*+\d{4}"#, options: .regularExpression) != nil
        if !isPaymentCard && matchesAnyWord(lower, ["visa", "تأشيرة"]) && matchesAnyWord(lower, ["entry", "passport", "embassy", "consulate", "schengen", "valid", "expiry", "سفر", "دخول", "إقامة"]) {
            return ("TRAVEL", "Visa", 0.92)
        }
        if matchesAnyWord(lower, ["passport", "جواز سفر"]) {
            return ("BUREAUCRACY", "Passport", 0.95)
        }
        if matchesAnyWord(lower, ["national id", "iqama", "identity card", "driving license", "driver's license", "driver license", "بطاقة رقم قومي", "هوية وطنية", "رخصة قيادة", "إقامة"]) {
            let docType = matchesAnyWord(lower, ["license", "رخصة"]) ? "Driver's License" : "ID Card"
            return ("BUREAUCRACY", docType, 0.93)
        }

        // Check Prescriptions & Lab Results BEFORE generic insurance+medical so clinic bills/Rx aren't shadowed.
        let isPrescription = matchesAnyWord(lower, ["prescription", "rx", "وصفة طبية", "روشتة"]) ||
            (hasHealth && matchesAnyWord(lower, ["tablet", "capsule", "dosage", "pharmacy", "refill", "daily", "صيدلية", "دواء", "قرص"]))
        if isPrescription {
            return ("HEALTH", "Prescription", 0.93)
        }

        let isLabResult = matchesAnyWord(lower, ["lab result", "laboratory", "blood test", "pathology", "radiology", "x-ray", "mri", "ultrasound", "hemoglobin", "cholesterol", "glucose", "hba1c", "cbc", "tsh", "reference range", "تحليل", "مختبر", "معمل", "أشعة", "تقرير طبي", "صورة دم"])
        if isLabResult {
            return ("HEALTH", "Lab Result", 0.91)
        }

        if matchesAnyWord(lower, ["insurance policy", "policy number", "policy #", "بوليصة تأمين", "وثيقة تأمين"]) ||
            (matchesAnyWord(lower, ["insurance", "تأمين"]) && matchesAnyWord(lower, ["policy", "coverage", "premium", "claim", "vehicle", "car", "medical", "وثيقة", "تغطية"])) {
            return ("BUREAUCRACY", "Insurance Policy", 0.92)
        }

        let isDelivery = matchesAnyWord(lower, ["tracking number", "out for delivery", "order confirmed", "order confirmation", "shipment", "aramex", "smsa", "bosta", "dhl", "fedex", "ups", "شحنة", "طرد", "رقم التتبع", "توصيل"])
        if isDelivery {
            return ("MONEY", "Order Confirmation", 0.90)
        }

        // Tier 2: Whole-word weighted scoring across all 5 lenses + shared KMP KeywordDictionary
        var scores: [String: Int] = ["MONEY": 0, "HEALTH": 0, "TRAVEL": 0, "BUREAUCRACY": 0, "MEDIA": 0]
        var kmpSubmodule: String? = nil

        let kmpMatches = KeywordDictionary.shared.detectHierarchy(text: fullText)
        for (lensKey, submodule) in kmpMatches {
            let normalized = lensKey.uppercased()
            if scores[normalized] != nil {
                scores[normalized, default: 0] += 3
                if kmpSubmodule == nil { kmpSubmodule = submodule }
            }
        }

        let moneyWords = [
            "invoice", "tax invoice", "receipt", "subtotal", "grand total", "total", "vat", "sales tax",
            "payment", "paid", "amount due", "balance", "bank transfer", "transfer", "instapay", "stc pay",
            "fawry", "vodafone cash", "iban", "bank statement", "salary", "payroll", "installment",
            "order summary", "order confirmed", "tracking number", "shipped", "delivery", "amazon", "noon",
            "talabat", "uber", "careem", "subscription", "electricity", "water bill", "utility", "warranty", "refund",
            "فاتورة", "إيصال", "ضريبة", "المجموع", "الإجمالي", "المبلغ", "تحويل", "حوالة", "تم التحويل",
            "إنستا باي", "انستاباي", "فوري", "فودافون كاش", "عملية ناجحة", "رصيد", "حساب بنكي",
            "كهرباء", "مياه", "اشتراك", "قسط", "ضمان", "شحن", "طلب", "جنيه", "ريال", "درهم", "دينار"
        ]
        let healthWords = [
            "doctor", "clinic", "hospital", "patient", "pharmacy", "medical", "diagnosis", "dosage",
            "tablet", "capsule", "dental", "dentist", "vaccine", "allergy", "blood", "symptom", "surgery",
            "دواء", "وصفة", "صيدلية", "مستشفى", "عيادة", "طبيب", "دكتور", "تحليل", "مختبر", "أشعة"
        ]
        let travelWords = [
            "flight", "airline", "boarding", "terminal", "airport", "hotel", "resort", "check-in",
            "check-out", "booking", "reservation", "itinerary", "departure", "arrival", "passenger",
            "pnr", "airbnb", "expedia", "luggage", "baggage",
            "طيران", "رحلة", "تذكرة", "سفر", "فندق", "حجز", "تأشيرة", "مطار", "مسافر"
        ]
        let bureaucracyWords = [
            "contract", "lease", "agreement", "tenancy", "license", "permit", "ministry", "government",
            "certificate", "registration", "notary", "legal", "tax id", "insurance", "policy", "vehicle",
            "vin", "diploma", "degree", "transcript", "embassy", "municipality",
            "عقد", "إيجار", "اتفاقية", "هوية", "إقامة", "رخصة", "تأمين", "وثيقة", "شهادة", "حكومة", "وزارة"
        ]
        let mediaWords = [
            "recipe", "ingredients", "tablespoon", "teaspoon", "preheat", "book review", "chapter",
            "author", "movie", "episode", "season", "podcast", "watchlist", "album", "playlist",
            "مقال", "كتاب", "فيلم", "مسلسل", "بودكاست"
        ]

        scores["MONEY", default: 0] += countWordMatches(lower, moneyWords) * 2
        scores["HEALTH", default: 0] += countWordMatches(lower, healthWords) * 3
        scores["TRAVEL", default: 0] += countWordMatches(lower, travelWords) * 3
        scores["BUREAUCRACY", default: 0] += countWordMatches(lower, bureaucracyWords) * 3
        scores["MEDIA", default: 0] += countWordMatches(lower, mediaWords) * 2

        if hasAmount { scores["MONEY", default: 0] += 3 }
        if hasTravel { scores["TRAVEL", default: 0] += 4 }
        if hasHealth { scores["HEALTH", default: 0] += 4 }
        if hasExpiry && scores["BUREAUCRACY", default: 0] > 0 { scores["BUREAUCRACY", default: 0] += 2 }

        let sorted = scores.sorted { $0.value > $1.value }
        let top = sorted.first!

        // Require a real minimum score (>= 3) before assigning a lens; otherwise stay honestly GENERAL.
        if top.value < 3 {
            return ("GENERAL", "Document", 0.50)
        }

        let lens = top.key
        let docType: String
        switch lens {
        case "MONEY":
            if matchesAnyWord(lower, ["transfer", "instapay", "stc pay", "iban", "تحويل"]) {
                docType = "Bank Transfer"
            } else if matchesAnyWord(lower, ["bank statement", "statement", "رصيد"]) {
                docType = "Bank Statement"
            } else if matchesAnyWord(lower, ["order summary", "order confirmed", "tracking number", "shipped", "delivery", "شحن"]) {
                docType = "Order Confirmation"
            } else if matchesAnyWord(lower, ["electricity", "water bill", "utility", "كهرباء", "مياه"]) {
                docType = "Utility Bill"
            } else if matchesAnyWord(lower, ["subscription", "اشتراك"]) {
                docType = "Subscription"
            } else if matchesAnyWord(lower, ["invoice", "tax invoice", "فاتورة"]) {
                docType = "Invoice"
            } else {
                docType = "Receipt"
            }
        case "HEALTH":
            docType = matchesAnyWord(lower, ["prescription", "rx", "وصفة"]) ? "Prescription" : "Medical Record"
        case "TRAVEL":
            docType = matchesAnyWord(lower, ["hotel", "resort", "فندق"]) ? "Hotel Booking" : "Travel Document"
        case "BUREAUCRACY":
            if matchesAnyWord(lower, ["contract", "lease", "عقد", "إيجار"]) {
                docType = "Contract"
            } else if matchesAnyWord(lower, ["certificate", "diploma", "شهادة"]) {
                docType = "Certificate"
            } else {
                docType = "Official Document"
            }
        case "MEDIA":
            if matchesAnyWord(lower, ["recipe", "ingredients"]) {
                docType = "Recipe"
            } else if matchesAnyWord(lower, ["movie", "episode", "فيلم", "مسلسل"]) {
                docType = "Watchlist Item"
            } else {
                docType = kmpSubmodule?.capitalized ?? "Saved Note"
            }
        default:
            docType = "Document"
        }

        let confidence = min(0.97, Float(top.value) / 12.0 + 0.55)
        return (lens, docType, confidence)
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
            let hasExpiryKeyword = lower.contains("exp") || lower.contains("expiry") || lower.contains("valid until") ||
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
        let gatePattern = #"(?i)\b(?:gate)[\s#:]*([A-Z0-9]{1,4})\b"#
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

        let doctorPattern = #"(?i)\b((?:Dr\.?|د\.)\s*[A-Za-z\u0600-\u06FF]+(?:\s+[A-Za-z\u0600-\u06FF]+){0,2})"#
        let medPattern = #"(?i)\b([A-Za-z]{4,24}\s+\d{1,4}\s*(?:mg|mcg|ml|g))\b"#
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

    /// When Apple Intelligence (iOS 26+ FoundationModels, e.g. iPhone 16 Pro) is available,
    /// asks the on-device LLM to refine lens classification, title, and summary using strictly
    /// grounded OCR text. Fails closed to the deterministic result on any error or invalid JSON.
    private func refineWithAppleIntelligence(_ base: DocumentAnalysisResult) async -> DocumentAnalysisResult {
        let excerpt = String(base.rawText.prefix(1200))
        let prompt = """
        Classify this personal document from its OCR text. Output ONLY valid JSON with keys: lens, title, summary.
        Allowed lens values: MONEY, TRAVEL, HEALTH, BUREAUCRACY, MEDIA, GENERAL.
        - MONEY: receipts, invoices, bank transfers, statements, bills, orders, subscriptions, warranties.
        - TRAVEL: flights, boarding passes, hotels, visas, itineraries.
        - HEALTH: prescriptions, lab results, medical reports, clinics, pharmacies.
        - BUREAUCRACY: passports, national IDs, driver licenses, contracts, leases, insurance policies, certificates, vehicle docs.
        - MEDIA: articles, books, movies, recipes, podcasts, personal notes.
        - GENERAL: anything else.
        Keep title concise (<= 45 chars, no status-bar noise) and summary 1 short factual sentence in the document's language.
        JSON format: {"lens":"MONEY","title":"...","summary":"..."}
        OCR:
        \(excerpt)
        """

        guard let rawReply = try? await AppleIntelligenceBridge.shared.generate(prompt: prompt, maxTokens: 160, temperature: 0.1) else {
            return base
        }

        // Extract JSON object even if wrapped in markdown fences
        guard let startIdx = rawReply.firstIndex(of: "{"),
              let endIdx = rawReply.lastIndex(of: "}"),
              startIdx < endIdx else {
            return base
        }
        let jsonSlice = String(rawReply[startIdx...endIdx])
        guard let data = jsonSlice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return base
        }

        let allowedLenses: Set<String> = ["MONEY", "TRAVEL", "HEALTH", "BUREAUCRACY", "MEDIA", "GENERAL"]
        let aiLens = (obj["lens"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let validLens = (aiLens != nil && allowedLenses.contains(aiLens!)) ? aiLens! : base.inferredLens

        let aiTitle = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validTitle = (aiTitle != nil && aiTitle!.count >= 3 && aiTitle!.count <= 60) ? aiTitle! : base.inferredTitle

        let aiSummary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validSummary = (aiSummary != nil && aiSummary!.count >= 6 && aiSummary!.count <= 220) ? aiSummary! : base.inferredSummary

        return DocumentAnalysisResult(
            rawText: base.rawText,
            inferredTitle: validTitle,
            inferredSummary: validSummary,
            inferredLens: validLens,
            confidence: max(base.confidence, 0.90),
            metadata: base.metadata,
            evidenceCoordinates: base.evidenceCoordinates,
            detectedExpiryDate: base.detectedExpiryDate
        )
    }

    private func fallbackResult(for label: String) -> DocumentAnalysisResult {
        let now = Date()
        let df = DateFormatter()
        df.dateStyle = .medium
        return DocumentAnalysisResult(
            rawText: "",
            inferredTitle: "\(label) \(df.string(from: now))",
            inferredSummary: "Captured on \(df.string(from: now)).",
            inferredLens: "MEDIA",
            confidence: 0.5,
            metadata: ["Type": label, "Date": df.string(from: now)],
            evidenceCoordinates: [:],
            detectedExpiryDate: nil
        )
    }
}
