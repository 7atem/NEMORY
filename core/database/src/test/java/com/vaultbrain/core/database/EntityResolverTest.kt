package com.vaultbrain.core.database

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.EntityResolver
import com.vaultbrain.core.database.repository.KnowledgeRepository
import com.vaultbrain.shared.database.dao.KnowledgeGraphDao
import com.vaultbrain.shared.database.entity.ItemEntityCrossRef
import com.vaultbrain.shared.database.entity.KnowledgeEntityEntity
import com.vaultbrain.shared.model.EnrichmentState
import com.vaultbrain.shared.model.SourceType
import com.vaultbrain.shared.model.VaultItem
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import io.mockk.slot
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EntityResolverTest {
    private val dao = mockk<KnowledgeGraphDao>(relaxed = true)
    private val database = mockk<VaultDatabase> {
        every { knowledgeGraphDao() } returns dao
    }
    private val knowledge = mockk<KnowledgeRepository>(relaxed = true)
    private val resolver = EntityResolver(database, knowledge)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `canonicalize strips Arabic diacritics, punctuation, and extra whitespace`() {
        assertEquals("dr ahmed ali", EntityResolver.canonicalize("Dr. Ahmed-Ali!"))
        assertEquals("مستشفى القاهرة", EntityResolver.canonicalize("مُسْتَشْفَى، القاهرة!"))
        assertEquals("A12345678", EntityResolver.normalizeIdentifier("a 123-45678"))
    }

    @Test
    fun `indexItemEntities skips decoy, stealth, archived, and SKIPPED_PRIVACY items`() = runTest {
        val base = VaultItem(id = "i1", title = "Doc", sourceType = SourceType.CAMERA, entities = listOf("Acme"))

        DecoySessionState.setDecoyMode(true)
        resolver.indexItemEntities(base)
        DecoySessionState.setDecoyMode(false)

        resolver.indexItemEntities(base.copy(isStealth = true))
        resolver.indexItemEntities(base.copy(isArchived = true))
        resolver.indexItemEntities(base.copy(enrichmentState = EnrichmentState.SKIPPED_PRIVACY))

        coVerify(exactly = 0) { dao.replaceCrossRefsForItem(any(), any()) }
    }

    @Test
    fun `indexItemEntities canonicalizes, merges aliases, and writes deterministic cross-refs`() = runTest {
        coEvery { knowledge.facts("i1") } returns emptyList()
        coEvery { dao.getEntityByTypeAndName(EntityResolver.TYPE_ORG, "carrefour") } returns
            KnowledgeEntityEntity("org:carrefour", "carrefour", EntityResolver.TYPE_ORG, EntityResolver.encodeAliases(listOf("CARREFOUR")))
        coEvery { dao.getEntityByTypeAndName(EntityResolver.TYPE_PERSON, "dr sara") } returns null
        coEvery { dao.getEntityByTypeAndName("${EntityResolver.TYPE_IDENTIFIER_PREFIX}invoice_number", "INV9001") } returns null

        val item = VaultItem(
            id = "i1",
            title = "Receipt",
            sourceType = SourceType.CAMERA,
            parsedMetadata = mapOf(
                "merchant" to "Carrefour",
                "doctor" to "Dr. Sara",
                "invoice_number" to "inv-9001"
            )
        )

        resolver.indexItemEntities(item)

        val crossRefsSlot = slot<List<ItemEntityCrossRef>>()
        coVerify(exactly = 1) { dao.replaceCrossRefsForItem("i1", capture(crossRefsSlot)) }
        val entityIds = crossRefsSlot.captured.map { it.entityId }
        assertTrue(entityIds.containsAll(listOf("org:carrefour", "person:dr sara", "identifier:invoice_number:INV9001")))

        // Existing org entity should receive the new "Carrefour" alias merged with "CARREFOUR"
        coVerify {
            dao.insertEntity(match {
                it.id == "org:carrefour" &&
                    EntityResolver.decodeAliases(it.aliases).containsAll(listOf("CARREFOUR", "Carrefour"))
            })
        }
    }
}
