package app.fliphoto.detail

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Constraints
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.sensory.HapticEngine
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.animateStageRotation
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Full-screen photo / video detail on the night stage.
 *
 * Layout (fractions of the screen, see [DetailLayout] and [detailMediaFrame]): the media fills the
 * screen (fitted, full bleed); date and "封面" float at the top, favourite / share / 留着 / 删除 at
 * the bottom, both on dark gradients. A tap on the media hides / shows them (and the video bar).
 * Swipe up (or tap the file size) for the shooting details. Drag down at 1x to close.
 *
 * Favourite and day-cover are written straight to [store]. [onDelete] is a toggle: the caller puts the
 * photo into its delete queue (or takes it out again); [isMarkedForDelete] makes the button read
 * "撤销删除". [onDismiss] is called after the closing motion has finished. With [pickWording]
 * (opened from cleanup, where it only picks) that button reads "待删" / "取消待删". Without
 * [onKeep] (only looking, e.g. from the timeline) there is no "留着".
 */
@Composable
fun PhotoDetailScreen(
    photo: Photo,
    store: AtelierStore,
    haptics: HapticEngine,
    isMarkedForDelete: Boolean,
    onDismiss: () -> Unit,
    onKeep: (() -> Unit)?,
    onDelete: () -> Unit,
    modifier: Modifier = Modifier,
    pickWording: Boolean = false,
) {
    SideEffect { DetailDebug.screenComposes++ }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val orientation = LocalStageOrientation.current
    val rotState = animateStageRotation(orientation)
    val rotation = remember(rotState) { { rotState.value } }
    val zoom = rememberZoomableState()
    var showInfo by remember(photo.id) { mutableStateOf(false) }
    var closing by remember { mutableStateOf(false) }
    // A tap on the picture hides the date line, the buttons and the video bar (and brings them back).
    var chromeShown by remember(photo.id) { mutableStateOf(true) }
    val chromeVis = animateFloatAsState(
        targetValue = if (chromeShown) 1f else 0f,
        animationSpec = tween(if (chromeShown) DetailLayout.ChromeFadeInMs else DetailLayout.ChromeFadeOutMs),
        label = "detailChrome",
    )

    val year = PhotoRepository.yearOf(photo.dateMillis)
    val month = PhotoRepository.monthOf(photo.dateMillis)
    val day = PhotoRepository.dayOf(photo.dateMillis)
    val isCover = store.dayCoverPhotoId(year, month, day) == photo.id
    val isFavorite = store.isFavorite(photo.id)

    fun close() {
        if (closing) return
        closing = true
        scope.launch {
            zoom.flingOut()
            onDismiss()
        }
    }

    // Back key / gesture: the details card first, then the zoom, then the page.
    BackHandler {
        when (detailBackStep(showInfo, zoom.isZoomed)) {
            DetailBackStep.HideInfo -> showInfo = false
            DetailBackStep.ZoomOut -> zoom.launchAnimation(scope) { zoom.zoomOut() }
            DetailBackStep.Close -> close()
        }
    }

    val infoAlpha = animateFloatAsState(
        targetValue = if (showInfo) 1f else 0f,
        animationSpec = spring(Stage.SettleDamping, Stage.SettleStiffness),
        label = "detailInfo",
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .drawBehind {
                drawRect(Stage.Night.bg, alpha = 1f - 0.92f * zoom.dismissProgress)
            },
    ) {
        ZoomableMedia(
            photo = photo,
            state = zoom,
            rotation = rotation,
            quarterTurn = orientation.isLandscape,
            dismissEnabled = !showInfo && !closing,
            showVideoControls = chromeShown,
            onDismiss = { close() },
            onSwipe = { up -> if (up) showInfo = true else showInfo = false },
            onTap = { if (showInfo) showInfo = false else chromeShown = !chromeShown },
            // Keeps the date line and the bars readable where they float over the picture.
            overPicture = { DetailScrims(alpha = { chromeVis.value * chromeFadeAlpha(zoom) }) },
        )

        // Top: date, cover pill, size; bottom: favourite, share, keep, delete. Out of composition
        // (so out of the way of touches) while hidden.
        AnimatedVisibility(
            visible = chromeShown,
            enter = fadeIn(tween(DetailLayout.ChromeFadeInMs)),
            exit = fadeOut(tween(DetailLayout.ChromeFadeOutMs)),
        ) {
            Box(Modifier.fillMaxSize()) {
                DetailTopInfo(
                    photo = photo,
                    isCover = isCover,
                    onToggleCover = {
                        if (isCover) {
                            store.clearDayCoverPhoto(year, month, day)
                        } else {
                            store.setDayCoverPhoto(year, month, day, photo.id)
                        }
                        haptics.tapClick()
                    },
                    onInfoClick = { showInfo = !showInfo },
                    rotation = rotation,
                    modifier = Modifier
                        .centeredAt(DetailLayout.TitleCenterY, widthFraction = null)
                        .chromeFade(zoom),
                )
                DetailActionBar(
                    isFavorite = isFavorite,
                    markedForDelete = isMarkedForDelete,
                    onFavorite = {
                        store.toggleFavorite(photo.id)
                        haptics.tapClick()
                    },
                    onShare = { sharePhoto(context, photo) },
                    onKeep = onKeep?.let { keep ->
                        {
                            haptics.tapClick()
                            keep()
                        }
                    },
                    onDelete = {
                        if (isMarkedForDelete) haptics.tapClick() else haptics.bookThud(heavy = true)
                        onDelete()
                    },
                    rotation = rotation,
                    pickWording = pickWording,
                    modifier = Modifier
                        .centeredAt(DetailLayout.ActionBarCenterY, widthFraction = 1f - 2f * DetailLayout.SideInset)
                        .chromeFade(zoom),
                )
            }
        }

        // Shooting details, above the action bar.
        if (showInfo || infoAlpha.value > 0.01f) {
            DetailInfoCard(
                photo = photo,
                rotation = rotation,
                modifier = Modifier
                    .infoCardPlacement(photo, quarterTurn = orientation.isLandscape)
                    .graphicsLayer {
                        alpha = infoAlpha.value * (1f - zoom.dismissProgress)
                        translationY = (1f - infoAlpha.value) * 40f
                    },
            )
        }
    }
}

/** Fades the chrome while dragging down or when the picture is zoomed in. */
private fun Modifier.chromeFade(zoom: ZoomableState): Modifier = this.graphicsLayer {
    alpha = chromeFadeAlpha(zoom)
}

/** Chrome opacity for the picture's state: 1 at rest, 0 once zoomed in or dragged well down. */
internal fun chromeFadeAlpha(zoom: ZoomableState): Float {
    val zoomFade = ((zoom.scale - 1f) / 0.25f).coerceIn(0f, 1f)
    return (1f - zoom.dismissProgress) * (1f - zoomFade)
}

/**
 * Centres the element horizontally and puts its vertical centre at [yFraction] of the container height.
 * [widthFraction] fixes its width as a fraction of the container width (null: natural width).
 */
private fun Modifier.centeredAt(yFraction: Float, widthFraction: Float?): Modifier =
    this.layout { measurable, c ->
        val cc = if (widthFraction != null) {
            val w = (c.maxWidth * widthFraction).roundToInt()
            Constraints(minWidth = w, maxWidth = w, minHeight = 0, maxHeight = c.maxHeight)
        } else {
            Constraints(maxWidth = c.maxWidth, maxHeight = c.maxHeight)
        }
        val p = measurable.measure(cc)
        layout(c.maxWidth, c.maxHeight) {
            p.place((c.maxWidth - p.width) / 2, (c.maxHeight * yFraction - p.height / 2f).roundToInt())
        }
    }
