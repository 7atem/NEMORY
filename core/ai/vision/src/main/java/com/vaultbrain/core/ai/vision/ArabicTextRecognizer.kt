package com.vaultbrain.core.ai.vision

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import androidx.core.graphics.scale
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.nio.FloatBuffer
import javax.inject.Inject
import javax.inject.Singleton

/**
 * On-device Arabic text recognition with PaddleOCR PP-OCRv5 (detector + Arabic recognizer,
 * about 13 MB of ONNX models in assets, Apache-2.0). ML Kit's installed recognizer reads only
 * Latin script, so this pass adds the Arabic lines of a document. Everything runs locally on the
 * CPU; nothing is sent anywhere. Any failure (missing native library on an unsupported ABI, a
 * model error, a timeout) returns no lines and capture continues with the Latin text.
 */
@Singleton
class ArabicTextRecognizer @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val mutex = Mutex()
    private var environment: OrtEnvironment? = null
    private var detector: OrtSession? = null
    private var recognizer: OrtSession? = null
    private var dictionary: List<String> = emptyList()

    @Volatile
    private var unavailable = false

    /** Arabic lines of [bitmap] in reading order, or an empty list. */
    suspend fun recognizeArabicLines(bitmap: Bitmap, timeoutMillis: Long = DEFAULT_TIMEOUT_MS): List<String> {
        if (unavailable || bitmap.width < 8 || bitmap.height < 8) return emptyList()
        return withContext(Dispatchers.Default) {
            withTimeoutOrNull(timeoutMillis) {
                mutex.withLock {
                    runCatching { recognizeLocked(bitmap) }
                        .onFailure { Log.w(TAG, "Arabic OCR failed", it) }
                        .getOrDefault(emptyList())
                }
            }.orEmpty()
        }
    }

    /**
     * Releases ONNX Runtime sessions under memory pressure if no recognition is currently running.
     * Sessions reload lazily on the next capture.
     */
    fun releaseIfIdle() {
        if (!mutex.tryLock()) return
        try {
            runCatching { detector?.close() }
            runCatching { recognizer?.close() }
            detector = null
            recognizer = null
            dictionary = emptyList()
        } finally {
            mutex.unlock()
        }
    }

    private fun ensureLoaded(): Boolean {
        if (detector != null && recognizer != null) return true
        if (unavailable) return false
        return try {
            val env = OrtEnvironment.getEnvironment()
            OrtSession.SessionOptions().use { options ->
                options.setIntraOpNumThreads(THREADS)
                options.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
                detector = env.createSession(readAsset(DET_MODEL), options)
                recognizer = env.createSession(readAsset(REC_MODEL), options)
            }
            dictionary = context.assets.open(DICTIONARY).bufferedReader(Charsets.UTF_8).use { it.readText() }
                .split('\n').map { it.removeSuffix("\r") }.dropLastWhile { it.isEmpty() }
            environment = env
            true
        } catch (error: Throwable) {
            // UnsatisfiedLinkError on ABIs without the ONNX Runtime library, or a damaged asset.
            Log.w(TAG, "Arabic OCR unavailable", error)
            unavailable = true
            false
        }
    }

    private fun readAsset(name: String): ByteArray = context.assets.open(name).use { it.readBytes() }

    private fun recognizeLocked(source: Bitmap): List<String> {
        if (!ensureLoaded()) return emptyList()
        val env = environment ?: return emptyList()
        val boxes = detect(env, source)
        if (boxes.isEmpty()) return emptyList()
        val pieces = boxes.take(MAX_LINES).mapNotNull { box -> recognize(env, source, box) }
        return ArabicOcrPostProcess.arabicLines(pieces)
    }

    private fun detect(env: OrtEnvironment, source: Bitmap): List<ArabicOcrPostProcess.Box> {
        val (w, h) = ArabicOcrPostProcess.detectorInputSize(source.width, source.height)
        val resized = source.scale(w, h)
        val input = FloatBuffer.allocate(3 * w * h)
        val pixels = IntArray(w * h)
        resized.getPixels(pixels, 0, w, 0, 0, w, h)
        if (resized !== source) resized.recycle()
        // BGR channel order, ImageNet mean/std, as in the detector's inference.yml.
        val mean = floatArrayOf(0.485f, 0.456f, 0.406f)
        val std = floatArrayOf(0.229f, 0.224f, 0.225f)
        val plane = w * h
        val data = input.array()
        for (i in pixels.indices) {
            val p = pixels[i]
            val b = (p and 0xFF) / 255f
            val g = ((p shr 8) and 0xFF) / 255f
            val r = ((p shr 16) and 0xFF) / 255f
            data[i] = (b - mean[0]) / std[0]
            data[plane + i] = (g - mean[1]) / std[1]
            data[2 * plane + i] = (r - mean[2]) / std[2]
        }
        val session = detector ?: return emptyList()
        OnnxTensor.createTensor(env, input, longArrayOf(1, 3, h.toLong(), w.toLong())).use { tensor ->
            session.run(mapOf(session.inputNames.first() to tensor)).use { result ->
                val output = result[0] as OnnxTensor
                val map = FloatArray(plane)
                output.floatBuffer.get(map)
                return ArabicOcrPostProcess.boxesFromProbabilityMap(
                    probability = map,
                    mapWidth = w,
                    mapHeight = h,
                    sourceWidth = source.width,
                    sourceHeight = source.height
                )
            }
        }
    }

    private fun recognize(env: OrtEnvironment, source: Bitmap, box: ArabicOcrPostProcess.Box): ArabicOcrPostProcess.RecognizedLine? {
        val left = box.left.toInt().coerceIn(0, source.width - 1)
        val top = box.top.toInt().coerceIn(0, source.height - 1)
        val width = (box.right.toInt() - left).coerceIn(1, source.width - left)
        val height = (box.bottom.toInt() - top).coerceIn(1, source.height - top)
        // Vertical text and specks are skipped; documents read horizontally.
        if (height > width * 1.5f || height < 6) return null
        val crop = Bitmap.createBitmap(source, left, top, width, height)
        val targetWidth = ArabicOcrPostProcess.recognizerWidth(width, height)
        val scaled = crop.scale(targetWidth, ArabicOcrPostProcess.REC_HEIGHT)
        if (crop !== source && crop !== scaled) crop.recycle()
        val paddedWidth = maxOf(ArabicOcrPostProcess.REC_MIN_WIDTH, targetWidth)
        val plane = ArabicOcrPostProcess.REC_HEIGHT * paddedWidth
        val data = FloatArray(3 * plane) // zero padding on the right, as PaddleOCR does
        val pixels = IntArray(targetWidth * ArabicOcrPostProcess.REC_HEIGHT)
        scaled.getPixels(pixels, 0, targetWidth, 0, 0, targetWidth, ArabicOcrPostProcess.REC_HEIGHT)
        scaled.recycle()
        for (y in 0 until ArabicOcrPostProcess.REC_HEIGHT) {
            for (x in 0 until targetWidth) {
                val p = pixels[y * targetWidth + x]
                val at = y * paddedWidth + x
                data[at] = ((p and 0xFF) / 255f - 0.5f) / 0.5f
                data[plane + at] = (((p shr 8) and 0xFF) / 255f - 0.5f) / 0.5f
                data[2 * plane + at] = (((p shr 16) and 0xFF) / 255f - 0.5f) / 0.5f
            }
        }
        val session = recognizer ?: return null
        OnnxTensor.createTensor(
            env,
            FloatBuffer.wrap(data),
            longArrayOf(1, 3, ArabicOcrPostProcess.REC_HEIGHT.toLong(), paddedWidth.toLong())
        ).use { tensor ->
            session.run(mapOf(session.inputNames.first() to tensor)).use { result ->
                val output = result[0] as OnnxTensor
                val shape = output.info.shape // [1, steps, classes]
                val steps = shape[1].toInt()
                val classes = shape[2].toInt()
                val values = FloatArray(steps * classes)
                output.floatBuffer.get(values)
                val (visual, confidence) = ArabicOcrPostProcess.ctcDecode(values, steps, classes, dictionary)
                val text = ArabicOcrPostProcess.toLogicalOrder(visual)
                if (text.isBlank()) return null
                return ArabicOcrPostProcess.RecognizedLine(box, text, confidence)
            }
        }
    }

    private companion object {
        const val TAG = "ArabicTextRecognizer"
        const val DET_MODEL = "ocr/ppocrv5_det.onnx"
        const val REC_MODEL = "ocr/ppocrv5_arabic_rec.onnx"
        const val DICTIONARY = "ocr/ppocrv5_arabic_dict.txt"
        const val THREADS = 2
        const val MAX_LINES = 120
        const val DEFAULT_TIMEOUT_MS = 15_000L
    }
}
