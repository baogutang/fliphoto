package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import android.widget.RemoteViews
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
 * The bookshelf (4×2; 2×2 to 4×3): the user's own books, favourites and year books side by side
 * on a shelf, their covers the books' photos with the title in large white type, cloth spines on
 * the left. A tap on a book opens it; the spines standing at the right end bring the next books
 * when there are more than fit. A small widget shows one book filling it.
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

/** Width of the strip of waiting spines at the right end (the layout's tap area has the same width). */
internal const val ShelfNextDp = 24f

/**
 * Where the books of one page stand in a [w]×[h] px bitmap, [dp] px per dp: [counts] books on each
 * shelf, or one book filling the widget ([single]); [withNext] keeps the strip at the right end
 * for the spines of the books that come next.
 */
internal class ShelfGeometry(val w: Int, val h: Int, val dp: Float, val counts: List<Int>, val single: Boolean, val withNext: Boolean) {
    private val W = w.toFloat()
    private val H = h.toFloat()
    val rows = counts.size.coerceAtLeast(1)
    val nextW = if (withNext) ShelfNextDp * dp else 0f
    val areaL = if (single) 0f else 6f * dp
    val areaR = W - (if (single) 0f else 6f * dp) - nextW
    val rowH = H / rows
    val plankH = (rowH * 0.13f).coerceIn(10f * dp, 20f * dp)

    fun plankTop(r: Int): Float = (r + 1) * rowH - plankH

    /** Books stand on the plank's top face, a little behind its front edge. */
    fun floor(r: Int): Float = plankTop(r) + plankH * 0.40f

    /** Book [i] of shelf [r] (spine + cover). */
    fun book(r: Int, i: Int): RectF {
        if (single) return RectF(0f, 0f, areaR, H)
        // Every shelf keeps the first shelf's columns: a shorter last shelf is filled from the left.
        val n = counts.getOrElse(0) { 1 }.coerceAtLeast(1)
        val colW = (areaR - areaL) / n
        val floor = floor(r)
        val top = r * rowH + max(6f * dp, rowH * 0.075f)
        var bh = floor - top
        val bw = min(colW - 2f * dp, bh * 0.80f)
        if (bw / bh < 0.56f) bh = bw / 0.56f
        val cx = areaL + colW * (i + 0.5f)
        return RectF(cx - bw / 2f, floor - bh, cx + bw / 2f, floor)
    }

    fun spineW(book: RectF): Float = book.width() * (if (single) 0.10f else 0.14f)

    /** The cover part of [book] (right of the spine), for the photo's size. */
    fun cover(book: RectF): RectF = RectF(book.left + spineW(book), book.top, book.right, book.bottom)
}

internal object ShelfRenderer : WidgetRenderer {
    const val ActionNext = "app.fliphoto.widget.SHELF_NEXT"
    private val decks = arrayOf(Deck(R.id.sh_flip, arrayOf(Slot(R.id.sh_0), Slot(R.id.sh_1)), leavingMoves = true))
    private val clicks = intArrayOf(
        R.id.sh_click_0, R.id.sh_click_1, R.id.sh_click_2, R.id.sh_click_3,
        R.id.sh_click_4, R.id.sh_click_5, R.id.sh_click_6, R.id.sh_click_7,
    )
    private val lastPage = HashMap<Int, Pair<String, Page>>()
    private val Bounds = Rect()

    override fun forget(context: Context, id: Int) {
        lastPage.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("shelf_page_$id").apply()
    }

    internal fun counts(layout: ShelfLayout, n: Int): List<Int> = shelfRowCounts(layout, n)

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
            val plan = pxPlan(context, size, bitmaps = if (turn) 2f else 1f, scale)
            val range = shelfPage(entries.size, layout.slots, page)
            val books = if (facts == null) emptyList() else resolve(context, key, settings, facts, entries, range, plan, layout, pages > 1, zone)
            val next = if (facts == null || pages < 2) emptyList() else upcoming(settings, facts, entries, range)
            val views = RemoteViews(context.packageName, R.layout.widget_shelf)
            val pageKey = "$page|${books.joinToString(",") { it.entry.id }}|${plan.w}x${plan.h}|${key.access}"
            val picture = Page(draw(context, kit, plan, layout, books, next, key.access))
            val old = lastPage[id]?.takeIf { it.first.startsWith("$oldPage|") }?.second?.let { fitPage(it, plan.w, plan.h) } ?: if (turn && facts != null) {
                val prevRange = shelfPage(entries.size, layout.slots, oldPage)
                val prev = resolve(context, key, settings, facts, entries, prevRange, plan, layout, true, zone)
                Page(draw(context, kit, plan, layout, prev, upcoming(settings, facts, entries, prevRange), key.access))
            } else null
            if (turn && old != null) {
                Flips.turn(views, decks, 0, old, picture)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, BookshelfWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, picture)
            }
            lastPage[id] = pageKey to picture

            // Tap areas: one per book, in as many equal columns as the shelf holds books.
            val rowCounts = counts(layout, books.size)
            views.setViewVisibility(R.id.sh_row_1, if (rowCounts.size > 1) View.VISIBLE else View.GONE)
            for ((i, click) in clicks.withIndex()) {
                val r = i / 4
                val col = i % 4
                val inRow = r < rowCounts.size && col < rowCounts[r]
                // Columns as drawn: as many as the first shelf has books; a gap on a later shelf keeps its place.
                views.setViewVisibility(click, when {
                    inRow -> View.VISIBLE
                    col < rowCounts[0] -> View.INVISIBLE
                    else -> View.GONE
                })
                if (!inRow) continue
                val slot = (0 until r).sumOf { rowCounts[it] } + col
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

    /** Cloth of the books on the next page (the spines waiting at the end of the shelf). */
    private fun upcoming(settings: WidgetSettings, facts: LibraryFacts, entries: List<ShelfEntry>, range: IntRange): List<Cloth> {
        if (entries.isEmpty()) return emptyList()
        return (1..3).map { k -> entries[(range.last + k).mod(entries.size)] }.map { e -> Cloth.of(settings.spine(e.id, shelfIndex(facts, e))) }
    }

    private fun shelfIndex(facts: LibraryFacts, e: ShelfEntry): Int = when (e.kind) {
        ShelfKind.Year -> facts.shelfIndexOfYear(e.year)
        ShelfKind.Custom -> facts.shelfIndexOfCustom(e.id)
        ShelfKind.Favorites -> facts.shelfIndexOfFavorites
    }

    /** Titles, cloth and cover photos (decoded at the cover's size) of the books in [range] of [entries]. */
    internal fun resolve(
        context: Context,
        key: LibraryKey,
        settings: WidgetSettings,
        facts: LibraryFacts,
        entries: List<ShelfEntry>,
        range: IntRange,
        plan: PxPlan,
        layout: ShelfLayout,
        withNext: Boolean,
        zone: ZoneId,
    ): List<ShelfBook> {
        val formats = LocalizedFormats(context)
        val boxes = coverBoxes(plan, layout, range.count(), withNext)
        return range.mapIndexed { k, index ->
            val e = entries[index]
            val config = settings.cover(e.id)
            val pick = config?.customPhotoId
            val (photo, title) = when (e.kind) {
                ShelfKind.Year -> yearCover(context, key, e.year, pick, zone) to formats.digits(e.year)
                ShelfKind.Custom -> {
                    val rc = facts.custom.first { it.record.id == e.id }
                    val rows = PhotoRepository.loadByIds(context, rc.ids).associateBy { it.id }
                    coverOf(rc.ids.mapNotNull { rows[it] }, pick) to rc.record.title.ifBlank { context.getString(R.string.default_book_title) }
                }
                ShelfKind.Favorites -> {
                    val rows = PhotoRepository.loadByIds(context, facts.favorites).sortedByDescending { it.dateMillis }
                    coverOf(rows, pick) to context.getString(R.string.favorites)
                }
            }
            val (cw, ch) = boxes[k]
            val custom = config?.customTitle?.takeIf { it.isNotBlank() }
            ShelfBook(
                entry = e,
                title = custom ?: title,
                numeral = custom == null && e.kind == ShelfKind.Year,
                cloth = Cloth.of(settings.spine(e.id, shelfIndex(facts, e))),
                cover = photo?.let { WidgetLibrary.photo(context, it, cw, ch) },
                count = e.count,
            )
        }
    }

    /** Pixel size of each cover (right of its spine) on a page of [n] books, in shelf order. */
    internal fun coverBoxes(plan: PxPlan, layout: ShelfLayout, n: Int, withNext: Boolean): List<Pair<Int, Int>> {
        val rowCounts = counts(layout, n)
        val g = ShelfGeometry(plan.w, plan.h, plan.dp, rowCounts, layout.single, withNext)
        return rowCounts.indices.flatMap { r ->
            (0 until rowCounts[r]).map { i ->
                val c = g.cover(g.book(r, i))
                ceil(c.width()).toInt().coerceAtLeast(1) to ceil(c.height()).toInt().coerceAtLeast(1)
            }
        }
    }

    // ------------------------------------------------------------------------------ drawing

    /** One page of the shelf: backdrop, planks, books, the next books' spines. */
    internal fun draw(context: Context, kit: WidgetKit, plan: PxPlan, layout: ShelfLayout, books: List<ShelfBook>, next: List<Cloth>, access: MediaAccess): Bitmap {
        val quiet = books.isEmpty()
        val shown = if (quiet) quietBooks(layout) else books
        val g = ShelfGeometry(plan.w, plan.h, plan.dp, counts(layout, shown.size), layout.single, next.isNotEmpty())
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        drawBackdrop(c, g, shown)
        if (!g.single) for (r in 0 until g.rows) drawPlank(c, kit, g, r)
        var k = 0
        for (r in 0 until g.rows) for (i in 0 until g.counts[r]) {
            val b = shown.getOrNull(k++) ?: continue
            drawBook(c, context, kit, g, g.book(r, i), b)
        }
        if (next.isNotEmpty()) drawNext(kit, c, g, next)
        if (quiet) {
            val line = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            drawPill(c, kit, RectF(0f, 0f, g.w.toFloat(), if (g.single) g.h.toFloat() else g.plankTop(0)), line, dp)
        }
        return roundCorners(bmp, bakedCorner(dp))
    }

    /** Plain cloth books for a shelf with nothing to show. */
    private fun quietBooks(layout: ShelfLayout): List<ShelfBook> {
        val cloths = listOf(Cloth.Quiet, Cloth(0xFF5A5246.toInt(), 0xFF3F392F.toInt()), Cloth(0xFF4A5A4C.toInt(), 0xFF333F35.toInt()), Cloth(0xFF6A4A44.toInt(), 0xFF4A3330.toInt()))
        val n = if (layout.single) 1 else min(layout.perRow, 3)
        return (0 until n).map { ShelfBook(ShelfEntry("quiet:$it", ShelfKind.Custom, 0), "", false, cloths[it % cloths.size], null, 0) }
    }

    /**
     * The room behind the shelf: the covers themselves, each stretched up behind its book and
     * blurred far out of focus (so the backdrop takes the books' colours), a little darkened; a warm
     * dusk when no book has a photo.
     */
    private fun drawBackdrop(c: Canvas, g: ShelfGeometry, books: List<ShelfBook>) {
        val W = g.w.toFloat()
        val H = g.h.toFloat()
        val covers = ArrayList<Pair<RectF, Bitmap>>()
        var k = 0
        for (r in 0 until g.rows) for (i in 0 until g.counts[r]) {
            val b = books.getOrNull(k++) ?: continue
            if (b.cover != null) covers += g.book(r, i) to b.cover
        }
        if (covers.isNotEmpty()) {
            val sw = max(8, g.w / 8)
            val sh = max(6, g.h / 8)
            val mosaic = widgetBitmap(sw, sh)
            val m = Canvas(mosaic)
            val s = sw / W
            // Each cover fills a band from halfway to its neighbour on the left to halfway to the right.
            val sorted = covers.sortedBy { it.first.centerX() }
            for ((j, pair) in sorted.withIndex()) {
                val left = if (j == 0) 0f else (sorted[j - 1].first.right + pair.first.left) / 2f
                val right = if (j == sorted.size - 1) W else (pair.first.right + sorted[j + 1].first.left) / 2f
                m.drawPhoto(pair.second, RectF(left * s, 0f, right * s, sh.toFloat()))
            }
            val back = blurredBackdrop(mosaic, g.w, g.h, 0.12f)
            mosaic.recycle()
            c.drawBitmap(back, 0f, 0f, null)
            back.recycle()
        } else {
            c.drawRect(0f, 0f, W, H, Paint().apply {
                shader = LinearGradient(0f, 0f, 0f, H, 0xFF4A4339.toInt(), 0xFF26221D.toInt(), Shader.TileMode.CLAMP)
            })
        }
        // A little darker toward the bottom, where the shelf is.
        c.drawEdgeShade(0f, W, H, H * 0.45f, 0.25f)
    }

    private fun drawPlank(c: Canvas, kit: WidgetKit, g: ShelfGeometry, r: Int) {
        val dp = g.dp
        val W = g.w.toFloat()
        val top = g.plankTop(r)
        val faceTop = top + g.plankH * 0.40f
        val bottom = top + g.plankH
        // Shadow the plank casts on the wall below it.
        if (r < g.rows - 1) c.drawEdgeShade(0f, W, bottom, bottom + 10f * dp, 0.45f)
        // Top face, lit; front face, in shade.
        texture(c, kit.plankTop, RectF(0f, top, W, faceTop), 0xFFC89B62.toInt())
        c.drawRect(0f, top, W, faceTop, Paint().apply {
            shader = LinearGradient(0f, top, 0f, faceTop, 0x30000000, 0x00000000, Shader.TileMode.CLAMP)
        })
        texture(c, kit.plankFront ?: kit.plankTop, RectF(0f, faceTop, W, bottom), 0xFFA9773F.toInt())
        c.drawRect(0f, faceTop, W, bottom, Paint().apply {
            shader = LinearGradient(0f, faceTop, 0f, bottom, 0x14000000, 0x52000000, Shader.TileMode.CLAMP)
        })
        // The lit front edge.
        c.drawRect(0f, faceTop, W, faceTop + max(1f, 0.8f * dp), Paint().apply { color = 0x66FFF3DC })
    }

    /** [tex] tiled across [r], its height fitted to the strip (a flat [fallback] without it). */
    private fun texture(c: Canvas, tex: Bitmap?, r: RectF, fallback: Int) {
        if (tex == null) {
            c.drawRect(r, Paint().apply { color = fallback })
            return
        }
        val s = r.height() / tex.height * 1.6f
        val shader = BitmapShader(tex, Shader.TileMode.REPEAT, Shader.TileMode.MIRROR).apply {
            setLocalMatrix(Matrix().apply { setScale(s, s); postTranslate(0f, r.top) })
        }
        c.drawRect(r, Paint(Paint.FILTER_BITMAP_FLAG).apply { this.shader = shader })
    }

    /** One book: its shadow, the cloth spine on the left, the photo cover with the title. */
    private fun drawBook(c: Canvas, context: Context, kit: WidgetKit, g: ShelfGeometry, r: RectF, b: ShelfBook) {
        val dp = g.dp
        val spineW = g.spineW(r)
        val cover = g.cover(r)
        val radius = (if (g.single) 0f else 2.5f) * dp
        val outline = Path().apply { addRoundRect(r, floatArrayOf(1f * dp, 1f * dp, radius, radius, radius, radius, 1f * dp, 1f * dp), Path.Direction.CW) }
        if (!g.single) c.drawSoftShadow(outline, 5f * dp, 0.55f, dx = 2.5f * dp, dy = 0.5f * dp)
        c.save()
        c.clipPath(outline)
        // Cover: the photo, or the cloth with the title alone.
        val photo = b.cover
        if (photo != null) {
            c.drawPhoto(photo, cover)
        } else {
            c.drawRect(cover, Paint().apply { shader = kit.clothShader(blend(b.cloth.color, 0xFFFFFFFF.toInt(), 0.08f), dp / 2.2f) })
        }
        // Shade under the title and, on a single book, under the count.
        if (b.title.isNotEmpty() && photo != null) c.drawEdgeShade(cover.left, cover.right, cover.top, cover.top + cover.height() * 0.42f, 0.55f)
        if (g.single && b.count > 0) c.drawEdgeShade(cover.left, cover.right, cover.bottom, cover.bottom - cover.height() * 0.32f, 0.5f)
        // Spine: cloth, rounded by light (bright a third of the way in, dark at both edges).
        val spine = RectF(r.left, r.top, r.left + spineW, r.bottom)
        // The spine colour, deepened toward a jewel tone so it holds next to a bright photo.
        c.drawRect(spine, Paint().apply { shader = kit.clothShader(blend(b.cloth.color, b.cloth.deep, 0.55f), dp / 2.2f) })
        c.drawRect(spine, Paint().apply {
            shader = LinearGradient(spine.left, 0f, spine.right, 0f,
                intArrayOf(0x55000000, 0x00000000, 0x26FFFFFF, 0x00000000, 0x4D000000),
                floatArrayOf(0f, 0.18f, 0.38f, 0.66f, 1f), Shader.TileMode.CLAMP)
        })
        // Two fine bands across the spine near its ends.
        val band = Paint().apply { color = withAlpha(blend(b.cloth.deep, 0xFF000000.toInt(), 0.2f), 0.75f) }
        for (y in floatArrayOf(r.top + r.height() * 0.075f, r.bottom - r.height() * 0.075f)) {
            c.drawRect(spine.left, y - 0.9f * dp, spine.right, y + 0.9f * dp, band)
        }
        // The hinge where the cover meets the spine, and the lit fore-edge.
        c.drawRect(cover.left, r.top, cover.left + max(1f, 1.1f * dp), r.bottom, Paint().apply { color = 0x66000000 })
        c.drawRect(cover.left + max(1f, 1.1f * dp), r.top, cover.left + 2.2f * dp, r.bottom, Paint().apply { color = 0x26FFFFFF })
        c.drawRect(r.right - max(1f, 0.9f * dp), r.top, r.right, r.bottom, Paint().apply { color = 0x40FFFFFF })
        c.drawRect(r.left, r.top, r.right, r.top + max(1f, 0.8f * dp), Paint().apply { color = 0x30FFFFFF })
        c.restore()
        drawTitle(c, kit, g, cover, b, photo != null)
        if (g.single && b.count > 0) {
            val label = context.resources.getQuantityString(R.plurals.book_photo_count, b.count, b.count)
            val p = kit.sansPaint(min(12f * dp, cover.width() * 0.075f), 700, 0xFFFFFFFF.toInt()).onPhoto(dp)
            val x = cover.left + cover.width() * 0.08f
            p.fitText(label, cover.right - x - 8f * dp, 8f * dp)
            c.drawText(p.ellipsize(label, cover.right - x - 8f * dp), x, cover.bottom - cover.height() * 0.07f, p)
        }
    }

    /** The title across the top of the cover: a year in heavy serif figures, any other title in bold sans. */
    private fun drawTitle(c: Canvas, kit: WidgetKit, g: ShelfGeometry, cover: RectF, b: ShelfBook, onPhoto: Boolean) {
        if (b.title.isEmpty()) return
        val dp = g.dp
        val maxW = cover.width() * 0.82f
        val p = if (b.numeral) {
            kit.numeralPaint(100f, 0xFFFFFFFF.toInt()).also {
                it.textSize = numeralSize(it, b.title, cover.height() * (if (g.single) 0.13f else 0.12f), maxW)
            }
        } else {
            kit.sansPaint(min(cover.width() * 0.16f, cover.height() * 0.11f), 800, 0xFFFFFFFF.toInt()).also {
                it.fitText(b.title, maxW, 8f * dp)
            }
        }
        if (onPhoto) p.onPhoto(dp) else p.setShadowLayer(2f * dp, 0f, 0.6f * dp, 0x40000000)
        // A year is sized to fit; only a long title of the user's may need cutting short.
        val text = if (b.numeral) b.title else p.ellipsize(b.title, maxW + 1f)
        p.getTextBounds(text, 0, text.length, Bounds)
        val top = cover.top + cover.height() * (if (g.single) 0.075f else 0.065f)
        c.drawText(text, cover.centerX() - p.measureText(text) / 2f, top - Bounds.top, p)
    }

    /** Spines of the next books, standing at the right end: tap them for the next shelf. */
    private fun drawNext(kit: WidgetKit, c: Canvas, g: ShelfGeometry, next: List<Cloth>) {
        val dp = g.dp
        val n = if (g.single) 2 else 3
        val each = (g.nextW - 3f * dp) / n
        for (k in 0 until min(n, next.size)) {
            val x = g.areaR + 2f * dp + k * each
            val r = if (g.single) {
                val inset = g.h * (0.035f + 0.02f * k)
                RectF(x, inset, x + each - 0.8f * dp, g.h - inset)
            } else {
                val floor = g.floor(g.rows - 1)
                val book = g.book(g.rows - 1, 0)
                val hgt = book.height() * (0.90f - 0.05f * (k % 2))
                RectF(x, floor - hgt, x + each - 0.8f * dp, floor)
            }
            c.drawSoftShadow(r, 1f * dp, 3f * dp, 0.5f, dx = -1f * dp)
            c.drawRect(r, Paint().apply { shader = kit.clothShader(blend(next[k].color, next[k].deep, 0.55f), dp / 2.2f) })
            c.drawRect(r, Paint().apply {
                shader = LinearGradient(r.left, 0f, r.right, 0f, intArrayOf(0x40000000, 0x22FFFFFF, 0x55000000), floatArrayOf(0f, 0.4f, 1f), Shader.TileMode.CLAMP)
            })
            val band = Paint().apply { color = withAlpha(blend(next[k].deep, 0xFF000000.toInt(), 0.2f), 0.8f) }
            c.drawRect(r.left, r.top + r.height() * 0.1f, r.right, r.top + r.height() * 0.1f + 1.6f * dp, band)
            c.drawRect(r.left, r.bottom - r.height() * 0.1f - 1.6f * dp, r.right, r.bottom - r.height() * 0.1f, band)
        }
    }

    /** A guidance label in the middle of [area]. */
    private fun drawPill(c: Canvas, kit: WidgetKit, area: RectF, text: String, dp: Float) {
        val p = kit.sansPaint(11.5f * dp, 700, 0xFF1F2428.toInt())
        p.fitText(text, area.width() - 36f * dp, 8f * dp)
        val label = p.ellipsize(text, area.width() - 36f * dp)
        val fm = p.fontMetrics
        val ph = (fm.descent - fm.ascent) + 13f * dp
        val pw = p.measureText(label) + 26f * dp
        val pill = RectF(area.centerX() - pw / 2f, area.centerY() - ph / 2f, area.centerX() + pw / 2f, area.centerY() + ph / 2f)
        c.drawSoftShadow(pill, ph / 2f, 5f * dp, 0.4f, dy = 1.5f * dp)
        c.drawRoundRect(pill, ph / 2f, ph / 2f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xF2F8F6F1.toInt() })
        c.drawText(label, pill.left + 13f * dp, pill.centerY() - (fm.ascent + fm.descent) / 2f, p)
    }

    /** Sample books for the picker previews and the lab (years only, so the picture needs no translation). */
    internal fun sampleBooks(context: Context, year: Int, cover: (Int) -> Bitmap?): List<ShelfBook> {
        val formats = LocalizedFormats(context)
        val spines = listOf(BookSpineColor.VERMILION, BookSpineColor.MEADOW, BookSpineColor.COBALT, BookSpineColor.IRIS, BookSpineColor.SAFFRON, BookSpineColor.ROSE)
        val counts = listOf(412, 1280, 960, 640, 300, 210)
        return (0 until 6).map { k ->
            val y = year - k
            ShelfBook(ShelfEntry("year:$y", ShelfKind.Year, counts[k], y), formats.digits(y), true, Cloth.of(spines[k]), cover(k), counts[k])
        }
    }
}
