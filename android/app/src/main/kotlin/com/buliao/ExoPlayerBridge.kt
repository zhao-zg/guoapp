package com.buliao

import android.app.ActivityManager
import android.content.Context
import com.buliao.player.DeviceClassification
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.SparseArray
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import kotlin.concurrent.thread
import com.buliao.player.DEFAULT_PROGRESS_INTERVAL_MS
import com.buliao.player.DeviceOutputCapabilities
import com.buliao.player.ExoPlayerHost
import com.buliao.player.PlaybackOutputProfile
import com.buliao.player.diagnostics
import com.buliao.player.getTracksInfo
import com.buliao.player.networkSpeed
import com.buliao.player.requiresRestart
import com.buliao.player.setAudioTrack
import com.buliao.player.setSubtitleTrack
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

@OptIn(UnstableApi::class)
class ExoPlayerBridge(
    context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "duanju/exoplayer")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val instances = SparseArray<ExoPlayerHost>()
    private var nextId = 1
    private var codecsRequested = false
    private var surfaceProducerHandlesCrop: Boolean? = null

    private fun shouldUseImageReaderSurface(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val cached = surfaceProducerHandlesCrop
        if (cached != null) return !cached
        val probe = textures.createSurfaceProducer()
        val handles = probe.handlesCropAndRotation()
        probe.release()
        surfaceProducerHandlesCrop = handles
        return !handles
    }

    init {
        channel.setMethodCallHandler(::onMethodCall)
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "warmUp" -> {
                if (!codecsRequested && !isLowMemoryDevice()) {
                    codecsRequested = true
                    thread(name = "PlaybackCodecs", isDaemon = true) {
                        MediaCodecUtil.warmDecoderInfoCache(MimeTypes.VIDEO_H264, false, false)
                        MediaCodecUtil.warmDecoderInfoCache(MimeTypes.AUDIO_AAC, false, false)
                        MediaCodecUtil.warmDecoderInfoCache(MimeTypes.VIDEO_H265, false, false)
                        if (Build.VERSION.SDK_INT >= 34) LoopbackHttp.warmUp()
                    }
                }
                result.success(null)
            }
            "create" -> {
                val id = nextId++
                val software = call.argument<Boolean>("software") == true
                val lowRam = isLowMemoryDevice()
                val television = DeviceClassification.isTelevision(appContext)
                val lowMemory = call.argument<Boolean>("lowMemory") == true || (lowRam && !television)
                val bufferLevel = (call.argument<Number>("bufferLevel")?.toInt() ?: 1).coerceIn(1, 5)
                val requested = PlaybackOutputProfile.from(call.arguments as? Map<*, *>)
                val surfaceView =
                    requested.surfaceView && !software && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                val profile = requested.copy(
                    tunnel = requested.tunnel && surfaceView,
                    surfaceView = surfaceView,
                    maxTextureHeight = requested.maxTextureHeight.coerceAtLeast(0),
                )
                val instance = ExoPlayerHost(
                    id = id,
                    context = appContext,
                    textures = textures,
                    handler = mainHandler,
                    software = software,
                    lowMemory = lowMemory,
                    memoryConstrained = lowRam && television,
                    bufferLevel = bufferLevel,
                    profile = profile,
                    useImageReader = software && shouldUseImageReaderSurface(),
                    outputState = ::emitOutputState,
                    emit = ::emitEvent,
                )
                instances.put(id, instance)
                result.success(
                    mapOf(
                        "id" to id,
                        "textureId" to instance.textureId,
                        "useSurfaceView" to profile.surfaceView,
                        "capabilities" to DeviceOutputCapabilities.snapshot(appContext).toWire(),
                    ),
                )
            }
            "capabilities" -> {
                result.success(DeviceOutputCapabilities.snapshot(appContext).toWire())
            }
            "updateOutput" -> withInstance(call, result) { instance ->
                val next = PlaybackOutputProfile.from(call.arguments as? Map<*, *>)
                result.success(mapOf("requiresRestart" to instance.requiresRestart(next)))
            }
            "open" -> withInstance(call, result) { instance ->
                val url = call.argument<String>("url").orEmpty()
                if (url.isEmpty()) {
                    result.error("invalid_url", "缺少播放地址", null)
                    return@withInstance
                }
                val headers = readHeaders(call.argument<Map<*, *>>("headers"))
                val startMs = (call.argument<Number>("startMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                val play = call.argument<Boolean>("play") != false
                val tag = call.argument<String>("tag")
                instance.open(url, headers, startMs, play, tag)
                result.success(null)
            }
            "setNext" -> withInstance(call, result) { instance ->
                val url = call.argument<String>("url").orEmpty()
                if (url.isEmpty()) {
                    instance.clearNext()
                } else {
                    val headers = readHeaders(call.argument<Map<*, *>>("headers"))
                    val tag = call.argument<String>("tag")
                    val startMs = (call.argument<Number>("startMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                    instance.setNext(url, headers, tag, startMs)
                }
                result.success(null)
            }
            "clearNext" -> withInstance(call, result) { instance ->
                instance.clearNext()
                result.success(null)
            }
            "advanceNext" -> withInstance(call, result) { instance ->
                val play = call.argument<Boolean>("play") != false
                result.success(instance.advanceNext(play))
            }
            "play" -> withInstance(call, result) { instance ->
                instance.play()
                result.success(null)
            }
            "pause" -> withInstance(call, result) { instance ->
                instance.pause()
                result.success(null)
            }
            "stop" -> withInstance(call, result) { instance ->
                instance.stop(replacing = call.argument<Boolean>("replacing") == true)
                result.success(null)
            }
            "seek" -> withInstance(call, result) { instance ->
                val positionMs = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                instance.seek(positionMs)
                result.success(null)
            }
            "setRate" -> withInstance(call, result) { instance ->
                val rate = (call.argument<Number>("rate")?.toFloat() ?: 1f).coerceIn(0.25f, 8f)
                instance.setRate(rate)
                result.success(null)
            }
            "setVolume" -> withInstance(call, result) { instance ->
                val volume = (call.argument<Number>("volume")?.toFloat() ?: 100f).coerceIn(0f, 100f)
                instance.setVolume(volume)
                result.success(null)
            }
            "setProgressInterval" -> withInstance(call, result) { instance ->
                val intervalMs = call.argument<Number>("intervalMs")?.toLong()
                    ?: DEFAULT_PROGRESS_INTERVAL_MS
                instance.setProgressInterval(intervalMs)
                result.success(null)
            }
            "networkSpeed" -> withInstance(call, result) { instance ->
                result.success(instance.networkSpeed())
            }
            "diagnostics" -> withInstance(call, result) { instance ->
                result.success(instance.diagnostics())
            }
            "getTracks" -> withInstance(call, result) { instance ->
                result.success(instance.getTracksInfo())
            }
            "setAudioTrack" -> withInstance(call, result) { instance ->
                val index = (call.argument<Number>("index")?.toInt() ?: -1)
                instance.setAudioTrack(index)
                result.success(null)
            }
            "setSubtitleTrack" -> withInstance(call, result) { instance ->
                val index = (call.argument<Number>("index")?.toInt() ?: -1)
                instance.setSubtitleTrack(index)
                result.success(null)
            }
            "dispose" -> {
                val id = call.argument<Int>("id")
                if (id != null) {
                    instances.get(id)?.dispose()
                    instances.remove(id)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun withInstance(
        call: MethodCall,
        result: MethodChannel.Result,
        action: (ExoPlayerHost) -> Unit,
    ) {
        val id = call.argument<Int>("id")
        val instance = if (id != null) instances.get(id) else null
        if (instance == null) {
            result.error("missing_player", "播放器实例不存在", null)
            return
        }
        action(instance)
    }

    private fun emitEvent(id: Int, event: MutableMap<String, Any?>) {
        event["id"] = id
        if (Looper.myLooper() == Looper.getMainLooper()) {
            channel.invokeMethod("event", event)
        } else {
            mainHandler.post { channel.invokeMethod("event", event) }
        }
    }

    private fun emitOutputState(id: Int, state: Map<String, Any?>) {
        emitEvent(id, HashMap(state).apply { put("type", "outputState") })
    }

    private fun isLowMemoryDevice(): Boolean {
        val activity = appContext.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        return activity?.isLowRamDevice ?: false
    }

    private fun readHeaders(raw: Map<*, *>?): Map<String, String> {
        if (raw == null || raw.isEmpty()) return emptyMap()
        val headers = LinkedHashMap<String, String>(raw.size)
        for ((key, value) in raw) {
            if (key != null && value != null) {
                headers[key.toString()] = value.toString()
            }
        }
        return headers
    }

    internal fun attachSurface(playerId: Int, surface: Surface) {
        instances.get(playerId)?.attachSurface(surface)
    }

    internal fun detachSurface(playerId: Int, surface: Surface) {
        instances.get(playerId)?.detachSurface(surface)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        for (i in 0 until instances.size()) {
            instances.valueAt(i).dispose()
        }
        instances.clear()
    }
}
