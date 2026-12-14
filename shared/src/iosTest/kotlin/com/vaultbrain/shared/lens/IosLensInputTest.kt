package com.vaultbrain.shared.lens

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class IosLensInputTest {

    @Test
    fun parsesTheDateFormatsIosCaptureSaves() {
        val iso = assertNotNull(IosLensInput.parseDate("2026-12-03"))
        assertEquals(iso, IosLensInput.parseDate("03/12/2026"))
        assertEquals(iso, IosLensInput.parseDate("3 Dec 2026"))
        assertEquals(iso, IosLensInput.parseDate("Dec 3, 2026"))
        assertNull(IosLensInput.parseDate("next Tuesday"))
    }

    @Test
    fun monthWindowContainsNowAndIsOrdered() {
        val now = 1_800_000_000_000L
        val window = IosLensInput.monthWindow(now)
        assertTrue(window.lastMonthStart < window.thisMonthStart)
        assertTrue(window.thisMonthStart <= now && now < window.nextMonthStart)
        assertTrue(window.isThisMonth(now))
    }
}
