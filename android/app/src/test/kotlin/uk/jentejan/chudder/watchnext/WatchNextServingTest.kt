package uk.jentejan.chudder.watchnext

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WatchNextServingTest {
    @Test
    fun onlyTheTransientRefusalsAreRetried() {
        assertTrue(WatchNextServer.Refused(500).worthRetrying)
        assertTrue(WatchNextServer.Refused(503).worthRetrying)
        assertTrue(WatchNextServer.Refused(408).worthRetrying)
        assertTrue(WatchNextServer.Refused(429).worthRetrying)
        // The same answer every time: retrying would never end.
        assertFalse(WatchNextServer.Refused(400).worthRetrying)
        assertFalse(WatchNextServer.Refused(403).worthRetrying)
        assertFalse(WatchNextServer.Refused(404).worthRetrying)
    }

    @Test
    fun aPictureIsKnownByItsVersionAndPublishedWidth() {
        val poster = WatchNextItem.Image("item", "Primary", "tag1", wide = false)
        val key = WatchNextImageProvider.key(poster)
        assertEquals("item/Primary/tag1/400", key)
        // What a request names must match exactly: another version or size is not served.
        assertNotEquals(key, WatchNextImageProvider.key("item", "Primary", "tag2", "400"))
        assertNotEquals(key, WatchNextImageProvider.key("item", "Primary", "tag1", "1280"))
        assertEquals(key, WatchNextImageProvider.key("item", "Primary", "tag1", "400"))
        assertEquals("item/Thumb/t/720", WatchNextImageProvider.key(WatchNextItem.Image("item", "Thumb", "t", wide = true)))
    }
}
