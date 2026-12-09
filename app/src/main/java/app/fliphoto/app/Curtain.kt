package app.fliphoto.app

import android.content.Context
import android.os.SystemClock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.Photo
import app.fliphoto.photowheel.PhotoThumbs
import app.fliphoto.stage.Stage
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The two lines shown on the curtain: "2026" over "8月22日" (month colour). */
@Immutable
data class CurtainText(
    val headline: String,
    val headlineIsNumeral: Boolean,
    val line: String,
    val lineColor: Color,
)

/**
 * 月历 → 照片转盘: a black curtain rises from the bottom over the calendar, the year and the date
 * stand on it for a moment while the wheel is prepared underneath, then the text drifts up and
 * fades as the wheel fades in. Going back the wheel fades out and the curtain falls.
 *
 * [cover] and [reveal] are read in draw only.
 */
@Stable
class Curtain {
    /** 0 = curtain down (calendar visible), 1 = covering the whole screen. */
    val cover = Animatable(0f)

    /** 0 = wheel hidden and text centred, 1 = wheel shown and text gone. */
    val reveal = Animatable(0f)

    /** 1 while the text belongs on the curtain; dropped once the wheel has come in. */
    val textAlpha = Animatable(1f)

    var text: CurtainText? by mutableStateOf(null)

    /** The wheel is composed only once the curtain is up (its first frame is then invisible). */
    var gateOpen: Boolean by mutableStateOf(false)

    suspend fun open(prepare: suspend () -> Unit) {
        textAlpha.snapTo(1f)
        reveal.snapTo(0f)
        cover.animateTo(1f, tween(durationFor(1f - cover.value, 260), easing = FastOutSlowInEasing))
        val t0 = SystemClock.uptimeMillis()
        gateOpen = true
        withTimeoutOrNull(900L) { prepare() }
        val held = SystemClock.uptimeMillis() - t0
        if (held < HOLD_MS) delay(HOLD_MS - held)
        reveal.animateTo(1f, tween(340, easing = LinearOutSlowInEasing))
        textAlpha.snapTo(0f)
    }

    suspend fun close() {
        if (reveal.value > 0f) reveal.animateTo(0f, tween(durationFor(reveal.value, 200)))
        cover.animateTo(0f, tween(durationFor(cover.value, 300), easing = FastOutSlowInEasing))
        gateOpen = false
    }

    /** Wheel alpha. */
    fun wheelAlpha(): Float = reveal.value

    private fun durationFor(fraction: Float, full: Int): Int = (full * fraction.coerceIn(0.25f, 1f)).toInt()

    companion object {
        const val HOLD_MS = 400L
    }
}

/**
 * Draws the curtain (bottom part of the screen, black) and its text. [rotation] turns the text
 * upright in landscape.
 */
@Composable
fun CurtainLayer(curtain: Curtain, rotation: State<Float>, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    val widthPx = with(density) { LocalConfiguration.current.screenWidthDp.dp.toPx() }
    val measurer = rememberTextMeasurer(cacheSize = 4)
    val text = curtain.text
    val chinese = rememberLocalizedFormats().chinese
    val layouts = remember(text, widthPx, measurer, chinese) {
        if (text == null) return@remember null
        val headStyle = if (text.headlineIsNumeral) {
            Stage.numeral(fixedSp(widthPx * 0.215f, density.density, density.fontScale), Color.White)
        } else {
            Stage.title(fixedSp(widthPx * 0.11f, density.density, density.fontScale), Color.White, chinese)
        }
        val lineStyle = Stage.title(fixedSp(widthPx * 0.062f, density.density, density.fontScale), text.lineColor, chinese)
        val maxWidth = (widthPx * 0.88f).toInt()
        fun fit(value: String, style: TextStyle): TextLayoutResult {
            val natural = measurer.measure(value, style, softWrap = false, maxLines = 1)
            if (natural.size.width <= maxWidth) return natural
            val scale = (maxWidth.toFloat() / natural.size.width).coerceAtLeast(0.7f)
            return measurer.measure(
                value, style.copy(fontSize = style.fontSize * scale), softWrap = false,
                maxLines = 1, overflow = TextOverflow.Ellipsis, constraints = Constraints(maxWidth = maxWidth),
            )
        }
        fit(text.headline, headStyle) to fit(text.line, lineStyle)
    }
    Spacer(
        modifier
            .fillMaxSize()
            .drawBehind {
                val c = curtain.cover.value
                val r = curtain.reveal.value
                if (c <= 0f) return@drawBehind
                if (r < 0.998f) PerfTrace.moved("curtain")
                val top = size.height * (1f - c)
                drawRect(Color.Black, topLeft = Offset(0f, top), size = androidx.compose.ui.geometry.Size(size.width, size.height - top))
                val l = layouts ?: return@drawBehind
                val a = curtain.textAlpha.value * (1f - smooth(r * 1.6f))
                if (a <= 0.001f) return@drawBehind
                val (head, line) = l
                val gap = size.width * 0.03f
                val total = head.size.height + gap + line.size.height
                val cx = size.width / 2f
                val cy = size.height * 0.47f - r * size.height * 0.06f
                clipRect(top = top) {
                    rotate(rotation.value, pivot = Offset(cx, cy)) {
                        translate(cx - head.size.width / 2f, cy - total / 2f) {
                            drawText(head, alpha = a)
                        }
                        translate(cx - line.size.width / 2f, cy - total / 2f + head.size.height + gap) {
                            drawText(line, alpha = a)
                        }
                    }
                }
            },
    )
}

/**
 * Decodes the cards around [startId] (in the wheel's newest-first order) so the wheel comes in
 * with pictures, not blank cards. Suspends until they are ready.
 */
suspend fun prefetchWheelStart(context: Context, items: List<Photo>, startId: Long?, reach: Int = 4) {
    if (items.isEmpty()) return
    val wanted = withContext(Dispatchers.Default) {
        val sorted = items.sortedByDescending { it.dateMillis }
        val at = sorted.indexOfFirst { it.id == startId }.coerceAtLeast(0)
        (at - reach..at + reach).mapNotNull { sorted.getOrNull(it) }
    }
    val jobs = wanted.map { PhotoThumbs.request(context, it.uri) }
    for (j in jobs) runCatching { j.await() }
}

private fun fixedSp(px: Float, density: Float, fontScale: Float): TextUnit = (px / (density * fontScale)).sp
