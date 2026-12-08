package app.fliphoto.cover

import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageShader
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.Photo
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageTexture
import kotlin.math.roundToInt

/** Share of the book's width taken by the cover (0.34 W of a 0.41 W book). */
const val ClosedBookCoverFraction = 0.83f

/**
 * A closed hardcover book seen from the front. Left: the [CoverFace]. To its right, from front
 * to back: the edge of the front board (spine colour, book cloth), the fore-edge of the page
 * block (white, paper grain, faint page lines; thicker for books with more photos) and the
 * edge of the back board (darker spine colour). The boards overhang the pages a little at top
 * and bottom. A soft drop shadow sits below.
 *
 * Fill the box you give it (≈ 0.41 W × 0.50 W on the home wheel). Everything but the photo is
 * drawn in cached draw passes; the shadow is a pre-blurred image, so nothing is blurred per frame.
 */
@Composable
fun ClosedBook(
    book: BookCollection,
    coverPhoto: Photo?,
    spine: BookSpineColor,
    modifier: Modifier = Modifier,
    title: String = book.coverTitle(),
) {
    val look = rememberCoverLook(coverPhoto, spine, title, CoverDecodePx)
    val paper = cachedTexture(StageTexture.Paper)
    val thickness = book.pageThicknessScore
    // One node, one draw cache: the book body and its cover.
    Spacer(
        modifier.drawWithCache {
            if (app.fliphoto.wheel.WheelTrace.enabled) android.os.Trace.beginSection("book:cache")
            val bw = size.width
            val bh = size.height
            val coverW = bw * ClosedBookCoverFraction
            val frontEdge = bw * 0.035f
            val pages = bw * (0.030f + 0.055f * thickness)
            val backEdge = bw * 0.026f
            val start = bw * 0.05f
            val frontRight = coverW + frontEdge
            val pagesRight = frontRight + pages
            val backRight = pagesRight + backEdge
            val r = coverW * 0.09f
            val overhang = bh * 0.022f

            fun slab(right: Float, top: Float, bottom: Float) = Path().apply {
                addRoundRect(
                    RoundRect(
                        left = start, top = top, right = right, bottom = bottom,
                        topLeftCornerRadius = CornerRadius.Zero,
                        topRightCornerRadius = CornerRadius(r, r),
                        bottomRightCornerRadius = CornerRadius(r, r),
                        bottomLeftCornerRadius = CornerRadius.Zero,
                    ),
                )
            }
            val back = slab(backRight, 0f, bh)
            val block = slab(pagesRight, overhang, bh - overhang)
            val front = slab(frontRight, 0f, bh)
            val clothBrush = ShaderBrush(ImageShader(look.cloth, TileMode.Repeated, TileMode.Repeated))
            val paperBrush = ShaderBrush(ImageShader(paper, TileMode.Repeated, TileMode.Repeated))
            val grain = look.grain

            val blur = bw * 0.075f
            val shadow = BookShadow.get(backRight.roundToInt(), bh.roundToInt(), r, blur)
            val pad = blur * BookShadow.PadInRadii
            val shadowOffset = IntOffset((bw * 0.035f - pad).roundToInt(), (bh * 0.045f - pad).roundToInt())
            val shadowSize = IntSize((backRight + 2 * pad).roundToInt(), (bh + 2 * pad).roundToInt())

            // Page lines on the visible fore-edge strip.
            val lineCount = (3 + thickness * 5).roundToInt()
            val lineXs = FloatArray(lineCount) { k ->
                frontRight + pages * (k + 1) / (lineCount + 1)
            }
            val cover = buildCover(look, Size(coverW, bh))
            if (app.fliphoto.wheel.WheelTrace.enabled) android.os.Trace.endSection()
            onDrawBehind {
                drawImage(
                    shadow,
                    dstOffset = shadowOffset,
                    dstSize = shadowSize,
                    alpha = 0.30f,
                    filterQuality = FilterQuality.Low,
                )
                drawPath(back, spine.deepColor)
                if (grain) drawPath(back, clothBrush, alpha = 0.45f, blendMode = BlendMode.Overlay)
                drawPath(block, Stage.PageFront)
                if (grain) drawPath(block, paperBrush, alpha = 0.40f, blendMode = BlendMode.Overlay)
                for (x in lineXs) {
                    drawLine(
                        PageLine,
                        start = Offset(x, overhang + r * 0.5f),
                        end = Offset(x, bh - overhang - r * 0.5f),
                        strokeWidth = 1.5f,
                    )
                }
                drawPath(front, spine.color)
                if (grain) drawPath(front, clothBrush, alpha = 0.45f, blendMode = BlendMode.Overlay)
                // A hairline where the board edge meets the pages reads as depth.
                drawLine(
                    EdgeShade,
                    start = Offset(frontRight - 1f, r),
                    end = Offset(frontRight - 1f, bh - r),
                    strokeWidth = 2f,
                )
                cover(this)
            }
        },
    )
}

/** [ClosedBook] dressed from the store's cover config (custom photo, spine colour, title). */
@Composable
fun ClosedBook(
    book: BookCollection,
    store: AtelierStore,
    indexHint: Int,
    modifier: Modifier = Modifier,
) {
    val config = store.coverConfigFor(book.id, indexHint)
    val photo = remember(book, config.customPhotoId) { book.coverPhoto(config) }
    ClosedBook(
        book = book,
        coverPhoto = photo,
        spine = config.spineColor,
        title = book.coverTitle(config),
        modifier = modifier,
    )
}

private val PageLine = Color(0x14000000)
private val EdgeShade = Color(0x22000000)
