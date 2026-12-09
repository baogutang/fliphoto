package app.fliphoto.stage

import android.content.Context
import android.icu.number.NumberFormatter
import android.icu.number.Precision
import android.icu.text.DateFormatSymbols
import android.icu.util.MeasureUnit
import android.os.LocaleList
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.R
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.Month
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DecimalStyle
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Locale
import kotlin.math.roundToInt

/** Formatters and calendar labels for the language of the app's resources. */
internal class LocalizedFormats(
    private val context: Context,
    locales: LocaleList = context.resources.configuration.locales,
) {
    val locale = localeOf(locales)
    val chinese = locale.language == "zh"

    private val digits = DecimalStyle.of(locale)
    private val chineseSymbols by lazy { DateFormatSymbols(Locale.SIMPLIFIED_CHINESE) }
    private val fullMonths by lazy {
        if (chinese) chineseSymbols.getMonths(DateFormatSymbols.STANDALONE, DateFormatSymbols.WIDE).toList()
        else Month.values().map { it.getDisplayName(TextStyle.FULL, locale) }
    }
    private val shortMonths by lazy {
        if (chinese) fullMonths else Month.values().map { it.getDisplayName(TextStyle.SHORT, locale) }
    }
    val weekdays by lazy {
        if (chinese) {
            val names = chineseSymbols.getWeekdays(DateFormatSymbols.STANDALONE, DateFormatSymbols.NARROW)
            DayOfWeek.values().map { names[it.value % 7 + 1] }
        } else {
            DayOfWeek.values().map { it.getDisplayName(TextStyle.SHORT, locale) }
        }
    }

    private val dateFormat by lazy {
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).withDecimalStyle(digits)
    }
    private val exportDateFormat by lazy { if (chinese) pattern("yyyy.MM.dd") else dateFormat }
    private val dateTimeFormat by lazy {
        if (chinese) pattern("yyyy.MM.dd HH:mm")
        else DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            .withLocale(locale).withDecimalStyle(digits)
    }
    private val compactDateFormat by lazy {
        if (chinese) pattern("M.d")
        else pattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "Md").replace('/', '.'))
    }
    private val zone by lazy { ZoneId.systemDefault() }
    private val number by lazy { NumberFormatter.withLocale(locale) }
    private val decimal by lazy { number.precision(Precision.fixedFraction(1)) }
    private val integer by lazy { number.precision(Precision.integer()) }
    private val percentage by lazy { integer.unit(MeasureUnit.PERCENT) }
    private val kb by lazy { context.getString(R.string.unit_kb) }
    private val mb by lazy { context.getString(R.string.unit_mb) }
    private val gb by lazy { context.getString(R.string.unit_gb) }
    private val sizePattern by lazy { context.getString(R.string.file_size) }

    private fun pattern(value: String) = DateTimeFormatter.ofPattern(value, locale).withDecimalStyle(digits)

    private val monthDayFormat by lazy { pattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "MMMd")) }

    fun dateOf(ms: Long): LocalDate = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()
    fun date(ms: Long): String = dateFormat.format(dateOf(ms))
    fun exportDate(date: LocalDate): String = exportDateFormat.format(date)
    fun dateTime(ms: Long): String = dateTimeFormat.format(Instant.ofEpochMilli(ms).atZone(zone))
    fun compactDate(date: LocalDate): String = compactDateFormat.format(date)
    fun month(month: Int, short: Boolean = false): String = (if (short) shortMonths else fullMonths)[month - 1]
    fun monthDay(date: LocalDate): String = monthDay(date.monthValue, date.dayOfMonth)
    fun monthDay(month: Int, day: Int): String =
        if (chinese) context.getString(R.string.date_month_day, digits(month), day)
        else monthDayFormat.format(LocalDate.of(2000, month, day))

    fun monthYear(year: Int, month: Int, short: Boolean = false): String =
        if (chinese) context.getString(R.string.month_year, year, digits(month))
        else monthYearFormat(short).format(YearMonth.of(year, month))

    private val longMonthYear by lazy { monthYearPattern("yMMMM") }
    private val shortMonthYear by lazy { monthYearPattern("yMMM") }
    private fun monthYearPattern(skeleton: String) = pattern(android.text.format.DateFormat.getBestDateTimePattern(locale, skeleton))
    private fun monthYearFormat(short: Boolean) = if (short) shortMonthYear else longMonthYear

    fun digits(value: Int, minWidth: Int = 1): String {
        val ascii = value.toString().padStart(minWidth, '0')
        val offset = digits.zeroDigit - '0'
        return if (offset == 0) ascii else ascii.map { if (it in '0'..'9') it + offset else it }.joinToString("")
    }

    fun count(value: Int): String = integer.format(value.toLong()).toString()
    fun percent(fraction: Double): String = percentage.format(fraction * 100).toString()

    fun duration(seconds: Long, showHours: Boolean = true): String {
        val s = seconds.coerceAtLeast(0L)
        val h = s / 3600
        val m = s % 3600 / 60
        val sec = s % 60
        return if (showHours && h > 0) String.format(locale, "%d:%02d:%02d", h, m, sec)
        else String.format(locale, "%d:%02d", s / 60, sec)
    }

    /** Preserve the app's 1024-based thresholds and rounding across displays. */
    fun sizeParts(bytes: Long): Pair<String, String> {
        if (bytes <= 0L) return count(0) to mb
        val kib = bytes / 1024.0
        val mib = kib / 1024.0
        val (value, unit) = when {
            kib < 1024 -> kib to kb
            mib < 1024 -> mib to mb
            else -> mib / 1024.0 to gb
        }
        val formatted = if (value < 10 || unit == gb) decimal.format(value).toString() else count(value.roundToInt())
        return formatted to unit
    }

    fun size(bytes: Long): String {
        val (value, unit) = sizeParts(bytes)
        return String.format(locale, sizePattern, value, unit)
    }

    companion object {
        fun localeOf(locales: LocaleList): Locale {
            for (index in 0 until locales.size()) {
                val locale = locales[index]
                if (locale.language == "en" || locale.language == "zh") return locale
            }
            return Locale.US
        }
    }
}

@Composable
internal fun rememberLocalizedFormats(): LocalizedFormats {
    val context = LocalContext.current
    val locales = LocalConfiguration.current.locales
    return remember(context, locales) { LocalizedFormats(context, locales) }
}
