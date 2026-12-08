package app.fliphoto.settings

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import app.fliphoto.R
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.CustomBookRecord
import app.fliphoto.data.Photo
import app.fliphoto.stage.DefaultBookBlobs
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import kotlinx.coroutines.delay
import java.util.Locale

/**
 * Settings: one long list on the paper stage. Big small-headings, no cards.
 *
 * 手感 (声音, 触感) · 已腾出的空间 · 相册 · 我的翻页书 (新建 / 删除, all in this page) · 更多 · 关于.
 * Custom books only touch the app's own configuration, never the photos.
 *
 * [photos] is the whole library (newest first); it feeds the photo grid of "新建".
 */
@Composable
fun SettingsScreen(
    store: AtelierStore,
    libraryCount: Pair<Int, Int>,
    onBack: () -> Unit,
    onOpenYearbook: () -> Unit,
    onManageCustomBooks: () -> Unit = {},
    modifier: Modifier = Modifier,
    photos: List<Photo> = emptyList(),
    onOpenCleanupRecord: (() -> Unit)? = null,
    onOpenTrashInfo: (() -> Unit)? = null,
) {
    var creating by remember { mutableStateOf(false) }
    BackHandler(enabled = !creating, onBack = onBack)

    Box(modifier.fillMaxSize()) {
        PaperBackdrop(blobs = DefaultBookBlobs)
        SettingsList(
            store = store,
            libraryCount = libraryCount,
            onBack = onBack,
            onNew = { creating = true },
            onOpenYearbook = onOpenYearbook,
            onOpenCleanupRecord = onOpenCleanupRecord,
            onOpenTrashInfo = onOpenTrashInfo,
        )
        AnimatedVisibility(
            visible = creating,
            enter = slideInVertically(tween(340)) { it },
            exit = slideOutVertically(tween(280)) { it },
        ) {
            NewBookPage(
                photos = photos,
                onClose = { creating = false },
                onSave = { title, ids, spine ->
                    store.addCustomBook(title, ids, spine)
                    creating = false
                },
            )
        }
    }
}

@Composable
private fun SettingsList(
    store: AtelierStore,
    libraryCount: Pair<Int, Int>,
    onBack: () -> Unit,
    onNew: () -> Unit,
    onOpenYearbook: () -> Unit,
    onOpenCleanupRecord: (() -> Unit)?,
    onOpenTrashInfo: (() -> Unit)?,
) {
    val context = LocalContext.current
    val version = remember {
        runCatching {
            context.packageManager.getPackageInfo(context.packageName, 0).versionName
        }.getOrNull().orEmpty()
    }
    LazyColumn(
        // The viewport starts under the status bar, so rows never scroll up behind the clock.
        modifier = Modifier.fillMaxSize().statusBarsPadding(),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 48.dp),
    ) {
        item(key = "top", contentType = "top") {
            Column(Modifier.padding(horizontal = 16.dp)) {
                Box(Modifier.padding(top = 8.dp)) { StageIconButton(Icons.Rounded.ChevronLeft, "返回", onClick = onBack) }
                Text("设置", style = Stage.title(36.sp, Stage.Paper.ink), modifier = Modifier.padding(start = 4.dp, top = 10.dp, bottom = 6.dp))
            }
        }

        item(key = "feel", contentType = "section") { SectionTitle("手感") }
        item(key = "sound", contentType = "row") {
            ToggleRow("声音", "翻页、开合书本的声音", store.soundEnabled) { store.toggleSound() }
        }
        item(key = "haptics", contentType = "row") {
            ToggleRow("触感", "转动、翻页时的轻微震动", store.hapticsEnabled) { store.toggleHaptics() }
        }

        item(key = "cleaned", contentType = "section") { SectionTitle("已腾出的空间") }
        item(key = "cleanedValue", contentType = "block") {
            val (number, unit) = formatBytes(store.totalBytesCleaned)
            Column(Modifier.padding(horizontal = 24.dp)) {
                Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(number, style = Stage.numeral(56.sp, Stage.Paper.ink))
                    Text(unit, style = Stage.title(20.sp, Stage.Paper.ink), modifier = Modifier.padding(bottom = 6.dp))
                }
                Text(
                    "删除的照片会先进系统的最近删除，30 天内可以恢复",
                    style = Stage.body(13.sp, Stage.Paper.inkSoft),
                    modifier = Modifier.padding(top = 10.dp),
                )
            }
        }

        item(key = "library", contentType = "section") { SectionTitle("相册") }
        item(key = "libraryValue", contentType = "block") {
            val (p, v) = libraryCount
            Text(
                String.format(Locale.US, "%,d 张照片 · %,d 个视频", p, v),
                style = Stage.body(16.sp, Stage.Paper.ink),
                modifier = Modifier.padding(horizontal = 24.dp),
            )
        }

        item(key = "books", contentType = "section") { SectionTitle("我的翻页书") }
        val books = store.customBooks.toList()
        if (books.isEmpty()) {
            item(key = "booksEmpty", contentType = "block") {
                Text("还没有自己的书。", style = Stage.body(15.sp, Stage.Paper.inkSoft), modifier = Modifier.padding(horizontal = 24.dp))
            }
        } else {
            items(books.size, key = { books[it].id }, contentType = { "book" }) { i ->
                CustomBookRow(books[i], store)
            }
            item(key = "booksNote", contentType = "block") {
                Text(
                    "删除一本书只删除这本书的设置，照片都还在。",
                    style = Stage.body(12.sp, Stage.Paper.inkSoft),
                    modifier = Modifier.padding(start = 24.dp, end = 24.dp, top = 6.dp),
                )
            }
        }
        item(key = "booksNew", contentType = "block") {
            Box(Modifier.padding(start = 20.dp, top = 12.dp)) {
                StagePill("新建", onClick = onNew, icon = Icons.Rounded.Add)
            }
        }

        if (onOpenCleanupRecord != null) item(key = "cleanupRecord", contentType = "row") {
            LinkRow(stringResource(R.string.cleanup_record), stringResource(R.string.cleanup_record_link), onOpenCleanupRecord)
        }
        if (onOpenTrashInfo != null) item(key = "trashInfo", contentType = "row") {
            LinkRow(stringResource(R.string.cleanup_trash_title), stringResource(R.string.cleanup_trash_link), onOpenTrashInfo)
        }

        item(key = "more", contentType = "section") { SectionTitle("更多") }
        item(key = "yearbook", contentType = "row") { LinkRow("年度影集", "把一年做成海报和视频", onOpenYearbook) }

        item(key = "about", contentType = "section") { SectionTitle("关于") }
        item(key = "aboutBody", contentType = "block") {
            Column(Modifier.padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (version.isNotEmpty()) Text("版本 $version", style = Stage.body(16.sp, Stage.Paper.ink))
                Text(
                    "所有处理都在这台手机上完成。FliPhoto 没有网络权限。",
                    style = Stage.body(14.sp, Stage.Paper.inkSoft),
                )
                Spacer(Modifier.navigationBarsPadding())
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text,
        style = Stage.title(22.sp, Stage.Paper.ink),
        modifier = Modifier.padding(start = 24.dp, end = 24.dp, top = 36.dp, bottom = 10.dp),
    )
}

@Composable
private fun ToggleRow(title: String, hint: String, checked: Boolean, onToggle: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 60.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Switch,
                onClick = onToggle,
            )
            .padding(horizontal = 24.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Stage.title(17.sp, Stage.Paper.ink))
            Text(hint, style = Stage.body(13.sp, Stage.Paper.inkSoft))
        }
        StageSwitch(checked = checked, onCheckedChange = { onToggle() }, label = title)
    }
}

@Composable
private fun LinkRow(title: String, hint: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 60.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = 24.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Stage.title(17.sp, Stage.Paper.ink))
            Text(hint, style = Stage.body(13.sp, Stage.Paper.inkSoft))
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Stage.Paper.inkFaint)
    }
}

@Composable
private fun CustomBookRow(book: CustomBookRecord, store: AtelierStore) {
    var confirm by remember(book.id) { mutableStateOf(false) }
    LaunchedEffect(confirm) {
        if (confirm) {
            delay(4000)
            confirm = false
        }
    }
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = 60.dp).padding(horizontal = 24.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(14.dp).clip(CircleShape).background(book.spineColor.color))
        Spacer(Modifier.size(14.dp))
        Column(Modifier.weight(1f)) {
            Text(book.title, style = Stage.title(17.sp, Stage.Paper.ink), maxLines = 1)
            Text("${book.photoIds.size} 张", style = Stage.body(13.sp, Stage.Paper.inkSoft))
        }
        Box(
            Modifier
                .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    role = Role.Button,
                ) {
                    if (confirm) store.deleteCustomBook(book.id) else confirm = true
                },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                if (confirm) "确认删除" else "删除",
                style = Stage.title(14.sp, Stage.Delete),
            )
        }
    }
}

/** (number, unit) for the big "已腾出" figure, in the app's one size format ([PhotoRepository.humanBytes]). */
internal fun formatBytes(bytes: Long): Pair<String, String> {
    val text = app.fliphoto.data.PhotoRepository.humanBytes(bytes)
    return text.substringBefore(' ') to text.substringAfter(' ')
}
