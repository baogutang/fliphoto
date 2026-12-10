package app.fliphoto.cleanup

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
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

/**
 * Near-identical shots shown together on a group page: in capture order, [bestId] the best shot,
 * [sharpness] its score per photo where known. [bestIsSharpest]: the best was picked with every
 * photo's sharpness at hand (otherwise the page does not call it the sharpest).
 */
@Immutable
internal data class PhotoGroup(
    val photos: List<Photo>,
    val bestId: Long,
    val sharpness: Map<Long, Float> = emptyMap(),
    val bestIsSharpest: Boolean = true,
)

/** One group with what the page suggests keeping. */
@Immutable
internal data class SuggestedGroup(val group: PhotoGroup, val suggestion: GroupSuggestion) {
    val photos: List<Photo> get() = group.photos
}

/**
 * The groups of a group page with the suggestion for each, worked out for the current favourites
 * and covers. [suggested] is everything suggested for deletion, [suggestedBytes] its size.
 */
@Immutable
internal class GroupedCleanup(
    val groups: List<SuggestedGroup>,
    val photoCount: Int,
    val suggested: List<Photo>,
    val suggestedBytes: Long,
)

/**
 * What the pages of one scope (a month, a year, a book) show: its photos, the kinds found among
 * them, and the similar groups and bursts cut down to them ([restrictGroups]); those two are null
 * while the groups are still being worked out.
 */
@Immutable
internal class ScopedCleanup(
    val scope: CleanupScope,
    val photos: List<Photo>,
    val catalog: CleanupCatalog,
    val similar: GroupedCleanup?,
    val bursts: GroupedCleanup?,
)

/** Similar groups as photo groups, newest group first. */
internal fun similarPhotoGroups(items: List<Photo>, groups: List<SimilarGroup>): List<PhotoGroup> {
    val byId = HashMap<Long, Photo>(items.size * 2)
    for (p in items) byId[p.id] = p
    return groups.mapNotNull { g ->
        val photos = g.ids.mapNotNull(byId::get).sortedWith(captureOrder)
        if (photos.size < 2) return@mapNotNull null
        val best = g.bestId.takeIf { id -> photos.any { it.id == id } } ?: photos.first().id
        PhotoGroup(photos, best, g.sharpnessById)
    }.sortedByDescending { it.photos.last().dateMillis }
}

/** Bursts as photo groups, newest first; each keeps its best shot by [scoreOf] (null: not scored). */
internal fun burstPhotoGroups(items: List<Photo>, scoreOf: (Long) -> Float?): List<PhotoGroup> {
    val stills = items.filterNot { it.isVideo }
    val byId = HashMap<Long, Photo>(stills.size * 2)
    for (p in stills) byId[p.id] = p
    val bursts = burstGroups(stills.map { BurstShot(it.id, it.name, it.takenMillis, it.bucket.ifBlank { it.bucketName }) })
    return bursts.mapNotNull { ids ->
        val photos = ids.mapNotNull(byId::get).sortedWith(captureOrder)
        if (photos.size < 2) return@mapNotNull null
        val scores = photos.mapNotNull { p -> scoreOf(p.id)?.let { p.id to it } }.toMap()
        val best = pickBest(photos.map { it.id }) { id -> scores[id] ?: byId[id]?.let { shotScore(0f, it.megapixels) } }
        PhotoGroup(photos, best ?: photos.first().id, scores, bestIsSharpest = scores.size == photos.size)
    }.sortedByDescending { it.photos.last().dateMillis }
}

/** The suggestion for every group ([suggestGroup]). */
internal fun suggestGroups(groups: List<PhotoGroup>, favorites: Set<Long>, covers: Set<Long>): GroupedCleanup {
    val out = ArrayList<SuggestedGroup>(groups.size)
    val suggested = ArrayList<Photo>()
    var count = 0
    for (g in groups) {
        val reason = if (g.bestIsSharpest) KeepReason.Best else KeepReason.Suggested
        val s = suggestGroup(g.photos.map { it.id }, g.bestId, favorites, covers, reason)
        out += SuggestedGroup(g, s)
        count += g.photos.size
        val delete = s.delete.toHashSet()
        g.photos.filterTo(suggested) { it.id in delete }
    }
    return GroupedCleanup(out, count, suggested, basketTotals(suggested.map { it.sizeBytes }).bytes)
}

private val captureOrder = compareBy<Photo>({ it.dateMillis }, { it.id })

/** Sections of a grid page: screenshots by month (newest first), long videos and large files by size. */
@Immutable
internal class GridSections(val sections: List<GridSection>, val photos: List<Photo>)

/** One section; [month] is null for the single size-ordered section. */
@Immutable
internal class GridSection(val month: YearMonth?, val photos: List<Photo>)

internal fun gridSections(category: CleanupCategory, items: List<Photo>, zone: ZoneId = ZoneId.systemDefault()): GridSections {
    val sections = if (category == CleanupCategory.Screenshots) {
        items.sortedWith(compareByDescending<Photo> { it.dateMillis }.thenByDescending { it.id })
            .groupBy { cleanupMonth(it.dateMillis, zone) }
            .map { (month, photos) -> GridSection(month, photos) }
    } else {
        listOf(GridSection(null, items.sortedWith(compareByDescending<Photo> { it.sizeBytes }.thenByDescending { it.dateMillis })))
    }
    return GridSections(sections, sections.flatMap { it.photos })
}
