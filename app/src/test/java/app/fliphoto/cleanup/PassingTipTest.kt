package app.fliphoto.cleanup

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PassingTipTest {
    private class Tip {
        val show = MutableStateFlow(false)
        val touches = MutableStateFlow(0)
        var shown = 0
        val visible = mutableListOf<Boolean>()

        suspend fun pass(millis: Long) = passTip(show, touches, { shown++ }, { visible += it }, millis)
    }

    @Test
    fun waitsUntilAskedThenRecordsItAsSeenAndFadesOnItsOwn() = runBlocking {
        val tip = Tip()
        val job = launch { tip.pass(millis = 80) }
        repeat(5) { yield() }
        assertEquals(0, tip.shown)
        assertEquals(emptyList<Boolean>(), tip.visible)

        tip.show.value = true
        withTimeout(2_000) { job.join() }
        assertEquals(1, tip.shown)
        assertEquals(listOf(true, false), tip.visible)
    }

    @Test
    fun theNextTouchHidesItAtOnce() = runBlocking {
        val tip = Tip()
        tip.show.value = true
        val job = launch { tip.pass(millis = 60_000) }
        while (tip.visible.isEmpty()) yield()
        assertEquals(listOf(true), tip.visible)

        tip.touches.value++
        withTimeout(2_000) { job.join() }
        assertEquals(listOf(true, false), tip.visible)
        assertEquals(1, tip.shown)
    }

    @Test
    fun touchesBeforeItAppearsDoNotHideIt() = runBlocking {
        val tip = Tip()
        tip.touches.value = 3
        tip.show.value = true
        val job = launch { tip.pass(millis = 60_000) }
        repeat(20) { yield() }
        assertEquals(listOf(true), tip.visible)
        job.cancel()
    }

    @Test
    fun neverShowsWhenNotAsked() = runBlocking {
        val tip = Tip()
        assertNull(withTimeoutOrNull(100) { tip.pass(millis = 10) })
        assertEquals(0, tip.shown)
        assertEquals(emptyList<Boolean>(), tip.visible)
    }
}
