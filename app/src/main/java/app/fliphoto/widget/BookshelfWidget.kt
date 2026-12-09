package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.BlendMode
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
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
 * The bookshelf (4×2; 2×2 to 4×3): the user's own books, favourites and year books standing side
 * by side on a wooden shelf as cloth-bound hardcovers: a rounded cloth spine, the groove of the
 * hinge, the photo printed on the cover under a band of the same cloth that carries the title in
 * large white type. A tap on a book opens it; when there are more books than fit, the next one
 * peeks in at the right end with an arrow, and a tap there brings the next books. A small widget
 * shows one book filling it.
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

/** Width of the strip at the right end where the next book peeks in (the layout's tap area has the same width). */
internal const val ShelfNextDp = 28f

/**
 * Where the books of one page stand in a [w]×[h] px bitmap, [dp] px per dp: [counts] books on each
 * shelf, or one book filling the widget ([single]); [withNext] keeps the strip at the right end
 * where the next book peeks in.
 */
internal class ShelfGeometry(val w: Int, val h: Int, val dp: Float, val counts: List<Int>, val single: Boolean, val withNext: Boolean) {
    private val W = w.toFloat()
    private val H = h.toFloat()
    val rows = counts.size.coerceAtLeast(1)
    val nextW = if (withNext) ShelfNextDp * dp else 0f
    val areaL = if (single) 0f else 6f * dp
    /** The books end at the strip of the next one, or a margin short of the right edge. */
    val areaR = W - nextW - (if (single || withNext) 0f else 6f * dp)
    val rowH = H / rows
    val plankH = (rowH * 0.13f).coerceIn(10f * dp, 20f * dp)

    fun plankTop(r: Int): Float = (r + 1) * rowH - plankH

    /** The front edge of the plank's top face (the front face below it). */
    fun plankEdge(r: Int): Float = plankTop(r) + plankH * 0.5f

    /** Books stand on the plank's top face, a little behind its front edge. */
    fun floor(r: Int): Float = plankTop(r) + plankH * 0.26f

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

    /** The spine, with the strip of cloth on the board beyond its groove; narrower on a book filling the widget ([whole]). */
    fun spineW(book: RectF, whole: Boolean = single): Float = book.width() * (if (whole) 0.11f else 0.19f)

    /** The cover part of [book] (right of the spine), for the photo's size. */
    fun cover(book: RectF, whole: Boolean = single): RectF = RectF(book.left + spineW(book, whole), book.top, book.right, book.bottom)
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

    /** One page of the shelf: backdrop, planks, the books with their shadows, the next book peeking in. */
    internal fun draw(context: Context, kit: WidgetKit, plan: PxPlan, layout: ShelfLayout, books: List<ShelfBook>, next: List<Cloth>, access: MediaAccess): Bitmap {
        val quiet = books.isEmpty()
        val shown = if (quiet) quietBooks(layout) else books
        val g = ShelfGeometry(plan.w, plan.h, plan.dp, counts(layout, shown.size), layout.single, next.isNotEmpty())
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val dp = g.dp
        drawBackdrop(c, g, shown)
        if (!g.single) for (r in 0 until g.rows) drawPlank(c, kit, g, r)
        val placed = ArrayList<Pair<RectF, ShelfBook>>()
        var k = 0
        for (r in 0 until g.rows) for (i in 0 until g.counts[r]) {
            val b = shown.getOrNull(k++) ?: continue
            placed += g.book(r, i) to b
        }
        // All the shadows first: each falls on the wall and the plank, and into the gap before the next book.
        if (!g.single) for ((rect, _) in placed) drawBookShadow(c, g, rect)
        if (next.isNotEmpty()) drawNext(c, context, kit, g, next)
        for ((rect, b) in placed) drawBook(c, context, kit, g, rect, b, whole = g.single)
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
     * The room behind the shelf, kept quiet so the books stand out: the first cover far out of
     * focus, its colour drained and dimmed; a dusk in the books' own cloth when no book has a
     * photo. The light comes from above.
     */
    private fun drawBackdrop(c: Canvas, g: ShelfGeometry, books: List<ShelfBook>) {
        val W = g.w.toFloat()
        val H = g.h.toFloat()
        val src = books.firstOrNull { it.cover != null }?.cover
        if (src != null) {
            val back = blurredBackdrop(src, g.w, g.h, 0f)
            val tone = ColorMatrix().apply {
                setSaturation(0.45f)
                postConcat(ColorMatrix().apply { setScale(0.66f, 0.62f, 0.57f, 1f) })
            }
            c.drawBitmap(back, 0f, 0f, Paint(Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG).apply { colorFilter = ColorMatrixColorFilter(tone) })
            back.recycle()
        } else {
            val cloth = books.firstOrNull()?.cloth?.color ?: Cloth.Quiet.color
            c.drawRect(0f, 0f, W, H, Paint().apply {
                shader = LinearGradient(0f, 0f, 0f, H, blend(cloth, 0xFF3A352F.toInt(), 0.80f), blend(cloth, 0xFF1A1815.toInt(), 0.88f), Shader.TileMode.CLAMP)
                isDither = true
            })
        }
        // Brighter where the light falls, toward the top; darker at the sides and down by the shelf.
        c.drawRect(0f, 0f, W, H, Paint().apply {
            shader = RadialGradient(W * 0.42f, -H * 0.25f, max(W, H) * 1.05f,
                intArrayOf(0x33FFF1DC, 0x00000000, 0x52000000), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP)
            isDither = true
        })
        c.drawEdgeShade(0f, W, H, H * 0.45f, 0.25f)
    }

    private fun drawPlank(c: Canvas, kit: WidgetKit, g: ShelfGeometry, r: Int) {
        val dp = g.dp
        val W = g.w.toFloat()
        val top = g.plankTop(r)
        val edge = g.plankEdge(r)
        val bottom = top + g.plankH
        // Shadow the plank casts on the wall below it.
        if (r < g.rows - 1) c.drawEdgeShade(0f, W, bottom, bottom + 10f * dp, 0.45f)
        // Top face, lit, in shade toward the wall; front face, in shade.
        texture(c, kit.plankTop, RectF(0f, top, W, edge), 0xFFC89B62.toInt())
        c.drawRect(0f, top, W, edge, Paint().apply {
            shader = LinearGradient(0f, top, 0f, edge, 0x47000000, 0x00000000, Shader.TileMode.CLAMP)
        })
        texture(c, kit.plankFront ?: kit.plankTop, RectF(0f, edge, W, bottom), 0xFFA9773F.toInt())
        c.drawRect(0f, edge, W, bottom, Paint().apply {
            shader = LinearGradient(0f, edge, 0f, bottom, 0x14000000, 0x52000000, Shader.TileMode.CLAMP)
        })
        // The lit front edge.
        c.drawRect(0f, edge, W, edge + max(1f, 0.8f * dp), Paint().apply { color = 0x66FFF3DC })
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

    /**
     * The shadows of a book standing on a plank (its foot at [book]'s bottom): on the wall behind,
     * thrown to the right by a light from the upper left; on the plank, dark along the foot and
     * fading toward the plank's front edge.
     */
    private fun drawBookShadow(c: Canvas, g: ShelfGeometry, book: RectF) {
        val dp = g.dp
        val floor = book.bottom
        val edge = floor + g.plankH * 0.24f
        c.save()
        c.clipRect(0f, 0f, g.w.toFloat(), floor)
        c.drawSoftShadow(book, 2f * dp, 7f * dp, 0.55f, dx = 4f * dp, dy = -1f * dp)
        c.restore()
        c.save()
        c.clipRect(0f, floor, g.w.toFloat(), edge)
        c.drawSoftShadow(RectF(book.left + 1f * dp, floor - 3f * dp, book.right + 4f * dp, floor + (edge - floor) * 0.6f), 2f * dp, 3f * dp, 0.85f, dx = 1.5f * dp)
        // Where the foot meets the wood.
        c.drawRect(book.left, floor, book.right + 1f * dp, floor + max(1f, 1.2f * dp), Paint().apply { color = 0x52000000 })
        c.restore()
    }

    /**
     * One cloth-bound hardcover in [r]: the rounded spine and its groove, the strip of cloth on the
     * board, the photo printed on the cover under a band of the same cloth with the title on it,
     * the light on its edges. A book filling the widget ([whole]) has a narrower spine, square
     * corners and its photo count at the foot.
     */
    private fun drawBook(c: Canvas, context: Context, kit: WidgetKit, g: ShelfGeometry, r: RectF, b: ShelfBook, whole: Boolean) {
        val dp = g.dp
        val s = g.spineW(r, whole)
        val cover = g.cover(r, whole)
        val grooveX = r.left + s * 0.70f
        val rr = (if (whole) 0f else 2.2f) * dp
        val rl = (if (whole) 0f else 1.4f) * dp
        val outline = Path().apply { addRoundRect(r, floatArrayOf(rl, rl, rr, rr, rr, rr, rl, rl), Path.Direction.CW) }
        // A fine weave: about two dp a thread.
        val grain = dp / 4f
        // The spine colour deepened toward a jewel tone, so it holds next to a bright photo.
        val spineColor = blend(b.cloth.color, b.cloth.deep, 0.75f)
        // The cover's cloth, deep enough under white type.
        val bandColor = forWhiteType(blend(b.cloth.color, b.cloth.deep, 0.55f))
        c.save()
        c.clipPath(outline)

        // Cover: the photo under a band of cloth that carries the title, or the cloth alone.
        val photo = b.cover
        if (photo != null) {
            c.drawPhoto(photo, cover)
            val band = RectF(cover.left, cover.top, cover.right, cover.top + cover.height() * 0.42f)
            c.saveLayer(band, null)
            c.drawRect(band, Paint().apply { color = bandColor })
            c.drawRect(band, Paint().apply { shader = kit.clothShader(bandColor, grain); alpha = 150 })
            c.drawRect(band, Paint().apply {
                shader = LinearGradient(0f, band.top, 0f, band.bottom,
                    intArrayOf(0xFF000000.toInt(), 0xF2000000.toInt(), 0x9E000000.toInt(), 0x38000000, 0x00000000),
                    floatArrayOf(0f, 0.44f, 0.66f, 0.84f, 1f), Shader.TileMode.CLAMP)
                blendMode = BlendMode.DST_IN
            })
            c.restore()
        } else {
            c.drawRect(cover, Paint().apply { shader = kit.clothShader(bandColor, grain) })
        }
        // The cover's edges: in shade along the hinge, a little toward the fore-edge, under the
        // head and at the foot; the fore-edge itself catches the light.
        c.drawRect(cover.left, cover.top, cover.left + 7f * dp, cover.bottom, Paint().apply {
            shader = LinearGradient(cover.left, 0f, cover.left + 7f * dp, 0f, 0x61000000, 0x00000000, Shader.TileMode.CLAMP)
        })
        c.drawRect(cover.right - cover.width() * 0.12f, cover.top, cover.right, cover.bottom, Paint().apply {
            shader = LinearGradient(cover.right - cover.width() * 0.12f, 0f, cover.right, 0f, 0x00000000, 0x3D000000, Shader.TileMode.CLAMP)
        })
        c.drawEdgeShade(cover.left, cover.right, cover.top, cover.top + 4f * dp, 0.22f)
        if (whole && b.count > 0) {
            c.drawEdgeShade(cover.left, cover.right, cover.bottom, cover.bottom - cover.height() * 0.32f, 0.5f)
        } else {
            c.drawEdgeShade(cover.left, cover.right, cover.bottom, cover.bottom - cover.height() * 0.14f, 0.3f)
        }
        c.drawRect(r.right - max(1f, 1f * dp), r.top, r.right, r.bottom, Paint().apply { color = 0x2EFFFFFF })

        // The strip of cloth on the board between the groove and the cover, facing the light.
        val joint = RectF(grooveX, r.top, cover.left, r.bottom)
        c.drawRect(joint, Paint().apply { shader = kit.clothShader(blend(bandColor, spineColor, 0.35f), grain) })
        c.drawRect(joint, Paint().apply {
            shader = LinearGradient(joint.left, 0f, joint.right, 0f, intArrayOf(0x1FFFFFFF, 0x00000000, 0x47000000), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP)
        })

        // The spine, rounded by the light: dark at its back edge, bright a third of the way in, in
        // shade again as it turns into the groove.
        val back = RectF(r.left, r.top, grooveX, r.bottom)
        c.drawRect(back, Paint().apply { shader = kit.clothShader(spineColor, grain) })
        c.drawRect(back, Paint().apply {
            shader = LinearGradient(back.left, 0f, back.right, 0f,
                intArrayOf(0x80000000.toInt(), 0x1F000000, 0x40FFFFFF, 0x0FFFFFFF, 0x1A000000, 0x61000000),
                floatArrayOf(0f, 0.10f, 0.34f, 0.56f, 0.82f, 1f), Shader.TileMode.CLAMP)
        })
        c.drawEdgeShade(back.left, back.right, r.top, r.top + r.height() * 0.05f, 0.28f)
        c.drawEdgeShade(back.left, back.right, r.bottom, r.bottom - r.height() * 0.06f, 0.32f)
        // Two lines pressed into the spine near its ends.
        for (y in floatArrayOf(r.top + r.height() * 0.065f, r.bottom - r.height() * 0.065f)) {
            c.drawRect(back.left, y - 0.6f * dp, back.right, y + 0.6f * dp, Paint().apply { color = 0x5C000000 })
            c.drawRect(back.left, y + 0.6f * dp, back.right, y + 1.4f * dp, Paint().apply { color = 0x1FFFFFFF })
        }
        // The groove of the hinge: a dark crease, its far lip catching the light.
        val gw = max(1.2f * dp, s * 0.05f)
        c.drawRect(grooveX - gw, r.top, grooveX + gw * 1.6f, r.bottom, Paint().apply {
            shader = LinearGradient(grooveX - gw, 0f, grooveX + gw * 1.6f, 0f,
                intArrayOf(0x00000000, 0x9E000000.toInt(), 0x4D000000, 0x00000000, 0x38FFFFFF, 0x00FFFFFF),
                floatArrayOf(0f, 0.36f, 0.55f, 0.70f, 0.84f, 1f), Shader.TileMode.CLAMP)
        })

        // The head of the boards in the light; the foot in shade.
        c.drawRect(r.left, r.top, r.right, r.top + max(1f, 1f * dp), Paint().apply { color = 0x4DFFFFFF })
        c.drawRect(r.left, r.top + max(1f, 1f * dp), r.right, r.top + 2.2f * dp, Paint().apply { color = 0x12FFFFFF })
        if (!whole) c.drawEdgeShade(r.left, r.right, r.bottom, r.bottom - 3f * dp, 0.45f)
        c.restore()

        drawTitle(c, kit, g, cover, b, whole)
        if (whole && b.count > 0) {
            val label = context.resources.getQuantityString(R.plurals.book_photo_count, b.count, b.count)
            val p = kit.sansPaint(min(12f * dp, cover.width() * 0.075f), 700, 0xFFFFFFFF.toInt()).onPhoto(dp)
            val x = cover.left + cover.width() * 0.08f
            p.fitText(label, cover.right - x - 8f * dp, 8f * dp)
            c.drawText(p.ellipsize(label, cover.right - x - 8f * dp), x, cover.bottom - cover.height() * 0.07f, p)
        }
    }

    /** [color] darkened as far as white type on it needs to read. */
    private fun forWhiteType(color: Int): Int {
        val l = (0.2126f * Color.red(color) + 0.7152f * Color.green(color) + 0.0722f * Color.blue(color)) / 255f
        return if (l <= 0.42f) color else blend(color, 0xFF000000.toInt(), 1f - 0.42f / l)
    }

    /** The title on the cloth band at the top of the cover: a year in heavy serif figures, any other title in bold sans. */
    private fun drawTitle(c: Canvas, kit: WidgetKit, g: ShelfGeometry, cover: RectF, b: ShelfBook, whole: Boolean) {
        if (b.title.isEmpty()) return
        val dp = g.dp
        val maxW = cover.width() * 0.84f
        val p = if (b.numeral) {
            kit.numeralPaint(100f, 0xFFFFFFFF.toInt()).also {
                it.textSize = numeralSize(it, b.title, cover.height() * (if (whole) 0.13f else 0.12f), maxW)
            }
        } else {
            kit.sansPaint(min(cover.width() * 0.16f, cover.height() * 0.11f), 800, 0xFFFFFFFF.toInt()).also {
                it.fitText(b.title, maxW, 8f * dp)
            }
        }
        // Pressed into the cloth: a fine shadow below the figures.
        p.setShadowLayer(2.2f * dp, 0f, 0.9f * dp, 0x73000000)
        // A year is sized to fit; only a long title of the user's may need cutting short.
        val text = if (b.numeral) b.title else p.ellipsize(b.title, maxW + 1f)
        p.getTextBounds(text, 0, text.length, Bounds)
        val top = cover.top + cover.height() * (if (whole) 0.075f else 0.065f)
        c.drawText(text, cover.centerX() - p.measureText(text) / 2f, top - Bounds.top, p)
    }

    /**
     * The next book peeking in at the right end of each shelf, cut off by the edge and out of the
     * light, and a small round arrow on it: tap there for the next books.
     */
    private fun drawNext(c: Canvas, context: Context, kit: WidgetKit, g: ShelfGeometry, next: List<Cloth>) {
        val dp = g.dp
        val W = g.w.toFloat()
        var arrowY = g.h / 2f
        for (r in 0 until (if (g.single) 1 else g.rows)) {
            val rect = if (g.single) {
                val bh = g.h * 0.90f
                RectF(g.areaR + 2f * dp, g.h - bh, g.areaR + 2f * dp + bh * 0.68f, g.h.toFloat())
            } else {
                val ref = g.book(r, 0)
                val bh = ref.height() * 0.96f
                RectF(g.areaR + 1f * dp, ref.bottom - bh, g.areaR + 1f * dp + ref.width(), ref.bottom)
            }
            if (!g.single) drawBookShadow(c, g, rect)
            val cloth = next[r % next.size]
            drawBook(c, context, kit, g, rect, ShelfBook(ShelfEntry("next:$r", ShelfKind.Custom, 0), "", false, cloth, null, 0), whole = false)
            c.drawRect(rect.left, rect.top, W, rect.bottom, Paint().apply {
                shader = LinearGradient(rect.left, 0f, W, 0f, 0x1F000000, 0x8C000000.toInt(), Shader.TileMode.CLAMP)
            })
            if (r == 0) arrowY = rect.top + rect.height() * 0.5f
        }
        val d = min(22f * dp, g.nextW * 0.80f)
        val cx = W - g.nextW / 2f
        val cy = arrowY
        c.drawSoftShadow(RectF(cx - d / 2f, cy - d / 2f, cx + d / 2f, cy + d / 2f), d / 2f, 3f * dp, 0.5f, dy = 1f * dp)
        c.drawCircle(cx, cy, d / 2f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xF2FAF7F1.toInt() })
        val chevron = Path().apply {
            moveTo(cx - d * 0.09f, cy - d * 0.21f)
            lineTo(cx + d * 0.13f, cy)
            lineTo(cx - d * 0.09f, cy + d * 0.21f)
        }
        c.drawPath(chevron, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = max(1.5f * dp, d * 0.11f)
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            color = 0xFF2A2622.toInt()
        })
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
