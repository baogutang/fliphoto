package app.fliphoto.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Draws and sends one kind of widget. Runs on the widget thread. */
internal interface WidgetRenderer {
    /** Redraws widget [id]; [action] is the tap that asked for it (null: a plain refresh). */
    fun update(context: Context, manager: AppWidgetManager, id: Int, action: String?)

    /** Widget [id] was removed: drop its state. */
    fun forget(context: Context, id: Int) {}
}

/**
 * Every widget of the app: one thread, one place for refreshes. Refreshes come from the app (its
 * data changed), from the launcher (added, resized, periodic), from the clock (a non-waking alarm
 * just after midnight, time / time zone / language changes) and from taps on the widgets.
 */
internal object WidgetHub {
    private const val Tag = "FpWidget"
    internal const val ActionDayTick = "app.fliphoto.widget.DAY_TICK"

    private val thread = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "fp-widgets") }
    private var pendingRefresh: ScheduledFuture<*>? = null

    /** The widget kinds, in the order they refresh. */
    private val kinds: List<Pair<Class<out AppWidgetProvider>, WidgetRenderer>> by lazy {
        listOf(
            CalendarBookWidget::class.java to CalendarRenderer,
            MemoriesSpreadWidget::class.java to SpreadRenderer,
            MemoriesWidget::class.java to SmallMemoryRenderer,
            BookshelfWidget::class.java to ShelfRenderer,
        )
    }

    private fun rendererOf(provider: Class<*>): WidgetRenderer? = kinds.firstOrNull { it.first == provider }?.second

    fun ids(context: Context, provider: Class<*>): IntArray =
        runCatching { AppWidgetManager.getInstance(context)?.getAppWidgetIds(ComponentName(context, provider)) }.getOrNull()
            ?: IntArray(0)

    fun anyInstalled(context: Context): Boolean = kinds.any { ids(context, it.first).isNotEmpty() }

    /**
     * Runs [work] on the widget thread for a receiver. The broadcast is finished when the work
     * is done, or at 9 s at the latest (the system allows 10).
     */
    fun async(receiver: BroadcastReceiver, context: Context, work: (Context) -> Unit) {
        val pending = receiver.goAsync()
        val app = context.applicationContext
        val done = AtomicBoolean(false)
        val finish = { if (done.compareAndSet(false, true)) runCatching { pending.finish() } }
        thread.schedule({ finish() }, 9, TimeUnit.SECONDS)
        thread.execute {
            try {
                work(app)
            } catch (t: Throwable) {
                Log.w(Tag, "widget work failed", t)
            } finally {
                finish()
            }
        }
    }

    /** Redraws [ids] of [provider] now (on the widget thread, inside a receiver's async window). */
    fun updateNow(context: Context, provider: Class<*>, ids: IntArray, action: String? = null) {
        val renderer = rendererOf(provider) ?: return
        val manager = AppWidgetManager.getInstance(context) ?: return
        for (id in ids) {
            val t0 = SystemClock.elapsedRealtime()
            runCatching { renderer.update(context, manager, id, action) }
                .onFailure { Log.w(Tag, "${provider.simpleName} $id update failed", it) }
            Log.i(Tag, "${provider.simpleName} #$id ${action ?: "refresh"} in ${SystemClock.elapsedRealtime() - t0} ms")
        }
        scheduleDayTick(context)
    }

    /** Redraws every installed widget, now, on the widget thread. */
    private fun refreshAllNow(context: Context) {
        if (mediaAccess(context) == MediaAccess.None) WidgetLibrary.clear()
        for ((provider, _) in kinds) {
            val ids = ids(context, provider)
            if (ids.isNotEmpty()) updateNow(context, provider, ids)
        }
        WidgetPreviews.refreshIfChanged(context)
    }

    /** From the app: redraw every widget (permission result, coming back to the app). */
    fun refreshAll(context: Context) {
        val app = context.applicationContext
        if (!anyInstalled(app)) {
            thread.execute { WidgetPreviews.refreshIfChanged(app) }
            return
        }
        thread.execute { refreshAllNow(app) }
    }

    /** From the app's store: covers, spines, day covers, notes, books or favourites changed. Debounced. */
    fun onAppDataChanged(context: Context) {
        val app = context.applicationContext
        synchronized(this) {
            pendingRefresh?.cancel(false)
            pendingRefresh = thread.schedule({ if (anyInstalled(app)) refreshAllNow(app) else WidgetPreviews.refreshIfChanged(app) }, 1200, TimeUnit.MILLISECONDS)
        }
    }

    /** From a receiver: the clock or the language changed, or the day turned. */
    fun onClock(receiver: BroadcastReceiver, context: Context) {
        async(receiver, context) { app -> refreshAllNow(app) }
    }

    fun forget(context: Context, provider: Class<*>, ids: IntArray) {
        val renderer = rendererOf(provider) ?: return
        val app = context.applicationContext
        thread.execute {
            for (id in ids) {
                renderer.forget(app, id)
            }
            if (!anyInstalled(app)) cancelDayTick(app)
        }
    }

    // -------------------------------------------------------------------------------- day tick

    private fun dayTickIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, WidgetClockReceiver::class.java).setAction(ActionDayTick),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * A non-waking alarm in a 25-minute window from 00:05: the widgets turn to the new day the
     * first time the phone is awake after midnight. Needs no exact-alarm permission.
     */
    fun scheduleDayTick(context: Context) {
        if (!anyInstalled(context)) return
        val am = context.getSystemService(AlarmManager::class.java) ?: return
        val zone = ZoneId.systemDefault()
        val at = LocalDate.now(zone).plusDays(1).atTime(0, 5).atZone(zone).toInstant().toEpochMilli()
        runCatching { am.setWindow(AlarmManager.RTC, at, TimeUnit.MINUTES.toMillis(25), dayTickIntent(context)) }
            .onFailure { Log.w(Tag, "day tick not scheduled", it) }
    }

    private fun cancelDayTick(context: Context) {
        runCatching { context.getSystemService(AlarmManager::class.java)?.cancel(dayTickIntent(context)) }
    }

    /** Runs [block] on the widget thread after [delayMs] (used to settle a page turn). */
    fun later(delayMs: Long, block: () -> Unit) {
        thread.schedule({ runCatching(block).onFailure { Log.w(Tag, "settle failed", it) } }, delayMs, TimeUnit.MILLISECONDS)
    }
}

/** The day turned (alarm), the clock or time zone was set, or the app's language changed. */
class WidgetClockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            WidgetHub.ActionDayTick,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_LOCALE_CHANGED,
            -> WidgetHub.onClock(this, context)
        }
    }
}

/**
 * Base of the app's widget providers: every callback goes to [WidgetHub] on its thread.
 * Taps on a widget come back here as broadcasts with the widget's own actions.
 */
abstract class BookWidgetProvider : AppWidgetProvider() {
    /** Actions this provider handles from its own tap areas. */
    internal abstract val actions: Set<String>

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != null && action in actions) {
            val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            if (id != AppWidgetManager.INVALID_APPWIDGET_ID && id in WidgetHub.ids(context, javaClass)) {
                WidgetHub.async(this, context) { app -> WidgetHub.updateNow(app, javaClass, intArrayOf(id), action) }
            }
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        WidgetHub.async(this, context) { app -> WidgetHub.updateNow(app, javaClass, ids) }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        WidgetHub.async(this, context) { app -> WidgetHub.updateNow(app, javaClass, intArrayOf(id)) }
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        WidgetHub.forget(context, javaClass, ids)
    }

    override fun onEnabled(context: Context) {
        WidgetHub.async(this, context) { app ->
            WidgetHub.scheduleDayTick(app)
            WidgetPreviews.refreshIfChanged(app)
        }
    }
}
