package app.fliphoto.detail

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.unit.dp

/**
 * Where the media and the chrome sit in the detail screen, as fractions of the container. The photo
 * wheel uses [detailMediaFrame] to animate a card up to exactly this rectangle, and the detail screen
 * places its content with the same function, so the two always agree.
 *
 * The media is full bleed (the container is the whole screen, under the status and navigation
 * bars); the date line, the action bar and the video bar float over it on dark gradients
 * ([TopScrim], [BottomScrim], see [DetailScrims]) and can be hidden with a tap.
 */
object DetailLayout {
    /** Left and right margin of the chrome (action bar, info card), fraction of container width. */
    const val SideInset = 0.06f
    /** Corner radius of the media at rest, fraction of container width. 0: it meets the screen edges. */
    const val CornerRadius = 0f

    /** Vertical centre of the date line, fraction of container height. */
    const val TitleCenterY = 0.135f
    /** Vertical centre of the action bar, fraction of container height. */
    const val ActionBarCenterY = 0.925f
    /** Lowest the video bar's centre goes in portrait (clear of the action bar), fraction of height. */
    const val VideoBarMaxCenterY = 0.85f
    /** Height of the video bar and its gap below the frame. */
    val VideoBarHeight = 48.dp
    val VideoBarGap = 6.dp

    /** Vertical centre of the shooting-details card, fraction of height (see [infoCardCenterY]). */
    const val InfoCardCenterY = 0.80f
    /** Space kept between the details card and a video bar under it. */
    val InfoCardBarGap = 10.dp

    /**
     * Height of the dark gradient behind the date line, fraction of container height. The date
     * block spans about 0.09..0.18 of the height; the gradient stays dark past it, then fades out.
     */
    const val TopScrim = 0.27f
    /**
     * Height of the dark gradient behind the video bar (lowest centre [VideoBarMaxCenterY]) and the
     * action bar, fraction of height.
     */
    const val BottomScrim = 0.27f

    /** Chrome fade when a tap shows / hides it, ms. */
    const val ChromeFadeInMs = 180
    const val ChromeFadeOutMs = 160
}

/**
 * Rectangle (in container pixels) where the media is drawn at rest: the picture keeps its
 * [aspectRatio] (width / height) and is fitted (never cropped) into the whole container, centred.
 * In portrait that is the full width for anything wider than the screen, the full height otherwise.
 *
 * [quarterTurn] is for landscape: the content is turned 90 degrees inside the (portrait) container, so
 * the picture occupies the box with width and height swapped.
 *
 * Pure function: no state, no density.
 */
fun detailMediaFrame(containerSize: Size, aspectRatio: Float, quarterTurn: Boolean = false): Rect {
    val w = containerSize.width
    val h = containerSize.height
    val r = (if (aspectRatio > 0f) aspectRatio else 0.75f).let { if (quarterTurn) 1f / it else it }
    val fw: Float
    val fh: Float
    if (w / h < r) {
        fw = w
        fh = w / r
    } else {
        fh = h
        fw = h * r
    }
    val cx = w / 2f
    val cy = h / 2f
    return Rect(cx - fw / 2f, cy - fh / 2f, cx + fw / 2f, cy + fh / 2f)
}

/**
 * Portrait: how far below the frame centre ([frameCy], container pixels) the video bar's centre
 * sits: just under the frame ([frameH] tall), but never lower than [DetailLayout.VideoBarMaxCenterY].
 */
internal fun videoBarBelow(frameH: Float, frameCy: Float, containerH: Float, barH: Float, gap: Float): Float =
    (frameH / 2f + gap + barH / 2f).coerceAtMost(containerH * DetailLayout.VideoBarMaxCenterY - frameCy)

/**
 * Top edge (container pixels) of a portrait video's control bar at rest, for a video of
 * [aspectRatio] in a [container]: what the details card keeps clear of.
 */
internal fun videoBarTop(container: Size, aspectRatio: Float, barH: Float, gap: Float): Float {
    val frame = detailMediaFrame(container, aspectRatio, quarterTurn = false)
    val cy = frame.center.y
    return cy + videoBarBelow(frame.height, cy, container.height, barH, gap) - barH / 2f
}

/**
 * Vertical centre (container pixels) of the details card, [cardH] tall: at
 * [DetailLayout.InfoCardCenterY], unless that would put it within [gap] of a video bar ([barTop],
 * [barH]; null top: no bar). Then it goes just above the bar: below it there is no room, the
 * action bar follows.
 */
internal fun infoCardCenterY(containerH: Float, cardH: Float, barTop: Float?, barH: Float, gap: Float): Float {
    val c = containerH * DetailLayout.InfoCardCenterY
    if (barTop == null) return c
    val clear = c - cardH / 2f >= barTop + barH + gap || c + cardH / 2f <= barTop - gap
    return if (clear) c else barTop - gap - cardH / 2f
}
