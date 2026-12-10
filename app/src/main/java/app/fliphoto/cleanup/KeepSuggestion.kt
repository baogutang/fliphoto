package app.fliphoto.cleanup

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import app.fliphoto.R
import kotlin.math.roundToInt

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

/**
 * The picks "select suggested" made on one page, minus every photo the user has touched by hand
 * since (picked, unpicked or switched in the comparison): undoing the button takes back exactly
 * these and leaves the user's own choices alone.
 */
internal data class SuggestionBatch(val ids: Set<Long> = emptySet()) {
    /** Photos the button picks now: suggested ones not picked yet. They join the batch. */
    fun adopt(suggested: List<Long>, pending: Set<Long>): Pair<SuggestionBatch, List<Long>> {
        val picks = suggested.filter { it !in pending }.distinct()
        return SuggestionBatch(ids + picks) to picks
    }

    /** The user decided [id] by hand: it is theirs from now on. */
    fun touched(id: Long): SuggestionBatch = if (id in ids) SuggestionBatch(ids - id) else this

    /** What undoing takes out of the picks: the batch photos still picked. */
    fun undo(pending: Set<Long>): List<Long> = ids.filter { it in pending }

    /** Something the button picked is still picked, so it can be undone. */
    fun undoable(pending: Set<Long>): Boolean = ids.any { it in pending }

    fun encode(): LongArray = ids.toLongArray()

    companion object {
        fun decode(saved: LongArray): SuggestionBatch = SuggestionBatch(saved.toSet())
    }
}

/**
 * Columns of the group page for a content [width] (dp): three on a phone held upright, and on
 * wider screens as many as keep each photo about as big as there (never fewer than three).
 */
internal fun groupColumns(width: Float, gap: Float, target: Float = GroupCellTarget): Int {
    if (width <= 0f) return MinGroupColumns
    val fit = ((width + gap) / (target + gap)).roundToInt()
    return fit.coerceAtLeast(MinGroupColumns)
}

/** Size of marks and badges on a [cell] (dp) wide photo, relative to the 92 dp they were drawn for. */
internal fun thumbScale(cell: Float): Float = (cell / 92f).coerceIn(1f, 1.3f)

internal const val GroupCellTarget = 124f
internal const val MinGroupColumns = 3
