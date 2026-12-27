package uk.jentejan.chudder.utility

import PlayableData
import PlaybackType
import SubtitleTrack
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import uk.jentejan.chudder.objects.VideoPlayerObject

data class InternalTrack(
    val rendererIndex: Int,
    val groupIndex: Int,
    val trackIndex: Int,
    val label: String,
    val id: String? = null,
    /**
     * Where it is among the film's own tracks. Media3 lists them a decoder at
     * a time: an AC-3 track comes before the TrueHD one in front of it, which
     * FFmpeg decodes.
     */
    val place: Int = 0,
)

@OptIn(UnstableApi::class)
fun ExoPlayer.getAudioTracks(): List<InternalTrack> {
    val selector = trackSelector as? DefaultTrackSelector ?: return emptyList()
    val mapped = selector.currentMappedTrackInfo ?: return emptyList()
    val result = mutableListOf<InternalTrack>()

    for (rendererIndex in 0 until mapped.rendererCount) {
        if (mapped.getRendererType(rendererIndex) != C.TRACK_TYPE_AUDIO) continue

        val groups = mapped.getTrackGroups(rendererIndex)
        for (groupIndex in 0 until groups.length) {
            val group = groups[groupIndex]
            for (trackIndex in 0 until group.length) {
                val format = group.getFormat(trackIndex)
                result.add(
                    InternalTrack(
                        rendererIndex = rendererIndex,
                        groupIndex = groupIndex,
                        trackIndex = trackIndex,
                        label = format.label ?: format.language ?: "Audiotrack: $trackIndex",
                        id = format.id,
                        place = currentTrackGroups.indexOf(group),
                    )
                )
            }
        }
    }
    return result
}

@OptIn(UnstableApi::class)
fun ExoPlayer.setInternalAudioTrack(audioTrack: InternalTrack) {
    try {
        val selector = trackSelector as? DefaultTrackSelector ?: return
        val mapped = selector.currentMappedTrackInfo ?: return
        val groups = mapped.getTrackGroups(audioTrack.rendererIndex)
        if (audioTrack.groupIndex >= groups.length) return

        val group = groups[audioTrack.groupIndex]
        val override = TrackSelectionOverride(group, audioTrack.trackIndex)

        selector.setParameters(
            selector.buildUponParameters()
                .setRendererDisabled(audioTrack.rendererIndex, false)
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
                .build()
        )

        this.trackSelectionParameters = this.trackSelectionParameters
            .buildUpon()
            .setOverrideForType(override)
            .build()
    } catch (e: Exception) {
        e.printStackTrace()
    }
}

@OptIn(UnstableApi::class)
fun ExoPlayer.clearAudioTrack(disable: Boolean = true) {
    val selector = trackSelector as? DefaultTrackSelector ?: return
    selector.setParameters(
        selector.buildUponParameters()
            .setRendererDisabled(C.TRACK_TYPE_AUDIO, disable)
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, disable)
            .build()
    )

    this.trackSelectionParameters = selector.parameters.buildUpon()
        .build()
}

@OptIn(UnstableApi::class)
fun ExoPlayer.getSubtitleTracks(): List<InternalTrack> {
    val selector = trackSelector as? DefaultTrackSelector ?: return emptyList()
    val mapped = selector.currentMappedTrackInfo ?: return emptyList()
    val result = mutableListOf<InternalTrack>()

    for (rendererIndex in 0 until mapped.rendererCount) {
        if (mapped.getRendererType(rendererIndex) != C.TRACK_TYPE_TEXT) continue

        val groups = mapped.getTrackGroups(rendererIndex)
        for (groupIndex in 0 until groups.length) {
            val group = groups[groupIndex]
            for (trackIndex in 0 until group.length) {
                val format = group.getFormat(trackIndex)
                result.add(
                    InternalTrack(
                        rendererIndex = rendererIndex,
                        groupIndex = groupIndex,
                        trackIndex = trackIndex,
                        label = format.label ?: format.language ?: "Subtitletrack: $trackIndex",
                        id = format.id,
                        place = currentTrackGroups.indexOf(group),
                    )
                )
            }
        }
    }
    return result
}

@OptIn(UnstableApi::class)
fun ExoPlayer.clearSubtitleTrack() {
    val selector = trackSelector as? DefaultTrackSelector ?: return
    val newParams = selector.buildUponParameters()
        .setRendererDisabled(C.TRACK_TYPE_TEXT, false)
        .setPreferredTextLanguage(null)
        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        .build()
    selector.setParameters(newParams)

    this.trackSelectionParameters = selector.parameters.buildUpon()
        .build()
}

@OptIn(UnstableApi::class)
fun ExoPlayer.enableSubtitles(language: String? = null) {
    val selector = trackSelector as? DefaultTrackSelector ?: return
    val newParams = selector.buildUponParameters()
        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
        .setPreferredTextLanguage(language)
        .build()
    selector.setParameters(newParams)

    this.trackSelectionParameters = selector.parameters.buildUpon()
        .build()
}


@OptIn(UnstableApi::class)
fun ExoPlayer.setInternalSubtitleTrack(subtitleTrack: InternalTrack) {
    try {
        enableSubtitles()
        val selector = trackSelector as? DefaultTrackSelector ?: return
        val mapped = selector.currentMappedTrackInfo ?: return
        val groups = mapped.getTrackGroups(subtitleTrack.rendererIndex)
        if (subtitleTrack.groupIndex >= groups.length) return

        val group = groups[subtitleTrack.groupIndex]
        val override = TrackSelectionOverride(group, subtitleTrack.trackIndex)

        selector.setParameters(
            selector.buildUponParameters()
                .setRendererDisabled(subtitleTrack.rendererIndex, false)
                .build()
        )

        // Apply override (replaces other text overrides)
        this.trackSelectionParameters = this.trackSelectionParameters
            .buildUpon()
            .setOverrideForType(override)
            .build()
    } catch (e: Exception) {
        e.printStackTrace()
    }
}

val PlayableData.isTV get() = mediaInfo.playbackType == PlaybackType.TV

/** Whether the server converts the film: its stream has one sound and no subtitles. */
val PlayableData.isTranscoded get() = mediaInfo.playbackType == PlaybackType.TRANSCODED

/**
 * The subtitles that come as files next to the film. Of a conversion those
 * inside the film do too, wherever the server gave an address. Media3 reads
 * such a file once it is picked.
 */
internal fun PlayableData.subtitleFiles(): List<SubtitleTrack> =
    subtitleTracks.filter { (it.external || isTranscoded) && !it.url.isNullOrEmpty() }

private const val SUBTITLE_FILE = "server"

/**
 * What the file of the server's subtitle [index] is called in the player. ASS
 * files fail without a name. No colon in it: Media3 puts numbers with one
 * in front of the names it was given.
 */
internal fun subtitleFileId(index: Long) = "$SUBTITLE_FILE$index"

private val InternalTrack.givenId get() = id?.substringAfterLast(':')

/**
 * The player's track among [tracks] for the server's subtitle [index]: a file
 * by its name, one inside the film by its place among those.
 */
internal fun PlayableData.findSubtitle(tracks: List<InternalTrack>, index: Long): InternalTrack? {
    tracks.firstOrNull { it.givenId == subtitleFileId(index) }?.let { return it }
    if (isTranscoded) return null
    val place = subtitleTracks.filter { it.index >= 0 && !it.external }.indexOfFirst { it.index == index }
    return tracks.filter { it.givenId?.startsWith(SUBTITLE_FILE) != true }.sortedBy { it.place }.getOrNull(place)
}

/** The player's track among [tracks] for the server's audio [index]: by its place in the film. */
internal fun PlayableData.findAudio(tracks: List<InternalTrack>, index: Long): InternalTrack? =
    tracks.sortedBy { it.place }.getOrNull(audioTracks.filter { it.index >= 0 }.indexOfFirst { it.index == index })

/** Plays the server's audio [index] (-1: none); false when the player has no such track. */
fun ExoPlayer.playServerAudio(data: PlayableData, index: Long): Boolean {
    if (index < 0) {
        clearAudioTrack()
        return true
    }
    if (data.isTranscoded) {
        // The one it has; another comes with the stream the app then loads.
        clearAudioTrack(false)
        return true
    }
    val track = data.findAudio(getAudioTracks(), index) ?: return false
    clearAudioTrack(false)
    setInternalAudioTrack(track)
    return true
}

/** Shows the server's subtitle [index] (-1: none); false when the player has no such track. */
fun ExoPlayer.showServerSubtitle(data: PlayableData, index: Long): Boolean {
    if (index < 0) {
        clearSubtitleTrack()
        return true
    }
    setInternalSubtitleTrack(data.findSubtitle(getSubtitleTracks(), index) ?: return false)
    return true
}

/** Audio picked in the player's own screen, which tells the app. */
fun ExoPlayer.pickAudio(index: Long) {
    val data = VideoPlayerObject.implementation.playbackData.value ?: return
    if (playServerAudio(data, index)) VideoPlayerObject.setAudioTrackIndex(index.toInt())
}

/**
 * A subtitle picked in the player's own screen, as [pickAudio]. Of a
 * conversion also one the player does not have: the app loads that with it.
 */
fun ExoPlayer.pickSubtitle(index: Long) {
    val data = VideoPlayerObject.implementation.playbackData.value ?: return
    val shown = showServerSubtitle(data, index)
    if (!shown && !data.isTranscoded) return
    if (!shown) clearSubtitleTrack()
    VideoPlayerObject.setSubtitleTrackIndex(index.toInt())
}
