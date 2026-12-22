package com.vaultbrain.feature.vault

import com.google.common.truth.Truth.assertThat
import com.vaultbrain.core.ai.rag.QueryIntentParser
import com.vaultbrain.shared.model.PersonalCollection
import com.vaultbrain.shared.model.VaultItem
import com.vaultbrain.core.database.repository.VaultRepository
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Before
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class VaultBrowserViewModelTest {
    private val dispatcher = StandardTestDispatcher()
    private val repository = mockk<VaultRepository>()
    private val intentParser = QueryIntentParser()
    private val context = mockk<android.content.Context>()
    private val prefs = mockk<android.content.SharedPreferences>()

    @Before
    fun setUp() {
        Dispatchers.setMain(dispatcher)
        every { context.getSharedPreferences(any(), any()) } returns prefs
        every { prefs.getBoolean(any(), any()) } returns false
        every { repository.observeArchived() } returns flowOf(emptyList())
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
    }

    private fun collection(id: String, name: String, itemCount: Int = 0) = PersonalCollection(
        id = id, name = name, createdAt = 1L, updatedAt = 1L, itemCount = itemCount
    )

    @Test
    fun `browser filters expose no fixed lens taxonomy`() {
        assertThat(BrowserFilter.entries.map { it.name })
            .containsExactly("ALL", "PINNED", "EXPIRING", "NEEDS_REVIEW", "ARCHIVED")
    }

    @Test
    fun `browser works with zero collections`() = runTest(dispatcher) {
        every { repository.observeActive() } returns flowOf(listOf(VaultItem(id = "i1", title = "Note")))
        every { repository.observeActiveCollections() } returns flowOf(emptyList())
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)
        val states = mutableListOf<VaultBrowserUiState>()
        val job = launch { viewModel.uiState.collect { states.add(it) } }
        advanceUntilIdle()

        assertThat(states.last().collections).isEmpty()
        assertThat(states.last().items.map { it.id }).containsExactly("i1")
        job.cancel()
    }

    @Test
    fun `selecting a collection narrows items to its members`() = runTest(dispatcher) {
        val trip = collection("c1", "Europe Trip", itemCount = 1)
        every { repository.observeActive() } returns flowOf(
            listOf(VaultItem(id = "i1", title = "Receipt"), VaultItem(id = "i2", title = "Boarding pass"))
        )
        every { repository.observeActiveCollections() } returns flowOf(listOf(trip))
        every { repository.observeItemsForCollection("c1") } returns flowOf(
            listOf(VaultItem(id = "i2", title = "Boarding pass"))
        )
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)
        val states = mutableListOf<VaultBrowserUiState>()
        val job = launch { viewModel.uiState.collect { states.add(it) } }
        advanceUntilIdle()

        assertThat(states.last().collections.map { it.name }).containsExactly("Europe Trip")
        assertThat(states.last().items).hasSize(2)

        viewModel.onCollectionSelected("c1")
        advanceUntilIdle()

        assertThat(states.last().activeCollectionId).isEqualTo("c1")
        assertThat(states.last().activeFilter).isEqualTo(BrowserFilter.ALL)
        assertThat(states.last().items.map { it.id }).containsExactly("i2")

        viewModel.onCollectionSelected(null)
        advanceUntilIdle()

        assertThat(states.last().activeCollectionId).isNull()
        assertThat(states.last().items).hasSize(2)
        job.cancel()
    }

    @Test
    fun `selecting a state filter clears the collection filter`() = runTest(dispatcher) {
        every { repository.observeActive() } returns flowOf(
            listOf(VaultItem(id = "i1", title = "Note", isPinned = true))
        )
        every { repository.observeActiveCollections() } returns flowOf(listOf(collection("c1", "House")))
        every { repository.observeItemsForCollection("c1") } returns flowOf(emptyList())
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)
        val states = mutableListOf<VaultBrowserUiState>()
        val job = launch { viewModel.uiState.collect { states.add(it) } }
        advanceUntilIdle()

        viewModel.onCollectionSelected("c1")
        advanceUntilIdle()
        assertThat(states.last().activeCollectionId).isEqualTo("c1")

        viewModel.onFilterSelected(BrowserFilter.PINNED)
        advanceUntilIdle()

        assertThat(states.last().activeCollectionId).isNull()
        assertThat(states.last().activeFilter).isEqualTo(BrowserFilter.PINNED)
        assertThat(states.last().items.map { it.id }).containsExactly("i1")
        job.cancel()
    }

    @Test
    fun `demo mode overlays sample items when vault is empty`() = runTest(dispatcher) {
        every { prefs.getBoolean("demo_mode_enabled", false) } returns true
        every { prefs.getBoolean("demo_mode_dismissed", false) } returns false
        every { repository.observeActive() } returns flowOf(emptyList())
        every { repository.observeActiveCollections() } returns flowOf(emptyList())
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)
        val states = mutableListOf<VaultBrowserUiState>()
        val job = launch { viewModel.uiState.collect { states.add(it) } }
        advanceUntilIdle()

        assertThat(states.last().demoMode).isTrue()
        assertThat(states.last().items).isNotEmpty()
        job.cancel()
    }

    @Test
    fun `archived items are found under their own filter, including by search`() = runTest(dispatcher) {
        every { repository.observeActive() } returns flowOf(listOf(VaultItem(id = "i1", title = "Note")))
        every { repository.observeSearch(any()) } returns flowOf(emptyList())
        every { repository.observeItemsInCollectionsNamed(any()) } returns flowOf(emptyList())
        every { repository.observeActiveCollections() } returns flowOf(emptyList())
        every { repository.observeArchived() } returns flowOf(
            listOf(
                VaultItem(id = "a1", title = "Old lease", isArchived = true),
                VaultItem(id = "a2", title = "Old invoice", isArchived = true)
            )
        )
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)
        val states = mutableListOf<VaultBrowserUiState>()
        val job = launch { viewModel.uiState.collect { states.add(it) } }
        advanceUntilIdle()

        assertThat(states.first().isLoading).isTrue()
        assertThat(states.last().isLoading).isFalse()
        assertThat(states.last().items.map { it.id }).containsExactly("i1")
        assertThat(states.last().filterCounts[BrowserFilter.ARCHIVED]).isEqualTo(2)

        viewModel.onFilterSelected(BrowserFilter.ARCHIVED)
        advanceUntilIdle()
        assertThat(states.last().items.map { it.id }).containsExactly("a1", "a2")

        viewModel.onQueryChange("LEASE")
        advanceUntilIdle()
        assertThat(states.last().items.map { it.id }).containsExactly("a1")
        job.cancel()
    }

    @Test
    fun `swiping archives instead of deleting and can be undone`() = runTest(dispatcher) {
        every { repository.observeActive() } returns flowOf(emptyList())
        every { repository.observeActiveCollections() } returns flowOf(emptyList())
        io.mockk.coEvery { repository.setArchived(any(), any()) } returns Unit
        val viewModel = VaultBrowserViewModel(repository, intentParser, context)

        val changed = viewModel.setArchived(listOf("i1"), archived = true)
        advanceUntilIdle()
        viewModel.setArchived(changed, archived = false)
        advanceUntilIdle()

        io.mockk.coVerifyOrder {
            repository.setArchived("i1", true)
            repository.setArchived("i1", false)
        }
        io.mockk.coVerify(exactly = 0) { repository.delete(any()) }
    }
}
