package com.vaultbrain.shared.data

/**
 * Result of saving a capture. When the document was already in the vault, [itemId] is the existing
 * item and [unusedImageUri] is the new image copy, which the caller that stored it should delete.
 */
data class CapturedItemResult(
    val itemId: String,
    val unusedImageUri: String? = null,
)

/** The new copy to delete after a duplicate capture; null if any vault item refers to it. */
internal fun unusedCaptureImage(newImageUri: String, usedImageUris: List<String?>): String? =
    newImageUri.takeIf { it.isNotBlank() && it !in usedImageUris }
