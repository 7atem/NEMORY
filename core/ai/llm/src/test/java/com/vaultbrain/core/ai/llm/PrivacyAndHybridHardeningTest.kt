package com.vaultbrain.core.ai.llm

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.shared.domain.LensId
import com.vaultbrain.shared.model.Classification
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class PrivacyAndHybridHardeningTest {

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `PrivacyEngine returns NEVER for stealth items and primaryLensId HEALTH`() {
        val engine = PrivacyEngine()

        val stealthMovie = VaultItem(
            id = "s1",
            title = "Private Film",
            aiClassification = Classification.MOVIE,
            isStealth = true
        )
        assertEquals(CloudProcessingRule.NEVER, engine.ruleFor(stealthMovie))

        val healthPrimaryOnly = VaultItem(
            id = "h1",
            title = "Clinic Note",
            aiClassification = Classification.PRODUCT_PHOTO,
            primaryLensId = LensId.HEALTH,
            lensTags = emptySet()
        )
        assertEquals(CloudProcessingRule.NEVER, engine.ruleFor(healthPrimaryOnly))
    }

    @Test
    fun `HybridAiCoordinator fails closed in decoy mode and does not restart after partial stream error`() = runTest {
        val localClient = mockk<LlmClient>()
        val consentStore = mockk<CloudConsentStore>(relaxed = true)
        val cloudRuntime = mockk<CloudAiRuntime>(relaxed = true)
        val coordinator = HybridAiCoordinator(localClient, PrivacyEngine(), consentStore, cloudRuntime)
        val request = HybridAiRequest(
            item = VaultItem(id = "i1", title = "Doc", aiClassification = Classification.MOVIE),
            operation = CloudAiOperation.EXPLAIN_RETRIEVED_EVIDENCE,
            prompt = "test",
            sharedTextPreview = "test"
        )

        // Decoy mode fails closed without calling local or cloud
        DecoySessionState.setDecoyMode(true)
        assertEquals(HybridAiResult.LocalOnlyUnavailable, coordinator.generate(request))
        assertEquals(listOf(HybridAiResult.LocalOnlyUnavailable), coordinator.generateStream(request).toList())
        DecoySessionState.setDecoyMode(false)

        // Partial stream failure must NOT fall back to generate(request)
        every { localClient.isAvailable() } returns true
        every { localClient.generateStream(any()) } returns flow {
            emit("Partial ")
            throw RuntimeException("stream interrupted")
        }
        val emissions = coordinator.generateStream(request).toList()
        assertEquals(1, emissions.size)
        assertEquals(HybridAiResult.Success("Partial ", AiResponseOrigin.ON_DEVICE_AI), emissions.first())
        coVerify(exactly = 0) { localClient.generate(any<String>(), any<Boolean>()) }
    }
}
