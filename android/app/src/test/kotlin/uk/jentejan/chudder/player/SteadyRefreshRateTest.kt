package uk.jentejan.chudder.player

import org.junit.Assert.assertEquals
import org.junit.Test

class SteadyRefreshRateTest {
    private val pixel = listOf(60f, 120.00001f)

    private fun rate(fps: Float, rates: List<Float>) = steadyRefreshRate(fps, rates)

    @Test
    fun `a film goes to the highest rate it divides into`() {
        for (fps in listOf(23.976f, 24f, 29.97f, 30f, 59.94f, 60f)) assertEquals(120f, rate(fps, pixel), 0.01f)
        assertEquals(60f, rate(30f, listOf(60f, 90f)), 0f)
        assertEquals(48f, rate(24f, listOf(48f, 60f, 90f)), 0f)
    }

    @Test
    fun `one it does not divide into goes to the highest`() {
        assertEquals(120f, rate(25f, pixel), 0.01f)
        assertEquals(90f, rate(24f, listOf(60f, 90f)), 0f)
    }

    @Test
    fun `a screen that names no rates is asked for the film's own`() {
        assertEquals(24f, rate(24f, emptyList()), 0f)
    }
}
