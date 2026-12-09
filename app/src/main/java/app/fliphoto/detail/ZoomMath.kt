package app.fliphoto.detail

/**
 * Pan / zoom arithmetic of [ZoomableState] and the compare panes, one axis at a time. Pure (no
 * Compose, no allocation), so it runs per pointer event and is checked by JVM tests.
 *
 * Model: the content is scaled by `scale` about a fixed pivot and then moved by `offset`, so the
 * content point `p` (its distance from the pivot at scale 1) is drawn at `pivot + offset + scale * p`.
 * Every position here (`focus`, `viewStart`, `viewEnd`) is measured from that same pivot.
 */
internal object ZoomMath {
    /** Share of a move past the pan bounds that a one-finger drag still shows. */
    const val Resistance = 0.35f

    /**
     * Offset after one pinch step from [scale] to [newScale]: the content point that was under
     * [focus] ends up under `focus + pan`. Not clamped: the fingers own the picture until they lift.
     */
    fun focalOffset(offset: Float, scale: Float, newScale: Float, focus: Float, pan: Float = 0f): Float =
        focus + pan - (newScale / scale) * (focus - offset)

    /**
     * Smallest offset for content [scaledSize] long (already scaled) in the viewport
     * [viewStart]..[viewEnd]: content larger than the viewport keeps covering it; smaller content
     * is centred in it (then [minOffset] == [maxOffset]).
     */
    fun minOffset(scaledSize: Float, viewStart: Float, viewEnd: Float): Float {
        val lo = viewEnd - scaledSize / 2f
        val hi = viewStart + scaledSize / 2f
        return if (lo > hi) (viewStart + viewEnd) / 2f else lo
    }

    /** Largest offset, see [minOffset]. */
    fun maxOffset(scaledSize: Float, viewStart: Float, viewEnd: Float): Float {
        val lo = viewEnd - scaledSize / 2f
        val hi = viewStart + scaledSize / 2f
        return if (lo > hi) (viewStart + viewEnd) / 2f else hi
    }

    /** [offset] brought into [lo]..[hi]. */
    fun clampOffset(offset: Float, lo: Float, hi: Float): Float = offset.coerceIn(lo, hi)

    /**
     * One-finger pan step: [offset] moves by [delta], but the part of the way that lies outside
     * [lo]..[hi] counts only [resistance] times. Reversible: moving back by the same delta
     * returns to the same offset, so the picture never runs ahead of or lags behind the finger.
     */
    fun resistedMove(offset: Float, delta: Float, lo: Float, hi: Float, resistance: Float = Resistance): Float {
        val raw = when {
            offset < lo -> lo + (offset - lo) / resistance
            offset > hi -> hi + (offset - hi) / resistance
            else -> offset
        } + delta
        return when {
            raw < lo -> lo + (raw - lo) * resistance
            raw > hi -> hi + (raw - hi) * resistance
            else -> raw
        }
    }
}
