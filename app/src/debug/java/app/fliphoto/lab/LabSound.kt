package app.fliphoto.lab

import android.util.Log
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fliphoto.sensory.BookSoundEngine
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StagePill
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Sound audition: every sound the book makes, as the app plays it (with the landing haptic).
 * `-e auto 1` plays the whole set once after launch and logs each step under the tag FpSound.
 */
@Composable
fun LabSound(env: LabEnv) {
    val scope = rememberCoroutineScope()
    val sounds = env.sounds
    val haptics = env.haptics

    suspend fun turn(flightMs: Int, strength: Float, gain: Float = 1f) {
        sounds.playPageLift(flightMs, gain)
        delay(flightMs.toLong())
        sounds.playPageLand(strength)
        haptics.pageLand(strength)
    }

    fun riffle(scope: CoroutineScope, pages: Int) {
        repeat(pages) { i ->
            scope.launch {
                delay(i * 85L)
                turn(flightMs = 250, strength = 0.75f, gain = if (i == 0) 1f else 0.55f)
            }
        }
    }

    suspend fun closeBook() {
        sounds.playPageLift(300)
        delay((300 - BookSoundEngine.BookCloseLeadMs).toLong())
        sounds.playBookClose()
        delay(BookSoundEngine.BookCloseLeadMs.toLong())
        haptics.bookThud(heavy = false)
    }

    if (env.args["auto"] == "1") {
        LaunchedEffect(Unit) {
            delay(1200) // samples load asynchronously
            Log.i("FpSound", "turn flick"); turn(270, 0.9f); delay(900)
            Log.i("FpSound", "turn tap"); turn(320, 0.6f); delay(900)
            Log.i("FpSound", "turn gentle"); turn(380, 0.25f); delay(900)
            Log.i("FpSound", "riffle"); riffle(this, 4); delay(1300)
            Log.i("FpSound", "open"); sounds.playBookOpen(); delay(360); sounds.playPageLand(0.6f); delay(900)
            Log.i("FpSound", "close"); closeBook(); delay(900)
            Log.i("FpSound", "trash"); sounds.playTrashWhoosh(); delay(600)
            Log.i("FpSound", "done")
        }
    }

    Column(
        Modifier.fillMaxSize().background(Stage.Paper.bg),
        verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("声音试听（跟随媒体音量）", style = Stage.body(14.sp, Stage.Paper.inkSoft))
        StagePill(text = "翻一页 · 甩动", onClick = { scope.launch { turn(270, 0.9f) } })
        StagePill(text = "翻一页 · 点击", onClick = { scope.launch { turn(320, 0.6f) } })
        StagePill(text = "翻一页 · 轻放", onClick = { scope.launch { turn(380, 0.25f) } })
        StagePill(text = "连翻四页", onClick = { riffle(scope, 4) })
        StagePill(text = "只听起页", onClick = { sounds.playPageLift(300) })
        StagePill(text = "只听落页", onClick = { sounds.playPageLand(0.8f); haptics.pageLand(0.8f) })
        StagePill(text = "开书", onClick = { scope.launch { sounds.playBookOpen(); delay(360); sounds.playPageLand(0.6f) } })
        StagePill(text = "合书", onClick = { scope.launch { closeBook() } })
        StagePill(text = "删除", onClick = { sounds.playTrashWhoosh() })
    }
}
