package app.fliphoto.settings

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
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
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import app.fliphoto.R
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.app.openAppSettings
import app.fliphoto.data.AtelierStore
import app.fliphoto.data.CustomBookRecord
import app.fliphoto.data.Photo
import app.fliphoto.stage.DefaultBookBlobs
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats
import kotlinx.coroutines.delay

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
    val formats = rememberLocalizedFormats()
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
                Box(Modifier.padding(top = 8.dp)) { StageIconButton(Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back), onClick = onBack) }
                Text(stringResource(R.string.cleanup_settings), style = Stage.title(36.sp, Stage.Paper.ink), modifier = Modifier.padding(start = 4.dp, top = 10.dp, bottom = 6.dp))
            }
        }

        item(key = "feel", contentType = "section") { SectionTitle(stringResource(R.string.settings_feel)) }
        item(key = "sound", contentType = "row") {
            ToggleRow(stringResource(R.string.settings_sound), stringResource(R.string.settings_sound_hint), store.soundEnabled) { store.toggleSound() }
        }
        item(key = "haptics", contentType = "row") {
            ToggleRow(stringResource(R.string.settings_haptics), stringResource(R.string.settings_haptics_hint), store.hapticsEnabled) { store.toggleHaptics() }
        }

        item(key = "cleaned", contentType = "section") { SectionTitle(stringResource(R.string.settings_space_freed)) }
        item(key = "cleanedValue", contentType = "block") {
            val (number, unit) = formats.sizeParts(store.totalBytesCleaned)
            Column(Modifier.padding(horizontal = 24.dp)) {
                Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(number, style = Stage.numeral(56.sp, Stage.Paper.ink))
                    Text(unit, style = Stage.title(20.sp, Stage.Paper.ink), modifier = Modifier.padding(bottom = 6.dp))
                }
                Text(
                    stringResource(R.string.settings_trash_hint),
                    style = Stage.body(13.sp, Stage.Paper.inkSoft),
                    modifier = Modifier.padding(top = 10.dp),
                )
            }
        }

        item(key = "library", contentType = "section") { SectionTitle(stringResource(R.string.library)) }
        item(key = "libraryValue", contentType = "block") {
            val (p, v) = libraryCount
            Text(
                stringResource(
                    R.string.settings_library_count,
                    pluralStringResource(R.plurals.photo_count, p, p),
                    pluralStringResource(R.plurals.video_count, v, v),
                ),
                style = Stage.body(16.sp, Stage.Paper.ink),
                modifier = Modifier.padding(horizontal = 24.dp),
            )
        }

        item(key = "books", contentType = "section") { SectionTitle(stringResource(R.string.settings_books)) }
        val books = store.customBooks.toList()
        if (books.isEmpty()) {
            item(key = "booksEmpty", contentType = "block") {
                Text(stringResource(R.string.settings_books_empty), style = Stage.body(15.sp, Stage.Paper.inkSoft), modifier = Modifier.padding(horizontal = 24.dp))
            }
        } else {
            items(books.size, key = { books[it].id }, contentType = { "book" }) { i ->
                CustomBookRow(books[i], store)
            }
            item(key = "booksNote", contentType = "block") {
                Text(
                    stringResource(R.string.settings_delete_book_hint),
                    style = Stage.body(12.sp, Stage.Paper.inkSoft),
                    modifier = Modifier.padding(start = 24.dp, end = 24.dp, top = 6.dp),
                )
            }
        }
        item(key = "booksNew", contentType = "block") {
            Box(Modifier.padding(start = 20.dp, top = 12.dp)) {
                StagePill(stringResource(R.string.settings_create), onClick = onNew, icon = Icons.Rounded.Add)
            }
        }

        if (onOpenCleanupRecord != null) item(key = "cleanupRecord", contentType = "row") {
            LinkRow(stringResource(R.string.cleanup_record), stringResource(R.string.cleanup_record_link), onOpenCleanupRecord)
        }
        if (onOpenTrashInfo != null) item(key = "trashInfo", contentType = "row") {
            LinkRow(stringResource(R.string.cleanup_trash_title), stringResource(R.string.cleanup_trash_link), onOpenTrashInfo)
        }

        item(key = "more", contentType = "section") { SectionTitle(stringResource(R.string.settings_more)) }
        item(key = "language", contentType = "row") {
            val title = stringResource(R.string.language)
            val current = formats.locale.getDisplayLanguage(formats.locale)
                .replaceFirstChar { it.titlecase(formats.locale) }
            if (Build.VERSION.SDK_INT >= 33) {
                LinkRow(title, current) {
                    val intent = Intent(Settings.ACTION_APP_LOCALE_SETTINGS, Uri.fromParts("package", context.packageName, null))
                    if (runCatching { context.startActivity(intent) }.isFailure) openAppSettings(context)
                }
            } else {
                Column(
                    Modifier.fillMaxWidth().defaultMinSize(minHeight = 60.dp).padding(horizontal = 24.dp),
                    verticalArrangement = Arrangement.Center,
                ) {
                    Text(title, style = Stage.title(17.sp, Stage.Paper.ink))
                    Text(stringResource(R.string.language_system, current), style = Stage.body(13.sp, Stage.Paper.inkSoft))
                }
            }
        }
        item(key = "yearbook", contentType = "row") { LinkRow(stringResource(R.string.yearbook), stringResource(R.string.settings_yearbook_hint), onOpenYearbook) }

        item(key = "about", contentType = "section") { SectionTitle(stringResource(R.string.settings_about)) }
        item(key = "aboutBody", contentType = "block") {
            Column(Modifier.padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (version.isNotEmpty()) Text(stringResource(R.string.settings_version, version), style = Stage.body(16.sp, Stage.Paper.ink))
                Text(
                    stringResource(R.string.settings_privacy),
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
            Text(book.title.ifBlank { stringResource(R.string.default_book_title) }, style = Stage.title(17.sp, Stage.Paper.ink), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(pluralStringResource(R.plurals.book_photo_count, book.photoIds.size, book.photoIds.size), style = Stage.body(13.sp, Stage.Paper.inkSoft))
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
                if (confirm) stringResource(R.string.settings_delete_confirm) else stringResource(R.string.delete),
                style = Stage.title(14.sp, Stage.Delete),
            )
        }
    }
}
