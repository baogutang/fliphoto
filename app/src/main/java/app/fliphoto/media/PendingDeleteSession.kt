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
}
