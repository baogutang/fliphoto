package app.fliphoto.lab

import android.net.Uri
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.Photo
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.DeleteResult
import app.fliphoto.media.settleConfirmed

/**
 * `fp launch settle`: runs [settleConfirmed] (what happens after the system confirmed the move to
 * trash) on fake photos and prints PASS / FAIL lines, also to logcat (tag FpSettle). Nothing
 * touches MediaStore; no real photo is involved.
 */
internal fun runSettleSelfTest(activity: ComponentActivity) {
    val lines = settleSelfTest()
    lines.forEach { Log.i("FpSettle", it) }
    activity.setContent {
        Text(lines.joinToString("\n"), fontSize = 15.sp, modifier = Modifier.fillMaxSize().padding(28.dp))
    }
}

private fun fake(id: Long, size: Long) =
    Photo(id, Uri.parse("content://fake/$id"), 0L, size, 1, 1, "fake$id", "fake")

private fun settleSelfTest(): List<String> {
    val out = mutableListOf<String>()
    fun check(name: String, ok: Boolean) {
        out += (if (ok) "PASS " else "FAIL ") + name
    }

    // Two marked and submitted; a third marked while the system dialog was open.
    val q = DeleteQueue()
    q.mark(fake(1, 100))
    q.mark(fake(2, 200))
    val submitted = q.pending.toList()
    q.mark(fake(3, 400))
    var removed: Set<Long> = emptySet()
    var recorded = 0L
    val r = q.settleConfirmed(submitted, { removed = it }, { recorded += it })
    check("result = 2 items, 300 B", r == DeleteResult(2, 300L))
    check("submitted ids leave the library", removed == setOf(1L, 2L))
    check("cleaned bytes recorded once", recorded == 300L)
    check("item marked during the dialog stays queued", q.pending.map { it.id } == listOf(3L) && q.pendingBytes == 400L)

    // Undone during the dialog: the system already trashed it, so it is settled anyway and
    // must not come back as pending.
    val q2 = DeleteQueue()
    q2.mark(fake(4, 50))
    q2.mark(fake(5, 70))
    val sent2 = q2.pending.toList()
    q2.undoLast()
    val r2 = q2.settleConfirmed(sent2, {}, {})
    check("undone during the dialog still settled", r2 == DeleteResult(2, 120L) && q2.isEmpty)

    // Nothing submitted: no side effects.
    var touched = false
    val r3 = q.settleConfirmed(emptyList(), { touched = true }, { touched = true })
    check("empty submission is a no-op", r3 == DeleteResult(0, 0L) && !touched && q.pending.size == 1)

    out += if (out.all { it.startsWith("PASS") }) "ALL PASS (${out.size})" else "SOME FAILED"
    return out
}
