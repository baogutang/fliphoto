package app.fliphoto.lab

import android.util.Log
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.data.Photo
import app.fliphoto.data.PhotoRepository
import app.fliphoto.detail.DetailDebug
import app.fliphoto.detail.PhotoDetailScreen
import app.fliphoto.media.DeleteQueue
import app.fliphoto.media.DeleteResult
import app.fliphoto.media.MediaLibrary
import app.fliphoto.media.rememberSimilarIndex
import app.fliphoto.media.rememberDeleteCommitter
import app.fliphoto.media.settleConfirmed
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import kotlinx.coroutines.DisposableHandle
import kotlinx.coroutines.launch

/**
 * Lab entry for task C: photo detail plus data-layer checks.
 *
 * Args: `video 1` newest video, `id <photoId>` a specific item, `panel 1` open the debug panel,
 * `info 1` n/a, `autotest 1` run the queue / settle / similar checks on start and log them (tag FPLab).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LabDetail(env: LabEnv) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val library = remember { MediaLibrary(context, scope) }
    val queue = remember { DeleteQueue() }
    val similar = rememberSimilarIndex(context)
    val log = remember { mutableStateListOf<String>() }
    var panelOpen by remember { mutableStateOf(env.args["panel"] == "1") }
    var closed by remember { mutableStateOf(false) }
    var currentId by remember { mutableStateOf(env.args["id"]?.toLongOrNull()) }
    var lastResult by remember { mutableStateOf<DeleteResult?>(null) }

    fun say(s: String) {
        log += s
        Log.i("FPLab", s)
    }

    val committer = rememberDeleteCommitter(queue, library, env.store) { r ->
        lastResult = r
        say("系统确认：移走 ${r.count} 项，${app.fliphoto.stage.LocalizedFormats(context).size(r.bytes)}")
    }

    LaunchedEffect(Unit) { library.reload() }
    DisposableEffectClose(library)

    val items = library.items
    val composes by androidx.compose.runtime.produceState(0 to 0) {
        while (true) {
            value = DetailDebug.zoomableComposes to DetailDebug.screenComposes
            kotlinx.coroutines.delay(300)
        }
    }
    val photo: Photo? = remember(items, currentId, env.args) {
        when {
            currentId != null -> items.firstOrNull { it.id == currentId }
            env.args["video"] == "1" -> items.firstOrNull { it.isVideo }
            else -> items.firstOrNull { !it.isVideo }
        } ?: items.firstOrNull()
    }

    fun runQueueChecks() {
        val q = DeleteQueue()
        val sample = items.take(4)
        if (sample.size < 3) { say("队列自检：照片不足"); return }
        q.mark(sample[0]); q.mark(sample[1]); q.mark(sample[2]); q.mark(sample[1])
        val a = q.pending.map { it.id } == sample.take(3).map { it.id } && q.pendingIds.size == 3 &&
            q.pendingBytes == sample.take(3).sumOf { it.sizeBytes }
        val undone = q.undoLast()?.id == sample[2].id && q.pending.size == 2
        q.unmark(sample[0].id)
        val b = q.pending.map { it.id } == listOf(sample[1].id)
        q.clear()
        val c = q.pending.isEmpty() && q.pendingBytes == 0L && q.undoLast() == null
        say("队列自检：标记/去重 $a 撤销 $undone 取消标记 $b 清空 $c")

        // Settle with fake callbacks: nothing touches the real library.
        val fq = DeleteQueue()
        fq.mark(sample[0]); fq.mark(sample[1])
        val submitted = fq.pending
        fq.mark(sample[2]) // marked while the dialog was open
        var removed: Set<Long> = emptySet()
        var bytes = 0L
        val r = fq.settleConfirmed(submitted, { removed = it }, { bytes = it })
        val expectBytes = sample[0].sizeBytes + sample[1].sizeBytes
        val ok = r.count == 2 && r.bytes == expectBytes && removed == setOf(sample[0].id, sample[1].id) &&
            bytes == expectBytes && fq.pending.map { it.id } == listOf(sample[2].id)
        say("确认后处理自检（假数据）：$ok  移走 ${r.count} 项 ${app.fliphoto.stage.LocalizedFormats(context).size(r.bytes)}，队列剩 ${fq.pending.size}")
    }

    suspend fun runSimilar(clear: Boolean, all: Boolean = false) {
        run {
            val stills = items.filter { !it.isVideo }
            val latest = stills.firstOrNull()
            if (latest == null) { say("相似：没有照片"); return }
            val y = PhotoRepository.yearOf(latest.dateMillis)
            val m = PhotoRepository.monthOf(latest.dateMillis)
            val month = if (all) stills else stills.filter { PhotoRepository.yearOf(it.dateMillis) == y && PhotoRepository.monthOf(it.dateMillis) == m }
            if (clear) similar.clearCache()
            val groups = similar.groupsFor(month)
            val st = similar.lastStats
            say("相似 ${if (all) "全部" else "${y}年${m}月"}：${st.photos} 张 → ${groups.size} 组；新算 ${st.computed}，缓存 ${st.fromCache}；${st.millis} ms")
            groups.take(3).forEach { g -> say("  组 ${g.ids.size} 张，最佳 ${g.bestId}，ids=${g.ids.take(6)}") }
        }
    }

    LaunchedEffect(library.isLoading) {
        if (!library.isLoading && env.args["autotest"] == "1") {
            val st = PhotoRepository.lastLoadStats
            say("读取：图片 ${st.images} 视频 ${st.videos} 重复id ${st.duplicateIds}，items=${library.items.size}")
            val yearBooks = env.books.filter { it.year != null }
            say("年份书月数：" + yearBooks.joinToString { "${it.year}=${it.months.size}" } + "  全是12：" + yearBooks.all { it.months.size == 12 })
            runQueueChecks()
            runSimilar(clear = true)
            runSimilar(clear = false)
            if (env.args["all"] == "1") {
                runSimilar(clear = true, all = true)
                runSimilar(clear = false, all = true)
            }
        }
    }

    Box(Modifier.fillMaxSize().background(Stage.Night.bg)) {
        if (photo != null && !closed) {
            PhotoDetailScreen(
                photo = photo,
                store = env.store,
                haptics = env.haptics,
                isMarkedForDelete = photo.id in queue.pendingIds,
                onDismiss = { closed = true },
                onKeep = { say("留着 ${photo.id}") },
                onDelete = {
                    if (photo.id in queue.pendingIds) queue.unmark(photo.id) else queue.mark(photo)
                },
            )
        } else {
            Column(
                Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(if (photo == null) "没有照片" else "已关闭", style = Stage.body(15.sp, Stage.Night.inkSoft))
                if (photo != null) StagePill("重新打开", { closed = false }, atmosphere = Stage.Night)
            }
        }

        Box(Modifier.statusBarsPadding().padding(start = 8.dp, top = 4.dp)) {
            if (!panelOpen) {
                StagePill("调试", { panelOpen = true }, atmosphere = Stage.Night, height = 36.dp)
            } else {
                Column(
                    Modifier
                        .fillMaxWidth(0.96f)
                        .background(Color(0xF0101012))
                        .padding(10.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    val st = PhotoRepository.lastLoadStats
                    val yb = env.books.filter { it.year != null }
                    Text(
                        "年份书月数 " + yb.joinToString { "${it.year}=${it.months.size}" },
                        style = Stage.body(11.sp, Color.White),
                    )
                    Text(
                        "组合次数 zoomable=${composes.first} screen=${composes.second}",
                        style = Stage.body(11.sp, Color.White),
                    )
                    Text(
                        "图片 ${st.images} 视频 ${st.videos} 重复id ${st.duplicateIds} · items ${items.size} · 读取 ${library.reloadCount} 次 · 待删 ${queue.pending.size} (${app.fliphoto.stage.LocalizedFormats(context).size(queue.pendingBytes)})",
                        style = Stage.body(11.sp, Color.White),
                    )
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        StagePill("收起", { panelOpen = false }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("标记当前", { photo?.let { queue.mark(it) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("标记前3张", { items.take(3).forEach { queue.mark(it) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("撤销", { queue.undoLast() }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("清空", { queue.clear() }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("提交", { committer.commit() }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("本地移除当前", {
                            photo?.let {
                                val before = library.reloadCount
                                library.removeLocally(setOf(it.id))
                                say("本地移除 ${it.id}：items ${items.size}→${library.items.size}，读取次数 $before→${library.reloadCount}")
                            }
                        }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("重读", { scope.launch { library.reload() } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("相似(冷)", { scope.launch { runSimilar(true) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("相似(热)", { scope.launch { runSimilar(false) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("相似(全部冷)", { scope.launch { runSimilar(true, all = true) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("相似(全部热)", { scope.launch { runSimilar(false, all = true) } }, atmosphere = Stage.Night, height = 32.dp)
                        StagePill("自检", { runQueueChecks() }, atmosphere = Stage.Night, height = 32.dp)
                    }
                    val vids = items.filter { it.isVideo }.take(3)
                    if (vids.isNotEmpty()) {
                        Text("视频缩略图：上排系统缩略图，下排 Coil 视频帧解码", style = Stage.body(10.sp, Stage.Night.inkSoft))
                        androidx.compose.foundation.layout.Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            vids.forEach { v ->
                                coil.compose.AsyncImage(
                                    model = coil.request.ImageRequest.Builder(context).data(v.uri).size(300).build(),
                                    contentDescription = null,
                                    contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                    modifier = Modifier.size(width = 64.dp, height = 90.dp),
                                )
                            }
                        }
                        androidx.compose.foundation.layout.Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            vids.forEach { v ->
                                coil.compose.AsyncImage(
                                    model = coil.request.ImageRequest.Builder(context).data(v.uri).size(900).build(),
                                    contentDescription = null,
                                    contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                    modifier = Modifier.size(width = 64.dp, height = 90.dp),
                                )
                            }
                        }
                    }
                    log.takeLast(10).forEach { Text(it, style = Stage.body(10.sp, Stage.Night.inkSoft)) }
                }
            }
        }
    }
}

@Composable
private fun DisposableEffectClose(library: MediaLibrary) {
    androidx.compose.runtime.DisposableEffect(library) { onDispose { library.close() } }
}
