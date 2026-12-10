package app.fliphoto.timeline

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import app.fliphoto.data.Photo
import kotlin.math.max
import kotlin.math.min

/**
 * The month grid's side of the book burst. The motion sets the hooks; the grid reads them in draw
 * and layer blocks only, so a running burst never recomposes it. The hooks are state: a layer that
 * read one is drawn again when the motion swaps it. The grid publishes where its cells are
 * ([snapshot]).
 */
@Stable
class GridBurstPort {
    /** Opacity of the entry with [key] (photo id or month heading key). */
    var cellAlpha: (key: Any) -> Float by mutableStateOf({ 1f })

    /** Opacity of the grid's own paper background. */
    var backdropAlpha: () -> Float by mutableStateOf({ 1f })

    /** Opacity of the bar and the scroll handle. */
    var chromeAlpha: () -> Float by mutableStateOf({ 1f })

    /** Scale of the whole grid (the reduced-motion fade grows it in slightly). */
    var contentScale: () -> Float by mutableStateOf({ 1f })

    /**
     * An image of photo [id] already in memory, shown by its cell until its own thumbnail is there.
     * Read when a cell is first composed (not state: swapping it recomposes nothing).
     */
    var seed: (id: Long) -> ImageBitmap? = { null }

    /** Set by the grid once it is composed (state, so the burst can wait for it). */
    internal var layout: (() -> GridLayoutSnapshot?)? by mutableStateOf(null)

    /** Where the grid's entries are right now; null until it has laid out. */
    fun snapshot(): GridLayoutSnapshot? = layout?.invoke()

    fun reset() {
        cellAlpha = { 1f }
        backdropAlpha = { 1f }
        chromeAlpha = { 1f }
        contentScale = { 1f }
        seed = { null }
    }
}

/** The grid as laid out at one moment, in root px. */
class GridLayoutSnapshot(
    val model: TimelineModel,
    val geometry: GridGeometry,
    /** Content y at the top of the list's window (below its top padding). */
    val scroll: Int,
    /** The list's top padding: the bar covers it. */
    val padTop: Int,
    val viewportHeight: Int,
    val originX: Float,
    val originY: Float,
    /** Size the cells ask their thumbnails at. */
    val thumbSize: Int,
    val transform: ZoomTransform,
) {
    /** Root rect (left, top, width, height) of entry [index]. */
    fun rectOf(index: Int): FloatArray {
        val l = geometry.left(index).toFloat()
        val t = (padTop + geometry.top(index) - scroll).toFloat()
        return floatArrayOf(
            originX + transform.screenX(l),
            originY + transform.screenY(t),
            geometry.widthOf(index) * transform.scale,
            geometry.heightOf(index) * transform.scale,
        )
    }

    /** Root y of the bar's lower edge and of the grid's bottom: what shows of the grid. */
    val visibleTop: Float get() = originY + padTop
    val visibleBottom: Float get() = originY + viewportHeight

    /** Entries at least partly in view below the bar, top to bottom. */
    fun visibleIndices(): List<Int> {
        if (geometry.count == 0) return emptyList()
        val top = transform.layoutY(padTop.toFloat()) - padTop + scroll
        val bottom = transform.layoutY(viewportHeight.toFloat()) - padTop + scroll
        val first = geometry.position(max(0f, top).toInt())[0]
        val last = geometry.indexAt(geometry.width.toFloat(), bottom)
        val out = ArrayList<Int>(max(0, last - first + 1))
        for (i in first..min(last, geometry.count - 1)) {
            val r = rectOf(i)
            if (r[1] + r[3] > visibleTop && r[1] < visibleBottom) out += i
        }
        return out
    }

    fun photoAt(index: Int): Photo? = (model.entries.getOrNull(index) as? TimelineEntry.Cell)?.photo

    fun keyAt(index: Int): Any? = model.entries.getOrNull(index)?.key

    /** Year and month of the entries at the top of the window (what the bar names). */
    fun topMonth(): Pair<Int, Int>? {
        if (geometry.count == 0) return null
        val g = model.groupOf.getOrNull(geometry.indexAt(1f, scroll + 1f)) ?: return null
        val h = model.headerForGroup(g) ?: return null
        return h.year to h.month
    }
}
