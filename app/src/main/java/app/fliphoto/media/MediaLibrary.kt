package app.fliphoto.media

import android.app.Activity
import android.app.Application
import android.content.Context
import android.database.ContentObserver
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.provider.MediaStore
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.app.hasPartialMediaAccess
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Observable state of the system photo + video library.
 *
 *  - [items] is newest first and is a Compose-observable value; it only gets a new list object when
 *    the content actually changed.
 *  - [removeLocally] drops items from memory after a confirmed delete, with no re-read.
 *  - A ContentObserver on the system library re-reads (debounced 800 ms) when other apps add or
 *    delete media. While the app is in the background it only remembers that something changed and
 *    re-reads once when the app comes back.
 *
 * Nothing is loaded until [reload] is called the first time (so the permission can be asked first).
 * Call [close] when the owner goes away.
 */
@Stable
class MediaLibrary(context: Context, private val scope: CoroutineScope) {

    private val app: Application = context.applicationContext as Application

    /** Photos and videos, newest first. */
    private var snapshot by mutableStateOf(emptyList<Photo>() to emptySet<Long>())
    val items: List<Photo> get() = snapshot.first
    internal val accessibleIds: Set<Long> get() = snapshot.second

    /** Checks only queued IDs when permissions or the system library may have changed since reload. */
    internal suspend fun readAccessibleIds(photos: List<Photo>): Set<Long> = withContext(Dispatchers.IO) {
        val resolver = app.contentResolver
        val column = MediaStore.MediaColumns._ID
        val accessible = HashSet<Long>()
        for ((video, items) in photos.groupBy { it.isVideo }) {
            val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val visible = HashSet<Long>()
            try {
                for (batch in items.chunked(500)) {
                    val args = batch.map { it.id.toString() }.toTypedArray()
                    val placeholders = List(args.size) { "?" }.joinToString()
                    val cursor = checkNotNull(resolver.query(collection, arrayOf(column), "$column IN ($placeholders)", args, null))
                    cursor.use {
                        while (it.moveToNext()) visible.add(it.getLong(0))
                    }
                }
                accessible.addAll(visible)
            } catch (_: SecurityException) {
                // Access can be revoked for one collection while the other remains readable.
            }
        }
        accessible
    }

    private fun publish(photos: List<Photo>) {
        if (photos != items) snapshot = photos to photos.mapTo(HashSet(photos.size)) { it.id }
    }

    /** True until the first [reload] has finished, and while any [reload] is running. */
    var isLoading: Boolean by mutableStateOf(true)
        private set

    /** How many full library reads have completed. Diagnostic; lets tests prove "no re-read". */
    var reloadCount: Int by mutableIntStateOf(0)
        private set

    private val reloadMutex = Mutex()
    private val trashFilter = InFlightTrashFilter()
    private var loadedOnce = false
    private var dirtyWhileBackground = false
    private var debounceJob: Job? = null
    private var loadedGeneration = -1L
    private var startedActivities = 0

    private val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) = onExternalChange()
    }

    private val lifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityStarted(activity: Activity) {
            startedActivities++
            if (startedActivities == 1 && loadedOnce) {
                // Back in the foreground. Change notifications can be missed while the process is
                // cached, so also compare the library's generation counter with the one we read at.
                val changed = dirtyWhileBackground || generation().let { it >= 0 && it != loadedGeneration }
                dirtyWhileBackground = false
                if (changed && !hasPartialMediaAccess(app)) scheduleReload()
            }
        }
        override fun onActivityStopped(activity: Activity) { startedActivities = (startedActivities - 1).coerceAtLeast(0) }
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
        override fun onActivityResumed(activity: Activity) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    init {
        val cr = app.contentResolver
        cr.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, observer)
        cr.registerContentObserver(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, observer)
        app.registerActivityLifecycleCallbacks(lifecycle)
        // The owner is created while an activity is already starting up / running.
        startedActivities = 1
    }

    /** Reads the whole library on an IO thread. Safe to call repeatedly; calls are serialised. */
    suspend fun reload() {
        reloadMutex.withLock {
            isLoading = true
            val genBefore = generation()
            trashFilter.beginRead()
            try {
                val loaded = withContext(Dispatchers.IO) { PhotoRepository.load(app) }
                loadedGeneration = genBefore
                publish(trashFilter.filter(loaded, Photo::id))
                loadedOnce = true
                reloadCount++
                Log.d("MediaLibrary", "reload #$reloadCount items=${items.size}")
            } finally {
                trashFilter.endRead()
                isLoading = false
            }
        }
    }

    /** Drops [ids] immediately after system confirmation, including from a read already underway. */
    fun removeLocally(ids: Set<Long>) {
        if (ids.isEmpty()) return
        trashFilter.onCommitted(ids)
        publish(items.filterNot { it.id in ids })
    }

    /** Monotonic change counter of the external media volume, or -1 if it cannot be read. */
    private fun generation(): Long =
        runCatching { MediaStore.getGeneration(app, MediaStore.VOLUME_EXTERNAL) }.getOrDefault(-1L)

    fun close() {
        debounceJob?.cancel()
        runCatching { app.contentResolver.unregisterContentObserver(observer) }
        runCatching { app.unregisterActivityLifecycleCallbacks(lifecycle) }
    }

    private fun onExternalChange() {
        if (!loadedOnce) return
        if (startedActivities <= 0) {
            dirtyWhileBackground = true
            return
        }
        scheduleReload()
    }

    private fun scheduleReload() {
        debounceJob?.cancel()
        debounceJob = scope.launch {
            delay(DebounceMs)
            reload()
        }
    }

    private companion object {
        const val DebounceMs = 800L
    }
}
