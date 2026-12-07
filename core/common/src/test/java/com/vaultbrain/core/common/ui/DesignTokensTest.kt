package com.vaultbrain.core.common.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import androidx.compose.ui.unit.dp

class DesignTokensTest {

    @Test
    fun `animations removed by the user means reduced motion`() {
        assertTrue(isReducedMotion(0f))
    }

    @Test
    fun `normal and slowed animation scales keep motion`() {
        assertFalse(isReducedMotion(1f))
        assertFalse(isReducedMotion(0.5f))
        assertFalse(isReducedMotion(10f))
    }

    @Test
    fun `touch target token meets the 48dp accessibility minimum`() {
        assertEquals(48.dp, VaultSpacing.minTouchTarget)
    }

    @Test
    fun `spacing scale is strictly increasing`() {
        val scale = listOf(
            VaultSpacing.xxs, VaultSpacing.xs, VaultSpacing.sm, VaultSpacing.md,
            VaultSpacing.lg, VaultSpacing.xl, VaultSpacing.xxl
        )
        assertEquals(scale.sorted(), scale)
        assertEquals(scale.size, scale.toSet().size)
    }

    @Test
    fun `two-line top bar keeps the default height at normal font size`() {
        // titleLarge 28sp + bodySmall 16sp at font scale 1.0
        assertEquals(DefaultTopBarHeight, twoLineTopBarHeight(28.dp, 16.dp))
    }

    @Test
    fun `two-line top bar grows with large fonts so the subtitle is not clipped`() {
        // Same styles at font scale 2.0: 56dp + 32dp of text plus padding
        assertEquals(104.dp, twoLineTopBarHeight(56.dp, 32.dp))
    }

    @Test
    fun `arabic-script locales get extra top bar room at large fonts`() {
        assertEquals(1f, topBarScriptScale("en"))
        assertEquals(1.3f, topBarScriptScale("ar"))
        // (56 + 32) * 1.3 + 16 padding
        assertEquals(130.4f, twoLineTopBarHeight(56.dp, 32.dp, topBarScriptScale("ar")).value, 0.01f)
        // Never shorter than the default bar.
        assertTrue(twoLineTopBarHeight(28.dp, 16.dp, topBarScriptScale("ar")) >= DefaultTopBarHeight)
    }

    @Test
    fun `responsive width tokens are positive and ordered`() {
        assertTrue(VaultSpacing.maxFocusedWidth > 0.dp)
        assertTrue(VaultSpacing.maxReadableWidth > VaultSpacing.maxFocusedWidth)
    }
}
