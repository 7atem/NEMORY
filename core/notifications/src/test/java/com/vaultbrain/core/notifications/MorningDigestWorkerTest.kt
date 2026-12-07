package com.vaultbrain.core.notifications

import android.content.Context
import androidx.work.ListenableWorker
import androidx.work.WorkerParameters
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import io.mockk.coVerify
import io.mockk.mockk
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class MorningDigestWorkerTest {
    private val context = mockk<Context>(relaxed = true)
    private val params = mockk<WorkerParameters>(relaxed = true)
    private val repository = mockk<VaultRepository>(relaxed = true)

    @After
    fun tearDown() {
        DecoySessionState.setDecoyMode(false)
    }

    @Test
    fun `decoy mode short-circuits without querying expiring vault items`() = runTest {
        DecoySessionState.setDecoyMode(true)
        val worker = MorningDigestWorker(context, params, repository)

        val result = worker.doWork()

        assertEquals(ListenableWorker.Result.success(), result)
        coVerify(exactly = 0) { repository.getExpiringSoon(any(), any()) }
    }
}
