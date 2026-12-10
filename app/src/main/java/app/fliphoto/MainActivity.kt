package app.fliphoto

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.app.FliPhotoApp
import app.fliphoto.app.PerfTrace
import app.fliphoto.app.preferHighRefreshRate
import app.fliphoto.burst.BurstTuning
import app.fliphoto.data.FastImageLoader
import app.fliphoto.timeline.GridKeys
import app.fliphoto.widget.MemoryLaunch

/**
 * The only activity. Locked to portrait in the manifest: screens that work in landscape turn their
 * own content (see `stage/StageOrientation.kt`), so nothing is torn down when the phone turns.
 */
class MainActivity : ComponentActivity() {
    private var memoryLaunch by mutableStateOf<MemoryLaunch?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FastImageLoader.ensureInstalled(this)
        // Drawn behind both bars; the icons follow the stage (dark on paper, light on night).
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
        )
        preferHighRefreshRate(this)
        if (savedInstanceState == null) memoryLaunch = MemoryLaunch.from(intent)
        readDebugExtras(intent)
        setContent { FliPhotoApp(memoryLaunch = memoryLaunch) }
    }

    /** Zoom keys (and Ctrl + = / −) go to the month grid on top before anything else. */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (GridKeys.handler?.invoke(event) == true) return true
        return super.dispatchKeyEvent(event)
    }

    /** Perf builds only: `--ef burst_slow 4` plays the burst four times slower (for recordings). */
    private fun readDebugExtras(intent: Intent?) {
        if (!PerfTrace.ENABLED || intent == null || !intent.hasExtra("burst_slow")) return
        BurstTuning.slowdown = intent.getFloatExtra("burst_slow", 1f).coerceIn(0.25f, 10f)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readDebugExtras(intent)
        memoryLaunch = MemoryLaunch.from(intent)
    }
}
