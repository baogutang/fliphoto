package app.fliphoto.lab

import android.app.Activity
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import android.view.FrameMetrics
import android.view.MotionEvent
import android.view.View
import android.view.Window
import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import app.fliphoto.book.BookDiagnostics
import app.fliphoto.book.BookScreen
import app.fliphoto.book.rememberBookState
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.data.Photo
import kotlinx.coroutines.delay

private const val TAG = "FpBook"

/**
 * Lab entry owned by task B 翻书引擎与月历.
 *
 * Args (all optional):
 *  - `book <id>`      open that book (default: the newest year book)
 *  - `page N`         start on page N (0 = cover, 1.. = months)
 *  - `fill 1`         synthetic test data: every day of every month gets a (real) photo
 *  - `autoflip N`     after 1.5 s, turn N pages one by one (programmatic, for gfx numbers)
 *  - `jump N`         after 1.5 s, flip straight to page N (several leaves in the air)
 *  - `spreadbox 1`    outline the spread bounds reported by onSpreadPlaced in blue
 *  - `riffle N`       after 1.5 s, inject N quick flicks (48 ms each, 90 ms apart) through the
 *                     real touch path; adb input is too slow to get several leaves in the air
 *  - `frames 1`       log every frame slower than 11 ms with its phase breakdown
 *
 * Tapping a day draws the reported cell bounds in red. Diagnostics go to logcat tag FpBook.
 */
@Composable
fun LabBook(env: LabEnv) {
    val context = LocalContext.current
    val base = remember(env.books, env.args) {
        env.args["book"]?.let { id -> env.books.firstOrNull { it.id == id } }
            ?: env.books.filter { it.kind == BookKind.YEAR }.maxByOrNull { it.year ?: 0 }
            ?: env.books.firstOrNull()
    }
    if (base == null) {
        LabPlaceholder("没有可用的书")
        return
    }
    val fill = env.args["fill"] == "1"
    val book = remember(base, fill, env.photos) { if (fill) filled(base, env.photos) else base }
    val index = env.books.indexOf(base).coerceAtLeast(0)
    val state = rememberBookState(book.id, initialPage = env.args["page"]?.toIntOrNull() ?: 0)

    LaunchedEffect(book) {
        Log.i(TAG, "book ${book.id} '${book.title}' kind=${book.kind} months=${book.months.size} photos=${book.photos.size} fill=$fill")
        book.months.forEachIndexed { i, m ->
            val days = m.days.filterValues { it.isNotEmpty() }
            Log.i(TAG, "  page ${i + 1}: ${m.year}-${m.month} photos=${m.photos.size} days=${days.size} first=${m.firstDayOfWeekMon} dim=${m.daysInMonth}")
        }
    }
    LaunchedEffect(Unit) {
        while (true) {
            delay(1000)
            Log.i(TAG, "diag page=${state.currentPage} flipping=${state.isFlipping} ${BookDiagnostics.summary()}")
        }
    }
    LaunchedEffect(env.args) {
        val auto = env.args["autoflip"]?.toIntOrNull()
        val jump = env.args["jump"]?.toIntOrNull()
        if (auto == null && jump == null) return@LaunchedEffect
        delay(env.args["wait"]?.toLongOrNull() ?: 1500L)
        if (jump != null) {
            Log.i(TAG, "jump to $jump")
            state.flipTo(jump)
        }
        if (auto != null) {
            Log.i(TAG, "autoflip $auto")
            repeat(auto) {
                state.flipTo(state.currentPage + 1)
                delay(300)
            }
            Log.i(TAG, "autoflip done page=${state.currentPage}")
        }
    }

    val view = LocalView.current
    LaunchedEffect(env.args) {
        val n = env.args["riffle"]?.toIntOrNull() ?: return@LaunchedEffect
        delay(env.args["wait"]?.toLongOrNull() ?: 1500L)
        Log.i(TAG, "riffle $n from page ${state.currentPage}")
        repeat(n) {
            injectFlick(view, 0.85f, 0.15f, 0.5f, 48L)
            delay(90)
        }
        delay(1500)
        Log.i(TAG, "riffle done page=${state.currentPage}")
    }
    if (env.args["frames"] == "1") FrameLogger()
    DisposableEffect(Unit) {
        BookDiagnostics.events = { Log.i(TAG, "sfx ${android.os.SystemClock.uptimeMillis()} $it") }
        onDispose { BookDiagnostics.events = null }
    }

    var cellBox by remember { mutableStateOf<Rect?>(null) }
    var spreadBox by remember { mutableStateOf<Rect?>(null) }
    var origin by remember { mutableStateOf(Offset.Zero) }
    val showSpread = env.args["spreadbox"] == "1"

    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { origin = it.positionInRoot() }
            .drawWithContent {
                drawContent()
                val stroke = Stroke(width = 4f)
                cellBox?.let { r ->
                    drawRect(Color.Red, r.topLeft - origin, r.size, style = stroke)
                }
                if (showSpread) {
                    spreadBox?.let { r ->
                        drawRect(Color(0xFF2D6CDF), r.topLeft - origin, r.size, style = stroke)
                    }
                }
            },
    ) {
        BookScreen(
            book = book,
            bookIndexHint = index,
            store = env.store,
            haptics = env.haptics,
            sounds = env.sounds,
            state = state,
            onBack = {
                Log.i(TAG, "onBack")
                Toast.makeText(context, "返回", Toast.LENGTH_SHORT).show()
            },
            onOpenDay = { month, day, bounds ->
                Log.i(TAG, "onOpenDay ${month.year}-${month.month}-$day photos=${month.days[day]?.size ?: 0} bounds=$bounds")
                cellBox = bounds
            },
            onOpenAllPhotos = {
                Log.i(TAG, "onOpenAllPhotos")
                Toast.makeText(context, "全部照片", Toast.LENGTH_SHORT).show()
            },
            onCleanMonth = { month ->
                Log.i(TAG, "onCleanMonth ${month?.let { "${it.year}-${it.month}" } ?: "all"}")
                Toast.makeText(context, "清理 ${month?.let { app.fliphoto.stage.LocalizedFormats(context).month(it.month) } ?: "相册"}", Toast.LENGTH_SHORT).show()
            },
            onSpreadPlaced = { bounds ->
                Log.i(TAG, "onSpreadPlaced $bounds w=${bounds.width} h=${bounds.height}")
                spreadBox = bounds
            },
        )
    }
}

/** Every day of every month gets photos from the real library (read only, nothing is changed). */
private fun filled(book: BookCollection, all: List<Photo>): BookCollection {
    val stills = all.filter { !it.isVideo }.ifEmpty { all }
    if (stills.isEmpty()) return book
    val videos = all.filter { it.isVideo }
    var cursor = 0
    val months = book.months.map { m ->
        val days = (1..m.daysInMonth).associateWith { d ->
            val n = when {
                d % 7 == 3 -> 4
                d % 5 == 0 -> 2
                else -> 1
            }
            buildList {
                if (d % 9 == 4 && videos.isNotEmpty()) add(videos[(cursor++) % videos.size])
                repeat(n) { add(stills[(cursor++) % stills.size]) }
            }
        }
        m.copy(days = days, photos = days.values.flatten())
    }
    return book.copy(id = book.id + ":fill", months = months, photos = months.flatMap { it.photos })
}

/** One horizontal flick at height [y] (fractions of the view), delivered like real touches. */
private suspend fun injectFlick(view: View, x0: Float, x1: Float, y: Float, durMs: Long) {
    val w = view.width.toFloat()
    val h = view.height.toFloat()
    val down = SystemClock.uptimeMillis()
    fun send(action: Int, t: Long, fx: Float) {
        val e = MotionEvent.obtain(down, t, action, fx * w, y * h, 0)
        view.dispatchTouchEvent(e)
        e.recycle()
    }
    send(MotionEvent.ACTION_DOWN, down, x0)
    val steps = 6
    for (i in 1..steps) {
        delay(durMs / steps)
        send(MotionEvent.ACTION_MOVE, SystemClock.uptimeMillis(), x0 + (x1 - x0) * i / steps)
    }
    send(MotionEvent.ACTION_UP, SystemClock.uptimeMillis(), x1)
}

/** Logs frames over 11 ms with where the time went (UI thread phases vs render thread / GPU). */
@Composable
private fun FrameLogger() {
    val activity = LocalContext.current as? Activity ?: return
    DisposableEffect(activity) {
        val thread = HandlerThread("FpBookFrames").apply { start() }
        var n = 0
        val motionTotals = ArrayList<Double>()
        val listener = Window.OnFrameMetricsAvailableListener { _, m, _ ->
            n++
            val total = m.getMetric(FrameMetrics.TOTAL_DURATION) / 1e6
            // Frames driven by the book's frame loop (a leaf flying, a landing settling).
            val moving = app.fliphoto.book.BookDiagnostics.wasMotion(m.getMetric(FrameMetrics.VSYNC_TIMESTAMP))
            if (moving) {
                motionTotals += total
                if (motionTotals.size % 60 == 0) {
                    val sorted = motionTotals.sorted()
                    Log.i(
                        TAG,
                        "motion frames=${sorted.size} p50=${"%.1f".format(sorted[sorted.size / 2])} " +
                            "p95=${"%.1f".format(sorted[(sorted.size * 95) / 100])} max=${"%.1f".format(sorted.last())} " +
                            "over16=${sorted.count { it > 16.0 }} over11=${sorted.count { it > 11.0 }}",
                    )
                }
            }
            if (total > 11.0) {
                fun ms(id: Int) = "%.1f".format(m.getMetric(id) / 1e6)
                Log.i(
                    TAG,
                    "slow frame #$n ${if (moving) "MOTION" else "still"} total=${"%.1f".format(total)} delay=${ms(FrameMetrics.UNKNOWN_DELAY_DURATION)} " +
                        "input=${ms(FrameMetrics.INPUT_HANDLING_DURATION)} anim=${ms(FrameMetrics.ANIMATION_DURATION)} " +
                        "layout=${ms(FrameMetrics.LAYOUT_MEASURE_DURATION)} draw=${ms(FrameMetrics.DRAW_DURATION)} " +
                        "sync=${ms(FrameMetrics.SYNC_DURATION)} cmd=${ms(FrameMetrics.COMMAND_ISSUE_DURATION)} " +
                        "swap=${ms(FrameMetrics.SWAP_BUFFERS_DURATION)} gpu=${ms(FrameMetrics.GPU_DURATION)}",
                )
            }
        }
        activity.window.addOnFrameMetricsAvailableListener(listener, Handler(thread.looper))
        onDispose {
            activity.window.removeOnFrameMetricsAvailableListener(listener)
            thread.quitSafely()
        }
    }
}
