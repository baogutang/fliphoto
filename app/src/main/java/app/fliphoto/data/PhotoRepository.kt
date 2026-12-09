package app.fliphoto.data

import android.content.ContentUris
import android.content.Context
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import app.fliphoto.R
import app.fliphoto.stage.LocalizedFormats
import java.util.Calendar
import java.util.Locale

private val AppExportRelativeDirs = arrayOf("pictures/fliphoto", "movies/fliphoto")

/**
 * True when [relativePath] (MediaStore `RELATIVE_PATH`) points to a file saved by FliPhoto
 * itself (`Pictures/FliPhoto` or `Movies/FliPhoto`, matching [app.fliphoto.export.MediaStoreSaver.FOLDER]).
 */
internal fun isAppExportRelativePath(relativePath: String?): Boolean {
    if (relativePath.isNullOrBlank()) return false
    val normalized = relativePath
        .replace('\\', '/')
        .trim()
        .trim('/')
        .lowercase(Locale.ROOT)
    return AppExportRelativeDirs.any { dir ->
        normalized == dir || normalized.startsWith("$dir/")
    }
}

object PhotoRepository {

    internal const val OnThisDayBookId = "special:onthisday"

    /** Counts from the most recent [load], for diagnostics (lab, tests). */
    data class LoadStats(val images: Int, val videos: Int, val duplicateIds: Int)

    @Volatile
    var lastLoadStats: LoadStats = LoadStats(0, 0, 0)
        private set

    /**
     * Reads images and videos from the system media library, newest first.
     *
     * Image and video rows live in the same `files` table of MediaStore, so `_ID` is unique across
     * both collections and [Photo.id] stays a valid key. [LoadStats.duplicateIds] counts any clash
     * (expected 0); a clashing row is skipped rather than allowed to shadow another item.
     *
     * Without the video permission (or with "selected photos only" access) the video query simply
     * returns nothing / only the granted rows; it never throws out of here.
     */
    fun load(context: Context, includeVideos: Boolean = true): List<Photo> {
        val out = ArrayList<Photo>(4096)
        val seen = HashSet<Long>(4096)
        var dup = 0
        var images = 0
        var videos = 0
        runCatching {
            queryCollection(context, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, false) { p ->
                if (seen.add(p.id)) { out += p; images++ } else dup++
            }
        }
        if (includeVideos) runCatching {
            queryCollection(context, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true) { p ->
                if (seen.add(p.id)) { out += p; videos++ } else dup++
            }
        }
        if (includeVideos) lastLoadStats = LoadStats(images, videos, dup)
        return out.sortedByDescending { it.dateMillis }
    }

    /**
     * Images and videos whose own date falls in [fromMillis, untilMillis), oldest first. Same
     * rows and fields as [load], but MediaStore only scans that window (widgets, one month).
     */
    fun loadRange(context: Context, fromMillis: Long, untilMillis: Long, includeVideos: Boolean = true): List<Photo> {
        val (selection, args) = rangeSelection(fromMillis, untilMillis)
        val out = ArrayList<Photo>()
        val seen = HashSet<Long>()
        val keep = { p: Photo -> if (p.dateMillis in fromMillis until untilMillis && seen.add(p.id)) out += p }
        runCatching { queryCollection(context, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, false, selection, args, keep) }
        if (includeVideos) runCatching { queryCollection(context, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, selection, args, keep) }
        return out.sortedBy { it.dateMillis }
    }

    /** The rows with these ids (images and videos), in no particular order; missing ids are skipped. */
    fun loadByIds(context: Context, ids: Collection<Long>): List<Photo> {
        if (ids.isEmpty()) return emptyList()
        val out = ArrayList<Photo>(ids.size)
        val seen = HashSet<Long>()
        for (chunk in ids.distinct().chunked(400)) {
            val selection = "${MediaStore.MediaColumns._ID} IN (${chunk.joinToString(",")})"
            val keep = { p: Photo -> if (seen.add(p.id)) out += p }
            runCatching { queryCollection(context, MediaStore.Images.Media.EXTERNAL_CONTENT_URI, false, selection, null, keep) }
            runCatching { queryCollection(context, MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, selection, null, keep) }
        }
        return out
    }

    /** Ids and dates of every image and video, nothing else: the cheapest full pass over the library. */
    class DateIndex(val ids: LongArray, val dates: LongArray, val videos: BooleanArray) {
        val size: Int get() = ids.size
    }

    /**
     * [DateIndex] of the library with the same rules as [load] (FliPhoto's own exports and empty
     * files left out, the same date fallbacks), reading four columns instead of fourteen.
     */
    fun loadDateIndex(context: Context): DateIndex {
        val ids = ArrayList<Long>(4096)
        val dates = ArrayList<Long>(4096)
        val videos = ArrayList<Boolean>(4096)
        val seen = HashSet<Long>(4096)
        val selection = "${MediaStore.MediaColumns.SIZE} > 0 AND ($ExportFilter)"
        for ((base, video) in listOf(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI to false,
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI to true,
        )) runCatching {
            val cols = arrayOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.DATE_TAKEN,
                MediaStore.MediaColumns.DATE_MODIFIED,
                MediaStore.MediaColumns.DATE_ADDED,
            )
            context.contentResolver.query(base, cols, selection, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val ms = dateOfRow(c.getLong(1), c.getLong(2), c.getLong(3))
                    if (ms <= 0L) continue
                    val id = c.getLong(0)
                    if (!seen.add(id)) continue
                    ids += id
                    dates += ms
                    videos += video
                }
            }
        }
        return DateIndex(ids.toLongArray(), dates.toLongArray(), videos.toBooleanArray())
    }

    /** Rows whose taken / modified / added date (whichever [dateOfRow] would use) is in the window. */
    private fun rangeSelection(fromMillis: Long, untilMillis: Long): Pair<String, Array<String>> {
        val taken = MediaStore.MediaColumns.DATE_TAKEN
        val modified = MediaStore.MediaColumns.DATE_MODIFIED
        val added = MediaStore.MediaColumns.DATE_ADDED
        val noTaken = "($taken IS NULL OR $taken <= $TakenFloor)"
        val noModified = "($modified IS NULL OR $modified <= $ModifiedFloor)"
        val selection = "($taken >= ? AND $taken < ?) OR " +
            "($noTaken AND $modified >= ? AND $modified < ?) OR " +
            "($noTaken AND $noModified AND $added >= ? AND $added < ?)"
        val fromS = (fromMillis / 1000L).toString()
        val untilS = ((untilMillis + 999L) / 1000L).toString()
        return selection to arrayOf(fromMillis.toString(), untilMillis.toString(), fromS, untilS, fromS, untilS)
    }

    private const val TakenFloor = 946_684_800_000L
    private const val ModifiedFloor = 946_684_800L

    /** SQL twin of [isAppExportRelativePath] (LIKE is case-insensitive for ASCII). */
    private val ExportFilter = run {
        val path = MediaStore.MediaColumns.RELATIVE_PATH
        "$path IS NULL OR (" + AppExportRelativeDirs.joinToString(" AND ") { dir ->
            "$path NOT LIKE '$dir' AND $path NOT LIKE '$dir/%' AND $path NOT LIKE '/$dir/%'"
        } + ")"
    }

    private fun dateOfRow(taken: Long, modified: Long, added: Long): Long = when {
        taken > TakenFloor -> taken
        modified > ModifiedFloor -> modified * 1000L
        added > 0L -> added * 1000L
        else -> 0L
    }

    private fun queryCollection(
        context: Context,
        base: android.net.Uri,
        isVideo: Boolean,
        emit: (Photo) -> Unit,
    ) = queryCollection(context, base, isVideo, null, null, emit)

    private fun queryCollection(
        context: Context,
        base: android.net.Uri,
        isVideo: Boolean,
        selection: String?,
        selectionArgs: Array<String>?,
        emit: (Photo) -> Unit,
    ) {
        val cols = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.WIDTH,
            MediaStore.MediaColumns.HEIGHT,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
        )
        cols += MediaStore.MediaColumns.RELATIVE_PATH
        cols += MediaStore.MediaColumns.BUCKET_DISPLAY_NAME
        cols += MediaStore.MediaColumns.ORIENTATION
        if (isVideo) cols += MediaStore.Video.VideoColumns.DURATION
        val order = "${MediaStore.MediaColumns.DATE_TAKEN} DESC, ${MediaStore.MediaColumns.DATE_ADDED} DESC"

        context.contentResolver.query(base, cols.toTypedArray(), selection, selectionArgs, order)?.use { c ->
            val iId = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val iTaken = c.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN)
            val iMod = c.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
            val iAdded = c.getColumnIndex(MediaStore.MediaColumns.DATE_ADDED)
            val iSize = c.getColumnIndex(MediaStore.MediaColumns.SIZE)
            val iW = c.getColumnIndex(MediaStore.MediaColumns.WIDTH)
            val iH = c.getColumnIndex(MediaStore.MediaColumns.HEIGHT)
            val iName = c.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
            val iMime = c.getColumnIndex(MediaStore.MediaColumns.MIME_TYPE)
            val iBucket = c.getColumnIndex(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
            val iPath = c.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
            val iOri = c.getColumnIndex(MediaStore.MediaColumns.ORIENTATION)
            val iDur = if (isVideo) c.getColumnIndex(MediaStore.Video.VideoColumns.DURATION) else -1

            while (c.moveToNext()) {
                val relativePath = if (iPath >= 0) c.getString(iPath) ?: "" else ""
                if (isAppExportRelativePath(relativePath)) continue
                val id = c.getLong(iId)
                val taken = if (iTaken >= 0) c.getLong(iTaken) else 0L
                val modified = if (iMod >= 0) c.getLong(iMod) else 0L
                val added = if (iAdded >= 0) c.getLong(iAdded) else 0L
                val ms = dateOfRow(taken, modified, added)
                if (ms <= 0L) continue
                val size = if (iSize >= 0) c.getLong(iSize) else 0L
                if (size <= 0L) continue

                var w = if (iW >= 0) c.getInt(iW) else 0
                var h = if (iH >= 0) c.getInt(iH) else 0
                // MediaStore stores the raw (unrotated) pixel size next to an ORIENTATION column.
                // Photo.width/height describe the picture as displayed, so swap for 90 / 270.
                val ori = if (iOri >= 0 && !c.isNull(iOri)) c.getInt(iOri) else 0
                if (ori == 90 || ori == 270) { val t = w; w = h; h = t }

                val uriBase = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                val defaultMime = if (isVideo) "video/mp4" else "image/jpeg"
                emit(
                    Photo(
                        id = id,
                        uri = ContentUris.withAppendedId(uriBase, id),
                        dateMillis = ms,
                        sizeBytes = size,
                        width = w,
                        height = h,
                        name = if (iName >= 0) c.getString(iName) ?: "" else "",
                        bucket = relativePath,
                        mimeType = if (iMime >= 0) c.getString(iMime) ?: defaultMime else defaultMime,
                        durationMs = if (iDur >= 0) c.getLong(iDur) else 0L,
                        modifiedMillis = modified * 1000L,
                        bucketName = if (iBucket >= 0) c.getString(iBucket).orEmpty() else "",
                        takenMillis = taken.takeIf { it > 946_684_800_000L } ?: 0L,
                    ),
                )
            }
        }
    }

    fun buildBookShelf(
        context: Context,
        photos: List<Photo>,
        favoriteIds: Set<Long>,
        customBooks: List<CustomBookRecord> = emptyList(),
        nowMillis: Long = System.currentTimeMillis(),
        useThisMonthForMemories: Boolean = false,
    ): List<BookCollection> {
        if (photos.isEmpty()) return emptyList()
        val formats = LocalizedFormats(context)
        val res = context.resources
        val byId = photos.associateBy { it.id }
        val books = mutableListOf<BookCollection>()

        // 1. Custom Flipbooks created by user
        for (rec in customBooks) {
            val title = rec.title.ifBlank { context.getString(R.string.default_book_title) }
            val resolved = rec.photoIds.mapNotNull { byId[it] }
            if (resolved.isNotEmpty()) {
                books += BookCollection(
                    id = rec.id,
                    kind = BookKind.CUSTOM,
                    title = title,
                    wheelLabel = if (formats.chinese) title.take(4) else title,
                    subtitle = res.getQuantityString(R.plurals.book_selected_count, resolved.size, resolved.size),
                    year = null,
                    photos = resolved,
                    months = buildSpreadsForMixed(resolved),
                    defaultCover = pickBestCover(resolved),
                )
            }
        }

        // 2. On This Day special book (or this-month fallback when launched from the widget)
        val onThisDayPhotos = if (useThisMonthForMemories) thisMonthStills(photos, nowMillis) else onThisDay(photos, nowMillis)
        if (onThisDayPhotos.isNotEmpty()) {
            val nowDate = formats.dateOf(nowMillis)
            books += BookCollection(
                id = OnThisDayBookId,
                kind = BookKind.ON_THIS_DAY,
                title = context.getString(
                    if (useThisMonthForMemories) R.string.widget_memories_fallback else R.string.widget_memories_title,
                ),
                wheelLabel = context.getString(R.string.widget_memories_short),
                subtitle = if (useThisMonthForMemories) {
                    formats.monthYear(nowDate.year, nowDate.monthValue)
                } else {
                    formats.monthDay(nowDate)
                },
                year = null,
                photos = onThisDayPhotos,
                months = buildSpreadsForMixed(onThisDayPhotos),
                defaultCover = pickBestCover(onThisDayPhotos),
            )
        }

        // 3. Year books (newest first)
        val byYear = photos.groupBy { yearOf(it.dateMillis) }.entries.sortedByDescending { it.key }
        for ((year, list) in byYear) {
            val sorted = list.sortedByDescending { it.dateMillis }
            val spreads = buildYearMonths(year, sorted)
            books += BookCollection(
                id = "year:$year",
                kind = BookKind.YEAR,
                title = formats.digits(year),
                wheelLabel = formats.digits(year),
                subtitle = res.getQuantityString(R.plurals.photo_count, sorted.size, sorted.size),
                year = year,
                photos = sorted,
                months = spreads,
                defaultCover = pickBestCover(sorted),
            )
        }

        // 4. Favorites book
        val favs = photos.filter { it.id in favoriteIds }
        if (favs.isNotEmpty()) {
            books += BookCollection(
                id = "special:favorites",
                kind = BookKind.FAVORITES,
                title = context.getString(R.string.favorites),
                wheelLabel = context.getString(R.string.favorites),
                subtitle = res.getQuantityString(R.plurals.book_favorite_count, favs.size, favs.size),
                year = null,
                photos = favs,
                months = buildSpreadsForMixed(favs),
                defaultCover = pickBestCover(favs),
            )
        }

        // 5. All-time Anthology book
        if (byYear.size >= 2) {
            books += BookCollection(
                id = "special:anthology",
                kind = BookKind.ANTHOLOGY,
                title = context.getString(R.string.book_all_memories),
                wheelLabel = context.getString(R.string.cleanup_all),
                subtitle = res.getQuantityString(R.plurals.photo_count, photos.size, photos.size),
                year = null,
                photos = photos,
                months = buildSpreadsForMixed(photos),
                defaultCover = pickBestCover(photos),
            )
        }

        return books
    }

    fun buildYearMonths(year: Int, yearPhotos: List<Photo>): List<MonthSpread> {
        // A year book always has all 12 months, including the empty ones.
        val grouped = yearPhotos.groupBy { monthOf(it.dateMillis) }
        return (1..12).map { month -> createMonthSpread(year, month, grouped[month].orEmpty()) }
    }

    private fun buildSpreadsForMixed(photos: List<Photo>): List<MonthSpread> {
        return photos
            .groupBy { yearOf(it.dateMillis) to monthOf(it.dateMillis) }
            .entries
            .sortedWith(compareByDescending<Map.Entry<Pair<Int, Int>, List<Photo>>> { it.key.first }.thenByDescending { it.key.second })
            .map { (ym, list) -> createMonthSpread(ym.first, ym.second, list) }
    }

    private fun createMonthSpread(year: Int, month: Int, list: List<Photo>): MonthSpread {
        val sorted = list.sortedBy { it.dateMillis }
        val dayMap = sorted.groupBy { dayOf(it.dateMillis) }
        val cal = Calendar.getInstance().apply {
            set(Calendar.YEAR, year)
            set(Calendar.MONTH, month - 1)
            set(Calendar.DAY_OF_MONTH, 1)
        }
        val daysInMonth = cal.getActualMaximum(Calendar.DAY_OF_MONTH)
        val dowSun1 = cal.get(Calendar.DAY_OF_WEEK)
        val firstDayMon0 = (dowSun1 + 5) % 7
        return MonthSpread(
            year = year,
            month = month,
            photos = sorted,
            days = dayMap,
            daysInMonth = daysInMonth,
            firstDayOfWeekMon = firstDayMon0,
        )
    }

    fun onThisDay(photos: List<Photo>, now: Long = System.currentTimeMillis()): List<Photo> {
        val today = calendarOf(now)
        val month = today.get(Calendar.MONTH)
        val day = today.get(Calendar.DAY_OF_MONTH)
        val thisYear = today.get(Calendar.YEAR)
        return photos.filter {
            today.timeInMillis = it.dateMillis
            today.get(Calendar.MONTH) == month &&
                today.get(Calendar.DAY_OF_MONTH) == day &&
                today.get(Calendar.YEAR) < thisYear
        }
    }

    internal fun thisMonthStills(photos: List<Photo>, now: Long): List<Photo> {
        val cal = calendarOf(now)
        val month = cal.get(Calendar.MONTH)
        val year = cal.get(Calendar.YEAR)
        return photos.filter {
            cal.timeInMillis = it.dateMillis
            !it.isVideo && cal.get(Calendar.MONTH) == month && cal.get(Calendar.YEAR) == year
        }
    }

    internal fun pickBestCover(photos: List<Photo>): Photo {
        return photos.firstOrNull { !it.isScreenshot && it.width >= 1000 && it.height >= 1000 }
            ?: photos.firstOrNull { !it.isScreenshot }
            ?: photos.first()
    }

    fun readExif(context: Context, photo: Photo): ExifMeta {
        val formats = LocalizedFormats(context)
        val locale = formats.locale
        var camera: String? = null
        var lens: String? = null
        var focal: String? = null
        var aperture: String? = null
        var shutter: String? = null
        var iso: String? = null

        runCatching {
            context.contentResolver.openInputStream(photo.uri)?.use { stream ->
                val exif = ExifInterface(stream)
                val make = exif.getAttribute(ExifInterface.TAG_MAKE)?.trim()
                val model = exif.getAttribute(ExifInterface.TAG_MODEL)?.trim()
                camera = when {
                    !model.isNullOrEmpty() && !make.isNullOrEmpty() && !model.startsWith(make, ignoreCase = true) ->
                        "$make $model"
                    !model.isNullOrEmpty() -> model
                    !make.isNullOrEmpty() -> make
                    else -> null
                }
                lens = exif.getAttribute(ExifInterface.TAG_LENS_MODEL)?.trim()
                val fl35 = exif.getAttributeInt(ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM, 0)
                val flRaw = exif.getAttributeDouble(ExifInterface.TAG_FOCAL_LENGTH, 0.0)
                focal = when {
                    fl35 > 0 -> String.format(locale, "%dmm", fl35)
                    flRaw > 0.0 -> String.format(locale, "%.0fmm", flRaw)
                    else -> null
                }
                val fNum = exif.getAttributeDouble(ExifInterface.TAG_F_NUMBER, 0.0)
                if (fNum > 0.0) aperture = String.format(locale, "f/%.1f", fNum)

                val exp = exif.getAttributeDouble(ExifInterface.TAG_EXPOSURE_TIME, 0.0)
                if (exp > 0.0) {
                    shutter = if (exp >= 1.0) {
                        String.format(locale, "%.1fs", exp)
                    } else {
                        String.format(locale, "1/%ds", (1.0 / exp).toInt().coerceAtLeast(1))
                    }
                }
                val isoVal = exif.getAttribute(ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY)
                    ?: exif.getAttribute(ExifInterface.TAG_ISO_SPEED)
                if (!isoVal.isNullOrBlank()) iso = "ISO $isoVal"
            }
        }

        val res = if (photo.width > 0 && photo.height > 0) context.getString(R.string.resolution, photo.width, photo.height)
        else context.getString(R.string.resolution_unknown)
        val folder = photo.bucket.trimEnd('/').substringAfterLast('/').ifBlank { context.getString(R.string.library) }

        return ExifMeta(
            camera = camera,
            lens = lens,
            focalLength = focal,
            aperture = aperture,
            shutter = shutter,
            iso = iso,
            dateFormatted = formats.dateTime(photo.dateMillis),
            resolution = res,
            sizeFormatted = formats.size(photo.sizeBytes),
            folder = folder,
        )
    }

    fun yearOf(ms: Long): Int = calendarOf(ms).get(Calendar.YEAR)
    fun monthOf(ms: Long): Int = calendarOf(ms).get(Calendar.MONTH) + 1
    fun dayOf(ms: Long): Int = calendarOf(ms).get(Calendar.DAY_OF_MONTH)
}
