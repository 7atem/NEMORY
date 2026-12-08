package com.vaultbrain.sync.drive

import android.content.Context
import android.net.Uri
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.model.VaultItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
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
                PortableBackupItem(
                    title = item.title,
                    summary = item.summary,
                    userNotes = item.userNotes,
                    rawOcrText = item.rawOcrText,
                    parsedMetadataJson = json.encodeToString(item.parsedMetadata),
                    lensTags = item.lensTags.toList(),
                    primaryLensId = item.primaryLensId ?: item.lensTags.firstOrNull() ?: "GENERAL",
                    expiryDateMillis = item.expiryDate ?: 0L,
                    imageBase64 = null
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
}
