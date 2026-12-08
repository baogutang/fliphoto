package app.fliphoto.picker

import app.fliphoto.data.BookCollection
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import java.util.Random

/**
 * Picks [count] cover candidates from the book's own photos.
 *
 * Wanted: not a video, not a screenshot, from different months, favourites first, sharp
 * (megapixels). A seeded jitter makes every batch different but repeatable; photos in
 * [exclude] (already shown) are skipped as long as enough others remain.
 */
internal fun pickCoverCandidates(
    book: BookCollection,
    favoriteIds: Set<Long>,
    keep: Photo?,
    exclude: Set<Long>,
    count: Int,
    seed: Int,
): List<Photo> {
    var pool = book.photos.filter { !it.isVideo && it.id != keep?.id }
    val noShots = pool.filter { !it.isScreenshot }
    if (noShots.size >= count) pool = noShots
    val fresh = pool.filter { it.id !in exclude }
    if (fresh.size >= count) pool = fresh

    fun score(p: Photo): Float {
        val jitter = Random(p.id * 31L + seed * 7919L + 17L).nextFloat() * 0.7f
        val fav = if (p.id in favoriteIds) 1f else 0f
        val sharp = (p.megapixels.coerceIn(0f, 12f) / 12f) * 0.8f
        return fav + sharp + jitter
    }

    val byMonth = pool.groupBy {
        PhotoRepository.yearOf(it.dateMillis) * 100 + PhotoRepository.monthOf(it.dateMillis)
    }.values.map { list -> list.map { it to score(it) }.sortedByDescending { it.second }.toMutableList() }
        .sortedByDescending { it.first().second }

    val out = ArrayList<Photo>(count)
    var round = 0
    while (out.size < count) {
        var took = false
        for (m in byMonth) {
            if (round < m.size && out.size < count) {
                out += m[round].first
                took = true
            }
        }
        if (!took) break
        round++
    }
    return out
}
