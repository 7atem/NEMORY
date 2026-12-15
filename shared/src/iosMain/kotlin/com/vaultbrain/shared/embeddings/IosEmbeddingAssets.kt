package com.vaultbrain.shared.embeddings

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import platform.Foundation.NSBundle
import platform.Foundation.NSData
import platform.Foundation.NSLog
import platform.Foundation.dataWithContentsOfFile
import platform.posix.memcpy

/**
 * Loads the multilingual embedding table from the app bundle. The two files are the same ones
 * the Android app ships (`core/ai/embeddings/src/main/assets/embeddings`), added to the iOS
 * target as resources in `iosApp/project.yml`. Returns null (search stays keyword-only) if they
 * are missing or invalid.
 */
object IosEmbeddingAssets {
    fun load(): StaticEmbeddingTable? = runCatching {
        val vocab = readResource("multilingual_static_vocab", "txt") ?: return null
        val table = readResource("multilingual_static_100", "bin") ?: return null
        StaticEmbeddingTable.load(vocab.decodeToString(), table)
    }.onFailure { NSLog("Nemory embeddings unavailable: %@", it.message ?: "unknown") }.getOrNull()

    @OptIn(ExperimentalForeignApi::class)
    private fun readResource(name: String, type: String): ByteArray? {
        val path = NSBundle.mainBundle.pathForResource(name, type) ?: return null
        val data = NSData.dataWithContentsOfFile(path) ?: return null
        val size = data.length.toInt()
        if (size == 0) return ByteArray(0)
        return ByteArray(size).also { bytes ->
            bytes.usePinned { pinned -> memcpy(pinned.addressOf(0), data.bytes, data.length) }
        }
    }
}
