package app.fliphoto.media

import android.app.Activity
import android.app.Application
import android.content.Context
import android.database.ContentObserver
import android.os.Bundle
import android.os.Build
import android.os.Handler
import android.util.Log
import android.os.Looper
import android.provider.MediaStore
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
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
    var items: List<Photo> by mutableStateOf(emptyList())
        private set

    /** True until the first [reload] has finished, and while any [reload] is running. */
    var isLoading: Boolean by mutableStateOf(true)
        private set

    /** How many full library reads have completed. Diagnostic; lets tests prove "no re-read". */
    var reloadCount: Int by mutableIntStateOf(0)
        private set

    private val reloadMutex = Mutex()
    private val locallyRemoved = HashSet<Long>()
    private var loadedOnce = false
    private var dirtyWhileBackground = false
    private var debounceJob: Job? = null
    private var quietUntil = 0L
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
                if (changed) scheduleReload()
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
            val loaded = withContext(Dispatchers.IO) { PhotoRepository.load(app) }
            loadedGeneration = genBefore
            // Items removed locally but possibly still present in a read that started earlier stay
            // hidden; entries the system no longer reports are forgotten.
            val result = if (locallyRemoved.isEmpty()) loaded else {
                val ids = loaded.mapTo(HashSet(loaded.size)) { it.id }
                locallyRemoved.retainAll(ids)
                loaded.filterNot { it.id in locallyRemoved }
            }
            if (result != items) items = result
            loadedOnce = true
            reloadCount++
            Log.d("MediaLibrary", "reload #$reloadCount items=${items.size}")
            isLoading = false
        }
    }

    /**
     * Drops [ids] from [items] right away, without reading the library again. Call after the system
     * confirmed the delete / move to trash. The system's own change notification that follows is
     * ignored for a couple of seconds so the app does not re-read for something it already knows.
     */
    fun removeLocally(ids: Set<Long>) {
        if (ids.isEmpty()) return
        locallyRemoved += ids
        val next = items.filterNot { it.id in ids }
        if (next.size != items.size) items = next
        quietUntil = System.currentTimeMillis() + QuietWindowMs
    }

    /** Monotonic change counter of the external media volume (Android 11+), or -1. */
    private fun generation(): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        runCatching { MediaStore.getGeneration(app, MediaStore.VOLUME_EXTERNAL) }.getOrDefault(-1L)
    } else {
        -1L
    }

    fun close() {
        debounceJob?.cancel()
        runCatching { app.contentResolver.unregisterContentObserver(observer) }
        runCatching { app.unregisterActivityLifecycleCallbacks(lifecycle) }
    }

    private fun onExternalChange() {
        if (!loadedOnce) return
        if (System.currentTimeMillis() < quietUntil) return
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
        const val QuietWindowMs = 2500L
    }
}
