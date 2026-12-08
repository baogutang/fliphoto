package app.fliphoto.cleanup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CleanupRulesTest {
    @Test
    fun recommendationPrioritizesGroupsScreenshotsAndThresholds() {
        assertEquals(8, recommendationScore(true, false, false, 0, 0))
        assertEquals(4, recommendationScore(false, true, false, 0, 0))
        assertEquals(2, recommendationScore(false, false, true, 60_000, 0))
        assertEquals(1, recommendationScore(false, false, false, 0, LargeFileBytes))
        assertEquals(0, recommendationScore(false, false, true, 59_999, LargeFileBytes - 1))
        assertEquals(0, recommendationScore(false, false, false, 60_000, 0))
        assertEquals(3, recommendationScore(false, false, true, 60_000, LargeFileBytes))
    }

    @Test
    fun screenshotUsesFolderComponentsAndBucketNames() {
        assertTrue(isCleanupScreenshot("Pictures/Screen shots/2026/", "2026"))
        assertTrue(isCleanupScreenshot("DCIM\\Screenshots", "Recent"))
        assertTrue(isCleanupScreenshot("", "截屏"))
        assertFalse(isCleanupScreenshot("Pictures/Screenshots to edit/", "Camera"))
        assertFalse(isCleanupScreenshot("DCIM/Camera/", "Camera"))
    }

    @Test
    fun explicitBurstsUseBothFilenameAndCaptureTime() {
        fun shot(id: Long, name: String, ms: Long, folder: String = "DCIM/Camera") = BurstShot(id, name, ms, folder)
        assertEquals(
            setOf(1L, 2L),
            burstIds(listOf(
                shot(4, "IMG_20261208_120000_BURST004.jpg", 20_000),
                shot(2, "IMG_20261208_120000_BURST002.jpg", 1_600),
                shot(1, "IMG_20261208_120000_BURST001.jpg", 1_000),
                shot(3, "IMG_20261208_120000_BURST003.jpg", 1_700, "Downloads"),
                shot(5, "IMG_20261208_120000_BURST005.jpg", 0),
                shot(6, "IMG_20261208_120100_BURST001.jpg", 1_800),
            )),
        )
    }

    @Test
    fun unmarkedBurstRequiresThreeConsecutiveCameraFiles() {
        fun shot(id: Long, name: String, millis: Long) = BurstShot(id, name, millis, "Camera")
        assertEquals(
            setOf(1L, 2L, 3L),
            burstIds(listOf(
                shot(1, "DSC_0001.jpg", 1_000),
                shot(2, "DSC_0002.jpg", 1_500),
                shot(3, "DSC_0003.jpg", 2_500),
                shot(4, "DSC_0008.jpg", 2_500),
                shot(5, "DSC_0009.jpg", 2_800),
                shot(6, "cover.png", 2_800),
            )),
        )
    }
}
