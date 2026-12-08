package app.fliphoto.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class PendingDeleteSessionTest {
    @Test
    fun canceledMarksSurviveReentryAndStayUndoable() {
        val session = PendingDeleteSession("book~2026~8~30", listOf(1L, 2L))

        val reopened = session.enter("book~2026~8~30")

        assertSame(session, reopened)
        assertEquals(listOf(1L, 2L), reopened.pendingFor("book~2026~8~30"))
        val undone = reopened.copy(items = reopened.items.dropLast(1))
        assertEquals(listOf(1L), undone.pendingFor("book~2026~8~30"))
    }

    @Test
    fun switchingDateOrSourceReleasesAllMarks() {
        val day = PendingDeleteSession("book~2026~8~30", listOf(1L, 2L))
        val anotherDay = day.enter("book~2026~8~31")
        assertEquals(emptyList<Long>(), anotherDay.items)
        val anotherSource = day.enter("-~-~-~-~Screenshots")
        assertEquals(emptyList<Long>(), anotherSource.items)
        assertEquals(emptyList<Long>(), anotherSource.enter("book~2026~8~30").items)
    }

    @Test
    fun submissionReadsOnlyTheCurrentSession() {
        val day = PendingDeleteSession("book~2026~8~30", listOf(1L))
        assertEquals(emptyList<Long>(), day.pendingFor("book~2026~8~31"))
        assertEquals(emptyList<Long>(), day.pendingFor(null))

        val anotherDay = day.enter("book~2026~8~31").copy(items = listOf(2L))
        assertEquals(listOf(2L), anotherDay.pendingFor("book~2026~8~31"))
        assertEquals(emptyList<Long>(), anotherDay.pendingFor("book~2026~8~30"))
    }

    @Test
    fun submissionDropsMarksOutsideTheCurrentScopeOrNoLongerAccessible() {
        val key = "favorites"
        val marked = PendingDeleteSession(key, listOf(1L, 2L, 3L))
        val reopened = marked.enter(key).retainInScope(setOf(2L, 3L), setOf(1L, 2L, 3L)) { it }
        assertEquals(1, marked.items.size - reopened.items.size)

        val batch = reopened.retainInScope(setOf(2L, 3L), setOf(1L, 3L)) { it }
        assertEquals(1, reopened.items.size - batch.items.size)
        assertEquals(listOf(3L), batch.pendingFor(key))
    }
}
