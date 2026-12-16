package com.buliao.player

import androidx.media3.common.VideoSize
import kotlin.math.max
import kotlin.math.roundToInt

    internal fun ExoPlayerHost.surfaceSize(width: Int, height: Int): Pair<Int, Int> {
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

    internal fun ExoPlayerHost.emitVideoSize(size: VideoSize) {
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
