package app.fliphoto.sensory

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * Precision tactile feedback engine synced to book physics, wheel detents,
 * and card toss gestures using Android 11+ VibrationEffect.Composition primitives.
 */
class HapticEngine(context: Context) {

    private val vibrator: Vibrator? = run {
        val app = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (app.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            app.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private val hasLowTick: Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            vibrator?.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_LOW_TICK) == true

    private val hasTick: Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            vibrator?.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_TICK) == true

    private val hasClick: Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            vibrator?.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK) == true

    private val hasThud: Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            vibrator?.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_THUD) == true

    var enabled: Boolean = true

    /** Mechanical watch-crown detent as books or photo cards pass center. */
    fun wheelDetent(intensity: Float = 0.45f) {
        if (!enabled) return
        val v = vibrator ?: return
        runCatching {
            when {
                hasLowTick && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
                    v.vibrate(
                        VibrationEffect.startComposition()
                            .addPrimitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, intensity.coerceIn(0.2f, 1f))
                            .compose(),
                    )
                }
                hasTick && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> {
                    v.vibrate(
                        VibrationEffect.startComposition()
                            .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, intensity.coerceIn(0.2f, 0.8f))
                            .compose(),
                    )
                }
                else -> v.vibrate(VibrationEffect.createOneShot(8L, 70))
            }
        }
    }

    /**
     * A page landing: one soft tick on the frame the page comes to rest, together with
     * [BookSoundEngine.playPageLand]. [strength] 0..1 from the landing speed.
     */
    fun pageLand(strength: Float = 0.7f) {
        if (!enabled) return
        val v = vibrator ?: return
        val s = strength.coerceIn(0f, 1f)
        runCatching {
            when {
                hasTick && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> v.vibrate(
                    VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.3f + 0.45f * s)
                        .compose(),
                )
                else -> v.vibrate(VibrationEffect.createOneShot(10L, (60 + 70 * s).toInt()))
            }
        }
    }

    /** Warm hardcover thud when opening/closing a book or tossing a photo. */
    fun bookThud(heavy: Boolean = false) {
        if (!enabled) return
        val v = vibrator ?: return
        runCatching {
            if (hasThud && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                v.vibrate(
                    VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_THUD, if (heavy) 0.88f else 0.62f)
                        .compose(),
                )
            } else if (hasClick && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                v.vibrate(
                    VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.75f)
                        .compose(),
                )
            } else {
                v.vibrate(VibrationEffect.createOneShot(22L, 160))
            }
        }
    }

    /** Light crisp click for floating glass buttons & toggles. */
    fun tapClick() {
        if (!enabled) return
        val v = vibrator ?: return
        runCatching {
            if (hasClick && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                v.vibrate(
                    VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.55f)
                        .compose(),
                )
            } else {
                v.vibrate(VibrationEffect.createOneShot(10L, 90))
            }
        }
    }

    /** Double celebratory pulse on completion / sticker creation. */
    fun celebrate() {
        if (!enabled) return
        val v = vibrator ?: return
        runCatching {
            if (hasClick && hasThud && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                v.vibrate(
                    VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.6f)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_THUD, 0.85f, 70)
                        .compose(),
                )
            } else {
                v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 14, 65, 22), intArrayOf(0, 120, 0, 200), -1))
            }
        }
    }
}
