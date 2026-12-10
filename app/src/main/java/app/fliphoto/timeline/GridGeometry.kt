package app.fliphoto.timeline

import kotlin.math.max
import kotlin.math.min

/**
 * Where every entry of the month grid sits, computed instead of measured, so a zoom step can know
 * the next layout before it is laid out and the burst can know its landing cells before the grid
 * has drawn a frame.
 *
 * It follows `LazyVerticalGrid` with `GridCells.Fixed(columns)`, `spacedBy(gap)` both ways, month
 * headings spanning a line [headerH] tall and cells [cellH] tall (the screen forces both). Content
 * y counts from the top of the first heading; the list's top padding comes on top of that.
 * All numbers are px.
 */
class GridGeometry(
    /** Photos in each month, in list order. */
    private val groupSizes: IntArray,
    columns: Int,
    val width: Int,
    val gap: Int,
    val headerH: Int,
) {
    val columns: Int = max(1, columns)

    /** Narrowest cell; the first [extra] columns are a pixel wider (the grid's own split). */
    val slot: Int
    private val extra: Int

    /** Height of every cell line. */
    val cellH: Int
    private val headerIndex = IntArray(groupSizes.size)
    private val headerTop = IntArray(groupSizes.size)
    val count: Int
    val contentHeight: Int

    init {
        val inner = max(0, width - gap * (this.columns - 1))
        slot = inner / this.columns
        extra = inner % this.columns
        cellH = max(1, slot)
        var y = 0
        var index = 0
        for (g in groupSizes.indices) {
            headerIndex[g] = index
            headerTop[g] = y
            y += headerH + gap + rows(g) * (cellH + gap)
            index += 1 + groupSizes[g]
        }
        count = index
        contentHeight = if (groupSizes.isEmpty()) 0 else y - gap
    }

    val groupCount: Int get() = groupSizes.size

    private fun rows(g: Int): Int = (groupSizes[g] + columns - 1) / columns

    fun cellWidth(col: Int): Int = slot + if (col < extra) 1 else 0

    fun cellLeft(col: Int): Int = col * (slot + gap) + min(col, extra)

    /** Month of flat index [index]. */
    fun groupOf(index: Int): Int {
        var lo = 0
        var hi = groupSizes.size - 1
        while (lo < hi) {
            val mid = (lo + hi + 1) / 2
            if (headerIndex[mid] <= index) lo = mid else hi = mid - 1
        }
        return lo
    }

    /** Month whose part of the content contains content y [y]. */
    fun groupAt(y: Int): Int {
        var lo = 0
        var hi = groupSizes.size - 1
        while (lo < hi) {
            val mid = (lo + hi + 1) / 2
            if (headerTop[mid] <= y) lo = mid else hi = mid - 1
        }
        return lo
    }

    fun isHeader(index: Int): Boolean = groupSizes.isNotEmpty() && headerIndex[groupOf(index)] == index

    /** Content y of the line that holds [index]. */
    fun top(index: Int): Int {
        val g = groupOf(index)
        val h = headerIndex[g]
        if (index == h) return headerTop[g]
        val row = (index - h - 1) / columns
        return headerTop[g] + headerH + gap + row * (cellH + gap)
    }

    fun left(index: Int): Int {
        val g = groupOf(index)
        val h = headerIndex[g]
        return if (index == h) 0 else cellLeft((index - h - 1) % columns)
    }

    fun widthOf(index: Int): Int {
        val g = groupOf(index)
        val h = headerIndex[g]
        return if (index == h) width else cellWidth((index - h - 1) % columns)
    }

    fun heightOf(index: Int): Int = if (isHeader(index)) headerH else cellH

    /** The entry at content point ([x], [y]); the nearest one in the gaps and past the ends. */
    fun indexAt(x: Float, y: Float): Int {
        if (groupSizes.isEmpty()) return 0
        val yi = y.toInt().coerceIn(0, max(0, contentHeight - 1))
        val g = groupAt(yi)
        val cellsTop = headerTop[g] + headerH + gap
        if (yi < cellsTop - gap / 2 || groupSizes[g] == 0) return headerIndex[g]
        val row = ((yi - cellsTop) / (cellH + gap)).coerceIn(0, rows(g) - 1)
        val col = (x / (slot + gap)).toInt().coerceIn(0, columns - 1)
        val i = (row * columns + col).coerceAtMost(groupSizes[g] - 1)
        return headerIndex[g] + 1 + i
    }

    /**
     * The list position that scrolls content y [scroll] to the top of the list's window: the
     * first entry of the line there and how far into that line (what `scrollToItem` takes).
     */
    fun position(scroll: Int): IntArray {
        if (groupSizes.isEmpty()) return intArrayOf(0, 0)
        val s = scroll.coerceIn(0, max(0, contentHeight - 1))
        val g = groupAt(s)
        val cellsTop = headerTop[g] + headerH + gap
        if (s < cellsTop || groupSizes[g] == 0) return intArrayOf(headerIndex[g], s - headerTop[g])
        val row = ((s - cellsTop) / (cellH + gap)).coerceIn(0, rows(g) - 1)
        val lineTop = cellsTop + row * (cellH + gap)
        return intArrayOf(headerIndex[g] + 1 + row * columns, s - lineTop)
    }

    /** Content y at the top of the window for a list at [firstIndex] scrolled [offset] into its line. */
    fun scrollOf(firstIndex: Int, offset: Int): Int = if (groupSizes.isEmpty()) 0 else top(firstIndex) + offset

    /** Furthest the list scrolls in a window [viewport] tall with [padTop] and [padBottom] padding. */
    fun maxScroll(viewport: Int, padTop: Int, padBottom: Int): Int = max(0, contentHeight + padTop + padBottom - viewport)
}
