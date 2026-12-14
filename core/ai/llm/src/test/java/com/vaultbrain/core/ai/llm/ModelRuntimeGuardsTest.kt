package com.vaultbrain.core.ai.llm

import android.os.PowerManager
import com.google.common.truth.Truth.assertThat
import com.google.mlkit.genai.common.GenAiException
import org.junit.Test
import java.time.Duration

class ModelRuntimeGuardsTest {

    @Test
    fun `background inference pauses at moderate heat or in battery saver`() {
        assertThat(DeviceLoadGuard.pauseBackground(PowerManager.THERMAL_STATUS_NONE, powerSaveMode = false)).isFalse()
        assertThat(DeviceLoadGuard.pauseBackground(PowerManager.THERMAL_STATUS_LIGHT, powerSaveMode = false)).isFalse()
        assertThat(DeviceLoadGuard.pauseBackground(PowerManager.THERMAL_STATUS_MODERATE, powerSaveMode = false)).isTrue()
        assertThat(DeviceLoadGuard.pauseBackground(PowerManager.THERMAL_STATUS_NONE, powerSaveMode = true)).isTrue()
    }

    @Test
    fun `user requested batches pause only at severe heat`() {
        assertThat(DeviceLoadGuard.pauseUserBatch(PowerManager.THERMAL_STATUS_MODERATE)).isFalse()
        assertThat(DeviceLoadGuard.pauseUserBatch(PowerManager.THERMAL_STATUS_SEVERE)).isTrue()
        assertThat(DeviceLoadGuard.pauseUserBatch(PowerManager.THERMAL_STATUS_SHUTDOWN)).isTrue()
    }

    @Test
    fun `nano busy is retried after the suggested delay within bounds`() {
        val busy = GenAiException.ErrorCode.BUSY
        assertThat(MlKitNanoRuntime.busyRetryDelayMillis(busy, null)).isEqualTo(500L)
        assertThat(MlKitNanoRuntime.busyRetryDelayMillis(busy, Duration.ofMillis(800))).isEqualTo(800L)
        assertThat(MlKitNanoRuntime.busyRetryDelayMillis(busy, Duration.ofSeconds(30))).isEqualTo(2_000L)
        assertThat(MlKitNanoRuntime.busyRetryDelayMillis(busy, Duration.ZERO)).isEqualTo(200L)
    }

    @Test
    fun `quota background and size errors are not retried`() {
        listOf(
            GenAiException.ErrorCode.PER_APP_BATTERY_USE_QUOTA_EXCEEDED,
            GenAiException.ErrorCode.BACKGROUND_USE_BLOCKED,
            GenAiException.ErrorCode.REQUEST_TOO_LARGE,
            GenAiException.ErrorCode.NOT_AVAILABLE
        ).forEach { code ->
            assertThat(MlKitNanoRuntime.busyRetryDelayMillis(code, Duration.ofMillis(500))).isNull()
        }
    }
}
