package com.vaultbrain.feature.capture.worker

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.vaultbrain.core.ai.llm.DeviceLoadGuard
import com.vaultbrain.core.ai.llm.LlmClient
import com.vaultbrain.core.database.repository.VaultRepository
import com.vaultbrain.core.ai.embeddings.TextEmbeddingModel
import com.vaultbrain.core.vectorstore.VectorStore
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit
import java.util.UUID

@HiltWorker
class VaultInsightsWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted params: WorkerParameters,
    private val repository: VaultRepository,
    private val llmClient: LlmClient,
    private val embeddingModel: TextEmbeddingModel,
    private val vectorStore: VectorStore,
    private val loadGuard: DeviceLoadGuard
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) {
            return Result.retry()
        }
        if (!llmClient.isAvailable() || !embeddingModel.isAvailable()) {
            return Result.retry()
        }
        if (loadGuard.shouldPauseBackgroundInference()) {
            return Result.retry()
        }

        val recentItems = repository.getActive()
            .filter { !it.isStealth && it.enrichmentState != com.vaultbrain.shared.model.EnrichmentState.SKIPPED_PRIVACY }
            .sortedByDescending { it.createdAt }
            .take(20)
        if (recentItems.isEmpty()) return Result.success()

        val evaluatedPairs = HashSet<Pair<String, String>>()
        var llmCalls = 0

        for (initialItem in recentItems) {
            if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) return Result.retry()
            if (llmCalls >= MAX_LLM_CALLS_PER_RUN) break

            var currentItem = initialItem
            val summaryText = currentItem.summary ?: currentItem.title
            if (summaryText.isBlank()) continue
            val queryVector = embeddingModel.encode(summaryText)
            val neighborIds = vectorStore.nearestNeighbors(queryVector, 5)
                .map { it.itemId }
                .filter { it != currentItem.id }
                .distinct()
            if (neighborIds.isEmpty()) continue
            val targetById = repository.getByIds(neighborIds).associateBy { it.id }

            for (neighborId in neighborIds) {
                if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) return Result.retry()
                if (llmCalls >= MAX_LLM_CALLS_PER_RUN) break

                val pairKey = if (currentItem.id < neighborId) currentItem.id to neighborId else neighborId to currentItem.id
                if (!evaluatedPairs.add(pairKey)) continue

                val targetItem = targetById[neighborId] ?: continue
                if (targetItem.isStealth || targetItem.isArchived ||
                    targetItem.enrichmentState == com.vaultbrain.shared.model.EnrichmentState.SKIPPED_PRIVACY
                ) continue

                // If they already share a dynamic tag, skip
                val sharedTags = currentItem.lensTags.intersect(targetItem.lensTags.toSet())
                if (sharedTags.any { it.startsWith("auto_") }) continue

                val prompt = """
                    Do these two items belong to the same specific event, trip, or project?
                    Item 1: ${currentItem.title} - ${currentItem.summary}
                    Item 2: ${targetItem.title} - ${targetItem.summary}
                    
                    Answer only in JSON format: {"related": true, "tag": "auto_trip_name"}
                    If false, answer: {"related": false}
                """.trimIndent()

                llmCalls++
                val response = withTimeoutOrNull(30_000L) { llmClient.generate(prompt) }
                if (response != null && response.contains("\"related\": true", ignoreCase = true)) {
                    val tagMatch = TAG_REGEX.find(response)
                    if (tagMatch != null) {
                        val newTag = tagMatch.groupValues[1].lowercase().replace(" ", "_").take(30)
                        if (newTag.isNotBlank() && newTag.startsWith("auto_")) {
                            currentItem = currentItem.copy(lensTags = currentItem.lensTags + newTag)
                            repository.save(currentItem)
                            repository.save(targetItem.copy(lensTags = targetItem.lensTags + newTag))
                        }
                    }
                }
            }
        }

        return Result.success()
    }

    companion object {
        const val WORK_NAME = "vault_insights"
        private const val MAX_LLM_CALLS_PER_RUN = 15
        private val TAG_REGEX = Regex("\"tag\":\\s*\"(.*?)\"")

        fun enqueue(context: Context) {
            // Up to 15 model calls in the background: only while charging with a healthy battery.
            val constraints = Constraints.Builder()
                .setRequiresCharging(true)
                .setRequiresBatteryNotLow(true)
                .build()
            val request = PeriodicWorkRequestBuilder<VaultInsightsWorker>(1, TimeUnit.DAYS)
                .setConstraints(constraints)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                WORK_NAME,
                // UPDATE applies the new constraints to schedules created by older versions.
                ExistingPeriodicWorkPolicy.UPDATE,
                request
            )
        }
    }
}
