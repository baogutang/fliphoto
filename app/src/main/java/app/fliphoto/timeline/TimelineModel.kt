package app.fliphoto.timeline

import androidx.compose.runtime.Immutable
import app.fliphoto.data.Photo
import java.util.Calendar

/** One entry of the flattened grid: a month heading or a photo. */
@Immutable
sealed interface TimelineEntry {
    val key: Any

    @Immutable
    data class Header(val year: Int, val month: Int, val count: Int) : TimelineEntry {
        override val key: Any get() = "h$year-$month"
    }

    @Immutable
    data class Cell(val photo: Photo) : TimelineEntry {
        override val key: Any get() = photo.id
    }
}

/**
 * The photos grouped by month, newest first, flattened for a lazy grid, plus lookups that make
 * every per-frame question O(1): which group a flat index belongs to, where the headers are.
 */
@Immutable
class TimelineModel(
    val entries: List<TimelineEntry>,
    /** Flat index of each month heading, in order. */
    val headerIndex: IntArray,
    /** Group number (position in [headerIndex]) of every flat index. */
    val groupOf: IntArray,
    val groupYear: IntArray,
    val groupMonth: IntArray,
) {
    val groupCount: Int get() = headerIndex.size
    private val groupByKey = buildMap<Any, Int>(entries.size) {
        this@TimelineModel.entries.forEachIndexed { index, entry ->
            groupOf.getOrNull(index)?.let { put(entry.key, it) }
        }
    }

    fun groupForKey(key: Any): Int? = groupByKey[key]

    fun headerForGroup(group: Int): TimelineEntry.Header? {
        val index = headerIndex.getOrNull(group) ?: return null
        return entries.getOrNull(index) as? TimelineEntry.Header
    }

    companion object {
        val Empty = TimelineModel(emptyList(), IntArray(0), IntArray(0), IntArray(0), IntArray(0))

        @Volatile
        private var memo: Pair<List<Photo>, TimelineModel>? = null

        /**
         * The model of [photos], reused while the list is the same instance. Building it for a few
         * thousand photos takes 5–8 ms, so the app builds it ahead in the background and the
         * timeline's first frame finds it ready.
         */
        fun of(photos: List<Photo>): TimelineModel {
            memo?.let { (list, model) -> if (list === photos) return model }
            return build(photos).also { memo = photos to it }
        }

        fun build(photos: List<Photo>): TimelineModel {
            if (photos.isEmpty()) return Empty
            // A repeated id would crash the grid (keys must be unique); keep the first.
            val sorted = photos.distinctBy { it.id }.sortedByDescending { it.dateMillis }
            val cal = Calendar.getInstance()
            val groups = LinkedHashMap<Int, MutableList<Photo>>()
            for (p in sorted) {
                cal.timeInMillis = p.dateMillis
                val ym = cal.get(Calendar.YEAR) * 100 + cal.get(Calendar.MONTH) + 1
                groups.getOrPut(ym) { ArrayList() } += p
            }
            val entries = ArrayList<TimelineEntry>(sorted.size + groups.size)
            val headers = IntArray(groups.size)
            val years = IntArray(groups.size)
            val months = IntArray(groups.size)
            val groupOf = IntArray(sorted.size + groups.size)
            var g = 0
            for ((ym, list) in groups) {
                headers[g] = entries.size
                years[g] = ym / 100
                months[g] = ym % 100
                entries += TimelineEntry.Header(ym / 100, ym % 100, list.size)
                groupOf[entries.size - 1] = g
                for (p in list) {
                    entries += TimelineEntry.Cell(p)
                    groupOf[entries.size - 1] = g
                }
                g++
            }
            return TimelineModel(entries, headers, groupOf, years, months)
        }
    }
}
