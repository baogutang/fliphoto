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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.data.AtelierStore
import app.fliphoto.media.DeleteQueue
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.rememberLocalizedFormats

/**
 * The six kinds of cleanup. Each row shows its count; similar photos and bursts also say how many
 * groups there are and how much the suggestion would free. Nothing is picked here.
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
) {
    val formats = rememberLocalizedFormats()
    Box(Modifier.fillMaxSize()) {
        PaperListPage(stringResource(R.string.cleanup_title), onBack, bottomPadding = 96) {
            items(CleanupCategory.entries.size) { index ->
                val category = CleanupCategory.entries[index]
                val grouped = when (category) {
                    CleanupCategory.Similar -> similar
                    CleanupCategory.Bursts -> bursts
                    else -> null
                }
                val isGrouped = category == CleanupCategory.Similar || category == CleanupCategory.Bursts
                val count = if (isGrouped) grouped?.photoCount else catalog?.selections?.get(category)?.items?.size
                val enabled = (count ?: 0) > 0
                val hint = when {
                    count == null -> stringResource(R.string.cleanup_scanning)
                    !enabled -> stringResource(category.empty)
                    grouped != null -> groupSummary(grouped, formats.size(grouped.suggestedBytes))
                    else -> stringResource(R.string.cleanup_reclaimable, formats.size(catalog?.selections?.get(category)?.bytes ?: 0L))
                }
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 74.dp)
                        .clickable(interactionSource = null, indication = null, enabled = enabled,
                            role = Role.Button, onClick = { onOpen(category) })
                        .padding(horizontal = 6.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(stringResource(category.title), style = Stage.title(20.sp, if (enabled) Stage.Paper.ink else Stage.Paper.inkSoft))
                        Text(hint, style = Stage.body(13.sp, Stage.Paper.inkSoft))
                    }
                    if (count != null) {
                        Text(formats.count(count), style = Stage.numeral(25.sp, if (enabled) Stage.Paper.ink else Stage.Paper.inkSoft))
                    }
                    if (enabled) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Stage.Paper.inkSoft)
                }
            }
        }
        ReviewBar(
            queue, store, active, onReview,
            Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 18.dp, start = 16.dp, end = 16.dp),
        )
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
    Box(Modifier.fillMaxSize()) {
        PaperBackdrop()
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 16.dp)) {
            StageIconButton(
                Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back),
                onClick = onBack, modifier = Modifier.padding(top = 8.dp),
            )
            Text(title, style = Stage.title(36.sp, Stage.Paper.ink), modifier = Modifier.padding(4.dp, 10.dp, 4.dp, 12.dp))
            LazyColumn(contentPadding = PaddingValues(bottom = bottomPadding.dp), content = content)
        }
    }
}
