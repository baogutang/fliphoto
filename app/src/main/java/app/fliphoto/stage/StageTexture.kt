package app.fliphoto.stage

import android.content.res.Resources
import androidx.annotation.DrawableRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageShader
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.imageResource
import app.fliphoto.R

/**
 * Tileable material textures. The bitmaps are neutral mid-grey, so they are laid over a
 * surface with [BlendMode.Overlay]: the surface keeps its colour and gains grain.
 *
 * The files in res/drawable-nodpi (tex_paper, tex_cloth) are placeholders until the final
 * art is dropped in under the same names.
 *
 * Use on static surfaces (a page, a cover board) that are drawn once into a layer.
 * Do not put this on something that redraws every frame.
 */
enum class StageTexture(@DrawableRes val resId: Int, val defaultAlpha: Float) {
    /** Fine paper fibre for calendar pages. */
    Paper(R.drawable.tex_paper, 0.35f),
    /** Book cloth weave for hard covers and spine boards. */
    Cloth(R.drawable.tex_cloth, 0.45f),
}

/**
 * Process-wide cache of the decoded textures. Pages, covers and wheel items are composed and
 * disposed all the time; a plain `ImageBitmap.imageResource` decodes the 512 px PNG again in
 * every fresh composition, which costs several ms on the UI thread each time.
 */
object StageTextures {
    private val cache = HashMap<StageTexture, ImageBitmap>()

    /** Main thread only. */
    fun get(resources: Resources, texture: StageTexture): ImageBitmap =
        cache.getOrPut(texture) { ImageBitmap.imageResource(resources, texture.resId) }
}

@Composable
fun rememberStageTexture(texture: StageTexture): ImageBitmap {
    val resources = LocalContext.current.resources
    return remember(texture) { StageTextures.get(resources, texture) }
}

/** Draws [image] tiled over the content. Size the tile with a parent scale if it reads too coarse. */
fun Modifier.stageTexture(
    image: ImageBitmap,
    alpha: Float,
    blendMode: BlendMode = BlendMode.Overlay,
): Modifier = drawWithCache {
    val brush = ShaderBrush(ImageShader(image, TileMode.Repeated, TileMode.Repeated))
    onDrawWithContent {
        drawContent()
        drawRect(brush = brush, alpha = alpha, blendMode = blendMode)
    }
}

@Composable
fun Modifier.paperGrain(alpha: Float = StageTexture.Paper.defaultAlpha): Modifier =
    stageTexture(rememberStageTexture(StageTexture.Paper), alpha)

@Composable
fun Modifier.clothGrain(alpha: Float = StageTexture.Cloth.defaultAlpha): Modifier =
    stageTexture(rememberStageTexture(StageTexture.Cloth), alpha)
