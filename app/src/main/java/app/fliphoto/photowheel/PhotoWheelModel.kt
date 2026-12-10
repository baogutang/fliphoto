package app.fliphoto.photowheel

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.cleanup.isCleanupScreenshot
import app.fliphoto.cleanup.recommendationScore
import app.fliphoto.cleanup.recommendedOrder
import app.fliphoto.data.Photo
import app.fliphoto.media.SimilarGroup
import app.fliphoto.stage.LocalizedFormats
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.util.Calendar
import java.util.IdentityHashMap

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
    val similarGroups: List<SimilarGroup>? = null,
)

/** Order of the cards along the wheel (top to bottom). */
enum class PhotoWheelOrder { Date, Size, Recommended }

/**
 * What a wheel is for. [View]: looking at photos (a day of the calendar): no 留着 / 待删, no swipe
 * to pick, no cleanup tips, no "推荐" order. [Clean]: the one-by-one cleanup with all of those.
 * Both start by date.
 */
enum class WheelMode {
    View,
    Clean;

    /** Swipes, the 留着 / 待删 buttons, the comparison and the tips. */
    val decides: Boolean get() = this == Clean

    /** The orders the sort menu offers. */
    val orders: List<PhotoWheelOrder>
        get() = if (decides) PhotoWheelOrder.entries else PhotoWheelOrder.entries - PhotoWheelOrder.Recommended

    val defaultOrder: PhotoWheelOrder get() = PhotoWheelOrder.Date
}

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
    /** Visible members of this photo's similar group. */
    val similarCount: Int,
    val groupLead: Boolean,
    /** The sharpest photo of a similar group (gets the star). */
    val isBest: Boolean,
) {
    val id: Long get() = photo.id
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
 * The request's photos in the chosen order, with queued photos left out.
 *
 * All changes go through the methods here and produce a new [entries] list; the screen keeps the
 * wheel position in step with them.
 */
@Stable
internal class PhotoWheelModel private constructor(
    items: List<Photo>,
    hidden: Set<Long>,
    groups: List<SimilarGroup>?,
    private val formats: LocalizedFormats,
    order: PhotoWheelOrder,
    cachedFacts: Map<Long, PhotoFacts>?,
    cachedCovers: Set<Long>?,
) {
    constructor(formats: LocalizedFormats) :
        this(emptyList(), emptySet(), null, formats, PhotoWheelOrder.Recommended, null, null)

    var source: List<Photo> = items
        private set
    private var facts = cachedFacts ?: computeFacts(items, formats)
    private var autoCovers = cachedCovers ?: computeAutoCovers(items, facts)

    private var groupById = groups.orEmpty().indexByMember()

    /** Number of similar groups known (diagnostics). */
    var groupCount: Int = groups.orEmpty().size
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

    var entries: List<WheelEntry> by mutableStateOf(run {
        reorder(order)
        buildVisible()
    })
        private set

    fun comparisonOf(id: Long): Triple<Photo, Photo, SimilarGroup>? {
        val group = groupById[id] ?: return null
        val photo = entries.getOrNull(indexOf(id))?.photo ?: return null
        val other = sequenceOf(group.bestId).plus(group.ids.asSequence())
            .filter { it != id }
            .firstNotNullOfOrNull { entries.getOrNull(indexOf(it))?.photo } ?: return null
        return Triple(photo, other, group)
    }

    fun indexOf(id: Long?): Int = if (id == null) -1 else indexById[id] ?: -1

    suspend fun prepare(
        items: List<Photo>,
        pendingIds: Set<Long>,
        groups: List<SimilarGroup>?,
        order: PhotoWheelOrder,
    ): PhotoWheelModel {
        // The maps are populated at construction and can be shared by orders of the same source.
        val knownFacts = facts.takeIf { items === source }
        val knownCovers = autoCovers.takeIf { items === source }
        return withContext(Dispatchers.Default) {
            PhotoWheelModel(items, pendingIds, groups, formats, order, knownFacts, knownCovers)
        }
    }

    /** Installs a model built off the main thread, reconciling marks made during the build. */
    fun applyPrepared(prepared: PhotoWheelModel, pendingIds: Set<Long>) {
        if (prepared.hidden != pendingIds) {
            val restore = prepared.hidden - pendingIds
            val hide = pendingIds - prepared.hidden
            if (restore.size + hide.size <= 4) {
                restore.forEach(prepared::unhide)
                hide.forEach(prepared::hide)
            } else {
                prepared.hidden = pendingIds
                prepared.entries = prepared.buildVisible()
            }
        }
        source = prepared.source
        facts = prepared.facts
        autoCovers = prepared.autoCovers
        groupById = prepared.groupById
        groupCount = prepared.groupCount
        hidden = prepared.hidden
        ordered = prepared.ordered
        rank = prepared.rank
        indexById = prepared.indexById
        entries = prepared.entries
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

    /** Puts photos back (marks taken back elsewhere, e.g. on the review page). */
    fun unhideAll(ids: Set<Long>) {
        val back = ids.filterTo(HashSet()) { it in hidden }
        if (back.isEmpty()) return
        if (back.size <= 4) {
            for (id in back) unhide(id)
            return
        }
        hidden = hidden - back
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

    /** Refreshes the group action and best marker when a photo is marked or restored. */
    private fun relabel(list: MutableList<WheelEntry>, g: SimilarGroup) {
        val at = g.ids.mapNotNull { indexById[it] }.sorted()
        val n = at.size
        at.forEachIndexed { position, i ->
            val e = list[i]
            val count = if (n >= 2) n else 0
            val best = n >= 2 && g.bestId == e.id
            val lead = n >= 2 && position == 0
            if (e.similarCount != count || e.isBest != best || e.groupLead != lead) {
                list[i] = e.copy(similarCount = count, groupLead = lead, isBest = best)
            }
        }
    }

    private fun entryOf(p: Photo, similarCount: Int, isBest: Boolean, groupLead: Boolean = false): WheelEntry {
        val f = facts[p.id] ?: factsOf(p, Calendar.getInstance(), formats)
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
            groupLead = groupLead,
            isBest = isBest,
        )
    }

    private fun reorder(order: PhotoWheelOrder) {
        val date = compareByDescending<Photo> { it.dateMillis }.thenByDescending { it.id }
        val comparator = when (order) {
            PhotoWheelOrder.Date -> date
            PhotoWheelOrder.Size -> compareByDescending<Photo> { it.sizeBytes }.then(date)
            PhotoWheelOrder.Recommended -> null
        }
        val all = if (comparator != null) {
            source.sortedWith(comparator)
        } else {
            // Similar photos stay together, best shot first (recommendedOrder).
            recommendedOrder(
                source,
                idOf = { it.id },
                groupOf = groupById::get,
                score = { p ->
                    val group = groupById[p.id]
                    recommendationScore(
                        group != null && group.bestId != p.id,
                        p.isCleanupScreenshot, p.isVideo, p.durationMs, p.sizeBytes,
                    )
                },
                newerFirst = date,
            )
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
        val marked = IdentityHashMap<SimilarGroup, Boolean>()
        val index = HashMap<Long, Int>(visible.size * 2)
        val result = ArrayList<WheelEntry>(visible.size)
        for ((i, p) in visible.withIndex()) {
            val g = groupById[p.id]
            val n = if (g != null) visibleInGroup[g] ?: 0 else 0
            if (g != null && n >= 2) {
                val lead = marked.put(g, true) == null
                result += entryOf(p, n, g.bestId == p.id, lead)
            } else {
                result += entryOf(p, 0, false)
            }
            index[p.id] = i
        }
        indexById = index
        return result
    }
}

private fun List<SimilarGroup>.indexByMember(): Map<Long, SimilarGroup> = buildMap {
    for (group in this@indexByMember) for (id in group.ids) put(id, group)
}

private fun computeFacts(items: List<Photo>, formats: LocalizedFormats): HashMap<Long, PhotoFacts> {
    val cal = Calendar.getInstance()
    val out = HashMap<Long, PhotoFacts>(items.size * 2)
    for (p in items) out[p.id] = factsOf(p, cal, formats)
    return out
}

private fun factsOf(p: Photo, cal: Calendar, formats: LocalizedFormats): PhotoFacts {
    cal.timeInMillis = p.dateMillis
    val y = cal.get(Calendar.YEAR)
    val m = cal.get(Calendar.MONTH) + 1
    val d = cal.get(Calendar.DAY_OF_MONTH)
    return PhotoFacts(
        year = y,
        month = m,
        day = d,
        dateText = formats.compactDate(LocalDate.of(y, m, d)),
        sizeText = formats.size(p.sizeBytes),
        durationText = if (p.isVideo) formats.duration(p.durationMs / 1000L) else null,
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
