package app.fliphoto.cleanup

import androidx.compose.runtime.Immutable
import app.fliphoto.data.BookKind
import app.fliphoto.stats.CleanedMonth
import app.fliphoto.stats.cleanupMonth
import java.time.YearMonth
import java.time.ZoneId

/**
 * The photos a cleanup page works on: the whole library ([All]), one year or one month of it, or
 * a book's own photos (all of them, or one month). A year book holds every photo of its year, so
 * its pages use the calendar scopes ([forBook]); only the other books are book scopes.
 */
@Immutable
data class CleanupScope(val bookId: String? = null, val year: Int? = null, val month: Int? = null) {
    val isAll: Boolean get() = bookId == null && year == null && month == null

    /** One month (of the library or of a book). */
    val isMonth: Boolean get() = year != null && month != null

    val yearMonth: YearMonth? get() = if (year != null && month != null) YearMonth.of(year, month) else null

    /** Where the one-by-one decisions of this scope are kept ([SeenLedger]). */
    val progressKey: String get() = bookId ?: LibraryProgressKey

    fun encode(): String = listOf(bookId ?: "-", year ?: "-", month ?: "-").joinToString("~")

    companion object {
        val All = CleanupScope()

        fun decode(s: String): CleanupScope? {
            val p = s.split('~')
            if (p.size != 3) return null
            fun str(i: Int) = p[i].takeIf { it != "-" }
            val year = str(1)?.let { it.toIntOrNull() ?: return null }
            val month = str(2)?.let { it.toIntOrNull() ?: return null }
            if (year != null && year !in 1..9999) return null
            if (month != null && (month !in 1..12 || year == null)) return null
            return CleanupScope(str(0), year, month)
        }

        /**
         * The scope of a book's "清理" pill: [month] of [monthYear] ("清理一月"), or the whole book
         * (null month). Year books map to the calendar.
         */
        fun forBook(bookId: String, kind: BookKind, bookYear: Int?, monthYear: Int?, month: Int?): CleanupScope {
            if (kind == BookKind.YEAR && bookYear != null) {
                return if (month != null) CleanupScope(null, monthYear ?: bookYear, month) else CleanupScope(null, bookYear, null)
            }
            return if (month != null && monthYear != null) CleanupScope(bookId, monthYear, month) else CleanupScope(bookId, null, null)
        }
    }
}

internal const val LibraryProgressKey = "all"

/**
 * The items of [scope], in their order. [members] are the ids of the scope's book (null for the
 * library scopes; a book scope without them has nothing).
 */
internal fun <T> photosInScope(
    items: List<T>,
    scope: CleanupScope,
    members: Set<Long>?,
    idOf: (T) -> Long,
    dateOf: (T) -> Long,
    zone: ZoneId = ZoneId.systemDefault(),
): List<T> {
    if (scope.isAll) return items
    if (scope.bookId != null && members == null) return emptyList()
    return items.filter { item ->
        if (members != null && idOf(item) !in members) return@filter false
        if (scope.year == null) return@filter true
        val ym = cleanupMonth(dateOf(item), zone)
        ym.year == scope.year && (scope.month == null || ym.monthValue == scope.month)
    }
}

/**
 * One group cut down to the photos in scope: the members left, in order, and the one to keep
 * (the old best if it is still there, else the best left by [score], else the first). Null when
 * fewer than two are left: that is no group any more.
 */
internal fun scopedGroup(ids: List<Long>, bestId: Long, inScope: (Long) -> Boolean, score: (Long) -> Float?): Pair<List<Long>, Long>? {
    val left = ids.filter(inScope)
    if (left.size < 2) return null
    val best = bestId.takeIf { it in left } ?: pickBest(left, score) ?: left.first()
    return left to best
}

/** Groups (similar photos or bursts) cut down to [ids] ([scopedGroup]). */
internal fun restrictGroups(groups: List<PhotoGroup>, ids: Set<Long>): List<PhotoGroup> = groups.mapNotNull { g ->
    val (left, best) = scopedGroup(g.photos.map { it.id }, g.bestId, { it in ids }, g.sharpness::get) ?: return@mapNotNull null
    if (left.size == g.photos.size) return@mapNotNull g
    val keep = left.toHashSet()
    val photos = g.photos.filter { it.id in keep }
    PhotoGroup(
        photos = photos,
        bestId = best,
        sharpness = g.sharpness.filterKeys { it in keep },
        bestIsSharpest = g.bestIsSharpest && photos.all { it.id in g.sharpness },
    )
}

/**
 * The screenshot page's quick pick: within one month every screenshot of the month, elsewhere the
 * ones older than 30 days ([oldScreenshots]). Favourites never.
 */
internal fun <T> screenshotQuickPicks(
    items: List<T>,
    scope: CleanupScope,
    nowMillis: Long,
    favorites: Set<Long>,
    idOf: (T) -> Long,
    dateOf: (T) -> Long,
): List<T> = if (scope.isMonth) items.filter { idOf(it) !in favorites } else oldScreenshots(items, nowMillis, favorites, idOf, dateOf)

/** How far the one-by-one look at a scope has got. [open]: neither looked at nor picked yet. */
@Immutable
internal data class ScopeProgress(val total: Int, val seen: Int, val open: Int)

internal fun <T> scopeProgress(items: List<T>, seen: Set<Long>, pending: Set<Long>, idOf: (T) -> Long): ScopeProgress {
    var s = 0
    var open = 0
    for (item in items) {
        val id = idOf(item)
        if (id in seen) s++ else if (id !in pending) open++
    }
    return ScopeProgress(items.size, s, open)
}

/** Where the one-by-one wheel starts: the newest photo not looked at and not picked yet. */
internal fun <T> firstUnseen(items: List<T>, seen: Set<Long>, pending: Set<Long>, idOf: (T) -> Long, dateOf: (T) -> Long): T? =
    items.filter { idOf(it) !in seen && idOf(it) !in pending }
        .maxWithOrNull(compareBy<T> { dateOf(it) }.thenBy { idOf(it) })

/** What the "已移到最近删除" count of [scope] is, from the monthly record; null where it cannot tell (books). */
internal fun trashedIn(scope: CleanupScope, history: Map<YearMonth, CleanedMonth>): Long? {
    if (scope.bookId != null || scope.year == null) return null
    return history.entries.sumOf { (ym, m) ->
        if (ym.year == scope.year && (scope.month == null || ym.monthValue == scope.month)) m.count else 0L
    }
}

/**
 * The photos decided (留着 or 待删) on the one-by-one wheel, per book and month: "key|2026-01" →
 * ids. The library and the year books share [LibraryProgressKey]; any other book has its own.
 */
@Immutable
internal class SeenLedger(val entries: Map<String, Set<Long>> = emptyMap()) {
    fun record(key: String, month: YearMonth, id: Long): SeenLedger {
        val k = slot(key, month)
        val cur = entries[k].orEmpty()
        if (id in cur) return this
        return SeenLedger(entries + (k to cur + id))
    }

    fun forget(key: String, month: YearMonth, id: Long): SeenLedger {
        val k = slot(key, month)
        val cur = entries[k] ?: return this
        if (id !in cur) return this
        val next = cur - id
        return SeenLedger(if (next.isEmpty()) entries - k else entries + (k to next))
    }

    /** Everything decided under [key], all months. */
    fun seen(key: String): Set<Long> {
        val prefix = "$key|"
        val out = HashSet<Long>()
        for ((k, ids) in entries) if (k.startsWith(prefix)) out += ids
        return out
    }

    /** Drops photos that are gone; the same ledger when nothing went. */
    fun retain(ids: Set<Long>): SeenLedger {
        var changed = false
        val next = HashMap<String, Set<Long>>()
        for ((k, v) in entries) {
            val kept = v.filterTo(HashSet()) { it in ids }
            if (kept.size != v.size) changed = true
            if (kept.isNotEmpty()) next[k] = kept
        }
        return if (changed) SeenLedger(next) else this
    }

    override fun equals(other: Any?): Boolean = other is SeenLedger && other.entries == entries
    override fun hashCode(): Int = entries.hashCode()

    companion object {
        fun slot(key: String, month: YearMonth): String = "$key|$month"

        fun encodeIds(ids: Set<Long>): String = ids.sorted().joinToString(",") { it.toString(36) }

        fun decodeIds(s: String?): Set<Long> =
            s.orEmpty().split(',').mapNotNullTo(HashSet()) { it.takeIf(String::isNotBlank)?.toLongOrNull(36) }
    }
}
