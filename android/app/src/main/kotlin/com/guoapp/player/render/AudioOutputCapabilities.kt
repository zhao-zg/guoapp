package com.guoapp.player.render

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import com.guoapp.player.OutputPolicy

@OptIn(UnstableApi::class)
internal object AudioOutputCapabilities {

    private val PCM_ENCODINGS = intArrayOf(C.ENCODING_PCM_16BIT, C.ENCODING_PCM_FLOAT)

    private val PASSTHROUGH_ENCODINGS = intArrayOf(
        C.ENCODING_AC3,
        C.ENCODING_E_AC3,
        C.ENCODING_E_AC3_JOC,
        C.ENCODING_AC4,
        C.ENCODING_DTS,
        C.ENCODING_DTS_HD,
    )

    fun of(context: Context, policy: OutputPolicy): AudioCapabilities? {
        val device = AudioCapabilities.getCapabilities(context)
        return when (policy) {
            OutputPolicy.AUTO -> null
            OutputPolicy.FORCE_OFF -> AudioCapabilities(PCM_ENCODINGS, device.maxChannelCount)
            OutputPolicy.FORCE_ON -> {
                val encodings = (PCM_ENCODINGS.toList() + PASSTHROUGH_ENCODINGS.toList() + PASSTHROUGH_ENCODINGS.filter { device.supportsEncoding(it) })
                    .distinct()
                    .toIntArray()
                AudioCapabilities(encodings, device.maxChannelCount)
            }
        }
    }
}
