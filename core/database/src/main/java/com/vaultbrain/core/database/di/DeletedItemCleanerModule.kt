package com.vaultbrain.core.database.di

import com.vaultbrain.core.database.repository.DeletedItemCleaner
import dagger.Module
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import dagger.multibindings.Multibinds

/** Feature modules contribute their own cleaners with `@IntoSet`. */
@Module
@InstallIn(SingletonComponent::class)
interface DeletedItemCleanerModule {
    @Multibinds
    fun deletedItemCleaners(): Set<@JvmSuppressWildcards DeletedItemCleaner>
}
