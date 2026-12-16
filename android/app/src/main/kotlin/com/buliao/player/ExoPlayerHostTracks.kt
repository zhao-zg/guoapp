package com.buliao.player

import androidx.media3.common.C
import androidx.media3.common.Tracks

internal fun ExoPlayerHost.getTracksInfo(): Map<String, Any?> {
        val tracks = player.currentTracks
        return buildTrackInfo(tracks)
    }

internal fun ExoPlayerHost.setAudioTrack(index: Int) {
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

internal fun ExoPlayerHost.setSubtitleTrack(index: Int) {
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

    internal fun ExoPlayerHost.emitTrackInfo(tracks: Tracks) {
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
