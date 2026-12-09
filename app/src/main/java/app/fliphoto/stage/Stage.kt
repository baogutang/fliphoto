package app.fliphoto.stage

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.DeviceFontFamilyName
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/**
 * FliPhoto shared visual tokens. See DESIGN.md.
 *
 * Two atmospheres only:
 *  - [Paper]: light stage (home wheel, book, cover picker, settings).
 *  - [Night]: pure black stage (photo wheel, photo detail).
 *
 * Every screen takes its colours from here. Do not add per-screen colour literals for
 * anything that already has a token.
 */
object Stage {

    @Immutable
    data class Atmosphere(
        val isDark: Boolean,
        /** Full-screen background. */
        val bg: Color,
        /** Main text. */
        val ink: Color,
        /** Secondary text (sizes, sub labels). */
        val inkSoft: Color,
        /** Far / unselected wheel labels. */
        val inkFaint: Color,
        /** Fill of the round chrome buttons and pills. */
        val chromeFill: Color,
        /** Icon / text colour on chrome buttons. */
        val chromeInk: Color,
        /** Soft shadow under chrome buttons (alpha included). */
        val chromeShadow: Color,
    )

    val Paper = Atmosphere(
        isDark = false,
        bg = Color(0xFFF5F5F5),
        ink = Color(0xFF111111),
        inkSoft = Color(0xFF6E6E73),
        inkFaint = Color(0xFFA9A9AE),
        chromeFill = Color(0xFFFFFFFF),
        chromeInk = Color(0xFF111111),
        chromeShadow = Color(0x14000000),
    )

    val Night = Atmosphere(
        isDark = true,
        bg = Color(0xFF000000),
        ink = Color(0xFFFFFFFF),
        inkSoft = Color(0xFF8E8E93),
        inkFaint = Color(0xFF5A5A5F),
        chromeFill = Color(0xFF1F1F21),
        chromeInk = Color(0xFFFFFFFF),
        chromeShadow = Color(0x00000000),
    )

    // --- Paper (book pages) ---
    val PageFront = Color(0xFFFEFEFE)
    /** Back side of a turning leaf / page-stack edges. */
    val PageBack = Color(0xFFF2F2F2)
    val PageGridLine = Color(0x1F000000)
    val PageInk = Color(0xFF1C1C1E)
    val WeekendRed = Color(0xFFD0353A)

    // --- Actions ---
    val Delete = Color(0xFFE53D34)
    val Keep = Color(0xFF2A292A)
    val Favorite = Color(0xFFF5C518)
    val Selected = Color(0xFF33C758)

    // --- Backdrop light blobs on Paper (drawn very soft, large radius) ---
    val BlobViolet = Color(0xFFD5A4F7)
    val BlobLemon = Color(0xFFF1F896)
    val BlobPink = Color(0xFFFA8690)
    val BlobPeach = Color(0xFFF8C89A)

    /** Month theme colours, index 0 = January. Used for month name, header chips, month number. */
    val MonthColors: List<Color> = listOf(
        Color(0xFFD9534F), // 1
        Color(0xFFD3A24D), // 2
        Color(0xFF4FA58A), // 3
        Color(0xFFD9668C), // 4
        Color(0xFF4C8FD6), // 5
        Color(0xFF3FA7A0), // 6
        Color(0xFF9A6BB0), // 7
        Color(0xFFE0784F), // 8
        Color(0xFFB98B5E), // 9
        Color(0xFFC9503F), // 10
        Color(0xFF8D7BC8), // 11
        Color(0xFF3E8FA3), // 12
    )

    fun monthColor(month1to12: Int): Color = MonthColors[(month1to12 - 1).coerceIn(0, 11)]

    // --- Type ---
    /** Heavy serif numerals: years, dates ("8.30"), month numbers ("08"). */
    val NumeralFamily: FontFamily = PlayfairDisplay

    fun numeral(size: TextUnit, color: Color = Color.Unspecified): TextStyle = TextStyle(
        fontFamily = NumeralFamily,
        fontWeight = FontWeight.Black,
        fontSize = size,
        lineHeight = size,
        letterSpacing = (-0.01f * size.value).sp,
        color = color,
    )

    /**
     * System sans with the weight pinned through the variable-font axis.
     *
     * Plain `fontWeight = Bold` on the default family is not enough: phones that let the user
     * set a global font weight (ColorOS, for one) shift every weight lighter, and titles come
     * out thin. Asking the device font for an explicit `wght` gives the weight we designed for.
     * Where the system font is not variable the setting is ignored and normal matching applies.
     */
    private fun deviceSans(weight: FontWeight): Font = Font(
        familyName = DeviceFontFamilyName("sans-serif"),
        weight = weight,
        variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight)),
    )

    val SansFamily: FontFamily = FontFamily(
        deviceSans(FontWeight.Normal),
        deviceSans(FontWeight.Medium),
        deviceSans(FontWeight.SemiBold),
        deviceSans(FontWeight.Bold),
        deviceSans(FontWeight.ExtraBold),
        deviceSans(FontWeight.Black),
    )

    @Composable
    fun title(size: TextUnit, color: Color = Color.Unspecified): TextStyle {
        val locales = LocalConfiguration.current.locales
        val chinese = remember(locales) { LocalizedFormats.localeOf(locales).language == "zh" }
        return title(size, color, chinese)
    }

    /** Titles use the heavy display face in English and the system sans in Chinese. */
    internal fun title(size: TextUnit, color: Color = Color.Unspecified, chinese: Boolean): TextStyle = TextStyle(
        fontFamily = if (chinese) SansFamily else PlayfairDisplay,
        fontWeight = FontWeight.ExtraBold,
        fontSize = size,
        lineHeight = size * 1.2f,
        color = color,
    )

    /** Small print and running text. Use [SansFamily] directly for any other weight. */
    fun body(size: TextUnit, color: Color = Color.Unspecified): TextStyle = TextStyle(
        fontFamily = SansFamily,
        fontWeight = FontWeight.Medium,
        fontSize = size,
        lineHeight = size * 1.35f,
        color = color,
    )

    // --- Motion ---
    /** Spring used when something settles onto a detent (wheel snap, card return). */
    const val SettleStiffness = 320f
    const val SettleDamping = 0.86f
    /** Page turn completion duration bounds in ms (velocity-scaled between the two). */
    const val FlipMinMs = 220
    const val FlipMaxMs = 380
}
