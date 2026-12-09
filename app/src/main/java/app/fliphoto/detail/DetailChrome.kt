package app.fliphoto.detail

import android.content.ClipData
import android.content.Context
import android.content.Intent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.outlined.Book
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.ExifMeta
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private val Night get() = Stage.Night

/**
 * Centre-top block: "8月30日" with a small "封面" pill, and the file size underneath.
 *
 * The pill sets this photo as the day's cover; it is highlighted in [Stage.Favorite] yellow when it
 * already is. Tapping the size line asks for the shooting details ([onInfoClick]).
 * [rotation] turns the whole block about its own centre (landscape).
 */
@Composable
fun DetailTopInfo(
    photo: Photo,
    isCover: Boolean,
    onToggleCover: () -> Unit,
    modifier: Modifier = Modifier,
    onInfoClick: () -> Unit = {},
    rotation: () -> Float = { 0f },
) {
    val formats = rememberLocalizedFormats()
    val date = remember(formats, photo.dateMillis) { formats.monthDay(formats.dateOf(photo.dateMillis)) }
    val size = remember(formats, photo.sizeBytes) { formats.size(photo.sizeBytes) }
    val sizeText = if (photo.isVideo && photo.durationMs > 0L) {
        stringResource(R.string.detail_file_info, formats.duration(photo.durationMs / 1000L, showHours = false), size)
    } else size
    Column(
        modifier = modifier.graphicsLayer { rotationZ = rotation() },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(date, modifier = Modifier.weight(1f, fill = false), style = Stage.title(24.sp, Night.ink).copy(fontWeight = FontWeight.Black), maxLines = 1, overflow = TextOverflow.Ellipsis)
            StagePill(
                text = stringResource(R.string.cover_badge),
                onClick = onToggleCover,
                atmosphere = Night,
                icon = Icons.Outlined.Book,
                fill = if (isCover) Stage.Favorite else Night.chromeFill,
                ink = if (isCover) Color(0xFF1A1A1A) else Night.chromeInk,
                height = 36.dp,
            )
        }
        Box(
            modifier = Modifier
                .height(32.dp)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    role = Role.Button,
                    onClick = onInfoClick,
                )
                .padding(horizontal = 16.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(sizeText, style = Stage.body(13.sp, Night.inkSoft), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * Bottom row: favourite (round, filled when favourite), share (round), "留着" (dark pill) and
 * "删除" (red pill; "撤销删除" when [markedForDelete]). Everything is at least 48dp high.
 * [rotation] turns each button's content upright in landscape; the buttons stay where they are.
 */
@Composable
fun DetailActionBar(
    isFavorite: Boolean,
    markedForDelete: Boolean,
    onFavorite: () -> Unit,
    onShare: () -> Unit,
    onKeep: () -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier,
    rotation: () -> Float = { 0f },
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StageIconButton(
            icon = if (isFavorite) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
            contentDescription = if (isFavorite) stringResource(R.string.unfavorite) else stringResource(R.string.favorite),
            onClick = onFavorite,
            atmosphere = Night,
            size = BarHeight,
            iconRotation = rotation,
            tint = if (isFavorite) Stage.Favorite else Night.chromeInk,
        )
        StageIconButton(
            icon = Icons.Outlined.IosShare,
            contentDescription = stringResource(R.string.share),
            onClick = onShare,
            atmosphere = Night,
            size = BarHeight,
            iconRotation = rotation,
        )
        BarPill(
            text = stringResource(R.string.keep),
            icon = Icons.Outlined.Check,
            fill = Stage.Keep,
            onClick = onKeep,
            rotation = rotation,
            modifier = Modifier.weight(1f),
        )
        BarPill(
            text = if (markedForDelete) stringResource(R.string.undo_delete) else stringResource(R.string.delete),
            icon = if (markedForDelete) Icons.AutoMirrored.Outlined.Undo else Icons.Outlined.Delete,
            fill = if (markedForDelete) Night.chromeFill else Stage.Delete,
            onClick = onDelete,
            rotation = rotation,
            modifier = Modifier.weight(1.15f),
        )
    }
}

private val BarHeight = 54.dp

/** Wide pill used only by the action bar (StagePill hugs its text; the bar wants equal-weight pills). */
@Composable
private fun BarPill(
    text: String,
    icon: ImageVector,
    fill: Color,
    onClick: () -> Unit,
    rotation: () -> Float,
    modifier: Modifier = Modifier,
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.95f else 1f,
        animationSpec = spring(dampingRatio = 0.7f, stiffness = 600f),
        label = "barPillPress",
    )
    Box(
        modifier = modifier
            .height(BarHeight)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .clip(CircleShape)
            .background(fill)
            .clickable(interactionSource = interaction, indication = null, role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier.graphicsLayer { rotationZ = rotation() },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(icon, contentDescription = null, tint = Night.ink, modifier = Modifier.size(20.dp))
            Text(text, style = Stage.title(16.sp, Night.ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Shooting details, a few quiet lines. Loaded off the main thread. */
@Composable
fun DetailInfoCard(photo: Photo, modifier: Modifier = Modifier, rotation: () -> Float = { 0f }) {
    val context = LocalContext.current
    val formats = rememberLocalizedFormats()
    val meta by produceState<ExifMeta?>(null, photo.id, formats) {
        value = withContext(Dispatchers.IO) { PhotoRepository.readExif(context, photo) }
    }
    val m = meta
    Column(
        modifier = modifier
            .graphicsLayer { rotationZ = rotation() }
            .clip(RoundedCornerShape(18.dp))
            .background(Color(0xE61C1C1E))
            .padding(horizontal = 18.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (m == null) {
            Text(stringResource(R.string.loading), style = Stage.body(13.sp, Night.inkSoft))
        } else {
            Text(m.camera ?: photo.name, style = Stage.title(15.sp, Night.ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
            m.lens?.let { Text(it, style = Stage.body(12.sp, Night.inkSoft), maxLines = 1, overflow = TextOverflow.Ellipsis) }
            val optics = listOfNotNull(m.focalLength, m.aperture, m.shutter, m.iso).joinToString("  ")
            if (optics.isNotEmpty()) Text(optics, style = Stage.body(13.sp, Night.ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(stringResource(R.string.detail_file_info, m.resolution, m.sizeFormatted), style = Stage.body(12.sp, Night.inkSoft), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(stringResource(R.string.detail_file_info, m.dateFormatted, m.folder), style = Stage.body(12.sp, Night.inkSoft), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * Dark gradients along the top and the bottom of the detail screen, behind the date line and the
 * video / action bars, so they stay readable over a full-bleed picture (over the black stage they
 * do not show). [alpha] is read only while drawing.
 */
@Composable
fun DetailScrims(alpha: () -> Float, modifier: Modifier = Modifier) {
    Spacer(
        modifier
            .fillMaxSize()
            .drawWithCache {
                val h = size.height
                val topH = h * DetailLayout.TopScrim
                val bottomH = h * DetailLayout.BottomScrim
                val top = Brush.verticalGradient(
                    0f to ScrimDark.copy(alpha = 0.62f),
                    0.55f to ScrimDark.copy(alpha = 0.40f),
                    1f to Color.Transparent,
                    startY = 0f,
                    endY = topH,
                )
                val bottom = Brush.verticalGradient(
                    0f to Color.Transparent,
                    0.45f to ScrimDark.copy(alpha = 0.40f),
                    1f to ScrimDark.copy(alpha = 0.66f),
                    startY = h - bottomH,
                    endY = h,
                )
                onDrawBehind {
                    val a = alpha().coerceIn(0f, 1f)
                    if (a <= 0.001f) return@onDrawBehind
                    drawRect(top, size = Size(size.width, topH), alpha = a)
                    drawRect(bottom, topLeft = Offset(0f, h - bottomH), size = Size(size.width, bottomH), alpha = a)
                }
            },
    )
}

private val ScrimDark = Color.Black

/** Opens the system share sheet for [photo]. Grants read access to the chosen app. */
fun sharePhoto(context: Context, photo: Photo) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = photo.mimeType
        putExtra(Intent.EXTRA_STREAM, photo.uri)
        clipData = ClipData.newRawUri("", photo.uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val chooser = Intent.createChooser(send, null).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    runCatching { context.startActivity(chooser) }
}
