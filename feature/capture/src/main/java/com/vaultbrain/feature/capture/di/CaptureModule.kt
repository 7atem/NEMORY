package com.vaultbrain.feature.capture.di

import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions


import com.vaultbrain.core.common.media.VaultMediaStore
import com.vaultbrain.core.database.repository.DeletedItemCleaner
import com.vaultbrain.feature.capture.CapturedContentCleaner
import com.vaultbrain.feature.capture.MediaVaultStorage
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import dagger.multibindings.IntoSet
import javax.inject.Named
import javax.inject.Singleton

@Module
@InstallIn(SingletonComponent::class)
object CaptureModule {

    @Provides
    @Singleton
    fun provideLatinTextRecognizer(): TextRecognizer {
        return TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    @Provides
    @IntoSet
    fun provideCapturedContentCleaner(cleaner: CapturedContentCleaner): DeletedItemCleaner = cleaner

    @Provides
    fun provideVaultMediaStore(storage: MediaVaultStorage): VaultMediaStore = storage
}
