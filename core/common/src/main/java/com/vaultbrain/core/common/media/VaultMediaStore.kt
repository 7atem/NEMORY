package com.vaultbrain.core.common.media

/** Reads and writes vault photos and PDFs, which are encrypted at rest. Unavailable in decoy mode. */
interface VaultMediaStore {
    /** Decrypted contents of a stored file, or null when it is missing or unreadable. */
    suspend fun read(uri: String): ByteArray?

    /** Encrypts [bytes] into the vault and returns the URI to save with the item. */
    suspend fun store(bytes: ByteArray, extension: String): String
}
