package com.vaultbrain.shared.data

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CapturedItemResultTest {

    @Test
    fun newCopyOfADuplicateIsUnused() {
        assertEquals("/vault/new.jpg", unusedCaptureImage("/vault/new.jpg", listOf("/vault/old.jpg", null)))
    }

    @Test
    fun imageOfAnExistingItemIsNeverUnused() {
        assertNull(unusedCaptureImage("/vault/old.jpg", listOf(null, "/vault/old.jpg")))
    }

    @Test
    fun blankPathIsNeverUnused() {
        assertNull(unusedCaptureImage("", emptyList()))
    }
}
