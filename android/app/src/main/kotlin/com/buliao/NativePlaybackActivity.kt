package com.buliao

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import com.buliao.player.BufferLevels
import com.buliao.player.render.ExoRenderersFactory
import com.buliao.player.OutputPolicy
import com.buliao.player.PlaybackOutputProfile
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import java.io.File
import java.util.concurrent.Executors

@OptIn(UnstableApi::class)
class NativePlaybackActivity : Activity(), Player.Listener {

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"
        const val EXTRA_POSITION_MS = "positionMs"
        const val EXTRA_BUFFER_LEVEL = "bufferLevel"
        const val EXTRA_TUNNEL = "tunnel"
        const val EXTRA_DOLBY_VISION = "dolbyVisionPolicy"
        const val EXTRA_AUDIO_PASSTHROUGH = "audioPassthrough"
        const val EXTRA_HEADERS = "headers"
        const val EXTRA_NEXT_URL = "nextUrl"
        const val EXTRA_NEXT_TITLE = "nextTitle"
        const val EXTRA_NEXT_HEADERS = "nextHeaders"

        const val RESULT_POSITION_MS = "positionMs"
        const val RESULT_DURATION_MS = "durationMs"
        const val RESULT_COMPLETED = "completed"
        const val RESULT_EPISODE_OFFSET = "episodeOffset"

        private const val STEP_MS = 10_000L
        private const val LONG_STEP_MS = 60_000L
        private const val STATUS_HIDE_MS = 2_500L
        private const val PREFETCH_BYTES = 16L * 1024 * 1024
        private const val PREFETCH_DELAY_MS = 10_000L
        private const val PREFETCH_BLOCK = 64 * 1024
    }

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var surfaceView: SurfaceView
    private lateinit var overlayView: LinearLayout
    private lateinit var titleView: TextView
    private lateinit var statusView: TextView
    private var player: ExoPlayer? = null
    private var errorMessage: String? = null
    private var nextTitle = ""
    private var prefetchUrl = ""
    private var prefetchHeaders: Map<String, String> = emptyMap()
    private var prefetching = false
    private var closed = false

    private val executor = Executors.newSingleThreadExecutor()

    private val httpFactory = DefaultHttpDataSource.Factory()
        .setAllowCrossProtocolRedirects(true)
        .setConnectTimeoutMs(15_000)
        .setReadTimeoutMs(20_000)

    private val requestPrefetch = Runnable { openPrefetch() }

    private val hideStatus = Runnable {
        overlayView.visibility = View.INVISIBLE
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        applyImmersiveMode()
        setContentView(buildContent())
        open(intent)
    }

    @Suppress("DEPRECATION")
    private fun applyImmersiveMode() {
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            )
    }

    private fun dp(value: Float): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value,
        resources.displayMetrics,
    ).toInt()

    private fun buildContent(): View {
        surfaceView = SurfaceView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        titleView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            maxLines = 1
            visibility = View.GONE
        }
        statusView = TextView(this).apply {
            setTextColor(Color.parseColor("#CCFFFFFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setShadowLayer(4f, 0f, 2f, Color.BLACK)
        }
        overlayView = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.BOTTOM or Gravity.START
            setPadding(dp(48f), dp(24f), dp(48f), dp(36f))
            setBackgroundColor(Color.parseColor("#66000000"))
            visibility = View.INVISIBLE
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
            addView(titleView)
            addView(statusView)
        }
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(surfaceView)
            addView(overlayView)
        }
        return root
    }

    private fun open(intent: Intent?) {
        val url = intent?.getStringExtra(EXTRA_URL).orEmpty()
        if (url.isEmpty()) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        titleView.text = intent?.getStringExtra(EXTRA_TITLE).orEmpty()
        titleView.visibility = if (titleView.text.isNullOrEmpty()) View.GONE else View.VISIBLE
        val startMs = (intent?.getLongExtra(EXTRA_POSITION_MS, 0L) ?: 0L).coerceAtLeast(0L)
        val bufferLevel = (intent?.getIntExtra(EXTRA_BUFFER_LEVEL, 3) ?: 3).coerceIn(1, 5)
        val tunnel = intent?.getBooleanExtra(EXTRA_TUNNEL, false) == true
        val profile = PlaybackOutputProfile(
            dolbyVision = OutputPolicy.fromWire(intent?.getStringExtra(EXTRA_DOLBY_VISION)),
            audioPassthrough = OutputPolicy.fromWire(intent?.getStringExtra(EXTRA_AUDIO_PASSTHROUGH)),
            tunnel = tunnel,
            surfaceView = true,
        )
        val headers = readHeaders(intent?.getBundleExtra(EXTRA_HEADERS))
        nextTitle = intent?.getStringExtra(EXTRA_NEXT_TITLE).orEmpty()
        prefetchUrl = intent?.getStringExtra(EXTRA_NEXT_URL).orEmpty()
        prefetchHeaders = readHeaders(intent?.getBundleExtra(EXTRA_NEXT_HEADERS))
        prefetching = false
        handler.removeCallbacks(requestPrefetch)
        applyHeaders(headers)
        val current = player ?: createPlayer(bufferLevel, tunnel, profile).also { player = it }
        current.setMediaItem(mediaItem(url))
        if (prefetchUrl.isNotEmpty() && prefetchUrl != url) {
            current.addMediaItem(mediaItem(prefetchUrl))
        } else {
            prefetchUrl = ""
        }
        current.seekTo(startMs)
        current.playWhenReady = true
        current.prepare()
        revealStatus()
        if (prefetchUrl.isNotEmpty()) {
            handler.postDelayed(requestPrefetch, PREFETCH_DELAY_MS)
        }
    }

    private fun readHeaders(bundle: Bundle?): Map<String, String> {
        if (bundle == null) return emptyMap()
        val headers = LinkedHashMap<String, String>()
        bundle.keySet().forEach { key ->
            bundle.getString(key)?.takeIf { it.isNotEmpty() }?.let { headers[key] = it }
        }
        return headers
    }

    private fun mediaItem(url: String): MediaItem {
        val uri = if (url.startsWith("/")) Uri.fromFile(File(url)) else Uri.parse(url)
        return MediaItem.Builder().setUri(uri).build()
    }

    private fun createPlayer(
        bufferLevel: Int,
        tunnel: Boolean,
        profile: PlaybackOutputProfile,
    ): ExoPlayer {
        val lowRam = (getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.isLowRamDevice == true
        val renderers = ExoRenderersFactory(this, profile, false, !lowRam)
        val slice = BufferLevels.index(bufferLevel)
        val targetBufferBytes = if (lowRam) {
            minOf(BufferLevels.targetBufferBytes[slice], BufferLevels.constrainedTargetBufferBytes)
        } else {
            BufferLevels.targetBufferBytes[slice]
        }
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMsForStreaming(
                BufferLevels.minBufferMs[slice],
                BufferLevels.maxBufferMs[slice],
                BufferLevels.bufferForPlaybackMs[slice],
                BufferLevels.bufferForRebufferMs[slice],
            )
            .setTargetBufferBytes(targetBufferBytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        val builder = ExoPlayer.Builder(this, renderers)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(
                DefaultMediaSourceFactory(
                    CacheDataSource.Factory()
                        .setCache(NativePlaybackCache.get(this))
                        .setUpstreamDataSourceFactory(
                            DefaultDataSource.Factory(this, httpFactory),
                        )
                        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR),
                ),
            )
            .setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS)
        if (tunnel) {
            builder.setTrackSelector(
                DefaultTrackSelector(this).apply {
                    setParameters(buildUponParameters().setTunnelingEnabled(true))
                },
            )
        }
        val player = builder.build()
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        player.setHandleAudioBecomingNoisy(true)
        player.setVideoSurfaceView(surfaceView)
        player.addListener(this)
        return player
    }

    private fun openPrefetch() {
        val url = prefetchUrl
        if (closed || prefetching || url.isEmpty() || url.startsWith("/")) return
        prefetching = true
        val headers = prefetchHeaders
        val http = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(20_000)
        val properties = LinkedHashMap<String, String>()
        headers.forEach { (key, value) ->
            if (key.equals("User-Agent", ignoreCase = true)) {
                http.setUserAgent(value)
            } else {
                properties[key] = value
            }
        }
        if (properties.isNotEmpty()) http.setDefaultRequestProperties(properties)
        val factory = CacheDataSource.Factory()
            .setCache(NativePlaybackCache.get(this))
            .setUpstreamDataSourceFactory(DefaultDataSource.Factory(this, http))
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        executor.execute {
            val source = factory.createDataSource()
            try {
                source.open(DataSpec(Uri.parse(url)))
                val buffer = ByteArray(PREFETCH_BLOCK)
                var total = 0L
                while (!closed && total < PREFETCH_BYTES) {
                    val read = source.read(buffer, 0, buffer.size)
                    if (read == -1) break
                    total += read
                }
            } catch (_: Exception) {
            } finally {
                runCatching { source.close() }
            }
        }
    }

    private fun applyHeaders(headers: Map<String, String>) {
        if (headers.isEmpty()) return
        val properties = LinkedHashMap<String, String>()
        headers.forEach { (key, value) ->
            if (key.equals("User-Agent", ignoreCase = true)) {
                httpFactory.setUserAgent(value)
            } else {
                properties[key] = value
            }
        }
        if (properties.isNotEmpty()) httpFactory.setDefaultRequestProperties(properties)
    }

    private fun revealStatus() {
        updateStatus()
        overlayView.visibility = View.VISIBLE
        handler.removeCallbacks(hideStatus)
        if (errorMessage == null) handler.postDelayed(hideStatus, STATUS_HIDE_MS)
    }

    private fun updateStatus() {
        val player = this.player ?: return
        val error = errorMessage
        val state = when {
            error != null -> error
            player.playbackState == Player.STATE_BUFFERING -> "缓冲中"
            player.playbackState == Player.STATE_ENDED -> "播放结束"
            player.isPlaying -> "播放中"
            else -> "已暂停"
        }
        val duration = player.duration.coerceAtLeast(0L)
        statusView.text = "${format(player.currentPosition)} / ${format(duration)}    $state"
    }

    private fun format(ms: Long): String {
        val total = (ms.coerceAtLeast(0L) / 1000L)
        val hours = total / 3600L
        val minutes = (total % 3600L) / 60L
        val seconds = total % 60L
        return if (hours > 0) {
            "%d:%02d:%02d".format(hours, minutes, seconds)
        } else {
            "%02d:%02d".format(minutes, seconds)
        }
    }

    private fun togglePlayback() {
        val player = this.player ?: return
        if (player.playbackState == Player.STATE_ENDED) {
            player.seekTo(0L)
            player.play()
        } else if (player.isPlaying) {
            player.pause()
        } else {
            player.play()
        }
        revealStatus()
    }

    private fun seekBy(deltaMs: Long) {
        val player = this.player ?: return
        val duration = player.duration
        val upper = if (duration > 0) duration else Long.MAX_VALUE
        player.seekTo((player.currentPosition + deltaMs).coerceIn(0L, upper))
        revealStatus()
    }

    private fun finishWithResult() {
        if (isFinishing) return
        val player = this.player
        val data = Intent().apply {
            putExtra(RESULT_POSITION_MS, player?.currentPosition ?: 0L)
            putExtra(RESULT_DURATION_MS, player?.duration?.coerceAtLeast(0L) ?: 0L)
            putExtra(RESULT_COMPLETED, player?.playbackState == Player.STATE_ENDED)
            putExtra(RESULT_EPISODE_OFFSET, player?.currentMediaItemIndex ?: 0)
        }
        setResult(RESULT_OK, data)
        finish()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_BACK -> {
                    finishWithResult()
                    return true
                }
                KeyEvent.KEYCODE_DPAD_CENTER,
                KeyEvent.KEYCODE_ENTER,
                KeyEvent.KEYCODE_NUMPAD_ENTER,
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                    togglePlayback()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_PLAY -> {
                    player?.play()
                    revealStatus()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                    player?.pause()
                    revealStatus()
                    return true
                }
                KeyEvent.KEYCODE_DPAD_LEFT,
                KeyEvent.KEYCODE_MEDIA_REWIND -> {
                    seekBy(-STEP_MS)
                    return true
                }
                KeyEvent.KEYCODE_DPAD_RIGHT,
                KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                    seekBy(STEP_MS)
                    return true
                }
                KeyEvent.KEYCODE_DPAD_UP -> {
                    seekBy(LONG_STEP_MS)
                    return true
                }
                KeyEvent.KEYCODE_DPAD_DOWN -> {
                    seekBy(-LONG_STEP_MS)
                    return true
                }
            }
        } else if (event.action == KeyEvent.ACTION_UP) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK) return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        revealStatus()
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        revealStatus()
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        val index = player?.currentMediaItemIndex ?: 0
        if (index > 0 && nextTitle.isNotEmpty()) {
            titleView.text = nextTitle
            titleView.visibility = View.VISIBLE
        }
        errorMessage = null
        revealStatus()
    }

    override fun onPlayerError(error: PlaybackException) {
        errorMessage = "播放失败：${error.errorCodeName}，按返回键退出"
        revealStatus()
    }

    override fun onPause() {
        super.onPause()
        if (player?.isPlaying == true) player?.pause()
    }

    override fun onDestroy() {
        closed = true
        handler.removeCallbacksAndMessages(null)
        executor.shutdownNow()
        player?.removeListener(this)
        player?.release()
        player = null
        super.onDestroy()
    }
}
