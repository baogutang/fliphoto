package app.fliphoto.timeline

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Zoom levels of the photo grid and the arithmetic of pinching between them, free of Android and
 * Compose so it can be tested on the JVM.
 *
 * Levels are defined by a target cell width (dp), not by a column count, so they mean the same on
 * every screen: columns = round(width / target), at least one. Neighbouring levels that come out
 * with the same column count are one level on that screen.
 */
object GridZoom {
    /** L0 (photos large) … L5 (a whole year at a glance), target cell widths in dp. */
    val TargetDp = floatArrayOf(360f, 220f, 150f, 115f, 76f, 46f)

    /** L3: the default, which gives the grid's old four columns on a phone. */
    const val DEFAULT = 3

    /** Below this cell width (dp) the corner marks go and the gaps narrow to 1 dp. */
    const val SMALL_CELL_DP = 70f

    /** The level whose month headings shrink to one small line. */
    const val COMPACT_LEVEL = 5

    /** Pinch speed (ln scale per second) is projected this far ahead when choosing where to settle. */
    const val PROJECTION_S = 0.12f

    /** How far past the first or last level a pinch can go (ln scale) before it stops giving. */
    const val RUBBER = 0.22f

    /** One level as it comes out on a screen: [index] is its L-number, [columns] the count there. */
    data class Level(val index: Int, val columns: Int)

    fun columnsFor(widthDp: Float, targetDp: Float): Int = max(1, (widthDp / targetDp).roundToInt())

    /**
     * Columns of level [index] on a [widthDp] grid. The default level keeps the grid's old rule,
     * cells no wider than its target (so every phone in portrait keeps four columns, where
     * rounding would give three below 403 dp); the others round to the nearest count.
     */
    fun columnsAt(widthDp: Float, index: Int): Int {
        val i = index.coerceIn(0, TargetDp.lastIndex)
        return if (i == DEFAULT) max(1, ceil(widthDp / TargetDp[i] - 1e-3f).toInt()) else columnsFor(widthDp, TargetDp[i])
    }

    /** The levels for a grid [widthDp] wide, largest cells first, with repeated column counts dropped. */
    fun levels(widthDp: Float): List<Level> {
        val out = ArrayList<Level>(TargetDp.size)
        for (i in TargetDp.indices) {
            val c = columnsAt(widthDp, i)
            if (out.isNotEmpty() && out.last().columns >= c) continue
            out += Level(i, c)
        }
        return out
    }

    /** Position in [levels] of the level remembered as L-number [saved] (its column count on this screen). */
    fun positionOf(levels: List<Level>, widthDp: Float, saved: Int): Int {
        val wanted = columnsAt(widthDp, saved)
        val exact = levels.indexOfFirst { it.columns == wanted }
        if (exact >= 0) return exact
        return levels.indices.minByOrNull { abs(levels[it].columns - wanted) } ?: 0
    }

    fun gapDp(cellDp: Float): Float = if (cellDp < SMALL_CELL_DP) 1f else 2f

    /** Width of one cell when [columns] share [width] with [gap] between them. */
    fun cellSize(width: Float, columns: Int, gap: Float): Float = (width - gap * (columns - 1)) / columns

    /** Cell width (dp) of level [columns] on a [widthDp] grid, gap included in the split. */
    fun cellDp(widthDp: Float, columns: Int): Float {
        val rough = widthDp / columns
        return cellSize(widthDp, columns, gapDp(rough))
    }

    fun showsMarks(cellDp: Float): Boolean = cellDp >= SMALL_CELL_DP

    /**
     * The layout to show for a visual cell size [visual]: the level with the largest cells that are
     * not bigger than it (the densest end below that). Drawn scaled up from there, the grid always
     * fills the screen while a pinch is between two levels. [cells] are the cell sizes, largest first.
     */
    fun floorLevel(cells: FloatArray, visual: Float): Int {
        for (i in cells.indices) if (cells[i] <= visual * 1.001f) return i
        return cells.lastIndex
    }

    /**
     * Where a pinch let go at visual cell size [visual], moving at [velocity] (ln scale per second,
     * positive = growing), comes to rest: the level nearest to where the speed would carry it, at
     * most one level beyond the nearest one.
     */
    fun settleLevel(cells: FloatArray, visual: Float, velocity: Float): Int {
        if (cells.isEmpty()) return 0
        val here = ln(visual.coerceAtLeast(1e-3f))
        val nearest = cells.indices.minBy { abs(ln(cells[it]) - here) }
        val projected = here + velocity * PROJECTION_S
        val carried = cells.indices.minBy { abs(ln(cells[it]) - projected) }
        return carried.coerceIn(nearest - 1, nearest + 1)
    }

    /**
     * Rubber band at the ends: a visual cell size past the largest ([max]) or smallest ([min])
     * level gives way less and less, at most [RUBBER] in ln scale.
     */
    fun rubber(visual: Float, min: Float, max: Float): Float {
        if (visual > max) {
            val over = ln(visual / max)
            return max * exp(RUBBER * (1f - exp(-over / RUBBER)))
        }
        if (visual < min) {
            val under = ln(min / visual)
            return min / exp(RUBBER * (1f - exp(-under / RUBBER)))
        }
        return visual
    }
}

/**
 * The grid drawn scaled by [scale] about its top-left and moved by ([tx], [ty]):
 * screen = layout × scale + t. Identity at rest.
 */
data class ZoomTransform(val scale: Float = 1f, val tx: Float = 0f, val ty: Float = 0f) {
    fun screenX(x: Float) = x * scale + tx
    fun screenY(y: Float) = y * scale + ty
    fun layoutX(sx: Float) = (sx - tx) / scale
    fun layoutY(sy: Float) = (sy - ty) / scale

    /**
     * Two fingers moved: their middle from ([fromX], [fromY]) to ([toX], [toY]) while their spread
     * grew by [factor]. The point that was under the old middle ends under the new one.
     */
    fun pinch(factor: Float, fromX: Float, fromY: Float, toX: Float, toY: Float): ZoomTransform =
        ZoomTransform(scale * factor, toX - (fromX - tx) * factor, toY - (fromY - ty) * factor)

    /** Scale to [newScale] about the screen point ([cx], [cy]), which stays where it is. */
    fun about(newScale: Float, cx: Float, cy: Float): ZoomTransform = pinch(newScale / scale, cx, cy, cx, cy)

    companion object {
        val Identity = ZoomTransform()
    }
}

/** Keeping the photo under the fingers in place while the grid changes its column count. */
object ZoomAnchor {
    /**
     * How far ([lo], [hi]) a grid [size] long, drawn [scale] times its size, can be moved and still
     * cover its whole window; below scale 1 it cannot, and the range is empty (lo > hi).
     */
    fun coverRange(size: Float, scale: Float): FloatArray = floatArrayOf(size * (1f - scale), 0f)

    /**
     * How a laid-out box ([l], [t], [w], [h] in layout px) must be moved (layout px) and scaled
     * (about its top-left) so it is drawn, under [transform], where [from] (screen l, t, w, h) was.
     * Returns (dx, dy, sx, sy).
     */
    fun morph(from: FloatArray, l: Float, t: Float, w: Float, h: Float, transform: ZoomTransform): FloatArray {
        val s = transform.scale
        val dx = (from[0] - transform.screenX(l)) / s
        val dy = (from[1] - transform.screenY(t)) / s
        val sx = if (w > 0f) from[2] / (w * s) else 1f
        val sy = if (h > 0f) from[3] / (h * s) else 1f
        return floatArrayOf(dx, dy, sx, sy)
    }

    /**
     * The scroll change and the new vertical move when the part of [ty] that leaves the grid's
     * window uncovered goes into the list's scroll instead: (new scroll, new ty). [scroll] is
     * clamped to 0..[maxScroll]; what it cannot take stays in the move.
     */
    fun absorb(ty: Float, scale: Float, height: Float, scroll: Float, maxScroll: Float): FloatArray {
        if (scale < 1f) return floatArrayOf(scroll, ty)
        val range = coverRange(height, scale)
        val clamped = ty.coerceIn(range[0], range[1])
        val excess = ty - clamped
        if (excess == 0f) return floatArrayOf(scroll, ty)
        val next = (scroll - excess / scale).coerceIn(0f, maxScroll)
        return floatArrayOf(next, ty + (next - scroll) * scale)
    }
}
