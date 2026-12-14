package com.guoapp.player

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
import com.guoapp.player.render.ExoRenderersFactory
import com.guoapp.player.render.isDolbyVision
import com.guoapp.player.surface.ImageReaderSurfaceHost
import com.guoapp.player.surface.ProducerSurfaceHost
import com.guoapp.player.surface.VideoSurfaceHost
import io.flutter.view.TextureRegistry
import java.io.File
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.roundToInt
@OptIn(UnstableApi::class)
internal class ExoPlayerHost(
    private val id: Int,
    private val context: Context,
    textures: TextureRegistry,
    private val handler: Handler,
    private val software: Boolean,
    private val lowMemory: Boolean,
    private val memoryConstrained: Boolean,
    private val bufferLevel: Int,
    val profile: PlaybackOutputProfile,
    useImageReader: Boolean,
    private val outputState: (Int, Map<String, Any?>) -> Unit,
    private val emit: (Int, MutableMap<String, Any?>) -> Unit,
) : Player.Listener {

    private val useSurfaceView = profile.surfaceView

    private val surfaceHost: VideoSurfaceHost? =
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
    private val displayMetrics = context.resources.displayMetrics

    private val bytesTransferred = AtomicLong(0L)
    private var lastBytes = 0L
    private var lastSpeedAt = SystemClock.elapsedRealtime()
    private var lastSpeedBps = 0L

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

    private val httpFactory = DefaultHttpDataSource.Factory()
        .setAllowCrossProtocolRedirects(true)
        .setConnectTimeoutMs(15_000)
        .setReadTimeoutMs(20_000)
        .setTransferListener(transferListener)

    private val dataSourceFactory = DefaultDataSource.Factory(context, httpFactory)
        .setTransferListener(transferListener)

    private val trackSelector = DefaultTrackSelector(context).apply {
        if (profile.tunnel) setParameters(buildUponParameters().setTunnelingEnabled(true))
    }

    private val player: ExoPlayer
    private var activeSurface: Surface? = null
    private var needsSurface = true
    private var disposed = false
    private var progressIntervalMs = DEFAULT_PROGRESS_INTERVAL_MS
    private var lastPositionMs = -1L
    private var lastBufferedMs = -1L
    private var lastDurationMs = -1L
    private var lastVideoWidth = 0
    private var lastVideoHeight = 0
    private var lastVideoRotation = 0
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
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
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
        applyHeaders(headers)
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
        val item = buildMediaItem(url, tag)
        player.setMediaItem(item, startMs)
        player.playWhenReady = play
        player.prepare()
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
        applyHeaders(headers)
        nextTag = tag
        nextStartMs = startMs.coerceAtLeast(0L)
        val currentIndex = player.currentMediaItemIndex
        val nextIndex = currentIndex + 1
        while (player.mediaItemCount > nextIndex) {
            player.removeMediaItem(player.mediaItemCount - 1)
        }
        player.addMediaItem(buildMediaItem(url, tag))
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

    fun stop() {
        if (disposed) return
        handler.removeCallbacks(progressPoller)
        resetVideoTrackState()
        player.stop()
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

    fun networkSpeed(): Long {
        val now = SystemClock.elapsedRealtime()
        val total = bytesTransferred.get()
        val elapsed = now - lastSpeedAt
        if (elapsed >= 250L) {
            val delta = (total - lastBytes).coerceAtLeast(0L)
            lastSpeedBps = delta * 1000L / elapsed
            lastBytes = total
            lastSpeedAt = now
        }
        return lastSpeedBps
    }

    fun diagnostics(): Map<String, Any?> {
        val video = player.videoFormat
        val audio = player.audioFormat
        val decoder = player.videoDecoderCounters
        val colorInfo = video?.colorInfo
        val capabilities = DeviceOutputCapabilities.snapshot(context)
        return mapOf(
            "backend" to "exoplayer",
            "software" to software,
            "lowMemory" to lowMemory,
            "videoCodec" to (video?.sampleMimeType ?: "none"),
            "audioCodec" to (audio?.sampleMimeType ?: "none"),
            "fps" to (video?.frameRate?.takeIf { it > 0f }?.toDouble() ?: 0.0),
            "width" to lastVideoWidth,
            "height" to lastVideoHeight,
            "droppedFrames" to (decoder?.droppedBufferCount ?: 0),
            "renderedFrames" to (decoder?.renderedOutputBufferCount ?: 0),
            "colorTransfer" to (colorInfo?.colorTransfer ?: 0),
            "colorSpace" to (colorInfo?.colorSpace ?: 0),
            "colorRange" to (colorInfo?.colorRange ?: 0),
            "isHdr" to (colorInfo?.colorTransfer == androidx.media3.common.C.COLOR_TRANSFER_ST2084 ||
                        colorInfo?.colorTransfer == androidx.media3.common.C.COLOR_TRANSFER_HLG),
            "dolbyVisionType" to if (video?.isDolbyVision() == true) 1 else 0,
            "dolbyVisionPolicy" to profile.dolbyVision.name,
            "dolbyVisionApplied" to (video?.isDolbyVision() == true),
            "audioPassthroughPolicy" to profile.audioPassthrough.name,
            "audioMode" to if (audio?.isPassthroughAudio() == true) "passthrough" else "pcm",
            "displayDolbyVision" to capabilities.displayDolbyVision,
            "codecDolbyVision" to capabilities.codecDolbyVision,
            "maxChannelCount" to capabilities.maxChannelCount,
            "tunnelActive" to profile.tunnel,
            "surfaceView" to profile.surfaceView,
        )
    }

    fun requiresRestart(next: PlaybackOutputProfile): Boolean =
        next.dolbyVision != profile.dolbyVision ||
        next.audioPassthrough != profile.audioPassthrough ||
        next.tunnel != profile.tunnel ||
        next.surfaceView != profile.surfaceView ||
        next.maxTextureHeight != profile.maxTextureHeight

    private fun reportDolbyVisionFallback(reason: String) {
        if (profile.dolbyVision != OutputPolicy.FORCE_ON) return
        if (player.videoFormat?.isDolbyVision() != true) return
        emit(
            id,
            hashMapOf(
                "type" to "outputFallback",
                "kind" to "dolbyVision",
                "reason" to reason,
            ),
        )
    }

    fun emitOutputState(reason: String) {        if (disposed) return
        val video = player.videoFormat
        val audio = player.audioFormat
        outputState(
            id,
            mapOf(
                "reason" to reason,
                "dolbyVisionPolicy" to profile.dolbyVision.name,
                "dolbyVisionApplied" to (video?.isDolbyVision() == true),
                "audioPassthroughPolicy" to profile.audioPassthrough.name,
                "audioMode" to if (audio?.isPassthroughAudio() == true) "passthrough" else "pcm",
                "audioCodec" to (audio?.sampleMimeType ?: ""),
            ),
        )
    }

    fun getTracksInfo(): Map<String, Any?> {
        val tracks = player.currentTracks
        return buildTrackInfo(tracks)
    }

    fun setAudioTrack(index: Int) {
        if (disposed) return
        val tracks = player.currentTracks
        val audioGroup = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_AUDIO }
        if (audioGroup == null || audioGroup.length == 0) return
        if (index < 0 || index >= audioGroup.length) return
        val format = audioGroup.getTrackFormat(index)
        val language = format.language ?: ""
        trackSelector.setParameters(
            trackSelector.buildUponParameters()
                .setPreferredAudioLanguage(language),
        )
        emit(id, hashMapOf("type" to "audioTrack", "index" to index, "language" to language))
    }

    fun setSubtitleTrack(index: Int) {
        if (disposed) return
        val tracks = player.currentTracks
        val textGroup = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT }
        if (textGroup == null || textGroup.length == 0) return
        if (index < 0) {
            trackSelector.setParameters(
                trackSelector.buildUponParameters()
                    .setPreferredTextLanguage("__none__"),
            )
            emit(id, hashMapOf("type" to "subtitleTrack", "index" to -1, "language" to ""))
            return
        }
        if (index >= textGroup.length) return
        val format = textGroup.getTrackFormat(index)
        val language = format.language ?: ""
        trackSelector.setParameters(
            trackSelector.buildUponParameters()
                .setPreferredTextLanguage(language),
        )
        emit(id, hashMapOf("type" to "subtitleTrack", "index" to index, "language" to language))
    }

    private fun emitTrackInfo(tracks: Tracks) {
        val info = buildTrackInfo(tracks)
        emit(id, hashMapOf("type" to "trackInfo", "info" to info))
    }

    private fun buildTrackInfo(tracks: Tracks): Map<String, Any?> {
        val audioTracks = mutableListOf<Map<String, Any?>>()
        val subtitleTracks = mutableListOf<Map<String, Any?>>()
        var audioSelectedIndex = -1
        var subtitleSelectedIndex = -1

        for (group in tracks.groups) {
            when (group.type) {
                C.TRACK_TYPE_AUDIO -> {
                    val groupSelected = group.isSelected
                    for (i in 0 until group.length) {
                        val format = group.getTrackFormat(i)
                        val idx = audioTracks.size
                        val language = format.language ?: ""
                        val label = format.label ?: language.ifEmpty { "Audio $idx" }
                        val selected = groupSelected && audioSelectedIndex < 0
                        if (selected) audioSelectedIndex = idx
                        val trackMap = HashMap<String, Any?>()
                        trackMap["index"] = idx
                        trackMap["language"] = language
                        trackMap["label"] = label
                        trackMap["sampleMime"] = (format.sampleMimeType ?: "")
                        trackMap["channels"] = format.channelCount
                        trackMap["selected"] = selected
                        audioTracks.add(trackMap)
                    }
                }
                C.TRACK_TYPE_TEXT -> {
                    val groupSelected = group.isSelected
                    for (i in 0 until group.length) {
                        val format = group.getTrackFormat(i)
                        val idx = subtitleTracks.size
                        val language = format.language ?: ""
                        val label = format.label ?: language.ifEmpty { "Subtitle $idx" }
                        val selected = groupSelected && subtitleSelectedIndex < 0
                        if (selected) subtitleSelectedIndex = idx
                        val trackMap = HashMap<String, Any?>()
                        trackMap["index"] = idx
                        trackMap["language"] = language
                        trackMap["label"] = label
                        trackMap["sampleMime"] = (format.sampleMimeType ?: "")
                        trackMap["selected"] = selected
                        subtitleTracks.add(trackMap)
                    }
                }
            }
        }
        val result = HashMap<String, Any?>()
        result["audioTracks"] = audioTracks
        result["subtitleTracks"] = subtitleTracks
        result["audioSelected"] = audioSelectedIndex
        result["subtitleSelected"] = subtitleSelectedIndex
        return result
    }

    private fun applyHeaders(headers: Map<String, String>) {
        if (headers.isEmpty()) return
        val filtered = LinkedHashMap<String, String>()
        var userAgent: String? = null
        for ((key, value) in headers) {
            if (value.isEmpty()) continue
            if (key.equals("User-Agent", ignoreCase = true)) {
                userAgent = value
            } else {
                filtered[key] = value
            }
        }
        if (userAgent != null) {
            httpFactory.setUserAgent(userAgent)
        }
        if (filtered.isNotEmpty()) {
            httpFactory.setDefaultRequestProperties(filtered)
        }
    }

    private fun buildMediaItem(url: String, tag: String?): MediaItem {
        val uri = if (url.startsWith("/")) Uri.fromFile(File(url)) else Uri.parse(url)
        val builder = MediaItem.Builder().setUri(uri)
        if (!tag.isNullOrEmpty()) {
            builder.setMediaId(tag)
        }
        return builder.build()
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

    private fun surfaceSize(width: Int, height: Int): Pair<Int, Int> {
        val maxWidth = maxOf(1, displayMetrics.widthPixels)
        val heightLimit = if (profile.maxTextureHeight > 0) {
            minOf(displayMetrics.heightPixels, profile.maxTextureHeight)
        } else {
            displayMetrics.heightPixels
        }
        val maxHeight = maxOf(1, heightLimit)
        val scale = minOf(
            1f,
            maxWidth.toFloat() / width.toFloat(),
            maxHeight.toFloat() / height.toFloat(),
        )
        return Pair(
            maxOf(1, (width * scale).roundToInt()),
            maxOf(1, (height * scale).roundToInt()),
        )
    }

    private fun emitVideoSize(size: VideoSize) {
        if (disposed) return
        val rawWidth = size.width
        val rawHeight = size.height
        if (rawWidth <= 0 || rawHeight <= 0) return
        var width = rawWidth
        val height = rawHeight
        val par = size.pixelWidthHeightRatio
        if (par > 0f && par != 1f) {
            width = max(1, (width * par).roundToInt())
        }
        val handlesCropAndRotation = surfaceHost?.handlesCropAndRotation ?: true
        val rotation = if (!handlesCropAndRotation) {
            val raw = player.videoFormat?.rotationDegrees ?: 0
            if (raw == 0 || raw == 90 || raw == 180 || raw == 270) raw else 0
        } else {
            0
        }
        val (surfaceWidth, surfaceHeight) = surfaceSize(rawWidth, rawHeight)
        surfaceHost?.setSize(surfaceWidth, surfaceHeight)
        if (width == lastVideoWidth && height == lastVideoHeight && rotation == lastVideoRotation) {
            return
        }
        lastVideoWidth = width
        lastVideoHeight = height
        lastVideoRotation = rotation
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

    override fun onPlaybackStateChanged(playbackState: Int) {
        if (disposed) return
        val buffering = playbackState == Player.STATE_BUFFERING
        val completed = playbackState == Player.STATE_ENDED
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
        emitVideoSize(player.videoSize)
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
        cancelFirstFrameWatchdog()
        player.removeListener(this)
        activeSurface = null
        player.clearVideoSurface()
        player.release()
        surfaceHost?.release()
    }
}
