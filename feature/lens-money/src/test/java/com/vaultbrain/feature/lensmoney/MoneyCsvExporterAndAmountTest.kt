package com.vaultbrain.feature.lensmoney

import com.vaultbrain.shared.model.VaultItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class MoneyCsvExporterAndAmountTest {

    @Test
    fun `parseAmount respects key precedence, strips symbols, and rejects malformed values`() {
        assertEquals(1250.5, mapOf("total" to "$1,250.50", "amount" to "99.00").parseAmount()!!, 1e-6)
        assertEquals(42.0, mapOf("amount" to "EGP 42").parseAmount()!!, 1e-6)
        assertEquals(19.99, mapOf("price" to "19.99").parseAmount()!!, 1e-6)
        assertNull(mapOf("total" to "not-a-number").parseAmount())
        assertNull(emptyMap<String, String>().parseAmount())
    }

    @Test
    fun `generateCsv escapes commas and quotes in title, amount, currency, and notes`() {
        val tempCache = Files.createTempDirectory("money_csv_test").toFile()
        try {
            val context = object : android.content.ContextWrapper(null) {
                override fun getCacheDir(): File = tempCache
            }
            val items = listOf(
                VaultItem(
                    id = "m1",
                    title = "Store, \"Main\" Branch",
                    summary = "Line 1, Line 2",
                    parsedMetadata = mapOf("total" to "1,250.50", "currency" to "USD,US"),
                    lensTags = setOf("money")
                )
            )

            val csv = MoneyCsvExporter.generateCsv(context, items)
            val lines = csv.readLines()

            assertEquals("Date,Title,Amount,Currency,Lens,Tags,Notes", lines[0])
            assertTrue(lines[1].contains("\"Store, \"\"Main\"\" Branch\""))
            assertTrue(lines[1].contains("\"1,250.50\""))
            assertTrue(lines[1].contains("\"USD,US\""))
            assertTrue(lines[1].contains("\"Line 1, Line 2\""))
        } finally {
            tempCache.deleteRecursively()
        }
    }
}
