package uk.jentejan.chudder.utility

import android.app.Activity
import android.os.Build
import android.view.Display
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Puts the screen at the refresh rate of the film playing, and back again.
 *
 * A 24 fps film on a 60 Hz screen is shown 2, 3, 2, 3 refreshes a frame, and
 * on a slow box the pattern breaks: measured on a Chromecast HD, one frame in
 * ten held for four refreshes and one in ten for one - a judder in every pan,
 * with no frame dropped. At 24 Hz each frame is shown exactly once.
 *
 * Through the window's preferred display mode, as Kodi does: it switches
 * whatever the system's own "match content frame rate" says, on every Android
 * version a television runs. The screen goes black for a moment while the TV
 * changes mode, which is why it is a setting.
 */
object DisplayModeMatch {
    /** The mode a film asked for, or 0 for none. */
    private var requested = 0

    /** Switches to the mode at the same size whose rate fits [fps], if any. */
    fun apply(activity: Activity, fps: Double): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || fps <= 0) return false
        val display = currentDisplay(activity) ?: return false
        val active = display.mode
        val sameSize = display.supportedModes.filter {
            it.physicalWidth == active.physicalWidth && it.physicalHeight == active.physicalHeight
        }
        // Already even - 60 Hz for a 30 fps episode: no black moment for it.
        val best = (if (score(active.refreshRate.toDouble(), fps) != null) active else null)
            ?: sameSize
                .mapNotNull { mode -> score(mode.refreshRate.toDouble(), fps)?.let { mode to it } }
                .minByOrNull { it.second }
                ?.first ?: return false
        if (best.modeId == active.modeId && requested == 0) return true
        requested = best.modeId
        setMode(activity, best.modeId)
        return true
    }

    /** Back to whatever the system chooses. */
    fun clear(activity: Activity) {
        if (requested == 0) return
        requested = 0
        setMode(activity, 0)
    }

    /**
     * How well a refresh rate shows a frame rate, lower is better; null when
     * it does not. An exact match first (23.976 for 23.976, not 24, which
     * would repeat a frame every 42 seconds), then a whole multiple: 50 Hz
     * for 25 fps, 60 for 30.
     */
    private fun score(refresh: Double, fps: Double): Double? {
        val multiple = (refresh / fps).roundToInt()
        if (multiple < 1 || multiple > 4) return null
        val error = abs(refresh - fps * multiple) / refresh
        if (error > 0.0005) return null
        return multiple + error * 1000
    }

    /**
     * The HDR formats the screen takes ("hdr10", "hlg", "dolbyVision",
     * "hdr10plus"): an HDR film in the video's own layer goes to the TV as
     * HDR when its format is among them - the layer carries the stream's own
     * colour space, and the system switches the output for it.
     */
    @Suppress("DEPRECATION")
    fun hdrTypes(activity: Activity): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return emptyList()
        val types: IntArray = currentDisplay(activity)?.hdrCapabilities?.supportedHdrTypes ?: return emptyList()
        val names = ArrayList<String>()
        for (type in types) {
            when (type) {
                Display.HdrCapabilities.HDR_TYPE_HDR10 -> names.add("hdr10")
                Display.HdrCapabilities.HDR_TYPE_HLG -> names.add("hlg")
                Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION -> names.add("dolbyVision")
                Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS -> names.add("hdr10plus")
            }
        }
        return names
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(activity: Activity): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) activity.display else activity.windowManager.defaultDisplay

    private fun setMode(activity: Activity, modeId: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        activity.runOnUiThread {
            val attributes = activity.window.attributes
            if (attributes.preferredDisplayModeId == modeId) return@runOnUiThread
            attributes.preferredDisplayModeId = modeId
            activity.window.attributes = attributes
        }
    }
}
