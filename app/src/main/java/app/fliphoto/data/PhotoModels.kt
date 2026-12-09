package app.fliphoto.data

import android.net.Uri
import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import app.fliphoto.R
import java.util.Calendar

@Immutable
data class Photo(
    val id: Long,
    val uri: Uri,
    val dateMillis: Long,
    val sizeBytes: Long,
    val width: Int,
    val height: Int,
    val name: String,
    val bucket: String,
    val mimeType: String = "image/jpeg",
    /** Video length in ms; 0 for still images. */
    val durationMs: Long = 0L,
    /** DATE_MODIFIED in ms (0 if unknown). Used with [id] as a cache key for derived data. */
    val modifiedMillis: Long = 0L,
    val bucketName: String = "",
    /** Actual DATE_TAKEN, without a fallback to file timestamps. */
    val takenMillis: Long = dateMillis,
) {
    val isVideo: Boolean
        get() = mimeType.startsWith("video/")

    val aspectRatio: Float
        get() = if (width > 0 && height > 0) width.toFloat() / height.toFloat() else 0.75f

    val isScreenshot: Boolean
        get() = bucket.contains("screenshot", ignoreCase = true) ||
            name.contains("screenshot", ignoreCase = true) ||
            name.contains("screen_", ignoreCase = true) ||
            bucket.contains("截屏", ignoreCase = true)

    val isLarge: Boolean
        get() = sizeBytes >= 6L * 1024L * 1024L

    val megapixels: Float
        get() = (width.toLong() * height.toLong()) / 1_000_000f
}

@Immutable
data class ExifMeta(
    val camera: String?,
    val lens: String?,
    val focalLength: String?,
    val aperture: String?,
    val shutter: String?,
    val iso: String?,
    val dateFormatted: String,
    val resolution: String,
    val sizeFormatted: String,
    val folder: String,
)

/**
 * Curated jewel-toned hardcover back-board & spine edge palette.
 * Vivid, unmistakable against pure OLED black and pure white paper edges.
 */
enum class BookSpineColor(@StringRes val label: Int, val color: Color, val deepColor: Color) {
    SAFFRON(R.string.spine_saffron, Color(0xFFF2C94C), Color(0xFFC99D24)),
    VERMILION(R.string.spine_vermilion, Color(0xFFE85D4A), Color(0xFFB83B2B)),
    MEADOW(R.string.spine_meadow, Color(0xFF5EC46D), Color(0xFF399446)),
    COBALT(R.string.spine_cobalt, Color(0xFF4D8DF5), Color(0xFF2C61BA)),
    IRIS(R.string.spine_iris, Color(0xFF9373F5), Color(0xFF684AC4)),
    TANGERINE(R.string.spine_tangerine, Color(0xFFF08A4B), Color(0xFFC26227)),
    ROSE(R.string.spine_rose, Color(0xFFE86B8B), Color(0xFFB84564)),
    OBSIDIAN(R.string.spine_obsidian, Color(0xFF34353C), Color(0xFF1D1E22)),
}

enum class BookCoverLayout(@StringRes val label: Int) {
    DEPTH_MAGAZINE(R.string.cover_depth_magazine),
    POLAROID_STACK(R.string.cover_polaroid_stack),
    QUARTET_GRID(R.string.cover_quartet_grid),
    MOSAIC_NINE(R.string.cover_mosaic_nine),
}

@Immutable
data class BookCoverConfig(
    val spineColor: BookSpineColor = BookSpineColor.SAFFRON,
    val layout: BookCoverLayout = BookCoverLayout.DEPTH_MAGAZINE,
    val customPhotoId: Long? = null,
    val customTitle: String = "",
)

@Immutable
data class CustomBookRecord(
    val id: String,
    val title: String,
    val photoIds: List<Long>,
    val spineColor: BookSpineColor = BookSpineColor.IRIS,
    val createdAt: Long = System.currentTimeMillis(),
)

enum class BookKind {
    YEAR,
    ON_THIS_DAY,
    CUSTOM,
    FAVORITES,
    ANTHOLOGY,
}

@Immutable
data class MonthSpread(
    val year: Int,
    val month: Int, // 1..12
    val photos: List<Photo>,
    val days: Map<Int, List<Photo>>,
    val daysInMonth: Int,
    val firstDayOfWeekMon: Int, // 0=Mon .. 6=Sun
)

@Immutable
data class BookCollection(
    val id: String,
    val kind: BookKind,
    val title: String,
    val wheelLabel: String,
    val subtitle: String,
    val year: Int?,
    val photos: List<Photo>,
    val months: List<MonthSpread>,
    val defaultCover: Photo,
) {
    val pageThicknessScore: Float
        get() = ((photos.size.coerceIn(6, 300) - 6) / 294f).coerceIn(0.22f, 1f)
}

enum class YearbookTemplate(
    @StringRes val label: Int,
    @StringRes val tagline: Int,
    val paperColor: Color,
    val inkColor: Color,
    val accentColor: Color,
) {
    EDITORIAL(
        label = R.string.template_editorial,
        tagline = R.string.tagline_editorial,
        paperColor = Color(0xFFFCFBF9),
        inkColor = Color(0xFF141416),
        accentColor = Color(0xFFE85D4A),
    ),
    FILM_POETRY(
        label = R.string.template_film_poetry,
        tagline = R.string.tagline_film_poetry,
        paperColor = Color(0xFF111114),
        inkColor = Color(0xFFF7F6F3),
        accentColor = Color(0xFFF2C94C),
    ),
    CALENDAR_365(
        label = R.string.template_calendar_365,
        tagline = R.string.tagline_calendar_365,
        paperColor = Color(0xFFFCFBF9),
        inkColor = Color(0xFF141416),
        accentColor = Color(0xFF5EC46D),
    ),
    POLAROID_DIARY(
        label = R.string.template_polaroid_diary,
        tagline = R.string.tagline_polaroid_diary,
        paperColor = Color(0xFFF3F1EC),
        inkColor = Color(0xFF1C1B19),
        accentColor = Color(0xFF4D8DF5),
    ),
}

fun calendarOf(ms: Long): Calendar = Calendar.getInstance().apply { timeInMillis = ms }
