package com.vaultbrain.core.common.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MetadataFieldsTest {

    @Test
    fun `internal bookkeeping keys never reach card or detail fields`() {
        val metadata = mapOf(
            "media_mime_type" to "image/jpeg",
            "enrichment_state" to "COMPLETE",
            "ai_confidence" to "0.82",
            "share_source_package" to "com.example",
            "merchant" to "Nile Market",
            "total" to "145.5"
        )

        val keys = MetadataFields.orderedFields(null, metadata).map { it.first }

        assertEquals(setOf("merchant", "total"), keys.toSet())
        assertEquals(keys.take(2), MetadataFields.topFields(null, metadata, limit = 2).map { it.first })
    }

    @Test
    fun `user-meaningful share and media fields stay visible`() {
        assertFalse(MetadataFields.isInternalKey("share_url"))
        assertFalse(MetadataFields.isInternalKey("media_status"))
        assertTrue(MetadataFields.isInternalKey("enrichment_last_attempt_at"))
    }

    @Test
    fun `blank values are skipped`() {
        assertTrue(MetadataFields.orderedFields(null, mapOf("merchant" to " ")).isEmpty())
    }
}
