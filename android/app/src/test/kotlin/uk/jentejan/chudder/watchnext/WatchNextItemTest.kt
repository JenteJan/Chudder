package uk.jentejan.chudder.watchnext

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WatchNextItemTest {
    private fun episode(
        id: String,
        series: String = "show",
        position: Long = 0,
        played: Boolean = false,
        primary: String? = null,
    ) = JSONObject().apply {
        put("Id", id)
        put("Type", "Episode")
        put("Name", "Pilot")
        put("SeriesName", "The Show")
        put("SeriesId", series)
        put("ParentIndexNumber", 1)
        put("IndexNumber", 2)
        put("RunTimeTicks", 26_000_000_000L)
        put("ParentThumbItemId", series)
        put("ParentThumbImageTag", "thumbtag")
        if (primary != null) put("ImageTags", JSONObject().put("Primary", primary))
        put(
            "UserData",
            JSONObject()
                .put("PlaybackPositionTicks", position)
                .put("Played", played)
                .put("LastPlayedDate", "2026-12-16T10:00:00.1234567Z"),
        )
    }

    private fun movie(id: String, position: Long) = JSONObject().apply {
        put("Id", id)
        put("Type", "Movie")
        put("Name", "A Film")
        put("RunTimeTicks", 60_000_000_000L)
        put("ImageTags", JSONObject().put("Primary", "postertag"))
        put("UserData", JSONObject().put("PlaybackPositionTicks", position))
    }

    @Test
    fun startedEpisodeContinuesWithItsPosition() {
        val item = WatchNextItem.fromJson(episode("e1", position = 6_000_000_000L))!!
        assertEquals(WatchNextItem.Kind.CONTINUE, item.kind)
        assertEquals(600_000L, item.positionMillis)
        assertEquals(2_600_000L, item.durationMillis)
        assertEquals("The Show", item.title)
        assertEquals("Pilot", item.episodeTitle)
        assertEquals(1, item.season)
        assertEquals(2, item.episode)
        assertEquals(1_797_415_200_123L, item.lastPlayedMillis)
    }

    @Test
    fun unstartedEpisodeIsNext() {
        assertEquals(WatchNextItem.Kind.NEXT, WatchNextItem.fromJson(episode("e1"))!!.kind)
    }

    @Test
    fun unstartedFilmAndPlayedEpisodeStayOff() {
        assertNull(WatchNextItem.fromJson(movie("m1", 0)))
        assertNull(WatchNextItem.fromJson(episode("e1", played = true)))
    }

    @Test
    fun filmGetsAWidePictureBeforeItsPoster() {
        val film = WatchNextItem.fromJson(movie("m1", 10_000_000))!!
        assertEquals(WatchNextItem.Image("m1", "Primary", "postertag", wide = false), film.image)
        val withBackdrop = WatchNextItem.fromJson(
            movie("m2", 10_000_000).put("BackdropImageTags", JSONArray().put("backtag")),
        )!!
        assertEquals(WatchNextItem.Image("m2", "Backdrop", "backtag", wide = true), withBackdrop.image)
        val withThumb = WatchNextItem.fromJson(
            movie("m3", 10_000_000)
                .put("ImageTags", JSONObject().put("Primary", "postertag").put("Thumb", "thumbtag"))
                .put("BackdropImageTags", JSONArray().put("backtag")),
        )!!
        assertEquals(WatchNextItem.Image("m3", "Thumb", "thumbtag", wide = true), withThumb.image)
    }

    @Test
    fun episodeGetsAWidePicture() {
        val withStill = WatchNextItem.fromJson(episode("e1", primary = "still"))!!
        assertEquals(WatchNextItem.Image("e1", "Primary", "still", wide = true), withStill.image)
        val withoutStill = WatchNextItem.fromJson(episode("e2", series = "s2"))!!
        assertEquals(WatchNextItem.Image("s2", "Thumb", "thumbtag", wide = true), withoutStill.image)
    }

    @Test
    fun oneCardPerShowHiddenShowsLeftOutAndLimited() {
        val list = JSONArray()
            .put(episode("e1", series = "a", position = 10_000_000))
            .put(episode("e2", series = "a"))
            .put(episode("e3", series = "hidden"))
            .put(movie("m1", 10_000_000))
            .put(movie("m1", 10_000_000))
            .put(episode("e4", series = "b"))
        val items = WatchNextItem.listFrom(list, limit = 2, hiddenSeries = setOf("hidden"))
        assertEquals(listOf("e1", "m1"), items.map { it.id })
    }
}
