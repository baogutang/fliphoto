package app.fliphoto.cleanup

import app.fliphoto.media.SimilarGroup
import java.util.Locale

internal const val LongVideoMillis = 60_000L
internal const val LargeFileBytes = 20L * 1024 * 1024

private val screenshotFolders = setOf(
    "screenshot", "screenshots", "screencapture", "screencaptures",
    "截屏", "截图", "螢幕截圖", "屏幕截图", "capturasdepantalla", "bildschirmfotos",
)

internal fun isCleanupScreenshot(relativePath: String, bucketName: String): Boolean {
    return (relativePath.split('/', '\\') + bucketName).any {
        val folder = it.trim().lowercase(Locale.ROOT).filterNot { c -> c == ' ' || c == '_' || c == '-' }
        folder in screenshotFolders
    }
}

internal fun recommendationScore(
    similarNonBest: Boolean,
    screenshot: Boolean,
    isVideo: Boolean,
    durationMs: Long,
    sizeBytes: Long,
): Int = (if (similarNonBest) 8 else 0) +
    (if (screenshot) 4 else 0) +
    (if (isVideo && durationMs >= LongVideoMillis) 2 else 0) +
    (if (sizeBytes >= LargeFileBytes) 1 else 0)

internal data class BurstShot(val id: Long, val name: String, val takenMillis: Long, val folder: String)

private val burstMarker = Regex("""(?:^|[_-])(?:BURST|CONTINUOUS)(?=\d|[_-]|$)""")
private val counter = Regex("""^(IMG|DSC|DSCF|PXL|MVIMG|PHOTO)[_-]?(\d{3,8})$""")
private val cameraTimestamp = Regex("""^(IMG|DSC|PXL|MVIMG|PHOTO)[_-]?\d{8}[_-]\d{6,9}(?:[_-]\d+)?$""")

private data class BurstName(val shot: BurstShot, val series: String, val explicit: Boolean, val number: Int?)

internal fun burstIds(shots: List<BurstShot>): Set<Long> = burstGroups(shots).flatMapTo(HashSet()) { it }

/** Each burst as the ids of its shots, in capture order. */
internal fun burstGroups(shots: List<BurstShot>): List<List<Long>> {
    val candidates = shots.mapNotNull { shot ->
        if (shot.takenMillis <= 0L) return@mapNotNull null
        val stem = shot.name.substringBeforeLast('.').uppercase(Locale.ROOT)
        val marker = burstMarker.find(stem)
        val prefix = marker?.let { stem.substring(0, it.range.first) }
        val numbered = counter.matchEntire(stem)
        val timestamped = cameraTimestamp.matchEntire(stem)
        when {
            marker != null -> BurstName(shot, prefix.orEmpty().trimEnd('_', '-'), true, null)
            numbered != null -> BurstName(shot, numbered.groupValues[1], false, numbered.groupValues[2].toInt())
            timestamped != null -> BurstName(shot, timestamped.groupValues[1], false, null)
            else -> null
        }
    }
    val groups = ArrayList<List<Long>>()
    for ((_, series) in candidates.groupBy { Triple(it.shot.folder, it.series, it.explicit) }) {
        val ordered = series.sortedWith(compareBy({ it.shot.takenMillis }, { it.number }, { it.shot.id }))
        var start = 0
        for (end in 1..ordered.size) {
            val previous = ordered[end - 1]
            val next = ordered.getOrNull(end)
            val continues = next != null && next.shot.takenMillis - previous.shot.takenMillis <= 1000L &&
                (previous.number == null || next.number == null || next.number == previous.number + 1)
            if (!continues) {
                val minimum = if (previous.explicit) 2 else 3
                if (end - start >= minimum) {
                    groups += (start until end).map { ordered[it].shot.id }
                }
                start = end
            }
        }
    }
    return groups
}

/** The "older than 30 days" sweep of the screenshot page leaves anything newer, undated or a favourite. */
internal const val OldScreenshotDays = 30

internal fun <T> oldScreenshots(
    items: List<T>,
    nowMillis: Long,
    favorites: Set<Long>,
    idOf: (T) -> Long,
    dateOf: (T) -> Long,
    days: Int = OldScreenshotDays,
): List<T> {
    val cutoff = nowMillis - days * 86_400_000L
    return items.filter {
        val date = dateOf(it)
        date in 1 until cutoff && idOf(it) !in favorites
    }
}

/**
 * The wheel's "recommended" order. Items are ranked by [score] (higher first, then [newerFirst]),
 * but the members of one similar group stay together as one block, ranked by their highest score
 * and led by the group's best shot; the rest of a block follows in [newerFirst] order.
 */
internal fun <T> recommendedOrder(
    items: List<T>,
    idOf: (T) -> Long,
    groupOf: (Long) -> SimilarGroup?,
    score: (T) -> Int,
    newerFirst: Comparator<T>,
): List<T> {
    val members = java.util.IdentityHashMap<SimilarGroup, MutableList<T>>()
    for (item in items) {
        val group = groupOf(idOf(item)) ?: continue
        members.getOrPut(group) { ArrayList() } += item
    }
    class Block(val items: List<T>, val score: Int, val lead: T)
    val blocks = ArrayList<Block>(items.size)
    val placed = java.util.IdentityHashMap<SimilarGroup, Boolean>()
    for (item in items) {
        val group = groupOf(idOf(item))
        val together = group?.let { members[it] }?.takeIf { it.size >= 2 }
        if (group == null || together == null) {
            blocks += Block(listOf(item), score(item), item)
            continue
        }
        if (placed.put(group, true) != null) continue
        val best = together.firstOrNull { idOf(it) == group.bestId }
        val rest = together.filter { it !== best }.sortedWith(newerFirst)
        val ordered = if (best != null) listOf(best) + rest else rest
        blocks += Block(ordered, together.maxOf(score), together.sortedWith(newerFirst).first())
    }
    blocks.sortWith(compareByDescending<Block> { it.score }.then { a, b -> newerFirst.compare(a.lead, b.lead) })
    return blocks.flatMap { it.items }
}
