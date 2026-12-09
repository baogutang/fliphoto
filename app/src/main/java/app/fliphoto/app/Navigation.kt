package app.fliphoto.app

import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fliphoto.cleanup.CleanupCategory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * The screens of the app. No navigation library: a back stack of these, saved as strings.
 *
 *   首页 → 书 → 照片转盘（详情在转盘里）
 *   首页 → 时间轴（详情在时间轴里）
 *   首页 / 书 → 照片转盘（清理：全部、一本书或一个月）
 *   首页长按书 → 封面选择
 *   首页 → 设置 → 年度影集（先选书）
 */
sealed interface Route {
    /** Identity for composition keys and for saving the stack. */
    val key: String

    data object Home : Route {
        override val key: String get() = "home"
    }

    data class Book(val bookId: String, val initialPage: Int = 0) : Route {
        override val key: String get() = if (initialPage > 0) "book|$bookId|$initialPage" else "book|$bookId"
    }

    data class Wheel(val scope: WheelScope) : Route {
        override val key: String get() = "wheel|${scope.encode()}"
    }

    data object Timeline : Route {
        override val key: String get() = "timeline"
    }

    data object Settings : Route {
        override val key: String get() = "settings"
    }

    data object Cleanup : Route {
        override val key: String get() = "cleanup"
    }

    data object CleanupRecord : Route {
        override val key: String get() = "cleanupRecord"
    }

    data object TrashInfo : Route {
        override val key: String get() = "trashInfo"
    }

    data class Picker(val bookId: String) : Route {
        override val key: String get() = "picker|$bookId"
    }

    data object YearbookChoose : Route {
        override val key: String get() = "yearbookChoose"
    }

    data class Yearbook(val bookId: String) : Route {
        override val key: String get() = "yearbook|$bookId"
    }

    companion object {
        fun decode(key: String): Route? {
            val head = key.substringBefore('|')
            val rest = key.substringAfter('|', "")
            return when (head) {
                "home" -> Home
                "book" -> Book(rest.substringBefore('|'), rest.substringAfter('|', "").toIntOrNull() ?: 0)
                "wheel" -> WheelScope.decode(rest)?.let { Wheel(it) }
                "timeline" -> Timeline
                "settings" -> Settings
                "cleanup" -> Cleanup
                "cleanupRecord" -> CleanupRecord
                "trashInfo" -> TrashInfo
                "picker" -> Picker(rest)
                "yearbookChoose" -> YearbookChoose
                "yearbook" -> Yearbook(rest)
                else -> null
            }
        }
    }
}

/**
 * What the photo wheel shows. [bookId] null: the whole library. [month] null: the whole book.
 * [day] set: opened from that day of the calendar, starting on its first photo.
 */
data class WheelScope(
    val bookId: String?, val year: Int?, val month: Int?, val day: Int?, val category: CleanupCategory? = null,
) {
    fun encode(): String = listOf(bookId ?: "-", year ?: "-", month ?: "-", day ?: "-", category?.name ?: "-")
        .joinToString("~")

    companion object {
        fun decode(s: String): WheelScope? {
            val p = s.split('~')
            if (p.size !in 4..5) return null
            fun str(i: Int) = p.getOrNull(i)?.takeIf { it != "-" }
            return WheelScope(
                str(0), str(1)?.toIntOrNull(), str(2)?.toIntOrNull(), str(3)?.toIntOrNull(),
                CleanupCategory.entries.firstOrNull { it.name == str(4) },
            )
        }

        val All = WheelScope(null, null, null, null)
    }
}

/** How a screen comes in and goes out. */
enum class Motion {
    /** The home book flies to the middle and becomes the open cover. */
    Flight,

    /** A black curtain rises over the calendar, the wheel fades in on it. */
    Curtain,

    /** Pushed in from the right, pushed out to the right. */
    Push,
}

fun motionOf(route: Route): Motion = when (route) {
    is Route.Book -> Motion.Flight
    is Route.Wheel -> Motion.Curtain
    else -> Motion.Push
}

/**
 * One running transition between [under] (stays) and [over] (comes or goes). [opening] flips when a
 * back press turns an opening around.
 */
@Stable
class Transit(val under: Route, val over: Route, val motion: Motion, opening: Boolean) {
    var opening: Boolean by mutableStateOf(opening)

    /** Push progress: 0 = only [under], 1 = [over] in place. Read in draw / layout only. */
    val push = Animatable(if (opening) 0f else 1f)

    /** False while the screen below is fully covered and need not be drawn (e.g. the book closing). */
    var underShown: Boolean by mutableStateOf(true)

    /**
     * Whether [over] may compose yet. An opening flight holds it back for its first frames so the
     * flying book is already moving when the new screen's (heavy) first frame comes.
     */
    var overReady: Boolean by mutableStateOf(!opening || motion != Motion.Flight)

    internal var job: Job? = null
}

/**
 * Back stack plus the transition between its top two screens. Changes to the stack happen at once
 * (so the system back dispatcher always talks to the screen on top); the screen that leaves stays
 * composed as [Transit.over] until its exit has finished.
 */
@Stable
class Nav(initial: List<Route>, private val scope: CoroutineScope) {
    val stack = mutableStateListOf<Route>().apply { addAll(initial.ifEmpty { listOf(Route.Home) }) }

    var transit: Transit? by mutableStateOf(null)
        private set

    /** Set by the host: runs a transition to its end in the given direction. */
    var runner: suspend (Transit) -> Unit = {}

    val top: Route get() = stack.last()

    fun push(route: Route) {
        if (transit != null) return
        if (stack.last() == route) return
        val under = stack.last()
        stack.add(route)
        start(Transit(under, route, motionOf(route), opening = true))
    }

    /**
     * Back. During an opening it turns the opening around; during a closing it does nothing.
     * Returns false when there is nothing to go back to (the caller lets the system close the app).
     */
    fun pop(): Boolean {
        PerfTrace.back()
        val t = transit
        if (t != null) {
            if (t.opening && stack.lastOrNull() == t.over) {
                stack.removeAt(stack.lastIndex)
                t.job?.cancel()
                t.opening = false
                launch(t)
            }
            return true
        }
        if (stack.size <= 1) return false
        val over = stack.removeAt(stack.lastIndex)
        start(Transit(stack.last(), over, motionOf(over), opening = false))
        return true
    }

    /** Replaces the whole stack with [route] on top of home, without a transition (data went away). */
    fun resetTo(route: Route = Route.Home) {
        transit?.job?.cancel()
        transit = null
        stack.clear()
        stack.add(Route.Home)
        if (route != Route.Home) stack.add(route)
    }

    private fun start(t: Transit) {
        transit = t
        launch(t)
    }

    private fun launch(t: Transit) {
        t.job = scope.launch {
            runner(t)
            if (transit === t) transit = null
            if (PerfTrace.ENABLED) {
                PerfTrace.note("transit done ${t.motion} ${if (t.opening) "open" else "close"} top=${stack.lastOrNull()?.key}")
            }
        }
    }

    fun encode(): List<String> = stack.map { it.key }

    companion object {
        fun decode(keys: List<String>): List<Route> {
            val routes = keys.mapNotNull { Route.decode(it) }
            return if (routes.firstOrNull() == Route.Home) routes else listOf(Route.Home)
        }
    }
}
