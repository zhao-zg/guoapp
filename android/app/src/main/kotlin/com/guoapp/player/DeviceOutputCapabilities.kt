package com.guoapp.player

import android.content.Context
import android.hardware.display.DisplayManager
import android.media.MediaCodecList
import android.os.Build
import android.view.Display
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil

internal data class OutputCapabilities(
    val hdrTypes: List<Int>,
    val displayDolbyVision: Boolean,
    val codecDolbyVision: Boolean,
    val audioEncodings: List<Int>,
    val maxChannelCount: Int,
    val tunnelSupported: Boolean,
) {
    fun toWire(): Map<String, Any?> = mapOf(
        "hdrTypes" to hdrTypes,
        "displayDolbyVision" to displayDolbyVision,
        "codecDolbyVision" to codecDolbyVision,
        "audioEncodings" to audioEncodings,
        "maxChannelCount" to maxChannelCount,
        "tunnelSupported" to tunnelSupported,
    )
}

@OptIn(UnstableApi::class)
internal object DeviceOutputCapabilities {

    private val PROBE_ENCODINGS = intArrayOf(
        C.ENCODING_PCM_16BIT,
        C.ENCODING_AC3,
        C.ENCODING_E_AC3,
        C.ENCODING_E_AC3_JOC,
        C.ENCODING_AC4,
        C.ENCODING_DTS,
        C.ENCODING_DTS_HD,
    )

    @Volatile
    private var cached: OutputCapabilities? = null

    fun snapshot(context: Context): OutputCapabilities {
        cached?.let { return it }
        synchronized(this) {
            cached?.let { return it }
            val value = probe(context.applicationContext)
            cached = value
            return value
        }
    }

    fun invalidate() {
        cached = null
    }

    private fun probe(context: Context): OutputCapabilities {
        val hdrTypes = displayHdrTypes(context)
        val audio = AudioCapabilities.getCapabilities(context)
        return OutputCapabilities(
            hdrTypes = hdrTypes,
            displayDolbyVision = hdrTypes.contains(Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION),
            codecDolbyVision = hasDolbyVisionDecoder(),
            audioEncodings = PROBE_ENCODINGS.filter { audio.supportsEncoding(it) },
            maxChannelCount = audio.maxChannelCount,
            tunnelSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q,
        )
    }

    private fun displayHdrTypes(context: Context): List<Int> {
        val manager = context.getSystemService(DisplayManager::class.java)
        val display = manager?.getDisplay(Display.DEFAULT_DISPLAY)
        val capabilities = display?.hdrCapabilities ?: return emptyList()
        return capabilities.supportedHdrTypes.toList()
    }

    private fun hasDolbyVisionDecoder(): Boolean {
        val declared = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
            !info.isEncoder && info.supportedTypes.any { it == MimeTypes.VIDEO_DOLBY_VISION }
        }
        if (declared) return true
        return runCatching {
            MediaCodecUtil.getDecoderInfos(MimeTypes.VIDEO_DOLBY_VISION, false, false)
        }.getOrNull()?.isNotEmpty() ?: false
    }
}
