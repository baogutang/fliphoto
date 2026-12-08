package app.fliphoto.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBackIosNew
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.cover.ClosedBook
import app.fliphoto.picker.PhotoPickGrid
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton

/** 贴纸工坊 starts here: pick the photo to cut out. */
@Composable
internal fun StickerChooser(app: AppState) {
    val items = app.library.items
    val stills = remember(items) { items.filter { !it.isVideo } }
    ChooserPage(title = "选一张照片", hint = "把照片里的主体抠出来，做成贴纸", onBack = { app.nav.pop() }) {
        PhotoPickGrid(
            photos = stills,
            selectedIds = emptySet(),
            onTap = { photo ->
                app.haptics.tapClick()
                app.nav.push(Route.Sticker(photo.id))
            },
            modifier = Modifier.weight(1f).fillMaxWidth(),
            showMarks = false,
        )
    }
}

/** 年度影集 starts here: pick the book to turn into a poster or a video. */
@Composable
internal fun YearbookChooser(app: AppState) {
    val shelf = app.shelf.orEmpty()
    ChooserPage(title = "选一本书", hint = "做成海报或视频，存进相册", onBack = { app.nav.pop() }) {
        LazyVerticalGrid(
            columns = GridCells.Fixed(2),
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = PaddingValues(start = 22.dp, end = 22.dp, top = 6.dp, bottom = 28.dp),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            itemsIndexed(shelf, key = { _, b -> b.id }) { i, book ->
                val interaction = remember { MutableInteractionSource() }
                Column(
                    Modifier.clickable(interactionSource = interaction, indication = null) {
                        app.haptics.tapClick()
                        app.nav.push(Route.Yearbook(book.id))
                    },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    ClosedBook(book, app.store, i, Modifier.fillMaxWidth().aspectRatio(0.41f / 0.50f))
                    Text(
                        text = book.title,
                        style = Stage.title(17.sp, Stage.Paper.ink),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                    Text(book.subtitle, style = Stage.body(13.sp, Stage.Paper.inkSoft), maxLines = 1)
                }
            }
        }
    }
}

@Composable
private fun ChooserPage(
    title: String,
    hint: String,
    onBack: () -> Unit,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    Column(
        Modifier
            .fillMaxSize()
            .background(Stage.Paper.bg)
            .systemBarsPadding(),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(Icons.Rounded.ArrowBackIosNew, "返回", onClick = onBack)
        }
        Text(title, style = Stage.title(30.sp, Stage.Paper.ink), modifier = Modifier.padding(start = 24.dp, top = 12.dp))
        Text(
            hint,
            style = Stage.body(15.sp, Stage.Paper.inkSoft),
            modifier = Modifier.padding(start = 24.dp, top = 4.dp, bottom = 14.dp),
        )
        content()
    }
}
