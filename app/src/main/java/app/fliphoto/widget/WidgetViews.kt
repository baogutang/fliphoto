package app.fliphoto.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.RectF
import android.net.Uri
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import app.fliphoto.MainActivity
import app.fliphoto.R

/** One picture in a widget: for the light and the dark home screen (the same bitmap when it does not change). */
internal class Page(val day: Bitmap, val night: Bitmap = day) {
    val width: Int get() = day.width
    val height: Int get() = day.height
}

/**
 * An image spot in a layout: one ImageView, or two (light and dark, shown by the `WidgetDay` /
 * `WidgetNight` styles, which the launcher resolves when it inflates the layout, so the widget
 * follows the system theme without waiting for an update).
 */
internal class Slot(vararg val ids: Int)

internal fun RemoteViews.setPage(slot: Slot, page: Page) {
    setImageViewBitmap(slot.ids[0], page.day)
    sentBitmaps += page.day
    if (slot.ids.size > 1) {
        setImageViewBitmap(slot.ids[1], page.night)
        sentBitmaps += page.night
    }
}

/**
 * The distinct bitmaps put into the views being built (the views carry each one once), for the
 * update log. Widgets are drawn on one thread at a time (see WidgetHub).
 */
private val sentBitmaps: MutableSet<Bitmap> = java.util.Collections.newSetFromMap(java.util.IdentityHashMap())

/** [page] at [w]×[h] px: itself, or a scaled copy (an old page reused in a turn sent at a smaller size). */
internal fun fitPage(page: Page, w: Int, h: Int): Page {
    if (page.width == w && page.height == h) return page
    val day = Bitmap.createScaledBitmap(page.day, w, h, true)
    val night = if (page.night === page.day) day else Bitmap.createScaledBitmap(page.night, w, h, true)
    return Page(day, night)
}

// ------------------------------------------------------------------------------------------ flips

/**
 * Turning pages in place: a ViewFlipper with two page spots and the app's own view animations.
 * A flipper draws its children in order, so which spot is on top never changes. When the leaving
 * page is the one that moves ([leavingMoves]: it folds or slides away), the old page goes in the
 * upper spot (1) and the new one waits underneath; when the arriving page moves (it unfolds over
 * the old one), the old page goes in the lower spot (0). Between turns the page rests in the old
 * page's spot, so a turn never has to know what the launcher is showing.
 *
 * In-animations of decks whose leaving page moves are holds, so a still update can show the rest
 * spot again without anything moving; decks whose arriving page moves keep a copy of the page in
 * the upper spot while the lower one (re)appears.
 *
 * Decks not in use are invisible, not gone, and show their old-page spot: a flipper only lays out
 * the child it shows, and a page that leaves from a spot that was never laid out has no size and
 * draws nothing.
 */
internal class Deck(val flipper: Int, val children: Array<Slot>, val leavingMoves: Boolean)

/** Which spot of a deck gets the old page and which the new one. */
internal data class TurnOrder(val old: Int, val new: Int)

internal fun turnOrder(leavingMoves: Boolean): TurnOrder =
    if (leavingMoves) TurnOrder(old = 1, new = 0) else TurnOrder(old = 0, new = 1)

internal fun RemoteViews.clearPage(slot: Slot) {
    for (id in slot.ids) setImageViewResource(id, 0)
}

internal object Flips {
    /** No turn: [page] at rest on the first of [decks]; the others emptied and set aside. */
    fun still(views: RemoteViews, decks: Array<Deck>, page: Page) {
        for ((i, deck) in decks.withIndex()) {
            val order = turnOrder(deck.leavingMoves)
            if (i == 0) {
                views.setViewVisibility(deck.flipper, View.VISIBLE)
                views.setPage(deck.children[order.old], page)
                val other = deck.children[order.new]
                // The spot underneath is emptied (it may see through the page); the spot on top keeps a copy.
                if (deck.leavingMoves) views.clearPage(other) else views.setPage(other, page)
            } else {
                views.setViewVisibility(deck.flipper, View.INVISIBLE)
                for (slot in deck.children) views.clearPage(slot)
            }
            views.setDisplayedChild(deck.flipper, order.old)
        }
    }

    /** A turn on deck [which] from [old] to [new]: the old page first snaps to its spot, then the new one shows. */
    fun turn(views: RemoteViews, decks: Array<Deck>, which: Int, old: Page, new: Page) {
        for ((i, d) in decks.withIndex()) views.setViewVisibility(d.flipper, if (i == which) View.VISIBLE else View.INVISIBLE)
        val deck = decks[which]
        val order = turnOrder(deck.leavingMoves)
        views.setPage(deck.children[order.old], old)
        views.setDisplayedChild(deck.flipper, order.old)
        views.setPage(deck.children[order.new], new)
        views.setDisplayedChild(deck.flipper, order.new)
    }
}

// ------------------------------------------------------------------------------------------ taps

/**
 * A tap area that can be put anywhere over the widget as shares of its size (see [placeTap]):
 * four nested linear layouts and the tappable view in the innermost one.
 */
internal class TapZone(val outer: Int, val cols: Int, val column: Int, val rows: Int, val click: Int)

/**
 * Puts [zone] over [rect], given in px of a [w]×[h] picture that fills the widget. The area is set
 * as shares of the widget's size, so it lands on the picture whatever size the launcher gives the
 * view: each layout gives its one child a share of its length through its weight sum. [TapZone.outer]
 * keeps the part left of the rect's right edge, [TapZone.cols] (gravity right) the part of that from
 * the rect's left edge; [TapZone.column] the part above the rect's bottom, [TapZone.rows] (gravity
 * bottom) the part of that from the rect's top. Null hides the area.
 */
internal fun RemoteViews.placeTap(zone: TapZone, rect: RectF?, w: Int, h: Int) {
    if (rect == null || w <= 0 || h <= 0 || rect.width() <= 0f || rect.height() <= 0f) {
        setViewVisibility(zone.outer, View.GONE)
        return
    }
    val l = (rect.left / w).coerceIn(0f, 1f)
    val r = (rect.right / w).coerceIn(l + 0.001f, 1f)
    val t = (rect.top / h).coerceIn(0f, 1f)
    val b = (rect.bottom / h).coerceIn(t + 0.001f, 1f)
    setFloat(zone.outer, "setWeightSum", 1f / r)
    setFloat(zone.cols, "setWeightSum", r / (r - l))
    setFloat(zone.column, "setWeightSum", 1f / b)
    setFloat(zone.rows, "setWeightSum", b / (b - t))
    // A new weight sum alone does not lay the views out again (an update reuses the views on
    // screen): hiding and showing each one does.
    for (v in intArrayOf(zone.outer, zone.cols, zone.column, zone.rows)) {
        setViewVisibility(v, View.GONE)
        setViewVisibility(v, View.VISIBLE)
    }
}

// ------------------------------------------------------------------------------------------ push

internal const val WidgetPrefs = "fliphoto_widgets"
private const val Tag = "FpWidget"

/**
 * Sends [build]'s views. If the system refuses the bitmaps as too large, builds them once more at
 * 0.7 of the size. Returns false if nothing could be sent.
 */
internal fun pushWidget(manager: AppWidgetManager, id: Int, build: (scale: Float) -> RemoteViews?): Boolean {
    var scale = 1f
    repeat(2) { attempt ->
        sentBitmaps.clear()
        val views = runCatching { build(scale) }.onFailure { Log.w(Tag, "build failed", it) }.getOrNull() ?: return false
        try {
            manager.updateAppWidget(id, views)
            val first = sentBitmaps.firstOrNull()
            Log.i(Tag, "widget $id sent ${sentBitmaps.size} bitmaps ${first?.width}x${first?.height}, ${sentBitmaps.sumOf { it.allocationByteCount.toLong() } / 1024} KB")
            sentBitmaps.clear()
            return true
        } catch (e: IllegalArgumentException) {
            Log.w(Tag, "widget $id update refused (attempt ${attempt + 1}), retrying smaller", e)
            scale *= 0.7f
        } catch (e: RuntimeException) {
            Log.w(Tag, "widget $id update failed", e)
            return false
        }
    }
    return false
}

// ------------------------------------------------------------------------------------------ intents

internal const val ActionOpenBook = "app.fliphoto.widget.OPEN_BOOK"
internal const val ExtraBookId = "widget_book_id"
internal const val ExtraBookPage = "widget_book_page"

/** Opens the app (and so its permission screen when access is missing). */
internal fun openAppIntent(context: Context, requestCode: Int): PendingIntent {
    val intent = Intent(context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        .setData(Uri.parse("fliphoto-widget://app/$requestCode"))
    return PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}

/** Opens [bookId] at [page] (0 = cover, 1 = first month). Data makes each target its own PendingIntent. */
internal fun openBookIntent(context: Context, widgetId: Int, slot: Int, bookId: String, page: Int): PendingIntent {
    val intent = Intent(context, MainActivity::class.java)
        .setAction(ActionOpenBook)
        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        .setData(Uri.parse("fliphoto-widget://book/$widgetId/$slot/${Uri.encode(bookId)}/$page"))
        .putExtra(ExtraBookId, bookId)
        .putExtra(ExtraBookPage, page)
    return PendingIntent.getActivity(context, widgetId * 16 + slot, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}

/** A broadcast back to [provider] with [action] for widget [id]. */
internal fun selfIntent(context: Context, provider: Class<*>, action: String, id: Int, code: Int): PendingIntent {
    val intent = Intent(context, provider)
        .setAction(action)
        .setData(Uri.parse("fliphoto-widget://self/${provider.simpleName}/$id/$code"))
        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
    return PendingIntent.getBroadcast(context, id * 16 + code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
}
