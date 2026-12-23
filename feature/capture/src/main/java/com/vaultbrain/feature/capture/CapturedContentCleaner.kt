package com.vaultbrain.feature.capture

import android.net.Uri
import android.util.Log
import com.vaultbrain.core.database.repository.DeletedItemCleaner
import com.vaultbrain.core.vectorstore.VectorStore
import javax.inject.Inject

/** Deletes a removed item's encrypted photo or PDF and its search vectors. */
class CapturedContentCleaner @Inject constructor(
    private val mediaVaultStorage: MediaVaultStorage,
    private val vectorStore: VectorStore
) : DeletedItemCleaner {
    override suspend fun onItemDeleted(itemId: String, unusedMediaUri: String?) {
        vectorStore.deleteEmbeddingsForItem(itemId)
        if (unusedMediaUri != null && !mediaVaultStorage.delete(Uri.parse(unusedMediaUri))) {
            Log.w("CapturedContentCleaner", "No stored file removed for deleted item $itemId")
        }
    }
}
