package app.fliphoto.lab

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.LocaleList
import android.os.SystemClock
import android.util.Log
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.stage.Stage
import app.fliphoto.widget.WidgetComposer
import app.fliphoto.widget.WidgetDp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.time.LocalDate
import java.time.YearMonth
import java.util.Locale

/**
 * Widget lab: every widget at several sizes, light and dark, drawn by the widgets' own code (the
 * shelf once: it is transparent, the same on both).
 *
 *   -e screen widgets [-e kind calendar|spread|memories|shelf] [-e mode data|sample|single|none]
 *                     [-e theme light|dark] [-e month 2025-03] [-e days 4] [-e books 2] [-e only phone]
 *                     [-e save 1] [-e tag name]
 *     sample: sample photos (debug assets); single: sample photos, one memory; none: no photo access
 *     days: sample calendar with photos on that many days; books: sample shelf of that many books
 *     only phone: only the sizes of the user's phone
 *     save 1: also writes every tile as PNG to <external files>/widget_lab/ (tag: added to the names)
 *   -e screen widgets -e export 1   writes the picker previews (sample photos, en + zh, light + dark)
 *                                   to <external files>/widget_previews/
 *   -e screen widgets -e pin calendar|spread|memories|shelf   asks the launcher to add that widget
 */
@Composable
internal fun LabWidgets(env: LabEnv) {
    val context = LocalContext.current
    val kind = env.args["kind"]
    val mode = env.args["mode"] ?: "data"
    val month = env.args["month"]?.let { runCatching { YearMonth.parse(it) }.getOrNull() }
    val save = env.args["save"] == "1"
    val days = env.args["days"]?.toIntOrNull()
    val books = env.args["books"]?.toIntOrNull()
    val only = env.args["only"]
    val tag = env.args["tag"]?.let { "_$it" }.orEmpty()
    val themes = when (env.args["theme"]) {
        "light" -> listOf(false)
        "dark" -> listOf(true)
        else -> listOf(false, true)
    }
    var tiles by remember { mutableStateOf<List<Tile>>(emptyList()) }
    var status by remember { mutableStateOf("…") }
    LaunchedEffect(Unit) {
        val provider = when (env.args["pin"]) {
            "calendar" -> app.fliphoto.widget.CalendarBookWidget::class.java
            "spread" -> app.fliphoto.widget.MemoriesSpreadWidget::class.java
            "memories" -> app.fliphoto.widget.MemoriesWidget::class.java
            "shelf" -> app.fliphoto.widget.BookshelfWidget::class.java
            else -> null
        }
        if (provider != null) {
            val ok = android.appwidget.AppWidgetManager.getInstance(context)
                .requestPinAppWidget(android.content.ComponentName(context, provider), null, null)
            Log.i("FpWidgetLab", "pin ${provider.simpleName}: $ok")
        }
    }
    LaunchedEffect(kind, mode) {
        val t0 = SystemClock.elapsedRealtime()
        tiles = withContext(Dispatchers.IO) {
            if (env.args["export"] == "1") status = exportPreviews(context)
            val samples = if (mode == "sample" || mode == "single") loadSamples(context) else null
            val dir = if (save) File(context.getExternalFilesDir(null), "widget_lab").apply { mkdirs() } else null
            buildList {
                for (spec in Specs) {
                    if (kind != null && spec.kind != kind) continue
                    if (only == "phone" && !spec.label.startsWith("phone")) continue
                    for (dark in if (spec.kind == "shelf") themes.take(1) else themes) {
                        val start = SystemClock.elapsedRealtime()
                        val bmp = runCatching { render(context, spec, dark, samples, mode, month, days, books) }
                            .onFailure { Log.w("FpWidgetLab", "render failed", it) }.getOrNull()
                        val ms = SystemClock.elapsedRealtime() - start
                        Log.i("FpWidgetLab", "${spec.kind} ${spec.label} dark=$dark ${bmp?.width}x${bmp?.height} ${(bmp?.allocationByteCount ?: 0) / 1024} KB $ms ms")
                        if (bmp != null) {
                            add(Tile("${spec.kind} ${spec.label} · ${bmp.width}×${bmp.height}", spec.size, dark, bmp))
                            if (dir != null) {
                                val theme = if (spec.kind == "shelf") "clear" else if (dark) "dark" else "light"
                                val name = "${spec.kind}_${spec.label.replace("×", "x").replace(" ", "_")}_${mode}${tag}_$theme.png"
                                File(dir, name).outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
                            }
                        }
                    }
                }
            }
        }
        if (status == "…") status = "${tiles.size} tiles · ${SystemClock.elapsedRealtime() - t0} ms"
        Log.i("FpWidgetLab", "done ${tiles.size} tiles")
    }
    Column(
        Modifier.fillMaxSize().background(Stage.Paper.bg).verticalScroll(rememberScrollState()).padding(vertical = 36.dp, horizontal = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text("widgets · $mode · $status", style = Stage.body(12.sp, Stage.Paper.inkSoft))
        for (tile in tiles) {
            Column {
                Box(
                    Modifier.size(tile.size.width.dp, tile.size.height.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(if (tile.dark) Color(0xFF201F1E) else Color(0xFFF4F3F1)),
                ) {
                    Image(tile.bitmap.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize())
                }
                Text(tile.label + if (tile.dark) " · dark" else "", style = Stage.body(10.sp, Stage.Paper.inkSoft))
            }
        }
    }
}

private class Tile(val label: String, val size: WidgetDp, val dark: Boolean, val bitmap: Bitmap)

/** A widget at [size] dp; [density]: px a dp (null: this device's), for the sizes of a particular phone. */
private class Spec(val kind: String, val label: String, val size: WidgetDp, val density: Float? = null)

/** At 3.5 px a dp (a 1440 px wide phone), the pixel sizes the user's launcher gives the widgets. */
private const val PhoneDensity = 3.5f
private fun phone(wPx: Int, hPx: Int) = WidgetDp(wPx / PhoneDensity, hPx / PhoneDensity)

/**
 * Sizes as a Pixel launcher gives them (portrait), then the user's phone's sizes in real pixels:
 * 4×2 is 1183 × 553 and 2×2 553 × 553 there (measured); 4×3 and 4×4 add one and two cells (about
 * 277 px each, estimated).
 */
private val Specs = listOf(
    Spec("calendar", "4×2", WidgetDp(340f, 170f)),
    Spec("calendar", "4×3", WidgetDp(340f, 260f)),
    Spec("calendar", "4×4", WidgetDp(340f, 350f)),
    Spec("calendar", "phone 4×4", phone(1183, 1106), PhoneDensity),
    Spec("calendar", "phone 4×3", phone(1183, 830), PhoneDensity),
    Spec("calendar", "phone 4×2", phone(1183, 553), PhoneDensity),
    Spec("spread", "4×2", WidgetDp(340f, 170f)),
    Spec("spread", "4×3", WidgetDp(340f, 260f)),
    Spec("spread", "phone 4×2", phone(1183, 553), PhoneDensity),
    Spec("memories", "2×2", WidgetDp(170f, 170f)),
    Spec("memories", "3×3", WidgetDp(250f, 260f)),
    Spec("memories", "phone 2×2", phone(553, 553), PhoneDensity),
    Spec("shelf", "2×2", WidgetDp(170f, 170f)),
    Spec("shelf", "3×2", WidgetDp(250f, 170f)),
    Spec("shelf", "4×2", WidgetDp(340f, 170f)),
    Spec("shelf", "4×3", WidgetDp(340f, 260f)),
    Spec("shelf", "phone 2×2", phone(553, 553), PhoneDensity),
    Spec("shelf", "phone 4×3", phone(1183, 830), PhoneDensity),
    Spec("shelf", "phone 4×2", phone(1183, 553), PhoneDensity),
)

private val SampleToday: LocalDate = LocalDate.of(2025, 5, 21)

private fun render(context: Context, spec: Spec, dark: Boolean, samples: WidgetComposer.Samples?, mode: String, month: YearMonth?, days: Int?, books: Int?): Bitmap {
    val plan = if (spec.density != null) WidgetComposer.plan(context, spec.size, density = spec.density) else WidgetComposer.plan(context, spec.size)
    return draw(context, spec.kind, plan, dark, samples, mode, month, days, books)
}

private fun draw(context: Context, kind: String, plan: app.fliphoto.widget.PxPlan, dark: Boolean, samples: WidgetComposer.Samples?, mode: String, month: YearMonth? = null, days: Int? = null, books: Int? = null): Bitmap {
    val today = if (samples != null) SampleToday else null
    val none = mode == "none"
    val count = if (mode == "single") 1 else 4
    return when (kind) {
        "calendar" -> WidgetComposer.calendar(context, plan, dark, samples, month ?: today?.let(YearMonth::from), today, none, days)
        "spread" -> WidgetComposer.wideMemory(context, plan, samples, today, none, count)
        "memories" -> WidgetComposer.smallMemory(context, plan, samples, today, none, minOf(count, 3))
        else -> WidgetComposer.shelf(context, plan, samples, today, none, books ?: 6)
    }
}

private fun loadSamples(context: Context): WidgetComposer.Samples =
    WidgetComposer.Samples(
        context.assets.list("widget_samples").orEmpty().sorted().mapNotNull { name ->
            runCatching { context.assets.open("widget_samples/$name").use { BitmapFactory.decodeStream(it) } }.getOrNull()
                ?.let { name.substringBeforeLast('.') to it }
        }.toMap(),
    )

/**
 * The packaged picker previews, sample photos only: the calendar in English and Chinese, light and
 * dark; the shelf (transparent, the same in both themes; its books carry years and their number of
 * photos) and the two "On This Day" widgets (the photo looks the same in both themes) in English
 * and Chinese.
 */
private fun exportPreviews(context: Context): String {
    val samples = loadSamples(context)
    if (samples.size == 0) return "no samples"
    val dir = File(context.getExternalFilesDir(null), "widget_previews").apply { mkdirs() }
    val wide = WidgetDp(340f, 170f)
    val square = WidgetDp(170f, 170f)
    val density = 3f
    var n = 0
    fun write(name: String, bmp: Bitmap) {
        File(dir, "$name.png").outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
        n++
    }
    for (lang in listOf("en", "zh")) {
        val config = Configuration(context.resources.configuration).apply { setLocales(LocaleList(Locale.forLanguageTag(if (lang == "zh") "zh-CN" else "en-US"))) }
        val c = context.createConfigurationContext(config)
        for (dark in listOf(false, true)) {
            write("calendar_${lang}_${if (dark) "night" else "day"}", draw(c, "calendar", WidgetComposer.plan(c, wide, density = density), dark, samples, "sample"))
        }
        write("shelf_$lang", draw(c, "shelf", WidgetComposer.plan(c, wide, density = density), false, samples, "sample"))
        write("spread_$lang", draw(c, "spread", WidgetComposer.plan(c, wide, density = density), false, samples, "sample"))
        write("memories_$lang", draw(c, "memories", WidgetComposer.plan(c, square, density = density), false, samples, "sample"))
    }
    return "exported $n previews to $dir"
}
