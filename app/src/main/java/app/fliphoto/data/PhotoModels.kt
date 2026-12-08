package app.fliphoto.data

import android.net.Uri
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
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
enum class BookSpineColor(val label: String, val color: Color, val deepColor: Color) {
    SAFFRON("暖黄", Color(0xFFF2C94C), Color(0xFFC99D24)),
    VERMILION("朱红", Color(0xFFE85D4A), Color(0xFFB83B2B)),
    MEADOW("森绿", Color(0xFF5EC46D), Color(0xFF399446)),
    COBALT("钴蓝", Color(0xFF4D8DF5), Color(0xFF2C61BA)),
    IRIS("鸢尾", Color(0xFF9373F5), Color(0xFF684AC4)),
    TANGERINE("橘橙", Color(0xFFF08A4B), Color(0xFFC26227)),
    ROSE("绯红", Color(0xFFE86B8B), Color(0xFFB84564)),
    OBSIDIAN("曜黑", Color(0xFF34353C), Color(0xFF1D1E22)),
}

enum class BookCoverLayout(val label: String) {
    DEPTH_MAGAZINE("景深封面"),
    POLAROID_STACK("拍立得"),
    QUARTET_GRID("四格拼图"),
    MOSAIC_NINE("九宫格"),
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
    val labelCn: String,
    val labelEn: String,
    val shortEn: String,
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

@Immutable
data class PlacedSticker(
    val id: String,
    val pageKey: String,
    val filePath: String,
    val xFrac: Float = 0.72f,
    val yFrac: Float = 0.28f,
    val scale: Float = 1f,
    val rotationDeg: Float = -6f,
)

@Immutable
data class AuraPalette(
    val primary: Color,
    val secondary: Color,
    val accent: Color,
) {
    companion object {
        val DefaultDark = AuraPalette(
            primary = Color(0xFF1D1D24),
            secondary = Color(0xFF121216),
            accent = Color(0xFFF2C94C),
        )
        val DefaultPaper = AuraPalette(
            primary = Color(0xFFE7E5DF),
            secondary = Color(0xFFDCD9D0),
            accent = Color(0xFFE85D4A),
        )
    }
}

enum class YearbookTemplate(
    val label: String,
    val tagline: String,
    val paperColor: Color,
    val inkColor: Color,
    val accentColor: Color,
) {
    EDITORIAL_DEPTH(
        label = "景深画报",
        tagline = "杂志大片",
        paperColor = Color(0xFFFCFBF9),
        inkColor = Color(0xFF141416),
        accentColor = Color(0xFFE85D4A),
    ),
    FILM_POETRY(
        label = "暗房胶片",
        tagline = "胶片质感",
        paperColor = Color(0xFF111114),
        inkColor = Color(0xFFF7F6F3),
        accentColor = Color(0xFFF2C94C),
    ),
    CALENDAR_365(
        label = "时光日历",
        tagline = "按月记录",
        paperColor = Color(0xFFFCFBF9),
        inkColor = Color(0xFF141416),
        accentColor = Color(0xFF5EC46D),
    ),
    POLAROID_DIARY(
        label = "相纸手账",
        tagline = "拍立得手账",
        paperColor = Color(0xFFF3F1EC),
        inkColor = Color(0xFF1C1B19),
        accentColor = Color(0xFF4D8DF5),
    ),
}

fun calendarOf(ms: Long): Calendar = Calendar.getInstance().apply { timeInMillis = ms }
