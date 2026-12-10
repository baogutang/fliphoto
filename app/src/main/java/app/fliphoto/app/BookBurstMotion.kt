package app.fliphoto.app

import android.content.Context
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect as AndroidRect
import android.graphics.RectF
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import app.fliphoto.book.BookBurstSnapshot
import app.fliphoto.burst.BurstClock
import app.fliphoto.burst.BurstCurve
import app.fliphoto.burst.BurstEase
import app.fliphoto.burst.BurstFan
import app.fliphoto.burst.BurstFit
import app.fliphoto.burst.BurstPath
import app.fliphoto.burst.BurstPose
import app.fliphoto.burst.BurstQuad
import app.fliphoto.burst.BurstSchedule
import app.fliphoto.burst.BurstSelect
import app.fliphoto.burst.BurstTuning
import app.fliphoto.burst.BurstTween
import app.fliphoto.picker.peekThumb
import app.fliphoto.timeline.GridBurstPort
import app.fliphoto.timeline.GridLayoutSnapshot
import app.fliphoto.timeline.gridThumbSteps
import app.fliphoto.book.BookBurstPort
import java.util.Calendar
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.hypot
import kotlin.math.max

/**
 * The open book bursting into the month grid, and the grid collapsing back into the book
 * (option R: radial kick, arc to the cell, rows landing as a wave).
 *
 * Only photos the reader can see take part: up to [BurstTuning.MAX_PROXIES] flying copies drawn
 * from images already in memory (the thumbnail the page drew, the one a grid cell shows), chosen
 * from the grid cells in view; several photos of one day fan out of its cell one after another. Each copy
 * follows a fixed [BurstPath] from its day cell (progress 0) to its grid cell (progress 1); the burst
 * runs it forwards, the collapse backwards, and an interruption turns it round where it is.
 *
 * Burst: the book flashes out (grows a little and fades in 120 ms) as the copies shoot out; the top
 * row of the grid lands first, the rows below within 80 ms; the cells that do not fly fade in row by
 * row between 0.20 and 0.40 s. Collapse: the same paths backwards, the bottom rows leaving first,
 * everything arriving in the book together as it fades back in.
 *
 * Everything here is read in draw and layer blocks: neither screen recomposes while it runs.
 */
@Stable
class BookBurstMotion {
    /** Seconds since the motion started (slowed down in debug recordings). */
    var time by mutableFloatStateOf(0f)
        private set

    var running by mutableStateOf(false)
        private set

    var opening = true
        private set
    private var resolved = false
    private var reversed = false
    private var soft = false
    private var flight = BurstTuning.PHONE_FLIGHT

    private var proxies: List<Proxy> = emptyList()
    private val flying = HashMap<Long, Proxy>()
    private val schedule = HashMap<Any, Float>()
    private var flashStart = -1f

    private var shellAlpha = BurstTween.constant(1f)
    private var shellScale = BurstTween.constant(1f)
    private var gridBg = BurstTween.constant(1f)
    private var gridChrome = BurstTween.constant(1f)
    private var gridFade = BurstTween.constant(1f)
    private var gridScale = BurstTween.constant(1f)
    private var spreadX = 0f
    private var spreadY = 0f

    private var bookPort: BookBurstPort? = null
    private var startNanos = -1L
    private var lastFrame = 0L
    private var frames = 0
    private var frameSum = 0L
    private var frameMax = 0L
    private var frameLong = 0
    private var gridPort: GridBurstPort? = null
    private var seeds: Map<Long, ImageBitmap> = emptyMap()

    private class Proxy(
        val id: Long,
        val day: Int,
        val cover: Boolean,
        val image: ImageBitmap,
        val book: BurstPose,
        val bookQuad: FloatArray,
        val grid: BurstPose,
        /** Its turn among the photos leaving one day cell (0: the cover). */
        val rank: Int = 0,
        /** The day cell itself (where [book] is, but for the fan). */
        val home: BurstPose = book,
    ) {
        lateinit var path: BurstPath
        var clock: BurstClock = BurstClock.Forward(0f, 1f)
        var opacity: BurstTween = BurstTween.constant(1f)
        var order = 0f

        fun progress(t: Float) = clock.progress(t)
    }

    // ------------------------------------------------------------------ setting up

    /**
     * Before the grid composes its first frame: the grid starts hidden, its cells get the page's
     * thumbnails as stand-ins, and the book stays as it is until the copies leave.
     */
    fun armOpen(book: BookBurstSnapshot?, bookPort: BookBurstPort?, grid: GridBurstPort) {
        reset()
        opening = true
        this.bookPort = bookPort
        gridPort = grid
        seeds = book?.cells?.mapNotNull { c -> c.image?.let { c.photo.id to it } }?.toMap().orEmpty()
        spreadX = book?.centerX ?: 0f
        spreadY = book?.centerY ?: 0f
        gridBg = BurstTween.constant(0f)
        gridChrome = BurstTween.constant(0f)
        gridFade = BurstTween.constant(0f)
        hook(grid)
        time = 0f
        running = true
    }

    /**
     * Burst: the grid's cells in view, in reading order and up to [BurstTuning.MAX_PROXIES], fly
     * from the day cells of their photos; several from one day fan out of it one after another. A
     * cell whose day is not on the page, or whose image is not in memory yet, fades in instead.
     */
    fun startOpen(book: BookBurstSnapshot, grid: GridLayoutSnapshot, context: Context, tablet: Boolean): Boolean {
        startNanos = -1L
        val month = book.month ?: return false
        flight = BurstSchedule.base(tablet)
        val cells = book.cells.associateBy { it.day }
        val top = grid.visibleTop
        val bottom = grid.visibleBottom
        val visible = grid.visibleIndices()
        val cal = Calendar.getInstance()
        val shown = ArrayList<Int>()
        val days = ArrayList<Int>()
        val covers = ArrayList<Boolean>()
        val images = ArrayList<ImageBitmap?>()
        for (i in visible) {
            val photo = grid.photoAt(i) ?: continue
            val r = grid.rectOf(i)
            if (r[1] + r[3] / 2f !in top..bottom) continue
            cal.timeInMillis = photo.dateMillis
            val inMonth = cal.get(Calendar.YEAR) == month.year && cal.get(Calendar.MONTH) + 1 == month.month
            val cell = if (inMonth) cells[cal.get(Calendar.DAY_OF_MONTH)] else null
            val cover = cell != null && cell.photo.id == photo.id
            // Never decoded here: the page's own bitmap for a cover, else what the grid has in memory.
            val image = when {
                cell == null -> null
                cover && cell.image != null -> cell.image
                else -> peekThumb(context, photo, grid.thumbSize)
                    ?: gridThumbSteps.reversed().firstNotNullOfOrNull { peekThumb(context, photo, it) }
            }
            shown += i
            days += if (image != null) cell!!.day else -1
            covers += cover
            images += image
        }
        val picks = BurstSelect.open(days.toIntArray(), covers.toBooleanArray())
        proxies = picks.map { pick ->
            val i = shown[pick.index]
            val cell = cells.getValue(days[pick.index])
            val r = grid.rectOf(i)
            val home = poseOf(cell.quad)
            val quad = fanned(cell.quad, home, BurstFan.offset(pick.rank))
            Proxy(
                grid.photoAt(i)!!.id, cell.day, covers[pick.index], images[pick.index]!!,
                if (pick.rank == 0) home else poseOf(quad), quad,
                BurstPose(r[0] + r[2] / 2f, r[1] + r[3] / 2f, r[2], r[3]),
                pick.rank, home,
            )
        }
        if (proxies.isEmpty()) return false
        spreadX = book.centerX
        spreadY = book.centerY
        plan(book.spread)
        for (p in proxies) {
            // Later photos of a day leave a little later and land on time with their row.
            val delay = BurstFan.delay(p.rank)
            p.clock = BurstClock.Forward(delay, durationOf(p) - delay)
            if (p.rank > 0) p.opacity = BurstTween(0f, 1f, delay, FAN_IN, BurstCurve.EaseOut)
            flying[p.id] = p
        }
        // The cells that do not fly fade in row by row, top to bottom.
        for (i in visible) {
            val key = grid.keyAt(i) ?: continue
            if (key is Long && key in flying) continue
            val r = grid.rectOf(i)
            schedule[key] = BurstSchedule.revealStart((r[1] - top) / max(1f, bottom - top))
        }
        bookPort?.lifted = proxies.filter { it.cover }.map { it.day }.toSet()
        shellAlpha = BurstTween(1f, 0f, 0f, BurstTuning.SHELL_FADE, BurstCurve.EaseOut)
        shellScale = BurstTween(1f, BurstTuning.SHELL_GROWTH, 0f, 0.16f, BurstCurve.EaseOut)
        gridBg = BurstTween(0f, 1f, BurstTuning.SHELL_FADE, 0.18f, BurstCurve.Smooth)
        gridChrome = BurstTween(0f, 1f, 0.25f, 0.15f, BurstCurve.Smooth)
        gridFade = BurstTween.constant(1f)
        flashStart = 0f
        resolved = true
        time = 0f
        return true
    }

    /** [quad] moved by [offset] (fractions of the cell along its own axes, from [BurstFan]). */
    private fun fanned(quad: FloatArray, cell: BurstPose, offset: FloatArray): FloatArray {
        if (offset[0] == 0f && offset[1] == 0f) return quad
        val c = cos(cell.angle)
        val sn = sin(cell.angle)
        val ox = offset[0] * cell.w * c - offset[1] * cell.h * sn
        val oy = offset[0] * cell.w * sn + offset[1] * cell.h * c
        return FloatArray(8) { k -> quad[k] + if (k % 2 == 0) ox else oy }
    }

    /** Reduced motion, or nothing to fly: the book fades out, the grid fades in, growing slightly. */
    fun startSoftOpen() {
        startNanos = -1L
        soft = true
        resolved = true
        bookPort?.lifted = emptySet()
        shellAlpha = BurstTween(1f, 0f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        shellScale = BurstTween.constant(1f)
        gridBg = BurstTween(0f, 1f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridChrome = BurstTween(0f, 1f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridFade = BurstTween(0f, 1f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridScale = BurstTween(BurstTuning.SOFT_SCALE, 1f, 0f, BurstTuning.SOFT_FADE, BurstCurve.EaseOut)
        time = 0f
    }

    /** Before the book shows again under the grid: the book hidden, the grid as it is. */
    fun armClose(bookPort: BookBurstPort?, grid: GridBurstPort) {
        reset()
        opening = false
        this.bookPort = bookPort
        gridPort = grid
        shellAlpha = BurstTween.constant(0f)
        shellScale = BurstTween.constant(BurstTuning.SHELL_GROWTH)
        hook(grid)
        time = 0f
        running = true
    }

    /**
     * Collapse: the photos of the book's month in view fly back to their day cells, the covers
     * first; the others of a day sink into its cell on the way. False when none of them is in view.
     */
    fun startClose(book: BookBurstSnapshot, grid: GridLayoutSnapshot, context: Context, tablet: Boolean): Boolean {
        startNanos = -1L
        val month = book.month ?: return false
        flight = BurstSchedule.base(tablet)
        spreadX = book.centerX
        spreadY = book.centerY
        val cells = book.cells.associateBy { it.day }
        val cal = Calendar.getInstance()
        val covers = ArrayList<Proxy>()
        val others = ArrayList<Proxy>()
        val visible = grid.visibleIndices()
        for (i in visible) {
            val photo = grid.photoAt(i) ?: continue
            val r = grid.rectOf(i)
            // Only cells that show (their middle below the bar) fly; the rest fade with the grid.
            if (r[1] + r[3] / 2f !in grid.visibleTop..grid.visibleBottom) continue
            cal.timeInMillis = photo.dateMillis
            if (cal.get(Calendar.YEAR) != month.year || cal.get(Calendar.MONTH) + 1 != month.month) continue
            val cell = cells[cal.get(Calendar.DAY_OF_MONTH)] ?: continue
            val cover = cell.photo.id == photo.id
            // Preferably the very bitmap the cell shows (already on the GPU), else any size in memory.
            val image = peekThumb(context, photo, grid.thumbSize)
                ?: gridThumbSteps.reversed().firstNotNullOfOrNull { peekThumb(context, photo, it) }
                ?: if (cover) cell.image else null
            image ?: continue
            val p = Proxy(photo.id, cell.day, cover, image, poseOf(cell.quad), cell.quad, BurstPose(r[0] + r[2] / 2f, r[1] + r[3] / 2f, r[2], r[3]))
            if (cover) covers += p else others += p
        }
        proxies = (covers + others).take(BurstTuning.MAX_PROXIES)
        if (proxies.isEmpty()) return false
        plan(book.spread)
        // The same paths backwards: the rows that land last on the way out leave first, so
        // everything arrives in the book at once.
        val arrival = flight + BurstTuning.WAVE
        for (p in proxies) {
            val d = durationOf(p)
            val depart = arrival - d
            p.clock = BurstClock.Backward(depart, d)
            if (!p.cover) p.opacity = BurstTween(1f, 0f, depart + 0.45f * d, 0.14f, BurstCurve.EaseIn)
            flying[p.id] = p
        }
        val top = grid.visibleTop
        val bottom = grid.visibleBottom
        for (i in visible) {
            val key = grid.keyAt(i) ?: continue
            if (key is Long && key in flying) continue
            val r = grid.rectOf(i)
            schedule[key] = BurstSchedule.hideStart((r[1] - top) / max(1f, bottom - top))
        }
        bookPort?.lifted = proxies.filter { it.cover }.map { it.day }.toSet()
        shellAlpha = BurstTween(0f, 1f, arrival - 0.16f, 0.14f, BurstCurve.Smooth)
        shellScale = BurstTween(BurstTuning.SHELL_GROWTH, 1f, arrival - 0.22f, 0.22f, BurstCurve.EaseOut)
        gridBg = BurstTween(1f, 0f, 0.06f, 0.16f, BurstCurve.Smooth)
        gridChrome = BurstTween(1f, 0f, 0f, 0.12f, BurstCurve.EaseOut)
        resolved = true
        time = 0f
        return true
    }

    /** Reduced motion, or the book's month not in view: the grid fades out over the book. */
    fun startSoftClose() {
        startNanos = -1L
        soft = true
        resolved = true
        bookPort?.lifted = emptySet()
        shellAlpha = BurstTween(0f, 1f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        shellScale = BurstTween.constant(1f)
        gridBg = BurstTween(1f, 0f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridChrome = BurstTween(1f, 0f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridFade = BurstTween(1f, 0f, 0f, BurstTuning.SOFT_FADE, BurstCurve.Smooth)
        gridScale = BurstTween(1f, BurstTuning.SOFT_SCALE, 0f, BurstTuning.SOFT_FADE, BurstCurve.EaseIn)
        time = 0f
    }

    /** Sends every copy back to the book from wherever it is (burst interrupted), along its path. */
    fun reverse() {
        if (!opening || reversed) return
        reversed = true
        val now = time
        if (soft || !resolved) {
            val back = if (resolved) max(0.08f, now) else 0.08f
            shellAlpha.retarget(1f, now, 0f, back, BurstCurve.Smooth)
            shellScale.retarget(1f, now, 0f, back, BurstCurve.Smooth)
            gridBg.retarget(0f, now, 0f, back, BurstCurve.Smooth)
            gridChrome.retarget(0f, now, 0f, back, BurstCurve.Smooth)
            gridFade.retarget(0f, now, 0f, back, BurstCurve.Smooth)
            gridScale.retarget(BurstTuning.SOFT_SCALE, now, 0f, back, BurstCurve.Smooth)
            resolved = true
            return
        }
        var arrival = now
        for (p in proxies) {
            val progress = p.clock.progress(now)
            // One still waiting under its day's cover slips back under it.
            if (progress <= 0f && p.rank > 0) p.opacity.retarget(0f, now, 0f, FAN_IN, BurstCurve.EaseIn)
            val rate = p.clock.rate(now)
            val turn = BurstClock.reverse(now, progress, rate, flight)
            p.clock = turn
            var end = now
            while (!turn.isDone(end)) end += 0.01f
            arrival = max(arrival, end)
        }
        val back = arrival - now
        shellAlpha.retarget(1f, now, max(0f, back - 0.16f), 0.14f, BurstCurve.Smooth)
        shellScale.retarget(1f, now, 0f, max(0.12f, back), BurstCurve.EaseOut)
        gridFade.retarget(0f, now, 0f, 0.08f, BurstCurve.EaseOut)
        gridBg.retarget(0f, now, 0f, 0.12f, BurstCurve.EaseOut)
        gridChrome.retarget(0f, now, 0f, 0.08f, BurstCurve.EaseOut)
    }

    /**
     * Runs the motion to its end, one step per frame. A reversed burst carries on from the time it
     * had reached, so every copy turns round where it is.
     */
    suspend fun runFrames(label: String) {
        lastFrame = 0L
        frames = 0
        frameSum = 0L
        frameMax = 0L
        frameLong = 0
        while (true) {
            val done = withFrameNanos { now ->
                if (startNanos < 0L) startNanos = now - (time * 1e9f * BurstTuning.slowdown).toLong()
                if (lastFrame != 0L) {
                    val dt = now - lastFrame
                    frames++
                    frameSum += dt
                    frameMax = max(frameMax, dt)
                    if (dt > LONG_FRAME_NS) frameLong++
                }
                lastFrame = now
                advance((now - startNanos) / 1e9f / BurstTuning.slowdown)
                isComplete
            }
            if (done) break
        }
        if (PerfTrace.ENABLED && frames > 0) {
            PerfTrace.note(
                "burst $label ${"%.0f".format(time * 1000f)} ms: $frames frames, mean ${"%.1f".format(frameSum / frames / 1e6)} ms, " +
                    "max ${"%.1f".format(frameMax / 1e6)} ms, over ${LONG_FRAME_NS / 1_000_000} ms: $frameLong, proxies ${proxies.size}${if (soft) " (fade)" else ""}",
            )
        }
    }

    /** One frame: [seconds] since the start. Lands copies on the page as they arrive. */
    fun advance(seconds: Float) {
        time = seconds
        val port = bookPort ?: return
        if (!resolved || soft) return
        if (!opening || reversed) {
            // Back in the book: a cover that has arrived is the page's own cell again.
            val lifted = port.lifted
            if (lifted.isEmpty()) return
            var keep: HashSet<Int>? = null
            for (p in proxies) {
                if (p.cover && p.day in lifted && p.clock.isDone(seconds) && p.progress(seconds) <= 0f) {
                    if (keep == null) keep = HashSet(lifted)
                    keep.remove(p.day)
                }
            }
            if (keep != null) port.lifted = keep
        }
    }

    val isComplete: Boolean
        get() {
            val t = time
            if (!resolved) return false
            val tweens = listOf(shellAlpha, shellScale, gridBg, gridChrome, gridFade, gridScale).all { it.isDone(t) }
            if (!tweens) return false
            if (opening && !reversed && !soft && t < BurstTuning.REVEAL_TO) return false
            if (flashStart >= 0f && t < flashStart + BurstTuning.FLASH_LENGTH) return false
            return proxies.all { it.clock.isDone(t) && (it.opacity.to > 0f || it.opacity.isDone(t)) }
        }

    /** The grid behind [grid] went away: if the motion belongs to it, it ends here. */
    fun detach(grid: GridBurstPort) {
        if (gridPort === grid) reset()
    }

    /** Ends the motion: the screens draw themselves again, nothing left lifted or hidden. */
    fun reset() {
        running = false
        startNanos = -1L
        proxies = emptyList()
        flying.clear()
        schedule.clear()
        flashStart = -1f
        resolved = false
        reversed = false
        soft = false
        shellAlpha = BurstTween.constant(1f)
        shellScale = BurstTween.constant(1f)
        gridBg = BurstTween.constant(1f)
        gridChrome = BurstTween.constant(1f)
        gridFade = BurstTween.constant(1f)
        gridScale = BurstTween.constant(1f)
        bookPort?.lifted = emptySet()
        gridPort?.reset()
        bookPort = null
        gridPort = null
        seeds = emptyMap()
        time = 0f
    }

    // ------------------------------------------------------------------ planning

    /**
     * One fit for the whole month (how the grid is the calendar turned and spread), then a path,
     * a flight time (lower rows of the grid take longer) and a stacking order per copy.
     */
    private fun plan(spread: Float) {
        val fit = BurstFit.of(proxies.map { floatArrayOf(it.book.cx, it.book.cy, it.grid.cx, it.grid.cy) }, spreadX, spreadY)
        val mx = spreadX + fit.sourceX
        val my = spreadY + fit.sourceY
        var reach = 1f
        var longest = 1f
        var top = Float.MAX_VALUE
        var bottom = -Float.MAX_VALUE
        for (p in proxies) {
            reach = max(reach, hypot(p.book.cx - mx, p.book.cy - my))
            longest = max(longest, hypot(p.grid.cx - p.book.cx, p.grid.cy - p.book.cy))
            top = minOf(top, p.grid.cy)
            bottom = max(bottom, p.grid.cy)
        }
        rowTop = top
        rowSpan = bottom - top
        for (p in proxies) {
            p.path = BurstPath(p.book, p.grid, spreadX, spreadY, fit, spread, reach, longest)
            p.order = hypot(p.home.cx - mx, p.home.cy - my) / reach
        }
        // Drawn nearest the centre last; of one day's photos, the cover on top.
        proxies = proxies.sortedWith(compareBy<Proxy>({ it.order }, { -it.rank }))
    }

    private var rowTop = 0f
    private var rowSpan = 0f

    private fun durationOf(p: Proxy): Float {
        val row = if (rowSpan > 1f) (p.grid.cy - rowTop) / rowSpan else 0f
        return BurstSchedule.flight(flight, row)
    }

    private fun poseOf(q: FloatArray): BurstPose {
        val cx = (q[0] + q[2] + q[4] + q[6]) / 4f
        val cy = (q[1] + q[3] + q[5] + q[7]) / 4f
        val w = (hypot(q[2] - q[0], q[3] - q[1]) + hypot(q[4] - q[6], q[5] - q[7])) / 2f
        val h = (hypot(q[6] - q[0], q[7] - q[1]) + hypot(q[4] - q[2], q[5] - q[3])) / 2f
        return BurstPose(cx, cy, w, h, atan2(q[3] - q[1], q[2] - q[0]))
    }

    // ------------------------------------------------------------------ what the screens read

    private fun hook(grid: GridBurstPort) {
        grid.cellAlpha = { key -> cellAlpha(key) }
        grid.backdropAlpha = { if (running) gridBg.value(time) else 1f }
        grid.chromeAlpha = { if (running) gridChrome.value(time) else 1f }
        grid.contentScale = { if (running) gridScale.value(time) else 1f }
        grid.seed = { id -> seeds[id] }
    }

    private fun cellAlpha(key: Any): Float {
        if (!running) return 1f
        val t = time
        if (!resolved) return if (opening) 0f else 1f
        val fade = gridFade.value(t)
        if (soft) return fade
        val p = if (key is Long) flying[key] else null
        if (p != null) {
            if (!opening) return 0f
            return if (p.progress(t) >= HANDOFF) fade else 0f
        }
        val start = schedule[key]
        return if (opening) {
            // Unscheduled cells (those under the bar) come in last, with the bar's scrim.
            fade * BurstSchedule.revealAlpha(t, start ?: BurstSchedule.revealStart(1f))
        } else {
            BurstSchedule.hideAlpha(t, start ?: 0f)
        }
    }

    fun shellAlpha(port: BookBurstPort?): Float = if (running && port === bookPort) shellAlpha.value(time) else 1f

    /** The open book's layer: fades and grows about the spread's middle as it bursts. */
    fun applyShell(scope: GraphicsLayerScope, port: BookBurstPort?) = with(scope) {
        if (!running || port !== bookPort) return@with
        val t = time
        alpha *= shellAlpha.value(t)
        val s = shellScale.value(t)
        if (s != 1f && size.width > 0f && size.height > 0f) {
            transformOrigin = TransformOrigin(spreadX / size.width, spreadY / size.height)
            scaleX *= s
            scaleY *= s
        }
    }

    private val matrix = Matrix()
    private val src = FloatArray(8)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val srcRect = AndroidRect()
    private val dstRect = RectF()

    /** The flying copies and the faint flash under them. */
    fun draw(scope: DrawScope) = with(scope) {
        val t = time
        if (flashStart >= 0f) {
            val f = BurstTuning.FLASH * BurstEase.kick((t - flashStart) / BurstTuning.FLASH_LENGTH, 1f)
            if (f > 0.001f) drawRect(Color.White, alpha = f)
        }
        if (proxies.isEmpty()) return@with
        val canvas = drawContext.canvas.nativeCanvas
        var moving = false
        for (p in proxies) {
            val progress = p.progress(t)
            var a = p.opacity.value(t)
            if (opening && !reversed) a *= 1f - BurstEase.smooth((progress - HANDOFF) / (1f - HANDOFF))
            if (!opening || reversed) {
                // Landed in the book: the page shows it now.
                if (progress <= 0f && p.clock.isDone(t)) continue
            }
            if (a <= 0.002f) continue
            if (progress > 0f && progress < 1f) moving = true
            val s = p.path.sample(progress)
            val quad = BurstQuad.blend(s.pose, s.scale, p.book, p.bookQuad, p.path.perspective(progress))
            val bmp = p.image.asAndroidBitmap()
            val bookAspect = p.book.w / p.book.h
            val gridAspect = p.grid.w / p.grid.h
            val aspect = bookAspect + (gridAspect - bookAspect) * p.path.cropBlend(progress)
            val crop = BurstQuad.crop(bmp.width.toFloat(), bmp.height.toFloat(), aspect)
            src[0] = crop[0]; src[1] = crop[1]
            src[2] = crop[2]; src[3] = crop[1]
            src[4] = crop[2]; src[5] = crop[3]
            src[6] = crop[0]; src[7] = crop[3]
            if (!matrix.setPolyToPoly(src, 0, quad, 0, 4)) continue
            srcRect.set(crop[0].toInt(), crop[1].toInt(), crop[2].toInt(), crop[3].toInt())
            dstRect.set(crop[0], crop[1], crop[2], crop[3])
            paint.alpha = (a.coerceIn(0f, 1f) * 255f).toInt()
            canvas.save()
            canvas.concat(matrix)
            canvas.drawBitmap(bmp, srcRect, dstRect, paint)
            canvas.restore()
        }
        if (moving) PerfTrace.moved("burst")
    }

    companion object {
        /** From this far along, a copy sits exactly on its grid cell and the cell takes over. */
        const val HANDOFF = 0.9f

        /** A fanned photo comes out from under its day's cover over this (s). */
        const val FAN_IN = 0.05f

        /** A frame interval above this (1.5 × 60 Hz) counts as a dropped frame in the stats. */
        const val LONG_FRAME_NS = 25_000_000L
    }
}

/** The flying copies, over every screen while a burst runs. */
@Composable
fun BookBurstLayer(motion: BookBurstMotion) {
    if (!motion.running) return
    Spacer(Modifier.fillMaxSize().drawBehind { motion.draw(this) })
}

/**
 * While the book bursts, a tap on the grid's collapse button (top left) or on the book's expand
 * button (top right) turns the burst round; everything else stays blocked.
 */
@Composable
fun BurstReverseTargets(onReverse: () -> Unit) {
    Box(Modifier.fillMaxWidth().statusBarsPadding().height(64.dp)) {
        for (align in listOf(Alignment.CenterStart, Alignment.CenterEnd)) {
            Spacer(
                Modifier
                    .align(align)
                    .padding(horizontal = 8.dp)
                    .size(width = 64.dp, height = 64.dp)
                    .pointerInput(onReverse) {
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial).consume()
                            onReverse()
                        }
                    },
            )
        }
    }
}
