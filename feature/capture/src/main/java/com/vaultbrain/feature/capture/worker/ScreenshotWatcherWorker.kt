package com.vaultbrain.feature.capture.worker

import com.vaultbrain.feature.capture.R
import android.content.Context
import android.net.Uri
import android.provider.MediaStore
import android.util.Log
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognizer
import com.vaultbrain.core.ai.heuristics.HeuristicExtractor
import com.vaultbrain.core.notifications.UnifiedAlertManager
import com.vaultbrain.shared.model.Classification
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

@HiltWorker
class ScreenshotWatcherWorker @AssistedInject constructor(
    @Assisted private val context: Context,
    @Assisted params: WorkerParameters,
    private val latinRecognizer: TextRecognizer,
    private val heuristicExtractor: HeuristicExtractor,
    private val alertManager: UnifiedAlertManager
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) return Result.success()
        val triggerUris = inputData.getStringArray("KEY_TRIGGER_URIS") ?: return Result.success()

        for (uriString in triggerUris) {
            if (com.vaultbrain.core.common.security.DecoySessionState.isDecoy.value) return Result.success()
            val uri = Uri.parse(uriString)
            if (!isScreenshot(uri)) continue

            try {
                // 1. Vision OCR
                val inputImage = InputImage.fromFilePath(context, uri)
                val visionText = suspendCancellableCoroutine { continuation ->
                    latinRecognizer.process(inputImage)
                        .addOnSuccessListener { if (continuation.isActive) continuation.resume(it) }
                        .addOnFailureListener { if (continuation.isActive) continuation.resumeWithException(it) }
                }
                val text = visionText.text

                if (text.isBlank()) continue

                // 2. Fast Heuristic Extraction
                val result = heuristicExtractor.extract(text = text)

                // 3. Evaluate actionable intent
                val title = result.metadata["title"] ?: context.getString(R.string.magic_screenshot_fallback_subject)
                when (result.inferredClassification) {
                    Classification.EVENT -> {
                        alertManager.sendMagicScreenshotAlert(
                            uri = uriString,
                            title = context.getString(R.string.magic_screenshot_event_title),
                            body = context.getString(R.string.magic_screenshot_event_body, title)
                        )
                    }
                    Classification.RECIPE -> {
                        alertManager.sendMagicScreenshotAlert(
                            uri = uriString,
                            title = context.getString(R.string.magic_screenshot_recipe_title),
                            body = context.getString(R.string.magic_screenshot_recipe_body, title)
                        )
                    }
                    Classification.CHAT -> {
                        alertManager.sendMagicScreenshotAlert(
                            uri = uriString,
                            title = context.getString(R.string.magic_screenshot_chat_title),
                            body = context.getString(R.string.magic_screenshot_chat_body)
                        )
                    }
                    Classification.FLIGHT_BOARDING_PASS -> {
                        alertManager.sendMagicScreenshotAlert(
                            uri = uriString,
                            title = context.getString(R.string.magic_screenshot_flight_title),
                            body = context.getString(R.string.magic_screenshot_flight_body)
                        )
                    }
                    Classification.MOVIE, Classification.TV_SERIES, Classification.BOOK -> {
                        alertManager.sendMagicScreenshotAlert(
                            uri = uriString,
                            title = context.getString(R.string.magic_screenshot_media_title),
                            body = context.getString(R.string.magic_screenshot_media_body, title)
                        )
                    }
                    else -> {
                        // Do not bother user for random unclassified screenshots
                    }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                Log.e(TAG, "Failed to analyze magic screenshot", e)
            }
        }
        return Result.success()
    }

    private fun isScreenshot(uri: Uri): Boolean {
        val projection = arrayOf(
            MediaStore.Images.Media.RELATIVE_PATH,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATA
        )
        return runCatching {
            context.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return@use false
                (0 until cursor.columnCount).any { idx ->
                    val value = cursor.getString(idx).orEmpty()
                    value.contains("screenshot", ignoreCase = true)
                }
            } ?: false
        }.getOrDefault(false)
    }

    companion object {
        const val WORK_NAME = "screenshot_watcher"
        private const val TAG = "ScreenshotWatcher"
    }
}
