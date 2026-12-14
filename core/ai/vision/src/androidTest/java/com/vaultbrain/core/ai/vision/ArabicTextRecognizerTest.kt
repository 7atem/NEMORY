package com.vaultbrain.core.ai.vision

import android.graphics.BitmapFactory
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Runs the bundled PaddleOCR models on a rendered Arabic bill and checks reading order. */
@RunWith(AndroidJUnit4::class)
class ArabicTextRecognizerTest {

    @Test
    fun readsArabicLinesInReadingOrder() = runBlocking {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val bitmap = instrumentation.context.assets.open("arabic_ocr_sample.png").use(BitmapFactory::decodeStream)
        val recognizer = ArabicTextRecognizer(instrumentation.targetContext)

        val started = System.currentTimeMillis()
        val lines = recognizer.recognizeArabicLines(bitmap)
        Log.i("ArabicTextRecognizerTest", "lines=$lines in ${System.currentTimeMillis() - started} ms")

        assertTrue("got $lines", lines.any { it.contains("فاتورة كهرباء") })
        assertTrue("got $lines", lines.any { it.contains("المبلغ") })
        assertTrue("got $lines", lines.any { it.contains("وصفة طبية") })
        assertTrue("bill line first: $lines", lines.first().contains("فاتورة"))
    }
}
