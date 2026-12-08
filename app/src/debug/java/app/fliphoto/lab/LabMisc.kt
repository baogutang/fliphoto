package app.fliphoto.lab

import android.util.Log
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import app.fliphoto.data.Photo
import app.fliphoto.detail.PhotoDetailScreen
import app.fliphoto.onboarding.EmptyLibraryScreen
import app.fliphoto.onboarding.PermissionScreen
import app.fliphoto.settings.SettingsScreen
import app.fliphoto.timeline.TimelineDebug
import app.fliphoto.timeline.TimelineScreen
import kotlinx.coroutines.delay

/**
 * Lab entry for task E (screen `misc`).
 *
 *   fp launch misc page settings|timeline|permission|empty [denied 1] [repeat N] [orient left|right]
 *
 * `repeat N` (timeline) repeats the library N times in memory with fresh ids and dates spread
 * back in time; nothing touches the real library. A tapped photo opens in the real detail page.
 */
@Composable
fun LabMisc(env: LabEnv) {
    val context = LocalContext.current
    fun say(text: String) {
        Log.i("FpLab", text)
        Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
    }
    when (env.args["page"] ?: "settings") {
        "timeline" -> {
            val repeat = env.args["repeat"]?.toIntOrNull()?.coerceIn(1, 60) ?: 1
            val photos = remember(env.photos, repeat) { repeated(env.photos, repeat) }
            var opened by remember { mutableStateOf<Photo?>(null) }
            remember(photos) { Log.i("FpLab", "timeline photos=${photos.size}"); 0 }
            LaunchedEffect(Unit) {
                while (true) {
                    delay(1000)
                    Log.i(
                        "FpLab",
                        "timeline composes screen=${TimelineDebug.screenComposes} " +
                            "scroller=${TimelineDebug.scrollerComposes} cells=${TimelineDebug.cellComposes}",
                    )
                }
            }
            TimelineScreen(
                photos = photos,
                onBack = { say("返回") },
                onOpenPhoto = { opened = it },
            )
            opened?.let { p ->
                PhotoDetailScreen(
                    photo = p, store = env.store, haptics = env.haptics, isMarkedForDelete = false,
                    onDismiss = { opened = null }, onKeep = { opened = null }, onDelete = { say("标记删除（测试页不执行）") },
                )
            }
        }
        "permission" -> PermissionScreen(onRequest = { say("允许访问相册") }, deniedOnce = env.args["denied"] == "1")
        "empty" -> EmptyLibraryScreen()
        else -> {
            val videos = env.photos.count { it.isVideo }
            SettingsScreen(
                store = env.store,
                libraryCount = (env.photos.size - videos) to videos,
                photos = env.photos,
                onBack = { say("返回") },
                onOpenStickerLab = { say("贴纸工坊") },
                onOpenYearbook = { say("年度影集") },
                onManageCustomBooks = {},
            )
        }
    }
}

/** The library [n] times; copy r gets ids offset by r * 1e9 and dates pushed back r * 5 months. */
private fun repeated(photos: List<Photo>, n: Int): List<Photo> {
    if (n <= 1) return photos
    val month = 30L * 24 * 3600 * 1000
    return (0 until n).flatMap { r ->
        photos.map { it.copy(id = it.id + r * 1_000_000_000L, dateMillis = it.dateMillis - r * 5 * month) }
    }.sortedByDescending { it.dateMillis }
}
