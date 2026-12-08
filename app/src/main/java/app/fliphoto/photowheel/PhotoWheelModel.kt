package app.fliphoto.photowheel

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.data.Photo
import app.fliphoto.media.SimilarGroup
import java.util.Calendar
import java.util.IdentityHashMap
import java.util.Locale
import kotlin.math.roundToInt

/**
 * What one photo wheel shows.
 *
 * @param items the range of this wheel (a whole book, or one month). Any order.
 * @param startPhotoId the photo selected on entry (the first photo of the day that was tapped);
 *   null = the first one in the current order.
 * @param scopeTitle text of the back pill, e.g. "2026" or "八月".
 */
@Immutable
data class PhotoWheelRequest(
    val items: List<Photo>,
    val startPhotoId: Long?,
    val scopeTitle: String,
)

/** Order of the cards along the wheel (top to bottom). */
enum class PhotoWheelOrder { NewestFirst, OldestFirst }

/**
 * One card on the wheel and everything its card and label show, worked out once per list change
 * (never while the wheel turns).
 */
@Immutable
internal data class WheelEntry(
    val photo: Photo,
    /** "8.22" */
    val dateText: String,
    /** "1.8 MB" */
    val sizeText: String,
    /** "0:17" for videos, null for stills. */
    val durationText: String?,
    val year: Int,
    val month: Int,
    val day: Int,
    /** This photo is its day's automatic calendar cover (used when the day has no chosen cover). */
    val autoCover: Boolean,
    /** N ≥ 2 on the first visible photo of a group of N similar photos, else 0. */
    val similarCount: Int,
    /** The sharpest photo of a similar group (gets the star). */
    val isBest: Boolean,
) {
    val id: Long get() = photo.id
    val secondLine: String get() = if (similarCount >= 2) "$similarCount 张相似" else sizeText
}

private class PhotoFacts(
    val year: Int,
    val month: Int,
    val day: Int,
    val dateText: String,
    val sizeText: String,
    val durationText: String?,
)

/**
 * The list behind the wheel: the request's photos in the chosen order, similar photos next to
 * each other, photos waiting in the delete queue left out.
 *
 * All changes go through the methods here and produce a new [entries] list; the screen keeps the
 * wheel position in step with them.
 */
@Stable
internal class PhotoWheelModel(items: List<Photo>, hidden: Set<Long>) {

    var source: List<Photo> = items
        private set
    private var facts: HashMap<Long, PhotoFacts> = computeFacts(items)
    private var autoCovers: Set<Long> = computeAutoCovers(items, facts)

    var order: PhotoWheelOrder by mutableStateOf(PhotoWheelOrder.NewestFirst)
        private set

    private var groupById: Map<Long, SimilarGroup> = emptyMap()

    /** Number of similar groups known (diagnostics). */
    var groupCount: Int = 0
        private set

    /** Photos left out of the wheel (marked for deletion). */
    var hidden: Set<Long> = hidden
        private set

    private var indexById = HashMap<Long, Int>()

    /**
     * Every photo of the source in wheel order, hidden ones included, and each one's place in it.
     * Hiding does not change this order, so a delete / undo only takes out / puts back one entry.
     */
    private var ordered: List<Photo> = emptyList()
    private var rank = HashMap<Long, Int>()

    var entries: List<WheelEntry> by mutableStateOf(run { reorder(); buildVisible() })
        private set

    fun indexOf(id: Long?): Int = if (id == null) -1 else indexById[id] ?: -1

    fun replaceSource(items: List<Photo>) {
        if (items === source) return
        source = items
        facts = computeFacts(items)
        autoCovers = computeAutoCovers(items, facts)
        rebuild()
    }

    fun changeOrder(next: PhotoWheelOrder) {
        if (next == order) return
        order = next
        rebuild()
    }

    fun applyGroups(groups: List<SimilarGroup>) {
        val map = HashMap<Long, SimilarGroup>()
        for (g in groups) for (id in g.ids) map[id] = g
        groupById = map
        groupCount = groups.size
        rebuild()
    }

    /** Takes one photo off the wheel (no re-sort: the others keep their order). */
    fun hide(id: Long) {
        if (id in hidden) return
        hidden = hidden + id
        val k = indexById[id] ?: return
        val next = ArrayList<WheelEntry>(entries)
        next.removeAt(k)
        indexById.remove(id)
        for (j in k until next.size) indexById[next[j].id] = j
        groupById[id]?.let { relabel(next, it) }
        entries = next
    }

    fun hideAll(ids: Set<Long>) {
        val add = ids - hidden
        if (add.isEmpty()) return
        if (add.size <= 4) {
            for (id in add) hide(id)
            return
        }
        hidden = hidden + add
        entries = buildVisible()
    }

    /** Puts one photo back at its place in the order. */
    fun unhide(id: Long) {
        if (id !in hidden) return
        hidden = hidden - id
        val r = rank[id] ?: return
        val photo = ordered[r]
        val cur = entries
        // First visible entry that comes after it.
        var lo = 0
        var hi = cur.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if ((rank[cur[mid].id] ?: Int.MAX_VALUE) < r) lo = mid + 1 else hi = mid
        }
        val next = ArrayList<WheelEntry>(cur.size + 1)
        next.addAll(cur.subList(0, lo))
        next.add(entryOf(photo, 0, false))
        next.addAll(cur.subList(lo, cur.size))
        for (j in lo until next.size) indexById[next[j].id] = j
        groupById[id]?.let { relabel(next, it) }
        entries = next
    }

    private fun rebuild() {
        reorder()
        entries = buildVisible()
    }

    /** "N 张相似" on the first visible member of [g], the star on its best one (N ≥ 2). */
    private fun relabel(list: MutableList<WheelEntry>, g: SimilarGroup) {
        val at = g.ids.mapNotNull { indexById[it] }.sorted()
        val n = at.size
        at.forEachIndexed { r, i ->
            val e = list[i]
            val count = if (n >= 2 && r == 0) n else 0
            val best = n >= 2 && g.bestId == e.id
            if (e.similarCount != count || e.isBest != best) list[i] = e.copy(similarCount = count, isBest = best)
        }
    }

    private fun entryOf(p: Photo, similarCount: Int, isBest: Boolean): WheelEntry {
        val f = facts[p.id] ?: factsOf(p, Calendar.getInstance())
        return WheelEntry(
            photo = p,
            dateText = f.dateText,
            sizeText = f.sizeText,
            durationText = f.durationText,
            year = f.year,
            month = f.month,
            day = f.day,
            autoCover = p.id in autoCovers,
            similarCount = similarCount,
            isBest = isBest,
        )
    }

    private fun reorder() {
        val cmp: Comparator<Photo> = if (order == PhotoWheelOrder.NewestFirst) {
            compareByDescending<Photo> { it.dateMillis }.thenByDescending { it.id }
        } else {
            compareBy<Photo> { it.dateMillis }.thenBy { it.id }
        }
        val sorted = source.sortedWith(cmp)
        val all: List<Photo> = if (groupById.isEmpty()) {
            sorted
        } else {
            // Similar shots are close in time anyway; pull each group together at the place of
            // its first member in this order, keeping the group's own members in this order.
            val rank = HashMap<Long, Int>(sorted.size * 2)
            sorted.forEachIndexed { i, p -> rank[p.id] = i }
            val byId = HashMap<Long, Photo>(sorted.size * 2)
            for (p in sorted) byId[p.id] = p
            val placed = HashSet<Long>(sorted.size * 2)
            val out = ArrayList<Photo>(sorted.size)
            for (p in sorted) {
                if (p.id in placed) continue
                val g = groupById[p.id]
                if (g == null) {
                    placed += p.id
                    out += p
                } else {
                    val members = g.ids.mapNotNull { byId[it] }.sortedBy { rank[it.id] ?: Int.MAX_VALUE }
                    for (m in members) if (placed.add(m.id)) out += m
                    if (placed.add(p.id)) out += p
                }
            }
            out
        }
        val r = HashMap<Long, Int>(all.size * 2)
        all.forEachIndexed { i, p -> r[p.id] = i }
        ordered = all
        rank = r
    }

    private fun buildVisible(): List<WheelEntry> {
        val visible = if (hidden.isEmpty()) ordered else ordered.filter { it.id !in hidden }

        // How many members of each group are still on the wheel.
        val visibleInGroup = IdentityHashMap<SimilarGroup, Int>()
        if (groupById.isNotEmpty()) {
            for (p in visible) groupById[p.id]?.let { visibleInGroup[it] = (visibleInGroup[it] ?: 0) + 1 }
        }
        val labelled = IdentityHashMap<SimilarGroup, Boolean>()
        val index = HashMap<Long, Int>(visible.size * 2)
        val result = ArrayList<WheelEntry>(visible.size)
        for ((i, p) in visible.withIndex()) {
            val g = groupById[p.id]
            val n = if (g != null) visibleInGroup[g] ?: 0 else 0
            val first = g != null && n >= 2 && labelled.put(g, true) == null
            result += entryOf(p, if (first) n else 0, g != null && n >= 2 && g.bestId == p.id)
            index[p.id] = i
        }
        indexById = index
        return result
    }
}

private fun computeFacts(items: List<Photo>): HashMap<Long, PhotoFacts> {
    val cal = Calendar.getInstance()
    val out = HashMap<Long, PhotoFacts>(items.size * 2)
    for (p in items) out[p.id] = factsOf(p, cal)
    return out
}

private fun factsOf(p: Photo, cal: Calendar): PhotoFacts {
    cal.timeInMillis = p.dateMillis
    val y = cal.get(Calendar.YEAR)
    val m = cal.get(Calendar.MONTH) + 1
    val d = cal.get(Calendar.DAY_OF_MONTH)
    return PhotoFacts(
        year = y,
        month = m,
        day = d,
        dateText = "$m.$d",
        sizeText = compactBytes(p.sizeBytes),
        durationText = if (p.isVideo) clockText(p.durationMs / 1000L) else null,
    )
}

/**
 * The automatic cover of each day, as the calendar picks it when the user chose none: the first
 * photo of the day that is not a screenshot, otherwise the first photo.
 */
private fun computeAutoCovers(items: List<Photo>, facts: Map<Long, PhotoFacts>): Set<Long> {
    val best = HashMap<Int, Photo>()
    val bestIsShot = HashMap<Int, Boolean>()
    for (p in items) {
        val f = facts[p.id] ?: continue
        val key = f.year * 10000 + f.month * 100 + f.day
        val cur = best[key]
        val shot = p.isScreenshot
        val better = when {
            cur == null -> true
            bestIsShot[key] == true && !shot -> true
            bestIsShot[key] == false && shot -> false
            else -> p.dateMillis < cur.dateMillis || (p.dateMillis == cur.dateMillis && p.id < cur.id)
        }
        if (better) {
            best[key] = p
            bestIsShot[key] = shot
        }
    }
    return best.values.mapTo(HashSet()) { it.id }
}

/** "540 KB", "1.8 MB", "101 MB", "2.3 GB". */
internal fun compactBytes(bytes: Long): String {
    if (bytes <= 0L) return "0 KB"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return if (kb < 10.0) String.format(Locale.US, "%.1f KB", kb) else "${kb.roundToInt()} KB"
    val mb = kb / 1024.0
    if (mb < 1024.0) return if (mb < 10.0) String.format(Locale.US, "%.1f MB", mb) else "${mb.roundToInt()} MB"
    return String.format(Locale.US, "%.1f GB", mb / 1024.0)
}

/** "0:17", "12:05", "1:02:03". */
internal fun clockText(seconds: Long): String {
    val s = seconds.coerceAtLeast(0L)
    val h = s / 3600
    val m = (s % 3600) / 60
    val sec = (s % 60).toString().padStart(2, '0')
    return if (h > 0) "$h:${m.toString().padStart(2, '0')}:$sec" else "$m:$sec"
}
