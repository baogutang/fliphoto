package app.fliphoto.app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import app.fliphoto.book.BookEntrance
import app.fliphoto.cover.ClosedBook
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.stage.StageOrientation
import app.fliphoto.wheel.WheelItemPose
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * 首页 → 书: the focused closed book leaves the wheel, flies to the middle, turns upright, grows and
 * widens into the open cover spread while the other books and labels slide away to the left.
 *
 * Two layers share one rectangle per frame:
 *  - the proxy, a real [ClosedBook] drawn over everything, fading out half way;
 *  - the open book's own drawing (BookScreen, through [BookEntrance]), mapped from its final place
 *    onto the same rectangle, fading in.
 * Everything is driven by [progress] (0 = on the wheel, 1 = open cover in place) and read only in
 * graphics layers, so neither screen recomposes while it moves.
 */
@Stable
class BookFlight {
    /** 0 = the book sits on the wheel, 1 = the cover spread is in place. Read in draw only. */
    val progress = Animatable(0f)

    /** The book in the air: while set, the proxy is drawn and the wheel hides its own copy. */
    var book: BookCollection? by mutableStateOf(null)
        private set
    var bookIndex: Int = 0
        private set

    /** Book whose copy on the wheel is hidden (the integrator hides it while the proxy flies). */
    var hiddenBookId: String? by mutableStateOf(null)
        private set

    private var from: WheelItemPose? = null

    /** Unscaled size of the wheel's book box (the proxy is laid out at this size). */
    val proxySize: Size get() = from?.size ?: Size.Zero
    private var toCenter = Offset.Zero
    private var toW = 0f
    private var toH = 0f
    private var toRot = 0f

    fun begin(book: BookCollection, index: Int, pose: WheelItemPose, spread: Rect, orientation: StageOrientation) {
        from = pose
        toCenter = spread.center
        toRot = orientation.contentRotation
        if (orientation.isLandscape) {
            toW = spread.height
            toH = spread.width
        } else {
            toW = spread.width
            toH = spread.height
        }
        this.bookIndex = index
        this.book = book
        hiddenBookId = book.id
    }

    fun end() {
        book = null
        hiddenBookId = null
        from = null
    }

    /**
     * Flies to [to] (1 = open cover in place, 0 = back on the wheel). The same soft spring both
     * ways, launched with some speed: the book leaves on the first frame, is visibly on its way for
     * about 400 ms and comes to rest without a bounce. A flight turned around mid-air keeps its
     * current speed.
     */
    suspend fun fly(to: Float, onLanded: () -> Unit = {}) {
        var landed = false
        val v = progress.velocity
        val kick = if (to > progress.value) FLIGHT_LAUNCH else -FLIGHT_LAUNCH
        // The spring's last stretch would creep the book into place for a few hundred ms. Going
        // out, the path is done at LAND_AT (see travel) and the flight ends there, so the book
        // opens as it lands; coming back, it ends once it is that close and that slow. The rest
        // of the progress is snapped, which changes nothing on screen.
        val settled = CompletableDeferred<Unit>()
        coroutineScope {
            val anim = launch {
                progress.animateTo(
                    targetValue = to,
                    animationSpec = spring(dampingRatio = FLIGHT_DAMPING, stiffness = FLIGHT_STIFFNESS),
                    initialVelocity = if (v != 0f) v else kick,
                ) {
                    if (to > 0.5f && !landed && value >= LAND_AT) {
                        landed = true
                        onLanded()
                        settled.complete(Unit)
                    }
                    if (to < 0.5f && abs(value - to) < FLIGHT_SETTLED && abs(velocity) < FLIGHT_SETTLED_SPEED) settled.complete(Unit)
                }
                settled.complete(Unit)
            }
            settled.await()
            anim.cancel()
        }
        progress.snapTo(to)
    }

    // ------------------------------------------------------------------ frame maths (draw only)

    private val p: Float get() = progress.value

    /** Travel: position, angle and size along the path, complete at [LAND_AT]. */
    private fun travel(): Float = (p / LAND_AT).coerceAtMost(1f)

    /** How far the closed book has widened into the open spread (0..1), second half of the flight. */
    private fun morph(): Float = smooth((p - 0.32f) / 0.55f)

    /** Cross-fade from the closed book to the open cover. */
    private fun fade(): Float = smooth((p - 0.38f) / 0.40f)

    /** Book chrome (title, buttons) and the book's backdrop come in over the last part. */
    fun chromeAlpha(): Float = smooth((p - 0.55f) / 0.45f)

    fun backdropAlpha(): Float = smooth((p - 0.15f) / 0.75f)

    /** The wheel's departure: other books and labels slide left and fade (0 = in place). */
    fun departure(): Float = smooth(p / 0.8f)

    private class Frame(val cx: Float, val cy: Float, val w: Float, val h: Float, val rot: Float)

    private fun frame(): Frame? {
        val f = from ?: return null
        val a = travel()
        val w0 = f.size.width * f.scale
        val h0 = f.size.height * f.scale
        val h = lerp(h0, toH, a)
        val aspect = lerp(w0 / h0, toW / toH, morph())
        return Frame(
            cx = lerp(f.center.x, toCenter.x, a),
            cy = lerp(f.center.y, toCenter.y, a),
            w = h * aspect,
            h = h,
            rot = lerp(f.rotationDeg, toRot, a),
        )
    }

    /** Proxy layer: a [ClosedBook] of the wheel's unscaled box size, mapped onto the frame. */
    fun applyProxy(scope: GraphicsLayerScope) = with(scope) {
        val f = frame()
        val pose = from
        if (f == null || pose == null) {
            alpha = 0f
            return@with
        }
        if (p > 0.002f && p < 0.998f) PerfTrace.moved("flight")
        val bw = pose.size.width
        val bh = pose.size.height
        translationX = f.cx - bw / 2f
        translationY = f.cy - bh / 2f
        rotationZ = f.rot
        scaleX = f.w / bw
        scaleY = f.h / bh
        alpha = 1f - fade()
    }

    /** Open book layer: maps the spread's final place onto the frame (outer layer of the book). */
    fun applyBook(scope: GraphicsLayerScope) = with(scope) {
        val f = frame()
        if (f == null) {
            // Not flying: either fully open (1) or not shown yet (0).
            alpha = if (p >= 0.5f) 1f else 0f
            return@with
        }
        if (size.width <= 0f || size.height <= 0f || toW <= 0f || toH <= 0f) return@with
        val sx = f.w / toW
        val sy = f.h / toH
        val quarter = abs(toRot) > 45f
        transformOrigin = TransformOrigin(toCenter.x / size.width, toCenter.y / size.height)
        scaleX = if (quarter) sy else sx
        scaleY = if (quarter) sx else sy
        rotationZ = f.rot - toRot
        translationX = f.cx - toCenter.x
        translationY = f.cy - toCenter.y
        alpha = fade()
    }

    val entrance = BookEntrance(
        bookLayer = { applyBook(this) },
        backdropAlpha = { if (book == null && p >= 0.5f) 1f else backdropAlpha() },
        chromeAlpha = { if (book == null && p >= 0.5f) 1f else chromeAlpha() },
    )
}

/** The flying closed book, drawn over every screen while [BookFlight.book] is set. */
@Composable
fun BookFlightProxy(flight: BookFlight, store: AtelierStore) {
    val book = flight.book ?: return
    val density = LocalDensity.current
    val s = flight.proxySize
    if (s.width <= 0f) return
    val w = with(density) { s.width.toDp() }
    val h = with(density) { s.height.toDp() }
    Box(
        Modifier
            .size(w, h)
            .graphicsLayer { flight.applyProxy(this) },
    ) {
        ClosedBook(book, store, flight.bookIndex, Modifier.fillMaxSize())
    }
}

private const val FLIGHT_DAMPING = 0.88f
private const val FLIGHT_STIFFNESS = 75f

/** Starting speed of a flight, in progress per second. */
private const val FLIGHT_LAUNCH = 2.5f

/** Progress at which the book is in place over the spread (about 410 ms into the flight out). */
private const val LAND_AT = 0.95f

/** Close enough to the wheel (progress, and progress per second) to call the flight back landed. */
private const val FLIGHT_SETTLED = 0.006f
private const val FLIGHT_SETTLED_SPEED = 0.25f

internal fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

internal fun smooth(x: Float): Float {
    val t = x.coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}
