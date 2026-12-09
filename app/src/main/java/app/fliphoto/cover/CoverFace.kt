package app.fliphoto.cover

import android.os.LocaleList
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.CacheDrawScope
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageShader
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.addOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import app.fliphoto.stage.rememberLocalizedFormats
import kotlin.math.roundToInt
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFontFamilyResolver
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookCoverConfig
import app.fliphoto.data.BookKind
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.Photo
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageTexture

/**
 * Cover shape: the spine (left) edge is nearly square, the fore-edge (right) corners are round.
 * Percentages are of the shorter side (the width).
 */
@Stable
val CoverShape = RoundedCornerShape(topStartPercent = 3, bottomStartPercent = 3, topEndPercent = 9, bottomEndPercent = 9)

/** The photo a book's cover shows: the custom pick from [config] if it is still in the book. */
fun BookCollection.coverPhoto(config: BookCoverConfig): Photo =
    config.customPhotoId?.let { id -> photos.firstOrNull { it.id == id } } ?: defaultCover

/**
 * The text a cover band carries: the year for year books, the title otherwise.
 * A custom title from the cover config wins.
 */
fun BookCollection.coverTitle(config: BookCoverConfig? = null): String = when {
    !config?.customTitle.isNullOrBlank() -> config!!.customTitle
    kind == BookKind.YEAR && year != null -> year.toString()
    else -> title
}

/**
 * One book cover: the photo fills it; across the top runs a dark band with an arched lower edge
 * trimmed with a thin ribbon in the spine colour; the year sits on the band in heavy white serif
 * (other books show their title in bold Chinese). A faint hinge groove runs down the spine side.
 *
 * One node, one cached draw pass: shapes and text are rebuilt only when the size changes, the
 * photo is a cached bitmap (see [CoverBitmaps]) drawn centre-cropped. Size it from outside;
 * text scales with the width.
 *
 * @param decodePx longest side asked of the image loader; keep ≤ 640 so the fast thumbnail
 *   path is used.
 */
@Composable
fun CoverFace(
    book: BookCollection,
    photo: Photo?,
    spine: BookSpineColor,
    modifier: Modifier = Modifier,
    title: String = book.coverTitle(),
    decodePx: Int = CoverDecodePx,
) {
    val look = rememberCoverLook(photo, spine, title, decodePx)
    Spacer(
        modifier.drawWithCache {
            val cover = buildCover(look, size)
            onDrawBehind { cover(this) }
        },
    )
}

/** Everything a cover needs besides its size; built in composition, drawn in [buildCover]. */
@Immutable
internal class CoverLook(
    val image: CoverBitmapHolder,
    val title: String,
    val numeral: Boolean,
    val measurer: TextMeasurer,
    val cloth: ImageBitmap,
    val bandColor: Color,
    val ribbonColor: Color,
    val grain: Boolean,
    val chinese: Boolean,
)

@Composable
internal fun rememberCoverLook(photo: Photo?, spine: BookSpineColor, title: String, decodePx: Int): CoverLook {
    val image = rememberCoverBitmap(photo?.uri, decodePx)
    val measurer = sharedTextMeasurer()
    val cloth = cachedTexture(StageTexture.Cloth)
    val grain = "nograin" !in app.fliphoto.wheel.WheelTrace.off
    val chinese = rememberLocalizedFormats().chinese
    return remember(image, title, measurer, cloth, spine, grain, chinese) {
        CoverLook(
            image = image,
            title = title,
            numeral = title.isNotEmpty() && title.all { it.isDigit() },
            measurer = measurer,
            cloth = cloth,
            bandColor = lerp(BandInk, spine.deepColor, 0.20f).copy(alpha = 0.94f),
            ribbonColor = spine.color,
            grain = grain,
            chinese = chinese,
        )
    }
}

/**
 * Builds the cover's shapes and text for [size] once (inside a draw cache) and returns the
 * per-frame draw. The photo is read when drawing, so its arrival only re-draws.
 */
internal fun CacheDrawScope.buildCover(look: CoverLook, size: Size): DrawScope.() -> Unit {
    if (app.fliphoto.wheel.WheelTrace.enabled) android.os.Trace.beginSection("cover:cache")
    val w = size.width
    val h = size.height
    val outline = Path().apply { addOutline(CoverShape.createOutline(size, layoutDirection, this@buildCover)) }
    // Band: taller on the spine side, arching up towards the fore-edge.
    val leftY = h * 0.315f
    val rightY = h * 0.205f
    val band = Path().apply {
        moveTo(0f, 0f)
        lineTo(w, 0f)
        lineTo(w, rightY)
        quadraticBezierTo(w * 0.52f, h * 0.29f, 0f, leftY)
        close()
    }
    val ribbon = Path().apply {
        moveTo(w, rightY)
        quadraticBezierTo(w * 0.52f, h * 0.29f, 0f, leftY)
    }
    val clothBrush = ShaderBrush(ImageShader(look.cloth, TileMode.Repeated, TileMode.Repeated))
    val hinge = Brush.horizontalGradient(
        0f to Color.Transparent,
        0.45f to Color.Black.copy(alpha = 0.22f),
        0.62f to Color.White.copy(alpha = 0.10f),
        1f to Color.Transparent,
        startX = w * 0.030f,
        endX = w * 0.085f,
    )
    val inset = w * 0.095f
    val title = look.title
    val measurer = look.measurer
    val text = if (look.numeral) {
        // Fit the year to ~80% of the width.
        val probe = measurer.measureCached(title, Stage.numeral((w * 0.30f).toSp(), CoverInk))
        val scale = (w * 0.80f) / probe.size.width.coerceAtLeast(1)
        measurer.measureCached(title, Stage.numeral((w * 0.30f * scale).toSp(), CoverInk))
    } else {
        measurer.measureCached(
            title,
            Stage.title((w * 0.135f).toSp(), CoverInk, look.chinese),
            softWrap = false,
            constraints = Constraints(maxWidth = (w - inset * 1.6f).toInt()),
        )
    }
    // Centre the glyphs vertically in the band's thinner (right) half.
    val textTop = if (look.numeral) h * 0.115f - text.size.height / 2f + h * 0.005f else h * 0.12f - text.size.height / 2f
    val dstSize = IntSize(w.roundToInt(), h.roundToInt())
    val bandColor = look.bandColor
    val ribbonColor = look.ribbonColor
    val grain = look.grain
    val image = look.image
    if (app.fliphoto.wheel.WheelTrace.enabled) android.os.Trace.endSection()
    return {
        clipPath(outline) {
            drawRect(Stage.PageBack, size = size)
            val bmp = image.bitmap
            if (bmp != null) {
                val crop = centerCrop(bmp.width, bmp.height, w, h)
                drawImage(bmp, srcOffset = crop.first, srcSize = crop.second, dstSize = dstSize)
            }
            drawPath(band, bandColor)
            if (grain) drawPath(band, clothBrush, alpha = 0.35f, blendMode = BlendMode.Overlay)
            drawPath(ribbon, ribbonColor, style = Stroke(width = w * 0.016f))
            drawRect(hinge, size = size)
            drawText(text, topLeft = Offset(inset, textTop))
        }
    }
}

/** Source rect (offset, size) of a [sw]×[sh] image that fills [w]×[h] keeping its aspect. */
private fun centerCrop(sw: Int, sh: Int, w: Float, h: Float): Pair<IntOffset, IntSize> {
    val scale = maxOf(w / sw, h / sh)
    val cw = (w / scale).roundToInt().coerceIn(1, sw)
    val ch = (h / scale).roundToInt().coerceIn(1, sh)
    return IntOffset((sw - cw) / 2, (sh - ch) / 2) to IntSize(cw, ch)
}

private val BandInk = Color(0xFF151515)
private val CoverInk = Color(0xFFF7F5F0)

/**
 * One text measurer for every cover and wheel label: they enter and leave the wheel all the
 * time, and the same few strings ("2026", "全部"…) at the same sizes come back again and again,
 * so a shared cache turns their layout into a lookup.
 */
@Composable
internal fun sharedTextMeasurer(): TextMeasurer {
    val resolver = LocalFontFamilyResolver.current
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val locales = LocalConfiguration.current.locales
    return remember(resolver, density, direction, locales) { CoverMeasurer.get(resolver, density, direction, locales) }
}

private object CoverMeasurer {
    private data class MeasurerKey(
        val resolver: FontFamily.Resolver,
        val density: Density,
        val direction: LayoutDirection,
        val locales: LocaleList,
    )

    private var key: MeasurerKey? = null
    private var measurer: TextMeasurer? = null

    fun get(resolver: FontFamily.Resolver, density: Density, direction: LayoutDirection, locales: LocaleList): TextMeasurer {
        val k = MeasurerKey(resolver, density, direction, locales)
        val cached = measurer
        if (cached != null && key == k) return cached
        layouts.clear()
        return TextMeasurer(resolver, density, direction, cacheSize = 0).also {
            measurer = it
            key = k
        }
    }

    private data class TextKey(
        val measurer: TextMeasurer,
        val text: String,
        val style: TextStyle,
        val maxLines: Int,
        val softWrap: Boolean,
        val constraints: Constraints,
    )

    private val layouts = HashMap<TextKey, TextLayoutResult>()

    fun layout(
        measurer: TextMeasurer,
        text: String,
        style: TextStyle,
        maxLines: Int,
        softWrap: Boolean,
        constraints: Constraints,
    ): TextLayoutResult {
        val k = TextKey(measurer, text, style, maxLines, softWrap, constraints)
        layouts[k]?.let { return it }
        if (layouts.size > 64) layouts.clear()
        return measurer.measure(
            AnnotatedString(text),
            style = style,
            maxLines = maxLines,
            softWrap = softWrap,
            overflow = TextOverflow.Ellipsis,
            constraints = constraints,
        ).also { layouts[k] = it }
    }
}

/**
 * Lays out one line of [text] once per process and hands back the same result afterwards (the
 * wheel brings the same years and titles back all the time). Single line with ellipsis when width is constrained.
 */
internal fun TextMeasurer.measureCached(
    text: String,
    style: TextStyle,
    softWrap: Boolean = true,
    constraints: Constraints = Constraints(),
): TextLayoutResult = CoverMeasurer.layout(this, text, style, maxLines = 1, softWrap = softWrap, constraints = constraints)
