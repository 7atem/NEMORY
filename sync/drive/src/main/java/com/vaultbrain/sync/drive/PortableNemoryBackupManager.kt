package com.vaultbrain.sync.drive

import android.content.Context
import android.net.Uri
import com.vaultbrain.core.common.media.VaultMediaStore
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.model.VaultItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.IOException
import java.util.Base64
import java.util.UUID

/** [filesLeftOut] counts photos and PDFs that are in the vault but not in the exported file. */
data class PortableExportResult(val items: Int, val filesLeftOut: Int)

/**
 * Cross-platform `.nemorybackup` (`NMRYBK01`) SAF exporter & importer for Android ↔ iOS migration.
 * Wire-compatible with iOS `VaultBackupManager.swift`.
 */
class PortableNemoryBackupManager(
    private val context: Context,
    private val vaultRepository: VaultRepository,
    private val mediaStore: VaultMediaStore,
    private val photoBudgetBytes: Long = Runtime.getRuntime().maxMemory() / PHOTO_MEMORY_SHARE
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun isCrossPlatformArchive(uri: Uri): Boolean = withContext(Dispatchers.IO) {
        runCatching {
            val header = ByteArray(8)
            val read = context.contentResolver.openInputStream(uri)?.use { it.read(header) } ?: 0
            read == 8 && PortableNemoryBackupCodec.isPortableArchive(header)
        }.getOrDefault(false)
    }

    suspend fun exportToUri(uri: Uri, passphrase: CharArray): Result<PortableExportResult> = withContext(Dispatchers.IO) {
        try {
            if (DecoySessionState.isDecoy.value) {
                return@withContext Result.failure(IllegalStateException("Backup export is unavailable in Decoy Mode."))
            }
            val activeItems = vaultRepository.getActive()
                .filter { !it.isArchived && !it.isStealth }
            var photoBytes = 0L
            var filesLeftOut = 0
            val payloadItems = activeItems.map { item ->
                val image = item.capturedImageUri?.takeIf(String::isNotBlank)?.let { uri ->
                    // The format is one in-memory document, so photos stop at a memory budget
                    // and what did not fit is reported instead of crashing the export.
                    readImage(uri)?.takeIf { photoBytes + it.size <= photoBudgetBytes }
                        .also { if (it == null) filesLeftOut++ else photoBytes += it.size }
                }
                PortableBackupItem(
                    title = item.title,
                    summary = item.summary,
                    userNotes = item.userNotes,
                    rawOcrText = item.rawOcrText,
                    parsedMetadataJson = json.encodeToString(item.parsedMetadata),
                    lensTags = item.lensTags.toList(),
                    primaryLensId = item.primaryLensId ?: item.lensTags.firstOrNull() ?: "GENERAL",
                    expiryDateMillis = item.expiryDate ?: 0L,
                    imageBase64 = image?.let(Base64.getEncoder()::encodeToString)
                )
            }
            val archive = PortableBackupArchive(
                version = 1,
                exportedAtEpochMs = System.currentTimeMillis(),
                items = payloadItems
            )
            val encrypted = PortableNemoryBackupCodec.encrypt(archive, passphrase)
            context.contentResolver.openOutputStream(uri)?.use { out ->
                out.write(encrypted)
                out.flush()
            } ?: throw IOException("Unable to open backup destination.")
            Result.success(PortableExportResult(payloadItems.size, filesLeftOut))
        } catch (e: Exception) {
            Result.failure(e)
        } finally {
            passphrase.fill('\u0000')
        }
    }

    suspend fun importFromUri(uri: Uri, passphrase: CharArray): Result<Int> = withContext(Dispatchers.IO) {
        try {
            if (DecoySessionState.isDecoy.value) {
                return@withContext Result.failure(IllegalStateException("Backup restore is unavailable in Decoy Mode."))
            }
            val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw IOException("Unable to open backup file.")
            val archive = PortableNemoryBackupCodec.decrypt(bytes, passphrase)
            var imported = 0
            val now = System.currentTimeMillis()
            for (item in archive.items) {
                if (DecoySessionState.isDecoy.value) break
                val metadata = runCatching {
                    json.decodeFromString<Map<String, String>>(item.parsedMetadataJson)
                }.getOrDefault(emptyMap())
                val tags = item.lensTags.ifEmpty { listOf(item.primaryLensId) }
                val restoredImagePath = writeRestoredImage(item.imageBase64)
                val vaultItem = VaultItem(
                    id = UUID.randomUUID().toString(),
                    title = item.title,
                    summary = item.summary,
                    userNotes = item.userNotes,
                    rawOcrText = item.rawOcrText,
                    parsedMetadata = metadata,
                    lensTags = tags.toSet(),
                    primaryLensId = item.primaryLensId,
                    expiryDate = item.expiryDateMillis.takeIf { it > 0L },
                    capturedImageUri = restoredImagePath,
                    sourceType = SourceType.MANUAL,
                    createdAt = now,
                    updatedAt = now
                )
                vaultRepository.save(vaultItem)
                imported++
            }
            Result.success(imported)
        } catch (e: Exception) {
            Result.failure(e)
        } finally {
            passphrase.fill('\u0000')
        }
    }

    private suspend fun readImage(uri: String): ByteArray? =
        mediaStore.read(uri)?.takeIf { it.size <= MAX_PHOTO_BYTES && imageExtension(it) != null }

    private suspend fun writeRestoredImage(imageBase64: String?): String? {
        if (imageBase64.isNullOrBlank()) return null
        return try {
            val bytes = Base64.getMimeDecoder().decode(imageBase64)
            if (bytes.isEmpty() || bytes.size > MAX_PHOTO_BYTES) null
            else mediaStore.store(bytes, imageExtension(bytes) ?: "jpg")
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    internal companion object {
        private const val MAX_PHOTO_BYTES = 16 * 1024 * 1024

        /** Base64, JSON and encryption each hold a copy of the photos while exporting. */
        private const val PHOTO_MEMORY_SHARE = 8

        /** File extension for the photo formats both apps can open; null for anything else, e.g. PDF. */
        fun imageExtension(bytes: ByteArray): String? {
            fun ascii(from: Int, to: Int) =
                if (bytes.size >= to) String(bytes, from, to - from, Charsets.ISO_8859_1) else ""
            return when {
                bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() -> "jpg"
                ascii(1, 4) == "PNG" -> "png"
                ascii(0, 4) == "RIFF" && ascii(8, 12) == "WEBP" -> "webp"
                ascii(4, 8) == "ftyp" && ascii(8, 12) in setOf("heic", "heix", "mif1") -> "heic"
                else -> null
            }
        }
    }
}
