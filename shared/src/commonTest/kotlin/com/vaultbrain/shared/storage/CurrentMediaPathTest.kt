package com.vaultbrain.shared.storage

import kotlin.test.Test
import kotlin.test.assertEquals

class CurrentMediaPathTest {
    private val now = "/var/mobile/Containers/Data/Application/NEW/Documents/nemory_vault"

    @Test
    fun photoSavedBeforeAnAppUpdateIsFoundInTheNewFolder() {
        val before = "/var/mobile/Containers/Data/Application/OLD/Documents/nemory_vault/capture-1.jpg"
        assertEquals("$now/capture-1.jpg", currentMediaPath(before, now))
    }

    @Test
    fun currentPathIsUnchanged() {
        assertEquals("$now/capture-1.jpg", currentMediaPath("$now/capture-1.jpg", now))
    }

    @Test
    fun pathsOutsideTheVaultAreUnchanged() {
        assertEquals("/tmp/photo.jpg", currentMediaPath("/tmp/photo.jpg", now))
        assertEquals("/x/nemory_vault/", currentMediaPath("/x/nemory_vault/", now))
        assertEquals("", currentMediaPath("", now))
    }
}
