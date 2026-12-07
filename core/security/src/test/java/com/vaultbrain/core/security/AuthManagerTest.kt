package com.vaultbrain.core.security

import android.content.Context
import android.content.SharedPreferences
import com.google.common.truth.Truth.assertThat
import io.mockk.every
import io.mockk.mockk
import org.junit.Before
import org.junit.Test

class AuthManagerTest {

    private val prefs = mockk<SharedPreferences>(relaxed = true)
    private val editor = mockk<SharedPreferences.Editor>(relaxed = true)
    private val context = mockk<Context>(relaxed = true)
    private val storage = mutableMapOf<String, Any?>()

    private lateinit var authManager: AuthManager

    @Before
    fun setup() {
        every { context.getSharedPreferences(any(), any()) } returns prefs
        every { prefs.edit() } returns editor
        every { editor.putString(any(), any()) } answers {
            storage[firstArg()] = secondArg<String>()
            editor
        }
        every { editor.putBoolean(any(), any()) } answers {
            storage[firstArg()] = secondArg<Boolean>()
            editor
        }
        every { editor.putInt(any(), any()) } answers {
            storage[firstArg()] = secondArg<Int>()
            editor
        }
        every { editor.putLong(any(), any()) } answers {
            storage[firstArg()] = secondArg<Long>()
            editor
        }
        every { editor.remove(any()) } answers {
            storage.remove(firstArg())
            editor
        }
        every { editor.apply() } returns Unit
        every { prefs.getString(any(), any()) } answers {
            (storage[firstArg()] as? String) ?: secondArg()
        }
        every { prefs.getBoolean(any(), any()) } answers {
            (storage[firstArg()] as? Boolean) ?: secondArg()
        }
        every { prefs.getInt(any(), any()) } answers {
            (storage[firstArg()] as? Int) ?: secondArg()
        }
        every { prefs.getLong(any(), any()) } answers {
            (storage[firstArg()] as? Long) ?: secondArg()
        }
        every { prefs.contains(any()) } answers {
            storage.containsKey(firstArg())
        }

        authManager = AuthManager(context)
    }

    @Test
    fun `sets and verifies master PIN correctly`() {
        authManager.setPin("1234")

        assertThat(authManager.isPinSet).isTrue()
        assertThat(authManager.verifyPin("1234")).isTrue()
        assertThat(authManager.verifyPin("0000")).isFalse()
        assertThat(com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value).isFalse()
    }

    @Test
    fun `sets and verifies decoy PIN activating decoy session`() {
        authManager.setPin("1234")
        authManager.setDecoyPin("9999")

        assertThat(authManager.isDecoyPinSet).isTrue()
        assertThat(authManager.verifyDecoyPin("9999")).isTrue()
        assertThat(com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value).isTrue()

        // Unlocking with master PIN switches decoy session off
        assertThat(authManager.verifyPin("1234")).isTrue()
        assertThat(com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value).isFalse()
    }

    @Test
    fun `persists lockout after five failed attempts and unlocks after cooldown`() {
        authManager.setPin("1234")
        val now = 1_000_000L

        repeat(4) { attempt ->
            assertThat(authManager.verifyForUnlock("0000", now))
                .isEqualTo(PinVerificationResult.Invalid(4 - attempt))
        }
        assertThat(authManager.verifyForUnlock("0000", now))
            .isEqualTo(PinVerificationResult.Locked(30_000L))
        assertThat(authManager.verifyForUnlock("1234", now + 1_000L))
            .isEqualTo(PinVerificationResult.Locked(29_000L))
        assertThat(authManager.verifyForUnlock("1234", now + 30_000L))
            .isEqualTo(PinVerificationResult.Success(isDecoyMode = false))
    }

    @Test
    fun `verifies legacy v1 sha256 master PIN and migrates to pbkdf2`() {
        val salt = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16)
        val digest = java.security.MessageDigest.getInstance("SHA-256").run {
            update(salt)
            update("2468".toByteArray(Charsets.UTF_8))
            digest()
        }
        val legacyValue = "${salt.joinToString("") { "%02x".format(it) }}:${digest.joinToString("") { "%02x".format(it) }}"
        storage["pin_hash"] = legacyValue

        assertThat(authManager.verifyPin("0000")).isFalse()
        assertThat(storage["pin_hash"]).isEqualTo(legacyValue)

        assertThat(authManager.verifyPin("2468")).isTrue()
        val migrated = storage["pin_hash"] as String
        assertThat(migrated).startsWith("pbkdf2-sha256:210000:")
        assertThat(authManager.verifyPin("2468")).isTrue()
    }

    @Test
    fun `verifies legacy v1 sha256 decoy PIN via verifyForUnlock and migrates to pbkdf2`() {
        authManager.setPin("1234")
        val salt = byteArrayOf(16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1)
        val digest = java.security.MessageDigest.getInstance("SHA-256").run {
            update(salt)
            update("7777".toByteArray(Charsets.UTF_8))
            digest()
        }
        storage["decoy_pin_hash"] = "${salt.joinToString("") { "%02x".format(it) }}:${digest.joinToString("") { "%02x".format(it) }}"

        val result = authManager.verifyForUnlock("7777", nowMillis = 2_000_000L)

        assertThat(result).isEqualTo(PinVerificationResult.Success(isDecoyMode = true))
        assertThat(com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value).isTrue()
        assertThat(storage["decoy_pin_hash"] as String).startsWith("pbkdf2-sha256:210000:")
    }

    @Test
    fun `malformed stored hashes fail closed without throwing`() {
        storage["pin_hash"] = "pbkdf2-sha256:not-an-int:abcd:ef01"
        assertThat(authManager.verifyPin("1234")).isFalse()

        storage["pin_hash"] = "oddlengthhex:123"
        assertThat(authManager.verifyPin("1234")).isFalse()
    }
}
