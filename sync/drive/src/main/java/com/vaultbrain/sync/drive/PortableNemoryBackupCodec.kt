package com.vaultbrain.sync.drive

import com.vaultbrain.core.common.security.DecoySessionState
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.security.GeneralSecurityException
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Cross-platform portable `.nemorybackup` archive item matching iOS `VaultBackupManager.swift`
 * byte-for-byte so users can migrate encrypted vaults offline between Android and iOS.
 */
@Serializable
data class PortableBackupItem(
    val title: String,
    val summary: String? = null,
    val userNotes: String? = null,
    val rawOcrText: String? = null,
    val parsedMetadataJson: String = "{}",
    val lensTags: List<String> = emptyList(),
    val primaryLensId: String = "GENERAL",
    val expiryDateMillis: Long = 0L,
    val imageBase64: String? = null
)

@Serializable
data class PortableBackupArchive(
    val version: Int = 1,
    val exportedAtEpochMs: Long,
    val items: List<PortableBackupItem>
)

/**
 * Passphrase-protected AES-256-GCM + PBKDF2-HMAC-SHA256 (210k iterations) codec for
 * `.nemorybackup` portable archives (`"NMRYBK01" || 16B salt || 12B IV || ciphertext || 16B tag`).
 *
 * Wire-compatible with iOS `VaultBackupManager.swift` (`CryptoKit` AES.GCM.SealedBox.combined).
 */
object PortableNemoryBackupCodec {
    private val MAGIC = "NMRYBK01".toByteArray(Charsets.UTF_8) // 8 bytes
    private const val SALT_LENGTH = 16
    private const val NONCE_LENGTH = 12
    private const val TAG_LENGTH_BITS = 128
    private const val TAG_LENGTH_BYTES = 16
    private const val PBKDF2_ITERATIONS = 210_000
    private const val KEY_LENGTH_BITS = 256
    private const val MIN_PASSPHRASE_LENGTH = 8

    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    fun isPortableArchive(headerBytes: ByteArray): Boolean =
        headerBytes.size >= MAGIC.size && headerBytes.copyOfRange(0, MAGIC.size).contentEquals(MAGIC)

    fun encrypt(archive: PortableBackupArchive, passphrase: CharArray): ByteArray {
        check(!DecoySessionState.isDecoy.value) { "Backup export is unavailable in Decoy Mode." }
        require(passphrase.size >= MIN_PASSPHRASE_LENGTH) {
            "Passphrase must be at least $MIN_PASSPHRASE_LENGTH characters."
        }
        val plaintext = json.encodeToString(archive).toByteArray(Charsets.UTF_8)
        val rng = SecureRandom()
        val salt = ByteArray(SALT_LENGTH).also { rng.nextBytes(it) }
        val nonce = ByteArray(NONCE_LENGTH).also { rng.nextBytes(it) }

        val key = deriveKey(passphrase, salt)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(TAG_LENGTH_BITS, nonce))
        val ciphertextWithTag = cipher.doFinal(plaintext)

        val out = ByteArrayOutputStream(MAGIC.size + SALT_LENGTH + NONCE_LENGTH + ciphertextWithTag.size)
        out.write(MAGIC)
        out.write(salt)
        out.write(nonce)
        out.write(ciphertextWithTag)
        return out.toByteArray()
    }

    fun decrypt(archiveBytes: ByteArray, passphrase: CharArray): PortableBackupArchive {
        check(!DecoySessionState.isDecoy.value) { "Backup restore is unavailable in Decoy Mode." }
        require(passphrase.isNotEmpty()) { "Passphrase is required." }

        val headerSize = MAGIC.size + SALT_LENGTH
        val minSize = headerSize + NONCE_LENGTH + TAG_LENGTH_BYTES + 1
        require(archiveBytes.size >= minSize) { "Invalid or corrupted Nemory backup file." }

        val fileMagic = archiveBytes.copyOfRange(0, MAGIC.size)
        require(fileMagic.contentEquals(MAGIC)) { "Invalid or corrupted Nemory backup file." }

        val salt = archiveBytes.copyOfRange(MAGIC.size, headerSize)
        val nonce = archiveBytes.copyOfRange(headerSize, headerSize + NONCE_LENGTH)
        val ciphertextWithTag = archiveBytes.copyOfRange(headerSize + NONCE_LENGTH, archiveBytes.size)

        val key = deriveKey(passphrase, salt)
        val plaintext = try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_LENGTH_BITS, nonce))
            cipher.doFinal(ciphertextWithTag)
        } catch (e: GeneralSecurityException) {
            throw IllegalArgumentException("Incorrect passphrase or corrupted backup.", e)
        }

        return json.decodeFromString(PortableBackupArchive.serializer(), String(plaintext, Charsets.UTF_8))
    }

    private fun deriveKey(passphrase: CharArray, salt: ByteArray): SecretKeySpec {
        val spec = PBEKeySpec(passphrase, salt, PBKDF2_ITERATIONS, KEY_LENGTH_BITS)
        return try {
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            SecretKeySpec(factory.generateSecret(spec).encoded, "AES")
        } finally {
            spec.clearPassword()
        }
    }
}
