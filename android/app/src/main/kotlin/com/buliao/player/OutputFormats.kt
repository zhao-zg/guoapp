package com.guoapp.player

import androidx.media3.common.Format
import androidx.media3.common.MimeTypes

internal val PASSTHROUGH_AUDIO_MIME_TYPES = setOf(
    MimeTypes.AUDIO_AC3,
    MimeTypes.AUDIO_E_AC3,
    MimeTypes.AUDIO_E_AC3_JOC,
    MimeTypes.AUDIO_AC4,
    MimeTypes.AUDIO_DTS,
    MimeTypes.AUDIO_DTS_HD,
)

internal fun Format.isPassthroughAudio(): Boolean =
    pcmEncoding == Format.NO_VALUE && sampleMimeType in PASSTHROUGH_AUDIO_MIME_TYPES
