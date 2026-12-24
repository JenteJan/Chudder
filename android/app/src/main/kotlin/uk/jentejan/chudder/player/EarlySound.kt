package uk.jentejan.chudder.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener

/**
 * Sound that starts just before its film, as AAC does by its nature, puts a
 * time below zero in the first segment the server makes of it (ffmpeg keeps
 * the film's own times). Media3 fails on that ("Top bit not zero") and the
 * film never starts: such a time is read as zero here, which moves the sound
 * of that one segment by those few milliseconds.
 */
@OptIn(UnstableApi::class)
internal class EarlySoundDataSource(private val upstream: DataSource) : DataSource {
    private var head = ByteArray(0)
    private var given = 0

    override fun open(dataSpec: DataSpec): Long {
        head = ByteArray(0)
        given = 0
        val length = upstream.open(dataSpec)
        if (dataSpec.position == 0L && isServerSegment(dataSpec.uri.path)) {
            head = segmentHead(upstream::read)
            startAtZero(head)
        }
        return length
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (given == head.size) return upstream.read(buffer, offset, length)
        val count = minOf(length, head.size - given)
        head.copyInto(buffer, offset, given, given + count)
        given += count
        return count
    }

    override fun addTransferListener(transferListener: TransferListener) = upstream.addTransferListener(transferListener)
    override fun getUri(): Uri? = upstream.uri
    override fun getResponseHeaders(): Map<String, List<String>> = upstream.responseHeaders
    override fun close() = upstream.close()

    class Factory(private val upstream: DataSource.Factory) : DataSource.Factory {
        override fun createDataSource() = EarlySoundDataSource(upstream.createDataSource())
    }
}

internal fun isServerSegment(path: String?) = path != null && "/hls1/" in path && path.endsWith(".mp4")

/** More than any index of a segment of seconds. */
private const val HEAD_LIMIT = 1 shl 20

/** What comes before the film itself in a segment: up to and with its "moof". */
internal fun segmentHead(read: (ByteArray, Int, Int) -> Int): ByteArray {
    var head = ByteArray(0)
    fun fill(size: Int): Boolean {
        var at = head.size
        if (size <= at) return true
        head = head.copyOf(size)
        while (at < size) {
            val count = read(head, at, size - at)
            if (count == C.RESULT_END_OF_INPUT) {
                head = head.copyOf(at)
                return false
            }
            at += count
        }
        return true
    }

    var box = 0
    while (fill(box + 8)) {
        val size = head.int(box)
        val type = head.type(box)
        if (type == "mdat" || type == "moov" || size < 8 || size > HEAD_LIMIT - box) break
        if (!fill(box + size) || type == "moof") break
        box += size
    }
    return head
}

/** Every "tfdt" (the time a track's piece starts at) below zero, to zero. */
internal fun startAtZero(bytes: ByteArray, from: Int = 0, to: Int = bytes.size) {
    var box = from
    while (box + 8 <= to) {
        val size = bytes.int(box)
        if (size < 8 || size > to - box) return
        when (bytes.type(box)) {
            "moof", "traf" -> startAtZero(bytes, box + 8, box + size)
            // Version 1 holds 64 bits; in 32 nothing says it is below zero.
            "tfdt" -> if (size >= 20 && bytes[box + 8] == 1.toByte() && bytes[box + 12] < 0) {
                bytes.fill(0, box + 12, box + 20)
            }
        }
        box += size
    }
}

private fun ByteArray.int(at: Int) = (0..3).fold(0) { value, i -> (value shl 8) or (this[at + i].toInt() and 0xff) }

private fun ByteArray.type(at: Int) = String(this, at + 4, 4, Charsets.ISO_8859_1)
