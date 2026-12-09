package app.fliphoto.lab

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.Color as AColor
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import app.fliphoto.app.FliPhotoApp
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.BookCollection
import app.fliphoto.data.FastImageLoader
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageOrientation
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberStageOrientation
import app.fliphoto.app.preferHighRefreshRate
import app.fliphoto.detail.VideoPlayerPool
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * Debug-only launcher that opens one screen in isolation with the real photo library.
 *
 *   adb shell am start -S -n <pkg>/app.fliphoto.lab.LabActivity -e screen <name> [-e orient left|right] [-e <key> <value> ...]
 *
 * Screens: home | book | detail | wheel | picker | misc | sound | app (the whole app, e.g. with orient)
 * | cleanup | cleanupRecord | trashInfo | compare | widgets (home-screen widgets; widgetMemories is an alias)
 * | settle (self-check of the after-confirm delete logic on fake photos).
 * Each task owns one Lab*.kt file.
 * Extra string arguments are passed through as [LabEnv.args].
 */
class LabActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FastImageLoader.ensureInstalled(this)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(AColor.TRANSPARENT, AColor.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(AColor.TRANSPARENT, AColor.TRANSPARENT),
        )
        preferHighRefreshRate(this)
        val args: Map<String, String> = intent.extras?.let { b ->
            b.keySet().mapNotNull { k -> b.getString(k)?.let { k to it } }.toMap()
        }.orEmpty()

        // vpool 0: no warm video player (before/after measurement of opening a video)
        VideoPlayerPool.enabled = args["vpool"] != "0"
        VideoPlayerPool.trace = args["vtrace"] == "1"

        // settle: self-check of the after-confirm delete logic on fake photos (LabSettle.kt)
        if (args["screen"] == "settle") {
            runSettleSelfTest(this)
            return
        }

        setContent {
            val forced = when (args["orient"]) {
                "left" -> StageOrientation.LandscapeLeft
                "right" -> StageOrientation.LandscapeRight
                "portrait" -> StageOrientation.Portrait
                else -> null
            }
            // screen app: the whole app (MainActivity's content) with a pinned orientation
            if (args["screen"] == "app") {
                FliPhotoApp(forcedOrientation = forced)
                return@setContent
            }
            val orientation = rememberStageOrientation(forced)
            CompositionLocalProvider(LocalStageOrientation provides orientation) {
                LabRoot(args)
            }
        }
    }
}

@Immutable
data class LabEnv(
    val photos: List<Photo>,
    val books: List<BookCollection>,
    val store: AtelierStore,
    val haptics: HapticEngine,
    val sounds: BookSoundEngine,
    val args: Map<String, String>,
    val reload: () -> Unit,
)

private fun mediaPermissions(): Array<String> =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
    } else {
        arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

@Composable
private fun LabRoot(args: Map<String, String>) {
    val context = LocalContext.current
    val store = remember { AtelierStore(context) }
    val haptics = remember { HapticEngine(context) }
    val sounds = remember { BookSoundEngine(context) }
    var granted by remember {
        mutableStateOf(
            mediaPermissions().all {
                ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
            },
        )
    }
    var photos by remember { mutableStateOf<List<Photo>?>(null) }
    var tick by remember { mutableStateOf(0) }
    var screen by remember { mutableStateOf(args["screen"] ?: "menu") }

    val launcher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { result -> granted = result.values.any { it } }

    val staticPage = screen == "trashInfo" || (screen == "widgetMemories" && args["state"] != "photo") ||
        (screen == "widgets" && (args["mode"] == "sample" || args["mode"] == "none" || args["export"] == "1"))
    LaunchedEffect(screen) { if (!granted && !staticPage) launcher.launch(mediaPermissions()) }
    LaunchedEffect(granted, tick) {
        if (granted) photos = withContext(Dispatchers.IO) { PhotoRepository.load(context) }
    }
    LaunchedEffect(photos != null) {
        if (photos != null) { delay(1500); VideoPlayerPool.prewarm(context) }
    }

    val loaded = if (staticPage) emptyList() else photos
    if (loaded == null || (!granted && !staticPage)) {
        Box(Modifier.fillMaxSize().background(Stage.Paper.bg), contentAlignment = Alignment.Center) {
            Text(if (!granted) "需要相册权限" else "读取相册…", style = Stage.body(15.sp, Stage.Paper.inkSoft))
        }
        return
    }

    val favSet = store.favoriteIds.keys.toSet()
    val custom = store.customBooks.toList()
    val books = remember(loaded, favSet, custom) { PhotoRepository.buildBookShelf(context, loaded, favSet, custom) }
    val env = LabEnv(loaded, books, store, haptics, sounds, args) { tick++ }

    when (screen) {
        "home" -> LabHome(env)
        "book" -> LabBook(env)
        "detail" -> LabDetail(env)
        "wheel" -> LabPhotoWheel(env)
        "picker" -> LabPicker(env)
        "misc" -> LabMisc(env)
        "sound" -> LabSound(env)
        "cleanup", "cleanupRecord", "trashInfo", "compare", "widgetMemories" -> LabCleanup(env, screen) { screen = "menu" }
        "widgets" -> LabWidgets(env)
        else -> Column(
            Modifier.fillMaxSize().background(Stage.Paper.bg),
            verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("FliPhoto lab · ${loaded.size} 项 · ${books.size} 本", style = Stage.body(14.sp, Stage.Paper.inkSoft))
            for (name in listOf("home", "book", "detail", "wheel", "picker", "misc", "sound")) {
                StagePill(text = name, onClick = { screen = name })
            }
        }
    }
}

@Composable
fun LabPlaceholder(text: String) {
    Box(Modifier.fillMaxSize().background(Stage.Paper.bg), contentAlignment = Alignment.Center) {
        Text(text, style = Stage.body(15.sp, Stage.Paper.inkSoft))
    }
}
