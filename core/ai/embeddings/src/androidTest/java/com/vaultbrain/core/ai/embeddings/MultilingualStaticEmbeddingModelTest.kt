package com.vaultbrain.core.ai.embeddings

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Loads the packaged multilingual table from the APK and checks an Arabic query on the device. */
@RunWith(AndroidJUnit4::class)
class MultilingualStaticEmbeddingModelTest {

    @Test
    fun loadsFromAssetsAndMatchesArabicQueries() = runBlocking {
        val model = MultilingualStaticEmbeddingModel(InstrumentationRegistry.getInstrumentation().targetContext)
        assertTrue(model.isAvailable())
        val loadStart = System.nanoTime()
        model.encode("warm up")
        val loadMs = (System.nanoTime() - loadStart) / 1_000_000
        assertTrue(model.isAvailable())

        val bill = model.encode("فاتورة هيئة كهرباء ومياه دبي لشهر نوفمبر، المبلغ المستحق 240 درهم")
        val rx = model.encode("Prescription: Amoxicillin 500 mg, three times daily, Aster Pharmacy")
        val encodeStart = System.nanoTime()
        val query = model.encode("electricity bill")
        val encodeUs = (System.nanoTime() - encodeStart) / 1_000
        Log.i("MultilingualEmbedding", "load=${loadMs}ms encode=${encodeUs}us")

        assertEquals(MultilingualStaticEmbeddingModel.DIMENSION, query.size)
        fun dot(a: FloatArray, b: FloatArray) = a.indices.sumOf { (a[it] * b[it]).toDouble() }
        assertTrue(dot(query, bill) > dot(query, rx))
    }
}
