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
 * fails at once instead, and the app loads the film again at its place, as
 * after any other break.
 */
@OptIn(UnstableApi::class)
internal class LostPlacePolicy : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        val error = loadErrorInfo.exception as? HttpDataSource.HttpDataSourceException
        val losesPlace = retryLosesPlace(
            opening = error?.type == HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            attempt = loadErrorInfo.errorCount,
            position = loadErrorInfo.loadEventInfo.dataSpec.position,
        )
        return if (losesPlace) C.TIME_UNSET else super.getRetryDelayMsFor(loadErrorInfo)
    }
}

/** From the second [attempt] on it read something, and knows its own place. */
internal fun retryLosesPlace(opening: Boolean, attempt: Int, position: Long) =
    opening && attempt == 1 && position > 0
