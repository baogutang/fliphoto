package app.fliphoto.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.BookSpineColor
import app.fliphoto.data.Photo
import app.fliphoto.picker.PhotoPickGrid
import app.fliphoto.picker.SpineColorRow
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill

/**
 * "新建翻页书": name, spine colour, then tick photos in the same grid the cover picker uses.
 * Saving only writes the book's settings to the store; no photo file is touched.
 */
@Composable
internal fun NewBookPage(
    photos: List<Photo>,
    onClose: () -> Unit,
    onSave: (title: String, photoIds: List<Long>, spine: BookSpineColor) -> Unit,
) {
    var name by remember { mutableStateOf("") }
    var spine by remember { mutableStateOf(BookSpineColor.IRIS) }
    val picked = remember { mutableStateMapOf<Long, Boolean>() }
    val pickedSet = remember(picked.size) { picked.keys.toSet() }
    val onTap = remember(photos) {
        { p: Photo -> if (picked.remove(p.id) == null) picked[p.id] = true }
    }
    BackHandler(onBack = onClose)

    Column(
        Modifier
            .fillMaxSize()
            .background(Stage.Paper.bg)
            .systemBarsPadding()
            .imePadding(),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageIconButton(Icons.Rounded.Close, stringResource(R.string.close), onClick = onClose)
            Spacer(Modifier.weight(1f))
            val ready = picked.isNotEmpty()
            StagePill(
                text = stringResource(R.string.save),
                onClick = {
                    if (ready) {
                        val ids = photos.filter { it.id in picked }.map { it.id }
                        onSave(name.trim(), ids, spine)
                    }
                },
                fill = if (ready) Stage.Keep else Stage.Paper.chromeFill,
                ink = if (ready) androidx.compose.ui.graphics.Color.White else Stage.Paper.inkFaint,
                minWidth = 84.dp,
            )
        }
        Text(stringResource(R.string.book_new), style = Stage.title(30.sp, Stage.Paper.ink), modifier = Modifier.padding(start = 24.dp, top = 12.dp))
        Box(Modifier.padding(horizontal = 24.dp, vertical = 14.dp)) {
            BasicTextField(
                value = name,
                onValueChange = { if (it.length <= 12) name = it },
                singleLine = true,
                textStyle = Stage.title(20.sp, Stage.Paper.ink),
                cursorBrush = SolidColor(Stage.Paper.ink),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                modifier = Modifier.fillMaxWidth(),
                decorationBox = { inner ->
                    Column {
                        Box(Modifier.padding(vertical = 8.dp)) {
                            if (name.isEmpty()) Text(stringResource(R.string.book_name_hint), style = Stage.title(20.sp, Stage.Paper.inkFaint))
                            inner()
                        }
                        Box(Modifier.fillMaxWidth().height(1.5.dp).background(Stage.PageGridLine))
                    }
                },
            )
        }
        SpineColorRow(spine, { spine = it }, Modifier.padding(horizontal = 12.dp))
        Text(
            text = if (picked.isEmpty()) stringResource(R.string.book_pick) else pluralStringResource(R.plurals.book_pick_count, picked.size, picked.size),
            style = Stage.title(16.sp, Stage.Paper.inkSoft),
            modifier = Modifier.padding(start = 24.dp, top = 14.dp, bottom = 10.dp),
        )
        PhotoPickGrid(
            photos = photos,
            selectedIds = pickedSet,
            onTap = onTap,
            modifier = Modifier.weight(1f).fillMaxWidth(),
        )
    }
}
