package app.fliphoto.cleanup

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import app.fliphoto.R

/** Why a photo of a group is suggested to stay. The first that applies wins. */
enum class KeepReason(@StringRes val badge: Int) {
    Favorite(R.string.cleanup_keep_favorite),
    Cover(R.string.cleanup_keep_cover),
    Best(R.string.cleanup_keep_best),
}

/** What a group page suggests for one group: [keep] stays, [delete] may go. Nothing is marked by it. */
@Immutable
internal data class GroupSuggestion(val keep: Map<Long, KeepReason>, val delete: List<Long>)

/**
 * The keep rule of the group pages (similar photos and bursts):
 *  1. every favourite of the group stays;
 *  2. every photo used as a day cover or a book cover stays;
 *  3. when neither applies, the group's best shot stays ([bestId], else its first photo);
 *  4. so at least one photo always stays; everything else is suggested for deletion.
 */
internal fun suggestGroup(
    ids: List<Long>,
    bestId: Long?,
    favorites: Set<Long>,
    covers: Set<Long>,
): GroupSuggestion {
    if (ids.isEmpty()) return GroupSuggestion(emptyMap(), emptyList())
    val keep = LinkedHashMap<Long, KeepReason>()
    for (id in ids) {
        when (id) {
            in favorites -> keep[id] = KeepReason.Favorite
            in covers -> keep[id] = KeepReason.Cover
        }
    }
    if (keep.isEmpty()) keep[bestId?.takeIf { it in ids } ?: ids.first()] = KeepReason.Best
    return GroupSuggestion(keep, ids.filter { it !in keep })
}

/** The best shot of [ids] by [score] (higher is better); the earliest of equals, the first when none has a score. */
internal fun pickBest(ids: List<Long>, score: (Long) -> Float?): Long? {
    var best: Long? = null
    var bestScore = Float.NEGATIVE_INFINITY
    for (id in ids) {
        val s = score(id) ?: continue
        if (best == null || s > bestScore) {
            best = id
            bestScore = s
        }
    }
    return best ?: ids.firstOrNull()
}

/** Score of a shot as the similar index ranks a group: sharpness plus up to 18 for resolution (24 MP and up). */
internal fun shotScore(sharpness: Float, megapixels: Float): Float =
    sharpness + (megapixels.coerceIn(0f, 24f) / 24f) * 18f
