package app.fliphoto.cleanup

import android.content.Context
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.data.Photo
import app.fliphoto.stats.cleanupMonth
import java.time.ZoneId

/**
 * How far the one-by-one wheel has got: the photos decided on it ([SeenLedger]), kept in the app's
 * own storage (ids only). Photos that left the library are dropped ([retain]).
 */
@Stable
internal class CleanupProgress(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("fliphoto_cleanup_progress", Context.MODE_PRIVATE)

    var ledger: SeenLedger by mutableStateOf(load())
        private set

    private fun load(): SeenLedger = SeenLedger(
        prefs.all.mapNotNull { (k, v) -> (v as? String)?.let { k to SeenLedger.decodeIds(it) } }
            .filter { it.second.isNotEmpty() }
            .toMap(),
    )

    fun record(key: String, photo: Photo) = update(key, photo) { k, m -> ledger.record(k, m, photo.id) }

    fun forget(key: String, photo: Photo) = update(key, photo) { k, m -> ledger.forget(k, m, photo.id) }

    private inline fun update(key: String, photo: Photo, change: (String, java.time.YearMonth) -> SeenLedger) {
        val month = cleanupMonth(photo.dateMillis, ZoneId.systemDefault())
        val next = change(key, month)
        if (next === ledger) return
        ledger = next
        val slot = SeenLedger.slot(key, month)
        val ids = next.entries[slot]
        prefs.edit().apply { if (ids == null) remove(slot) else putString(slot, SeenLedger.encodeIds(ids)) }.apply()
    }

    fun retain(ids: Set<Long>) {
        val next = ledger.retain(ids)
        if (next === ledger) return
        val before = ledger.entries
        ledger = next
        prefs.edit().apply {
            for (k in before.keys) {
                val v = next.entries[k]
                if (v == null) remove(k) else if (v.size != before[k]?.size) putString(k, SeenLedger.encodeIds(v))
            }
        }.apply()
    }
}
