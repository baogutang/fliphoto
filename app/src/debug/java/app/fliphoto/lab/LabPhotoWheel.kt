package app.fliphoto.lab

import android.os.Trace
import android.util.Log
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composer
import androidx.compose.runtime.CompositionTracer
import androidx.compose.runtime.InternalComposeTracingApi
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.BookKind
import app.fliphoto.data.Photo
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.rememberSimilarIndex
import app.fliphoto.photowheel.PhotoWheelDebug
import app.fliphoto.photowheel.PhotoWheelRequest
import app.fliphoto.photowheel.PhotoWheelScreen
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import app.fliphoto.wheel.WheelTrace
import kotlinx.coroutines.delay

/**
 * Lab entry for task D (screen `wheel`): the photo wheel on real photos.
 *
 *   fp launch wheel [month N] [start <photoId>] [repeat N] [dup N] [similar 0] [orient left|right] [ctrace 1]
 *
 * - default: every photo of the newest year book.
 * - month N   : only month N (1..12) of that year.
 * - start ID  : photo selected on entry.
 * - repeat N  : the range N times over, in memory only (each copy a new id, 400 days earlier).
 * - dup N     : every still N times at the same moment (copies share the picture): similar groups.
 * - similar 0 : skip the similar-photo pass (performance runs on repeated data).
 *
 * Nothing here can delete anything: "移到最近删除" and leaving with a non-empty queue only show a
 * toast (tag `FpLab`). The queue lives in the lab, so it survives leaving and re-entering.
 */
@Composable
fun LabPhotoWheel(env: LabEnv) {
    val context = LocalContext.current
    remember {
        WheelTrace.enabled = true
        WheelTrace.off = env.args["off"]?.split(',')?.map { it.trim() }?.toSet().orEmpty()
        PhotoWheelDebug.trace = true
        PhotoWheelDebug.skipSimilar = env.args["similar"] == "0"
        if (env.args["ctrace"] == "1") installWheelCompositionTracer()
        0
    }
    val queue = remember { DeleteQueue() }
    val similar = rememberSimilarIndex(context)

    val book = remember(env.books) { env.books.filter { it.kind == BookKind.YEAR && it.year != null }.maxByOrNull { it.year ?: 0 } }
    val month = env.args["month"]?.toIntOrNull()?.takeIf { it in 1..12 }
    val repeat = env.args["repeat"]?.toIntOrNull()?.coerceIn(1, 200) ?: 1
    val dup = env.args["dup"]?.toIntOrNull()?.coerceIn(1, 6) ?: 1
    val items = remember(book, month, repeat, dup, env.photos) {
        val base: List<Photo> = when {
            book == null -> env.photos
            month != null -> book.months.firstOrNull { it.month == month }?.photos.orEmpty()
            else -> book.photos
        }
        val dupped = if (dup <= 1) base else base.flatMap { p ->
            if (p.isVideo) listOf(p) else (0 until dup).map { k ->
                if (k == 0) p else p.copy(id = p.id + k * 10_000_000_000L, dateMillis = p.dateMillis + k * 1000L)
            }
        }
        if (repeat <= 1) dupped else (0 until repeat).flatMap { r ->
            dupped.map { p ->
                if (r == 0) p else p.copy(id = p.id + r * 1_000_000_000_000L, dateMillis = p.dateMillis - r * 400L * 86_400_000L)
            }
        }
    }
    val title = when {
        month != null -> MonthNames[month - 1]
        book?.year != null -> "${book.year}"
        else -> "全部"
    }
    val start = env.args["start"]?.toLongOrNull()
    val request = remember(items, start, title) { PhotoWheelRequest(items, start, title) }

    var inside by remember { mutableStateOf(true) }
    var visits by remember { mutableIntStateOf(0) }

    fun say(text: String) {
        Log.i("FpLab", text)
        Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
    }

    // A moment later, so it is not lost when `fp launch` clears the log after the first frame.
    LaunchedEffect(items) {
        delay(1200)
        Log.i("FpLab", "wheel items=${items.size} title=$title stills=${items.count { !it.isVideo }} videos=${items.count { it.isVideo }}")
        if (book != null) Log.i("FpLab", "months of ${book.year}: " + book.months.joinToString(" ") { "${it.month}=${it.photos.size}" })
    }

    if (inside) {
        key(visits) {
            PhotoWheelScreen(
                request = request,
                store = env.store,
                haptics = env.haptics,
                sounds = env.sounds,
                deleteQueue = queue,
                similar = similar,
                onBack = {
                    Log.i("FpLab", "onBack pending=${queue.pending.size}")
                    inside = false
                },
                onCommitDeletes = { finished ->
                    say("移到最近删除 ${queue.pending.size} 项（实验室只提示，不删除）")
                    Log.i("FpLab", "onCommitDeletes ids=${queue.pending.map { it.id }}")
                    finished()
                },
            )
        }
    } else {
        Box(Modifier.fillMaxSize().background(Stage.Night.bg), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text("已离开转盘 · 待删 ${queue.pending.size} 项", style = Stage.body(15.sp, Stage.Night.inkSoft))
                StagePill("重新进入", {
                    visits++
                    inside = true
                }, atmosphere = Stage.Night)
                StagePill("清空待删", { queue.clear() }, atmosphere = Stage.Night)
            }
        }
    }
}

private val MonthNames = listOf("一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月")

/** Diagnostic only (`ctrace 1`): every composable function shows up as an atrace section. */
@OptIn(InternalComposeTracingApi::class)
private fun installWheelCompositionTracer() {
    Composer.setTracer(object : CompositionTracer {
        override fun traceEventStart(key: Int, dirty1: Int, dirty2: Int, info: String) {
            Trace.beginSection(info.substringBefore(' ').takeLast(100))
        }
        override fun traceEventEnd() = Trace.endSection()
        override fun isTraceInProgress(): Boolean = true
    })
}
