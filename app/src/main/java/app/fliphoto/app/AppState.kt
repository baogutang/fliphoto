package app.fliphoto.app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.Display
import android.widget.Toast
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import app.fliphoto.R
import app.fliphoto.book.BookBurstPort
import app.fliphoto.timeline.GridBurstPort
import app.fliphoto.book.BookState
import app.fliphoto.cleanup.CleanupCatalog
import app.fliphoto.cleanup.CleanupProgress
import app.fliphoto.cleanup.CleanupScope
import app.fliphoto.cleanup.ScopedCleanup
import app.fliphoto.cleanup.GroupedCleanup
import app.fliphoto.cleanup.PhotoGroup
import app.fliphoto.cleanup.SimilarSelection
import app.fliphoto.data.Photo
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.media.DeleteCommitter
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.MediaLibrary
import app.fliphoto.media.SimilarIndex
import app.fliphoto.home.HomeWheelState
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.StageOrientation
import app.fliphoto.wheel.WheelItemPose
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntSize
import app.fliphoto.book.bookSpreadBounds
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.Calendar
import kotlin.math.abs

/**
 * Everything the screens share, created once at the root: the library and the shelf built from it,
 * the delete queue, the back stack, and the state of the transitions between screens.
 */
@Stable
class AppState(
    val context: Context,
    val scope: CoroutineScope,
    val store: AtelierStore,
    val haptics: HapticEngine,
    val sounds: BookSoundEngine,
    val library: MediaLibrary,
    val deleteQueue: DeleteQueue,
    val similar: SimilarIndex,
    val home: HomeWheelState,
    val nav: Nav,
) {
    /** Books on the home wheel; null until the library has been read once. */
    var shelf: List<BookCollection>? by mutableStateOf(null)
        internal set

    val flight = BookFlight()
    val curtain = Curtain()

    /** The open book bursting into its month grid and collapsing back. */
    val burst = BookBurstMotion()
    private val bookBurstPorts = HashMap<String, BookBurstPort>()
    private val gridBurstPorts = HashMap<String, GridBurstPort>()

    /** Where book [id] tells the burst about its open spread. */
    internal fun bookBurstPort(id: String): BookBurstPort = bookBurstPorts.getOrPut(id) { BookBurstPort() }

    /** Where the month grid [route] tells the burst about its cells. */
    internal fun gridBurstPort(route: Route.BookGrid): GridBurstPort = gridBurstPorts.getOrPut(route.key) { GridBurstPort() }

    internal fun forgetGridBurstPort(route: Route.BookGrid) {
        gridBurstPorts.remove(route.key)
    }

    /**
     * The book's expand button: the month on the page bursts into the month grid. From the cover
     * the grid opens at the first month and simply fades in.
     */
    internal fun burstOpen(book: BookCollection, page: Int) {
        if (nav.transit != null) return
        val month = book.months.getOrNull(page - 1) ?: book.months.firstOrNull() ?: return
        val route = Route.BookGrid(book.id, month.year, month.month)
        val port = bookBurstPort(book.id)
        burst.armOpen(port.snapshot(), port, gridBurstPort(route))
        haptics.tapClick()
        nav.push(route)
    }

    /** The grid's collapse button (and back): into the book, or a burst still running turned round. */
    internal fun burstClose(route: Route.BookGrid) {
        val t = nav.transit
        if (t != null) {
            if (t.over == route && t.opening) nav.pop()
            return
        }
        if (nav.top != route) return
        burst.armClose(bookBurstPorts[route.bookId], gridBurstPort(route))
        haptics.tapClick()
        nav.pop()
    }

    /** True while the photo detail opened from the timeline is up (night stage). */
    var detailNight: Boolean by mutableStateOf(false)

    /** True while a night page (comparison, photo preview) covers the cleanup page on top. */
    internal var overlayNight: Boolean by mutableStateOf(false)

    internal var cleanup by mutableStateOf<CleanupCatalog?>(null)
    internal var similarCleanup by mutableStateOf<SimilarSelection?>(null)
    internal var similarSource: List<Photo>? = null

    /** Similar photos and bursts as groups (page A), and the keep suggestion for each. */
    internal var similarGroups by mutableStateOf<List<PhotoGroup>?>(null)
    internal var burstGroups by mutableStateOf<List<PhotoGroup>?>(null)
    internal var groupedSimilar by mutableStateOf<GroupedCleanup?>(null)
    internal var groupedBursts by mutableStateOf<GroupedCleanup?>(null)

    /** The pages of each month, year or book on the stack (see PrepareCleanup). */
    internal val scoped = mutableStateMapOf<CleanupScope, ScopedCleanup>()

    /** How far the one-by-one wheel has got in each book and month. */
    internal val progress = CleanupProgress(context)

    /**
     * Open while leaving the cleanup screens with picks pending: what leaving does once the user
     * discards them. Null: no question open.
     */
    internal var leaveQuestion by mutableStateOf<(() -> Unit)?>(null)

    var orientation: StageOrientation = StageOrientation.Portrait
        internal set

    /** Size of the root the screens fill (px); set by the route host. */
    internal var rootSize: IntSize = IntSize.Zero

    /** Where the open book's spread sits (root coordinates) in the current orientation. */
    internal fun spreadBounds(): Rect? {
        val s = rootSize
        if (s.width <= 0 || s.height <= 0) return null
        return bookSpreadBounds(s.width.toFloat(), s.height.toFloat(), orientation.contentRotation)
    }

    /** Book states of the books on the stack (registered by the book screen). */
    internal val bookStates = HashMap<String, BookState>()

    internal var committer: DeleteCommitter? = null
    internal var timelineQueue: DeleteQueue = DeleteQueue()
    internal var timelineCommitter: DeleteCommitter? = null

    private var autoOpen: Job? = null
    private var autoOpenTouched = false

    fun book(id: String): BookCollection? = shelf?.firstOrNull { it.id == id }

    /**
     * The photos book [id] holds right now: its own list for a book the user edits (the shelf is
     * rebuilt in the background), the current favourites for the favourites book. Null while the
     * shelf is not there, or when the book is gone.
     */
    internal fun bookMembers(id: String): Set<Long>? {
        val book = book(id) ?: return null
        return when (book.kind) {
            BookKind.CUSTOM -> store.customBooks.firstOrNull { it.id == id }?.photoIds?.toHashSet()
            BookKind.FAVORITES -> store.favoriteIds.keys.toHashSet()
            else -> book.photos.mapTo(HashSet()) { it.id }
        }
    }

    /** Where the book left the home wheel, for flying it back to the same place. */
    private var homePoseMemo: HomePoseMemo? = null

    /**
     * The home pose of book [id] as the wheel shows it at rest. While a book is open the wheel is
     * drawn slid off to the left (the departure), so a fresh query is off by that slide: use the
     * pose the book took off from when nothing changed since, else take the slide back out.
     */
    fun homePoseAtRest(id: String): WheelItemPose? {
        val index = bookIndex(id)
        homePoseMemo?.let { m ->
            if (m.bookId == id && m.index == index && m.orientation == orientation) return m.pose
        }
        val pose = home.bookPoseInRoot(shelf.orEmpty(), id) ?: return null
        val d = flight.departure()
        if (d <= 0f) return pose
        val dist = 0.55f * context.resources.displayMetrics.widthPixels * d
        val rad = Math.toRadians(orientation.contentRotation.toDouble())
        return pose.copy(
            center = Offset(
                pose.center.x + dist * cos(rad).toFloat(),
                pose.center.y + dist * sin(rad).toFloat(),
            ),
        )
    }

    fun rememberHomePose(id: String, pose: WheelItemPose) {
        homePoseMemo = HomePoseMemo(id, bookIndex(id), orientation, pose)
    }
    fun bookIndex(id: String): Int = shelf?.indexOfFirst { it.id == id } ?: -1

    /**
     * Back from a cleanup screen. Going back to a screen outside cleanup with picks pending asks
     * first (review them, or discard them); within cleanup the picks simply stay.
     */
    internal fun backFromCleanup() {
        val stack = nav.stack
        val below = stack.getOrNull(stack.lastIndex - 1)
        if (!deleteQueue.isEmpty && (below == null || !below.isCleanupWork)) {
            leaveQuestion = { nav.pop() }
        } else {
            nav.pop()
        }
    }

    /** The review page, on top of wherever the user is (once). */
    internal fun openReview() {
        leaveQuestion = null
        if (nav.top != Route.CleanupBasket) {
            committer?.clearReport()
            nav.push(Route.CleanupBasket)
        }
    }

    /**
     * The review page's main button: everything pending goes to the system confirmation, in
     * batches. Before each batch, picks that are no longer in the library are dropped (and said so).
     */
    internal fun commitPicks() {
        committer?.commit(beforeBatch = { showDropped(dropUnavailablePicks()) })
    }

    private suspend fun dropUnavailablePicks(): Int {
        val marked = deleteQueue.pending
        if (marked.isEmpty()) return 0
        val checked = marked.mapTo(HashSet(), Photo::id)
        val currentlyAccessible = if (hasMediaAccess(context)) library.readAccessibleIds(marked) else emptySet()
        val keep = deleteQueue.pending.mapNotNullTo(HashSet()) { photo ->
            photo.id.takeIf { it in library.accessibleIds && (it !in checked || it in currentlyAccessible) }
        }
        return deleteQueue.retainAccessible(keep)
    }

    private fun showDropped(count: Int) {
        if (count == 0) return
        val message = context.resources.getQuantityString(R.plurals.cleanup_review_dropped, count, count)
        Toast.makeText(context, message, Toast.LENGTH_LONG).show()
    }

    /**
     * Delete from a detail outside cleanup (the timeline, a viewing wheel): this one photo,
     * straight to the system confirmation.
     */
    fun deleteFromTimeline(photo: Photo, onFinished: () -> Unit) {
        timelineQueue.clear()
        timelineQueue.mark(photo)
        timelineCommitter?.commit(onFinished = onFinished)
    }

    // ------------------------------------------------------------------ book opens itself

    /**
     * After the book has landed: a short pause, then the cover opens on the current month (this
     * year's book) or on the first month (any other book) through the real page engine. A touch on
     * the book before or during it hands control to the reader.
     */
    internal fun startAutoOpen(book: BookCollection) {
        autoOpen?.cancel()
        autoOpenTouched = false
        val page = autoOpenPage(book)
        if (page <= 0) return
        // Straight from the landing into the opening: no pause in between (its spreads were
        // recorded during the flight, see BookState.openTarget).
        autoOpen = scope.launch {
            if (autoOpenTouched) return@launch
            bookStates[book.id]?.flipTo(page)
        }
    }

    internal fun onBookTouched() {
        autoOpenTouched = true
        autoOpen?.cancel()
        autoOpen = null
    }

    internal fun cancelAutoOpen() {
        autoOpen?.cancel()
        autoOpen = null
    }

    companion object {

        /** Page the cover opens on: this year's book at this month, any other book at its first month. */
        fun autoOpenPage(book: BookCollection, now: Calendar = Calendar.getInstance()): Int {
            if (book.months.isEmpty()) return 0
            if (book.kind == BookKind.YEAR && book.year == now.get(Calendar.YEAR)) {
                val month = now.get(Calendar.MONTH) + 1
                val i = book.months.indexOfFirst { it.month == month }
                if (i >= 0) return i + 1
                val before = book.months.indexOfLast { it.month < month }
                return if (before >= 0) before + 1 else 1
            }
            return 1
        }
    }
}

// ---------------------------------------------------------------------- permissions

/** What to ask for: photos and videos; on Android 14+ also "selected photos only". */
fun mediaPermissions(): Array<String> = when {
    Build.VERSION.SDK_INT >= 34 -> arrayOf(
        Manifest.permission.READ_MEDIA_IMAGES,
        Manifest.permission.READ_MEDIA_VIDEO,
        Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
    )
    Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
}

/** Full access, or (Android 14+) access to the photos the user picked, both count. */
fun hasMediaAccess(context: Context): Boolean {
    return when {
        Build.VERSION.SDK_INT >= 34 -> hasPermission(context, Manifest.permission.READ_MEDIA_IMAGES) ||
            hasPermission(context, Manifest.permission.READ_MEDIA_VIDEO) ||
            hasPermission(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        Build.VERSION.SDK_INT >= 33 -> hasPermission(context, Manifest.permission.READ_MEDIA_IMAGES) ||
            hasPermission(context, Manifest.permission.READ_MEDIA_VIDEO)
        else -> hasPermission(context, Manifest.permission.READ_EXTERNAL_STORAGE)
    }
}

internal fun hasPartialMediaAccess(context: Context): Boolean =
    Build.VERSION.SDK_INT >= 34 &&
        hasPermission(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) &&
        !(hasPermission(context, Manifest.permission.READ_MEDIA_IMAGES) &&
            hasPermission(context, Manifest.permission.READ_MEDIA_VIDEO))

private fun hasPermission(context: Context, permission: String): Boolean =
    ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

fun openAppSettings(context: Context) {
    runCatching {
        context.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}

// ---------------------------------------------------------------------- display

/**
 * Asks for the panel's 120 Hz mode at the current resolution. Picking the mode with the highest
 * rate would, on some phones, pick a 144 Hz mode or switch the panel to a lower resolution.
 */
fun preferHighRefreshRate(activity: Activity) {
    runCatching {
        val display: Display = activity.display ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .minWithOrNull(compareBy({ abs(it.refreshRate - 120f) }, { -it.refreshRate }))
            ?: return
        val window = activity.window
        window.attributes = window.attributes.apply { preferredDisplayModeId = best.modeId }
    }
}

private data class HomePoseMemo(
    val bookId: String,
    val index: Int,
    val orientation: StageOrientation,
    val pose: WheelItemPose,
)
