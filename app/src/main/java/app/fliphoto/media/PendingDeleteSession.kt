package app.fliphoto.media

/** A wheel keeps its marks on re-entry and releases them on a change of scope. */
internal data class PendingDeleteSession<T>(
    val key: String? = null,
    val items: List<T> = emptyList(),
) {
    fun enter(key: String): PendingDeleteSession<T> =
        if (this.key == key) this else PendingDeleteSession(key)

    fun pendingFor(key: String?): List<T> =
        if (this.key == key) items else emptyList()

    fun retainInScope(scopeIds: Set<Long>, accessibleIds: Set<Long>, idOf: (T) -> Long): PendingDeleteSession<T> {
        val retained = items.filter {
            val id = idOf(it)
            id in scopeIds && id in accessibleIds
        }
        return if (retained.size == items.size) this else copy(items = retained)
    }
}
