package uk.jentejan.chudder.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LostPlacePolicyTest {
    @Test
    fun `a skip that finds no connection is not retried from the old place`() =
        assertTrue(retryLosesPlace(opening = true, attempt = 1, position = 400_000_000))

    @Test
    fun `a stream cut while reading goes on from where it was`() {
        assertFalse(retryLosesPlace(opening = false, attempt = 1, position = 400_000_000))
        assertFalse(retryLosesPlace(opening = true, attempt = 2, position = 400_000_000))
    }

    @Test
    fun `a load from the start has no place to lose`() =
        assertFalse(retryLosesPlace(opening = true, attempt = 1, position = 0))

    @Test
    fun `one bad connection while a film opens is tried again in silence`() {
        val tries = OpeningTries().apply { opens() }
        val delays = List(5) {
            tries.refused()
            tries.delayMsAfterError()
        }
        assertEquals(listOf(0L, 1000L, 2000L, null, null), delays)
        tries.opens()
        tries.refused()
        assertEquals(0L, tries.delayMsAfterError())
    }

    @Test
    fun `a film that has played is the app's to bring back`() {
        val tries = OpeningTries().apply { opens(); plays() }
        tries.refused()
        assertNull(tries.delayMsAfterError())
    }

    @Test
    fun `an error of another kind is told at once`() {
        val tries = OpeningTries().apply { opens() }
        assertNull(tries.delayMsAfterError())
        tries.refused()
        tries.opens()
        assertNull(tries.delayMsAfterError())
    }
}
