package app.fliphoto.stats

import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

internal data class CleanedMonth(val count: Long, val bytes: Long)

internal data class CleanedItem(val id: Long, val dateMillis: Long, val sizeBytes: Long)

internal fun cleanupMonth(dateMillis: Long, zone: ZoneId): YearMonth =
    YearMonth.from(Instant.ofEpochMilli(dateMillis).atZone(zone))

internal fun cleanupBatch(photos: List<CleanedItem>, zone: ZoneId = ZoneId.systemDefault()): Map<YearMonth, CleanedMonth> =
    photos.groupBy { cleanupMonth(it.dateMillis, zone) }.mapValues { (_, items) ->
        CleanedMonth(items.size.toLong(), items.sumOf { it.sizeBytes })
    }

internal fun cleanedFraction(remaining: Int, cleaned: Long): Float {
    val original = remaining.toDouble() + cleaned
    return if (original <= 0.0) 0f else (cleaned / original).toFloat().coerceIn(0f, 1f)
}

internal fun accumulateHistory(
    previous: Map<YearMonth, CleanedMonth>,
    batch: Map<YearMonth, CleanedMonth>,
): Map<YearMonth, CleanedMonth> {
    val next = previous.toMutableMap()
    for ((month, value) in batch) {
        val old = next[month] ?: CleanedMonth(0, 0)
        next[month] = CleanedMonth(old.count + value.count, old.bytes + value.bytes)
    }
    return next
}
