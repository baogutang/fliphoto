package app.fliphoto.data

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.stats.CleanedItem
import app.fliphoto.stats.CleanedMonth
import app.fliphoto.stats.CleanupHistoryKey
import app.fliphoto.stats.decodeCleanupHistoryState
import app.fliphoto.stats.encodeCleanupHistoryState
import app.fliphoto.stats.recordCleanedItems
import java.time.YearMonth
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * 100% local persistence for book covers, jewel spine colors, custom flipbooks,
 * day covers, month notes, cleaned month stamps and favorites.
 */
class AtelierStore(context: Context) {

    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences("fliphoto_atelier_v3", Context.MODE_PRIVATE)

    var soundEnabled by mutableStateOf(prefs.getBoolean("sound_enabled", true))
        private set

    var hapticsEnabled by mutableStateOf(prefs.getBoolean("haptics_enabled", true))
        private set

    var totalBytesCleaned by mutableLongStateOf(prefs.getLong("total_bytes_cleaned", 0L))
        private set

    private var cleanupState by mutableStateOf(decodeCleanupHistoryState(prefs.getString(CleanupHistoryKey, null)))

    internal val cleanupHistory: Map<YearMonth, CleanedMonth>
        get() = cleanupState.months

    internal val cleanupRecordedKeys: Set<String>
        get() = cleanupState.recordedKeys

    val favoriteIds = mutableStateMapOf<Long, Boolean>()
    val coverConfigs = mutableStateMapOf<String, BookCoverConfig>()
    val dayCovers = mutableStateMapOf<String, Long>()
    val monthNotes = mutableStateMapOf<String, String>()
    val cleanedMonths = mutableStateMapOf<String, Boolean>()
    val customBooks = mutableStateListOf<CustomBookRecord>()

    init {
        loadFavorites()
        loadCoverConfigs()
        loadDayCovers()
        loadMonthNotes()
        loadCleanedMonths()
        loadCustomBooks()
        // Left behind by the sticker lab of earlier versions (app-private, not the user's album).
        if (prefs.contains("stickers_json")) prefs.edit().remove("stickers_json").apply()
        File(context.applicationContext.filesDir, "stickers").let { if (it.exists()) it.deleteRecursively() }
    }

    fun toggleSound() {
        soundEnabled = !soundEnabled
        prefs.edit().putBoolean("sound_enabled", soundEnabled).apply()
    }

    fun toggleHaptics() {
        hapticsEnabled = !hapticsEnabled
        prefs.edit().putBoolean("haptics_enabled", hapticsEnabled).apply()
    }

    internal fun recordCleanup(photos: List<CleanedItem>, bytes: Long = photos.sumOf { it.sizeBytes.coerceAtLeast(0L) }) {
        if (photos.isEmpty()) return
        val delta = recordCleanedItems(cleanupState, photos)
        if (delta.addedCount == 0) return
        cleanupState = delta.state
        totalBytesCleaned += delta.addedBytes
        for (month in delta.addedMonths) cleanedMonths["${month.year}-${month.monthValue}"] = true
        prefs.edit()
            .putLong("total_bytes_cleaned", totalBytesCleaned)
            .putString(CleanupHistoryKey, encodeCleanupHistoryState(cleanupState))
            .putString("cleaned_months_json", JSONArray(cleanedMonths.keys.toList()).toString())
            .apply()
    }

    fun isMonthCleaned(year: Int, month: Int): Boolean = cleanedMonths["$year-$month"] == true

    fun isFavorite(photoId: Long): Boolean = favoriteIds[photoId] == true

    fun toggleFavorite(photoId: Long): Boolean {
        val next = !isFavorite(photoId)
        if (next) favoriteIds[photoId] = true else favoriteIds.remove(photoId)
        persistFavorites()
        return next
    }

    fun coverConfigFor(bookId: String, indexHint: Int = 0): BookCoverConfig {
        coverConfigs[bookId]?.let { return it }
        // Each book gets its own spine colour, in shelf order, until the user picks one.
        val paletteOrder = listOf(
            BookSpineColor.MEADOW,
            BookSpineColor.VERMILION,
            BookSpineColor.SAFFRON,
            BookSpineColor.COBALT,
            BookSpineColor.IRIS,
            BookSpineColor.TANGERINE,
            BookSpineColor.ROSE,
        )
        val spine = when {
            bookId == "special:onthisday" -> BookSpineColor.SAFFRON
            bookId == "special:favorites" -> BookSpineColor.ROSE
            bookId == "special:anthology" -> BookSpineColor.COBALT
            bookId.startsWith("custom:") -> {
                customBooks.firstOrNull { it.id == bookId }?.spineColor ?: BookSpineColor.IRIS
            }
            else -> paletteOrder[indexHint.mod(paletteOrder.size)]
        }
        return BookCoverConfig(
            spineColor = spine,
            layout = BookCoverLayout.DEPTH_MAGAZINE,
        )
    }

    fun saveCoverConfig(bookId: String, config: BookCoverConfig) {
        coverConfigs[bookId] = config
        persistCoverConfigs()
    }

    fun addCustomBook(title: String, photoIds: List<Long>, spineColor: BookSpineColor): CustomBookRecord {
        val rec = CustomBookRecord(
            id = "custom:${System.currentTimeMillis()}",
            // A blank title uses the current language when the book is displayed.
            title = title.takeUnless { it.isBlank() }.orEmpty(),
            photoIds = photoIds,
            spineColor = spineColor,
        )
        customBooks.add(0, rec)
        saveCoverConfig(rec.id, BookCoverConfig(spineColor = spineColor, layout = BookCoverLayout.DEPTH_MAGAZINE, customTitle = rec.title))
        persistCustomBooks()
        return rec
    }

    fun deleteCustomBook(id: String) {
        customBooks.removeAll { it.id == id }
        coverConfigs.remove(id)
        persistCustomBooks()
        persistCoverConfigs()
    }

    fun dayCoverKey(year: Int, month: Int, day: Int): String = "$year-$month-$day"
    fun dayCoverPhotoId(year: Int, month: Int, day: Int): Long? = dayCovers[dayCoverKey(year, month, day)]
    fun setDayCoverPhoto(year: Int, month: Int, day: Int, photoId: Long) {
        dayCovers[dayCoverKey(year, month, day)] = photoId
        persistDayCovers()
    }

    /** Back to the automatic choice for that day. */
    fun clearDayCoverPhoto(year: Int, month: Int, day: Int) {
        if (dayCovers.remove(dayCoverKey(year, month, day)) != null) persistDayCovers()
    }

    fun monthNoteKey(year: Int, month: Int): String = "$year-$month"
    fun monthNote(year: Int, month: Int): String = monthNotes[monthNoteKey(year, month)] ?: ""
    fun saveMonthNote(year: Int, month: Int, note: String) {
        val key = monthNoteKey(year, month)
        if (note.isBlank()) monthNotes.remove(key) else monthNotes[key] = note.trim()
        persistMonthNotes()
    }

    private fun loadFavorites() {
        val raw = prefs.getString("favorites_json", null) ?: return
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) favoriteIds[arr.getLong(i)] = true
        }
    }
    private fun persistFavorites() {
        val arr = JSONArray()
        favoriteIds.keys.forEach { arr.put(it) }
        prefs.edit().putString("favorites_json", arr.toString()).apply()
    }

    private fun loadCoverConfigs() {
        val raw = prefs.getString("covers_json", null) ?: return
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val item = obj.getJSONObject(k)
                coverConfigs[k] = BookCoverConfig(
                    spineColor = runCatching { BookSpineColor.valueOf(item.optString("spine")) }
                        .getOrDefault(BookSpineColor.SAFFRON),
                    layout = runCatching { BookCoverLayout.valueOf(item.optString("layout")) }
                        .getOrDefault(BookCoverLayout.DEPTH_MAGAZINE),
                    customPhotoId = if (item.has("photoId") && !item.isNull("photoId")) item.getLong("photoId") else null,
                    customTitle = item.optString("title", ""),
                )
            }
        }
    }
    private fun persistCoverConfigs() {
        val obj = JSONObject()
        for ((k, cfg) in coverConfigs) {
            obj.put(
                k,
                JSONObject().apply {
                    put("spine", cfg.spineColor.name)
                    put("layout", cfg.layout.name)
                    if (cfg.customPhotoId != null) put("photoId", cfg.customPhotoId)
                    put("title", cfg.customTitle)
                },
            )
        }
        prefs.edit().putString("covers_json", obj.toString()).apply()
    }

    private fun loadCustomBooks() {
        val raw = prefs.getString("custom_books_json", null) ?: return
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val idsArr = o.getJSONArray("ids")
                val ids = buildList {
                    for (j in 0 until idsArr.length()) add(idsArr.getLong(j))
                }
                if (ids.isNotEmpty()) {
                    customBooks += CustomBookRecord(
                        id = o.getString("id"),
                        title = o.getString("title"),
                        photoIds = ids,
                        spineColor = runCatching { BookSpineColor.valueOf(o.optString("spine")) }
                            .getOrDefault(BookSpineColor.IRIS),
                        createdAt = o.optLong("ts", 0L),
                    )
                }
            }
        }
    }
    private fun persistCustomBooks() {
        val arr = JSONArray()
        for (b in customBooks) {
            arr.put(
                JSONObject().apply {
                    put("id", b.id)
                    put("title", b.title)
                    put("spine", b.spineColor.name)
                    put("ts", b.createdAt)
                    put("ids", JSONArray(b.photoIds))
                },
            )
        }
        prefs.edit().putString("custom_books_json", arr.toString()).apply()
    }

    private fun loadDayCovers() {
        val raw = prefs.getString("day_covers_json", null) ?: return
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                dayCovers[k] = obj.getLong(k)
            }
        }
    }
    private fun persistDayCovers() {
        val obj = JSONObject()
        for ((k, v) in dayCovers) obj.put(k, v)
        prefs.edit().putString("day_covers_json", obj.toString()).apply()
    }

    private fun loadMonthNotes() {
        val raw = prefs.getString("month_notes_json", null) ?: return
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                monthNotes[k] = obj.getString(k)
            }
        }
    }
    private fun persistMonthNotes() {
        val obj = JSONObject()
        for ((k, v) in monthNotes) obj.put(k, v)
        prefs.edit().putString("month_notes_json", obj.toString()).apply()
    }

    private fun loadCleanedMonths() {
        val raw = prefs.getString("cleaned_months_json", null) ?: return
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) cleanedMonths[arr.getString(i)] = true
        }
    }
}
