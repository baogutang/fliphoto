package app.fliphoto.home

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.wheel.WheelItemPose
import app.fliphoto.wheel.WheelState

/**
 * Remembers which book the home wheel is on, by id, so coming back to the home screen (or the
 * book list changing underneath) lands on the same book. Hoist it above navigation.
 */
@Stable
class HomeWheelState(initialBookId: String? = null) {

    /** Id of the focused book. Updated once per detent; null until the wheel first shows. */
    var selectedBookId: String? by mutableStateOf(initialBookId)

    /** The live wheel while [HomeWheelScreen] is shown (for transitions); null otherwise. */
    var wheel: WheelState? = null
        internal set

    /** Current on-screen pose of the book with [bookId] (root coordinates), if it is on the wheel. */
    fun bookPoseInRoot(books: List<BookCollection>, bookId: String): WheelItemPose? {
        val index = books.indexOfFirst { it.id == bookId }
        if (index < 0) return null
        return wheel?.itemPoseInRoot(index)
    }

    /** Current bounds (root coordinates, scaled, unrotated) of the book with [bookId]. */
    fun bookBoundsInRoot(books: List<BookCollection>, bookId: String): Rect? =
        bookPoseInRoot(books, bookId)?.bounds

    companion object {
        val Saver: Saver<HomeWheelState, String> = Saver(
            save = { it.selectedBookId ?: "" },
            restore = { HomeWheelState(it.ifEmpty { null }) },
        )

        /** Index to show for [bookId]; falls back to the newest year book, then the first book. */
        fun indexFor(books: List<BookCollection>, bookId: String?): Int {
            if (books.isEmpty()) return 0
            if (bookId != null) {
                val i = books.indexOfFirst { it.id == bookId }
                if (i >= 0) return i
            }
            val newestYear = books.withIndex()
                .filter { it.value.kind == BookKind.YEAR && it.value.year != null }
                .maxByOrNull { it.value.year!! }
            return newestYear?.index ?: 0
        }
    }
}

@Composable
fun rememberHomeWheelState(initialBookId: String? = null): HomeWheelState =
    rememberSaveable(saver = HomeWheelState.Saver) { HomeWheelState(initialBookId) }
