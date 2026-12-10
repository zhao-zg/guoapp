package com.guoapp.player.render

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import com.guoapp.player.OutputPolicy

@OptIn(UnstableApi::class)
internal class DolbyVisionRenderer(
    private val appContext: Context,
    builder: MediaCodecVideoRenderer.Builder,
    private val policy: OutputPolicy,
) : MediaCodecVideoRenderer(builder) {

    private var tunneling = false

    override fun onEnabled(enabled: Boolean, mayRenderStartOfStream: Boolean) {
        super.onEnabled(enabled, mayRenderStartOfStream)
        tunneling = runCatching { configuration.tunneling }.getOrDefault(false)
    }

    override fun supportsFormat(selector: MediaCodecSelector, format: Format): Int {
        val capabilities = super.supportsFormat(selector, format)
        if (!format.isDolbyVision() || policy == OutputPolicy.AUTO) return capabilities
        val decoderSupport = if (policy == OutputPolicy.FORCE_ON) {
            RendererCapabilities.DECODER_SUPPORT_PRIMARY
        } else {
            RendererCapabilities.DECODER_SUPPORT_FALLBACK_MIMETYPE
        }
        return RendererCapabilities.create(
            RendererCapabilities.getFormatSupport(capabilities),
            RendererCapabilities.getAdaptiveSupport(capabilities),
            RendererCapabilities.getTunnelingSupport(capabilities),
            RendererCapabilities.getHardwareAccelerationSupport(capabilities),
            decoderSupport,
        )
    }

    override fun getDecoderInfos(
        selector: MediaCodecSelector,
        format: Format,
        needsDecodingResources: Boolean,
    ): List<MediaCodecInfo> {
        if (!format.isDolbyVision() || policy == OutputPolicy.AUTO) {
            return super.getDecoderInfos(selector, format, needsDecodingResources)
        }
        val target = if (policy == OutputPolicy.FORCE_ON) {
            format
        } else {
            format.buildUpon().setSampleMimeType(MimeTypes.VIDEO_H265).build()
        }
        val infos = MediaCodecUtil.getDecoderInfosSoftMatch(
            selector,
            target,
            needsDecodingResources,
            tunneling,
        )
        return MediaCodecUtil.getDecoderInfosSortedByFormatSupport(appContext, infos, target)
    }
}

internal fun Format.isDolbyVision(): Boolean = sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION
