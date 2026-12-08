package app.fliphoto.widget

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.random.Random

internal data class MemorySelection<T>(
    val items: List<T>,
    val isMonthFallback: Boolean,
)

/**
 * Selects widget candidates for [today]: past years' still photos taken on the same month/day
 * first; if none exist, falls back to still photos from [today]'s current month. Results are
 * sorted stably by [idOf] so daily rotation and manual refresh stay deterministic.
 */
internal fun <T> selectMemoryCandidates(
    items: List<T>,
    today: LocalDate,
    zone: ZoneId = ZoneId.systemDefault(),
    idOf: (T) -> Long,
    dateMillisOf: (T) -> Long,
    isVideoOf: (T) -> Boolean,
): MemorySelection<T> {
    if (items.isEmpty()) return MemorySelection(emptyList(), isMonthFallback = true)
    val onThisDay = ArrayList<T>()
    val thisMonth = ArrayList<T>()
    for (item in items) {
        if (isVideoOf(item)) continue
        val date = Instant.ofEpochMilli(dateMillisOf(item)).atZone(zone).toLocalDate()
        when {
            date.monthValue == today.monthValue &&
                date.dayOfMonth == today.dayOfMonth &&
                date.year < today.year -> onThisDay += item
            date.year == today.year &&
                date.monthValue == today.monthValue -> thisMonth += item
        }
    }
    return if (onThisDay.isNotEmpty()) {
        MemorySelection(onThisDay.sortedBy(idOf), isMonthFallback = false)
    } else {
        MemorySelection(thisMonth.sortedBy(idOf), isMonthFallback = true)
    }
}

internal fun chooseMemoryIndex(
    size: Int,
    day: Long,
    widgetId: Int,
    lastIndex: Int,
    sameDay: Boolean,
    advance: Boolean,
): Int {
    if (size <= 0) return -1
    if (lastIndex in 0 until size && sameDay) return if (advance) (lastIndex + 1) % size else lastIndex
    val pick = Random(day * 31L + widgetId).nextInt(size)
    return if (pick == lastIndex) (pick + 1) % size else pick
}
