package com.guoapp

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import java.io.File

@OptIn(UnstableApi::class)
object NativePlaybackCache {

    private const val MAX_BYTES = 256L * 1024 * 1024
    private const val DIRECTORY = "native-playback"

    private var cache: SimpleCache? = null

    fun get(context: Context): SimpleCache {
        cache?.let { return it }
        val directory = File(context.applicationContext.cacheDir, DIRECTORY)
        val created = SimpleCache(
            directory,
            LeastRecentlyUsedCacheEvictor(MAX_BYTES),
            StandaloneDatabaseProvider(context.applicationContext),
        )
        cache = created
        return created
    }
}
