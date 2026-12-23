package com.vaultbrain.shared.intelligence

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** Realistic text as read from photos and screenshots, not tidy keyword lists. */
class CaptureClassifierTest {
    private fun check(expected: String, vararg samples: String) {
        val wrong = samples.mapNotNull { text ->
            val got = CaptureClassifier.classify(text)
            val actual = if (got.isDocument) "${got.lens}/${got.documentType}" else got.lens
            if (actual == expected) null else "$actual <- ${text.replace('\n', '|').take(70)}"
        }
        assertTrue(wrong.isEmpty(), "Expected $expected:\n" + wrong.joinToString("\n"))
    }

    @Test
    fun everydayPhotosAndScreenshotsStayGeneral() = check(
        "GENERAL",
        "",
        "Drive safe, see you at the table tonight. Bring the phone charger",
        "Summer dress sale\nUp to 50% off\nShop now",
        "Vodafone 5G\n10:42\nBattery 20%\nLow Power Mode",
        "HOW TO USE\nPress the button and hold for 3 seconds",
        "Payment gateway is down again, can you check?",
        "Nice coffee this morning ☕ 142 likes\nView all 12 comments",
        "Ahmed\nonline\nDid you book the doctor?\nYes tomorrow at 5\nok great",
        "Mom\nPlease send me your passport\nok give me a minute",
        "صباح الخير\nعامل ايه؟\nهنتقابل الساعة ٨ على القهوة",
        "انا في الطريق\nالرحلة كانت طويلة جدا\nالحمد لله",
        "Settings\nWi-Fi\nBluetooth\nBattery\nCamera\nPrivacy & Security",
        "Follow ups for today\nPop ups design\nTool table update",
        "EXIT\nPULL\nNO SMOKING",
        "iPhone 16 Pro\nFrom $999\nBuy",
        "Nutrition Facts\nSodium 140 mg\nProtein 20 g\nCalories 210",
        "Season's greetings to you and your family",
        "Your code is 123456. Do not share it with anyone.",
        "عرض خاص خصم ٥٠٪ على كل المنتجات\nاطلب الآن",
        "Google Maps\nCairo Gate Mall\n12 min\nStart",
    )

    @Test
    fun receiptsAndInvoices() {
        check(
            "MONEY/Receipt",
            "CARREFOUR\nMilk 1L 32.50\nBread 18.00\nSubtotal\nTotal\n50.50\nCash\nChange",
            "Starbucks Coffee\n1 Latte 85.00\nVAT 14%\nTOTAL EGP 96.90\nVISA **** 4102",
            "هايبر وان\nالكمية السعر\nالاجمالي ٢٥٠٫٠٠ جنيه\nنقدا\nالباقي",
        )
        check(
            "MONEY/Invoice",
            "TAX INVOICE\nInvoice No 4471\nBill to: Morgan Lee\nSubtotal 1,000.00\nVAT 150.00\nTotal SAR 1,150.00",
            "فاتورة ضريبية\nرقم الفاتورة ٥٥٢\nالمجموع ٣٠٠ ريال\nضريبة القيمة المضافة",
        )
    }

    @Test
    fun paymentsBillsAndOrders() {
        check(
            "MONEY/Bank Transfer",
            "InstaPay\nTransaction Successful\nEGP 1,500\nTo Ahmed Ali\nReference 88213377",
            "عملية ناجحة\nتم تحويل ١٥٠٠ جنيه\nالمستلم أحمد علي\nرقم العملية ٨٨٢١",
        )
        check(
            "MONEY/Utility Bill",
            "North Cairo Electricity\nElectricity bill\nMeter reading 5521 kWh\nAmount due EGP 640",
            "شركة الكهرباء\nالمبلغ المستحق ٢٥٠ جنيه\nتاريخ الاستحقاق ٢٠٢٦/١٢/٣٠",
        )
        check(
            "MONEY/Order Confirmation",
            "amazon.eg\nOrder placed\nArriving tomorrow\nOrder total EGP 420.00",
            "Aramex\nYour shipment is out for delivery\nTracking number 44120099",
            "نون\nتم تأكيد الطلب\nرقم الطلب ٩٩١٢\nالتوصيل غدا",
        )
        check("MONEY/Subscription", "Netflix\nYour subscription\nMonthly plan EGP 200\nRenews on 5 Jan")
    }

    @Test
    fun travelDocuments() {
        check(
            "TRAVEL/Boarding Pass",
            "BOARDING PASS\nLEE/MORGAN\nCAI → DXB\nEK 924\nGate B7 Seat 14A",
            "بطاقة صعود\nمصر للطيران\nMS 777\nبوابة ٥ مقعد ١٢",
        )
        check(
            "TRAVEL/Flight Ticket",
            "Emirates\nE-ticket receipt\nPassenger LEE MORGAN\nFlight EK 203 DXB-JFK\nTotal AED 2,840.00",
            "Flight invoice\nPassenger: Morgan Lee\nMS 985 CAI to JFK\nInvoice total USD 900.00",
            "تذكرة طيران\nالمسافر محمد\nرقم الرحلة MS 910\nمطار القاهرة",
        )
        check(
            "TRAVEL/Hotel Booking",
            "Booking.com\nHilton Hotel\nCheck-in 5 Jan\nCheck-out 8 Jan\n3 nights, 1 room",
            "فندق شيراتون\nتأكيد الحجز\nتسجيل الوصول ٥ يناير\n٣ ليالي\nغرفة مزدوجة",
        )
        check("TRAVEL/Visa", "UNITED ARAB EMIRATES\nEntry visa\nPassport No A1234567\nNationality Egypt\nValid until 01/03/2027")
    }

    @Test
    fun officialDocuments() {
        check(
            "BUREAUCRACY/Passport",
            "PASSPORT\nArab Republic of Egypt\nNationality EGYPTIAN\nDate of birth 01/01/1990\nP<EGYLEE<<MORGAN",
            "جواز سفر\nالجنسية مصري\nتاريخ الميلاد\nتاريخ الانتهاء",
        )
        check(
            "BUREAUCRACY/ID Card",
            "جمهورية مصر العربية\nبطاقة تحقيق الشخصية\nوزارة الداخلية",
            "Kingdom of Saudi Arabia\nResident Identity\nIqama\nDate of birth",
        )
        check("BUREAUCRACY/Driver's License", "DRIVER LICENSE\nCLASS C\nDOB 01/01/1990\nEXP 01/01/2030", "رخصة قيادة\nالجنسية مصري\nتاريخ الانتهاء")
        check("BUREAUCRACY/Insurance Policy", "AXA\nInsurance policy\nPolicy number 9981\nCoverage: vehicle\nPremium EGP 4,000")
        check("BUREAUCRACY/Contract", "عقد إيجار\nالطرف الأول المؤجر\nالطرف الثاني المستأجر", "LEASE AGREEMENT\nbetween the landlord and the tenant")
    }

    @Test
    fun healthDocuments() {
        check(
            "HEALTH/Prescription",
            "Dr. Marcus Vance, MD\nPrescription\nAmoxicillin 500 mg\n1 capsule 3 times daily\nRefills 2",
            "عيادة د. سامي\nروشتة\nأوجمنتين ١ قرص مرتين بعد الأكل",
        )
        check("HEALTH/Lab Result", "Al Borg Laboratory\nHemoglobin 13.5 g/dL\nGlucose 92 mg/dL\nReference range")
        check("HEALTH/Medicine", "Panadol Extra\n500 mg\n24 tablets", "بانادول\n٥٠٠ مجم\n٢٤ أقراص مغلفة")
        check("HEALTH/Medical Record", "City Hospital\nMedical report\nPatient: Morgan Lee\nDiagnosis: sprain")
    }

    @Test
    fun whatThePhotoShowsIsASecondSignButNeverEnoughAlone() {
        val box = "Algidol 500 mg"
        assertEquals("GENERAL", CaptureClassifier.classify(box).lens)
        assertEquals("Medicine", CaptureClassifier.classify(box, listOf("medicine")).documentType)
        assertEquals("GENERAL", CaptureClassifier.classify("", listOf("medicine", "receipt", "passport")).lens)
        assertEquals("GENERAL", CaptureClassifier.classify("Happy birthday", listOf("receipt")).lens)
    }

    /** Text as Vision really read it from photographs, mistakes included. */
    @Test
    fun sortsTextAsItIsReadFromRealPhotos() {
        fun type(text: String, vararg labels: String) = CaptureClassifier.classify(text, labels.toList()).documentType
        assertEquals("Medicine", type("Algidol\nParacétamol 500 mg\n500 mg\n16 vomptima\nVole oral\n( PHARMACARE"))
        assertEquals("Medicine", type("Amlovar\n5mg/ 160mg\n30\nFl-iched tablres\nVais arale | Oral route"))
        assertEquals("Medicine", type("Bisocor's\n5 mg\nBisoprolol fumarate"))
        assertEquals("Document", type("take 500 mg twice today and call me"))
        assertEquals("Document", type("Nutrition facts\nCalories 120\nSodium\n500 mg"))
        assertEquals("Receipt", type("Tbl 10/1\nChk 2050\n1 Pork Burger\n28.00\n1 Braised Beef\n36.00\n134.00\nSUBTOTAL\n10% Serv Chg\n7% GST", "receipt"))
        assertEquals("Receipt", type("ChickenTikka\n80.00-\nYellow Dal\n60.00-\nTL\n297 .\nCASH\n297.00", "receipt"))
        assertEquals("Invoice", type("مؤسسة\nفاتورة\nرقم الفاتورة\nالأيبان: SA79659043661175961649\n٨٣٩,٥٧ ر.س\nالإجمالي"))
        assertEquals("Document", type("CIGARETTE LENGTH\n85.0\nTOTAL R.T.D.\n24.80\nAPPROVED"))
    }

    @Test
    fun watchlistNeedsMoreThanAPassingMention() {
        check("MEDIA/Recipe", "Chocolate cake recipe\nIngredients\n2 cups flour\n1 tsp salt\nPreheat the oven")
        check("MEDIA/Film or Series", "IMDb 8.4\nInception\nDirector Christopher Nolan\nWatch trailer")
        check("GENERAL", "What a movie night, great cast of friends", "Nice book!")
    }

    @Test
    fun confidenceGrowsWithEvidenceAndIsNeverCertain() {
        val weak = CaptureClassifier.classify("Receipt\nPaid")
        val strong = CaptureClassifier.classify("Receipt\nSubtotal 10.00\nVAT 1.40\nTotal EGP 11.40\nCash\nChange\nCashier")
        assertEquals("Receipt", weak.documentType)
        assertTrue(weak.confidence < strong.confidence && strong.confidence <= 0.95f)
    }
}
