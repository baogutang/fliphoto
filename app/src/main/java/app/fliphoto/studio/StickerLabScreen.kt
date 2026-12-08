package app.fliphoto.studio

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBackIosNew
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.CutoutEngineMode
import app.fliphoto.data.CutoutResult
import app.fliphoto.data.Photo
import app.fliphoto.data.SmartEngines
import app.fliphoto.export.MediaStoreSaver
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Calendar

/**
 * 贴纸工坊: cuts the subject out of [photo] on the phone (selfie segmenter / DeepLabV3) and saves it
 * as a transparent PNG into the photo library. Nothing leaves the phone.
 */
@Composable
fun StickerLabScreen(
    photo: Photo,
    haptics: HapticEngine,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    BackHandler(onBack = onBack)

    var engineMode by remember { mutableStateOf(CutoutEngineMode.AUTO) }
    var whiteBorder by remember { mutableStateOf(true) }
    var dropShadow by remember { mutableStateOf(true) }
    var depthPreview by remember { mutableStateOf(false) }

    var running by remember { mutableStateOf(true) }
    var result by remember { mutableStateOf<CutoutResult?>(null) }
    var toastMsg by remember { mutableStateOf<String?>(null) }
    val year = remember { Calendar.getInstance().get(Calendar.YEAR).toString() }

    LaunchedEffect(photo.id, engineMode, whiteBorder, dropShadow) {
        running = true
        result = SmartEngines.runCutout(
            context = context,
            uri = photo.uri,
            mode = engineMode,
            whiteStickerBorder = whiteBorder,
            addDropShadow = dropShadow,
        )
        running = false
        haptics.tapClick()
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Stage.Paper.bg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(Icons.Rounded.ArrowBackIosNew, "返回", onClick = onBack)
            Spacer(Modifier.width(14.dp))
            Text("抠图贴纸", style = Stage.title(20.sp, Stage.Paper.ink))
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(horizontal = 20.dp, vertical = 8.dp)
                .clip(RoundedCornerShape(22.dp)),
            contentAlignment = Alignment.Center,
        ) {
            if (depthPreview) {
                Box(Modifier.fillMaxSize().background(Color(0xFF141418))) {
                    Text(
                        text = year,
                        style = Stage.numeral(112.sp, Color(0xFFFCFBF8)),
                        modifier = Modifier.align(Alignment.TopCenter).padding(top = 34.dp),
                    )
                }
            } else {
                Checkerboard(Modifier.fillMaxSize())
            }

            if (running) {
                CircularProgressIndicator(color = Stage.Paper.ink, strokeWidth = 2.5.dp)
            } else {
                result?.let { cut ->
                    val bmp = if (depthPreview) cut.depthOverlayFull else cut.stickerCropped
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = "抠图结果",
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize().padding(if (depthPreview) 0.dp else 24.dp),
                    )
                }
            }

            toastMsg?.let { msg ->
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 14.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color.Black.copy(alpha = 0.80f))
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(Icons.Rounded.CheckCircle, null, tint = Stage.Selected, modifier = Modifier.size(15.dp))
                    Text(msg, style = Stage.body(13.sp, Color.White))
                }
            }
        }

        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CutoutEngineMode.entries.forEach { m ->
                    Toggle(m.label, engineMode == m) {
                        haptics.wheelDetent(0.45f)
                        engineMode = m
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Toggle("白边", whiteBorder) {
                    haptics.tapClick()
                    whiteBorder = !whiteBorder
                }
                Toggle("投影", dropShadow) {
                    haptics.tapClick()
                    dropShadow = !dropShadow
                }
                Toggle("景深预览", depthPreview, Icons.Rounded.AutoAwesome) {
                    haptics.tapClick()
                    depthPreview = !depthPreview
                }
            }
            StagePill(
                text = "存为透明图",
                icon = Icons.Rounded.Download,
                fill = Stage.Keep,
                ink = Color.White,
                modifier = Modifier.padding(top = 4.dp),
                onClick = {
                    val bmp = result?.stickerCropped ?: return@StagePill
                    scope.launch {
                        val saved = withContext(Dispatchers.IO) {
                            MediaStoreSaver.savePngSticker(context, bmp, "FliPhoto-sticker-${photo.id}.png")
                        }
                        haptics.celebrate()
                        toastMsg = if (saved != null) "已存到相册 Pictures/${MediaStoreSaver.FOLDER}" else "保存失败"
                    }
                },
            )
        }
    }
}

@Composable
private fun Toggle(text: String, on: Boolean, icon: ImageVector? = null, onClick: () -> Unit) {
    StagePill(
        text = text,
        icon = icon,
        onClick = onClick,
        fill = if (on) Stage.Paper.ink else Stage.Paper.chromeFill,
        ink = if (on) Color.White else Stage.Paper.chromeInk,
        height = 40.dp,
    )
}

@Composable
private fun Checkerboard(modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val tile = 24f
        val cols = (size.width / tile).toInt() + 1
        val rows = (size.height / tile).toInt() + 1
        val a = Color(0xFFEDEDF0)
        val b = Color(0xFFF8F8FA)
        for (r in 0 until rows) {
            for (c in 0 until cols) {
                drawRect(
                    color = if ((r + c) % 2 == 0) a else b,
                    topLeft = Offset(c * tile, r * tile),
                    size = Size(tile, tile),
                )
            }
        }
    }
}
