package app.fliphoto.cleanup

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

internal fun burstIds(shots: List<BurstShot>): Set<Long> {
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
    val ids = HashSet<Long>()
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
                    for (i in start until end) ids += ordered[i].shot.id
                }
                start = end
            }
        }
    }
    return ids
}
