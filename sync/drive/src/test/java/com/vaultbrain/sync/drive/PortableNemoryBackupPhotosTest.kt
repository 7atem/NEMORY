package com.vaultbrain.sync.drive

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import com.vaultbrain.core.common.media.VaultMediaStore
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import io.mockk.slot
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PortableNemoryBackupPhotosTest {
    private val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 3)
    private val pdf = "%PDF-1.7 test".toByteArray()
    private val uri = mockk<Uri>()
    private val resolver = mockk<ContentResolver>()
    private val context = mockk<Context> { every { contentResolver } returns resolver }
    private val repository = mockk<VaultRepository>(relaxed = true)
    private val stored = mutableMapOf<String, ByteArray>()
    private val media = object : VaultMediaStore {
        override suspend fun read(uri: String) = stored[uri]
        override suspend fun store(bytes: ByteArray, extension: String) =
            "file:///vault/restored-${stored.size}.$extension".also { stored[it] = bytes }
    }

    @After
    fun tearDown() = DecoySessionState.setDecoyMode(false)

    @Test
    fun `photos survive an export and restore`() = runBlocking {
        stored["file:///vault/a.jpg"] = jpeg
        val (result, file) = export(listOf(item("a", "file:///vault/a.jpg"), item("note", null)))
        assertEquals(PortableExportResult(items = 2, filesLeftOut = 0), result)

        every { resolver.openInputStream(uri) } returns ByteArrayInputStream(file)
        val saved = mutableListOf<VaultItem>()
        val captured = slot<VaultItem>()
        coEvery { repository.save(capture(captured)) } answers { saved += captured.captured }
        assertEquals(2, manager().importFromUri(uri, "long passphrase".toCharArray()).getOrThrow())

        assertArrayEquals(jpeg, stored[saved.first { it.title == "a" }.capturedImageUri])
        assertNull(saved.first { it.title == "note" }.capturedImageUri)
        coVerify(exactly = 2) { repository.save(any()) }
    }

    @Test
    fun `files that cannot be included are counted`() = runBlocking {
        stored["file:///vault/a.jpg"] = jpeg
        stored["file:///vault/b.jpg"] = jpeg
        stored["file:///vault/c.pdf"] = pdf
        val items = listOf(
            item("a", "file:///vault/a.jpg"),
            item("over budget", "file:///vault/b.jpg"),
            item("pdf", "file:///vault/c.pdf"),
            item("missing", "file:///vault/gone.jpg")
        )
        val (result, _) = export(items, budget = jpeg.size.toLong())
        assertEquals(PortableExportResult(items = 4, filesLeftOut = 3), result)
    }

    @Test
    fun `photo formats are recognised by content`() {
        val extension = PortableNemoryBackupManager.Companion::imageExtension
        assertEquals("jpg", extension(jpeg))
        assertEquals("png", extension(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)))
        assertEquals("webp", extension("RIFF0000WEBP".toByteArray()))
        assertEquals("heic", extension("0000ftypheic".toByteArray()))
        assertNull(extension(pdf))
        assertNull(extension(ByteArray(0)))
    }

    private fun manager(budget: Long = 1_000_000) =
        PortableNemoryBackupManager(context, repository, media, budget)

    private suspend fun export(items: List<VaultItem>, budget: Long = 1_000_000): Pair<PortableExportResult, ByteArray> {
        val out = ByteArrayOutputStream()
        every { resolver.openOutputStream(uri) } returns out
        coEvery { repository.getActive() } returns items
        val result = manager(budget).exportToUri(uri, "long passphrase".toCharArray()).getOrThrow()
        return result to out.toByteArray()
    }

    private fun item(title: String, photo: String?) = VaultItem(id = title, title = title, capturedImageUri = photo)
}
