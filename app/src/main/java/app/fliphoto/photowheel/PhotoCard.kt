package app.fliphoto.photowheel

import android.content.Context
import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import android.util.LruCache
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Book
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.VectorPainter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFontFamilyResolver
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import app.fliphoto.R
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.AtelierStore
import app.fliphoto.stage.Stage
import app.fliphoto.stage.rememberLocalizedFormats
import app.fliphoto.wheel.WheelTrace
import coil.imageLoader
import coil.request.ImageRequest
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlin.math.max
import kotlin.math.roundToInt

// ---------------------------------------------------------------------------- thumbnails

/**
 * Card thumbnails, decoded once and handed out synchronously.
 *
 * Cards enter the wheel many times a second during a fling. Going through an image composable
 * each time costs a request and a painter on the main thread at exactly the frame a card enters;
 * here a photo seen once is just a bitmap, drawn in the card's (cached) layer. Loads go through
 * the app's image loader (the fast system-thumbnail path for ≤ 680 px) and are not tied to the
 * card that asked: a card that leaves mid-load still leaves the bitmap for the next time.
 */
internal object PhotoThumbs {
    /** Longest side asked for; the system thumbnail path serves up to 680 px. */
    const val Px = 640

    private val cache = object : LruCache<Uri, ImageBitmap>(72 * 1024 * 1024) {
        override fun sizeOf(key: Uri, value: ImageBitmap): Int = value.width * value.height * 4
    }
    private val pending = HashMap<Uri, Deferred<ImageBitmap?>>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    fun peek(uri: Uri): ImageBitmap? = cache.get(uri)

    /** Starts loading [uri] if it is not cached or already on its way. Main thread. */
    fun request(context: Context, uri: Uri): Deferred<ImageBitmap?> {
        peek(uri)?.let { return CompletableDeferred(it) }
        pending[uri]?.let { return it }
        val app = context.applicationContext
        val job = scope.async(start = CoroutineStart.LAZY) {
            try {
                decode(app, uri)
            } finally {
                pending.remove(uri)
            }
        }
        pending[uri] = job
        job.start()
        return job
    }

    private suspend fun decode(context: Context, uri: Uri): ImageBitmap? {
        val request = ImageRequest.Builder(context).data(uri).size(Px).build()
        val drawable = runCatching { context.imageLoader.execute(request).drawable }.getOrNull()
        val bitmap = (drawable as? BitmapDrawable)?.bitmap ?: return null
        // Start the texture upload now, off the frame where the card first draws.
        bitmap.prepareToDraw()
        return bitmap.asImageBitmap().also { cache.put(uri, it) }
    }
}

@Stable
internal class ThumbHolder(val initial: ImageBitmap?) {
    var bitmap: ImageBitmap? by mutableStateOf(initial)
}

/** The card thumbnail of [uri]: at once when cached, else later through the holder. Read it in draw. */
@Composable
internal fun rememberThumb(uri: Uri): ThumbHolder {
    val context = LocalContext.current
    val holder = remember(uri) { ThumbHolder(PhotoThumbs.peek(uri)) }
    if (holder.initial == null) {
        LaunchedEffect(holder) { holder.bitmap = PhotoThumbs.request(context, uri).await() }
    }
    return holder
}

// ---------------------------------------------------------------------------- text

/**
 * Laid-out label and badge texts, shared by every card and label. The same dates and sizes come
 * back all the time, so most labels entering the wheel are a lookup, not a layout.
 */
private object WheelText {
    private data class Key(val measurer: TextMeasurer, val text: String, val style: TextStyle)

    private val layouts = LruCache<Key, TextLayoutResult>(600)

    fun layout(measurer: TextMeasurer, text: String, style: TextStyle): TextLayoutResult {
        val k = Key(measurer, text, style)
        layouts.get(k)?.let { return it }
        return measurer.measure(
            AnnotatedString(text),
            style = style,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Clip,
            constraints = Constraints(),
        ).also { layouts.put(k, it) }
    }
}

/** Sizes, styles and shared pieces of the cards and labels, all derived from the screen width W. */
@Stable
internal class WheelDecor(
    private val measurer: TextMeasurer,
    /** Screen width W in px. */
    val widthPx: Float,
    val bookIcon: VectorPainter,
    density: Density,
    coverLabel: String,
    chinese: Boolean,
) {
    val cornerPx: Float = CardCorner * widthPx
    val dateStyle: TextStyle = Stage.numeral(fixedSp(0.085f * widthPx, density), Stage.Night.ink)
    val subStyle: TextStyle = Stage.body(fixedSp(0.030f * widthPx, density), SubInk)
    private val coverStyle: TextStyle = Stage.title(fixedSp(0.030f * widthPx, density), CoverInk, chinese)
    private val clockStyle: TextStyle = TextStyle(
        fontFamily = Stage.SansFamily,
        fontWeight = FontWeight.SemiBold,
        fontSize = fixedSp(0.030f * widthPx, density),
        color = Color.White,
    )
    val labelGap: Float = 0.008f * widthPx

    fun text(s: String, style: TextStyle): TextLayoutResult = WheelText.layout(measurer, s, style)
    val coverText: TextLayoutResult = text(coverLabel, coverStyle)
    fun clockText(s: String): TextLayoutResult = text(s, clockStyle)
}

@Composable
internal fun rememberWheelDecor(): WheelDecor {
    val density = LocalDensity.current
    val widthPx = with(density) { LocalConfiguration.current.screenWidthDp.dp.toPx() }
    val resolver = LocalFontFamilyResolver.current
    val direction = LocalLayoutDirection.current
    val book = rememberVectorPainter(Icons.Outlined.Book)
    val label = stringResource(R.string.cover_badge)
    val locales = LocalConfiguration.current.locales
    val chinese = rememberLocalizedFormats().chinese
    return remember(widthPx, density, resolver, direction, book, label, locales, chinese) {
        WheelDecor(TextMeasurer(resolver, density, direction, cacheSize = 0), widthPx, book, density, label, chinese)
    }
}

/** px → sp that ignores the user's font scale (the wheel is geometry, not body text). */
private fun fixedSp(px: Float, density: Density): TextUnit = (px / (density.density * density.fontScale)).sp

internal const val CardCorner = 0.03f
private val CoverInk = Color(0xFF1A1A1A)
private val SubInk = Color(0xFFA1A1A6)
private val Placeholder = Color(0xFF1C1C1E)
private val BadgeShade = Color(0x73000000)

// ---------------------------------------------------------------------------- card

/** Width and height (px) of a card of [aspect] fitted in a box of [boxW] × [boxH]. */
internal fun cardSize(aspect: Float, boxW: Float, boxH: Float): Size {
    val a = if (aspect > 0f) aspect else 0.75f
    return if (boxW / boxH < a) Size(boxW, boxW / a) else Size(boxH * a, boxH)
}

/** Lays the child out at the card size for [aspect] inside the incoming box, centred. */
internal fun Modifier.fitCard(aspect: Float): Modifier = layout { measurable, c ->
    val s = cardSize(aspect, c.maxWidth.toFloat(), c.maxHeight.toFloat())
    val w = s.width.roundToInt().coerceAtLeast(1)
    val h = s.height.roundToInt().coerceAtLeast(1)
    val p = measurable.measure(Constraints.fixed(w, h))
    layout(c.maxWidth, c.maxHeight) { p.place((c.maxWidth - w) / 2, (c.maxHeight - h) / 2) }
}

/**
 * One photo card: the thumbnail (centre-cropped to the card), rounded corners and the small
 * badges — 封面 (top right, yellow), star (top left: favourite or sharpest of its group) and the
 * video length (bottom left). [tint] 0..1 washes it red (being deleted); [badgeAlpha] fades the
 * badges (on the way into the detail view).
 */
internal fun DrawScope.drawPhotoCard(
    bitmap: ImageBitmap?,
    cornerPx: Float,
    decor: WheelDecor,
    durationText: String?,
    isCover: Boolean,
    isStar: Boolean,
    badgeAlpha: Float = 1f,
    tint: Float = 0f,
) {
    val w = size.width
    val h = size.height
    if (w <= 0f || h <= 0f) return
    val path = Path().apply { addRoundRect(RoundRect(0f, 0f, w, h, CornerRadius(cornerPx))) }
    clipPath(path) {
        if (bitmap != null && bitmap.width > 0 && bitmap.height > 0) {
            val bw = bitmap.width
            val bh = bitmap.height
            val cardAspect = w / h
            val imageAspect = bw.toFloat() / bh
            val srcOffset: IntOffset
            val srcSize: IntSize
            if (imageAspect > cardAspect) {
                val sw = (bh * cardAspect).roundToInt().coerceIn(1, bw)
                srcOffset = IntOffset((bw - sw) / 2, 0)
                srcSize = IntSize(sw, bh)
            } else {
                val sh = (bw / cardAspect).roundToInt().coerceIn(1, bh)
                srcOffset = IntOffset(0, (bh - sh) / 2)
                srcSize = IntSize(bw, sh)
            }
            drawImage(
                image = bitmap,
                srcOffset = srcOffset,
                srcSize = srcSize,
                dstOffset = IntOffset.Zero,
                dstSize = IntSize(w.roundToInt(), h.roundToInt()),
                filterQuality = FilterQuality.Low,
            )
        } else {
            drawRect(Placeholder)
        }
        if (tint > 0.001f) drawRect(Stage.Delete, alpha = 0.55f * tint.coerceAtMost(1f))
    }
    if (badgeAlpha <= 0.01f) return
    val unit = decor.widthPx
    val pad = 0.022f * unit

    if (isCover) {
        val text = decor.coverText
        val ph = 0.056f * unit
        val icon = 0.032f * unit
        val padH = 0.017f * unit
        val gap = 0.007f * unit
        val pw = padH + icon + gap + text.size.width + padH
        val x = w - pad - pw
        val y = pad
        drawRoundRect(Stage.Favorite, Offset(x, y), Size(pw, ph), CornerRadius(ph / 2f), alpha = badgeAlpha)
        translate(x + padH, y + (ph - icon) / 2f) {
            with(decor.bookIcon) { draw(Size(icon, icon), alpha = badgeAlpha, colorFilter = ColorFilter.tint(CoverInk)) }
        }
        drawText(text, topLeft = Offset(x + padH + icon + gap, y + (ph - text.size.height) / 2f), alpha = badgeAlpha)
    }

    if (isStar) {
        val d = 0.054f * unit
        val c = Offset(pad + d / 2f, pad + d / 2f)
        drawCircle(BadgeShade, radius = d / 2f, center = c, alpha = badgeAlpha)
        drawPath(starPath(c, outer = d * 0.31f, inner = d * 0.135f), Stage.Favorite, alpha = badgeAlpha)
    }

    if (durationText != null) {
        val text = decor.clockText(durationText)
        val ph = 0.056f * unit
        val padH = 0.017f * unit
        val tri = 0.019f * unit
        val gap = 0.008f * unit
        val pw = padH + tri + gap + text.size.width + padH
        val x = pad
        val y = h - pad - ph
        drawRoundRect(BadgeShade, Offset(x, y), Size(pw, ph), CornerRadius(ph / 2f), alpha = badgeAlpha)
        val tx = x + padH
        val ty = y + ph / 2f
        val play = Path().apply {
            moveTo(tx, ty - tri * 0.58f)
            lineTo(tx + tri, ty)
            lineTo(tx, ty + tri * 0.58f)
            close()
        }
        drawPath(play, Color.White, alpha = badgeAlpha)
        drawText(text, topLeft = Offset(tx + tri + gap, y + (ph - text.size.height) / 2f), alpha = badgeAlpha)
    }
}

private fun starPath(c: Offset, outer: Float, inner: Float): Path = Path().apply {
    for (k in 0 until 10) {
        val r = if (k % 2 == 0) outer else inner
        val a = Math.toRadians((-90.0 + k * 36.0))
        val x = c.x + r * kotlin.math.cos(a).toFloat()
        val y = c.y + r * kotlin.math.sin(a).toFloat()
        if (k == 0) moveTo(x, y) else lineTo(x, y)
    }
    close()
}

/** Whether [entry] shows the 封面 badge: the day's chosen cover, or its automatic one when none is chosen. */
internal fun AtelierStore.isDayCover(entry: WheelEntry): Boolean {
    val chosen = dayCoverPhotoId(entry.year, entry.month, entry.day)
    return chosen == entry.id || (chosen == null && entry.autoCover)
}

/** Holder for the card's layout coordinates (for the swipe, which works in screen pixels). */
internal class CoordsRef {
    var coords: LayoutCoordinates? = null
    /** The photo the card shows now (the slot's node outlives it). */
    var id: Long = Long.MIN_VALUE
}

/**
 * A card on the wheel. Drawn once into the wheel slot's cached layer; it re-draws only when its
 * thumbnail arrives or a badge changes. While the card is lifted off the wheel (swipe, detail
 * view) it is hidden here and drawn by the lifted-card layer instead.
 */
@Composable
internal fun WheelCardItem(
    entry: WheelEntry,
    store: AtelierStore,
    decor: WheelDecor,
    stage: CardStage,
) {
    if (WheelTrace.enabled) SideEffect { WheelTrace.content++ }
    val thumb = rememberThumb(entry.photo.uri)
    val isCover = store.isDayCover(entry)
    val isStar = store.isFavorite(entry.id) || entry.isBest
    val ref = remember { CoordsRef() }
    val id = entry.id
    ref.id = id
    Spacer(
        Modifier
            .fitCard(entry.photo.aspectRatio)
            .graphicsLayer { alpha = if (stage.liftedId == id) 0f else 1f }
            .cardSwipe(stage, ref)
            .drawBehind {
                drawPhotoCard(thumb.bitmap, decor.cornerPx, decor, entry.durationText, isCover, isStar)
            },
    )
}

/**
 * Date and file size beside a card, drawn from cached layouts.
 */
@Composable
internal fun WheelLabelItem(entry: WheelEntry, decor: WheelDecor, stage: CardStage) {
    if (WheelTrace.enabled) SideEffect { WheelTrace.content++ }
    val line1 = decor.text(entry.dateText, decor.dateStyle)
    val line2 = decor.text(entry.sizeText, decor.subStyle)
    val group = if (entry.groupLead) {
        val text = pluralStringResource(R.plurals.cleanup_wheel_group_count, entry.similarCount, entry.similarCount)
        decor.text(text, decor.subStyle)
    } else null
    val gap = decor.labelGap
    val w = maxOf(line1.size.width, line2.size.width, group?.size?.width ?: 0)
    val h = line1.size.height + gap + line2.size.height + (group?.let { gap + it.size.height } ?: 0f)
    val density = LocalDensity.current
    val id = entry.id
    Spacer(
        Modifier
            .size(with(density) { w.toDp() }, with(density) { h.toDp() })
            .graphicsLayer { alpha = if (stage.liftedId == id) stage.liftedLabelAlpha else 1f }
            .drawBehind {
                drawText(line1, topLeft = Offset((size.width - line1.size.width) / 2f, 0f))
                drawText(line2, topLeft = Offset((size.width - line2.size.width) / 2f, line1.size.height + gap))
                if (group != null) {
                    val y = line1.size.height + line2.size.height + 2 * gap
                    drawText(group, topLeft = Offset((size.width - group.size.width) / 2f, y))
                }
            },
    )
}
