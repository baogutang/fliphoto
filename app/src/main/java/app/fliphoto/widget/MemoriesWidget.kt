package app.fliphoto.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.RectF
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.MainActivity
import app.fliphoto.R
import app.fliphoto.data.BookSpineColor
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.min

private const val OpenAction = "app.fliphoto.widget.OPEN_MEMORIES"
private const val DayExtra = "memory_day"
private const val MonthExtra = "memory_month"
private const val PhotoExtra = "memory_photo"

/**
 * What a tap on a widget asked the app to open: a memory (the On This Day book of [date], at the
 * month holding [photoId]) or, with [bookId], that book at [bookPage] (-1: where the app would
 * open it itself).
 */
class MemoryLaunch(
    val date: LocalDate,
    val monthFallback: Boolean,
    val photoId: Long,
    val bookId: String? = null,
    val bookPage: Int = 0,
) {
    internal companion object {
        fun from(intent: Intent): MemoryLaunch? {
            if (intent.action == ActionOpenBook) {
                val id = intent.getStringExtra(ExtraBookId)?.takeIf { it.isNotBlank() && it.length <= 200 } ?: return null
                return MemoryLaunch(LocalDate.now(), false, -1L, id, intent.getIntExtra(ExtraBookPage, 0))
            }
            if (intent.action != OpenAction || !intent.hasExtra(DayExtra)) return null
            val date = runCatching { LocalDate.ofEpochDay(intent.getLongExtra(DayExtra, 0L)) }.getOrNull()
                ?: return null
            if (date.year !in 1900..9999) return null
            return MemoryLaunch(date, intent.getBooleanExtra(MonthExtra, false), intent.getLongExtra(PhotoExtra, -1L))
        }
    }
}

/** Opens the On This Day book of [day] (or this month's, with [monthFallback]) at [photoId]. */
internal fun openMemoryIntent(context: Context, widgetId: Int, slot: Int, day: LocalDate, monthFallback: Boolean, photoId: Long): PendingIntent {
    val intent = Intent(context, MainActivity::class.java)
        .setAction(OpenAction)
        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        .setData(Uri.parse("fliphoto-widget://memory/$widgetId/$slot/$photoId"))
        .putExtra(DayExtra, day.toEpochDay())
        .putExtra(MonthExtra, monthFallback)
        .putExtra(PhotoExtra, photoId)
    return PendingIntent.getActivity(context, widgetId * 16 + slot, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}

/** "On This Day" as a small hardcover (2×2 to 3×3): a memory on its cover, a folded corner to turn to the next. */
class MemoriesWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(SmallBookRenderer.ActionNext)

    companion object {
        /** From the app: redraw every widget (kept for the app's existing calls). */
        internal fun refreshInstalled(context: Context) = WidgetHub.refreshAll(context)
    }
}

/** Where the small book sits in a widget of [w]×[h] px. */
internal class SmallBookGeometry(val w: Int, val h: Int, val dp: Float) {
    val box: RectF
    init {
        var bh = h * 0.80f
        var bw = bh * 0.80f
        if (bw > w * 0.78f) {
            bw = w * 0.78f
            bh = bw / 0.80f
        }
        val left = (w - bw) / 2f - bw * 0.03f
        val top = (h - bh) / 2f - h * 0.025f
        box = RectF(left, top, left + bw, top + bh)
    }
    val book = ClosedBookGeometry(box, 0.55f)
    val cover: RectF get() = book.cover
    val coverFraction get() = RectF(cover.left / w, cover.top / h, cover.right / w, cover.bottom / h)
}

internal object SmallBookRenderer : WidgetRenderer {
    const val ActionNext = "app.fliphoto.widget.MEMORY_NEXT"
    private val base = Slot(R.id.mem_base_day, R.id.mem_base_night)
    private val decks = arrayOf(Deck(R.id.mem_flip, arrayOf(Slot(R.id.mem_0_day, R.id.mem_0_night), Slot(R.id.mem_1_day, R.id.mem_1_night)), leavingMoves = true))
    private val box = Box(R.id.mem_bx, R.id.mem_by, R.id.mem_bw, R.id.mem_bh)
    private val lastCover = HashMap<Int, Pair<String, Page>>()

    override fun forget(context: Context, id: Int) {
        lastCover.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("mem_day_$id").remove("mem_photo_$id").apply()
    }

    override fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?) {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        val key = WidgetLibrary.key(context)
        val size = WidgetSizes.of(manager.getAppWidgetOptions(id), WidgetDp(170f, 170f))
        val list = MemoryCandidates.of(context, key, today, zone)
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val day = today.toEpochDay()
        val lastIndex = list.ids.indexOf(prefs.getLong("mem_photo_$id", -1L))
        val sameDay = prefs.getLong("mem_day_$id", Long.MIN_VALUE) == day
        val advance = action == ActionNext
        val start = chooseMemoryIndex(list.ids.size, day, id, lastIndex, sameDay, advance)
        val turn = advance && list.ids.size > 1
        pushWidget(manager, id) { scale ->
            val plan = pxPlan(context, size, bitmaps = 2f + 4f * 0.45f, scale)
            val g = SmallBookGeometry(plan.w, plan.h, plan.dp)
            val thumbSize = thumbRequest(g.cover.width(), g.cover.height())
            val memory = loadMemories(context, list, start, 1, thumbSize, today, zone).firstOrNull()
            val views = RemoteViews(context.packageName, R.layout.widget_memories)
            val kit = WidgetKit.get(context)
            val formats = LocalizedFormats(context)
            views.setPage(base, Page(drawBase(kit, WidgetInk(false), g), drawBase(kit, WidgetInk(true), g)))
            val coverKey = "${memory?.photo?.id}|${key.access}|${plan.w}x${plan.h}|${context.resources.configuration.locales}"
            val cover = Page(
                drawCover(context, kit, WidgetInk(false), g, memory, key.access, list.ids.size > 1),
                drawCover(context, kit, WidgetInk(true), g, memory, key.access, list.ids.size > 1),
            )
            views.placeBox(box, g.coverFraction)
            // The cover being turned away: the one sent last, or drawn again after a restart.
            val old = lastCover[id]?.takeIf { sameSize(it.second, cover) }?.second ?: if (turn && lastIndex >= 0) {
                loadMemories(context, list, lastIndex, 1, thumbSize, today, zone).firstOrNull()?.let { m ->
                    Page(
                        drawCover(context, kit, WidgetInk(false), g, m, key.access, true),
                        drawCover(context, kit, WidgetInk(true), g, m, key.access, true),
                    )
                }
            } else null
            if (turn && old != null && lastCover[id]?.first != coverKey) {
                Flips.turn(views, decks, 0, old, cover)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, MemoriesWidget::class.java, intArrayOf(id)) }
            } else {
                Flips.still(views, decks, cover)
            }
            lastCover[id] = coverKey to cover
            val open = when {
                key.access == MediaAccess.None -> openAppIntent(context, id * 16 + 1)
                memory != null -> memoryIntent(context, id, 1, memory, today, zone)
                else -> openAppIntent(context, id * 16 + 1)
            }
            views.setOnClickPendingIntent(R.id.mem_click_open, open)
            views.setContentDescription(R.id.mem_click_open, memory?.let { memoryLine(context, it, short = false) + ", " + formats.date(it.photo.dateMillis) }
                ?: context.getString(if (key.access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library))
            if (memory != null && list.ids.size > 1) {
                views.setViewVisibility(R.id.mem_click_next, View.VISIBLE)
                views.setOnClickPendingIntent(R.id.mem_click_next, selfIntent(context, MemoriesWidget::class.java, ActionNext, id, 2))
                views.setContentDescription(R.id.mem_click_next, context.getString(R.string.widget_memories_refresh))
            } else {
                views.setViewVisibility(R.id.mem_click_next, View.GONE)
            }
            if (memory != null) prefs.edit().putLong("mem_day_$id", day).putLong("mem_photo_$id", memory.photo.id).apply()
            views
        }
    }

    internal fun drawBase(kit: WidgetKit, ink: WidgetInk, g: SmallBookGeometry): Bitmap {
        val bmp = widgetBitmap(g.w, g.h)
        val c = Canvas(bmp)
        val grain = g.dp / 2.6f
        BookArt.drawShadow(c, g.book, ink)
        BookArt.drawBody(c, kit, g.book, ink, Cloth.of(BookSpineColor.SAFFRON), grain)
        BookArt.drawFirstPage(c, kit, ink, g.cover, grain)
        return bmp
    }

    internal fun drawCover(
        context: Context,
        kit: WidgetKit,
        ink: WidgetInk,
        g: SmallBookGeometry,
        memory: Memory?,
        access: MediaAccess,
        canTurn: Boolean,
    ): Bitmap {
        val r = g.cover
        val bmp = widgetBitmap(r.width().toInt(), r.height().toInt())
        val c = Canvas(bmp)
        val local = RectF(0f, 0f, bmp.width.toFloat(), bmp.height.toFloat())
        val grain = g.dp / 2.6f
        val formats = LocalizedFormats(context)
        if (memory == null) {
            val quiet = access == MediaAccess.None
            val spec = CoverSpec(
                photo = null,
                spine = if (quiet) Cloth.quiet(ink.dark) else Cloth.of(BookSpineColor.SAFFRON),
                title = formats.digits(LocalDate.now().year),
                numeral = true,
                minText = 8.5f * g.dp,
            )
            BookArt.drawCover(c, kit, local, spec, grain)
            val line = context.getString(if (quiet) R.string.widget_memories_permission else R.string.widget_empty_library)
            CalendarArt.drawGuidance(c, kit, ink, RectF(0f, local.height() * 0.42f, local.width(), local.height()), line, g.dp * 0.92f)
            return bmp
        }
        val spec = CoverSpec(
            photo = memory.thumb,
            spine = Cloth.of(BookSpineColor.SAFFRON),
            title = formats.digits(memory.year),
            numeral = true,
            subtitle = memoryLine(context, memory, short = true),
            minText = 8.5f * g.dp,
            dogEar = if (canTurn) min(local.width() * 0.17f, 22f * g.dp) else 0f,
            paper = ink.page,
        )
        BookArt.drawCover(c, kit, local, spec, grain)
        return bmp
    }
}

/** A turn settles (stops replaying on a re-created view) this long after it starts. */
internal const val SettleMs = 900L

internal fun sameSize(a: Page, b: Page): Boolean = a.day.width == b.day.width && a.day.height == b.day.height
