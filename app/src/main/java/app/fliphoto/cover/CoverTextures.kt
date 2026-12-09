package app.fliphoto.cover

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.ImageBitmap
import app.fliphoto.stage.StageTexture
import app.fliphoto.stage.rememberStageTexture

/** Material texture for covers. The decoded bitmap is shared process-wide by the stage. */
@Composable
internal fun cachedTexture(texture: StageTexture): ImageBitmap = rememberStageTexture(texture)
