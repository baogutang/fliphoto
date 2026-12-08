package app.fliphoto.media

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.Context
import android.os.Build
import android.provider.MediaStore
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo

/** What a confirmed commit achieved. */
data class DeleteResult(val count: Int, val bytes: Long)

/**
 * Photos marked for deletion but not yet submitted to the system.
 *
 * Marking is cheap and reversible. The whole queue is submitted at once through a
 * [DeleteCommitter]; the system shows its own confirmation and moves the items to
 * the "最近删除" (trash, recoverable for 30 days) on Android 11+.
 */
@Stable
class DeleteQueue {
    private var list by mutableStateOf<List<Photo>>(emptyList())
    private var idSet by mutableStateOf<Set<Long>>(emptySet())
    private var bytes by mutableStateOf(0L)

    /** In the order they were marked. */
    val pending: List<Photo> get() = list
    val pendingIds: Set<Long> get() = idSet
    val pendingBytes: Long get() = bytes
    val isEmpty: Boolean get() = list.isEmpty()

    fun mark(photo: Photo) {
        if (photo.id in idSet) return
        set(list + photo)
    }

    fun unmark(id: Long) {
        if (id !in idSet) return
        set(list.filterNot { it.id == id })
    }

    /** Removes and returns the most recently marked photo, or null if the queue is empty. */
    fun undoLast(): Photo? {
        val last = list.lastOrNull() ?: return null
        set(list.dropLast(1))
        return last
    }

    fun clear() {
        if (list.isNotEmpty()) set(emptyList())
    }

    internal fun removeAll(ids: Set<Long>) {
        if (ids.isEmpty()) return
        set(list.filterNot { it.id in ids })
    }

    private fun set(next: List<Photo>) {
        list = next
        idSet = next.mapTo(HashSet(next.size)) { it.id }
        bytes = next.sumOf { it.sizeBytes }
    }
}

/**
 * Everything that happens after the system confirmed the move to trash, as a plain function so it
 * can be exercised with fake data. [submitted] is the snapshot that was sent to the system; items
 * marked while the dialog was open stay in the queue.
 */
fun DeleteQueue.settleConfirmed(
    submitted: List<Photo>,
    removeLocally: (Set<Long>) -> Unit,
    recordCleanedBytes: (Long) -> Unit,
): DeleteResult {
    if (submitted.isEmpty()) return DeleteResult(0, 0L)
    val ids = submitted.mapTo(HashSet(submitted.size)) { it.id }
    val bytes = submitted.sumOf { it.sizeBytes }
    removeLocally(ids)
    recordCleanedBytes(bytes)
    removeAll(ids)
    return DeleteResult(ids.size, bytes)
}

/**
 * Submits a [DeleteQueue] to the system. Create with [rememberDeleteCommitter].
 * [commit] raises the system confirmation; cancelling leaves the queue untouched.
 */
@Stable
class DeleteCommitter internal constructor(
    private val context: Context,
    private val queue: DeleteQueue,
    private val launch: (IntentSenderRequest) -> Unit,
    private val settle: (List<Photo>) -> Unit,
) {
    /** Items sent to the system and waiting for the user's answer. */
    private var inFlight: List<Photo> = emptyList()
    // Android 10 and below: items still to delete one by one (a RecoverableSecurityException pauses it).
    private var legacyRemaining: List<Photo> = emptyList()
    private var legacyDone: MutableList<Photo> = mutableListOf()

    fun commit() {
        val snapshot = queue.pending
        if (snapshot.isEmpty() || inFlight.isNotEmpty()) return
        val resolver = context.contentResolver
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> {
                val ok = runCatching {
                    val pi = MediaStore.createTrashRequest(resolver, snapshot.map { it.uri }, true)
                    inFlight = snapshot
                    launch(IntentSenderRequest.Builder(pi.intentSender).build())
                }.isSuccess
                if (!ok) inFlight = emptyList()
            }
            else -> {
                inFlight = snapshot
                legacyRemaining = snapshot
                legacyDone = mutableListOf()
                continueLegacy()
            }
        }
    }

    internal fun onSystemResult(resultCode: Int) {
        val submitted = inFlight
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            inFlight = emptyList()
            if (resultCode == Activity.RESULT_OK) settle(submitted)
        } else {
            // Result of a RecoverableSecurityException prompt: retry the same item once.
            if (resultCode == Activity.RESULT_OK) continueLegacy(retryFirst = true) else finishLegacy()
        }
    }

    private fun continueLegacy(retryFirst: Boolean = false) {
        val resolver = context.contentResolver
        var retry = retryFirst
        while (legacyRemaining.isNotEmpty()) {
            val p = legacyRemaining.first()
            val outcome = runCatching { resolver.delete(p.uri, null, null) }
            val e = outcome.exceptionOrNull()
            if (e == null) {
                legacyDone += p
                legacyRemaining = legacyRemaining.drop(1)
                retry = false
            } else if (!retry && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && e is RecoverableSecurityException) {
                runCatching { launch(IntentSenderRequest.Builder(e.userAction.actionIntent.intentSender).build()) }
                    .onFailure { finishLegacy() }
                return
            } else {
                // Cannot delete this one; skip it.
                legacyRemaining = legacyRemaining.drop(1)
                retry = false
            }
        }
        finishLegacy()
    }

    private fun finishLegacy() {
        val done = legacyDone.toList()
        inFlight = emptyList()
        legacyRemaining = emptyList()
        legacyDone = mutableListOf()
        if (done.isNotEmpty()) settle(done)
    }
}

/**
 * [commit][DeleteCommitter.commit] raises the system "move to recently deleted" confirmation for the
 * whole [queue]. When the user confirms: [library] drops the items from memory (no re-read),
 * [store] records the freed bytes (under [monthKey] like "2026-8" when given), the queue is cleared
 * of the submitted items, and [onResult] is called. Cancelling changes nothing.
 */
@Composable
fun rememberDeleteCommitter(
    queue: DeleteQueue,
    library: MediaLibrary,
    store: AtelierStore,
    monthKey: String? = null,
    onResult: (DeleteResult) -> Unit = {},
): DeleteCommitter {
    val context = LocalContext.current
    val currentMonthKey by rememberUpdatedState(monthKey)
    val currentOnResult by rememberUpdatedState(onResult)
    val holder = remember { arrayOfNulls<DeleteCommitter>(1) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { res ->
        holder[0]?.onSystemResult(res.resultCode)
    }
    return remember(queue, library, store) {
        DeleteCommitter(
            context = context,
            queue = queue,
            launch = { launcher.launch(it) },
            settle = { submitted ->
                val r = queue.settleConfirmed(
                    submitted = submitted,
                    removeLocally = library::removeLocally,
                    recordCleanedBytes = { store.recordCleanedBytes(it, currentMonthKey) },
                )
                currentOnResult(r)
            },
        ).also { holder[0] = it }
    }
}
