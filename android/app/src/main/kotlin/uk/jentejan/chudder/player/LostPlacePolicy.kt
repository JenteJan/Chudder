package uk.jentejan.chudder.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy

/**
 * Media3's own retries, except the one that goes to the wrong place.
 *
 * A load whose first connection does not open (a skip while the network is
 * away) is tried again from where the load before it was reading, not from
 * where it was asked to (ProgressiveMediaPeriod, up to 1.11.1 at least): the
 * whole film between the two is then fetched behind a spinner. That one
 * fails at once instead, and the film is loaded again at its place: by the
 * app, as after any other break, or here while it opens (see [OpeningTries]).
 */
@OptIn(UnstableApi::class)
internal class LostPlacePolicy(private val tries: OpeningTries) : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        val error = loadErrorInfo.exception as? HttpDataSource.HttpDataSourceException
        val losesPlace = retryLosesPlace(
            opening = error?.type == HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            attempt = loadErrorInfo.errorCount,
            position = loadErrorInfo.loadEventInfo.dataSpec.position,
        )
        if (!losesPlace) return super.getRetryDelayMsFor(loadErrorInfo)
        tries.refused()
        return C.TIME_UNSET
    }
}

/**
 * A film that has not played yet also reads far from its start: its index at
 * the end, the place it is resumed at. One bad connection there is no
 * failure to open it: it is prepared again at its place, as often and as
 * soon as Media3 would have tried the load again.
 *
 * Loads are refused on Media3's loading thread, the rest is the player's.
 */
internal class OpeningTries {
    @Volatile
    private var wasRefused = false
    private var hasPlayed = false
    private var tries = 0

    /** Another film, or the same one loaded again. */
    fun opens() {
        wasRefused = false
        hasPlayed = false
        tries = 0
    }

    fun plays() {
        hasPlayed = true
    }

    fun refused() {
        wasRefused = true
    }

    /** The player failed: how long until it is prepared again, null when that is not for here. */
    fun delayMsAfterError(): Long? {
        val ours = wasRefused && !hasPlayed && tries < MOST
        wasRefused = false
        return if (ours) 1000L * tries++ else null
    }

    private companion object {
        const val MOST = DefaultLoadErrorHandlingPolicy.DEFAULT_MIN_LOADABLE_RETRY_COUNT
    }
}

/** From the second [attempt] on it read something, and knows its own place. */
internal fun retryLosesPlace(opening: Boolean, attempt: Int, position: Long) =
    opening && attempt == 1 && position > 0
