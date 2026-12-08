package app.fliphoto.wheel

import android.util.Log

/**
 * Debug counters proving the wheel does not recompose while it turns. Off by default; the lab
 * switches it on. When on, every time the wheel comes to rest it logs (tag `WheelTrace`) how
 * many frames were drawn and how many compositions happened since the last rest.
 */
object WheelTrace {
    @JvmField var enabled: Boolean = false

    @JvmField var frames: Int = 0
    /** Compositions of the whole [OrbitalWheel] (should stay 0 while it turns). */
    @JvmField var outer: Int = 0
    /** Compositions of the slot window (once per window move). */
    @JvmField var wheel: Int = 0
    @JvmField var slots: Int = 0
    /** Runs of a slot's selection scope (entering slots plus two per detent). */
    @JvmField var selection: Int = 0
    /** Free counter for the caller's own item / label content. */
    @JvmField var content: Int = 0
    @JvmField var detents: Int = 0

    /** Lab-only render switches for A/B timing (e.g. "noblur", "nograin", "nodrift"). */
    @JvmField var off: Set<String> = emptySet()

    fun report(where: String, index: Int) {
        if (!enabled) return
        Log.i(
            "WheelTrace",
            "rest $where index=$index frames=$frames detents=$detents wheelCompositions=$outer " +
                "windowCompositions=$wheel slotCompositions=$slots selectionScopes=$selection contentCompositions=$content",
        )
        frames = 0; outer = 0; wheel = 0; slots = 0; selection = 0; content = 0; detents = 0
    }
}
