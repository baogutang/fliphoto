package app.fliphoto.cleanup

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.media.DeleteQueue
import app.fliphoto.picker.PhotoThumb
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.delay

/** As a pill's minimum width: as wide as its slot allows. */
internal val FullWidth = 2000.dp

/** Small print of badges and captions on thumbnails. */
internal fun badgeStyle(size: TextUnit = 11.sp, color: Color = Color.White): TextStyle = TextStyle(
    fontFamily = Stage.SansFamily,
    fontWeight = FontWeight.SemiBold,
    fontSize = size,
    lineHeight = size * 1.2f,
    color = color,
)

/**
 * A paper page of the cleanup flow: back button, title, [content] below, and [overlay] floating
 * over everything at the bottom (the review bar).
 */
@Composable
internal fun CleanupPaperPage(
    title: String,
    onBack: () -> Unit,
    overlay: @Composable BoxScope.() -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) {
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize()) {
        PaperBackdrop()
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 16.dp)) {
            StageIconButton(
                Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back),
                onClick = onBack, modifier = Modifier.padding(top = 8.dp),
            )
            Text(
                title, style = Stage.title(32.sp, Stage.Paper.ink), maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(4.dp, 10.dp, 4.dp, 6.dp),
            )
            content()
        }
        Box(Modifier.fillMaxSize().navigationBarsPadding(), content = overlay)
    }
}

/** Running text under a page title. */
@Composable
internal fun PageHint(text: String, modifier: Modifier = Modifier) {
    Text(text, style = Stage.body(14.sp, Stage.Paper.inkSoft), modifier = modifier.padding(horizontal = 4.dp))
}

/**
 * "待删 N 项 · 约 X · 去复核" at the bottom of every cleanup page while anything is pending; a tap
 * opens the review page. On the first pick ever, a one-time tip above it says that nothing has been
 * deleted yet. Only the screen on top ([active]) shows the tip.
 */
@Composable
internal fun ReviewBar(
    queue: DeleteQueue,
    store: AtelierStore,
    active: Boolean,
    onReview: () -> Unit,
    modifier: Modifier = Modifier,
    atmosphere: Stage.Atmosphere = Stage.Paper,
    leading: @Composable () -> Unit = {},
) {
    val count = queue.pending.size
    val formats = rememberLocalizedFormats()
    var tip by remember { mutableStateOf(false) }
    LaunchedEffect(count > 0, active) {
        if (count > 0 && active && !store.markTipSeen) {
            store.setMarkTipSeen()
            tip = true
            delay(6000)
            tip = false
        }
    }
    // Keeps the last numbers while it slides away.
    val last = remember { arrayOf("") }
    if (count > 0) last[0] = pluralStringResource(R.plurals.cleanup_review_bar, count, count, formats.size(queue.pendingBytes))
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AnimatedVisibility(tip && count > 0, enter = fadeIn(tween(180)), exit = fadeOut(tween(160))) {
            Text(
                stringResource(R.string.cleanup_mark_tip),
                style = Stage.body(13.sp, if (atmosphere.isDark) Stage.Night.bg else Color.White),
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .widthIn(max = 320.dp)
                    .background(if (atmosphere.isDark) Color.White else Stage.Keep, RoundedCornerShape(14.dp))
                    .clickable(interactionSource = null, indication = null) { tip = false }
                    .padding(horizontal = 14.dp, vertical = 9.dp)
                    .semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        AnimatedVisibility(
            count > 0,
            enter = slideInVertically(spring(0.8f, 500f)) { it / 2 } + fadeIn(tween(160)) + scaleIn(initialScale = 0.9f),
            exit = slideOutVertically(tween(160)) { it / 2 } + fadeOut(tween(140)),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                leading()
                StagePill(
                    text = last[0],
                    onClick = { if (!queue.isEmpty) onReview() },
                    atmosphere = atmosphere,
                    icon = Icons.Outlined.Delete,
                    fill = if (atmosphere.isDark) atmosphere.chromeFill else Stage.Keep,
                    ink = Color.White,
                    height = 48.dp,
                )
            }
        }
    }
}

/** What the corner of a thumbnail says. */
internal sealed interface ThumbBadge {
    data class Keep(val reason: KeepReason) : ThumbBadge
    data object Pending : ThumbBadge
    data object Suggested : ThumbBadge
}

/**
 * One square photo in a cleanup grid. [pending] dims it and fills the corner mark red; [badge] sits
 * bottom left, [caption] (size, length) bottom right, a star top left for favourites.
 */
@Composable
internal fun PickThumb(
    photo: Photo,
    cellPx: Int,
    pending: Boolean,
    modifier: Modifier = Modifier,
    badge: ThumbBadge? = null,
    caption: String? = null,
    favorite: Boolean = false,
    showMark: Boolean = true,
    dimPicked: Boolean = true,
    scale: Float = 1f,
) {
    val corner = RoundedCornerShape(6.dp * scale)
    Box(modifier.clip(corner)) {
        PhotoThumb(photo, cellPx, Modifier.fillMaxSize())
        if (pending && dimPicked) {
            Box(Modifier.fillMaxSize().background(Color(0x59000000)).border(3.dp * scale, Stage.Delete, corner))
        }
        if (favorite) {
            Icon(
                Icons.Rounded.Star, stringResource(R.string.cleanup_badge_favorite), tint = Stage.Favorite,
                modifier = Modifier.align(Alignment.TopStart).padding(5.dp * scale).size(18.dp * scale)
                    .background(Color(0x66000000), CircleShape).padding(2.dp * scale),
            )
        }
        if (showMark) PickMark(pending, Modifier.align(Alignment.TopEnd).padding(6.dp * scale), scale)
        if (badge != null) {
            val (text, fill, ink) = when (badge) {
                is ThumbBadge.Keep -> Triple(stringResource(badge.reason.badge), Stage.Keep.copy(alpha = 0.9f), Color.White)
                ThumbBadge.Pending -> Triple(stringResource(R.string.cleanup_badge_pending), Stage.Delete, Color.White)
                ThumbBadge.Suggested -> Triple(stringResource(R.string.cleanup_badge_suggested), Color.White.copy(alpha = 0.88f), Stage.Delete)
            }
            Text(
                text, style = badgeStyle(11.sp * scale, ink), maxLines = 1,
                modifier = Modifier.align(Alignment.BottomStart).padding(5.dp * scale)
                    .background(fill, RoundedCornerShape(50)).padding(horizontal = 7.dp * scale, vertical = 3.dp * scale),
            )
        }
        if (caption != null) {
            Text(
                caption, style = badgeStyle(11.sp * scale), maxLines = 1,
                modifier = Modifier.align(Alignment.BottomEnd).padding(5.dp * scale)
                    .background(Color(0x8C000000), RoundedCornerShape(50)).padding(horizontal = 6.dp * scale, vertical = 2.dp * scale),
            )
        }
    }
}

/** Top-right circle of a pickable photo: hollow when not picked, red with a tick when picked. */
@Composable
internal fun PickMark(picked: Boolean, modifier: Modifier = Modifier, scale: Float = 1f) {
    Box(
        modifier
            .size(22.dp * scale)
            .clip(CircleShape)
            .then(
                if (picked) Modifier.background(Stage.Delete)
                else Modifier.background(Color(0x22000000)).border(2.dp * scale, Color.White.copy(alpha = 0.92f), CircleShape),
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (picked) Icon(Icons.Rounded.Check, null, tint = Color.White, modifier = Modifier.size(15.dp * scale))
    }
}

/**
 * A question over the page: [title], [message], a primary and a secondary choice. A tap beside
 * the card or back dismisses it ([onDismiss]).
 */
@Composable
internal fun CleanupQuestion(
    title: String,
    message: String,
    primary: String,
    onPrimary: () -> Unit,
    secondary: String,
    onSecondary: () -> Unit,
    onDismiss: () -> Unit,
    primaryFill: Color = Stage.Keep,
) {
    BackHandler(onBack = onDismiss)
    Box(
        Modifier.fillMaxSize()
            .background(Color(0x66000000))
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onDismiss),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .padding(28.dp)
                .widthIn(max = 360.dp)
                .fillMaxWidth()
                .background(Stage.Paper.chromeFill, RoundedCornerShape(26.dp))
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { }
                .padding(horizontal = 22.dp, vertical = 22.dp)
                .semantics { liveRegion = LiveRegionMode.Assertive },
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(title, style = Stage.title(22.sp, Stage.Paper.ink))
            Text(message, style = Stage.body(14.sp, Stage.Paper.inkSoft))
            Column(Modifier.fillMaxWidth().padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                StagePill(
                    primary, onPrimary, Modifier.fillMaxWidth(),
                    fill = primaryFill, ink = Color.White, height = 48.dp, minWidth = FullWidth,
                )
                StagePill(
                    secondary, onSecondary, Modifier.fillMaxWidth(),
                    fill = Stage.Paper.bg, height = 48.dp, minWidth = FullWidth,
                )
            }
        }
    }
}
