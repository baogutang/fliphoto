package app.fliphoto.app

import android.os.SystemClock
import android.util.Log
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import app.fliphoto.BuildConfig

/**
 * Tap-to-motion timing for the transitions, logged under the tag `FpPerf` (debug and perf builds
 * only; [BuildConfig.PERF_TRACE] is false in release, so this compiles away there).
 *
 * The root records when a finger left the screen ([up]) or back was pressed ([back]); the first
 * frame that draws a transition away from its resting value calls [moved], which logs the time
 * between the two as measured on the UI thread during that frame's draw.
 */
object PerfTrace {
    const val ENABLED: Boolean = BuildConfig.PERF_TRACE

    private var pendingAt = 0L
    private var pendingWhat = ""

    /** A finger lifted at [eventUptimeMs] (the event's own time). */
    fun up(eventUptimeMs: Long) {
        if (!ENABLED) return
        pendingAt = eventUptimeMs
        pendingWhat = "tap"
    }

    fun back() {
        if (!ENABLED) return
        pendingAt = SystemClock.uptimeMillis()
        pendingWhat = "back"
    }

    /** Called from draw / layer lambdas; cheap when nothing is pending. */
    fun moved(what: String) {
        if (!ENABLED || pendingAt == 0L) return
        val dt = SystemClock.uptimeMillis() - pendingAt
        val cause = pendingWhat
        pendingAt = 0L
        if (dt > 1500L) return
        Log.i("FpPerf", "$cause -> $what moving after $dt ms")
    }

    /** One line of free-form timing (e.g. how long a screen's first frame took). */
    fun note(text: String) {
        if (!ENABLED) return
        Log.i("FpPerf", text)
    }

    /** Milliseconds since [startNanos], for [note]. */
    fun since(startNanos: Long): String = "%.1f".format((System.nanoTime() - startNanos) / 1e6)
}

/**
 * Perf trace only: logs a measure of this node that took over 2 ms (children composed during
 * measure, as in lazy lists and BoxWithConstraints, included).
 */
fun Modifier.traceMeasure(name: String): Modifier = if (!PerfTrace.ENABLED) this else layout { m, c ->
    val t0 = System.nanoTime()
    val p = m.measure(c)
    val dt = System.nanoTime() - t0
    if (dt > 2_000_000L) PerfTrace.note("$name measure ${"%.1f".format(dt / 1e6)} ms")
    layout(p.width, p.height) { p.place(0, 0) }
}
