package com.vaultbrain.core.ai.llm

import com.vaultbrain.core.ai.llm.di.Gemma
import com.vaultbrain.core.ai.llm.di.Nano
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flow
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Default [LlmClient]: per-call tier selection between Gemini Nano (Tier 1, foreground-gated)
 * and Qwen3-VL On-Device VLM (Tier 2, background-safe).
 *
 * The downloaded model stays primary for text. When the primary engine returns nothing (busy,
 * quota, prompt too large, error), the request falls back to the other ready engine instead of
 * failing, so one engine's transient failure does not cost the user an answer.
 */
@Singleton
class TieredLlmClientSelector @Inject constructor(
    @Nano private val nano: LlmClient,
    @Gemma private val onDevice: LlmClient
) : LlmClient {
    override val modelVersion: String get() = activeTextClient()?.modelVersion ?: "unavailable"

    private fun activeTextClient(): LlmClient? = when {
        onDevice.isAvailable() -> onDevice
        nano.isAvailable() -> nano
        else -> null
    }

    private fun fallbackTextClient(primary: LlmClient): LlmClient? {
        val other = if (primary === onDevice) nano else onDevice
        return other.takeIf { it.isAvailable() }
    }

    private suspend fun withTextFallback(call: suspend (LlmClient) -> String?): String? {
        val primary = activeTextClient() ?: return null
        call(primary)?.let { return it }
        return fallbackTextClient(primary)?.let { call(it) }
    }

    private fun activeImageClient(): LlmClient? = when {
        onDevice.isAvailable() && onDevice.supportsImageInput() -> onDevice
        nano.isAvailable() && nano.supportsImageInput() -> nano
        else -> null
    }

    /** Warms both engines so Nano's readiness is known even when the downloaded model is primary. */
    override suspend fun warmup(): Boolean {
        val onDeviceReady = onDevice.warmup()
        val nanoReady = nano.warmup()
        return onDeviceReady || nanoReady
    }

    override suspend fun generate(prompt: String, creative: Boolean): String? =
        withTextFallback { it.generate(prompt, creative) }

    override suspend fun generateForTask(prompt: String, budget: ReasoningBudget): String? =
        withTextFallback { it.generateForTask(prompt, budget) }

    override suspend fun generateForTask(prompt: String, image: LlmImageInput, budget: ReasoningBudget): String? =
        activeImageClient()?.generateForTask(prompt, image, budget)

    override suspend fun generate(prompt: String, image: LlmImageInput, creative: Boolean): String? =
        activeImageClient()?.generate(prompt, image, creative)

    override fun generateStream(prompt: String, creative: Boolean): Flow<String> {
        val primary = activeTextClient() ?: return emptyFlow()
        return flow {
            var emitted = false
            primary.generateStream(prompt, creative).collect {
                emitted = true
                emit(it)
            }
            if (!emitted) {
                fallbackTextClient(primary)?.generateStream(prompt, creative)?.collect { emit(it) }
            }
        }
    }

    override fun isAvailable(): Boolean = nano.isAvailable() || onDevice.isAvailable()

    override fun supportsImageInput(): Boolean =
        activeImageClient() != null
}
