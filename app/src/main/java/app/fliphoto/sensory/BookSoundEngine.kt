package app.fliphoto.sensory

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.SystemClock
import app.fliphoto.R
import kotlin.random.Random

/**
 * The book's sounds, played with low latency through a [SoundPool].
 *
 * A page turn is two sounds so the landing can sit exactly on the frame the page lands:
 * [playPageLift] when the page leaves the stack and [playPageLand] when it comes down. Each has
 * three takes that alternate, with a little pitch and level variation, so repeated turns do not
 * sound stamped.
 *
 * The page and cover sounds are real recordings from Kenney's "RPG Audio" pack (Creative Commons
 * Zero, https://kenney.nl/assets/rpg-audio), cut into lift / land parts by
 * `scripts/dev/make_real_sfx.py`. The bin whoosh is synthesised by `scripts/dev/synth_sfx.py`.
 * Everything follows the media volume.
 */
class BookSoundEngine(context: Context) {

    var enabled: Boolean = true

    private val loaded = HashSet<Int>()
    private val pool: SoundPool = SoundPool.Builder()
        .setMaxStreams(6)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        .build()

    private val lifts: IntArray
    private val lands: IntArray
    private val bookOpenId: Int
    private val bookCloseId: Int
    private val trashWhooshId: Int
    private var lastLift = -1
    private var lastLand = -1
    private var lastLandAt = 0L

    init {
        pool.setOnLoadCompleteListener { _, sampleId, status ->
            if (status == 0) synchronized(loaded) { loaded += sampleId }
        }
        val app = context.applicationContext
        lifts = intArrayOf(
            pool.load(app, R.raw.sfx_page_lift_1, 1),
            pool.load(app, R.raw.sfx_page_lift_2, 1),
            pool.load(app, R.raw.sfx_page_lift_3, 1),
        )
        lands = intArrayOf(
            pool.load(app, R.raw.sfx_page_land_1, 1),
            pool.load(app, R.raw.sfx_page_land_2, 1),
            pool.load(app, R.raw.sfx_page_land_3, 1),
        )
        bookOpenId = pool.load(app, R.raw.sfx_book_open, 1)
        bookCloseId = pool.load(app, R.raw.sfx_book_close, 1)
        trashWhooshId = pool.load(app, R.raw.sfx_trash_whoosh, 1)
    }

    /**
     * A page leaves the stack. Call when the turn is committed (finger released toward the other
     * side, tap, or programmatic turn), not while the page is merely held.
     *
     * @param durationMs how long the page will be in the air; the swish is stretched to fit.
     * @param gain 0..1. Pass less for the pages of a riffle after the first (about 0.55).
     */
    fun playPageLift(durationMs: Int = 300, gain: Float = 1f) {
        // A quick flick gets the short brisk take; otherwise the takes alternate.
        lastLift = if (durationMs < BriskBelowMs) 0 else nextTake(lifts.size, lastLift)
        // Recordings only stretch a little before they stop sounding like paper; a take that is
        // shorter than the flight simply ends early, as a real page goes quiet before it lands.
        val fit = LiftTakeMs[lastLift].toFloat() / durationMs.coerceIn(140, 700)
        val rate = (fit * jitter(0.04f)).coerceIn(0.86f, 1.22f)
        play(lifts[lastLift], 0.9f * gain.coerceIn(0f, 1f) * jitter(0.08f), rate)
    }

    /**
     * A page lands. Call on the frame the page comes to rest on the other side.
     *
     * @param strength 0..1 from the landing speed: a page let down gently is quieter and duller
     *   than one that was flicked.
     */
    fun playPageLand(strength: Float = 0.7f) {
        val s = strength.coerceIn(0f, 1f)
        // Take 0 is the full slap, takes 1 and 2 are soft settles. A gentle landing never slaps;
        // in a riffle (landings in quick succession) the takes alternate so it does not stutter.
        val now = SystemClock.uptimeMillis()
        val riffle = now - lastLandAt < 160L
        lastLandAt = now
        lastLand = when {
            s < 0.4f -> if (lastLand == 1) 2 else 1
            riffle -> (lastLand + 1).mod(lands.size)
            else -> 0
        }
        val rate = (0.95f + 0.1f * s) * jitter(0.04f)
        play(lands[lastLand], (0.42f + 0.5f * s) * jitter(0.08f), rate)
    }

    /** Hardcover opening. */
    fun playBookOpen() = play(bookOpenId, 1f, jitter(0.03f))

    /** Hardcover closing. The thud is [BookCloseLeadMs] into the sample: call that much early. */
    fun playBookClose() = play(bookCloseId, 1f, jitter(0.03f))

    /** A photo leaving for the bin. */
    fun playTrashWhoosh() = play(trashWhooshId, 0.8f, jitter(0.06f))

    private fun nextTake(count: Int, last: Int): Int {
        var i = Random.nextInt(count)
        if (i == last) i = (i + 1) % count
        return i
    }

    private fun jitter(amount: Float): Float = 1f + (Random.nextFloat() * 2f - 1f) * amount

    private fun play(sampleId: Int, volume: Float, rate: Float) {
        if (!enabled) return
        val ready = synchronized(loaded) { sampleId in loaded }
        if (!ready) return
        val v = volume.coerceIn(0f, 1f)
        runCatching { pool.play(sampleId, v, v, 1, 0, rate.coerceIn(0.5f, 2f)) }
    }

    fun release() {
        runCatching { pool.release() }
    }

    companion object {
        /** How far into the close sample the thud is; call [playBookClose] this long before the cover meets the block. */
        const val BookCloseLeadMs = 35

        /** Lengths of the three lift takes at rate 1. */
        private val LiftTakeMs = intArrayOf(150, 308, 295)

        /** Flights shorter than this get the brisk take. */
        private const val BriskBelowMs = 230
    }
}
