package uk.jentejan.chudder.player

import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class EarlySoundTest {
    private fun box(type: String, vararg inside: ByteArray): ByteArray {
        val body = inside.fold(ByteArray(0)) { all, part -> all + part }
        return ByteBuffer.allocate(8 + body.size).putInt(8 + body.size).put(type.toByteArray()).put(body).array()
    }

    private fun startsAt(time: Long) = box("tfdt", ByteBuffer.allocate(12).putInt(1 shl 24).putLong(time).array())

    private fun segment(picture: Long, sound: Long) = box("styp", ByteArray(16)) +
        box("moof", box("mfhd", ByteArray(8)), box("traf", startsAt(picture)), box("traf", startsAt(sound))) +
        box("mdat", ByteArray(5000) { it.toByte() })

    /** As a connection gives it: a few bytes at a time. */
    private fun head(of: ByteArray): ByteArray {
        var at = 0
        return segmentHead { buffer, offset, length ->
            if (at == of.size) return@segmentHead -1
            val count = minOf(length, 7, of.size - at)
            of.copyInto(buffer, offset, at, at + count)
            at += count
            count
        }
    }

    @Test
    fun `sound from before the film starts with it`() {
        val head = head(segment(picture = 0, sound = -2048))
        startAtZero(head)
        assertArrayEquals(segment(picture = 0, sound = 0).copyOf(head.size), head)
    }

    @Test
    fun `any other segment is left as it is`() {
        val segment = segment(picture = 38400, sound = 140288)
        val head = head(segment)
        startAtZero(head)
        assertArrayEquals(segment.copyOf(head.size), head)
    }

    @Test
    fun `only what comes before the film is read ahead`() {
        val segment = segment(0, 0)
        assertEquals(segment.size - 5008, head(segment).size)
        assertEquals(24 + 8, head(box("ftyp", ByteArray(16)) + box("moov", ByteArray(900))).size)
    }

    @Test
    fun `a segment cut short is passed on as it came`() {
        val cut = segment(0, -240).copyOf(60)
        val head = head(cut)
        startAtZero(head)
        assertArrayEquals(cut, head)
    }

    @Test
    fun `only the segments the server makes`() {
        assertTrue(isServerSegment("/videos/x/hls1/main/0.mp4"))
        assertFalse(isServerSegment("/videos/x/stream.mp4"))
        assertFalse(isServerSegment(null))
    }
}
