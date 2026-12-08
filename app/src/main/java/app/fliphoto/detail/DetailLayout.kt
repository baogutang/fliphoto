package app.fliphoto.detail

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size

/**
 * Where the media sits in the detail screen, as fractions of the container. The photo wheel uses
 * [detailMediaFrame] to animate a card up to exactly this rectangle, and the detail screen places
 * its content with the same function, so the two always agree.
 */
object DetailLayout {
    /** Left and right margin, fraction of container width. */
    const val SideInset = 0.06f
    /** Space above the media (top info), fraction of container height. */
    const val TopReserve = 0.18f
    /** Space below the media (video controls, action bar), fraction of container height. */
    const val BottomReserve = 0.18f
    /** Corner radius of the media, fraction of container width. */
    const val CornerRadius = 0.03f

    /** Vertical centre of the date line, fraction of container height. */
    const val TitleCenterY = 0.135f
    /** Vertical centre of the action bar, fraction of container height. */
    const val ActionBarCenterY = 0.925f
}

/**
 * Rectangle (in container pixels) where the media is drawn at rest.
 *
 * Horizontally it keeps [DetailLayout.SideInset] on both sides; vertically it is centred between the
 * top info and the bottom action bar. The picture keeps its [aspectRatio] (width / height) and is
 * fitted inside that box.
 *
 * [quarterTurn] is for landscape: the content is turned 90 degrees inside the (portrait) container, so
 * the picture occupies the box with width and height swapped.
 *
 * Pure function: no state, no density.
 */
fun detailMediaFrame(containerSize: Size, aspectRatio: Float, quarterTurn: Boolean = false): Rect {
    val w = containerSize.width
    val h = containerSize.height
    val availW = w * (1f - 2f * DetailLayout.SideInset)
    val availH = h * (1f - DetailLayout.TopReserve - DetailLayout.BottomReserve)
    val r = (if (aspectRatio > 0f) aspectRatio else 0.75f).let { if (quarterTurn) 1f / it else it }
    val fw: Float
    val fh: Float
    if (availW / availH < r) {
        fw = availW
        fh = availW / r
    } else {
        fh = availH
        fw = availH * r
    }
    val cx = w / 2f
    val cy = h * (DetailLayout.TopReserve + (1f - DetailLayout.TopReserve - DetailLayout.BottomReserve) / 2f)
    return Rect(cx - fw / 2f, cy - fh / 2f, cx + fw / 2f, cy + fh / 2f)
}
