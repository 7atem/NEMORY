package com.vaultbrain.feature.capture.worker

import android.content.Context
import android.util.Log
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.vaultbrain.core.ai.embeddings.TextEmbeddingModel
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.core.vectorstore.VectorStore
import com.vaultbrain.feature.capture.VaultEmbeddingGenerator
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject

/**
 * Backfill that generates embeddings for vault items that have none: items saved before
 * embedding generation existed, and every item after the embedding model changes (the stored
 * vectors are cleared first because vectors from different models are not comparable). Items already present in the vector store are skipped cheaply via
 * [VectorStore.hasEmbeddingsForItem]. Enqueued with [ExistingWorkPolicy.KEEP] from the
 * application class; per-item failures are logged and skipped so one bad item cannot
 * block the rest.
 */
@HiltWorker
class EmbeddingBackfillWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted params: WorkerParameters,
    private val repository: VaultRepository,
    private val vectorStore: VectorStore,
    private val embeddingGenerator: VaultEmbeddingGenerator,
    private val embeddingModel: TextEmbeddingModel
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) {
            return Result.retry()
        }
        if (!embeddingModel.isAvailable()) return Result.retry()
        val prefs = applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(KEY_MODEL_ID, LEGACY_MODEL_ID) != embeddingModel.modelId) {
            // Vectors from the previous model cannot be compared with new ones: start over.
            if (!vectorStore.clearAll()) return Result.retry()
            prefs.edit().putString(KEY_MODEL_ID, embeddingModel.modelId).apply()
            Log.i(TAG, "Embedding model changed to ${embeddingModel.modelId}; re-embedding the vault")
        }
        // Vectors left by items deleted before deletion cleaned them up, or re-added by an indexing
        // run that was in progress. Read the index first so an item saved meanwhile is kept.
        val indexed = vectorStore.indexedItemIds()
        val existing = repository.getAllItemIds() ?: return Result.retry()
        (indexed - existing).forEach(vectorStore::deleteEmbeddingsForItem)

        var failures = 0
        for (item in repository.getActive()) {
            if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) {
                return Result.retry()
            }
            if (vectorStore.hasEmbeddingsForItem(item.id)) continue
            try {
                embeddingGenerator.indexItem(item)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                failures++
                Log.w(TAG, "Backfill embedding failed for ${item.id}", e)
            }
        }
        return if (failures > 0 && runAttemptCount < MAX_RUN_ATTEMPTS) Result.retry() else Result.success()
    }

    companion object {
        const val WORK_NAME = "embedding_backfill"

        private const val TAG = "EmbeddingBackfill"
        private const val MAX_RUN_ATTEMPTS = 3
        private const val PREFS = "nemory_vector_index"
        private const val KEY_MODEL_ID = "embedding_model_id"
        /** Installs that predate this key were indexed with Universal Sentence Encoder Lite. */
        private const val LEGACY_MODEL_ID = "universal-sentence-encoder-lite/d100"

        /** Enqueues the backfill once; a no-op while an identical work is pending or running. */
        fun enqueueOnce(context: Context) {
            val request = OneTimeWorkRequestBuilder<EmbeddingBackfillWorker>().build()
            WorkManager.getInstance(context).enqueueUniqueWork(
                WORK_NAME,
                ExistingWorkPolicy.KEEP,
                request
            )
        }
    }
}
