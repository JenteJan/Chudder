package uk.jentejan.chudder.player

import AudioTrack
import MediaInfo
import PlayableData
import PlaybackType
import SimpleItemModel
import SubtitleTrack
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import uk.jentejan.chudder.utility.InternalTrack
import uk.jentejan.chudder.utility.findAudio
import uk.jentejan.chudder.utility.findSubtitle
import uk.jentejan.chudder.utility.subtitleFileId
import uk.jentejan.chudder.utility.subtitleFiles

class ServerTracksTest {
    private fun sub(index: Long, external: Boolean = false, url: String? = null) =
        SubtitleTrack(name = "$index", languageCode = "", codec = "subrip", index = index, external = external, url = url)

    private fun audio(index: Long) =
        AudioTrack(name = "$index", languageCode = "", codec = "aac", index = index, external = false)

    private fun film(type: PlaybackType, subtitles: List<SubtitleTrack>) = PlayableData(
        currentItem = SimpleItemModel(id = "film", title = "Film", primaryPoster = ""),
        description = "",
        startPosition = 0,
        defaultAudioTrack = 1,
        audioTracks = listOf(audio(-1), audio(1), audio(2)),
        defaultSubtrack = -1,
        subtitleTracks = listOf(sub(-1)) + subtitles,
        chapters = emptyList(),
        segments = emptyList(),
        mediaInfo = MediaInfo(playbackType = type, videoInformation = ""),
        url = "film",
    )

    private fun track(id: String?) = InternalTrack(0, 0, 0, "", id)

    @Test
    fun `a conversion with one sound has no second one to index past`() {
        val film = film(PlaybackType.TRANSCODED, emptyList())
        assertNull(film.findAudio(listOf(track("1")), 2))
    }

    @Test
    fun `sound is found by its place in the film, whichever decoder it is with`() {
        val film = film(PlaybackType.DIRECT, emptyList())
        val ac3 = InternalTrack(1, 0, 0, "", "3", place = 2)
        val trueHd = InternalTrack(2, 0, 0, "", "2", place = 1)
        assertEquals(trueHd, film.findAudio(listOf(ac3, trueHd), 1))
        assertEquals(ac3, film.findAudio(listOf(ac3, trueHd), 2))
    }

    @Test
    fun `subtitles inside a converted film are loaded as files, and found by name`() {
        val film = film(PlaybackType.TRANSCODED, listOf(sub(3, url = "3.srt"), sub(4), sub(5, external = true, url = "5.srt")))
        assertEquals(listOf(3L, 5L), film.subtitleFiles().map { it.index })
        val tracks = listOf(track("0:cc1"), track("1:${subtitleFileId(3)}"), track("2:${subtitleFileId(5)}"))
        assertEquals(tracks[1], film.findSubtitle(tracks, 3))
        assertEquals(tracks[2], film.findSubtitle(tracks, 5))
        assertNull(film.findSubtitle(tracks, 4))
    }

    @Test
    fun `inside a film played as it is they go by their place, whatever files there are`() {
        val film = film(PlaybackType.DIRECT, listOf(sub(0, external = true, url = "0.srt"), sub(4, url = "4.srt"), sub(5)))
        assertEquals(listOf(0L), film.subtitleFiles().map { it.index })
        val tracks = listOf(track("0:3"), track("0:4"), track("1:${subtitleFileId(0)}"))
        assertEquals(tracks[0], film.findSubtitle(tracks, 4))
        assertEquals(tracks[1], film.findSubtitle(tracks, 5))
        assertEquals(tracks[2], film.findSubtitle(tracks, 0))
    }
}
