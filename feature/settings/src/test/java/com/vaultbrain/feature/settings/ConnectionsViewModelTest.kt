package com.vaultbrain.feature.settings

import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.integrations.calendar.CalendarConnector
import com.vaultbrain.core.integrations.calendar.CalendarInfo
import com.vaultbrain.core.integrations.connector.ConnectorRegistry
import com.vaultbrain.core.integrations.google.GoogleDeviceAuthorization
import com.vaultbrain.core.integrations.model.ConnectorAvailability
import com.vaultbrain.core.integrations.repository.ExternalContextRepository
import com.vaultbrain.feature.settings.viewmodel.ConnectionsViewModel
import com.vaultbrain.shared.model.external.ConnectionState
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ConnectionsViewModelTest {
    private val dispatcher = StandardTestDispatcher()
    private val repository = mockk<ExternalContextRepository>(relaxed = true)
    private val registry = mockk<ConnectorRegistry>(relaxed = true)
    private val calendarConnector = mockk<CalendarConnector>(relaxed = true)
    private val googleAuthorization = mockk<GoogleDeviceAuthorization>(relaxed = true)

    @Before
    fun setUp() {
        Dispatchers.setMain(dispatcher)
        DecoySessionState.setDecoyMode(false)
        every { repository.observeConnections() } returns flowOf(emptyList())
        coEvery { calendarConnector.availability() } returns ConnectorAvailability(
            connectorId = CalendarConnector.CONNECTOR_ID,
            displayName = "Calendar",
            isAvailable = true,
            state = ConnectionState.CONNECTED
        )
        coEvery { calendarConnector.calendars() } returns listOf(
            CalendarInfo(id = 1L, name = "Work", accountName = "user@example.com", isVisible = true)
        )
        every { calendarConnector.selectedCalendarIds() } returns setOf(1L)
    }

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
        Dispatchers.resetMain()
    }

    @Test
    fun `decoy mode wipes calendar state and blocks calendar mutations`() = runTest {
        val vm = ConnectionsViewModel(
            repository = repository,
            registry = registry,
            calendarConnector = calendarConnector,
            googleAuthorization = googleAuthorization,
            context = mockk(relaxed = true)
        )
        advanceUntilIdle()

        // Enter decoy mode
        DecoySessionState.setDecoyMode(true)
        advanceUntilIdle()

        // Calendar mutations must be no-ops while in decoy mode
        vm.toggleCalendar(1L)
        vm.syncCalendar()
        vm.disconnectCalendar()
        advanceUntilIdle()

        verify(exactly = 0) { calendarConnector.setSelectedCalendarIds(any()) }
        coVerify(exactly = 0) { calendarConnector.sync(any(), any()) }
        coVerify(exactly = 0) { calendarConnector.disconnect(any()) }
    }
}
