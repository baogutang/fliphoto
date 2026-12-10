package app.fliphoto.app

import app.fliphoto.cleanup.CleanupCategory
import app.fliphoto.cleanup.CleanupScope
import app.fliphoto.photowheel.PhotoWheelOrder
import app.fliphoto.photowheel.WheelMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WheelModeTest {
    @Test
    fun aDayOfTheCalendarIsForViewingTheCleanupEntriesForCleaning() {
        // Book → a day of the calendar.
        val day = WheelScope("year:2026", 2026, 1, 12)
        assertEquals(WheelMode.View, day.mode)
        assertNull(day.cleanupScope)
        // Home → 清理 → 全部.
        val all = WheelScope.cleanup(CleanupScope.All)
        assertEquals(WheelMode.Clean, all.mode)
        assertEquals(CleanupScope.All, all.cleanupScope)
        // A month page → 逐张翻看本月.
        val month = WheelScope.cleanup(CleanupScope("custom:1", 2025, 7))
        assertEquals(WheelMode.Clean, month.mode)
        assertEquals(CleanupScope("custom:1", 2025, 7), month.cleanupScope)
        // A wheel restored from an older version without a category only views.
        assertEquals(WheelMode.View, WheelScope(null, 2026, 1, null).mode)
    }

    @Test
    fun viewingOffersNoRecommendedOrderAndBothStartByDate() {
        assertFalse(WheelMode.View.decides)
        assertTrue(WheelMode.Clean.decides)
        assertEquals(listOf(PhotoWheelOrder.Date, PhotoWheelOrder.Size), WheelMode.View.orders)
        assertTrue(PhotoWheelOrder.Recommended in WheelMode.Clean.orders)
        assertEquals(PhotoWheelOrder.Date, WheelMode.View.defaultOrder)
        assertEquals(PhotoWheelOrder.Date, WheelMode.Clean.defaultOrder)
    }

    @Test
    fun routesKeepTheirScopeAcrossTheSavedStack() {
        val routes = listOf(
            Route.Cleanup(),
            Route.Cleanup(CleanupScope(null, 2026, 1)),
            Route.Cleanup(CleanupScope("custom:1", null, null)),
            Route.CleanupGroups(CleanupCategory.Similar),
            Route.CleanupGroups(CleanupCategory.Bursts, CleanupScope(null, 2026, 1)),
            Route.CleanupGrid(CleanupCategory.Screenshots, CleanupScope("custom:1", 2025, 7)),
            Route.Wheel(WheelScope.cleanup(CleanupScope(null, 2026, 1), fromStart = true)),
            Route.Wheel(WheelScope("year:2026", 2026, 1, 12)),
        )
        for (r in routes) assertEquals(r, Route.decode(r.key))
        // Keys saved before scopes existed still open the library-wide pages.
        assertEquals("cleanup", Route.Cleanup().key)
        assertEquals(Route.CleanupGrid(CleanupCategory.LargeFiles), Route.decode("cleanupGrid|LargeFiles"))
        assertEquals(Route.Wheel(WheelScope.cleanup(CleanupScope.All)), Route.decode("wheel|-~-~-~-~All"))
        assertNull(Route.decode("cleanup|-~2026~13"))
    }
}
