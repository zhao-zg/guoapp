package com.buliao.player

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.DecoderCounters
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import com.buliao.player.render.ExoRenderersFactory
import com.buliao.player.render.isDolbyVision
import com.buliao.player.surface.ImageReaderSurfaceHost
import com.buliao.player.surface.ProducerSurfaceHost
import com.buliao.player.surface.VideoSurfaceHost
import androidx.media3.exoplayer.source.MediaSource
import com.buliao.LoopbackHttp
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.roundToInt
@OptIn(UnstableApi::class)
internal class ExoPlayerHost(
    internal val id: Int,
    internal val context: Context,
    textures: TextureRegistry,
    private val handler: Handler,
    internal val software: Boolean,
    internal val lowMemory: Boolean,
    private val memoryConstrained: Boolean,
    private val bufferLevel: Int,
    val profile: PlaybackOutputProfile,
    useImageReader: Boolean,
    internal val outputState: (Int, Map<String, Any?>) -> Unit,
    internal val emit: (Int, MutableMap<String, Any?>) -> Unit,
) : Player.Listener {

    private val useSurfaceView = profile.surfaceView

    internal val surfaceHost: VideoSurfaceHost? =
        if (useSurfaceView) {
            null
        } else if (useImageReader && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ImageReaderSurfaceHost(
                textures = textures,
                handler = handler,
                onCropChanged = ::emitVideoCrop,
                onFrameDelivered = ::handleSurfaceFrameDelivered,
            )
        } else {
            ProducerSurfaceHost(
                textures = textures,
                onAvailable = ::handleSurfaceAvailable,
                onCleanup = ::handleSurfaceCleanup,
            )
        }
    val textureId: Long? = surfaceHost?.textureId
    internal val displayMetrics = context.resources.displayMetrics

    internal val bytesTransferred = AtomicLong(0L)
    internal var lastBytes = 0L
    internal var lastSpeedAt = SystemClock.elapsedRealtime()
    internal var lastSpeedBps = 0L

    private val transferListener = object : TransferListener {
        override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {}
        override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {}
        override fun onBytesTransferred(
            source: DataSource,
            dataSpec: DataSpec,
            isNetwork: Boolean,
            bytesTransferred: Int,
        ) {
            if (isNetwork && bytesTransferred > 0) {
                this@ExoPlayerHost.bytesTransferred.addAndGet(bytesTransferred.toLong())
            }
        }
        override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) {}
    }

    private val defaultSources = sourceFactory(emptyMap())

    internal val trackSelector = DefaultTrackSelector(context).apply {
        if (profile.tunnel) setParameters(buildUponParameters().setTunnelingEnabled(true))
    }

    internal val player: ExoPlayer
    private var activeSurface: Surface? = null
    private var needsSurface = true
    internal var disposed = false
    private var progressIntervalMs = DEFAULT_PROGRESS_INTERVAL_MS
    private var lastPositionMs = -1L
    private var lastBufferedMs = -1L
    private var lastDurationMs = -1L
    internal var lastVideoWidth = 0
    internal var lastVideoHeight = 0
    internal var lastVideoRotation = 0
    private var currentTag: String? = null
    private var nextTag: String? = null
    private var nextStartMs = 0L
    private var hasPlayableVideoTrack = false
    private var unsupportedVideoReported = false
    private var videoFrameObserved = false
    private var renderedCountersRef: DecoderCounters? = null
    private var renderedFramesBaseline = 0
    private var firstFrameWatchdogArmed = false

    private val firstFrameWatchdog = Runnable {
        firstFrameWatchdogArmed = false
        if (disposed ||
            videoFrameObserved ||
            !hasPlayableVideoTrack ||
            needsSurface ||
            !player.isPlaying ||
            player.playbackState != Player.STATE_READY
        ) {
            return@Runnable
        }
        if (hasNewRenderedFrame()) {
            videoFrameObserved = true
            return@Runnable
        }
        reportDolbyVisionFallback("no_first_frame")
        emit(id, mutableMapOf("type" to "error", "message" to "NO_VIDEO_FRAME_RENDERED"))
    }

    private val progressPoller = object : Runnable {
        override fun run() {
            if (disposed) return
            emitProgress(force = false)
            if (shouldPollProgress()) {
                handler.postDelayed(this, progressIntervalMs)
            }
        }
    }

    init {
        val renderersFactory = ExoRenderersFactory(
            context,
            profile,
            software,
            !software && !lowMemory && !memoryConstrained,
        )
        val level = if (lowMemory) minOf(bufferLevel, 2) else bufferLevel
        val slice = BufferLevels.index(level)
        val minBufferMs = if (lowMemory) 8_000 * level else BufferLevels.minBufferMs[slice]
        val maxBufferMs = if (lowMemory) 20_000 * level else BufferLevels.maxBufferMs[slice]
        val targetBufferBytes = when {
            lowMemory -> 12 * 1024 * 1024 * level
            memoryConstrained -> minOf(BufferLevels.targetBufferBytes[slice], BufferLevels.constrainedTargetBufferBytes)
            else -> BufferLevels.targetBufferBytes[slice]
        }
        val bufferForPlaybackMs = if (lowMemory) 500 else BufferLevels.bufferForPlaybackMs[slice]
        val bufferForRebufferMs = if (lowMemory) 1_500 else BufferLevels.bufferForRebufferMs[slice]
        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMsForStreaming(
                minBufferMs,
                maxBufferMs,
                bufferForPlaybackMs,
                bufferForRebufferMs,
            )
            .setTargetBufferBytes(targetBufferBytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBackBuffer(if (lowMemory) 5_000 else 10_000, true)
            .build()

        val builder = ExoPlayer.Builder(context, renderersFactory)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(defaultSources)
            .setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS)
            .setTrackSelector(trackSelector)
        player = builder.build()

        val initialSurface = surfaceHost?.surface
        if (initialSurface != null) {
            activeSurface = initialSurface
            player.setVideoSurface(initialSurface)
            needsSurface = false
        } else {
            needsSurface = true
        }
        player.addListener(this)
    }

    fun open(url: String, headers: Map<String, String>, startMs: Long, play: Boolean, tag: String?) {
        if (disposed) return
        resetVideoTrackState()
        surfaceHost?.resetCrop()
        lastPositionMs = -1L
        lastBufferedMs = -1L
        lastDurationMs = -1L
        lastVideoWidth = 0
        lastVideoHeight = 0
        lastVideoRotation = 0
        currentTag = tag
        nextTag = null
        nextStartMs = 0L
        player.setMediaSource(mediaSource(url, headers, tag), startMs)
        player.playWhenReady = play
        player.prepare()
        handler.removeCallbacks(stopIdle)
        emit(
            id,
            hashMapOf(
                "type" to "state",
                "playing" to play,
                "completed" to false,
                "buffering" to true,
                "positionMs" to startMs,
                "bufferedMs" to startMs,
                "durationMs" to 0L,
            ),
        )
        updateProgressPolling()
    }

    fun setNext(url: String, headers: Map<String, String>, tag: String?, startMs: Long) {
        if (disposed || player.mediaItemCount == 0) return
        nextTag = tag
        nextStartMs = startMs.coerceAtLeast(0L)
        val currentIndex = player.currentMediaItemIndex
        val nextIndex = currentIndex + 1
        while (player.mediaItemCount > nextIndex) {
            player.removeMediaItem(player.mediaItemCount - 1)
        }
        player.addMediaSource(mediaSource(url, headers, tag))
    }

    fun clearNext() {
        nextTag = null
        nextStartMs = 0L
        if (disposed || player.mediaItemCount <= 1) return
        val currentIndex = player.currentMediaItemIndex
        val nextIndex = currentIndex + 1
        while (player.mediaItemCount > nextIndex) {
            player.removeMediaItem(player.mediaItemCount - 1)
        }
    }

    fun advanceNext(play: Boolean): Boolean {
        if (disposed || !player.hasNextMediaItem()) return false
        val nextIndex = player.nextMediaItemIndex
        val startMs = nextStartMs
        nextStartMs = 0L
        nextTag = null
        if (startMs > 0L) {
            player.seekTo(nextIndex, startMs)
        } else {
            player.seekToNextMediaItem()
        }
        player.playWhenReady = play
        if (player.playbackState == Player.STATE_IDLE) {
            player.prepare()
        }
        emitProgress(force = true)
        updateProgressPolling()
        return true
    }

    fun play() {
        if (disposed) return
        val wasPlaying = player.isPlaying
        if (player.playbackState == Player.STATE_ENDED) {
            player.seekTo(0L)
        }
        player.playWhenReady = true
        player.play()
        if (wasPlaying == player.isPlaying) {
            emitProgress(force = true)
            updateProgressPolling()
        }
    }

    fun pause() {
        if (disposed) return
        val wasPlaying = player.isPlaying
        player.pause()
        if (wasPlaying == player.isPlaying) {
            emitProgress(force = true)
            updateProgressPolling()
        }
    }

    private val stopIdle = Runnable {
        if (!disposed && player.mediaItemCount == 0) player.stop()
    }

    fun stop(replacing: Boolean = false) {
        if (disposed) return
        handler.removeCallbacks(progressPoller)
        handler.removeCallbacks(stopIdle)
        resetVideoTrackState()
        val state = player.playbackState
        if (replacing && !lowMemory && (state == Player.STATE_READY || state == Player.STATE_BUFFERING)) {
            handler.postDelayed(stopIdle, 1_000L)
        } else {
            player.stop()
        }
        player.clearMediaItems()
        currentTag = null
        nextTag = null
        nextStartMs = 0L
        lastPositionMs = -1L
        lastBufferedMs = -1L
        lastDurationMs = -1L
        emit(
            id,
            hashMapOf(
                "type" to "state",
                "playing" to false,
                "completed" to false,
                "buffering" to false,
                "positionMs" to 0L,
                "bufferedMs" to 0L,
                "durationMs" to 0L,
            ),
        )
    }

    fun seek(positionMs: Long) {
        if (disposed) return
        player.seekTo(positionMs)
        emitProgress(force = true)
        updateProgressPolling()
    }

    fun setRate(rate: Float) {
        if (disposed) return
        player.playbackParameters = PlaybackParameters(rate)
        emit(id, hashMapOf("type" to "rate", "rate" to rate.toDouble()))
    }

    fun setVolume(volume: Float) {
        if (disposed) return
        player.volume = (volume / 100f).coerceIn(0f, 1f)
        emit(id, hashMapOf("type" to "volume", "volume" to volume.toDouble()))
    }

    fun setProgressInterval(intervalMs: Long) {
        if (disposed) return
        progressIntervalMs = intervalMs.coerceIn(MIN_PROGRESS_INTERVAL_MS, MAX_PROGRESS_INTERVAL_MS)
        updateProgressPolling()
    }

    fun attachSurface(surface: Surface) {
        if (disposed || !useSurfaceView || !surface.isValid) return
        if (activeSurface === surface) return
        activeSurface = surface
        needsSurface = false
        player.setVideoSurface(surface)
        updateFirstFrameWatchdog()
    }

    fun detachSurface(surface: Surface) {
        if (disposed || !useSurfaceView) return
        if (activeSurface !== surface) return
        cancelFirstFrameWatchdog()
        activeSurface = null
        needsSurface = true
        player.clearVideoSurface(surface)
    }

    private fun sourceFactory(
        headers: Map<String, String>,
        loopbackMp4: Boolean = false,
    ): DefaultMediaSourceFactory {
        var userAgent: String? = null
        val filtered = LinkedHashMap<String, String>()
        for ((key, value) in headers) {
            if (value.isEmpty()) continue
            if (key.equals("User-Agent", ignoreCase = true)) {
                userAgent = value
            } else {
                filtered[key] = value
            }
        }
        val http = if (loopbackMp4) {
            LoopbackHttp.factory(userAgent, filtered)
        } else {
            null
        } ?: DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(20_000)
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(filtered)
        val dataSources = DefaultDataSource.Factory(context, http)
            .setTransferListener(transferListener)
        return DefaultMediaSourceFactory(dataSources)
    }

    private fun mediaSource(url: String, headers: Map<String, String>, tag: String?): MediaSource {
        val uri = if (url.startsWith("/")) Uri.fromFile(File(url)) else Uri.parse(url)
        val builder = MediaItem.Builder().setUri(uri)
        if (!tag.isNullOrEmpty()) {
            builder.setMediaId(tag)
        }
        val loopbackMp4 = Build.VERSION.SDK_INT >= 34 && !lowMemory &&
            uri.scheme == "http" && uri.host == "127.0.0.1" &&
            uri.lastPathSegment?.endsWith(".mp4", ignoreCase = true) == true
        val sources = if (headers.isEmpty() && !loopbackMp4) {
            defaultSources
        } else {
            sourceFactory(headers, loopbackMp4)
        }
        return sources.createMediaSource(builder.build())
    }

    private fun shouldPollProgress(): Boolean {
        return !disposed && (player.isPlaying || player.playbackState == Player.STATE_BUFFERING)
    }

    private fun updateProgressPolling() {
        handler.removeCallbacks(progressPoller)
        if (shouldPollProgress()) {
            handler.postDelayed(progressPoller, progressIntervalMs)
        }
    }

    private fun hasNewRenderedFrame(): Boolean {
        if (surfaceHost?.tracksFrameDelivery == true) return false
        val counters = player.videoDecoderCounters ?: return false
        return if (counters === renderedCountersRef) {
            counters.renderedOutputBufferCount > renderedFramesBaseline
        } else {
            counters.renderedOutputBufferCount > 0
        }
    }

    private fun cancelFirstFrameWatchdog() {
        if (firstFrameWatchdogArmed) {
            handler.removeCallbacks(firstFrameWatchdog)
            firstFrameWatchdogArmed = false
        }
    }

    private fun resetVideoTrackState() {
        cancelFirstFrameWatchdog()
        hasPlayableVideoTrack = false
        unsupportedVideoReported = false
        videoFrameObserved = false
        val counters = player.videoDecoderCounters
        renderedCountersRef = counters
        renderedFramesBaseline = counters?.renderedOutputBufferCount ?: 0
    }

    private fun updateFirstFrameWatchdog() {
        if (disposed ||
            videoFrameObserved ||
            !hasPlayableVideoTrack ||
            needsSurface ||
            !player.isPlaying ||
            player.playbackState != Player.STATE_READY
        ) {
            cancelFirstFrameWatchdog()
            return
        }
        if (hasNewRenderedFrame()) {
            videoFrameObserved = true
            cancelFirstFrameWatchdog()
            return
        }
        if (!firstFrameWatchdogArmed) {
            firstFrameWatchdogArmed = true
            handler.postDelayed(firstFrameWatchdog, 4_000L)
        }
    }

    private fun isVideoTrackGroup(group: Tracks.Group): Boolean {
        if (group.type != C.TRACK_TYPE_VIDEO) return false
        for (i in 0 until group.length) {
            val mime = group.getTrackFormat(i).sampleMimeType
            if (mime == null || !mime.startsWith("image/")) return true
        }
        return false
    }

    private fun emitProgress(force: Boolean) {
        if (disposed) return
        if (!videoFrameObserved && hasPlayableVideoTrack && hasNewRenderedFrame()) {
            videoFrameObserved = true
            cancelFirstFrameWatchdog()
        }
        val positionMs = player.currentPosition.coerceAtLeast(0L)
        val bufferedMs = player.bufferedPosition.coerceAtLeast(positionMs)
        val rawDuration = player.duration
        val durationMs = if (rawDuration != C.TIME_UNSET && rawDuration >= 0L) rawDuration else 0L
        if (!force &&
            positionMs == lastPositionMs &&
            bufferedMs == lastBufferedMs &&
            durationMs == lastDurationMs
        ) {
            return
        }
        lastPositionMs = positionMs
        lastBufferedMs = bufferedMs
        lastDurationMs = durationMs
        emit(
            id,
            hashMapOf(
                "type" to "progress",
                "positionMs" to positionMs,
                "bufferedMs" to bufferedMs,
                "durationMs" to durationMs,
            ),
        )
    }

    private fun emitVideoCrop(left: Double, top: Double, right: Double, bottom: Double) {
        if (disposed) return
        emit(
            id,
            hashMapOf(
                "type" to "videoCrop",
                "left" to left,
                "top" to top,
                "right" to right,
                "bottom" to bottom,
            ),
        )
    }

    private fun sendVideoSize(width: Int, height: Int, rotation: Int) {
        emit(
            id,
            hashMapOf(
                "type" to "videoSize",
                "width" to width,
                "height" to height,
                "rotation" to rotation,
            ),
        )
    }

    private fun sendPreopenLayout(tracks: Tracks) {
        if (player.playWhenReady || lastVideoWidth != 0) return
        val selected = tracks.groups.singleOrNull { it.type == C.TRACK_TYPE_VIDEO && it.isSelected } ?: return
        if (selected.length != 1) return
        val format = selected.getTrackFormat(0)
        if (format.width <= 0 || format.height <= 0 || format.rotationDegrees != 0 ||
            format.pixelWidthHeightRatio != 1f || format.sampleMimeType?.startsWith("video/") != true
        ) return
        sendVideoSize(format.width, format.height, 0)
    }

    override fun onPlaybackStateChanged(playbackState: Int) {
        if (disposed) return
        val buffering = playbackState == Player.STATE_BUFFERING
        val completed = playbackState == Player.STATE_ENDED && player.mediaItemCount > 0
        emitProgress(force = true)
        emit(
            id,
            hashMapOf(
                "type" to "playbackState",
                "buffering" to buffering,
                "completed" to completed,
                "playing" to player.isPlaying,
            ),
        )
        updateProgressPolling()
        updateFirstFrameWatchdog()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (disposed) return
        emit(id, hashMapOf("type" to "playing", "playing" to isPlaying))
        emitProgress(force = true)
        updateProgressPolling()
        updateFirstFrameWatchdog()
    }

    override fun onRenderedFirstFrame() {
        if (disposed || surfaceHost?.tracksFrameDelivery == true) return
        videoFrameObserved = true
        cancelFirstFrameWatchdog()
        emitOutputState("firstFrame")
    }

    private fun handleSurfaceFrameDelivered() {
        if (disposed) return
        videoFrameObserved = true
        cancelFirstFrameWatchdog()
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) {
        emitVideoSize(videoSize)
    }

    override fun onTracksChanged(tracks: Tracks) {
        if (disposed) return
        var hasAnyVideo = false
        var hasPlayableVideo = false
        var hasAudio = false
        val unsupportedVideoCodecs = LinkedHashSet<String>()
        for (group in tracks.groups) {
            when (group.type) {
                C.TRACK_TYPE_VIDEO -> {
                    if (!isVideoTrackGroup(group)) continue
                    hasAnyVideo = true
                    if (group.isSelected || group.isSupported(true)) {
                        hasPlayableVideo = true
                    } else {
                        for (i in 0 until group.length) {
                            group.getTrackFormat(i).sampleMimeType
                                ?.takeIf { it.isNotEmpty() }
                                ?.let { unsupportedVideoCodecs.add(it) }
                        }
                    }
                }
                C.TRACK_TYPE_AUDIO -> {
                    if (group.isSelected || group.isSupported(true)) {
                        hasAudio = true
                    }
                }
            }
        }
        hasPlayableVideoTrack = hasPlayableVideo
        if (hasAnyVideo && !hasPlayableVideo) {
            cancelFirstFrameWatchdog()
            if (!unsupportedVideoReported) {
                unsupportedVideoReported = true
                val detail = if (unsupportedVideoCodecs.isEmpty()) {
                    "UNSUPPORTED_VIDEO_TRACK"
                } else {
                    "UNSUPPORTED_VIDEO_TRACK: ${unsupportedVideoCodecs.joinToString(",")}"
                }
                if (unsupportedVideoCodecs.any { it == MimeTypes.VIDEO_DOLBY_VISION }) {
                    emit(
                        id,
                        hashMapOf(
                            "type" to "outputFallback",
                            "kind" to "dolbyVision",
                            "reason" to "unsupported_track",
                        ),
                    )
                }
                emit(id, hashMapOf("type" to "error", "message" to detail))
            }
            return
        }
        emit(
            id,
            hashMapOf(
                "type" to "tracks",
                "hasVideo" to hasPlayableVideo,
                "hasAudio" to hasAudio,
            ),
        )
        emitTrackInfo(tracks)
        val size = player.videoSize
        if (size.width > 0 && size.height > 0) emitVideoSize(size)
        else if (hasPlayableVideo) sendPreopenLayout(tracks)
        emitOutputState("tracks")
        updateFirstFrameWatchdog()
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        if (disposed || mediaItem == null) return
        val nextItemTag = mediaItem.mediaId
        if (nextItemTag.isNotEmpty() && nextItemTag != currentTag &&
            (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO ||
                reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK)
        ) {
            var autoSeekMs = 0L
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                if (nextTag == nextItemTag && nextStartMs > 0L) {
                    autoSeekMs = nextStartMs
                }
                nextTag = null
                nextStartMs = 0L
            } else if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK &&
                nextTag == nextItemTag
            ) {
                nextTag = null
                nextStartMs = 0L
            }
            currentTag = nextItemTag
            resetVideoTrackState()
            surfaceHost?.resetCrop()
            val currentIndex = player.currentMediaItemIndex
            if (currentIndex > 0) {
                player.removeMediaItems(0, currentIndex)
            }
            if (autoSeekMs > 0L) {
                val duration = player.duration
                if (duration == C.TIME_UNSET || autoSeekMs < duration - 5_000L) {
                    player.seekTo(autoSeekMs)
                }
            }
            lastPositionMs = -1L
            lastBufferedMs = -1L
            lastDurationMs = -1L
            emit(
                id,
                hashMapOf(
                    "type" to "transition",
                    "tag" to nextItemTag,
                    "auto" to (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO),
                ),
            )
            emitProgress(force = true)
            updateProgressPolling()
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        if (disposed) return
        if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) {
            player.seekToDefaultPosition()
            player.prepare()
            return
        }
        val detail = buildString {
            append(error.errorCodeName)
            error.message?.takeIf { it.isNotEmpty() }?.let {
                append(": ")
                append(it)
            }
            error.cause?.message?.takeIf { it.isNotEmpty() }?.let {
                append(" (")
                append(it)
                append(')')
            }
        }
        emit(id, hashMapOf("type" to "error", "message" to detail))
    }

    private fun handleSurfaceAvailable() {
        if (disposed || !needsSurface) return
        val surface = surfaceHost?.surface ?: return
        activeSurface = surface
        player.setVideoSurface(surface)
        needsSurface = false
        updateFirstFrameWatchdog()
    }

    private fun handleSurfaceCleanup() {
        if (disposed) return
        cancelFirstFrameWatchdog()
        val surface = activeSurface
        activeSurface = null
        if (surface != null) {
            player.clearVideoSurface(surface)
        } else {
            player.clearVideoSurface()
        }
        needsSurface = true
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        handler.removeCallbacks(progressPoller)
        handler.removeCallbacks(stopIdle)
        cancelFirstFrameWatchdog()
        player.removeListener(this)
        activeSurface = null
        player.clearVideoSurface()
        player.release()
        surfaceHost?.release()
    }
}
