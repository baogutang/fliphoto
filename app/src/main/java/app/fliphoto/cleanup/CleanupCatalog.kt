package app.fliphoto.cleanup

import androidx.annotation.StringRes
import app.fliphoto.R
import app.fliphoto.data.Photo
import app.fliphoto.media.SimilarGroup
import app.fliphoto.stats.cleanupMonth
import java.time.YearMonth
import java.time.ZoneId

enum class CleanupCategory(@StringRes val title: Int, @StringRes val empty: Int) {
    All(R.string.cleanup_all, R.string.cleanup_empty_all),
    Similar(R.string.cleanup_similar, R.string.cleanup_empty_similar),
    Screenshots(R.string.cleanup_screenshots, R.string.cleanup_empty_screenshots),
    LongVideos(R.string.cleanup_long_videos, R.string.cleanup_empty_long_videos),
    LargeFiles(R.string.cleanup_large_files, R.string.cleanup_empty_large_files),
    Bursts(R.string.cleanup_bursts, R.string.cleanup_empty_bursts),
}

internal data class CleanupSelection(
    val items: List<Photo>,
    val bytes: Long = items.sumOf { it.sizeBytes },
)

internal class CleanupCatalog private constructor(
    val selections: Map<CleanupCategory, CleanupSelection>,
    val months: Map<YearMonth, List<Photo>>,
) {
    companion object {
        fun scan(items: List<Photo>): CleanupCatalog {
            val zone = ZoneId.systemDefault()
            val bursts = burstIds(items.asSequence().filterNot { it.isVideo }.map {
                BurstShot(it.id, it.name, it.takenMillis, it.bucket.ifBlank { it.bucketName })
            }.toList())
            return CleanupCatalog(
                mapOf(
                    CleanupCategory.All to CleanupSelection(items),
                    CleanupCategory.Screenshots to CleanupSelection(items.filter { it.isCleanupScreenshot }),
                    CleanupCategory.LongVideos to CleanupSelection(items.filter { it.isVideo && it.durationMs >= LongVideoMillis }),
                    CleanupCategory.LargeFiles to CleanupSelection(items.filter { it.sizeBytes >= LargeFileBytes }),
                    CleanupCategory.Bursts to CleanupSelection(items.filter { it.id in bursts }),
                ),
                items.groupBy { cleanupMonth(it.dateMillis, zone) },
            )
        }
    }
}

internal val Photo.isCleanupScreenshot: Boolean
    get() = !isVideo && isCleanupScreenshot(bucket, bucketName)

internal data class SimilarSelection(val selection: CleanupSelection, val groups: List<SimilarGroup>)

internal fun similarSelection(items: List<Photo>, groups: List<SimilarGroup>): SimilarSelection {
    val best = groups.mapTo(HashSet()) { it.bestId }
    val members = groups.flatMapTo(HashSet()) { it.ids }
    val photos = items.filter { it.id in members }
    return SimilarSelection(CleanupSelection(photos, photos.sumOf { if (it.id in best) 0L else it.sizeBytes }), groups)
}
