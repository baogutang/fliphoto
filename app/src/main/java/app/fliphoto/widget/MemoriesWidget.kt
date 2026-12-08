package app.fliphoto.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Bundle
import android.util.Log
import android.util.Size
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.MainActivity
import app.fliphoto.R
import app.fliphoto.app.hasMediaAccess
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.stage.LocalizedFormats
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.Executors

private const val RefreshAction = "app.fliphoto.widget.REFRESH"
private const val OpenAction = "app.fliphoto.widget.OPEN_MEMORIES"
private const val DayExtra = "memory_day"
private const val MonthExtra = "memory_month"
private const val PhotoExtra = "memory_photo"

class MemoryLaunch(val date: LocalDate, val monthFallback: Boolean, val photoId: Long) {
    internal companion object {
        fun from(intent: Intent): MemoryLaunch? {
            if (intent.action != OpenAction || !intent.hasExtra(DayExtra)) return null
            val date = runCatching { LocalDate.ofEpochDay(intent.getLongExtra(DayExtra, 0L)) }.getOrNull()
                ?: return null
            if (date.year !in 1900..9999) return null
            return MemoryLaunch(date, intent.getBooleanExtra(MonthExtra, false), intent.getLongExtra(PhotoExtra, -1L))
        }
    }
}

class MemoriesWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_LOCALE_CHANGED) {
            val ids = widgetIds(context)
            if (ids.isNotEmpty()) updateAsync(context, ids)
            return
        }
        if (intent.action != RefreshAction) {
            super.onReceive(context, intent)
            return
        }
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        if (id in widgetIds(context)) updateAsync(context, intArrayOf(id), advance = true)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        updateAsync(context, ids)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        updateAsync(context, intArrayOf(id))
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val app = context.applicationContext
        executor.execute {
            val editor = prefs(app).edit()
            for (id in ids) editor.remove("day_$id").remove("photo_$id")
            editor.apply()
        }
    }

    private fun updateAsync(context: Context, ids: IntArray, advance: Boolean = false) {
        val pending = goAsync()
        val app = context.applicationContext
        executor.execute {
            try {
                updateWidgets(app, ids, advance)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        private val executor = Executors.newSingleThreadExecutor()

        internal fun refreshInstalled(context: Context) {
            val app = context.applicationContext
            val ids = widgetIds(app)
            if (ids.isNotEmpty()) executor.execute { updateWidgets(app, ids, advance = false) }
        }

        private fun widgetIds(context: Context): IntArray =
            AppWidgetManager.getInstance(context)
                ?.getAppWidgetIds(ComponentName(context, MemoriesWidget::class.java))
                ?: IntArray(0)

        private fun prefs(context: Context) = context.getSharedPreferences("fliphoto_memories_widget", Context.MODE_PRIVATE)

        private fun updateWidgets(context: Context, ids: IntArray, advance: Boolean) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val hasAccess = hasMediaAccess(context)
            val zone = ZoneId.systemDefault()
            val today = LocalDate.now(zone)
            val stills = if (hasAccess) PhotoRepository.load(context, includeVideos = false) else emptyList()
            val selection = selectMemoryCandidates(
                items = stills,
                today = today,
                zone = zone,
                idOf = Photo::id,
                dateMillisOf = Photo::dateMillis,
                isVideoOf = Photo::isVideo,
            )
            val formats = LocalizedFormats(context)
            for (id in ids) {
                runCatching {
                    render(context, manager, id, today, selection.items, hasAccess, selection.isMonthFallback, advance, formats)
                }.onFailure { Log.w("MemoriesWidget", "Widget update failed", it) }
            }
        }

        private fun render(
            context: Context,
            manager: AppWidgetManager,
            id: Int,
            today: LocalDate,
            candidates: List<Photo>,
            hasAccess: Boolean,
            fallback: Boolean,
            advance: Boolean,
            formats: LocalizedFormats,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_memories)
            val prefs = prefs(context)
            val day = today.toEpochDay()
            val lastId = prefs.getLong("photo_$id", -1L)
            val lastIndex = candidates.indexOfFirst { it.id == lastId }
            val sameDay = prefs.getLong("day_$id", Long.MIN_VALUE) == day
            val start = chooseMemoryIndex(candidates.size, day, id, lastIndex, sameDay, advance)
            val size = thumbnailSize(context, manager.getAppWidgetOptions(id))
            var selected: Photo? = null
            var bitmap: Bitmap? = null
            if (start >= 0) {
                for (offset in 0 until minOf(candidates.size, 5)) {
                    val photo = candidates[(start + offset) % candidates.size]
                    val loaded = runCatching { context.contentResolver.loadThumbnail(photo.uri, size, null) }.getOrNull()
                    if (loaded != null) {
                        bitmap = fitRemoteBitmap(loaded)
                        selected = photo
                        break
                    }
                }
            }

            val canRead = hasAccess && hasMediaAccess(context)
            if (!canRead) {
                selected = null
                bitmap?.recycle()
                bitmap = null
            }
            val click = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val title = when {
                selected == null -> context.getString(R.string.widget_memories_title)
                fallback -> context.getString(R.string.widget_memories_fallback)
                else -> {
                    val years = (today.year - PhotoRepository.yearOf(selected.dateMillis)).coerceAtLeast(1)
                    context.resources.getQuantityString(R.plurals.widget_memories_years, years, years)
                }
            }
            val detail = when {
                selected != null -> formats.date(selected.dateMillis)
                !canRead -> context.getString(R.string.widget_memories_permission)
                else -> context.getString(R.string.widget_memories_empty)
            }
            if (selected != null) {
                click.action = OpenAction
                click.putExtra(DayExtra, day).putExtra(MonthExtra, fallback).putExtra(PhotoExtra, selected.id)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            views.setTextViewText(R.id.memory_title, title)
            views.setTextViewText(R.id.memory_date, detail)
            views.setContentDescription(R.id.memory_refresh, context.getString(R.string.widget_memories_refresh))
            views.setImageViewBitmap(R.id.memory_image, bitmap)
            views.setViewVisibility(R.id.memory_image, if (bitmap == null) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.memory_shade, if (bitmap == null) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.memory_refresh, if (selected != null && candidates.size > 1) View.VISIBLE else View.GONE)
            views.setOnClickPendingIntent(android.R.id.background, PendingIntent.getActivity(context, id, click, flags))
            val refresh = Intent(context, MemoriesWidget::class.java).setAction(RefreshAction)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            views.setOnClickPendingIntent(R.id.memory_refresh, PendingIntent.getBroadcast(context, id, refresh, flags))
            manager.updateAppWidget(id, views)
            if (selected != null) prefs.edit().putLong("day_$id", day).putLong("photo_$id", selected.id).apply()
        }

        private fun fitRemoteBitmap(bitmap: Bitmap): Bitmap {
            val edge = maxOf(bitmap.width, bitmap.height)
            if (edge <= 0) return bitmap
            val fitted = if (edge <= 512) bitmap else {
                val w = (512L * bitmap.width / edge).toInt().coerceAtLeast(1)
                val h = (512L * bitmap.height / edge).toInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(bitmap, w, h, true).also { if (it !== bitmap) bitmap.recycle() }
            }
            if (fitted.config == Bitmap.Config.ARGB_8888 || fitted.config == Bitmap.Config.RGB_565) return fitted
            return fitted.copy(Bitmap.Config.ARGB_8888, false)?.also { fitted.recycle() } ?: fitted
        }

        private fun thumbnailSize(context: Context, options: Bundle?): Size {
            val density = context.resources.displayMetrics.density.coerceAtLeast(1f)
            val maxWidthDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 0)?.takeIf { it > 0 } ?: 320
            val maxHeightDp = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)?.takeIf { it > 0 } ?: 160
            val width = (maxWidthDp * density).toInt().coerceAtLeast(1)
            val height = (maxHeightDp * density).toInt().coerceAtLeast(1)
            // At most 512×512 ARGB pixels for each RemoteViews update, including on dense launchers.
            val scale = minOf(1f, 512f / maxOf(width, height))
            return Size((width * scale).toInt().coerceAtLeast(1), (height * scale).toInt().coerceAtLeast(1))
        }
    }
}
