package app.fliphoto.cleanup

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.media.DeleteQueue
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.StagePill
import app.fliphoto.stage.rememberLocalizedFormats

/**
 * The kinds of cleanup in one scope. Each row shows its count; similar photos and bursts also say
 * how many groups there are and how much the suggestion would free. Nothing is picked here.
 *
 * The whole library ([header] null): the six kinds, "全部" (the one-by-one wheel) first. A month,
 * a year or a book ([header] set): its five kinds, then the one-by-one look at the rest
 * ([oneByOne]); kinds with nothing in the scope stay in place, greyed out.
 */
@Composable
internal fun CleanupPage(
    catalog: CleanupCatalog?,
    similar: GroupedCleanup?,
    bursts: GroupedCleanup?,
    queue: DeleteQueue,
    store: AtelierStore,
    active: Boolean,
    onBack: () -> Unit,
    onOpen: (CleanupCategory) -> Unit,
    onReview: () -> Unit,
    title: String = stringResource(R.string.cleanup_title),
    header: ScopeHeader? = null,
    oneByOne: OneByOneRow? = null,
) {
    val formats = rememberLocalizedFormats()
    val categories = if (header == null) CleanupCategory.entries else ScopedCategories
    Box(Modifier.fillMaxSize()) {
        PaperListPage(title, onBack, bottomPadding = 96) {
            if (header != null) {
                item {
                    Column(
                        Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 14.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(header.subtitle, style = Stage.body(15.sp, Stage.Paper.ink))
                        header.progress?.let { Text(it, style = Stage.body(14.sp, Stage.Paper.inkSoft)) }
                        Text(header.hint, style = Stage.body(14.sp, Stage.Paper.inkSoft), modifier = Modifier.padding(top = 6.dp))
                    }
                }
            }
            items(categories.size) { index ->
                val category = categories[index]
                val grouped = when (category) {
                    CleanupCategory.Similar -> similar
                    CleanupCategory.Bursts -> bursts
                    else -> null
                }
                val isGrouped = category == CleanupCategory.Similar || category == CleanupCategory.Bursts
                val count = if (isGrouped) grouped?.photoCount else catalog?.selections?.get(category)?.items?.size
                val hint = when {
                    count == null -> stringResource(R.string.cleanup_scanning)
                    count == 0 -> stringResource(category.empty)
                    grouped != null -> groupSummary(grouped, formats.size(grouped.suggestedBytes))
                    else -> stringResource(R.string.cleanup_reclaimable, formats.size(catalog?.selections?.get(category)?.bytes ?: 0L))
                }
                CategoryRow(stringResource(category.title), hint, count?.let(formats::count), enabled = (count ?: 0) > 0) {
                    onOpen(category)
                }
            }
            if (oneByOne != null) {
                item {
                    CategoryRow(oneByOne.title, oneByOne.hint, oneByOne.count?.let(formats::count), enabled = true) {
                        oneByOne.onOpen(false)
                    }
                    if (oneByOne.canRestart) {
                        StagePill(
                            stringResource(R.string.cleanup_restart),
                            onClick = { oneByOne.onOpen(true) },
                            height = 40.dp,
                            modifier = Modifier.padding(start = 6.dp, top = 2.dp),
                        )
                    }
                }
            }
        }
        ReviewBar(
            queue, store, active, onReview,
            Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 18.dp, start = 16.dp, end = 16.dp),
        )
    }
}

/** The kinds a scoped page lists, in the order it lists them. */
private val ScopedCategories = listOf(
    CleanupCategory.Similar,
    CleanupCategory.Bursts,
    CleanupCategory.Screenshots,
    CleanupCategory.LongVideos,
    CleanupCategory.LargeFiles,
)

/** Under a scoped page's title: "2026 年 1 月 · 共 312 项", the progress line, the hint. */
@Immutable
internal data class ScopeHeader(val subtitle: String, val progress: String?, val hint: String)

/**
 * "逐张翻看本月 · 未看 N 项 · 按日期" ([count]: the photos not looked at yet). [onOpen] (fromStart)
 * opens the wheel at the first such photo, or at the very first with "从头再看一遍" ([canRestart]).
 */
@Immutable
internal class OneByOneRow(
    val title: String,
    val hint: String,
    val count: Int?,
    val canRestart: Boolean,
    val onOpen: (fromStart: Boolean) -> Unit,
)

@Composable
private fun CategoryRow(title: String, hint: String, count: String?, enabled: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 74.dp)
            .clickable(interactionSource = null, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 6.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, style = Stage.title(20.sp, if (enabled) Stage.Paper.ink else Stage.Paper.inkSoft))
            Text(hint, style = Stage.body(13.sp, Stage.Paper.inkSoft))
        }
        if (count != null) {
            Text(count, style = Stage.numeral(25.sp, if (enabled) Stage.Paper.ink else Stage.Paper.inkSoft))
        }
        if (enabled) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Stage.Paper.inkSoft)
    }
}

/** "共 N 组 · 建议清 M 张（约 X）" (the second half only when something is suggested). */
@Composable
internal fun groupSummary(grouped: GroupedCleanup, size: String): String {
    val groups = pluralStringResource(R.plurals.cleanup_group_total, grouped.groups.size, grouped.groups.size)
    val n = grouped.suggested.size
    if (n == 0) return groups
    return groups + " · " + pluralStringResource(R.plurals.cleanup_group_suggest, n, n, size)
}

@Composable
internal fun PaperListPage(
    title: String,
    onBack: () -> Unit,
    bottomPadding: Int = 20,
    content: LazyListScope.() -> Unit,
) {
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize().countTouches()) {
        PaperBackdrop()
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 16.dp)) {
            StageIconButton(
                Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back),
                onClick = onBack, modifier = Modifier.padding(top = 8.dp),
            )
            Text(
                title, style = Stage.title(36.sp, Stage.Paper.ink), maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(4.dp, 10.dp, 4.dp, 12.dp),
            )
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding.dp), content = content)
        }
    }
}
