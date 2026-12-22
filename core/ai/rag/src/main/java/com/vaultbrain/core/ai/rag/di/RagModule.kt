package com.vaultbrain.core.ai.rag.di

import com.vaultbrain.core.ai.rag.InsightCopy
import com.vaultbrain.core.ai.rag.ResourceInsightCopy
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent

@Module
@InstallIn(SingletonComponent::class)
object RagModule {
    @Provides
    fun provideClock(): () -> Long = { System.currentTimeMillis() }

    @Provides
    fun provideInsightCopy(copy: ResourceInsightCopy): InsightCopy = copy
}
