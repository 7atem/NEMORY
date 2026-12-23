package com.vaultbrain.shared.intelligence

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class PhotoSubjectTest {
    @Test
    fun namesTheSubjectBeforeItsSurroundings() {
        assertEquals("Dog", PhotoSubject.name(listOf("outdoor", "sky", "animal", "dog"), false))
        assertEquals("Food", PhotoSubject.name(listOf("tableware", "food"), false))
        assertEquals("Sunset", PhotoSubject.name(listOf("outdoor", "sky", "sunset_sunrise", "ocean"), false))
        assertEquals("Landscape", PhotoSubject.name(listOf("outdoor", "sky", "blue_sky"), false))
    }

    @Test
    fun darkChatScreenshotIsNotANightSky() {
        // Measured: Vision was sure about these two for a dark chat.
        assertNull(PhotoSubject.name(listOf("outdoor", "sky"), true))
        assertEquals("Document", PhotoSubject.name(listOf("document", "sky"), true))
    }

    @Test
    fun unknownStaysUnnamed() = assertNull(PhotoSubject.name(listOf("structure", "cord"), false))
}
