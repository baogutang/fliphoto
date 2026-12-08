package app.fliphoto.studio

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBackIosNew
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material.icons.rounded.MovieCreation
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.MusicOff
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.BookCollection
import app.fliphoto.data.decodeOrientedBitmap
import app.fliphoto.data.YearbookTemplate
import app.fliphoto.export.BookVideoExporter
import app.fliphoto.export.MediaStoreSaver
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.data.Photo
import app.fliphoto.stage.InstrumentSerif
import app.fliphoto.stage.PlayfairDisplay
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.sin

/**
 * 年度影集: one book as a poster (PNG) or a 1080p page-turning video with music, rendered on the
 * phone and saved into the photo library.
 */
@Composable
fun YearbookStudioScreen(
    book: BookCollection,
    haptics: HapticEngine,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val formats = rememberLocalizedFormats()
    val shareTitle = stringResource(R.string.yearbook_share)

    var exportJob by remember { mutableStateOf<Job?>(null) }
    fun leave() {
        exportJob?.cancel()
        onBack()
    }
    BackHandler { leave() }

    var template by remember { mutableStateOf(YearbookTemplate.EDITORIAL) }
    var includeMusic by remember { mutableStateOf(true) }
    var exporting by remember { mutableStateOf(false) }
    var exportProgress by remember { mutableFloatStateOf(0f) }
    var statusText by remember { mutableStateOf<String?>(null) }
    var exportedUri by remember { mutableStateOf<Uri?>(null) }

    val progressLabel = if (exporting) formats.percent((exportProgress * 100).toInt() / 100.0) else ""

    val curated = remember(book.id, book.photos) {
        val clean = book.photos.filterNot { it.isScreenshot }.ifEmpty { book.photos }
        if (clean.size <= 12) clean else List(12) { i -> clean[(i * (clean.size - 1)) / 11] }
    }

    val infinite = rememberInfiniteTransition(label = "ybPreview")
    // Read in the graphics layer only; the photo index below changes a few times per cycle.
    val previewCycle = infinite.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(7200, easing = LinearEasing), RepeatMode.Restart),
        label = "ybCycle",
    )

    val displayIndex by remember(curated) {
        derivedStateOf {
            ((previewCycle.value * curated.size).toInt()).coerceIn(0, (curated.size - 1).coerceAtLeast(0))
        }
    }
    val activePreviewPhoto = curated.getOrNull(displayIndex) ?: book.defaultCover

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Stage.Paper.bg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(Icons.Rounded.ArrowBackIosNew, stringResource(R.string.cleanup_back), onClick = ::leave)
            Spacer(Modifier.width(14.dp))
            Text(
                text = stringResource(R.string.yearbook_title, book.title),
                style = Stage.title(20.sp, Stage.Paper.ink),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            StageIconButton(
                icon = if (includeMusic) Icons.Rounded.MusicNote else Icons.Rounded.MusicOff,
                contentDescription = if (includeMusic) stringResource(R.string.music_off) else stringResource(R.string.music_on),
                fill = if (includeMusic) Stage.Paper.ink else Stage.Paper.chromeFill,
                tint = if (includeMusic) Color.White else Stage.Paper.chromeInk,
                onClick = {
                    haptics.tapClick()
                    includeMusic = !includeMusic
                },
            )
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(horizontal = 36.dp, vertical = 8.dp),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(0.62f)
                    .graphicsLayer {
                        rotationY = sin(previewCycle.value * Math.PI * 2.0).toFloat() * 7f
                        transformOrigin = TransformOrigin(0.18f, 0.5f)
                        cameraDistance = 20f * density
                    }
                    .shadow(22.dp, RoundedCornerShape(18.dp))
                    .clip(RoundedCornerShape(18.dp))
                    .background(template.paperColor),
            ) {
                if (template == YearbookTemplate.EDITORIAL && displayIndex == 0) {
                    PreviewPhoto(activePreviewPhoto, Modifier.fillMaxSize())
                    Box(
                        Modifier.fillMaxSize().background(
                            Brush.verticalGradient(
                                0f to Color.Black.copy(alpha = 0.40f),
                                0.45f to Color.Transparent,
                                1f to Color.Black.copy(alpha = 0.65f),
                            ),
                        ),
                    )
                    Text(
                        text = book.title,
                        fontFamily = PlayfairDisplay,
                        fontWeight = FontWeight.Bold,
                        fontSize = if (book.title.length <= 4) 76.sp else 44.sp,
                        color = Color(0xFFFCFBF8),
                        modifier = Modifier.align(Alignment.TopCenter).padding(top = 24.dp, start = 12.dp, end = 12.dp),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                } else {
                    Column(
                        modifier = Modifier.fillMaxSize().padding(16.dp),
                        verticalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                book.title,
                                modifier = Modifier.weight(1f),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = template.accentColor,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.yearbook_photo_index, displayIndex + 1, curated.size), fontSize = 11.sp, color = template.inkColor.copy(alpha = 0.55f))
                        }
                        Spacer(Modifier.height(10.dp))
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f)
                                .clip(RoundedCornerShape(if (template == YearbookTemplate.POLAROID_DIARY) 4.dp else 10.dp))
                                .background(if (template == YearbookTemplate.POLAROID_DIARY) Color.White else Color.Transparent)
                                .padding(if (template == YearbookTemplate.POLAROID_DIARY) 8.dp else 0.dp),
                        ) {
                            PreviewPhoto(activePreviewPhoto, Modifier.fillMaxSize())
                        }
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = book.subtitle,
                            fontFamily = InstrumentSerif,
                            fontStyle = FontStyle.Italic,
                            fontSize = 20.sp,
                            color = template.inkColor,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }

        if (exporting) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                LinearProgressIndicator(
                    progress = { exportProgress },
                    color = Stage.Paper.ink,
                    trackColor = Stage.PageGridLine,
                    modifier = Modifier.fillMaxWidth().height(4.dp).clip(CircleShape),
                )
                Text(stringResource(R.string.yearbook_generating_video, progressLabel), style = Stage.body(13.sp, Stage.Paper.inkSoft))
            }
        } else if (statusText != null) {
            Row(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .padding(vertical = 4.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(Stage.Paper.chromeFill)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(Icons.Rounded.CheckCircle, null, tint = Stage.Selected, modifier = Modifier.size(15.dp))
                Text(statusText!!, modifier = Modifier.weight(1f, fill = false), style = Stage.body(13.sp, Stage.Paper.ink))
                exportedUri?.let { uri ->
                    Spacer(Modifier.width(6.dp))
                    Icon(
                        Icons.Rounded.Share,
                        contentDescription = stringResource(R.string.share_video),
                        tint = Stage.Paper.ink,
                        modifier = Modifier.size(17.dp).clickable {
                            runCatching {
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "video/mp4"
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                context.startActivity(Intent.createChooser(intent, shareTitle))
                            }
                        },
                    )
                }
            }
        }

        LazyRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
        ) {
            items(YearbookTemplate.entries) { tpl ->
                val active = template == tpl
                Column(
                    modifier = Modifier
                        .width(126.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (active) Stage.Paper.ink else Stage.Paper.chromeFill)
                        .clickable {
                            haptics.wheelDetent(0.45f)
                            template = tpl
                        }
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = stringResource(tpl.label),
                        style = Stage.title(14.sp, if (active) Color.White else Stage.Paper.ink),
                    )
                    Text(
                        text = stringResource(tpl.tagline),
                        style = Stage.body(12.sp, if (active) Color.White.copy(alpha = 0.7f) else Stage.Paper.inkSoft),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
        ) {
            StagePill(
                text = stringResource(R.string.yearbook_save_poster),
                modifier = Modifier.weight(1f, fill = false),
                icon = Icons.Rounded.Image,
                onClick = {
                    if (exportJob?.isActive == true) return@StagePill
                    haptics.tapClick()
                    exportJob = scope.launch {
                        statusText = context.getString(R.string.yearbook_creating_poster)
                        val saved = exportOnIo {
                            val hero = curated.firstOrNull { !it.isVideo }
                                ?.let { decodeOrientedBitmap(context, it.uri, 1280) }
                                ?: curated.firstNotNullOfOrNull { photo ->
                                    runCatching {
                                        context.contentResolver.loadThumbnail(photo.uri, android.util.Size(1280, 1280), null)
                                    }.getOrNull()
                                }
                                ?: return@exportOnIo null
                            val poster = try {
                                ensureActive()
                                BookVideoExporter().renderPosterBitmap(context, hero, template, book.title, book.subtitle)
                            } finally {
                                hero.recycle()
                            }
                            try {
                                MediaStoreSaver.savePng(context, poster, "FliPhoto-poster-${MediaStoreSaver.safeTitle(book.title)}.png")
                            } finally {
                                poster.recycle()
                            }
                        }
                        if (saved != null) haptics.celebrate()
                        statusText = if (saved != null) context.getString(R.string.yearbook_poster_saved, "Pictures/${MediaStoreSaver.FOLDER}")
                        else context.getString(R.string.yearbook_poster_failed)
                    }
                },
            )
            StagePill(
                text = if (exporting) stringResource(R.string.yearbook_exporting, progressLabel) else stringResource(R.string.yearbook_export_video),
                modifier = Modifier.weight(1.4f, fill = false),
                icon = Icons.Rounded.MovieCreation,
                fill = Stage.Keep,
                ink = Color.White,
                onClick = {
                    if (exportJob?.isActive == true) return@StagePill
                    exporting = true
                    exportProgress = 0f
                    statusText = null
                    exportedUri = null
                    haptics.bookThud(false)
                    exportJob = scope.launch {
                        val savedUri = exportOnIo {
                            val tmp = File.createTempFile("fliphoto-yearbook-", ".mp4", context.cacheDir)
                            try {
                                val ok = BookVideoExporter().export(
                                    context = context,
                                    book = book,
                                    selectedPhotos = curated,
                                    template = template,
                                    title = book.title,
                                    subtitle = book.subtitle,
                                    includeMusic = includeMusic,
                                    outFile = tmp,
                                    onProgress = { p -> exportProgress = p },
                                )
                                ensureActive()
                                if (ok) {
                                    val title = MediaStoreSaver.safeTitle(book.title)
                                    MediaStoreSaver.saveVideo(context, tmp, "FliPhoto-$title-${System.currentTimeMillis() % 10000}.mp4")
                                } else null
                            } finally {
                                tmp.delete()
                            }
                        }
                        exporting = false
                        if (savedUri != null) {
                            haptics.celebrate()
                            exportedUri = savedUri
                            statusText = context.getString(R.string.yearbook_video_saved, "Movies/${MediaStoreSaver.FOLDER}")
                        } else {
                            statusText = context.getString(R.string.yearbook_video_failed)
                        }
                    }
                },
            )
        }
    }
}

private suspend fun exportOnIo(block: suspend CoroutineScope.() -> Uri?): Uri? =
    try {
        withContext(Dispatchers.IO, block)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        android.util.Log.w("YearbookStudio", "Could not export the yearbook", e)
        null
    } catch (e: OutOfMemoryError) {
        android.util.Log.w("YearbookStudio", "Yearbook export ran out of memory", e)
        null
    }

/** A photo of the preview, decoded at preview size and cropped to fill. */
@Composable
private fun PreviewPhoto(photo: Photo, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val request = remember(photo.uri) { ImageRequest.Builder(context).data(photo.uri).size(640).build() }
    AsyncImage(model = request, contentDescription = null, contentScale = ContentScale.Crop, modifier = modifier)
}
