package app.fliphoto.media

import android.app.Activity
import android.content.Context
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.stats.CleanedItem

/** What a confirmed commit achieved. */
data class DeleteResult(val count: Int, val bytes: Long)

/**
 * Photos marked for deletion but not yet submitted to the system.
 *
 * Marking is cheap and reversible. The whole queue is submitted at once through a
 * [DeleteCommitter]; the system shows its own confirmation and moves the items to
 * the "最近删除" (trash, recoverable for 30 days).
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
    return settleDeletion(ids, bytes, removeLocally) { recordCleanedBytes(bytes) }
}

private inline fun DeleteQueue.settleDeletion(
    ids: Set<Long>,
    bytes: Long,
    removeLocally: (Set<Long>) -> Unit,
    record: () -> Unit,
): DeleteResult {
    if (ids.isEmpty()) return DeleteResult(0, 0L)
    removeLocally(ids)
    record()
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
    private val readInFlight: () -> LongArray,
    private val writeInFlight: (LongArray) -> Unit,
    private val settle: (List<CleanedItem>) -> Unit,
) {
    /**
     * The only way the app removes a photo: [MediaStore.createTrashRequest] moves the queue to the
     * system's "最近删除" (recoverable for 30 days), after the system's own confirmation. Nothing is
     * deleted permanently, and nothing happens without that confirmation.
     */
    fun commit() {
        val snapshot = queue.pending
        if (snapshot.isEmpty() || readInFlight().isNotEmpty()) return
        val ok = runCatching {
            val pi = MediaStore.createTrashRequest(context.contentResolver, snapshot.map { it.uri }, true)
            val saved = LongArray(snapshot.size * 3)
            snapshot.forEachIndexed { index, photo ->
                saved[index * 3] = photo.id
                saved[index * 3 + 1] = photo.dateMillis
                saved[index * 3 + 2] = photo.sizeBytes
            }
            writeInFlight(saved)
            launch(IntentSenderRequest.Builder(pi.intentSender).build())
        }.isSuccess
        if (!ok) writeInFlight(LongArray(0))
    }

    internal fun onSystemResult(resultCode: Int) {
        val saved = readInFlight()
        writeInFlight(LongArray(0))
        if (resultCode != Activity.RESULT_OK || saved.isEmpty()) return
        settle(List(saved.size / 3) { i -> CleanedItem(saved[i * 3], saved[i * 3 + 1], saved[i * 3 + 2]) })
    }
}

/**
 * [commit][DeleteCommitter.commit] raises the system "move to recently deleted" confirmation for the
 * whole [queue]. When the user confirms: [library] drops the items from memory (no re-read),
 * [store] records the freed bytes and counts by capture month, the queue is cleared
 * of the submitted items, and [onResult] is called. Cancelling changes nothing.
 */
@Composable
fun rememberDeleteCommitter(
    queue: DeleteQueue,
    library: MediaLibrary,
    store: AtelierStore,
    onResult: (DeleteResult) -> Unit = {},
): DeleteCommitter {
    val context = LocalContext.current
    var inFlight by rememberSaveable { mutableStateOf(LongArray(0)) }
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
            readInFlight = { inFlight },
            writeInFlight = { inFlight = it },
            settle = { submitted ->
                val ids = submitted.mapTo(HashSet(submitted.size)) { it.id }
                val bytes = submitted.sumOf { it.sizeBytes }
                currentOnResult(queue.settleDeletion(ids, bytes, library::removeLocally) {
                    store.recordCleanup(submitted, bytes)
                })
            },
        ).also { holder[0] = it }
    }
}
