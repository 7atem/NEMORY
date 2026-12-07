package com.vaultbrain.core.integrations.context

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.integrations.model.ContextQuery
import com.vaultbrain.core.integrations.model.ExternalRecord
import com.vaultbrain.core.integrations.repository.ExternalContextRepository
import com.vaultbrain.shared.model.external.ExternalRecordType
import com.vaultbrain.shared.model.external.ExternalSource
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PersonalContextEngineTest {
    private val repository = mockk<ExternalContextRepository>()
    private val engine = PersonalContextEngine(repository)
    private val now = 1_789_387_200_000L // 2026-09-14T12:00:00Z

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `assembleContext filters resolved, expired, out-of-window, and non-matching text, and sorts by proximity`() = runTest {
        val near = record("near", title = "Dentist Appointment", startAt = now + 3_600_000L)
        val far = record("far", title = "Dentist Followup", startAt = now + 2 * 86_400_000L)
        val resolved = record("resolved", title = "Dentist Past", startAt = now + 1_800_000L, isResolved = true)
        val expired = record("expired", title = "Dentist Expired", startAt = now + 1_800_000L, expiresAt = now - 1_000L)
        val unrelated = record("other", title = "Gym Session", startAt = now + 1_000_000L)
        val outOfWindow = record("oob", title = "Dentist Next Year", startAt = now + 90L * 86_400_000L)

        every { repository.observeRecords() } returns flowOf(listOf(far, resolved, expired, unrelated, outOfWindow, near))

        val result = engine.assembleContext(
            ContextQuery(text = "when is my dentist", timeWindowMs = 14L * 86_400_000L, limit = 10),
            now = now
        )

        assertEquals(listOf("near", "far"), result.records.map { it.externalId })
    }

    @Test
    fun `assembleContext returns empty immediately in decoy mode`() = runTest {
        DecoySessionState.setDecoyMode(true)
        every { repository.observeRecords() } returns flowOf(listOf(record("e1", title = "Meeting", startAt = now)))

        val result = engine.assembleContext(ContextQuery(text = "meeting"), now = now)

        assertTrue(result.records.isEmpty())
    }

    private fun record(
        id: String,
        title: String,
        startAt: Long,
        isResolved: Boolean = false,
        expiresAt: Long? = null
    ) = ExternalRecord(
        connectorId = "android_calendar",
        accountId = "local",
        externalId = id,
        source = ExternalSource.CALENDAR,
        recordType = ExternalRecordType.EVENT,
        title = title,
        startAt = startAt,
        expiresAt = expiresAt,
        isResolved = isResolved,
        createdAt = now,
        updatedAt = now
    )
}
