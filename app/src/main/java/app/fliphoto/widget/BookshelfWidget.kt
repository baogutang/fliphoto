package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.R
import app.fliphoto.data.PhotoRepository
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.max
import kotlin.math.min

/**
 * The bookshelf (4×2; 2×2 to 4×3): the user's own books, favourites and year books standing on a
 * shelf, real covers and titles. A tap on a book opens it; the strip at the right end shows the
 * next books when there are more than fit.
 */
class BookshelfWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(ShelfRenderer.ActionNext)
}

/** A book ready to draw. */
internal class ShelfBook(
    val entry: ShelfEntry,
    val title: String,
    val numeral: Boolean,
    val cloth: Cloth,
    val cover: Bitmap?,
    val count: Int,
)

/** Where the books of one page stand in a [w]×[h] px bitmap. */
internal class ShelfGeometry(val w: Int, val h: Int, val dp: Float, val layout: ShelfLayout, val withNext: Boolean) {
    val nextW = if (withNext) 34f * dp else 0f
    val areaW = w - nextW
    val colW = areaW / layout.perRow
    /** A single shelf (or a single book) in a tall widget keeps its own height and sits in the middle. */
    val rowH = when {
        layout.single -> min(h.toFloat(), colW * 0.80f / 0.80f + 34f * dp)
        layout.rows == 1 -> min(h.toFloat(), colW * 1.25f + 24f * dp)
        else -> h.toFloat() / layout.rows
    }
    private val top0 = (h - rowH * layout.rows) / 2f

    /** Top of the plank of row [r] (books stand on it). */
    fun plankY(r: Int): Float = top0 + (r + 1) * rowH - (if (layout.single) 15f else 12f) * dp

    /** The box of the book in slot [i] (cover + edges). */
    fun bookBox(i: Int): RectF {
        val r = i / layout.perRow
        val col = i % layout.perRow
        val floor = plankY(r)
        val topRoom = if (layout.single) 12f * dp else 9f * dp
        var bh = floor - (top0 + r * rowH) - topRoom
        var bw = bh * 0.80f
        val maxW = colW * if (layout.single) 0.80f else 0.74f
        if (bw > maxW) {
            bw = maxW
            bh = bw / 0.80f
        }
        val cx = col * colW + colW / 2f - bw * 0.04f
        return RectF(cx - bw / 2f, floor - bh, cx + bw / 2f, floor)
    }
}

internal object ShelfRenderer : WidgetRenderer {
    const val ActionNext = "app.fliphoto.widget.SHELF_NEXT"
    private val base = Slot(R.id.sh_base_day, R.id.sh_base_night)
    private val decks = arrayOf(Deck(R.id.sh_flip, arrayOf(Slot(R.id.sh_0_day, R.id.sh_0_night), Slot(R.id.sh_1_day, R.id.sh_1_night)), leavingMoves = true))
    private val clicks = intArrayOf(
        R.id.sh_click_0, R.id.sh_click_1, R.id.sh_click_2, R.id.sh_click_3,
        R.id.sh_click_4, R.id.sh_click_5, R.id.sh_click_6, R.id.sh_click_7,
    )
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
        val full = shelfLayout(size.width, size.height)
        val settings = if (key.access == MediaAccess.None) WidgetSettings.Empty else WidgetSettings.read(context)
        val facts = if (key.access == MediaAccess.None) null else LibraryFacts.of(WidgetLibrary.dateIndex(context, key), settings, today, zone)
        val entries = facts?.let { f -> orderShelf(f.custom.map { it.record.id to it.ids.size }, f.favorites.size, f.years) }.orEmpty()
        // Two shelves only when the books need them.
        val layout = if (full.rows > 1 && entries.size <= full.perRow) ShelfLayout(1, full.perRow) else full
        val pages = shelfPages(entries.size, layout.slots)
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val oldPage = prefs.getInt("shelf_page_$id", 0).mod(pages)
        val page = if (action == ActionNext) (oldPage + 1).mod(pages) else oldPage
        prefs.edit().putInt("shelf_page_$id", page).apply()
        val turn = action == ActionNext && pages > 1
        val kit = WidgetKit.get(context)

        pushWidget(manager, id) { scale ->
            val plan = pxPlan(context, size, bitmaps = 6f, scale)
            val g = ShelfGeometry(plan.w, plan.h, plan.dp, layout, withNext = pages > 1)
            val books = if (facts == null) emptyList() else resolve(context, key, settings, facts, entries, shelfPage(entries.size, layout.slots, page), g, zone)
            val views = RemoteViews(context.packageName, R.layout.widget_shelf)
            views.setPage(base, Page(drawBase(kit, WidgetInk(false), g, pages), drawBase(kit, WidgetInk(true), g, pages)))
            val pageKey = "$page|${books.joinToString(",") { it.entry.id }}|${plan.w}x${plan.h}"
            val row = Page(drawBooks(context, kit, WidgetInk(false), g, books, key.access), drawBooks(context, kit, WidgetInk(true), g, books, key.access))
            val old = lastPage[id]?.takeIf { sameSize(it.second, row) && it.first.startsWith("$oldPage|") }?.second ?: if (turn && facts != null) {
                val prev = resolve(context, key, settings, facts, entries, shelfPage(entries.size, layout.slots, oldPage), g, zone)
                Page(drawBooks(context, kit, WidgetInk(false), g, prev, key.access), drawBooks(context, kit, WidgetInk(true), g, prev, key.access))
            } else null
            if (turn && old != null) {
                Flips.turn(views, decks, 0, old, row)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, BookshelfWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, row)
            }
            lastPage[id] = pageKey to row

            // Tap areas: one per book in the same columns as the drawing.
            views.setViewVisibility(R.id.sh_row_1, if (layout.rows > 1) View.VISIBLE else View.GONE)
            for ((i, click) in clicks.withIndex()) {
                val inRow = i % 4 < layout.perRow && i / 4 < layout.rows
                views.setViewVisibility(click, if (inRow) View.VISIBLE else View.GONE)
                if (!inRow) continue
                val slot = (i / 4) * layout.perRow + i % 4
                val book = books.getOrNull(slot)
                if (book != null) {
                    views.setOnClickPendingIntent(click, openBookIntent(context, id, 4 + slot, book.entry.id, -1))
                    views.setContentDescription(click, context.getString(R.string.widget_open_book, book.title))
                } else {
                    views.setOnClickPendingIntent(click, openAppIntent(context, id * 16 + 3))
                    views.setContentDescription(click, if (key.access == MediaAccess.None) context.getString(R.string.widget_memories_permission) else null)
                }
            }
            if (pages > 1) {
                views.setViewVisibility(R.id.sh_click_next, View.VISIBLE)
                views.setOnClickPendingIntent(R.id.sh_click_next, selfIntent(context, BookshelfWidget::class.java, ActionNext, id, 2))
                views.setContentDescription(R.id.sh_click_next, context.getString(R.string.widget_next_shelf))
            } else {
                views.setViewVisibility(R.id.sh_click_next, View.GONE)
            }
            views
        }
    }

    /** Titles, cloth and cover photos of the books in [range] of [entries]. */
    internal fun resolve(
        context: Context,
        key: LibraryKey,
        settings: WidgetSettings,
        facts: LibraryFacts,
        entries: List<ShelfEntry>,
        range: IntRange,
        g: ShelfGeometry,
        zone: ZoneId,
    ): List<ShelfBook> {
        val formats = LocalizedFormats(context)
        val box = g.bookBox(0)
        val req = thumbRequest(box.width() * 0.83f, box.height())
        return range.map { k ->
            val e = entries[k]
            val config = settings.cover(e.id)
            val pick = config?.customPhotoId
            val (photo, shelfIndex, title) = when (e.kind) {
                ShelfKind.Year -> Triple(yearCover(context, key, e.year, pick, zone), facts.shelfIndexOfYear(e.year), formats.digits(e.year))
                ShelfKind.Custom -> {
                    val rc = facts.custom.first { it.record.id == e.id }
                    val rows = PhotoRepository.loadByIds(context, rc.ids).associateBy { it.id }
                    val ordered = rc.ids.mapNotNull { rows[it] }
                    Triple(coverOf(ordered, pick), facts.shelfIndexOfCustom(e.id), rc.record.title.ifBlank { context.getString(R.string.default_book_title) })
                }
                ShelfKind.Favorites -> {
                    val rows = PhotoRepository.loadByIds(context, facts.favorites).sortedByDescending { it.dateMillis }
                    Triple(coverOf(rows, pick), facts.shelfIndexOfFavorites, context.getString(R.string.favorites))
                }
            }
            val custom = config?.customTitle?.takeIf { it.isNotBlank() }
            ShelfBook(
                entry = e,
                title = custom ?: title,
                numeral = custom == null && e.kind == ShelfKind.Year,
                cloth = Cloth.of(settings.spine(e.id, shelfIndex)),
                cover = photo?.let { WidgetLibrary.thumbnail(context, it.uri, req) },
                count = e.count,
            )
        }
    }

    /** The planks (and the "more" mark when there are more books than fit). */
    internal fun drawBase(kit: WidgetKit, ink: WidgetInk, g: ShelfGeometry, pages: Int): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        val grain = dp / 2.6f
        for (r in 0 until g.layout.rows) {
            val y = g.plankY(r)
            val plank = RectF(5f * dp, y, g.w - 5f * dp, y + 4.5f * dp)
            c.drawSoftShadow(RectF(plank.left + 4 * dp, plank.bottom - 1 * dp, plank.right - 4 * dp, plank.bottom + 2 * dp), 2 * dp, 4.5f * dp, ink.shadow * 0.9f, dy = 1.5f * dp)
            val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = kit.paperShader(ink.shelf, grain) }
            c.drawRoundRect(plank, 1.5f * dp, 1.5f * dp, fill)
            // The lit top edge of the plank and its darker front.
            c.drawRect(plank.left + 1.5f * dp, plank.top, plank.right - 1.5f * dp, plank.top + max(1f, 0.8f * dp), Paint().apply { color = ink.shelfEdge })
            c.drawRect(plank.left, plank.bottom - 1.6f * dp, plank.right, plank.bottom, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x14000000 })
        }
        if (pages > 1) {
            // The "more books" mark: the fore-edges of books waiting at the end of the shelf.
            val cx = g.areaW + g.nextW / 2f
            val y = g.plankY(g.layout.rows - 1)
            val hgt = min(g.rowH * 0.42f, 46f * dp)
            val p = Paint(Paint.ANTI_ALIAS_FLAG)
            for (k in 0 until 3) {
                val x = cx - 7f * dp + k * 4.2f * dp
                val r = RectF(x, y - hgt + k * 2.5f * dp, x + 3.4f * dp, y)
                p.shader = kit.paperShader(blend(ink.pageEdge, 0xFF000000.toInt(), 0.03f * k), grain)
                c.drawRoundRect(r, 1.2f * dp, 1.2f * dp, p)
                c.drawRoundRect(r, 1.2f * dp, 1.2f * dp, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = max(1f, 0.5f * dp)
                    color = ink.pageEdgeLine
                })
            }
            val chevron = Path().apply {
                val cy = y - hgt - 9f * dp
                moveTo(cx - 2.4f * dp, cy - 4.4f * dp)
                lineTo(cx + 2.4f * dp, cy)
                lineTo(cx - 2.4f * dp, cy + 4.4f * dp)
            }
            c.drawPath(chevron, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 1.8f * dp
                strokeCap = Paint.Cap.ROUND
                strokeJoin = Paint.Join.ROUND
                color = ink.stageInkSoft
            })
        }
        return bmp
    }

    /** The books of one page standing on their planks. */
    internal fun drawBooks(context: Context, kit: WidgetKit, ink: WidgetInk, g: ShelfGeometry, books: List<ShelfBook>, access: MediaAccess): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        val grain = dp / 2.6f
        if (books.isEmpty()) {
            val box = g.bookBox(0).let { if (g.layout.single) it else RectF(it).apply { offset(g.colW * 0.1f, 0f) } }
            val spec = CoverSpec(photo = null, spine = Cloth.quiet(ink.dark), title = "", numeral = false, minText = 8.5f * dp)
            BookArt.drawClosedBook(c, kit, ink, box, spec, 0.3f, grain)
            val line = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            // On a single book: across the cover under its band; on a shelf: beside the book.
            val area = if (g.layout.single) RectF(0f, box.top + box.height() * 0.42f, g.areaW, box.top + box.height() * 0.80f)
            else RectF(box.right + 6 * dp, 0f, g.areaW, g.plankY(0))
            CalendarArt.drawGuidance(c, kit, ink, area, line, dp)
            return bmp
        }
        val res = context.resources
        // One book a little pulled out toward the reader, when a shelf holds three or more.
        val pulled = if (g.layout.perRow >= 3 && books.size >= 3) 1 else -1
        for ((i, b) in books.withIndex()) {
            var box = g.bookBox(i)
            val lift = i == pulled
            if (lift) {
                val s = 1.05f
                box = RectF(box.centerX() - box.width() * s / 2f, box.bottom - box.height() * s + 1.5f * dp, box.centerX() + box.width() * s / 2f, box.bottom + 1.5f * dp)
            }
            val subtitle = if (g.layout.single) res.getQuantityString(R.plurals.book_photo_count, b.count, b.count) else null
            val spec = CoverSpec(
                photo = b.cover,
                spine = b.cloth,
                title = b.title,
                numeral = b.numeral,
                subtitle = subtitle,
                minText = (if (g.layout.single) 9f else 8f) * dp,
                stamp = null,
            )
            BookArt.drawClosedBook(c, kit, ink, box, spec, thicknessOf(b.count), grain, shadow = if (lift) 1.25f else 1f)
            if (b.cover == null && !g.layout.single) {
                // No readable cover: the title again, large, in the middle of the cloth.
                val cover = ClosedBookGeometry(box, thicknessOf(b.count)).cover
                val p = if (b.numeral) kit.numeralPaint(cover.width() * 0.26f, withAlpha(b.cloth.deep, 0.9f)) else kit.sansPaint(cover.width() * 0.16f, 800, withAlpha(b.cloth.deep, 0.9f))
                p.fitText(b.title, cover.width() * 0.8f, 8f * dp)
                val t = p.ellipsize(b.title, cover.width() * 0.8f)
                val fm = p.fontMetrics
                c.drawText(t, cover.centerX() - p.measureText(t) / 2f, cover.top + cover.height() * 0.66f - (fm.ascent + fm.descent) / 2f, p)
            }
        }
        return bmp
    }
}
