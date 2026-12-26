package uk.jentejan.chudder.player

import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The refresh rate to ask of a phone's screen for a film of [fps], out of the
 * [rates] it has: the highest the film divides into, or else the highest.
 *
 * Asked for the film's own 24, a Pixel 8 goes to 60 Hz: its system does not
 * let so low a rate ask for 120 (`frame_rate_multiple_threshold`). That shows
 * the film unevenly, and every touch and every control that fades takes the
 * screen to 120 and back. An OLED screen's dark colours differ a little
 * between the two, so in a dark room the whole picture jumped each time. The
 * highest rate is where a touch takes it anyway.
 */
internal fun steadyRefreshRate(fps: Float, rates: List<Float>): Float {
    val even = rates.filter { rate ->
        val times = (rate / fps).roundToInt()
        times >= 1 && abs(rate - fps * times) / rate < 0.002f
    }
    return even.maxOrNull() ?: rates.maxOrNull() ?: fps
}
