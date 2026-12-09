package app.fliphoto.lab

import android.os.Trace
import android.util.Log
import androidx.compose.runtime.Composer
import androidx.compose.runtime.CompositionTracer
import androidx.compose.runtime.InternalComposeTracingApi
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.home.HomeWheelScreen
import app.fliphoto.home.rememberHomeWheelState
import app.fliphoto.wheel.WheelGeometry
import app.fliphoto.wheel.WheelTrace
import kotlinx.coroutines.delay

/**
 * Lab entry for task A (screen `home`).
 *
 *   fp launch home [repeat N] [books N] [start I] [hide I] [orient left|right]
 *
 * - repeat N : the shelf repeated N times in memory (fling / inertia tests). Nothing touches the library.
 * - books N  : only the first N books (0 = empty state, 1 = single book).
 * - start I  : focus book I at start (default: newest year).
 * - hide I   : book I drawn at alpha 0 (what the integrator does during the fly-in).
 *
 * Callbacks log under tag `FpLab` and show a toast. Recomposition counters log under `WheelTrace`.
 */
/** Diagnostic only (`ctrace 1`): every composable function shows up as an atrace section. */
@OptIn(InternalComposeTracingApi::class)
private fun installCompositionTracer() {
    Composer.setTracer(object : CompositionTracer {
        override fun traceEventStart(key: Int, dirty1: Int, dirty2: Int, info: String) {
            Trace.beginSection(info.substringBefore(' ').takeLast(100))
        }
        override fun traceEventEnd() = Trace.endSection()
        override fun isTraceInProgress(): Boolean = true
    })
}

@Composable
fun LabHome(env: LabEnv) {
    val context = LocalContext.current
    remember {
        WheelTrace.enabled = true
        WheelTrace.off = env.args["off"]?.split(',')?.map { it.trim() }?.toSet().orEmpty()
        if (env.args["ctrace"] == "1") installCompositionTracer()
        0
    }
    val repeat = env.args["repeat"]?.toIntOrNull()?.coerceIn(1, 60) ?: 1
    val limit = env.args["books"]?.toIntOrNull()
    val books = remember(env.books, repeat, limit) {
        val base = if (limit != null) env.books.take(limit.coerceAtLeast(0)) else env.books
        if (repeat <= 1) base else (0 until repeat).flatMap { r -> base.map { it.copy(id = "${it.id}#$r") } }
    }
    val start = env.args["start"]?.toIntOrNull()?.let { books.getOrNull(it)?.id }
    val hidden = env.args["hide"]?.toIntOrNull()?.let { books.getOrNull(it)?.id }
    val state = rememberHomeWheelState(initialBookId = start)

    fun say(text: String) {
        Log.i("FpLab", text)
        Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
    }

    remember(books) {
        Log.i("FpLab", "home books=${books.size} " + books.take(12).joinToString { it.wheelLabel })
        0
    }

    // Geometry evidence: once laid out, log where the focused book / neighbours / labels sit.
    // Waits for the wheel to be laid out, then a little longer: at launch the sound engine floods
    // logcat and a streaming reader can get skipped past lines written in the first second.
    LaunchedEffect(state) {
        var tries = 0
        while ((state.wheel?.viewportWidth ?: 0f) <= 0f && tries++ < 600) withFrameNanos { }
        delay(1500)
        val wheel = state.wheel ?: return@LaunchedEffect
        val w = wheel.viewportWidth
        val h = wheel.viewportHeight
        val g = WheelGeometry()
        val n = wheel.nearestIndex
        val lines = (n - 1..n + 1).mapNotNull { i ->
            val pose = wheel.itemPose(i) ?: return@mapNotNull null
            val d = i - n
            "item d=$d cx=%.4fW cy=%.4fW rot=%.1f scale=%.3f | label cx=%.4fW cy=%.4fW".format(
                pose.center.x / w, pose.center.y / w, pose.rotationDeg, pose.scale,
                g.labelCenterX(d.toFloat(), w) / w, g.labelCenterY(d.toFloat(), w, h) / w,
            )
        }
        Log.i("FpLab", "geometry W=$w H=$h pitch=%.4fW focus=$n\n".format(g.pitchPx(w) / w) + lines.joinToString("\n"))
    }

    HomeWheelScreen(
        books = books,
        store = env.store,
        haptics = env.haptics,
        state = state,
        hiddenBookId = hidden,
        onOpenBook = { book, bounds ->
            say("打开 ${book.title}")
            Log.i("FpLab", "onOpenBook id=${book.id} bounds=$bounds")
        },
        onPickCover = { book -> say("换封面 ${book.title}") },
        onOpenTimeline = { say("全部照片") },
        onOpenSettings = { say("设置") },
        onOpenCleanup = { say("清理") },
    )
}
