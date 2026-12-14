package com.vaultbrain.core.ai.llm

import android.content.Context
import android.os.PowerManager
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Decides when on-device model work should wait because the phone is hot or saving power.
 *
 * Sustained inference heats the device and drains the battery, and a hot device throttles the
 * model anyway. Background work (daily insights, proactive refresh) pauses as soon as the device
 * reports moderate heat or Battery Saver is on. Work the user started (bulk enrichment) pauses
 * only at severe heat. Interactive Brain answers are never blocked here.
 */
@Singleton
class DeviceLoadGuard @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val powerManager: PowerManager?
        get() = context.getSystemService(PowerManager::class.java)

    fun shouldPauseBackgroundInference(): Boolean {
        val pm = powerManager ?: return false
        return pauseBackground(pm.currentThermalStatus, pm.isPowerSaveMode)
    }

    fun shouldPauseUserRequestedBatch(): Boolean {
        val pm = powerManager ?: return false
        return pauseUserBatch(pm.currentThermalStatus)
    }

    companion object {
        fun pauseBackground(thermalStatus: Int, powerSaveMode: Boolean): Boolean =
            powerSaveMode || thermalStatus >= PowerManager.THERMAL_STATUS_MODERATE

        fun pauseUserBatch(thermalStatus: Int): Boolean =
            thermalStatus >= PowerManager.THERMAL_STATUS_SEVERE
    }
}
