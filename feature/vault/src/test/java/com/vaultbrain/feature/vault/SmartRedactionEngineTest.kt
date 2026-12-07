package com.vaultbrain.feature.vault

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class SmartRedactionEngineTest {

    @Test
    fun `redacts card numbers, SSNs, IBANs, and passport numbers`() {
        val raw = """
            Card: 4532-1234-5678-9012
            SSN: 123-45-6789
            IBAN: DE89370400440532013000
            Passport No: A12345678
        """.trimIndent()

        val result = SmartRedactionEngine.redact(raw)

        assertThat(result.redactedCount).isEqualTo(4)
        assertThat(result.sensitiveTypes).containsExactly(
            "Card Number",
            "National ID",
            "Bank IBAN",
            "Passport Number"
        )
        assertThat(result.sanitizedText).doesNotContain("4532-1234-5678-9012")
        assertThat(result.sanitizedText).doesNotContain("123-45-6789")
        assertThat(result.sanitizedText).doesNotContain("DE89370400440532013000")
        assertThat(result.sanitizedText).doesNotContain("A12345678")
    }

    @Test
    fun `leaves benign text untouched`() {
        val raw = "Grocery receipt: Milk 4.50, Bread 3.00, Total 7.50"
        val result = SmartRedactionEngine.redact(raw)

        assertThat(result.redactedCount).isEqualTo(0)
        assertThat(result.sensitiveTypes).isEmpty()
        assertThat(result.sanitizedText).isEqualTo(raw)
    }
}
