package app.fliphoto

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import app.fliphoto.app.FliPhotoApp
import app.fliphoto.app.preferHighRefreshRate
import app.fliphoto.data.FastImageLoader

/**
 * The only activity. Locked to portrait in the manifest: screens that work in landscape turn their
 * own content (see `stage/StageOrientation.kt`), so nothing is torn down when the phone turns.
 */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FastImageLoader.ensureInstalled(this)
        // Drawn behind both bars; the icons follow the stage (dark on paper, light on night).
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT),
        )
        preferHighRefreshRate(this)
        setContent { FliPhotoApp() }
    }
}
