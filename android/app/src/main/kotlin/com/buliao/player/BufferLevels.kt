package com.buliao.player

internal object BufferLevels {
    val minBufferMs = intArrayOf(15_000, 30_000, 45_000, 60_000, 75_000)
    val maxBufferMs = intArrayOf(35_000, 70_000, 105_000, 120_000, 180_000)
    val targetBufferBytes = intArrayOf(
        32 * 1024 * 1024,
        64 * 1024 * 1024,
        96 * 1024 * 1024,
        128 * 1024 * 1024,
        192 * 1024 * 1024,
    )
    val bufferForPlaybackMs = intArrayOf(500, 1_000, 2_000, 3_000, 4_000)
    val bufferForRebufferMs = intArrayOf(1_500, 2_500, 4_000, 6_000, 8_000)

    const val constrainedTargetBufferBytes = 64 * 1024 * 1024

    fun index(level: Int): Int = level.coerceIn(1, 5) - 1
}
