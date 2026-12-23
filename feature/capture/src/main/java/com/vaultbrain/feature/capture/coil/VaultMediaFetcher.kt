package com.vaultbrain.feature.capture.coil

import android.net.Uri
import coil.ImageLoader
import coil.decode.DataSource
import coil.decode.ImageSource
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.request.Options
import com.vaultbrain.feature.capture.MediaVaultStorage
import okio.buffer
import okio.source
import java.io.File

class VaultMediaFetcher(
    private val options: Options,
    private val uri: Uri,
    private val mediaVaultStorage: MediaVaultStorage
) : Fetcher {

    override suspend fun fetch(): FetchResult? {
        val inputStream = mediaVaultStorage.openInputStream(uri) ?: return null
        return SourceResult(
            source = ImageSource(inputStream.source().buffer(), options.context),
            mimeType = mediaVaultStorage.mimeType(uri),
            dataSource = DataSource.DISK
        )
    }

    /**
     * Registered for [File], not [Uri]: Coil turns every `file://` address into a file before it
     * chooses a fetcher, so a Uri factory is never asked and the encrypted bytes fail to decode.
     */
    class Factory(
        private val mediaVaultStorage: MediaVaultStorage
    ) : Fetcher.Factory<File> {
        override fun create(data: File, options: Options, imageLoader: ImageLoader): Fetcher? {
            val uri = Uri.fromFile(data)
            return if (mediaVaultStorage.isVaultMedia(uri)) VaultMediaFetcher(options, uri, mediaVaultStorage) else null
        }
    }
}
