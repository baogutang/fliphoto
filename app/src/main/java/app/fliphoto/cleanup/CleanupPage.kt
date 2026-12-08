package app.fliphoto.cleanup

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.stage.PaperBackdrop
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageIconButton
import app.fliphoto.stage.rememberLocalizedFormats

@Composable
internal fun CleanupPage(
    catalog: CleanupCatalog?,
    similar: SimilarSelection?,
    onBack: () -> Unit,
    onOpen: (CleanupCategory) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    PaperListPage(stringResource(R.string.cleanup_title), onBack) {
        items(CleanupCategory.entries.size) { index ->
            val category = CleanupCategory.entries[index]
            val selection = if (category == CleanupCategory.Similar) similar?.selection else catalog?.selections?.get(category)
            val count = selection?.items?.size ?: 0
            val enabled = count > 0
            val hint = when {
                selection == null -> stringResource(R.string.cleanup_scanning)
                !enabled -> stringResource(category.empty)
                else -> stringResource(R.string.cleanup_reclaimable, formats.size(selection.bytes))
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
                if (selection != null) {
                    Text(formats.count(count), style = Stage.numeral(25.sp, if (enabled) Stage.Paper.ink else Stage.Paper.inkSoft))
                }
                if (enabled) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Stage.Paper.inkSoft)
            }
        }
    }
}

@Composable
internal fun PaperListPage(title: String, onBack: () -> Unit, content: LazyListScope.() -> Unit) {
    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize()) {
        PaperBackdrop()
        Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 16.dp)) {
            StageIconButton(
                Icons.Rounded.ChevronLeft, stringResource(R.string.cleanup_back),
                onClick = onBack, modifier = Modifier.padding(top = 8.dp),
            )
            Text(title, style = Stage.title(36.sp, Stage.Paper.ink), modifier = Modifier.padding(4.dp, 10.dp, 4.dp, 12.dp))
            LazyColumn(contentPadding = PaddingValues(bottom = 20.dp), content = content)
        }
    }
}
