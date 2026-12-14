package com.vaultbrain.feature.lensmoney

import com.google.common.truth.Truth.assertThat
import org.junit.Test

/** The spending rules themselves are tested in shared/commonTest (VaultMoneyInsightsTest). */
class FormatMoneyTest {

    @Test
    fun `formats with the saved currency or as a plain number`() {
        assertThat(formatMoney(1234.5, "USD", java.util.Locale.US)).isEqualTo("$1,234.50")
        assertThat(formatMoney(1234.5, null, java.util.Locale.US)).isEqualTo("1,234.50")
    }
}
