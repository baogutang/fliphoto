package app.fliphoto.stats

import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

internal data class CleanedMonth(val count: Long, val bytes: Long)

internal data class CleanedItem(val id: Long, val dateMillis: Long, val sizeBytes: Long)

/**
 * Stable identity for deduplicating cleanup statistics across trash-and-restore cycles.
 * MediaStore preserves `_ID` and file size when an item is restored from Recently Deleted
 * (whereas `DATE_MODIFIED` may be refreshed by the system on restore).
 */
internal fun cleanedItemKey(item: CleanedItem): String = "${item.id}:${item.sizeBytes}"

internal data class CleanupHistoryState(
    val months: Map<YearMonth, CleanedMonth> = emptyMap(),
    val recordedKeys: Set<String> = emptySet(),
)

internal data class CleanupRecordDelta(
    val state: CleanupHistoryState,
    val addedMonths: Set<YearMonth>,
    val addedBytes: Long,
    val addedCount: Int,
)

internal fun cleanupMonth(dateMillis: Long, zone: ZoneId): YearMonth =
    YearMonth.from(Instant.ofEpochMilli(dateMillis).atZone(zone))

internal fun cleanupBatch(photos: List<CleanedItem>, zone: ZoneId = ZoneId.systemDefault()): Map<YearMonth, CleanedMonth> =
    photos.groupBy { cleanupMonth(it.dateMillis, zone) }.mapValues { (_, items) ->
        CleanedMonth(items.size.toLong(), items.sumOf { it.sizeBytes.coerceAtLeast(0L) })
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

/**
 * Applies a confirmed cleanup batch to [previous], ignoring any item already counted before
 * (e.g. restored from Recently Deleted and deleted again) and deduplicating within [photos].
 */
internal fun recordCleanedItems(
    previous: CleanupHistoryState,
    photos: List<CleanedItem>,
    zone: ZoneId = ZoneId.systemDefault(),
): CleanupRecordDelta {
    if (photos.isEmpty()) return CleanupRecordDelta(previous, emptySet(), 0L, 0)
    val seen = LinkedHashSet<String>(previous.recordedKeys.size + photos.size).apply {
        addAll(previous.recordedKeys)
    }
    val novel = ArrayList<CleanedItem>(photos.size)
    for (item in photos) {
        if (seen.add(cleanedItemKey(item))) novel += item
    }
    if (novel.isEmpty()) return CleanupRecordDelta(previous, emptySet(), 0L, 0)
    val batch = cleanupBatch(novel, zone)
    val nextMonths = accumulateHistory(previous.months, batch)
    val addedBytes = novel.sumOf { it.sizeBytes.coerceAtLeast(0L) }
    return CleanupRecordDelta(
        state = CleanupHistoryState(months = nextMonths, recordedKeys = seen),
        addedMonths = batch.keys,
        addedBytes = addedBytes,
        addedCount = novel.size,
    )
}
