package com.vaultbrain.sync.drive

import com.vaultbrain.core.common.security.DecoySessionState
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test

class PortableNemoryBackupCodecTest {

    @Before
    fun setUp() {
        DecoySessionState.setDecoyMode(false)
    }

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `round-trips portable archive matching iOS NMRYBK01 wire format`() {
        val archive = PortableBackupArchive(
            version = 1,
            exportedAtEpochMs = 1_700_000_000_000L,
            items = listOf(
                PortableBackupItem(
                    title = "Passport Renewal",
                    summary = "Expires June 2027",
                    userNotes = "Renew 6 months before travel",
                    rawOcrText = "PASSPORT NO 12345678",
                    parsedMetadataJson = """{"country":"EG","number":"12345678"}""",
                    lensTags = listOf("BUREAUCRACY", "TRAVEL"),
                    primaryLensId = "BUREAUCRACY",
                    expiryDateMillis = 1_812_000_000_000L,
                    imageBase64 = "aGVsbG8="
                )
            )
        )

        val passphrase = "correct-horse-battery-staple".toCharArray()
        val encrypted = PortableNemoryBackupCodec.encrypt(archive, passphrase)

        // Verify 8-byte NMRYBK01 magic header for cross-platform compatibility with iOS VaultBackupManager.
        assertArrayEquals("NMRYBK01".toByteArray(Charsets.UTF_8), encrypted.copyOfRange(0, 8))

        val decrypted = PortableNemoryBackupCodec.decrypt(encrypted, passphrase)
        assertEquals(archive, decrypted)
    }

    @Test
    fun `rejects wrong passphrase and tampered ciphertext`() {
        val archive = PortableBackupArchive(
            version = 1,
            exportedAtEpochMs = 1_700_000_000_000L,
            items = listOf(PortableBackupItem(title = "Tax Return"))
        )
        val encrypted = PortableNemoryBackupCodec.encrypt(archive, "strong-passphrase-1".toCharArray())

        assertThrows(IllegalArgumentException::class.java) {
            PortableNemoryBackupCodec.decrypt(encrypted, "wrong-passphrase-1".toCharArray())
        }

        val tampered = encrypted.copyOf()
        tampered[tampered.lastIndex] = (tampered[tampered.lastIndex].toInt() xor 0xFF).toByte()
        assertThrows(IllegalArgumentException::class.java) {
            PortableNemoryBackupCodec.decrypt(tampered, "strong-passphrase-1".toCharArray())
        }
    }

    @Test
    fun `enforces decoy mode and minimum passphrase length`() {
        val archive = PortableBackupArchive(version = 1, exportedAtEpochMs = 1_700_000_000_000L, items = emptyList())

        assertThrows(IllegalArgumentException::class.java) {
            PortableNemoryBackupCodec.encrypt(archive, "short".toCharArray())
        }

        DecoySessionState.setDecoyMode(true)
        assertThrows(IllegalStateException::class.java) {
            PortableNemoryBackupCodec.encrypt(archive, "valid-passphrase-123".toCharArray())
        }
    }
}
