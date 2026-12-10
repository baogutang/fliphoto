package app.fliphoto.book

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ImageBitmap
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.MonthSpread
import app.fliphoto.data.Photo

/** A day cell of the open month as the burst sees it. */
class BookBurstCell(
    val day: Int,
    /** The photo the cell shows (the day cover) and how many the day has. */
    val photo: Photo,
    val count: Int,
    /** Corners of the photo in the cell, in root px: top-left, top-right, bottom-right, bottom-left. */
    val quad: FloatArray,
    /** The thumbnail the page drew, if it is still in memory. */
    val image: ImageBitmap?,
)

/** The open spread at one moment. */
class BookBurstSnapshot(
    /** The month on the page, or null when the book is on its cover. */
    val month: MonthSpread?,
    /** Middle of the open spread and its longer side, root px. */
    val centerX: Float,
    val centerY: Float,
    val spread: Float,
    /** Every day of the month that has photos. */
    val cells: List<BookBurstCell>,
)

/**
 * The book's side of the burst into the month grid. The book screen publishes its spread
 * ([snapshot]) and can turn to a month ([turnTo]); the motion tells it which day cells to show
 * empty while their photos are in the air ([lifted], read in draw only).
 */
@Stable
class BookBurstPort {
    var lifted: Set<Int> by mutableStateOf(emptySet())

    internal var snapshotter: (() -> BookBurstSnapshot?)? = null
    internal var turner: (suspend (year: Int, month: Int) -> Boolean)? = null

    fun snapshot(): BookBurstSnapshot? = snapshotter?.invoke()

    /**
     * Opens the book at [year]-[month] at once (no page turn) and waits briefly for its day
     * thumbnails. False if the book has no such month.
     */
    suspend fun turnTo(year: Int, month: Int): Boolean = turner?.invoke(year, month) ?: false
}

/** Root corners of the day cells of [m] on an open spread drawn by [xform] at [root]. */
internal fun burstSnapshot(
    m: MonthSpread?,
    geom: BookGeometry,
    style: SpreadStyle,
    xform: BookTransform,
    root: Offset,
    store: AtelierStore,
): BookBurstSnapshot {
    val center = xform.toScreen(Offset.Zero)
    val bounds = xform.spreadBoundsInRoot(root, xform.currentRotation)
    val spread = maxOf(bounds.width, bounds.height)
    if (m == null) return BookBurstSnapshot(null, center.x + root.x, center.y + root.y, spread, emptyList())
    val inset = style.line * 0.5f
    val cw = style.colW * MAX_BOOK_SCALE
    val ch = style.rowH * MAX_BOOK_SCALE
    val cells = coversOf(m, store).values.sortedBy { it.day }.map { cover ->
        val r = style.dayRect(m, cover.day)
        val xs = floatArrayOf(r.left + inset, r.right - inset, r.right - inset, r.left + inset)
        val ys = floatArrayOf(r.top + inset, r.top + inset, r.bottom - inset, r.bottom - inset)
        val quad = FloatArray(8)
        for (i in 0 until 4) {
            val u = xs[i] - geom.h
            val v = ys[i] - geom.pageH / 2f
            val alpha = if (u >= 0f) geom.fold else -geom.fold
            val s = xform.toScreen(Offset(geom.projX(u, alpha), geom.projY(u, v, alpha)))
            quad[2 * i] = s.x + root.x
            quad[2 * i + 1] = s.y + root.y
        }
        val image = Thumbnails.peek(cover.photo, SpreadStyle.requestSize(cover.photo, cw, ch))
        BookBurstCell(cover.day, cover.photo, cover.count, quad, image)
    }
    return BookBurstSnapshot(m, center.x + root.x, center.y + root.y, spread, cells)
}
