package app.fliphoto.media

import android.app.Activity
import android.content.Context
import android.provider.MediaStore
import android.util.Log
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.R
import app.fliphoto.cleanup.CleanupSource
import app.fliphoto.cleanup.TrashBatchLimit
import app.fliphoto.cleanup.basketTotals
import app.fliphoto.cleanup.trashBatchCount
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.stats.CleanedItem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** What a confirmed commit achieved. */
data class DeleteResult(val count: Int, val bytes: Long)

/**
 * Photos marked for deletion but not yet submitted to the system.
 *
 * Marking is cheap and reversible. The active session is submitted through a
 * [DeleteCommitter]; the system shows its own confirmation and moves the items to
 * the "最近删除" (trash, recoverable for 30 days).
 */
@Stable
class DeleteQueue {
    private var session by mutableStateOf(PendingDeleteSession<Photo>())
    private val list get() = session.items
    private var idSet by mutableStateOf<Set<Long>>(emptySet())
    private var bytes by mutableStateOf(0L)
    private var sources by mutableStateOf<Map<Long, CleanupSource>>(emptyMap())
    private var settled by mutableStateOf<Set<Long>>(emptySet())

    /** In the order they were marked. */
    val pending: List<Photo> get() = list
    val pendingIds: Set<Long> get() = idSet
    val pendingBytes: Long get() = bytes
    val isEmpty: Boolean get() = list.isEmpty()

    /** The page a pending item was marked on (the first one, if it was marked twice). */
    fun sourceOf(id: Long): CleanupSource = sources[id] ?: CleanupSource.OneByOne

    /** Items that left the queue because the system moved them to Recently Deleted (not unmarked). */
    internal val settledIds: Set<Long> get() = settled

    fun enterSession(key: String): Int {
        val next = session.enter(key)
        if (next === session) return 0
        val restored = list.size
        session = next
        set(emptyList())
        return restored
    }

    internal fun pendingFor(key: String?): List<Photo> = session.pendingFor(key)

    internal fun retainInScope(key: String, scopeIds: Set<Long>, accessibleIds: Set<Long>): Int {
        if (session.key != key || list.isEmpty()) return 0
        val next = session.retainInScope(scopeIds, accessibleIds, Photo::id)
        val restored = list.size - next.items.size
        if (restored > 0) set(next.items)
        return restored
    }

    /** Drops pending items that are no longer in the library (deleted elsewhere, access withdrawn). */
    internal fun retainAccessible(ids: Set<Long>): Int {
        val gone = list.filter { it.id !in ids }
        if (gone.isEmpty()) return 0
        settled = settled + gone.map { it.id }
        set(list.filter { it.id in ids })
        return gone.size
    }

    fun mark(photo: Photo, source: CleanupSource = CleanupSource.OneByOne) {
        if (photo.id in idSet) return
        sources = sources + (photo.id to source)
        set(list + photo)
    }

    /** Marks every photo of [photos] not marked yet, in one change. */
    fun markAll(photos: List<Photo>, source: CleanupSource) {
        val seen = HashSet(idSet)
        val add = photos.filter { seen.add(it.id) }
        if (add.isEmpty()) return
        sources = sources + add.associate { it.id to source }
        set(list + add)
    }

    fun unmark(id: Long) {
        if (id !in idSet) return
        set(list.filterNot { it.id == id })
    }

    /** Takes [ids] out of the queue (the user changed their mind; nothing is deleted). */
    fun unmarkAll(ids: Set<Long>) {
        if (ids.isEmpty() || ids.none { it in idSet }) return
        set(list.filterNot { it.id in ids })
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
        settled = settled + ids
        set(list.filterNot { it.id in ids })
    }

    private fun set(next: List<Photo>) {
        session = session.copy(items = next)
        val ids = next.mapTo(HashSet(next.size)) { it.id }
        idSet = ids
        bytes = basketTotals(next.map { it.sizeBytes }).bytes
        if (sources.keys.any { it !in ids }) sources = sources.filterKeys { it in ids }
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
 * How the last [DeleteCommitter.commit] ended: [moved] items went to Recently Deleted, [left] are
 * still pending (the user declined a confirmation, or a request [failed]).
 */
@Immutable
data class CommitReport(val moved: Int, val movedBytes: Long, val left: Int, val failed: Boolean)

/** Sends the active session to the system in batches of at most 2,000 items. */
@Stable
class DeleteCommitter internal constructor(
    private val context: Context,
    private val scope: CoroutineScope,
    private val queue: DeleteQueue,
    private val launch: (IntentSenderRequest) -> Unit,
    private val readInFlight: () -> LongArray,
    private val writeInFlight: (LongArray) -> Unit,
    private val settle: (List<CleanedItem>) -> Unit,
) {
    private var remaining = emptyList<Photo>()
    private var sessionKey: String? = null
    private var beforeBatch: (suspend () -> Unit)? = null
    private var preparing = false
    private var onFinished: () -> Unit = {}
    private var movedCount = 0
    private var movedBytes = 0L

    /** A commit is under way (between the tap and the last system answer). */
    var running: Boolean by mutableStateOf(false)
        private set

    /** 1-based number of the system confirmation being shown, of [batchTotal]. */
    var batchIndex: Int by mutableIntStateOf(0)
        private set
    var batchTotal: Int by mutableIntStateOf(0)
        private set

    /** How the last commit ended; null while one runs or before the first. */
    var report: CommitReport? by mutableStateOf(null)
        private set

    /** Forgets how the last commit ended (a fresh visit to the review page). */
    fun clearReport() {
        if (!running) report = null
    }

    fun commit(session: String? = null, beforeBatch: (suspend () -> Unit)? = null, onFinished: () -> Unit = {}) {
        if (preparing || readInFlight().isNotEmpty()) return
        sessionKey = session
        remaining = queue.pendingFor(session)
        this.beforeBatch = beforeBatch
        this.onFinished = onFinished
        movedCount = 0
        movedBytes = 0L
        report = null
        batchIndex = 0
        batchTotal = trashBatchCount(remaining.size)
        running = remaining.isNotEmpty()
        prepareNext()
    }

    private fun prepareNext() {
        val prepare = beforeBatch
        if (prepare == null || remaining.isEmpty()) {
            launchNext()
            return
        }
        preparing = true
        scope.launch {
            try {
                prepare()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fail(R.string.cleanup_trash_access_failed, e)
                return@launch
            } finally {
                preparing = false
            }
            launchNext()
        }
    }

    private fun launchNext() {
        if (remaining.isNotEmpty()) {
            val pendingIds = queue.pendingFor(sessionKey).mapTo(HashSet()) { it.id }
            remaining = remaining.filter { it.id in pendingIds }
        }
        if (remaining.isEmpty()) {
            finish()
            return
        }
        val batch = remaining.take(TrashBatchLimit)
        remaining = remaining.drop(batch.size)
        // Items dropped before a batch (gone from the library) can shorten the run.
        batchTotal = batchIndex + trashBatchCount(remaining.size) + 1
        batchIndex += 1
        val request = try {
            MediaStore.createTrashRequest(context.contentResolver, batch.map { it.uri }, true)
        } catch (e: SecurityException) {
            fail(R.string.cleanup_trash_access_failed, e)
            return
        } catch (e: Exception) {
            fail(R.string.cleanup_trash_request_failed, e)
            return
        }
        val saved = LongArray(batch.size * 3)
        batch.forEachIndexed { index, photo ->
            saved[index * 3] = photo.id
            saved[index * 3 + 1] = photo.dateMillis
            saved[index * 3 + 2] = photo.sizeBytes
        }
        try {
            writeInFlight(saved)
            launch(IntentSenderRequest.Builder(request.intentSender).build())
        } catch (e: Exception) {
            fail(R.string.cleanup_trash_launch_failed, e)
        }
    }

    internal fun onSystemResult(resultCode: Int, launchFailed: Boolean) {
        val saved = readInFlight()
        writeInFlight(LongArray(0))
        if (saved.isEmpty()) return
        when {
            launchFailed -> fail(R.string.cleanup_trash_launch_failed)
            resultCode != Activity.RESULT_OK -> finish()
            else -> {
                val items = List(saved.size / 3) { i -> CleanedItem(saved[i * 3], saved[i * 3 + 1], saved[i * 3 + 2]) }
                movedCount += items.size
                movedBytes += items.sumOf { it.sizeBytes.coerceAtLeast(0L) }
                settle(items)
                prepareNext()
            }
        }
    }

    private fun finish() {
        remaining = emptyList()
        beforeBatch = null
        end(failed = false)
        val callback = onFinished
        onFinished = {}
        callback()
    }

    private fun fail(message: Int, error: Exception? = null) {
        if (error != null) Log.w("DeleteCommitter", "Trash confirmation failed", error)
        writeInFlight(LongArray(0))
        remaining = emptyList()
        beforeBatch = null
        onFinished = {}
        end(failed = true)
        Toast.makeText(context, message, Toast.LENGTH_LONG).show()
    }

    private fun end(failed: Boolean) {
        report = CommitReport(movedCount, movedBytes, queue.pendingFor(sessionKey).size, failed)
        running = false
    }
}

/** Keeps the system result alive at the app root, independently of the wheel's transitions. */
@Composable
fun rememberDeleteCommitter(
    queue: DeleteQueue,
    library: MediaLibrary,
    store: AtelierStore,
    onResult: (DeleteResult) -> Unit = {},
): DeleteCommitter {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var inFlight by rememberSaveable { mutableStateOf(LongArray(0)) }
    val currentOnResult by rememberUpdatedState(onResult)
    val holder = remember { arrayOfNulls<DeleteCommitter>(1) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { res ->
        val launchFailed = res.data?.hasExtra(
            ActivityResultContracts.StartIntentSenderForResult.EXTRA_SEND_INTENT_EXCEPTION,
        ) == true
        holder[0]?.onSystemResult(res.resultCode, launchFailed)
    }
    return remember(queue, library, store) {
        DeleteCommitter(
            context = context,
            scope = scope,
            queue = queue,
            launch = { launcher.launch(it) },
            readInFlight = { inFlight },
            writeInFlight = { inFlight = it },
            settle = { submitted ->
                val ids = submitted.mapTo(HashSet(submitted.size)) { it.id }
                val bytes = submitted.sumOf { it.sizeBytes }
                val result = queue.settleDeletion(ids, bytes, library::removeLocally) {
                    store.recordCleanup(submitted, bytes)
                }
                currentOnResult(result)
            },
        ).also { holder[0] = it }
    }
}
