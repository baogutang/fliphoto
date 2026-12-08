package app.fliphoto.media

/** Tracks confirmations that happened during the library's one serialized read. */
internal class InFlightTrashFilter {
    private var committedDuringRead: MutableSet<Long>? = null

    fun beginRead() {
        committedDuringRead = HashSet()
    }

    fun onCommitted(ids: Set<Long>) {
        committedDuringRead?.addAll(ids)
    }

    fun <T> filter(items: List<T>, idOf: (T) -> Long): List<T> {
        val excluded = committedDuringRead ?: return items
        if (excluded.isEmpty()) return items
        return items.filterNot { idOf(it) in excluded }
    }

    fun endRead() {
        committedDuringRead = null
    }
}
