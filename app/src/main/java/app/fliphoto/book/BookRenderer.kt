package app.fliphoto.book

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import androidx.compose.runtime.Stable
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import app.fliphoto.stage.Stage
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/** The two recorded halves of one spread. */
@Stable
internal class SpreadLayers(val left: GraphicsLayer, val right: GraphicsLayer)

private const val HALF_PI = (PI / 2).toFloat()
private const val PI_F = PI.toFloat()

/** How far a turning leaf darkens with its tilt, on top of [BookState.LAND_DIM] while in the air. */
private const val LEAF_DIM = 0.11f

/** A leaf reaches its in-air grey within this angle of leaving its side. */
private const val AIR_RAMP = 0.17f

/** Stack phases (portrait), by how far the leaf next to that side has come toward it (0..1). */
private const val QA = 0.50f // the old peek starts tucking in behind the top page
private const val QB = 0.78f // the top page starts sliding out to become the peek

/**
 * Draws the whole book for the current frame: ground shadow, stacks of neighbouring months,
 * cast shadows, turning leaves. Reads leaf positions (plain fields) and [BookState.tick] only
 * here, in the draw phase.
 */
internal class BookRenderer(private val g: BookGeometry) {

    private val matrix = android.graphics.Matrix()
    private val values = FloatArray(9)
    private val unitShadow = Brush.horizontalGradient(
        0f to Color.Black,
        0.35f to Color.Black.copy(alpha = 0.55f),
        1f to Color.Transparent,
        startX = 0f,
        endX = 1f,
    )
    private val unitLight = Brush.horizontalGradient(
        0f to Color.White,
        1f to Color.Transparent,
        startX = 0f,
        endX = 1f,
    )
    private var order = IntArray(16)
    private var orderKey = FloatArray(16)

    // Riffle continuity: the leaf driving each side's stack, and its position when it took over.
    private var leftKey = -1
    private var leftBase = -1f
    private var rightKey = -1
    private var rightBase = -1f

    private val groundShadow: ImageBitmap
    private val groundRect: Rect

    init {
        val w = g.width
        val rw = 0.68f * w
        val rh = 0.56f * w
        val cx = 0.105f * w
        val cy = 0.15f * w
        val blur = 0.055f * w
        val pad = blur * 1.7f
        val s = 0.25f
        val bmp = Bitmap.createBitmap(
            ((rw + 2 * pad) * s).roundToInt(),
            ((rh + 2 * pad) * s).roundToInt(),
            Bitmap.Config.ARGB_8888,
        )
        val c = android.graphics.Canvas(bmp)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.argb(84, 0, 0, 0)
            maskFilter = BlurMaskFilter(blur * s, BlurMaskFilter.Blur.NORMAL)
        }
        c.drawRoundRect(pad * s, pad * s, (pad + rw) * s, (pad + rh) * s, 0.06f * w * s, 0.06f * w * s, paint)
        groundShadow = bmp.asImageBitmap()
        groundRect = Rect(cx - rw / 2 - pad, cy - rh / 2 - pad, cx + rw / 2 + pad, cy + rh / 2 + pad)
    }

    /**
     * @param quality the supersampling the layers were recorded with.
     * @param deep 0..1, opens up the deeper page stacks (landscape).
     */
    fun DrawScope.drawBook(
        state: BookState,
        registry: SnapshotStateMap<Int, SpreadLayers>,
        pages: List<PageModel>,
        quality: Float,
        deep: Float,
    ) {
        state.tick // subscribe to motion
        val count = pages.size
        if (count == 0) return
        val last = count - 1
        val active = state.active
        val eff = state.effective()
        val t = state.currentPage.coerceIn(0, last)
        val n = active.size
        val lift = state.liftSide
        val liftAngle = state.liftAngle
        val board = (pages.firstOrNull() as? CoverModel)?.deepColor ?: Stage.PageBack
        // Landing press: the side a leaf just landed on lies a little flatter for a moment.
        val foldL = -(g.fold - state.press[1])
        val foldR = g.fold - state.press[0]

        val cx = g.centerX
        val cy = g.centerY
        drawContext.canvas.save()
        drawContext.canvas.translate(cx, cy)

        // Ground shadow (pre-blurred, static).
        drawImage(
            groundShadow,
            dstOffset = IntOffset(groundRect.left.roundToInt(), groundRect.top.roundToInt()),
            dstSize = IntSize(groundRect.width.roundToInt(), groundRect.height.roundToInt()),
        )

        // Pages under the leaves: the top page of each side and at most one peeking out beyond.
        val topL = if (n == 0) t else active.first()
        val topR = if (n == 0) t else active.last() + 1
        val shadowSlotL: Float
        val shadowSlotR: Float
        if (deep > 0.01f) {
            // Landscape: deeper stacks fan out continuously.
            val pl = if (n == 0) t.toFloat() else topL + slideLeft(eff[0])
            val pr = if (n == 0) t.toFloat() else (topR - 1) + slideRight(eff[n - 1])
            for (k in max(0, topL - 4)..topL) {
                val s = k - pl
                if (k == 0 && lift == -1 && k == topL) {
                    drawBoard(left = true, color = board, alpha = foldL)
                    continue
                }
                val dim = peekDim(s) + if (k == topL) state.landDim[1] else 0f
                drawHalf(registry, pages, k, right = false, alpha = foldL, slot = s, deep = deep, q = quality, dim = dim)
            }
            for (k in min(last, topR + 4) downTo topR) {
                val s = k - pr
                if (k == last && lift == 1 && k == topR) {
                    drawBoard(left = false, color = board, alpha = foldR)
                    continue
                }
                val dim = peekDim(s) + if (k == topR) state.landDim[0] else 0f
                drawHalf(registry, pages, k, right = true, alpha = foldR, slot = s, deep = deep, q = quality, dim = dim)
            }
            shadowSlotL = topL - pl
            shadowSlotR = topR - pr
        } else {
            // Portrait: never more than one edge per side. As a leaf comes down on a side, the
            // old peek tucks in behind the top page, then the top page slides out to take its place.
            var qL = 0f
            var qR = 0f
            if (n == 0) {
                leftKey = -1
                rightKey = -1
            } else {
                val kl = active.first()
                if (kl != leftKey) {
                    leftBase = if (landedOn(state, leftKey, 1f) && eff[0] > QA) eff[0] else -1f
                    leftKey = kl
                }
                qL = remap(eff[0], leftBase)
                val kr = active.last()
                val qr = 1f - eff[n - 1]
                if (kr != rightKey) {
                    rightBase = if (landedOn(state, rightKey, 0f) && qr > QA) qr else -1f
                    rightKey = kr
                }
                qR = remap(qr, rightBase)
            }
            shadowSlotL = -drawSide(registry, pages, topL, false, qL, foldL, state.landDim[1], quality,
                board = if (topL == 0 && lift == -1) board else null)
            shadowSlotR = drawSide(registry, pages, topR, true, qR, foldR, state.landDim[0], quality,
                board = if (topR == last && lift == 1) board else null)
        }

        // Shadows the turning leaves throw on the pages below.
        for (i in 0 until n) {
            val a = g.angleOf(eff[i])
            castShadow(a, if (a < HALF_PI) shadowSlotR else shadowSlotL, deep)
        }

        // Boundary rubber band: the last right half or the cover's left half lifts a little.
        if (lift != 0 && liftAngle > 0f) {
            if (lift == 1) {
                val a = g.fold + liftAngle
                castShadow(a, 0f, deep, onBoard = true)
                drawLeafFace(registry, pages, last, front = true, a = a, q = quality, origin = 0)
            } else {
                val a = PI_F - g.fold - liftAngle
                castShadow(a, 0f, deep, onBoard = true)
                drawLeafFace(registry, pages, 0, front = false, a = a, q = quality, origin = 1)
            }
        }

        // Turning leaves, the ones closest to upright last.
        if (order.size < n) {
            order = IntArray(n * 2)
            orderKey = FloatArray(n * 2)
        }
        for (i in 0 until n) {
            order[i] = i
            val a = g.angleOf(eff[i])
            // Flattest first; leaves lying level on the right stack with the lower one on top.
            orderKey[i] = abs(a - HALF_PI) + if (a < HALF_PI) active[i] * 1e-5f else -active[i] * 1e-5f
        }
        for (i in 1 until n) { // insertion sort, descending key
            val oi = order[i]
            val ki = orderKey[i]
            var j = i - 1
            while (j >= 0 && orderKey[j] < ki) {
                order[j + 1] = order[j]
                orderKey[j + 1] = orderKey[j]
                j--
            }
            order[j + 1] = oi
            orderKey[j + 1] = ki
        }
        for (o in 0 until n) {
            val i = order[o]
            val k = active[i]
            val a = g.angleOf(eff[i])
            val origin = state.leafOrigin(k)
            if (a < HALF_PI) {
                drawLeafFace(registry, pages, k, front = true, a = a, q = quality, origin = origin)
            } else {
                drawLeafFace(registry, pages, k + 1, front = false, a = a, q = quality, origin = origin)
            }
        }
        drawContext.canvas.restore()
    }

    /**
     * Bare paper over the photos of [days] on the open month (their photos are flying to or from
     * the grid). Drawn in the same perspective as the page halves, split at the spine.
     */
    fun DrawScope.drawLifted(state: BookState, pages: List<PageModel>, style: SpreadStyle, days: Set<Int>) {
        if (days.isEmpty() || state.active.isNotEmpty() || state.liftSide != 0) return
        val m = (pages.getOrNull(state.currentPage) as? MonthModel)?.spread ?: return
        val canvas = drawContext.canvas
        val foldL = -(g.fold - state.press[1])
        val foldR = g.fold - state.press[0]
        val inset = style.line * 0.5f
        canvas.save()
        canvas.translate(g.centerX, g.centerY)
        for (day in days) {
            if (day < 1 || day > m.daysInMonth) continue
            val r = style.dayRect(m, day)
            val l = r.left + inset
            val t = r.top + inset
            val rr = r.right - inset
            val b = r.bottom - inset
            if (l < g.h) paperPatch(l, t, min(rr, g.h), b, foldL, style)
            if (rr > g.h) paperPatch(max(l, g.h), t, rr, b, foldR, style)
        }
        canvas.restore()
    }

    private fun DrawScope.paperPatch(l: Float, t: Float, r: Float, b: Float, alpha: Float, style: SpreadStyle) {
        if (r <= l || b <= t) return
        val canvas = drawContext.canvas
        canvas.save()
        setMatrix(alpha, 0f, 0f)
        canvas.nativeCanvas.concat(matrix)
        // Flat spread coordinates, like the recorded halves: the paper texture lines up.
        canvas.translate(-g.h, -g.pageH / 2f)
        drawRect(style.paperBrush, topLeft = Offset(l, t), size = Size(r - l, b - t))
        canvas.restore()
    }

    /** One face of a turning leaf at leaf angle [a]: dimmed with its tilt, lit near the spine. */
    private fun DrawScope.drawLeafFace(
        registry: SnapshotStateMap<Int, SpreadLayers>,
        pages: List<PageModel>,
        page: Int,
        front: Boolean,
        a: Float,
        q: Float,
        origin: Int,
    ) {
        if (abs(cos(a)) < 0.0015f) return // exactly edge-on
        val beta = if (front) a - g.fold else PI_F - g.fold - a
        val tilt = sin(beta.coerceIn(0f, HALF_PI))
        // Grey as soon as it leaves its side; it lands still grey and fades there (BookState.landDim).
        val away = if (origin == 0) a - g.fold else PI_F - g.fold - a
        val air = (away / AIR_RAMP).coerceIn(0f, 1f)
        val dim = BookState.LAND_DIM * air + LEAF_DIM * tilt.pow(0.6f) + if (!front) 0.02f * tilt else 0f
        drawHalf(
            registry, pages, page,
            right = front,
            alpha = if (front) a else a - PI_F,
            slot = 0f,
            deep = 0f,
            q = q,
            dim = dim,
            light = 0.30f * tilt,
        )
    }

    private fun DrawScope.drawHalf(
        registry: SnapshotStateMap<Int, SpreadLayers>,
        pages: List<PageModel>,
        page: Int,
        right: Boolean,
        alpha: Float,
        slot: Float,
        deep: Float,
        q: Float,
        dim: Float = 0f,
        light: Float = 0f,
    ) {
        val canvas = drawContext.canvas
        canvas.save()
        setMatrix(alpha, slot, deep)
        canvas.nativeCanvas.concat(matrix)
        val shape = if (right) g.rightShape else g.leftShape
        val layers = registry[page]
        val layer = if (right) layers?.right else layers?.left
        if (layer != null && !layer.isReleased) {
            canvas.save()
            canvas.translate(if (right) 0f else -g.h, -g.pageH / 2f)
            canvas.scale(1f / q, 1f / q)
            drawLayer(layer)
            canvas.restore()
        } else {
            val model = pages.getOrNull(page)
            drawPath(shape, if (model is CoverModel) model.color else Stage.PageFront)
        }
        if (dim > 0.002f) drawPath(shape, Color.Black, alpha = dim.coerceAtMost(0.6f))
        if (light > 0.002f) {
            val lw = 0.11f * g.h
            canvas.save()
            canvas.scale(if (right) lw else -lw, 1f)
            drawRect(unitLight, topLeft = Offset(0f, -g.pageH / 2f), size = Size(1f, g.pageH), alpha = light)
            canvas.restore()
        }
        canvas.restore()
    }

    /**
     * One side's stack in portrait: the top page [top] and the one under it peeking out.
     * [q] 0..1 is how far the nearest leaf has come down onto this side. Returns the top page's
     * slot (magnitude) for the cast shadow.
     */
    private fun DrawScope.drawSide(
        registry: SnapshotStateMap<Int, SpreadLayers>,
        pages: List<PageModel>,
        top: Int,
        right: Boolean,
        q: Float,
        alpha: Float,
        landDim: Float,
        quality: Float,
        board: Color?,
    ): Float {
        val tuck = smooth((q - QA) / (QB - QA)) // old peek: 1 → 0
        val out = smooth((q - QB) / (1f - QB)) // top page: 0 → 1
        val sign = if (right) 1f else -1f
        val peek = if (right) top + 1 else top - 1
        val peekSlot = 1f - tuck
        if (peek in pages.indices && (peekSlot > 0.001f || out > 0.001f)) {
            val s = sign * peekSlot
            drawHalf(registry, pages, peek, right, alpha, s, 0f, quality, dim = peekDim(s))
        }
        if (top in pages.indices) {
            val s = sign * out
            if (board != null && out < 0.001f) {
                drawBoard(left = !right, color = board, alpha = alpha)
            } else {
                drawHalf(registry, pages, top, right, alpha, s, 0f, quality, dim = peekDim(s) + landDim)
            }
        }
        return out
    }

    private fun landedOn(state: BookState, k: Int, side: Float): Boolean =
        k in 0 until state.leafCount && state.leafMode(k) == BookState.REST && state.rawP(k) == side

    /**
     * Keeps a stack from jumping when the next leaf of a riffle takes over a side it is already
     * close to: its remaining way [base]..1 is stretched over the whole tuck-and-slide.
     */
    private fun remap(q: Float, base: Float): Float = when {
        base < 0f -> q
        q <= base -> q * QA / base
        else -> QA + (q - base) / max(1e-4f, 1f - base) * (1f - QA)
    }

    /** Spine-side board under a lifted boundary page (the inside of the cover boards). */
    private fun DrawScope.drawBoard(left: Boolean, color: Color, alpha: Float) {
        val canvas = drawContext.canvas
        canvas.save()
        setMatrix(alpha, 0f, 0f)
        canvas.nativeCanvas.concat(matrix)
        drawPath(if (left) g.leftShape else g.rightShape, color)
        canvas.restore()
    }

    /**
     * Soft band of shadow on the page under a leaf at angle [a], starting where the leaf's free
     * edge appears and fading away from it.
     */
    private fun DrawScope.castShadow(a: Float, slot: Float, deep: Float, onBoard: Boolean = false) {
        val onRight = a < HALF_PI
        val beta = if (onRight) a - g.fold else PI_F - g.fold - a
        val tilt = sin(beta.coerceIn(0f, HALF_PI))
        if (tilt < 0.01f) return
        val strength = (if (onBoard) 0.30f else 0.22f) * tilt.pow(0.8f)
        val tipX = g.leafX(g.h, a)
        val sc = g.slotScale(slot, deep)
        val x = (tipX - g.slotDx(slot, deep)) / sc
        val pageAlpha = if (onRight) g.fold else -g.fold
        val u0 = g.unprojU(x, pageAlpha).coerceIn(-g.h, g.h)
        val limit = g.h - g.cornerR
        val width = 0.45f * g.h * tilt
        val canvas = drawContext.canvas
        canvas.save()
        setMatrix(pageAlpha, slot, deep)
        canvas.nativeCanvas.concat(matrix)
        if (onRight) {
            val start = u0.coerceIn(0f, limit)
            val bw = min(width, limit - start)
            if (bw > 1f) {
                canvas.translate(start, 0f)
                canvas.scale(width, 1f)
                drawRect(unitShadow, Offset(0f, -g.pageH / 2f), Size(bw / width, g.pageH), alpha = strength)
            }
        } else {
            val start = u0.coerceIn(-limit, 0f)
            val bw = min(width, start + limit)
            if (bw > 1f) {
                canvas.translate(start, 0f)
                canvas.scale(-width, 1f)
                drawRect(unitShadow, Offset(0f, -g.pageH / 2f), Size(bw / width, g.pageH), alpha = strength)
            }
        }
        canvas.restore()
    }

    private fun setMatrix(alpha: Float, slot: Float, deep: Float) {
        val c = cos(alpha)
        val s = sin(alpha)
        values[0] = c; values[1] = 0f; values[2] = 0f
        values[3] = 0f; values[4] = 1f; values[5] = 0f
        values[6] = -s / g.d; values[7] = 0f; values[8] = 1f
        matrix.setValues(values)
        if (slot != 0f) {
            val sc = g.slotScale(slot, deep)
            matrix.postScale(sc, sc)
            matrix.postTranslate(g.slotDx(slot, deep), 0f)
        }
    }

    companion object {
        /** The page coming in under a lifting leaf slides to the centre early in the turn. */
        fun slideRight(p: Float): Float = smooth(p / 0.48f)

        /** The page the leaf lands on slides away late in the turn. */
        fun slideLeft(p: Float): Float = smooth((p - 0.52f) / 0.48f)

        private fun smooth(x: Float): Float {
            val t = x.coerceIn(0f, 1f)
            return t * t * (3f - 2f * t)
        }

        /**
         * Grey on a page [slot] places away from the open spread. The peeking neighbour stays
         * nearly white so its paper reads against the backdrop; deeper pages (landscape) go grey.
         */
        fun peekDim(slot: Float): Float {
            val a = min(abs(slot), 1.6f)
            return if (a <= 1f) 0.012f * a else 0.012f + 0.07f * (a - 1f)
        }
    }
}
