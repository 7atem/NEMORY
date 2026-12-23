package com.vaultbrain.feature.capture.coil

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import coil.ImageLoader
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.security.KeystoreManager
import com.vaultbrain.feature.capture.MediaVaultStorage
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Coil turns `file://` addresses into files before choosing a loader, which once skipped decryption. */
@RunWith(AndroidJUnit4::class)
class VaultMediaFetcherTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val storage = MediaVaultStorage(context, KeystoreManager(context))
    private val loader = ImageLoader.Builder(context)
        .components { add(VaultMediaFetcher.Factory(storage)) }
        .build()

    @After
    fun tearDown() = DecoySessionState.setDecoyMode(false)

    @Test
    fun encryptedPhotoIsShownFromTheAddressSavedWithTheItem() = runBlocking {
        val uri = storage.store(jpeg(), "jpg")

        val result = load(uri)

        assertTrue("$result", result is SuccessResult)
        assertEquals(40, (result as SuccessResult).drawable.intrinsicWidth)
        assertTrue(storage.delete(Uri.parse(uri)))
    }

    @Test
    fun encryptedPhotoIsNotShownInDecoyMode() = runBlocking {
        val uri = storage.store(jpeg(), "jpg")
        DecoySessionState.setDecoyMode(true)

        assertTrue(load(uri) is ErrorResult)

        DecoySessionState.setDecoyMode(false)
        assertTrue(storage.delete(Uri.parse(uri)))
    }

    @Test
    fun ordinaryFilesStillLoad() = runBlocking {
        val file = File(context.cacheDir, "plain.jpg").apply { writeBytes(jpeg()) }

        assertTrue(load(Uri.fromFile(file).toString()) is SuccessResult)

        file.delete()
        Unit
    }

    private suspend fun load(uri: String) =
        loader.execute(ImageRequest.Builder(context).data(uri).size(coil.size.Size.ORIGINAL).build())

    private fun jpeg(): ByteArray = ByteArrayOutputStream().also {
        Bitmap.createBitmap(40, 30, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.JPEG, 90, it)
    }.toByteArray()
}
