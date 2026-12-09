package app.fliphoto.onboarding

import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.addOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.cover.ClosedBook
import app.fliphoto.cover.ClosedBookCoverFraction
import app.fliphoto.cover.CoverShape
import app.fliphoto.data.BookCollection
import app.fliphoto.data.BookKind
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.Photo
import app.fliphoto.picker.UprightPage
import app.fliphoto.stage.DefaultBookBlobs
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import java.util.Calendar

/**
 * First screen when the photo permission is missing. A closed book (the real [ClosedBook], with no
 * photo to show yet) on the paper stage, one sentence, one pill.
 *
 * [deniedOnce]: the system dialog was refused; the text then says where to turn it on and the
 * pill reads "去设置" (the caller opens the app's system settings in [onRequest]).
 */
@Composable
fun PermissionScreen(onRequest: () -> Unit, deniedOnce: Boolean, modifier: Modifier = Modifier) {
    OnboardingPage(
        title = stringResource(R.string.permission_title),
        body = if (deniedOnce) stringResource(R.string.permission_settings_body) else stringResource(R.string.permission_private),
        actionText = if (deniedOnce) stringResource(R.string.permission_settings) else stringResource(R.string.permission_allow),
        onAction = onRequest,
        modifier = modifier,
    )
}

/** The library is readable but has nothing in it. */
@Composable
fun EmptyLibraryScreen(modifier: Modifier = Modifier) {
    OnboardingPage(
        title = stringResource(R.string.empty_library),
        body = null,
        actionText = null,
        onAction = {},
        modifier = modifier,
    )
}

@Composable
private fun OnboardingPage(
    title: String,
    body: String?,
    actionText: String?,
    onAction: () -> Unit,
    modifier: Modifier,
) {
    val orientation = LocalStageOrientation.current
    Box(modifier.fillMaxSize()) {
        PaperBackdrop(blobs = DefaultBookBlobs)
        Box(Modifier.fillMaxSize().systemBarsPadding()) {
            UprightPage(orientation, Modifier.fillMaxSize()) {
                BoxWithConstraints(Modifier.fillMaxSize()) {
                    val land = maxWidth > maxHeight
                    val bookH: Dp = if (land) maxHeight * 0.52f else minOf(maxWidth * 0.70f, maxHeight * 0.33f)
                    val bookW = bookH * (0.41f / 0.50f)
                    val book = remember { blankBook() }
                    val bookBox: @Composable () -> Unit = {
                        ClosedBook(
                            book = book,
                            coverPhoto = null,
                            spine = BookSpineColor.MEADOW,
                            title = book.year.toString(),
                            modifier = Modifier
                                .width(bookW)
                                .height(bookH)
                                .graphicsLayer { rotationZ = -5f }
                                .drawWithContent {
                                    drawContent()
                                    drawBlankCoverTint()
                                },
                        )
                    }
                    val text: @Composable () -> Unit = {
                        Column(
                            horizontalAlignment = if (land) Alignment.Start else Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            Text(
                                title,
                                style = Stage.title(28.sp, Stage.Paper.ink),
                                textAlign = if (land) TextAlign.Start else TextAlign.Center,
                            )
                            if (body != null) {
                                Text(
                                    body,
                                    style = Stage.body(15.sp, Stage.Paper.inkSoft),
                                    textAlign = if (land) TextAlign.Start else TextAlign.Center,
                                )
                            }
                            if (actionText != null) {
                                Spacer(Modifier.height(10.dp))
                                StagePill(actionText, onClick = onAction, minWidth = 160.dp)
                            }
                        }
                    }
                    if (land) {
                        androidx.compose.foundation.layout.Row(
                            Modifier.fillMaxSize().padding(horizontal = 48.dp),
                            horizontalArrangement = Arrangement.spacedBy(48.dp, Alignment.CenterHorizontally),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            bookBox()
                            Box(Modifier.weight(1f, fill = false)) { text() }
                        }
                    } else {
                        Column(
                            Modifier.fillMaxSize().padding(horizontal = 32.dp),
                            verticalArrangement = Arrangement.spacedBy(36.dp, Alignment.CenterVertically),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            bookBox()
                            text()
                        }
                    }
                }
            }
        }
    }
}

/** A year book with no real photos: only its shape and thickness are used. */
private fun blankBook(): BookCollection {
    val year = Calendar.getInstance().get(Calendar.YEAR)
    val blank = Photo(
        id = 0L, uri = Uri.EMPTY, dateMillis = 0L, sizeBytes = 0L, width = 3, height = 4, name = "", bucket = "",
    )
    return BookCollection(
        id = "onboarding", kind = BookKind.YEAR, title = "$year", wheelLabel = "$year", subtitle = "",
        year = year, photos = List(140) { blank }, months = emptyList(), defaultCover = blank,
    )
}

/**
 * With no photo the cover would be bare white: fill the part of the cover board below the dark
 * band with a sage cloth colour (a little see-through so the hinge groove still shows).
 */
private fun ContentDrawScope.drawBlankCoverTint() {
    val w = size.width * ClosedBookCoverFraction
    val h = size.height
    val outline = Path().apply { addOutline(CoverShape.createOutline(Size(w, h), layoutDirection, this@drawBlankCoverTint)) }
    val lower = 0.008f * w
    val below = Path().apply {
        moveTo(0f, h * 0.315f + lower)
        quadraticBezierTo(w * 0.52f, h * 0.29f + lower, w, h * 0.205f + lower)
        lineTo(w, h)
        lineTo(0f, h)
        close()
    }
    clipPath(outline) { clipPath(below) { drawRect(Color(0xFFA7C6AE).copy(alpha = 0.9f), size = Size(w, h)) } }
}
