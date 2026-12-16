package com.buliao.player

import android.os.SystemClock
import androidx.media3.common.C
import com.buliao.player.render.isDolbyVision
import java.util.concurrent.atomic.AtomicLong

    internal fun ExoPlayerHost.networkSpeed(): Long {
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

    internal fun ExoPlayerHost.diagnostics(): Map<String, Any?> {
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

    internal fun ExoPlayerHost.requiresRestart(next: PlaybackOutputProfile): Boolean =
        next.dolbyVision != profile.dolbyVision ||
        next.audioPassthrough != profile.audioPassthrough ||
        next.tunnel != profile.tunnel ||
        next.surfaceView != profile.surfaceView ||
        next.maxTextureHeight != profile.maxTextureHeight

    internal fun ExoPlayerHost.reportDolbyVisionFallback(reason: String) {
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

    internal fun ExoPlayerHost.emitOutputState(reason: String) {        if (disposed) return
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
