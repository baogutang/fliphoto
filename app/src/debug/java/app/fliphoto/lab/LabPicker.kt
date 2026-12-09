package app.fliphoto.lab

import android.util.Log
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.cover.ClosedBook
import app.fliphoto.picker.CoverPickerScreen
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill

/**
 * Lab entry for task E, cover picker (screen `picker`).
 *
 *   fp launch picker [book I] [orient left|right]
 *
 * `book I` picks the I-th book of the shelf (default 0). After "返回" / "确认" the lab shows the
 * book as the store dresses it now (proof that the choice persisted) and a pill to open again.
 */
@Composable
fun LabPicker(env: LabEnv) {
    val index = (env.args["book"]?.toIntOrNull() ?: 0).coerceIn(0, env.books.lastIndex)
    val book = env.books[index]
    var open by remember { mutableStateOf(true) }
    if (open) {
        CoverPickerScreen(
            book = book,
            bookIndexHint = index,
            store = env.store,
            haptics = env.haptics,
            onDone = {
                val c = env.store.coverConfigFor(book.id, index)
                Log.i("FpLab", "picker done book=${book.id} spine=${c.spineColor} customPhotoId=${c.customPhotoId}")
                open = false
            },
        )
    } else {
        Box(Modifier.fillMaxSize()) {
            PaperBackdrop()
            Column(
                Modifier.fillMaxSize().systemBarsPadding(),
                verticalArrangement = Arrangement.spacedBy(24.dp, Alignment.CenterVertically),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                ClosedBook(book, env.store, index, Modifier.width(240.dp).height(292.dp))
                val c = env.store.coverConfigFor(book.id, index)
                Text("书脊 ${androidx.compose.ui.res.stringResource(c.spineColor.label)} · 封面 ${c.customPhotoId ?: "自动"}", style = Stage.body(14.sp, Stage.Paper.inkSoft))
                StagePill("重新打开", onClick = { open = true })
            }
        }
    }
}
