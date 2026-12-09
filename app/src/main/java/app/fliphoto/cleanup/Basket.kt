package app.fliphoto.cleanup

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import app.fliphoto.R

/** Where a pending item was marked; the review page shows its sections in this order. */
enum class CleanupSource(@StringRes val label: Int) {
    Similar(R.string.cleanup_similar),
    Bursts(R.string.cleanup_bursts),
    Screenshots(R.string.cleanup_screenshots),
    LongVideos(R.string.cleanup_long_videos),
    LargeFiles(R.string.cleanup_large_files),
    OneByOne(R.string.cleanup_source_one_by_one),
    ;

    companion object {
        fun of(category: CleanupCategory): CleanupSource = when (category) {
            CleanupCategory.Similar -> Similar
            CleanupCategory.Bursts -> Bursts
            CleanupCategory.Screenshots -> Screenshots
            CleanupCategory.LongVideos -> LongVideos
            CleanupCategory.LargeFiles -> LargeFiles
            CleanupCategory.All -> OneByOne
        }
    }
}

@Immutable
internal data class BasketTotals(val count: Int, val bytes: Long)

/** Count and size of the pending items (unknown sizes count as 0). */
internal fun basketTotals(sizes: List<Long>): BasketTotals =
    BasketTotals(sizes.size, sizes.sumOf { it.coerceAtLeast(0L) })

/** The pending items by source, in [CleanupSource] order, each in marking order; empty sources left out. */
internal fun <T> basketSections(items: List<T>, sourceOf: (T) -> CleanupSource): List<Pair<CleanupSource, List<T>>> {
    val by = items.groupBy(sourceOf)
    return CleanupSource.entries.mapNotNull { source -> by[source]?.let { source to it } }
}

/** Largest number of items one system "move to Recently Deleted" request carries. */
internal const val TrashBatchLimit = 2000

/** How many system confirmations [count] items take. */
internal fun trashBatchCount(count: Int, limit: Int = TrashBatchLimit): Int =
    if (count <= 0) 0 else (count + limit - 1) / limit
