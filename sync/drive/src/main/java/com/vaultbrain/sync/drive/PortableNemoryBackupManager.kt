package com.vaultbrain.sync.drive

import android.content.Context
import android.net.Uri
import android.util.Base64
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.model.VaultItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Cross-platform `.nemorybackup` (`NMRYBK01`) SAF exporter & importer for Android ↔ iOS migration.
 * Wire-compatible with iOS `VaultBackupManager.swift`.
 */
class PortableNemoryBackupManager(
    private val context: Context,
    private val vaultRepository: VaultRepository
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun isCrossPlatformArchive(uri: Uri): Boolean = withContext(Dispatchers.IO) {
        runCatching {
            val header = ByteArray(8)
            val read = context.contentResolver.openInputStream(uri)?.use { it.read(header) } ?: 0
            read == 8 && PortableNemoryBackupCodec.isPortableArchive(header)
        }.getOrDefault(false)
    }

    suspend fun exportToUri(uri: Uri, passphrase: CharArray): Result<Int> = withContext(Dispatchers.IO) {
        try {
            if (DecoySessionState.isDecoy.value) {
                return@withContext Result.failure(IllegalStateException("Backup export is unavailable in Decoy Mode."))
            }
            val activeItems = vaultRepository.getActive()
                .filter { !it.isArchived && !it.isStealth }
            val payloadItems = activeItems.map { item ->
                val imageB64 = readPlainImageBase64(item.capturedImageUri)
                PortableBackupItem(
                    title = item.title,
                    summary = item.summary,
                    userNotes = item.userNotes,
                    rawOcrText = item.rawOcrText,
                    parsedMetadataJson = json.encodeToString(item.parsedMetadata),
                    lensTags = item.lensTags.toList(),
                    primaryLensId = item.primaryLensId ?: item.lensTags.firstOrNull() ?: "GENERAL",
                    expiryDateMillis = item.expiryDate ?: 0L,
                    imageBase64 = imageB64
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
            Result.success(payloadItems.size)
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

    private fun readPlainImageBase64(uriOrPath: String?): String? {
        if (uriOrPath.isNullOrBlank()) return null
        return runCatching {
            val file = File(uriOrPath.removePrefix("file://"))
            if (!file.exists() || !file.isFile || file.length() > 12L * 1024L * 1024L) return null
            val bytes = file.readBytes()
            val isJpeg = bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte()
            val isPng = bytes.size >= 4 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte()
            if (!isJpeg && !isPng) return null
            Base64.encodeToString(bytes, Base64.NO_WRAP)
        }.getOrNull()
    }

    private fun writeRestoredImage(imageBase64: String?): String? {
        if (imageBase64.isNullOrBlank()) return null
        return runCatching {
            val bytes = Base64.decode(imageBase64, Base64.DEFAULT)
            if (bytes.isEmpty() || bytes.size > 16 * 1024 * 1024) return null
            val dir = File(context.noBackupFilesDir, "vault_media").apply { mkdirs() }
            val outFile = File(dir, "portable-restore-${UUID.randomUUID()}.jpg")
            outFile.writeBytes(bytes)
            outFile.absolutePath
        }.getOrNull()
    }
}
