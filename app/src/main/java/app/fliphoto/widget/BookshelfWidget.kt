package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.widget.RemoteViews
import androidx.compose.ui.graphics.toArgb
import app.fliphoto.R
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.PhotoRepository
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/**
 * The bookshelf (4×2; 2×2 to 4×3): the user's own books, favourites and year books as printed
 * photo hardcovers standing face out on the widget's paper, side by side in one row. The photo
 * fills each cover, pressed in along the spine; the edge of the pages shows at the side and the
 * foot; the title stands at the foot of the cover in white. A tap on a book opens it. When there
 * are more books than fit, the next one peeks in at the right edge, cut off; a tap on it brings
 * the next books. A small widget shows one book in the middle.
 */
class BookshelfWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(ShelfRenderer.ActionNext)
}

/** A book ready to draw: [color] is its spine colour in the app (the cover's colour when it has no photo). */
internal class ShelfBook(
    val entry: ShelfEntry,
    val title: String,
    val numeral: Boolean,
    val color: Int,
    val cover: Bitmap?,
    val count: Int,
)

internal object ShelfRenderer : WidgetRenderer {
    const val ActionNext = "app.fliphoto.widget.SHELF_NEXT"
    private val decks = arrayOf(Deck(R.id.sh_flip, arrayOf(Slot(R.id.sh_0_day, R.id.sh_0_night), Slot(R.id.sh_1_day, R.id.sh_1_night)), leavingMoves = true))
    private val zones = arrayOf(
        TapZone(R.id.sh_zone_0, R.id.sh_cols_0, R.id.sh_col_0, R.id.sh_rows_0, R.id.sh_click_0),
        TapZone(R.id.sh_zone_1, R.id.sh_cols_1, R.id.sh_col_1, R.id.sh_rows_1, R.id.sh_click_1),
        TapZone(R.id.sh_zone_2, R.id.sh_cols_2, R.id.sh_col_2, R.id.sh_rows_2, R.id.sh_click_2),
        TapZone(R.id.sh_zone_3, R.id.sh_cols_3, R.id.sh_col_3, R.id.sh_rows_3, R.id.sh_click_3),
    )
    private val nextZone = TapZone(R.id.sh_zone_next, R.id.sh_cols_next, R.id.sh_col_next, R.id.sh_rows_next, R.id.sh_click_next)
    private val lastPage = HashMap<Int, Pair<String, Page>>()

    override fun forget(context: Context, id: Int) {
        lastPage.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("shelf_page_$id").apply()
    }

    override fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?) {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        val key = WidgetLibrary.key(context)
        val size = WidgetSizes.of(manager.getAppWidgetOptions(id), WidgetDp(340f, 170f))
        val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
        val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, today, zone)
        val entries = facts?.let { f -> orderShelf(f.custom.map { it.record.id to it.ids.size }, f.favorites.size, f.years) }.orEmpty()
        val slots = shelfSlots(size.width, size.height, entries.size)
        val pages = shelfPages(entries.size, slots)
        val withNext = pages > 1
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val oldPage = prefs.getInt("shelf_page_$id", 0).mod(pages)
        val page = if (action == ActionNext) (oldPage + 1).mod(pages) else oldPage
        prefs.edit().putInt("shelf_page_$id", page).apply()
        val turn = action == ActionNext && pages > 1
        val kit = WidgetKit.get(context)

        pushWidget(manager, id) { scale ->
            // Still: one page (light + dark). Turning: the old page as well.
            val plan = pxPlan(context, size, bitmaps = if (turn) 4f else 2f, scale)
            fun pageOf(p: Int): Pair<ShelfRow, Page> {
                val range = shelfPage(entries.size, slots, p)
                val row = ShelfRow(plan.w / plan.dp, plan.h / plan.dp, range.count(), slots, withNext)
                val books = if (facts == null) emptyList() else resolve(context, key, settings, facts, entries, range.toList(), plan, row, zone)
                val next = if (facts == null || !withNext) null else resolve(context, key, settings, facts, entries, listOf((range.last + 1).mod(entries.size)), plan, row, zone).firstOrNull()
                return row to page(context, kit, plan, row, books, next, key.access)
            }
            val (row, picture) = pageOf(page)
            val views = RemoteViews(context.packageName, R.layout.widget_shelf)
            val pageKey = "$page|${shelfPage(entries.size, slots, page).joinToString(",") { entries[it].id }}|${plan.w}x${plan.h}|${key.access}"
            val old = lastPage[id]?.takeIf { it.first.startsWith("$oldPage|") }?.second?.let { fitPage(it, plan.w, plan.h) }
                ?: if (turn && facts != null) pageOf(oldPage).second else null
            if (turn && old != null) {
                Flips.turn(views, decks, 0, old, picture)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, BookshelfWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, picture)
            }
            lastPage[id] = pageKey to picture

            // Tap areas: a column over each book (borders halfway between books), then the next book's.
            val range = shelfPage(entries.size, slots, page)
            val cols = row.zones()
            for (k in zones.indices) {
                val index = range.toList().getOrNull(k)
                val col = cols.getOrNull(k)
                if (facts == null || index == null || col == null) {
                    // With nothing to show, the whole widget opens the app.
                    val all = facts == null || entries.isEmpty()
                    views.placeTap(zones[k], if (k == 0 && all) RectF(0f, 0f, plan.w.toFloat(), plan.h.toFloat()) else null, plan.w, plan.h)
                    if (k == 0 && all) {
                        views.setOnClickPendingIntent(zones[0].click, openAppIntent(context, id * 16 + 3))
                        views.setContentDescription(zones[0].click, if (key.access == MediaAccess.None) context.getString(R.string.widget_memories_permission) else context.getString(R.string.widget_empty_library))
                    }
                    continue
                }
                val e = entries[index]
                views.placeTap(zones[k], RectF(col.start * plan.dp, 0f, col.endInclusive * plan.dp, plan.h.toFloat()), plan.w, plan.h)
                views.setOnClickPendingIntent(zones[k].click, openBookIntent(context, id, 4 + k, e.id, -1))
                views.setContentDescription(zones[k].click, context.getString(R.string.widget_open_book, titleOf(context, settings, facts, e)))
            }
            if (withNext) {
                val col = cols.last()
                views.placeTap(nextZone, RectF(col.start * plan.dp, 0f, plan.w.toFloat(), plan.h.toFloat()), plan.w, plan.h)
                views.setOnClickPendingIntent(R.id.sh_click_next, selfIntent(context, BookshelfWidget::class.java, ActionNext, id, 2))
                views.setContentDescription(R.id.sh_click_next, context.getString(R.string.widget_next_shelf))
            } else {
                views.placeTap(nextZone, null, plan.w, plan.h)
            }
            views
        }
    }

    private fun shelfIndex(facts: LibraryFacts, e: ShelfEntry): Int = when (e.kind) {
        ShelfKind.Year -> facts.shelfIndexOfYear(e.year)
        ShelfKind.Custom -> facts.shelfIndexOfCustom(e.id)
        ShelfKind.Favorites -> facts.shelfIndexOfFavorites
    }

    /** The book's title as the shelf shows it (the user's own title for it, if any). */
    private fun titleOf(context: Context, settings: WidgetSettings, facts: LibraryFacts, e: ShelfEntry): String {
        settings.cover(e.id)?.customTitle?.takeIf { it.isNotBlank() }?.let { return it }
        return when (e.kind) {
            ShelfKind.Year -> LocalizedFormats(context).digits(e.year)
            ShelfKind.Custom -> facts.custom.firstOrNull { it.record.id == e.id }?.record?.title?.ifBlank { null } ?: context.getString(R.string.default_book_title)
            ShelfKind.Favorites -> context.getString(R.string.favorites)
        }
    }

    /** Titles, colours and cover photos (decoded at the cover's size in [row]) of the books at [indexes] of [entries]. */
    internal fun resolve(
        context: Context,
        key: LibraryKey,
        settings: WidgetSettings,
        facts: LibraryFacts,
        entries: List<ShelfEntry>,
        indexes: List<Int>,
        plan: PxPlan,
        row: ShelfRow,
        zone: ZoneId,
    ): List<ShelfBook> {
        val cw = ceil(row.bookW * plan.dp).toInt().coerceAtLeast(1)
        val ch = ceil(row.bookH * plan.dp).toInt().coerceAtLeast(1)
        return indexes.map { index ->
            val e = entries[index]
            val pick = settings.cover(e.id)?.customPhotoId
            val photo = when (e.kind) {
                ShelfKind.Year -> yearCover(context, key, e.year, pick, zone)
                ShelfKind.Custom -> {
                    val rc = facts.custom.first { it.record.id == e.id }
                    val rows = PhotoRepository.loadByIds(context, rc.ids).associateBy { it.id }
                    coverOf(rc.ids.mapNotNull { rows[it] }, pick)
                }
                ShelfKind.Favorites -> coverOf(PhotoRepository.loadByIds(context, facts.favorites).sortedByDescending { it.dateMillis }, pick)
            }
            val custom = settings.cover(e.id)?.customTitle?.takeIf { it.isNotBlank() }
            ShelfBook(
                entry = e,
                title = titleOf(context, settings, facts, e),
                numeral = custom == null && e.kind == ShelfKind.Year,
                color = settings.spine(e.id, shelfIndex(facts, e)).color.toArgb(),
                cover = photo?.let { WidgetLibrary.photo(context, it, cw, ch) },
                count = e.count,
            )
        }
    }

    // ------------------------------------------------------------------------------ drawing

    /** One page in light and dark. */
    internal fun page(context: Context, kit: WidgetKit, plan: PxPlan, row: ShelfRow, books: List<ShelfBook>, next: ShelfBook?, access: MediaAccess): Page =
        Page(draw(context, kit, WidgetInk(false), plan, row, books, next, access), draw(context, kit, WidgetInk(true), plan, row, books, next, access))

    /** One page of the shelf on [ink]'s paper: the books, each with its shadow, and the next one peeking in. */
    internal fun draw(context: Context, kit: WidgetKit, ink: WidgetInk, plan: PxPlan, row: ShelfRow, books: List<ShelfBook>, next: ShelfBook?, access: MediaAccess): Bitmap {
        val bmp = widgetBitmap(plan.w, plan.h)
        val c = Canvas(bmp)
        val dp = plan.dp
        c.drawRect(0f, 0f, plan.w.toFloat(), plan.h.toFloat(), Paint().apply { shader = kit.paperShader(ink.paper, dp / 2.4f) })
        if (books.isEmpty()) {
            val line = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            drawQuiet(c, kit, ink, plan, line)
            return roundCorners(bmp, bakedCorner(dp))
        }
        val rects = books.indices.map { k -> bookRect(row, row.lefts[k], dp) }
        val nextRect = row.nextLeft?.let { bookRect(row, it, dp) }
        // All the shadows first, so none falls over a neighbour.
        for (r in rects) drawShadow(c, ink, r, dp)
        nextRect?.let { drawShadow(c, ink, it, dp) }
        // The next book without its title: only its edge shows, and cut-off type would look broken.
        if (next != null && nextRect != null) drawBook(c, context, kit, ink, nextRect, next, dp, titled = false)
        for ((k, b) in books.withIndex()) drawBook(c, context, kit, ink, rects[k], b, dp)
        return roundCorners(bmp, bakedCorner(dp))
    }

    private fun bookRect(row: ShelfRow, left: Float, dp: Float) =
        RectF(left * dp, row.top * dp, (left + row.bookW) * dp, row.bottom * dp)

    /** The edge of the pages shows this far beyond the cover at the side and the foot. */
    private fun pageEdge(dp: Float) = max(2f, 1.2f * dp)

    /**
     * The book's shadows on the paper: a soft one thrown to the lower right by a light from the
     * upper left, and a short dark contact line where it stands. On dark paper, where a soft shadow
     * hardly shows, a deeper one hugs the book's right side and foot as well.
     */
    private fun drawShadow(c: Canvas, ink: WidgetInk, r: RectF, dp: Float) {
        val e = pageEdge(dp)
        val body = RectF(r.left, r.top, r.right + e, r.bottom + e)
        if (ink.dark) {
            c.drawSoftShadow(body, 5f * dp, 10f * dp, DarkShadow.soft, dx = 3f * dp, dy = 4f * dp)
            c.drawSoftShadow(body, 4f * dp, DarkShadow.hugBlur * dp, DarkShadow.hug, dx = 1.2f * dp, dy = 1.8f * dp)
            val foot = RectF(r.left + r.width() * 0.02f, body.bottom - 1.6f * dp, body.right + r.width() * 0.02f, body.bottom + 1.8f * dp)
            c.drawSoftShadow(foot, 1.5f * dp, DarkShadow.contactBlur * dp, DarkShadow.contact, dy = 0.6f * dp)
        } else {
            c.drawSoftShadow(body, 5f * dp, 10f * dp, 0.22f, dx = 3f * dp, dy = 4f * dp)
            val foot = RectF(r.left + r.width() * 0.04f, body.bottom - 1.6f * dp, body.right + r.width() * 0.03f, body.bottom + 2.2f * dp)
            c.drawSoftShadow(foot, 2f * dp, 2.6f * dp, 0.20f, dy = 0.6f * dp)
        }
    }

    /** The shadows that lift a book off dark paper: alphas, blurs in dp; and its lit top and left edge. */
    internal object DarkShadow {
        const val soft = 0.50f
        const val hug = 0.62f
        const val hugBlur = 3f
        const val contact = 0.85f
        const val contactBlur = 1.8f
        /** White over the cover along its top and left edge (12 %), a hairline: 1 px, half a dp on a dense screen. */
        const val litEdge = 0x1F
    }

    /**
     * One photo hardcover in [r]: the edge of the pages along the side and the foot; the cover
     * with the photo filling it (or the book's colour, quietened), pressed in along the spine; a
     * fine hairline; the title and the number of photos in white at its foot over the photo
     * darkening toward the bottom.
     */
    private fun drawBook(c: Canvas, context: Context, kit: WidgetKit, ink: WidgetInk, r: RectF, b: ShelfBook, dp: Float, titled: Boolean = true) {
        val rl = 2f * dp
        val rr = 5f * dp
        // The pages: cream, a little in from the cover at the spine and the head, out past it at the fore-edge and the foot.
        val e = pageEdge(dp)
        val pages = RectF(r.left + 4f * dp, r.top + 2.5f * dp, r.right + e, r.bottom + e)
        // In the dark, the pages are in the room's shade too.
        val pageColor = if (ink.dark) 0xFFA39A8B.toInt() else 0xFFF4EDE0.toInt()
        c.drawRoundRect(pages, rr, rr, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = pageColor })
        c.drawRoundRect(pages, rr, rr, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 0.5f * dp)
            color = 0x33000000
        })

        val outline = Path().apply { addRoundRect(r, floatArrayOf(rl, rl, rr, rr, rr, rr, rl, rl), Path.Direction.CW) }
        c.save()
        c.clipPath(outline)
        val photo = b.cover
        if (photo != null) c.drawPhoto(photo, r) else c.drawRect(r, Paint().apply { color = plainCover(b.color) })
        // The photo darkening toward the foot, under the title.
        if (titled) {
            val fade = r.bottom - r.height() * 0.35f
            c.drawRect(r.left, fade, r.right, r.bottom, Paint().apply {
                shader = LinearGradient(0f, fade, 0f, r.bottom, 0x00000000, 0x73000000, Shader.TileMode.CLAMP)
                isDither = true
            })
        }
        // Pressed in along the spine: a lit edge, then the groove of the hinge, then the board.
        val crease = r.width() * 0.05f
        val hl = max(1.5f, 0.45f * dp)
        val gc = crease * 0.62f
        val gh = max(2.5f, 0.8f * dp) / 2f
        fun at(x: Float) = (x / crease).coerceIn(0f, 1f)
        c.drawRect(r.left, r.top, r.left + crease, r.bottom, Paint().apply {
            shader = LinearGradient(r.left, 0f, r.left + crease, 0f,
                intArrayOf(0x66FFFFFF, 0x2EFFFFFF, 0x0A000000, 0x1F000000, 0x75000000, 0x1A000000, 0x24FFFFFF, 0x00FFFFFF),
                floatArrayOf(0f, at(hl), at(hl + 0.5f), at(gc - gh * 2.2f), at(gc), at(gc + gh * 1.4f), at(gc + gh * 2.6f), 1f),
                Shader.TileMode.CLAMP)
        })
        c.restore()
        // A hairline to part a light photo from the paper.
        c.drawPath(outline, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1f
            color = if (ink.dark) 0x26000000 else 0x29000000
        })
        // In the dark, the light catches the cover's top and left edge.
        if (ink.dark) {
            val sw = max(1f, 0.5f * dp)
            val i = sw / 2f
            val lit = Path().apply {
                moveTo(r.left + i, r.bottom - rl)
                lineTo(r.left + i, r.top + rl)
                quadTo(r.left + i, r.top + i, r.left + rl, r.top + i)
                lineTo(r.right - rr, r.top + i)
                quadTo(r.right - i, r.top + i, r.right - i, r.top + rr)
            }
            c.drawPath(lit, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = sw
                color = (DarkShadow.litEdge shl 24) or 0xFFFFFF
            })
        }

        if (titled) drawTitle(c, context, kit, r, crease, b, dp)
    }

    /** A book without a photo: its spine colour, quietened, and dark enough under white type. */
    private fun plainCover(color: Int): Int {
        val l = luminance(color)
        val g = (Math.pow(l, 1 / 2.2) * 255).toInt().coerceIn(0, 255)
        var c = mixRgb(color, (0xFF shl 24) or (g shl 16) or (g shl 8) or g, 0.45f)
        var t = 0f
        while (contrastRatio(c, 0xFFFFFFFF.toInt()) < 3.2 && t < 0.6f) {
            t += 0.04f
            c = mixRgb(color, 0xFF000000.toInt(), t).let { mixRgb(it, (0xFF shl 24) or (g shl 16) or (g shl 8) or g, 0.45f * (1 - t)) }
        }
        return c
    }

    /**
     * The title at the foot of the cover, white: a year in Playfair figures, another title in
     * Playfair (sans for Chinese) on up to two lines, made smaller as far as needed; under it the
     * number of photos in small type.
     */
    private fun drawTitle(c: Canvas, context: Context, kit: WidgetKit, r: RectF, crease: Float, b: ShelfBook, dp: Float) {
        if (b.title.isEmpty()) return
        val x = r.left + crease + r.width() * 0.07f
        val maxW = r.right - r.width() * 0.08f - x
        var baseline = r.bottom - r.height() * 0.07f
        val shade = 0x66000000
        if (b.count > 0) {
            val label = context.resources.getQuantityString(R.plurals.book_photo_count, b.count, b.count)
            val p = kit.sansPaint((r.width() * 0.085f).coerceIn(7.5f * dp, 11f * dp), 600, 0xE6FFFFFF.toInt())
            p.setShadowLayer(2f * dp, 0f, 0.5f * dp, shade)
            c.drawText(p.ellipsize(label, maxW), x, baseline, p)
            baseline -= p.textSize * 1.32f
        }
        val latin = b.title.all { it.code < 0x2E80 }
        if (b.numeral) {
            val p = titlePaint(kit, 100f, latin = true)
            p.textSize = numeralSize(p, b.title, r.height() * 0.125f, maxW)
            p.setShadowLayer(3f * dp, 0f, 0.8f * dp, shade)
            c.drawText(b.title, x, baseline, p)
            return
        }
        // Another title: up to two lines, smaller until it fits.
        val p = TextPaint(titlePaint(kit, min(r.width() * 0.15f, r.height() * 0.105f), latin))
        p.setShadowLayer(3f * dp, 0f, 0.8f * dp, shade)
        val min = 9f * dp
        var layout = titleLayout(b.title, p, maxW)
        while (p.textSize > min && (layout.lineCount > 2 || (0 until layout.lineCount).any { layout.getEllipsisCount(it) > 0 } || widest(layout) > maxW + 0.5f)) {
            p.textSize = max(min, p.textSize * 0.92f)
            layout = titleLayout(b.title, p, maxW)
        }
        val top = baseline - layout.getLineBaseline(layout.lineCount - 1)
        c.save()
        c.translate(x, top)
        layout.draw(c)
        c.restore()
    }

    private fun widest(layout: StaticLayout): Float = (0 until layout.lineCount).maxOfOrNull { layout.getLineWidth(it) } ?: 0f

    private fun titleLayout(text: String, p: TextPaint, maxW: Float): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, p, maxW.toInt().coerceAtLeast(1))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setLineSpacing(0f, 1.0f)
            .setIncludePad(false)
            .setMaxLines(2)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()

    /** White title type: Playfair, bold (system sans for scripts it lacks). */
    private fun titlePaint(kit: WidgetKit, size: Float, latin: Boolean): Paint =
        if (latin) {
            kit.liningPaint(size, 0xFFFFFFFF.toInt(), weight = 700)
        } else {
            kit.sansPaint(size, 700, 0xFFFFFFFF.toInt())
        }

    /** Nothing to show: one line of quiet type in the middle of the paper. */
    private fun drawQuiet(c: Canvas, kit: WidgetKit, ink: WidgetInk, plan: PxPlan, text: String) {
        val dp = plan.dp
        val p = kit.sansPaint(12f * dp, 600, ink.inkSoft)
        p.fitText(text, plan.w - 32f * dp, 9f * dp)
        val label = p.ellipsize(text, plan.w - 32f * dp)
        val fm = p.fontMetrics
        c.drawText(label, (plan.w - p.measureText(label)) / 2f, plan.h / 2f - (fm.ascent + fm.descent) / 2f, p)
    }

    /** Sample books for the picker previews and the lab (years only, so the picture needs no translation). */
    internal fun sampleBooks(context: Context, year: Int, n: Int, cover: (Int) -> Bitmap?): List<ShelfBook> {
        val formats = LocalizedFormats(context)
        val spines = listOf(BookSpineColor.VERMILION, BookSpineColor.MEADOW, BookSpineColor.COBALT, BookSpineColor.IRIS, BookSpineColor.SAFFRON, BookSpineColor.ROSE)
        val counts = listOf(412, 1280, 960, 640, 300, 210)
        return (0 until n).map { k ->
            val y = year - k
            ShelfBook(ShelfEntry("year:$y", ShelfKind.Year, counts[k % counts.size], y), formats.digits(y), true, spines[k % spines.size].color.toArgb(), cover(k), counts[k % counts.size])
        }
    }
}
