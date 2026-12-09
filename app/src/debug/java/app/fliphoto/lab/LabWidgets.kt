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
import androidx.compose.foundation.layout.Row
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
 * Widget lab: every widget at several sizes, light and dark, drawn by the widgets' own code.
 *
 *   -e screen widgets [-e kind calendar|spread|memories|shelf] [-e mode data|sample|none] [-e theme light|dark]
 *   -e screen widgets -e export 1   writes the picker previews (sample photos, en + zh, light + dark)
 *                                   to <external files>/widget_previews/
 *   -e screen widgets -e pin calendar|spread|memories|shelf   asks the launcher to add that widget
 */
@Composable
internal fun LabWidgets(env: LabEnv) {
    val context = LocalContext.current
    val kind = env.args["kind"]
    val mode = env.args["mode"] ?: "data"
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
            val samples = if (mode == "sample") loadSamples(context) else null
            buildList {
                for (spec in Specs) {
                    if (kind != null && spec.kind != kind) continue
                    for (dark in themes) {
                        val start = SystemClock.elapsedRealtime()
                        val bmp = runCatching { render(context, spec.kind, spec.size, dark, samples, noAccess = mode == "none") }
                            .onFailure { Log.w("FpWidgetLab", "render failed", it) }.getOrNull()
                        Log.i("FpWidgetLab", "${spec.kind} ${spec.label} dark=$dark ${SystemClock.elapsedRealtime() - start} ms")
                        if (bmp != null) add(Tile("${spec.kind} ${spec.label}", spec.size, dark, bmp))
                    }
                }
            }
        }
        if (status == "…") status = "${tiles.size} tiles · ${SystemClock.elapsedRealtime() - t0} ms"
    }
    Column(
        Modifier.fillMaxSize().background(Stage.Paper.bg).verticalScroll(rememberScrollState()).padding(vertical = 36.dp, horizontal = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text("widgets · $mode · $status", style = Stage.body(12.sp, Stage.Paper.inkSoft))
        for (tile in tiles) {
            Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Box(
                    Modifier.size(tile.size.width.dp, tile.size.height.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(if (tile.dark) Color(0xFF201F1E) else Color(0xFFF4F3F1)),
                ) {
                    Image(tile.bitmap.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize())
                }
                Text("  ${tile.label}", style = Stage.body(10.sp, Stage.Paper.inkSoft))
            }
        }
    }
}

private class Tile(val label: String, val size: WidgetDp, val dark: Boolean, val bitmap: Bitmap)

private class Spec(val kind: String, val label: String, val size: WidgetDp)

/** Sizes as a Pixel launcher gives them (portrait). */
private val Specs = listOf(
    Spec("calendar", "4×2", WidgetDp(340f, 170f)),
    Spec("calendar", "4×3", WidgetDp(340f, 260f)),
    Spec("calendar", "4×4", WidgetDp(340f, 350f)),
    Spec("spread", "4×2", WidgetDp(340f, 170f)),
    Spec("spread", "4×3", WidgetDp(340f, 260f)),
    Spec("memories", "2×2", WidgetDp(170f, 170f)),
    Spec("memories", "3×3", WidgetDp(250f, 260f)),
    Spec("shelf", "2×2", WidgetDp(170f, 170f)),
    Spec("shelf", "3×2", WidgetDp(250f, 170f)),
    Spec("shelf", "4×2", WidgetDp(340f, 170f)),
    Spec("shelf", "4×3", WidgetDp(340f, 260f)),
)

private val SampleToday: LocalDate = LocalDate.of(2025, 5, 21)

private fun render(context: Context, kind: String, size: WidgetDp, dark: Boolean, samples: List<Bitmap>?, noAccess: Boolean, pixels: Int = 480_000): Bitmap {
    val today = if (samples != null) SampleToday else null
    return when (kind) {
        "calendar" -> WidgetComposer.calendar(context, size, dark, pixels, samples, today?.let(YearMonth::from), today, noAccess)
        "spread" -> WidgetComposer.spread(context, size, dark, pixels, samples, today, noAccess)
        "memories" -> WidgetComposer.smallBook(context, size, dark, pixels, samples, today, noAccess)
        else -> WidgetComposer.shelf(context, size, dark, pixels, samples, today, noAccess)
    }
}

private fun loadSamples(context: Context): List<Bitmap> =
    context.assets.list("widget_samples").orEmpty().sorted().mapNotNull { name ->
        runCatching { context.assets.open("widget_samples/$name").use { BitmapFactory.decodeStream(it) } }.getOrNull()
    }

/** The packaged picker previews: sample photos only, drawn in English and Chinese, light and dark. */
private fun exportPreviews(context: Context): String {
    val samples = loadSamples(context)
    if (samples.isEmpty()) return "no samples"
    val dir = File(context.getExternalFilesDir(null), "widget_previews").apply { mkdirs() }
    val shots = listOf(
        Triple("calendar", WidgetDp(340f, 170f), 680 * 340),
        Triple("spread", WidgetDp(340f, 170f), 680 * 340),
        Triple("memories", WidgetDp(170f, 170f), 360 * 360),
        Triple("shelf", WidgetDp(340f, 170f), 680 * 340),
    )
    var n = 0
    for (lang in listOf("en", "zh")) {
        val config = Configuration(context.resources.configuration).apply { setLocales(LocaleList(Locale.forLanguageTag(if (lang == "zh") "zh-CN" else "en-US"))) }
        val localized = context.createConfigurationContext(config)
        for ((kind, size, pixels) in shots) for (dark in listOf(false, true)) {
            val bmp = render(localized, kind, size, dark, samples, noAccess = false, pixels = pixels)
            File(dir, "${kind}_${lang}_${if (dark) "night" else "day"}.png").outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
            n++
        }
    }
    return "exported $n previews to $dir"
}
