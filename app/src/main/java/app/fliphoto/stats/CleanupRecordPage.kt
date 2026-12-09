package app.fliphoto.stats

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.R
import app.fliphoto.cleanup.PaperListPage
import app.fliphoto.stage.Stage
import app.fliphoto.stage.rememberLocalizedFormats
import java.time.YearMonth

@Composable
internal fun CleanupRecordPage(
    totalBytes: Long,
    history: Map<YearMonth, CleanedMonth>,
    remaining: Map<YearMonth, Int>,
    onBack: () -> Unit,
    restoredByMonth: Map<YearMonth, Int> = emptyMap(),
    onOpen: (YearMonth) -> Unit,
) {
    val formats = rememberLocalizedFormats()
    val years = remember(remaining, history) { (remaining.keys + history.keys).map { it.year }.distinct().sortedDescending() }
    val count = remember(history) { history.values.sumOf { it.count } }
    PaperListPage(stringResource(R.string.cleanup_record), onBack) {
        item {
            Column(Modifier.fillMaxWidth().padding(start = 6.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(stringResource(R.string.cleanup_total_space), style = Stage.body(14.sp, Stage.Paper.inkSoft))
                Text(formats.size(totalBytes), style = Stage.numeral(42.sp, Stage.Paper.ink))
                if (history.isEmpty() && totalBytes > 0L) {
                    // Older versions only kept the running total, so there is nothing month-by-month to show.
                    Text(stringResource(R.string.cleanup_record_legacy_note), style = Stage.body(14.sp, Stage.Paper.inkSoft))
                } else {
                    Text(pluralStringResource(R.plurals.cleanup_total_count, count.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(), count), style = Stage.title(17.sp, Stage.Paper.ink))
                }
            }
        }
        if (history.isEmpty() && totalBytes <= 0L) {
            item {
                Column(Modifier.padding(start = 6.dp, bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(stringResource(R.string.cleanup_record_empty_action), style = Stage.title(16.sp, Stage.Paper.ink))
                    Text(stringResource(R.string.cleanup_record_empty_hint), style = Stage.body(14.sp, Stage.Paper.inkSoft))
                }
            }
        }
        if (years.isNotEmpty()) {
            item {
                Text(stringResource(R.string.cleanup_heatmap_hint), Modifier.padding(start = 6.dp), style = Stage.body(13.sp, Stage.Paper.inkSoft))
                Row(Modifier.fillMaxWidth().height(36.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.width(46.dp))
                    for (month in 1..12) {
                        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                            Text(formats.digits(month), style = Stage.numeral(12.sp, Stage.Paper.inkSoft))
                        }
                    }
                }
            }
            items(years, key = { it }) { year ->
                Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.width(46.dp), contentAlignment = Alignment.CenterStart) {
                        Text(formats.digits(year), style = Stage.numeral(15.sp, Stage.Paper.ink))
                    }
                    for (month in 1..12) {
                        val key = YearMonth.of(year, month)
                        val active = remaining[key] ?: 0
                        val cleaned = ((history[key]?.count ?: 0L) - (restoredByMonth[key] ?: 0)).coerceAtLeast(0L)
                        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                            if (active > 0 || cleaned > 0) {
                                val fraction = cleanedFraction(active, cleaned)
                                val percent = remember(fraction, formats) { formats.percent(fraction.toDouble()) }
                                val label = stringResource(R.string.cleanup_heatmap_cell, formats.monthYear(year, month), percent)
                                Box(
                                    Modifier.fillMaxWidth().height(48.dp)
                                        .semantics { contentDescription = label }
                                        .clickable(interactionSource = null, indication = null, role = Role.Button) { onOpen(key) },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Box(
                                        Modifier.size(17.dp).background(
                                            Stage.Paper.ink.copy(alpha = 0.10f + 0.80f * fraction),
                                            RoundedCornerShape(4.dp),
                                        ),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun TrashInfoPage(onBack: () -> Unit) {
    PaperListPage(stringResource(R.string.cleanup_trash_title), onBack) {
        item {
            Column(Modifier.padding(horizontal = 6.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(stringResource(R.string.cleanup_trash_move), style = Stage.title(20.sp, Stage.Paper.ink))
                Text(stringResource(R.string.cleanup_trash_restore), style = Stage.body(16.sp, Stage.Paper.ink))
                Text(stringResource(R.string.cleanup_trash_no_permanent), style = Stage.body(16.sp, Stage.Paper.inkSoft))
            }
        }
    }
}
