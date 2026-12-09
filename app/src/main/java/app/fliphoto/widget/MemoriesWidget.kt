package app.fliphoto.widget

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import app.fliphoto.MainActivity
import app.fliphoto.R
import java.time.LocalDate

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

/**
 * "On This Day", square (2×2 to 3×3): a photo from this day in past years filling the widget, its
 * year at the top left; a tap on the edges stacked at the right brings the next one.
 */
class MemoriesWidget : BookWidgetProvider() {
    override val actions: Set<String> = setOf(SmallMemoryRenderer.ActionNext)

    companion object {
        /** From the app: redraw every widget (kept for the app's existing calls). */
        internal fun refreshInstalled(context: Context) = WidgetHub.refreshAll(context)
    }
}

internal object SmallMemoryRenderer : MemoryRenderer(
    provider = MemoriesWidget::class.java,
    wide = false,
    layout = R.layout.widget_memories,
    deck = Deck(R.id.mem_flip, arrayOf(Slot(R.id.mem_0), Slot(R.id.mem_1)), leavingMoves = true),
    clickOpen = R.id.mem_click_open,
    clickNext = R.id.mem_click_next,
    prefix = "mem",
    seed = 0,
    fallback = WidgetDp(170f, 170f),
) {
    const val ActionNext = "app.fliphoto.widget.MEMORY_NEXT"
    override val actionNext: String = ActionNext
}

/** A turn settles (stops replaying on a re-created view) this long after it starts. */
internal const val SettleMs = 900L
