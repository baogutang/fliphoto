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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import app.fliphoto.R
import app.fliphoto.book.BookState
import app.fliphoto.cleanup.CleanupCatalog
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
import app.fliphoto.stage.LocalizedFormats
import app.fliphoto.wheel.WheelItemPose
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.unit.IntSize
import app.fliphoto.book.bookSpreadBounds
import kotlin.math.cos
import kotlin.math.sin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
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

    /** True while the photo detail opened from the timeline is up (night stage). */
    var detailNight: Boolean by mutableStateOf(false)

    internal var cleanup by mutableStateOf<CleanupCatalog?>(null)
    internal var similarCleanup by mutableStateOf<SimilarSelection?>(null)
    internal var similarSource: List<Photo>? = null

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

    /** The wheel's queue goes to the system confirmation (it raises its own dialog). */
    internal fun commitDeletes(scope: WheelScope, formats: LocalizedFormats, onFinished: () -> Unit) {
        committer?.commit(scope.encode(), beforeBatch = {
            showRestoredMarks(restoreOutOfScopeMarks(scope, formats))
        }, onFinished = onFinished)
    }

    internal suspend fun restoreOutOfScopeMarks(scope: WheelScope, formats: LocalizedFormats): Int {
        val key = scope.encode()
        val marked = deleteQueue.pendingFor(key)
        if (marked.isEmpty()) return 0
        val checked = marked.mapTo(HashSet(), Photo::id)
        val currentlyAccessible = if (hasMediaAccess(context)) library.readAccessibleIds(marked) else emptySet()
        val ids = wheelData(this, scope, formats)?.items.orEmpty().mapTo(HashSet(), Photo::id)
        val accessible = deleteQueue.pendingFor(key).mapNotNullTo(HashSet()) { photo ->
            photo.id.takeIf { it in library.accessibleIds && (it !in checked || it in currentlyAccessible) }
        }
        return deleteQueue.retainInScope(key, ids, accessible)
    }

    internal fun showRestoredMarks(count: Int) {
        if (count == 0) return
        val message = context.resources.getQuantityString(R.plurals.cleanup_marks_restored, count, count)
        Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
    }

    /** Delete from the timeline detail: this one photo, straight to the system confirmation. */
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
