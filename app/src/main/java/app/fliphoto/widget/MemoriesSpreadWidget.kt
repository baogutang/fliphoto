package app.fliphoto.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.R
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.min

/**
 * "On This Day", wide (4×2 to 4×3): a photo from this day in past years filling the widget, its
 * year in large white figures at the top left, and the next memories' edges stacked behind its
 * right edge. A tap on the stack brings the next one; a tap on the photo opens it in the app.
 * (The class keeps its first name so widgets already on home screens stay.)
 */
class MemoriesSpreadWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(SpreadRenderer.ActionNext)
}

/**
 * Draws and sends an "On This Day" widget, wide or square. The picture turns as a whole about its
 * left edge when the next memory comes up.
 */
internal abstract class MemoryRenderer(
    private val provider: Class<*>,
    private val wide: Boolean,
    private val layout: Int,
    private val deck: Deck,
    private val clickOpen: Int,
    private val clickNext: Int,
    private val prefix: String,
    private val seed: Int,
    private val fallback: WidgetDp,
) : WidgetRenderer {
    abstract val actionNext: String
    private val lastPage = HashMap<Int, Pair<String, Page>>()

    override fun forget(context: Context, id: Int) {
        lastPage.remove(id)
        context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE).edit().remove("${prefix}_day_$id").remove("${prefix}_photo_$id").apply()
    }

    /** At most this many memories wait in the stack behind the photo. */
    private val maxCards get() = if (wide) 3 else 2

    override fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?) {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        val key = WidgetLibrary.key(context)
        val size = WidgetSizes.of(manager.getAppWidgetOptions(id), fallback)
        val list = MemoryCandidates.of(context, key, today, zone)
        // The wide picture prefers landscape photos.
        val ids = if (wide) list.wideIds else list.ids
        val prefs = context.getSharedPreferences(WidgetPrefs, Context.MODE_PRIVATE)
        val day = today.toEpochDay()
        val lastIndex = ids.indexOf(prefs.getLong("${prefix}_photo_$id", -1L))
        val sameDay = prefs.getLong("${prefix}_day_$id", Long.MIN_VALUE) == day
        val advance = action == actionNext
        val start = chooseMemoryIndex(ids.size, day, id + seed, lastIndex, sameDay, advance)
        val turn = advance && ids.size > 1
        val kit = WidgetKit.get(context)
        val formats = LocalizedFormats(context)
        pushWidget(manager, id) { scale ->
            val plan = pxPlan(context, size, bitmaps = if (turn) 2f else 1f, scale)
            val cards = min(maxCards, ids.size - 1).coerceAtLeast(0)
            val shown = picture(context, kit, formats, plan, ids, list.tier, start, cards, key.access, today, zone)
            val top = shown.first
            val views = RemoteViews(context.packageName, layout)
            val pageKey = "${top?.photo?.id}|${shown.second.width}x${shown.second.height}|${key.access}|${context.resources.configuration.locales}"
            val old = lastPage[id]?.second?.let { fitPage(it, plan.w, plan.h) } ?: if (turn && lastIndex >= 0) {
                picture(context, kit, formats, plan, ids, list.tier, lastIndex, cards, key.access, today, zone).second
            } else null
            if (turn && top != null && old != null && lastPage[id]?.first != pageKey) {
                Flips.turn(views, arrayOf(deck), 0, old, shown.second)
                WidgetHub.later(SettleMs) { WidgetHub.updateNow(context, provider, intArrayOf(id)) }
            } else {
                Flips.still(views, arrayOf(deck), shown.second)
            }
            lastPage[id] = pageKey to shown.second
            val open = when {
                key.access == MediaAccess.None || top == null -> openAppIntent(context, id * 16 + 1)
                else -> memoryIntent(context, id, 1, top, today, zone)
            }
            views.setOnClickPendingIntent(clickOpen, open)
            views.setContentDescription(clickOpen, top?.let { memoryLine(context, it, short = false) + ", " + formats.date(it.photo.dateMillis) }
                ?: context.getString(if (key.access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library))
            // The stack is there only when there is another memory to bring up.
            if (top != null && shown.third > 0) {
                views.setViewVisibility(clickNext, View.VISIBLE)
                views.setOnClickPendingIntent(clickNext, selfIntent(context, provider, actionNext, id, 2))
                views.setContentDescription(clickNext, context.getString(R.string.widget_memories_refresh))
            } else {
                views.setViewVisibility(clickNext, View.GONE)
            }
            if (top != null) prefs.edit().putLong("${prefix}_day_$id", day).putLong("${prefix}_photo_$id", top.photo.id).apply()
            views
        }
    }

    /** The memory at [start] (and the ones after it, for the stack) drawn into one page. */
    private fun picture(
        context: Context,
        kit: WidgetKit,
        formats: LocalizedFormats,
        plan: PxPlan,
        ids: List<Long>,
        tier: MemoryTier,
        start: Int,
        cards: Int,
        access: MediaAccess,
        today: LocalDate,
        zone: ZoneId,
    ): Triple<Memory?, Page, Int> {
        val g0 = MemoryGeometry(plan.w, plan.h, plan.dp, cards, wide)
        val shown = if (access == MediaAccess.None) emptyList()
        else loadMemories(context, ids, tier, start, 1 + cards, today, zone) { k -> g0.box(k) }
        val top = shown.firstOrNull()
        if (top == null) {
            val g = MemoryGeometry(plan.w, plan.h, plan.dp, 0, wide)
            val text = MemoryText(formats.digits(today.year), context.getString(R.string.widget_memories_title))
            val guidance = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            return Triple(null, Page(MemoryArt.quiet(kit, g, text, guidance)), 0)
        }
        // Fewer could be read than asked for: the stack shrinks to what there is.
        val g = if (shown.size - 1 == cards) g0 else MemoryGeometry(plan.w, plan.h, plan.dp, shown.size - 1, wide)
        val text = MemoryText(formats.digits(top.year), memoryLine(context, top, short = !wide))
        return Triple(top, Page(MemoryArt.draw(kit, g, top.image, shown.drop(1).map { it.image }, text)), g.cards)
    }

    /** One picture for the picker previews and the lab: [memories] (first on top), or the quiet cover. */
    fun compose(context: Context, kit: WidgetKit, plan: PxPlan, memories: List<Memory>, access: MediaAccess, today: LocalDate): android.graphics.Bitmap {
        val formats = LocalizedFormats(context)
        val top = memories.firstOrNull()
        if (top == null) {
            val g = MemoryGeometry(plan.w, plan.h, plan.dp, 0, wide)
            val guidance = context.getString(if (access == MediaAccess.None) R.string.widget_memories_permission else R.string.widget_empty_library)
            return MemoryArt.quiet(kit, g, MemoryText(formats.digits(today.year), context.getString(R.string.widget_memories_title)), guidance)
        }
        val g = MemoryGeometry(plan.w, plan.h, plan.dp, min(maxCards, memories.size - 1), wide)
        return MemoryArt.draw(kit, g, top.image, memories.drop(1).map { it.image }, MemoryText(formats.digits(top.year), memoryLine(context, top, short = !wide)))
    }

    /** Pixel boxes the memories of a [plan]-sized picture are decoded at. */
    fun boxes(plan: PxPlan, count: Int): (Int) -> Pair<Int, Int> {
        val g = MemoryGeometry(plan.w, plan.h, plan.dp, min(maxCards, count - 1).coerceAtLeast(0), wide)
        return { k -> g.box(k) }
    }
}

internal object SpreadRenderer : MemoryRenderer(
    provider = MemoriesSpreadWidget::class.java,
    wide = true,
    layout = R.layout.widget_memories_spread,
    deck = Deck(R.id.sp_flip, arrayOf(Slot(R.id.sp_0), Slot(R.id.sp_1)), leavingMoves = true),
    clickOpen = R.id.sp_click_open,
    clickNext = R.id.sp_click_next,
    prefix = "sp",
    seed = 7,
    fallback = WidgetDp(340f, 170f),
) {
    const val ActionNext = "app.fliphoto.widget.SPREAD_NEXT"
    override val actionNext: String = ActionNext
}
