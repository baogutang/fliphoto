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

    private val appContext = context.applicationContext
    private val prefs: SharedPreferences =
        appContext.getSharedPreferences(AtelierPrefs.NAME, Context.MODE_PRIVATE)

    /** Home-screen widgets show covers, spines, day covers, notes, custom books and favourites. */
    private fun widgetsChanged() = app.fliphoto.widget.WidgetHub.onAppDataChanged(appContext)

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

    /** The photo wheel's "swipe left / right" tip has done its job (the user acted once). */
    var wheelTipSeen by mutableStateOf(prefs.getBoolean("cleanup_wheel_tip_seen", false))
        private set

    /** The "marking is not deleting yet" tip has been shown (on the first mark). */
    var markTipSeen by mutableStateOf(prefs.getBoolean("cleanup_mark_tip_seen", false))
        private set

    fun setWheelTipSeen() {
        if (wheelTipSeen) return
        wheelTipSeen = true
        prefs.edit().putBoolean("cleanup_wheel_tip_seen", true).apply()
    }

    fun setMarkTipSeen() {
        if (markTipSeen) return
        markTipSeen = true
        prefs.edit().putBoolean("cleanup_mark_tip_seen", true).apply()
    }

    /** Zoom level of the photo grid (an L-number of `GridZoom`: 0 = largest photos), kept between visits. */
    var gridZoomLevel by mutableStateOf(prefs.getInt("grid_zoom_level", 3))
        private set

    fun saveGridZoomLevel(level: Int) {
        if (level == gridZoomLevel) return
        gridZoomLevel = level
        prefs.edit().putInt("grid_zoom_level", level).apply()
    }

    /** Photos the user picked as a day cover or as a book cover. */
    fun chosenCoverIds(): Set<Long> {
        val out = HashSet<Long>(dayCovers.values)
        for (config in coverConfigs.values) config.customPhotoId?.let(out::add)
        return out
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
        val spine = defaultSpineColor(bookId, indexHint) { id -> customBooks.firstOrNull { it.id == id }?.spineColor }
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
        for (id in AtelierPrefs.longSet(prefs.getString("favorites_json", null))) favoriteIds[id] = true
    }
    private fun persistFavorites() {
        val arr = JSONArray()
        favoriteIds.keys.forEach { arr.put(it) }
        prefs.edit().putString("favorites_json", arr.toString()).apply()
        widgetsChanged()
    }

    private fun loadCoverConfigs() {
        coverConfigs.putAll(AtelierPrefs.coverConfigs(prefs.getString("covers_json", null)))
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
        widgetsChanged()
    }

    private fun loadCustomBooks() {
        customBooks += AtelierPrefs.customBooks(prefs.getString("custom_books_json", null))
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
        widgetsChanged()
    }

    private fun loadDayCovers() {
        dayCovers.putAll(AtelierPrefs.longMap(prefs.getString("day_covers_json", null)))
    }
    private fun persistDayCovers() {
        val obj = JSONObject()
        for ((k, v) in dayCovers) obj.put(k, v)
        prefs.edit().putString("day_covers_json", obj.toString()).apply()
        widgetsChanged()
    }

    private fun loadMonthNotes() {
        monthNotes.putAll(AtelierPrefs.stringMap(prefs.getString("month_notes_json", null)))
    }
    private fun persistMonthNotes() {
        val obj = JSONObject()
        for ((k, v) in monthNotes) obj.put(k, v)
        prefs.edit().putString("month_notes_json", obj.toString()).apply()
        widgetsChanged()
    }

    private fun loadCleanedMonths() {
        val raw = prefs.getString("cleaned_months_json", null) ?: return
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) cleanedMonths[arr.getString(i)] = true
        }
    }
}

/**
 * Default spine colour of a book the user has not dressed: special books have their own, custom
 * books keep the colour picked when they were made, year books take the palette in shelf order.
 */
internal fun defaultSpineColor(bookId: String, indexHint: Int, customSpine: (String) -> BookSpineColor?): BookSpineColor {
    val paletteOrder = listOf(
        BookSpineColor.MEADOW,
        BookSpineColor.VERMILION,
        BookSpineColor.SAFFRON,
        BookSpineColor.COBALT,
        BookSpineColor.IRIS,
        BookSpineColor.TANGERINE,
        BookSpineColor.ROSE,
    )
    return when {
        bookId == "special:onthisday" -> BookSpineColor.SAFFRON
        bookId == "special:favorites" -> BookSpineColor.ROSE
        bookId == "special:anthology" -> BookSpineColor.COBALT
        bookId.startsWith("custom:") -> customSpine(bookId) ?: BookSpineColor.IRIS
        else -> paletteOrder[indexHint.mod(paletteOrder.size)]
    }
}

/**
 * Parsers for the store's preferences, shared with readers that must not build the Compose-state
 * store (the home-screen widgets read them from a broadcast).
 */
internal object AtelierPrefs {
    const val NAME = "fliphoto_atelier_v3"

    fun coverConfigs(raw: String?): Map<String, BookCoverConfig> {
        if (raw == null) return emptyMap()
        val out = HashMap<String, BookCoverConfig>()
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val item = obj.getJSONObject(k)
                out[k] = BookCoverConfig(
                    spineColor = runCatching { BookSpineColor.valueOf(item.optString("spine")) }
                        .getOrDefault(BookSpineColor.SAFFRON),
                    layout = runCatching { BookCoverLayout.valueOf(item.optString("layout")) }
                        .getOrDefault(BookCoverLayout.DEPTH_MAGAZINE),
                    customPhotoId = if (item.has("photoId") && !item.isNull("photoId")) item.getLong("photoId") else null,
                    customTitle = item.optString("title", ""),
                )
            }
        }
        return out
    }

    fun customBooks(raw: String?): List<CustomBookRecord> {
        if (raw == null) return emptyList()
        val out = ArrayList<CustomBookRecord>()
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val idsArr = o.getJSONArray("ids")
                val ids = buildList {
                    for (j in 0 until idsArr.length()) add(idsArr.getLong(j))
                }
                if (ids.isNotEmpty()) {
                    out += CustomBookRecord(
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
        return out
    }

    fun longMap(raw: String?): Map<String, Long> {
        if (raw == null) return emptyMap()
        val out = HashMap<String, Long>()
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                out[k] = obj.getLong(k)
            }
        }
        return out
    }

    fun stringMap(raw: String?): Map<String, String> {
        if (raw == null) return emptyMap()
        val out = HashMap<String, String>()
        runCatching {
            val obj = JSONObject(raw)
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                out[k] = obj.getString(k)
            }
        }
        return out
    }

    fun longSet(raw: String?): Set<Long> {
        if (raw == null) return emptySet()
        val out = HashSet<Long>()
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) out += arr.getLong(i)
        }
        return out
    }
}
