package app.fliphoto.widget

import kotlin.random.Random

internal fun chooseMemoryIndex(
    size: Int,
    day: Long,
    widgetId: Int,
    lastIndex: Int,
    sameDay: Boolean,
    advance: Boolean,
): Int {
    if (size <= 0) return -1
    if (lastIndex in 0 until size && sameDay) return if (advance) (lastIndex + 1) % size else lastIndex
    val pick = Random(day * 31L + widgetId).nextInt(size)
    return if (pick == lastIndex) (pick + 1) % size else pick
}
