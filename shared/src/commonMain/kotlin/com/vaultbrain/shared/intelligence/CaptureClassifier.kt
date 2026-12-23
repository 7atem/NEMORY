package com.vaultbrain.shared.intelligence

/** [lens] is `GENERAL` when the text is not clearly one of the known kinds of document. */
data class CaptureCategory(val lens: String, val documentType: String, val confidence: Float) {
    val isDocument: Boolean get() = lens != GENERAL

    companion object {
        const val GENERAL = "GENERAL"
    }
}

/**
 * Decides what a photo or screenshot is from the text read in it.
 *
 * Everyday words appear in chats, posts and shop windows, so one word never decides: a category
 * needs a phrase typical of that document plus at least one more sign of it, or several signs
 * together. Anything less stays General, because a wrong category is worse than none.
 */
object CaptureClassifier {
    private const val THRESHOLD = 4
    private const val PHRASE_POINTS = 3
    private const val MAX_SUPPORT = 5

    private enum class Sign { AMOUNT, TOTAL, PRICES, IBAN, FLIGHT, ROUTE, SEAT, DOSE, DOSE_LINE, DOCTOR, LAB_UNIT, PASSPORT_CODE, LOOKS_LIKE_RECEIPT, LOOKS_LIKE_MEDICINE, LOOKS_LIKE_PASSPORT }

    private class Kind(
        val lens: String,
        val type: String,
        phrases: String,
        support: String,
        val signs: Map<Sign, Int> = emptyMap(),
        /** When set, at least one of these must appear. */
        requires: String = "",
        /** Payment words appear on most documents, so these only win when nothing specific does. */
        val generic: Boolean = false,
    ) {
        val phrases = terms(phrases)
        val support = terms(support)
        val requires = terms(requires)
    }

    private fun terms(list: String): List<String> =
        list.split(',', '\n').map { normalize(it).trim() }.filter { it.isNotEmpty() }.distinct()

    // Order breaks ties, most specific first.
    private val kinds: List<Kind> by lazy {
        listOf(
            Kind(
                "TRAVEL", "Boarding Pass",
                "boarding pass, boarding time, بطاقة صعود, بطاقة الصعود",
                "boarding, gate, seat, flight, terminal, passenger, pnr, departure, zone, بوابة, مقعد, رحلة, مسافر, المغادرة",
                mapOf(Sign.FLIGHT to 2, Sign.ROUTE to 2, Sign.SEAT to 1),
                requires = "boarding, boarding pass, بطاقة صعود, بطاقة الصعود",
            ),
            Kind(
                "TRAVEL", "Flight Ticket",
                "e-ticket, eticket, etkt, flight itinerary, itinerary receipt, flight confirmation, تذكرة طيران, رحلة طيران, حجز طيران",
                "flight, airline, airways, passenger, pnr, booking reference, departure, arrival, airport, terminal, baggage, " +
                    "مطار, مسافر, طيران, المغادرة, الوصول, رقم الرحلة",
                mapOf(Sign.FLIGHT to 2, Sign.ROUTE to 2, Sign.SEAT to 1),
            ),
            Kind(
                "TRAVEL", "Hotel Booking",
                "hotel reservation, hotel booking, reservation confirmed, حجز فندق, حجز الفندق",
                "hotel, resort, airbnb, booking.com, agoda, check-in, check-out, checkin, checkout, guest, night, room, reservation, booking, " +
                    "فندق, منتجع, حجز, تسجيل الوصول, تسجيل المغادرة, ليلة, ليالي, غرفة, نزيل",
                requires = "hotel, resort, airbnb, booking.com, agoda, فندق, منتجع",
            ),
            Kind(
                "TRAVEL", "Visa",
                "entry visa, tourist visa, visit visa, e-visa, evisa, visa type, visa number, visa no, schengen, تأشيرة",
                "passport, embassy, consulate, valid until, valid from, entries, duration of stay, nationality, sponsor, " +
                    "جواز, سفارة, قنصلية, صالحة, الجنسية, مدة الإقامة, دخول",
            ),
            Kind(
                "BUREAUCRACY", "Passport",
                "passport, جواز سفر, جواز السفر",
                "nationality, date of birth, place of birth, date of issue, date of expiry, surname, given names, authority, passport no, " +
                    "الجنسية, تاريخ الميلاد, محل الميلاد, تاريخ الإصدار, تاريخ الانتهاء, جهة الإصدار",
                mapOf(Sign.PASSPORT_CODE to 4, Sign.LOOKS_LIKE_PASSPORT to 2),
            ),
            Kind(
                "BUREAUCRACY", "Driver's License",
                "driving license, driving licence, driver license, driver's license, driver licence, driver's licence, رخصة قيادة, رخصة القيادة",
                "license no, licence no, class, date of birth, expiry, expires, exp, dob, issued, valid until, nationality, " +
                    "تاريخ الميلاد, تاريخ الانتهاء, تاريخ التحرير, المرور, الجنسية, صالحة",
            ),
            Kind(
                "BUREAUCRACY", "ID Card",
                "national id, national identity, identity card, id card, iqama, resident identity, emirates id, civil id, " +
                    "بطاقة رقم قومي, الرقم القومي, تحقيق الشخصية, هوية وطنية, الهوية الوطنية, هوية مقيم, رخصة إقامة, البطاقة المدنية",
                "nationality, date of birth, id number, id no, expiry, expires, sex, issued, " +
                    "الجنسية, تاريخ الميلاد, جمهورية مصر العربية, المملكة العربية السعودية, وزارة الداخلية, رقم الهوية, المهنة, الديانة",
            ),
            Kind(
                "BUREAUCRACY", "Vehicle Registration",
                "vehicle registration, registration card, رخصة تسيير, رخصة سيارة, رخصة مركبة, استمارة السيارة",
                "vehicle, plate number, plate no, chassis, vin, engine no, engine number, model, owner, " +
                    "رقم اللوحة, رقم الشاسيه, الشاسيه, الموتور, الموديل, الماركة, المالك",
            ),
            Kind(
                "BUREAUCRACY", "Insurance Policy",
                "insurance policy, insurance card, certificate of insurance, policy number, policy no, policyholder, " +
                    "بوليصة تأمين, وثيقة تأمين, وثيقة التأمين, بطاقة تأمين, التأمين الطبي",
                "insurance, premium, coverage, insured, member id, claim, deductible, copay, تأمين, المؤمن له, تغطية, القسط",
            ),
            Kind(
                "BUREAUCRACY", "Contract",
                "lease agreement, rental agreement, tenancy contract, employment contract, this agreement, " +
                    "عقد إيجار, عقد عمل, عقد بيع, الطرف الأول, الطرف الثاني",
                "landlord, tenant, lessee, lessor, party, parties, hereby, hereinafter, signature, clause, " +
                    "المؤجر, المستأجر, عقد, توقيع, بند, البند",
            ),
            Kind(
                "BUREAUCRACY", "Certificate",
                "birth certificate, marriage certificate, certificate of, this is to certify, شهادة ميلاد, شهادة تخرج, شهادة تقدير, نشهد بأن, وثيقة زواج",
                "certificate, university, awarded, registrar, degree, diploma, completion, ministry, جامعة, وزارة, درجة, بكالوريوس, السجل المدني",
            ),
            Kind(
                "HEALTH", "Lab Result",
                "reference range, lab result, laboratory report, blood test, hba1c, complete blood count, normal range, " +
                    "نتائج التحاليل, نتيجة التحليل, تحليل دم, صورة دم, المعدل الطبيعي",
                "hemoglobin, haemoglobin, cholesterol, glucose, platelets, wbc, rbc, tsh, triglycerides, creatinine, laboratory, specimen, patient, " +
                    "مختبر, معمل, هيموجلوبين, كوليسترول, المريض",
                mapOf(Sign.LAB_UNIT to 2),
            ),
            Kind(
                "HEALTH", "Prescription",
                "prescription, وصفة طبية, روشتة",
                "dosage, tablet, capsule, refill, pharmacy, times daily, once daily, twice daily, times a day, after meals, patient, doctor, clinic, " +
                    "صيدلية, قرص, أقراص, كبسولة, مرات يوميا, بعد الأكل, طبيب, عيادة",
                mapOf(Sign.DOSE to 2, Sign.DOCTOR to 1),
            ),
            Kind(
                "HEALTH", "Medicine",
                "film-coated tablets, active ingredient, keep out of the reach of children, oral suspension, أقراص مغلفة, المادة الفعالة, بعيدا عن متناول الأطفال",
                "tablet, capsule, syrup, cream, ointment, injection, oral, orale, pharma, pharmaceuticals, paracetamol, paracétamol, ibuprofen, comprimés, gélules, " +
                    "أقراص, كبسولة, كبسولات, شراب, مرهم, حقن, باراسيتامول, للأدوية",
                mapOf(Sign.DOSE to 3, Sign.DOSE_LINE to 1, Sign.LOOKS_LIKE_MEDICINE to 3),
            ),
            Kind(
                "HEALTH", "Medical Record",
                "medical report, discharge summary, radiology report, mri scan, ultrasound, x-ray, vaccination certificate, immunization record, " +
                    "تقرير طبي, تقرير أشعة, شهادة تطعيم",
                "patient, diagnosis, hospital, clinic, physician, doctor, symptoms, treatment, radiology, vaccine, " +
                    "مستشفى, عيادة, المريض, تشخيص, طبيب, أشعة, علاج",
                mapOf(Sign.DOCTOR to 1),
            ),
            Kind(
                "MONEY", "Bank Transfer",
                "bank transfer, transfer successful, transaction successful, money sent, instapay, " +
                    "تم التحويل, تم تحويل, عملية ناجحة, تمت العملية بنجاح, تحويل بنكي, حوالة",
                "transfer, sent, recipient, beneficiary, reference, transaction, from account, to account, stc pay, vodafone cash, " +
                    "فودافون كاش, انستاباي, تحويل, المستفيد, المستلم, المرسل, رقم العملية, رقم المرجع",
                mapOf(Sign.AMOUNT to 2, Sign.IBAN to 2),
                // Invoices also print an IBAN and an amount.
                requires = "transfer, transferred, transaction successful, money sent, instapay, stc pay, vodafone cash, " +
                    "فودافون كاش, انستاباي, تحويل, التحويل, حوالة, عملية ناجحة, تمت العملية بنجاح, المستفيد",
            ),
            Kind(
                "MONEY", "Bank Statement",
                "account statement, bank statement, statement of account, available balance, كشف حساب, الرصيد المتاح",
                "opening balance, closing balance, balance, debit, credit, withdrawal, deposit, account number, رصيد, سحب, إيداع, رقم الحساب",
                mapOf(Sign.AMOUNT to 1, Sign.IBAN to 1),
            ),
            Kind(
                "MONEY", "Order Confirmation",
                "order confirmed, order confirmation, order placed, order summary, out for delivery, tracking number, " +
                    "تم تأكيد الطلب, رقم التتبع, خارج للتوصيل, رقم الشحنة, ملخص الطلب",
                "order number, order no, order, shipped, shipment, delivered, delivery, arriving, dhl, fedex, aramex, bosta, smsa, amazon, noon, " +
                    "رقم الطلب, شحنة, توصيل, طلبك, أمازون, نون",
                mapOf(Sign.AMOUNT to 1),
            ),
            Kind(
                "MONEY", "Utility Bill",
                "electricity bill, water bill, gas bill, internet bill, phone bill, utility bill, meter reading, " +
                    "فاتورة كهرباء, فاتورة الكهرباء, فاتورة مياه, فاتورة المياه, فاتورة غاز, فاتورة الغاز, شركة الكهرباء, قراءة العداد",
                "electricity, kwh, amount due, due date, billing period, meter, " +
                    "كهرباء, مياه, المستحق, الاستحقاق, العداد, فاتورة, استهلاك",
                mapOf(Sign.AMOUNT to 1),
            ),
            Kind(
                "MONEY", "Subscription",
                "subscription, renews on, next billing date, اشتراك, تجديد الاشتراك",
                "monthly, yearly, plan, billing, renew, renewal, cancel anytime, شهري, سنوي, الباقة, تجديد",
                mapOf(Sign.AMOUNT to 1),
            ),
            Kind(
                "MONEY", "Warranty",
                "warranty card, warranty certificate, limited warranty, warranty period, شهادة ضمان, فترة الضمان, بطاقة ضمان",
                "warranty, serial number, serial no, model, purchase date, ضمان, الرقم التسلسلي, تاريخ الشراء, الموديل",
            ),
            Kind(
                "MONEY", "Invoice",
                "invoice, facture, فاتورة",
                "total, subtotal, vat, amount due, bill to, due date, qty, quantity, unit price, invoice no, invoice number, tax, tva, montant, " +
                    "الإجمالي, المجموع, ضريبة, ضريبية, الكمية, السعر, رقم الفاتورة",
                mapOf(Sign.AMOUNT to 1, Sign.TOTAL to 1, Sign.LOOKS_LIKE_RECEIPT to 1),
                generic = true,
            ),
            Kind(
                "MONEY", "Receipt",
                "receipt, thank you for shopping, customer copy, merchant copy, إيصال, شكرا لزيارتكم",
                "total, subtotal, grand total, vat, tax, cash, change, qty, cashier, visa, mastercard, mada, card ending, approved, paid, gst, service charge, serv chg, " +
                    "الإجمالي, المجموع, ضريبة, نقدا, الكاشير, الكمية, المدفوع, الباقي",
                mapOf(Sign.AMOUNT to 1, Sign.TOTAL to 2, Sign.PRICES to 1, Sign.LOOKS_LIKE_RECEIPT to 3),
                generic = true,
            ),
            Kind(
                "MEDIA", "Recipe",
                "ingredients, المقادير, طريقة التحضير",
                "tablespoon, teaspoon, tbsp, tsp, cup, preheat, oven, bake, stir, recipe, whisk, ملعقة, كوب, الفرن, وصفة, يقلب",
            ),
            Kind(
                "MEDIA", "Film or Series",
                "imdb, rotten tomatoes, now streaming, watch trailer, official trailer, مسلسل, فيلم",
                "movie, film, episode, season, cast, director, directed by, starring, trailer, netflix, series, " +
                    "حلقة, الحلقة, الموسم, بطولة, إخراج, نتفليكس, شاهد",
            ),
            Kind(
                "MEDIA", "Book",
                "isbn, goodreads, book review, bestseller, رواية, دار النشر",
                "book, author, chapter, paperback, hardcover, novel, pages, kindle, مؤلف, تأليف, كتاب, الفصل, الطبعة",
            ),
        )
    }

    /** [photoLabels] are what Vision sees in the image; they count as one more sign, never on their own. */
    fun classify(text: String, photoLabels: List<String> = emptyList()): CaptureCategory {
        val words = normalize(text)
        val signs = findSigns(asciiDigits(text), words) + photoLabels.mapNotNull(labelSigns::get)

        val ranked = kinds.mapNotNull { kind ->
            if (kind.requires.isNotEmpty() && kind.requires.none { it.isIn(words) }) return@mapNotNull null
            val points = countDistinct(words, kind.phrases) * PHRASE_POINTS +
                minOf(countDistinct(words, kind.support), MAX_SUPPORT) +
                kind.signs.entries.sumOf { (sign, points) -> if (sign in signs) points else 0 }
            if (points >= THRESHOLD) kind to points else null
        }
        val best = ranked.filterNot { it.first.generic }.ifEmpty { ranked }.maxByOrNull { it.second }
            ?: return CaptureCategory(CaptureCategory.GENERAL, "Document", 0.5f)
        return CaptureCategory(best.first.lens, best.first.type, minOf(0.95f, 0.45f + best.second * 0.05f))
    }

    /** Matching terms, not counting one that is only part of a longer match ("invoice" in "tax invoice"). */
    private fun countDistinct(words: String, terms: List<String>): Int {
        val found = terms.filter { it.isIn(words) }
        return found.count { term -> found.none { it !== term && " $it ".contains(" $term ") } }
    }

    private fun String.isIn(words: String): Boolean {
        if (words.contains(" $this ")) return true
        if (first() in ARABIC_LETTERS) return ARABIC_PREFIXES.any { words.contains(" $it$this ") }
        return words.contains(" ${this}s ")
    }

    private val ARABIC_LETTERS = '\u0621'..'\u064A'
    private val ARABIC_PREFIXES = listOf("ال", "و", "ب", "ل", "ف", "وال", "بال", "لل", "فال", "كال")

    /**
     * Lower-case words separated by single spaces, with Arabic spelling variants unified, so terms
     * can be matched as whole words without regular expressions, whose Unicode classes behave
     * differently in Kotlin/Native.
     */
    private fun normalize(text: String): String {
        val out = StringBuilder(" ")
        for (raw in asciiDigits(text)) {
            val c = when (raw) {
                '\u0622', '\u0623', '\u0625' -> '\u0627'
                '\u0649' -> '\u064A'
                '\u0629' -> '\u0647'
                else -> raw.lowercaseChar()
            }
            when {
                c in '\u064B'..'\u065F' || c == '\u0670' || c == '\u0640' -> Unit
                c.isLetterOrDigit() -> out.append(c)
                out.last() != ' ' -> out.append(' ')
            }
        }
        if (out.last() != ' ') out.append(' ')
        return out.toString()
    }

    private fun asciiDigits(text: String): String = buildString(text.length) {
        for (c in text) append(
            when (c) {
                in '\u0660'..'\u0669' -> '0' + (c - '\u0660')
                in '\u06F0'..'\u06F9' -> '0' + (c - '\u06F0')
                '\u066B' -> '.'
                '\u066C' -> ','
                else -> c
            }
        )
    }

    private val amount = Regex(
        "(?:(?:\\b(?:EGP|SAR|AED|USD|EUR|GBP|KWD|QAR|BHD|OMR|JOD|LE)|[$€£])\\s?[0-9][0-9.,]*)|" +
            "(?:[0-9][0-9.,]*\\s?(?:(?:EGP|SAR|AED|USD|EUR|GBP|KWD|QAR|BHD|OMR|JOD|LE)\\b|[$€£]|ج\\.م|ر\\.س|د\\.إ|جنيه|ريال|درهم|دينار))",
    )
    private val decimalNumber = Regex("[0-9]+[.,][0-9]{2}(?![0-9])")
    private val iban = Regex("\\b[A-Z]{2}[0-9]{2}(?: ?[A-Z0-9]{4}){3,7}")
    private val flight = Regex(
        "\\b(?:MS|SM|NP|NE|EK|FZ|EY|G9|3L|SV|XY|F3|QR|GF|WY|KU|J9|RJ|ME|TK|PC|BA|LH|AF|KL|AZ|LX|OS|IB|VY|FR|U2|W6|A3|UA|AA|DL|AC|AI|SQ|CX|TG|MH|JL|NH|KE|ET|KQ|AT|TU)" +
            " ?[0-9]{3,4}\\b",
    )
    private val route = Regex("\\b([A-Z]{3})\\s*(?:->|→|➔|✈|-|–|/|to|TO)\\s*([A-Z]{3})\\b")
    private val seat = Regex("(?:seat|مقعد)\\s*:?\\s*[0-9]{1,2}\\s?[a-k]\\b", RegexOption.IGNORE_CASE)
    private val dose = Regex("[0-9]\\s?(?:mg\\b|mcg\\b|ملجم|مجم|ملغ)", RegexOption.IGNORE_CASE)
    private val doseLine = Regex("[^a-z0-9]*[0-9]{1,4}\\s?(?:mg|mcg|ملجم|مجم|ملغ)[^a-z0-9]*", RegexOption.IGNORE_CASE)
    private val foodLabelWords = listOf("calories", "sodium", "protein", "carbohydrate", "nutrition", "سعرات", "صوديوم", "بروتين")
    private val doctor = Regex("(?:\\bdr(?:\\.|\\s)\\s*[a-z]{2})|(?:\\bdoctor\\s+[a-z]{2})|(?:دكتور)|(?:(?:^|\\s)د\\.\\s?[ء-ي])", RegexOption.IGNORE_CASE)
    private val labUnit = Regex("(?:mg/dl|g/dl|mmol/l|miu/l|u/l|ng/ml)", RegexOption.IGNORE_CASE)
    private val totalWords = listOf("total", "الاجمالي", "المجموع", "اجمالي")

    private val labelSigns = mapOf(
        "receipt" to Sign.LOOKS_LIKE_RECEIPT,
        "medicine" to Sign.LOOKS_LIKE_MEDICINE,
        "passport" to Sign.LOOKS_LIKE_PASSPORT,
    )

    private val airports = setOf(
        "CAI", "HBE", "ALY", "HRG", "SSH", "LXR", "ASW", "RMF", "SPX", "CCE", "JED", "RUH", "DMM", "MED", "AHB", "TIF", "DXB", "DWC", "AUH",
        "SHJ", "RKT", "DOH", "KWI", "BAH", "MCT", "AMM", "BEY", "BGW", "EBL", "KRT", "TUN", "ALG", "CMN", "RAK", "TIP", "IST", "SAW", "AYT",
        "ESB", "LHR", "LGW", "STN", "LTN", "MAN", "CDG", "ORY", "FRA", "MUC", "BER", "DUS", "AMS", "BRU", "ZRH", "GVA", "VIE", "FCO", "MXP",
        "VCE", "MAD", "BCN", "LIS", "ATH", "CPH", "ARN", "OSL", "HEL", "WAW", "PRG", "BUD", "OTP", "SOF", "DUB", "JFK", "EWR", "LGA", "BOS",
        "IAD", "ORD", "ATL", "MIA", "DFW", "IAH", "DEN", "LAX", "SFO", "SEA", "YYZ", "YUL", "YVR", "DEL", "BOM", "KHI", "LHE", "ISB", "DAC",
        "CMB", "BKK", "SIN", "KUL", "CGK", "DPS", "MNL", "HKG", "PEK", "PVG", "CAN", "ICN", "HND", "NRT", "SYD", "MEL", "ADD", "NBO", "LOS", "JNB", "CPT",
    )

    private fun findSigns(text: String, words: String): Set<Sign> = buildSet {
        val hasAmount = amount.containsMatchIn(text)
        if (hasAmount) add(Sign.AMOUNT)
        // Shops print the word and the number in separate columns, so they need not be on one line.
        val hasPrices = decimalNumber.findAll(text).take(3).count() == 3
        if (hasPrices) add(Sign.PRICES)
        if (totalWords.any { it.isIn(words) } && (hasAmount || hasPrices)) add(Sign.TOTAL)
        if (iban.containsMatchIn(text)) add(Sign.IBAN)
        if (flight.containsMatchIn(text)) add(Sign.FLIGHT)
        if (route.findAll(text).any { it.groupValues[1] in airports && it.groupValues[2] in airports }) add(Sign.ROUTE)
        if (seat.containsMatchIn(text)) add(Sign.SEAT)
        if (dose.containsMatchIn(text) && foodLabelWords.none { it.isIn(words) }) {
            add(Sign.DOSE)
            // A box prints the strength on its own line; in a chat it is part of a sentence.
            if (text.lineSequence().any(doseLine::matches)) add(Sign.DOSE_LINE)
        }
        if (doctor.containsMatchIn(text)) add(Sign.DOCTOR)
        if (labUnit.containsMatchIn(text)) add(Sign.LAB_UNIT)
        if ("P<" in text) add(Sign.PASSPORT_CODE)
    }
}
