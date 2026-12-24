package uk.jentejan.chudder.utility

import VideoPlayerFit
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout

val VideoPlayerFit?.toExoPlayerFit: Int
    @UnstableApi
    get() = when (this) {
        VideoPlayerFit.FILL -> AspectRatioFrameLayout.RESIZE_MODE_FILL
        VideoPlayerFit.CONTAIN -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        VideoPlayerFit.COVER -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
        null -> AspectRatioFrameLayout.RESIZE_MODE_FIT
    }
