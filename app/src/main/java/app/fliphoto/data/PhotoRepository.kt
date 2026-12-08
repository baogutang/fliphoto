package app.fliphoto.data

import android.content.ContentUris
import android.content.Context
import android.provider.MediaStore
import androidx.exifinterface.media.ExifInterface
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

data class MemoryBookLabels(val title: String, val wheelLabel: String, val subtitle: String)

object PhotoRepository {

    internal const val OnThisDayBookId = "special:onthisday"

    private val monthEn = arrayOf(
        "", "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    )
    private val monthShortEn = arrayOf(
        "", "JAN", "FEB", "MAR", "APR", "MAY", "JUN",
        "JUL", "AUG", "SEP", "OCT", "NOV", "DEC",
    )
    private val monthCn = arrayOf(
        "", "一月", "二月", "三月", "四月", "五月", "六月",
        "七月", "八月", "九月", "十月", "十一月", "十二月",
    )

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

    private fun queryCollection(
        context: Context,
        base: android.net.Uri,
        isVideo: Boolean,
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

        context.contentResolver.query(base, cols.toTypedArray(), null, null, order)?.use { c ->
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
                val id = c.getLong(iId)
                val taken = if (iTaken >= 0) c.getLong(iTaken) else 0L
                val modified = if (iMod >= 0) c.getLong(iMod) else 0L
                val added = if (iAdded >= 0) c.getLong(iAdded) else 0L
                val ms = when {
                    taken > 946_684_800_000L -> taken
                    modified > 946_684_800L -> modified * 1000L
                    added > 0L -> added * 1000L
                    else -> 0L
                }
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
                        bucket = if (iPath >= 0) c.getString(iPath) ?: "" else "",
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
        photos: List<Photo>,
        favoriteIds: Set<Long>,
        customBooks: List<CustomBookRecord> = emptyList(),
        nowMillis: Long = System.currentTimeMillis(),
        useThisMonthForMemories: Boolean = false,
        memoryLabels: MemoryBookLabels? = null,
    ): List<BookCollection> {
        if (photos.isEmpty()) return emptyList()
        val byId = photos.associateBy { it.id }
        val books = mutableListOf<BookCollection>()

        // 1. Custom Flipbooks created by user
        for (rec in customBooks) {
            val resolved = rec.photoIds.mapNotNull { byId[it] }
            if (resolved.isNotEmpty()) {
                books += BookCollection(
                    id = rec.id,
                    kind = BookKind.CUSTOM,
                    title = rec.title,
                    wheelLabel = rec.title.take(4),
                    subtitle = "${resolved.size} 张精选照片",
                    year = null,
                    photos = resolved,
                    months = buildSpreadsForMixed(resolved),
                    defaultCover = pickBestCover(resolved),
                )
            }
        }

        // 2. On This Day special book
        val onThisDayPhotos = if (useThisMonthForMemories) thisMonthStills(photos, nowMillis) else onThisDay(photos, nowMillis)
        if (onThisDayPhotos.isNotEmpty()) {
            val cal = calendarOf(nowMillis)
            val m = cal.get(Calendar.MONTH) + 1
            val d = cal.get(Calendar.DAY_OF_MONTH)
            books += BookCollection(
                id = OnThisDayBookId,
                kind = BookKind.ON_THIS_DAY,
                title = memoryLabels?.title ?: "那年今日",
                wheelLabel = memoryLabels?.wheelLabel ?: "今日",
                subtitle = memoryLabels?.subtitle ?: "${m}月${d}日",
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
                title = "$year",
                wheelLabel = "$year",
                subtitle = "${sorted.size} 张照片",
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
                title = "收藏",
                wheelLabel = "收藏",
                subtitle = "${favs.size} 张收藏",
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
                title = "全部回忆",
                wheelLabel = "全部",
                subtitle = "${photos.size} 张照片",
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
            labelCn = monthCn.getOrElse(month) { "${month}月" },
            labelEn = monthEn.getOrElse(month) { "Month $month" },
            shortEn = monthShortEn.getOrElse(month) { "$month" },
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

    private fun pickBestCover(photos: List<Photo>): Photo {
        return photos.firstOrNull { !it.isScreenshot && it.width >= 1000 && it.height >= 1000 }
            ?: photos.firstOrNull { !it.isScreenshot }
            ?: photos.first()
    }

    fun readExif(context: Context, photo: Photo): ExifMeta {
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
                    fl35 > 0 -> "${fl35}mm"
                    flRaw > 0.0 -> String.format(Locale.US, "%.0fmm", flRaw)
                    else -> null
                }
                val fNum = exif.getAttributeDouble(ExifInterface.TAG_F_NUMBER, 0.0)
                if (fNum > 0.0) aperture = String.format(Locale.US, "f/%.1f", fNum)

                val exp = exif.getAttributeDouble(ExifInterface.TAG_EXPOSURE_TIME, 0.0)
                if (exp > 0.0) {
                    shutter = if (exp >= 1.0) {
                        String.format(Locale.US, "%.1fs", exp)
                    } else {
                        "1/${(1.0 / exp).toInt().coerceAtLeast(1)}s"
                    }
                }
                val isoVal = exif.getAttribute(ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY)
                    ?: exif.getAttribute(ExifInterface.TAG_ISO_SPEED)
                if (!isoVal.isNullOrBlank()) iso = "ISO $isoVal"
            }
        }

        val fmt = SimpleDateFormat("yyyy.MM.dd HH:mm", Locale.getDefault())
        val res = if (photo.width > 0 && photo.height > 0) "${photo.width} × ${photo.height}" else "未知分辨率"
        val folder = photo.bucket.trimEnd('/').substringAfterLast('/').ifBlank { "相册" }

        return ExifMeta(
            camera = camera,
            lens = lens,
            focalLength = focal,
            aperture = aperture,
            shutter = shutter,
            iso = iso,
            dateFormatted = fmt.format(Date(photo.dateMillis)),
            resolution = res,
            sizeFormatted = humanBytes(photo.sizeBytes),
            folder = folder,
        )
    }

    fun yearOf(ms: Long): Int = calendarOf(ms).get(Calendar.YEAR)
    fun monthOf(ms: Long): Int = calendarOf(ms).get(Calendar.MONTH) + 1
    fun dayOf(ms: Long): Int = calendarOf(ms).get(Calendar.DAY_OF_MONTH)

    fun formatMonthDay(ms: Long): String {
        val c = calendarOf(ms)
        return "${c.get(Calendar.MONTH) + 1}.${c.get(Calendar.DAY_OF_MONTH)}"
    }

    fun formatDateShort(ms: Long): String {
        val c = calendarOf(ms)
        return String.format(
            Locale.US,
            "%04d.%02d.%02d",
            c.get(Calendar.YEAR),
            c.get(Calendar.MONTH) + 1,
            c.get(Calendar.DAY_OF_MONTH),
        )
    }

    /**
     * File sizes everywhere in the app (wheel cards, the delete pill, the detail view, settings):
     * 1024-based; under 10 of a unit one decimal ("540 KB", "1.8 MB"), from 10 on whole numbers
     * ("29 MB"), gigabytes always one decimal ("2.3 GB").
     */
    fun humanBytes(bytes: Long): String {
        if (bytes <= 0L) return "0 MB"
        val kb = bytes / 1024.0
        if (kb < 1024.0) return if (kb < 10.0) String.format(Locale.US, "%.1f KB", kb) else "${kb.roundToInt()} KB"
        val mb = kb / 1024.0
        if (mb < 1024.0) return if (mb < 10.0) String.format(Locale.US, "%.1f MB", mb) else "${mb.roundToInt()} MB"
        return String.format(Locale.US, "%.1f GB", mb / 1024.0)
    }
}
