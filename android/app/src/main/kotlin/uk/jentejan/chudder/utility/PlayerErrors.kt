package uk.jentejan.chudder.utility

import PlayerError
import PlayerErrorTrack
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer

private val address = Regex("""[a-zA-Z][a-zA-Z0-9+.\-]*://\S+""")
private val secret =
    Regex("""(api_?key|token|authorization|x-emby-[a-z]+)\s*[=:]\s*[^\s&,;]+""", RegexOption.IGNORE_CASE)
private val ip = Regex("""\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b""")
// IPv6, full or with "::" (after IPv4, so a mapped address loses its IPv4
// part first); not a time, nor a Kotlin name such as Foo::bar.
private val ipv6 = Regex(
    """(?<![\w:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|""" +
        """(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?)(?![\w:])"""
)
private val host = Regex("""\b(?:[a-zA-Z0-9\-]+\.)+[a-zA-Z]{2,}(?::\d+)?\b""")

/**
 * [message] without addresses, host names or keys, short: Media3's messages
 * and their causes name the server and sometimes the stream with its key.
 * Mirrors redactPlayerMessage on the Dart side.
 */
fun redactPlayerMessage(message: String): String {
    val redacted = message
        .replace(address, "<url>")
        .replace(secret) { "${it.groupValues[1]}=<hidden>" }
        .replace(ip, "<host>")
        .replace(ipv6, "<host>")
        .replace(host, "<host>")
        .trim()
    return if (redacted.length > 300) redacted.take(300) + "..." else redacted
}

/** [this] and its causes, a bounded few (a cause chain can loop). */
private fun Throwable.causes(): List<Throwable> =
    generateSequence(this) { it.cause?.takeIf { cause -> cause !== it } }.take(10).toList()

/** The server's answer, when the error is an HTTP status it did not like. */
@OptIn(UnstableApi::class)
private fun PlaybackException.httpStatus(): Int? =
    causes().firstNotNullOfOrNull { (it as? HttpDataSource.InvalidResponseCodeException)?.responseCode }

/** The kind of track the failing renderer played, for a renderer error. */
@OptIn(UnstableApi::class)
private fun PlaybackException.track(player: ExoPlayer): PlayerErrorTrack {
    val error = this as? ExoPlaybackException ?: return PlayerErrorTrack.UNKNOWN
    if (error.type != ExoPlaybackException.TYPE_RENDERER) return PlayerErrorTrack.UNKNOWN
    val trackType = error.rendererFormat?.sampleMimeType?.let { MimeTypes.getTrackType(it) }
        ?.takeIf { it != C.TRACK_TYPE_UNKNOWN }
        ?: error.rendererIndex.takeIf { it in 0 until player.rendererCount }
            ?.let { player.getRendererType(it) }
    return when (trackType) {
        C.TRACK_TYPE_VIDEO -> PlayerErrorTrack.VIDEO
        C.TRACK_TYPE_AUDIO -> PlayerErrorTrack.AUDIO
        C.TRACK_TYPE_TEXT -> PlayerErrorTrack.TEXT
        else -> PlayerErrorTrack.UNKNOWN
    }
}

/** What the app is told of [this] error: its code, never an address. */
@OptIn(UnstableApi::class)
fun PlaybackException.toPlayerError(player: ExoPlayer): PlayerError {
    val root = causes().last()
    val text = listOfNotNull(
        message,
        if (root !== this) "${root.javaClass.simpleName}: ${root.message ?: ""}" else null,
    ).joinToString(" / ")
    return PlayerError(
        errorCode = errorCode.toLong(),
        codeName = errorCodeName,
        message = redactPlayerMessage(text),
        httpStatus = httpStatus()?.toLong(),
        track = track(player),
        position = player.currentPosition.coerceAtLeast(0L),
    )
}
