package com.guoapp.player

internal enum class OutputPolicy {
    AUTO,
    FORCE_ON,
    FORCE_OFF;

    companion object {
        fun fromWire(value: Any?): OutputPolicy = when (value) {
            is String -> when (value) {
                "forceOn" -> FORCE_ON
                "forceOff" -> FORCE_OFF
                else -> AUTO
            }
            is Number -> when (value.toInt()) {
                1 -> FORCE_ON
                2 -> FORCE_OFF
                else -> AUTO
            }
            is Boolean -> if (value) AUTO else FORCE_OFF
            else -> AUTO
        }
    }
}

internal data class PlaybackOutputProfile(
    val dolbyVision: OutputPolicy = OutputPolicy.AUTO,
    val audioPassthrough: OutputPolicy = OutputPolicy.AUTO,
    val tunnel: Boolean = false,
    val surfaceView: Boolean = false,
    val maxTextureHeight: Int = 0,
) {
    companion object {
        fun from(arguments: Map<*, *>?): PlaybackOutputProfile {
            if (arguments == null) return PlaybackOutputProfile()
            return PlaybackOutputProfile(
                dolbyVision = OutputPolicy.fromWire(arguments["dolbyVisionPolicy"]),
                audioPassthrough = OutputPolicy.fromWire(arguments["audioPassthrough"]),
                tunnel = arguments["tunnel"] == true,
                surfaceView = arguments["surfaceView"] == true,
                maxTextureHeight = (arguments["maxTextureHeight"] as? Number)?.toInt() ?: 0,
            )
        }
    }
}
