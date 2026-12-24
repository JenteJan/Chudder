package uk.jentejan.chudder.player

import org.junit.Assert.assertFalse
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
}
