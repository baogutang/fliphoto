package app.fliphoto.wheel

import android.os.Build
import androidx.compose.animation.rememberSplineBasedDecay
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReusableContent
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key as composeKey
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.CompositingStrategy as LayerCompositing
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.PointerInputModifierNode
import androidx.compose.ui.unit.IntSize
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.RenderEffect
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChangeIgnoreConsumed
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.offset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.LocalDensity
import app.fliphoto.stage.LocalStageOrientation
import app.fliphoto.stage.Stage
import app.fliphoto.stage.StageOrientation
import app.fliphoto.stage.animateStageRotation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sign

/**
 * The big two-ring wheel: items on a large arc whose centre is off the left edge, labels on a
 * second arc, a fixed ▶ pointer at the focus. Shared by the home book wheel and the photo wheel.
 *
 * Feel: a vertical drag moves the wheel 1:1 under the finger; release continues with the
 * finger's velocity and lands exactly on an item; touching a moving wheel stops it on the
 * spot and the drag picks up from there; past either end it resists and springs back.
 *
 * Performance: the position is read in one place, the wheel's own draw, which sets each slot's
 * layer transform directly; while it turns nothing re-lays out and nothing recomposes except
 * one item entering at each whole position, one label at each k + 0.75 and the two slots whose
 * `isSelected` flips at each k + 0.5 (never two of these in one frame). About
 * [WheelGeometry.composeRadius] items (one more label) are composed each side. Each item and
 * label is drawn once into its own offscreen layer and then only re-composited.
 *
 * Slots are recycled: the item leaving one end of the window hands its nodes to the one
 * entering at the other. The caller's content state is not carried over: content is keyed by
 * [key], so `remember` inside it starts fresh for a new item. A slot follows its key, not its
 * index: when the list is edited under the wheel (a delete moves the rest up one), every item
 * still in the window keeps its slot and its rendered layer, and only the item entering the
 * window is drawn anew.
 *
 * Gestures: the wheel claims a pointer only after it moves past touch slop **vertically**, so
 * horizontal gestures on item content (e.g. swipe a card away) stay with the item. Taps on a
 * non-focused item or label turn to it; a tap on the focused item calls [onSelectedTap];
 * a long press on it calls [onSelectedLongPress]. A touch that stops a moving wheel is never a tap.
 *
 * @param itemBox size of the box each item is laid out in (fractions of the wheel width). The
 *   caller may pass a different box for landscape.
 * @param itemBleed room (fraction of W) around the item box that item content may draw into
 *   (shadows, glows). With [cacheLayers] anything beyond it is clipped.
 * @param cacheLayers render every item and label once into an offscreen layer (at its focused
 *   scale, so it stays sharp) and only re-composite it while the wheel turns. Content that
 *   changes (an image arriving, a swipe) re-renders just its own layer. Keep this on.
 * @param orientation landscape turns every item and label by its content rotation (animated)
 *   so they read upright; the wheel still scrolls along the long edge.
 * @param key stable key for item [index]; content state (remember, effects) belongs to the key.
 * @param onDetent called once each time [WheelState.nearestIndex] changes (not per frame).
 * @param label content of label [index]; centred on the label ring.
 * @param item content of item [index]; laid out exactly in [itemBox], centred on the item ring.
 */
@Composable
fun OrbitalWheel(
    state: WheelState,
    modifier: Modifier = Modifier,
    geometry: WheelGeometry = WheelGeometry(),
    atmosphere: Stage.Atmosphere = Stage.Paper,
    itemBox: WheelItemBox = WheelItemBox(0.41f, 0.50f),
    itemBleed: Float = 0.07f,
    orientation: StageOrientation = LocalStageOrientation.current,
    showPointer: Boolean = true,
    cacheLayers: Boolean = true,
    contentCount: Int? = null,
    key: (index: Int) -> Any = { it },
    onDetent: (index: Int) -> Unit = {},
    onSelectedTap: (index: Int) -> Unit = {},
    onSelectedLongPress: ((index: Int) -> Unit)? = null,
    label: @Composable (index: Int, isSelected: Boolean) -> Unit,
    item: @Composable (index: Int, isSelected: Boolean) -> Unit,
) {
    if (WheelTrace.enabled) SideEffect { WheelTrace.outer++ }
    val scope = rememberCoroutineScope()
    val decay = rememberSplineBasedDecay<Float>()
    val rotation = animateStageRotation(orientation)
    SideEffect {
        state.geometry = geometry
        state.decay = decay
        state.extraRotation = { rotation.value }
    }

    val currentOnDetent by rememberUpdatedState(onDetent)
    val currentOnTap by rememberUpdatedState(onSelectedTap)
    val currentOnLongPress by rememberUpdatedState(onSelectedLongPress)

    LaunchedEffect(state) {
        snapshotFlow { state.nearestIndex }.drop(1).collect {
            if (WheelTrace.enabled) WheelTrace.detents++
            currentOnDetent(it)
        }
    }
    if (WheelTrace.enabled) {
        LaunchedEffect(state) {
            snapshotFlow { state.isMoving }.collectLatest { moving ->
                if (moving) {
                    while (true) withFrameNanos { WheelTrace.frames++ }
                } else {
                    WheelTrace.report("wheel", state.nearestIndex)
                }
            }
        }
    }

    // Layers are rasterised at the focused size and scaled down away from the focus.
    val itemRenderScale = geometry.focusedItemScale.coerceAtLeast(1f)
    val labelRenderScale = geometry.focusedLabelScale.coerceAtLeast(1f)
    val density = LocalDensity.current
    // Written by the measure pass below before the slots are measured.
    val bleedPx = remember { IntArray(1) }
    val itemInset = remember { { bleedPx[0] } }
    val labelInsetPx = with(density) { LabelPadding.roundToPx() }
    val labelInset = remember(labelInsetPx) { { labelInsetPx } }
    val poser = remember(state, geometry, itemRenderScale, labelRenderScale) {
        SlotPoser(state, geometry, itemRenderScale, labelRenderScale)
    }
    val pointerInk = atmosphere.ink.copy(alpha = if (atmosphere.isDark) 1f else 0.82f)

    Layout(
        modifier = modifier
            .onPlaced { state.coordinates = it }
            // Own layer: the per-frame re-draw below re-records only this node's list.
            .graphicsLayer()
            .drawBehind {
                // The one place that reads the position every frame: it poses every slot's
                // layer directly (no per-slot observation, no re-layout, no recomposition).
                poser.apply(state.position, rotation.value)
                if (!showPointer) return@drawBehind
                val cx = geometry.pointerX * size.width
                val cy = geometry.centerY * size.height
                val pw = size.width * 0.028f
                val ph = size.width * 0.032f
                val path = Path().apply {
                    moveTo(cx - pw / 2f, cy - ph / 2f)
                    lineTo(cx + pw / 2f, cy)
                    lineTo(cx - pw / 2f, cy + ph / 2f)
                    close()
                }
                drawPath(path, pointerInk)
            }
            .pointerInput(state) {
                detectWheelGestures(
                    state = state,
                    scope = scope,
                    longPressEnabled = { it == state.nearestIndex && currentOnLongPress != null },
                    onLongPress = { currentOnLongPress?.invoke(it) },
                    onTap = { index ->
                        if (index == state.nearestIndex) {
                            currentOnTap(index)
                        } else {
                            scope.launch { state.animateToIndex(index) }
                        }
                    },
                )
            },
        content = {
            val radius = geometry.composeRadius
            // Items: [a − r, a + r + 1] around a = floor(position), moving at whole positions.
            SlotRing(state, isLabel = false, back = radius, ahead = radius + 1, key, itemRenderScale, itemInset, cacheLayers, contentCount, item)
            // Labels sit closer together and fade out further away: one more each side, and a
            // quarter step out of phase so they never enter in the same frame as an item.
            SlotRing(state, isLabel = true, back = radius + 1, ahead = radius + 1, key, labelRenderScale, labelInset, cacheLayers, contentCount, label)
        },
    ) { measurables, constraints ->
        if (WheelTrace.enabled) android.os.Trace.beginSection("wheel:measure")
        val w = constraints.maxWidth
        val h = constraints.maxHeight
        val wf = w.toFloat()
        val hf = h.toFloat()
        val boxW = (itemBox.width * wf).roundToInt()
        val boxH = (itemBox.height * wf).roundToInt()
        state.viewportWidth = wf
        state.viewportHeight = hf
        state.itemBoxPx = Size(boxW.toFloat(), boxH.toFloat())

        val bleed = (itemBleed * wf).roundToInt()
        if (bleed != bleedPx[0]) bleedPx[0] = bleed
        val itemConstraints = Constraints.fixed(
            ((boxW + 2 * bleed) * itemRenderScale).roundToInt(),
            ((boxH + 2 * bleed) * itemRenderScale).roundToInt(),
        )
        val labelConstraints = Constraints(maxWidth = (wf * 0.62f).roundToInt(), maxHeight = (wf * 0.6f).roundToInt())
        val ids = arrayOfNulls<SlotInfo>(measurables.size)
        val placeables = measurables.mapIndexed { k, m ->
            val id = m.layoutId as SlotInfo
            ids[k] = id
            m.measure(if (id.isLabel) labelConstraints else itemConstraints)
        }
        val itemFocusX = geometry.itemFocusX * wf
        val labelFocusX = geometry.labelFocusX * wf
        val focusY = geometry.centerY * hf
        val blurAllowed = geometry.farLabelBlur > 0f && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && "noblur" !in WheelTrace.off
        if (WheelTrace.enabled) android.os.Trace.endSection()

        layout(w, h) {
            // Read while placing (not measuring): the z order is re-placed once per detent, and
            // slots are re-placed when a window moves (a recycled slot now shows another index).
            val nearest = state.nearestIndex
            state.windowAnchor
            state.labelWindowAnchor
            state.slotEpoch
            poser.begin(wf, hf, blurAllowed)
            for (k in placeables.indices) {
                val p = placeables[k]
                val id = ids[k]!!
                val z = -abs(id.index - nearest).toFloat()
                val focusX = if (id.isLabel) labelFocusX else itemFocusX
                val x = (focusX - p.width / 2f).roundToInt()
                val y = (focusY - p.height / 2f).roundToInt()
                // An explicit layer: its transform is set by the poser, outside layout.
                p.placeWithLayer(x, y, id.layer, zIndex = z)
                poser.add(id, x + p.width / 2f, y + p.height / 2f)
            }
            // Pose right away too, for slots that change while the wheel stands still.
            Snapshot.withoutReadObservation { poser.apply(state.position, rotation.value) }
        }
    }
}

/**
 * Sets every placed slot's layer transform for a wheel position. Called from the wheel's draw
 * (once per frame while it turns) and after each placement.
 */
private class SlotPoser(
    private val state: WheelState,
    private val geometry: WheelGeometry,
    private val itemRenderScale: Float,
    private val labelRenderScale: Float,
) {
    private var slots = arrayOfNulls<SlotInfo>(24)
    private var baseX = FloatArray(24)
    private var baseY = FloatArray(24)
    private var size = 0
    private var w = 0f
    private var h = 0f
    private var blur = false
    private val blurCache = arrayOfNulls<RenderEffect>(16)

    fun begin(width: Float, height: Float, blurAllowed: Boolean) {
        size = 0
        w = width
        h = height
        blur = blurAllowed
    }

    fun add(info: SlotInfo, cx: Float, cy: Float) {
        if (size == slots.size) {
            slots = slots.copyOf(size * 2)
            baseX = baseX.copyOf(size * 2)
            baseY = baseY.copyOf(size * 2)
        }
        slots[size] = info
        baseX[size] = cx
        baseY[size] = cy
        size++
    }

    fun apply(position: Float, extraRotation: Float) {
        if (WheelTrace.enabled) android.os.Trace.beginSection("wheel:pose")
        val g = geometry
        for (k in 0 until size) {
            val info = slots[k] ?: continue
            val layer = info.layer
            val d = state.displayIndex(info.index) - position
            if (!info.isLabel) {
                layer.translationX = g.itemCenterX(d, w) - baseX[k]
                layer.translationY = g.itemCenterY(d, w, h) - baseY[k]
                layer.rotationZ = g.itemAngleDeg(d) + extraRotation
                val s = g.itemScale(d) / itemRenderScale
                layer.scaleX = s
                layer.scaleY = s
            } else {
                layer.translationX = g.labelCenterX(d, w) - baseX[k]
                layer.translationY = g.labelCenterY(d, w, h) - baseY[k]
                layer.rotationZ = g.labelAngleDeg(d) + extraRotation
                val s = g.labelScale(d) / labelRenderScale
                layer.scaleX = s
                layer.scaleY = s
                layer.alpha = g.labelAlpha(d)
                if (blur) layer.renderEffect = blurEffect(g.labelBlurPx(d, w), blurCache)
            }
        }
        if (WheelTrace.enabled) android.os.Trace.endSection()
    }
}

/** Blur in whole-pixel steps from a cache, so a moving label does not allocate per frame. */
private fun blurEffect(radiusPx: Float, cache: Array<RenderEffect?>): RenderEffect? {
    val step = radiusPx.roundToInt().coerceIn(0, cache.size - 1)
    if (step == 0) return null
    return cache[step] ?: BlurEffect(step.toFloat(), step.toFloat(), TileMode.Decal).also { cache[step] = it }
}

/** A slot's identity for the layout: which index it shows right now (updated as it recycles). */
private class SlotInfo(val isLabel: Boolean, val layer: GraphicsLayer) {
    var index: Int = -1
}

private val LabelPadding = 12.dp

/**
 * One ring of slots (items or labels), in its own restart scope (the parent's `Layout` content
 * is inline). Composition reads only a whole-number window anchor here, so it re-runs once per
 * window move; the selection is read further down, per slot. Items move at whole positions,
 * labels at k + 0.75, the selection at k + 0.5: no two of them share a frame.
 */
@Composable
private fun SlotRing(
    state: WheelState,
    isLabel: Boolean,
    back: Int,
    ahead: Int,
    key: (index: Int) -> Any,
    renderScale: Float,
    inset: () -> Int,
    cacheLayers: Boolean,
    contentCount: Int?,
    content: @Composable (index: Int, isSelected: Boolean) -> Unit,
) {
    if (WheelTrace.enabled) SideEffect { WheelTrace.wheel++ }
    val stateCount = state.itemCount
    val count = contentCount ?: stateCount
    if (count == 0) return
    val rawAnchor = if (isLabel) state.labelWindowAnchor else state.windowAnchor
    val anchor = if (count < stateCount) rawAnchor.coerceAtMost(count - 1) else rawAnchor
    val first = (anchor - back).coerceAtLeast(0)
    val last = (anchor + ahead).coerceAtMost(count - 1)
    // Slot k keeps the key it shows while that key stays in the window; a key entering the window
    // takes the slot of one that left. Scrolling, that is a ring buffer (the item leaving one end
    // hands its nodes and layer to the one entering at the other); after a list edit, the items
    // that only moved by one keep their layers. Calling [key] here subscribes this scope to
    // whatever the keys are read from, so an edit re-runs it.
    val pool = back + ahead + 1
    val slots = remember(pool) { SlotMap(pool) }
    if (slots.update(first, last, key) && slots.windowUnchanged) {
        // Same window, other indices in some slots: have the layout re-place (z order).
        SideEffect { state.slotEpoch++ }
    }
    for (k in 0 until pool) {
        val i = slots.index[k]
        if (i < 0) continue
        val itemKey = slots.keys[k] ?: continue
        composeKey(k) {
            WheelSlot(state, i, itemKey, isLabel, renderScale, inset, cacheLayers, content)
        }
    }
}

/**
 * Which index (and key) each of a ring's [pool] slots shows. Plain arrays, no allocation per
 * update: the window is at most [pool] items.
 */
private class SlotMap(private val pool: Int) {
    val keys = arrayOfNulls<Any>(pool)
    val index = IntArray(pool) { -1 }
    /** After [update]: the window bounds were the same as the previous update's. */
    var windowUnchanged = false
        private set
    private val claimed = BooleanArray(pool)
    private val newIndex = IntArray(pool)
    private val newKey = arrayOfNulls<Any>(pool)
    private var lastFirst = Int.MIN_VALUE
    private var lastLast = Int.MIN_VALUE

    /** Assigns the window [first, last]; true if any slot now shows another index or key. */
    fun update(first: Int, last: Int, key: (index: Int) -> Any): Boolean {
        windowUnchanged = first == lastFirst && last == lastLast
        lastFirst = first
        lastLast = last
        claimed.fill(false)
        var changed = false
        var pending = 0
        for (i in first..last) {
            val k = key(i)
            var s = -1
            for (j in 0 until pool) {
                if (!claimed[j] && keys[j] == k) { s = j; break }
            }
            if (s >= 0) {
                claimed[s] = true
                if (index[s] != i) { index[s] = i; changed = true }
            } else if (pending < pool) {
                newIndex[pending] = i
                newKey[pending] = k
                pending++
            }
        }
        var p = 0
        for (j in 0 until pool) {
            if (claimed[j]) continue
            if (p < pending) {
                keys[j] = newKey[p]
                index[j] = newIndex[p]
                newKey[p] = null
                p++
                changed = true
            } else if (index[j] != -1) {
                keys[j] = null
                index[j] = -1
                changed = true
            }
        }
        return changed
    }
}

@Composable
private fun WheelSlot(
    state: WheelState,
    index: Int,
    itemKey: Any,
    isLabel: Boolean,
    renderScale: Float,
    inset: () -> Int,
    cacheLayers: Boolean,
    content: @Composable (index: Int, isSelected: Boolean) -> Unit,
) {
    if (WheelTrace.enabled) SideEffect { WheelTrace.slots++ }
    // The slot's nodes never change when it recycles: only this holder learns the new index
    // (the layout re-places on every window move and reads it there).
    val layer = rememberGraphicsLayer()
    val info = remember(isLabel, layer) { SlotInfo(isLabel, layer) }
    info.index = index
    // Rendered once into an offscreen buffer; turning the wheel only re-composites it.
    layer.compositingStrategy = if (cacheLayers) LayerCompositing.Offscreen else LayerCompositing.Auto
    val slotModifier = remember(state, info, renderScale, inset) {
        Modifier
            .layoutId(info)
            .renderScaled(renderScale)
            .insetPx(inset)
            .then(SlotTouchElement(state, info))
    }
    Box(slotModifier, contentAlignment = Alignment.Center) {
        SlotContent(state, index, itemKey, isLabel, content)
    }
}

private val reuseContent: Boolean get() = "noreuse" !in WheelTrace.off

/** Own restart scope, so a selection flip re-runs only this (and content that reads it). */
@Composable
private fun SlotContent(
    state: WheelState,
    index: Int,
    itemKey: Any,
    isLabel: Boolean,
    content: @Composable (index: Int, isSelected: Boolean) -> Unit,
) {
    val selected by remember(state, index) { state.selectionOf(index) }
    if (WheelTrace.enabled) SideEffect { WheelTrace.selection++ }
    if (WheelTrace.enabled) android.os.Trace.beginSection(if (isLabel) "wheel:label" else "wheel:item")
    // The slot (its layer, its nodes) is recycled from item to item; the caller's content state
    // is not: a new key starts it fresh, reusing the old nodes where it can.
    if (reuseContent) ReusableContent(itemKey) { content(index, selected) } else content(index, selected)
    if (WheelTrace.enabled) android.os.Trace.endSection()
}

/**
 * Remembers which slot a press landed on (Compose's own hit test, so rotation and scale are
 * honoured; the bleed around an item does not count). Never consumes. No coroutine per slot.
 */
private data class SlotTouchElement(val state: WheelState, val info: SlotInfo) : ModifierNodeElement<SlotTouchNode>() {
    override fun create() = SlotTouchNode(state, info)
    override fun update(node: SlotTouchNode) {
        node.state = state
        node.info = info
    }
}

private class SlotTouchNode(var state: WheelState, var info: SlotInfo) : Modifier.Node(), PointerInputModifierNode {
    override fun onPointerEvent(pointerEvent: PointerEvent, pass: PointerEventPass, bounds: IntSize) {
        if (pass == PointerEventPass.Initial && pointerEvent.type == PointerEventType.Press) {
            state.recordTouch(info.index, pointerEvent.changes[0].uptimeMillis)
        }
    }

    override fun onCancelPointerInput() = Unit
}

/** Padding of [inset] px on every side, read at measure time. */
private fun Modifier.insetPx(inset: () -> Int): Modifier = layout { measurable, constraints ->
    val i = inset()
    val p = measurable.measure(constraints.offset(-2 * i, -2 * i))
    layout(p.width + 2 * i, p.height + 2 * i) { p.place(i, i) }
}

/**
 * Lays the child out at its own size but reports and draws it [scale] times larger, so an
 * offscreen layer around it is rasterised at the larger size.
 */
private fun Modifier.renderScaled(scale: Float): Modifier = if (scale == 1f) this else layout { measurable, constraints ->
    val inner = Constraints(
        minWidth = (constraints.minWidth / scale).roundToInt(),
        maxWidth = if (constraints.hasBoundedWidth) (constraints.maxWidth / scale).roundToInt() else Constraints.Infinity,
        minHeight = (constraints.minHeight / scale).roundToInt(),
        maxHeight = if (constraints.hasBoundedHeight) (constraints.maxHeight / scale).roundToInt() else Constraints.Infinity,
    )
    val p = measurable.measure(inner)
    layout((p.width * scale).roundToInt(), (p.height * scale).roundToInt()) {
        p.placeWithLayer(0, 0) {
            scaleX = scale
            scaleY = scale
            transformOrigin = TransformOrigin(0f, 0f)
        }
    }
}

/**
 * One loop for drag, fling, catch, tap and long press, so their priorities are explicit:
 *  - a press on a moving wheel stops it immediately and starts dragging without slop;
 *  - otherwise the wheel takes the pointer only after vertical touch slop, and gives up if a
 *    child (item content) consumed the movement first;
 *  - a press that neither moved past slop nor stopped the wheel is a tap (or a long press).
 */
private suspend fun PointerInputScope.detectWheelGestures(
    state: WheelState,
    scope: CoroutineScope,
    longPressEnabled: (Int) -> Boolean,
    onLongPress: (Int) -> Unit,
    onTap: (Int) -> Unit,
) {
    val slop = viewConfiguration.touchSlop
    val maxVelocity = viewConfiguration.maximumFlingVelocity
    val longPressMs = viewConfiguration.longPressTimeoutMillis
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        val pointer = down.id
        val caught = state.stopMotion()
        val touched = state.touchedIndexFor(down.uptimeMillis)
        val tracker = VelocityTracker()
        tracker.addPosition(down.uptimeMillis, down.position)

        var dragging = false
        if (caught) {
            state.beginDrag()
            dragging = true
            down.consume()
        }
        var tapCandidate = !caught && touched >= 0
        val canLongPress = tapCandidate && longPressEnabled(touched)
        var longPressed = false
        var blocked = false
        var pendingX = 0f
        var pendingY = 0f
        var lastTime = down.uptimeMillis
        var finished = false
        try {
            while (true) {
                val event = if (canLongPress && tapCandidate && !longPressed && !dragging) {
                    val remaining = (down.uptimeMillis + longPressMs - lastTime).coerceAtLeast(1L)
                    withTimeoutOrNull(remaining) { awaitPointerEvent() }
                } else {
                    awaitPointerEvent()
                }
                if (event == null) {
                    longPressed = true
                    tapCandidate = false
                    onLongPress(touched)
                    continue
                }
                val change = event.changes.firstOrNull { it.id == pointer } ?: break
                lastTime = change.uptimeMillis

                if (change.changedToUpIgnoreConsumed()) {
                    if (dragging) {
                        val dy = change.positionChangeIgnoreConsumed().y
                        if (dy != 0f) state.dragBy(dy)
                        tracker.addPosition(change.uptimeMillis, change.position)
                        val vy = tracker.calculateVelocity().y.coerceIn(-maxVelocity, maxVelocity)
                        state.endDrag(vy, change.uptimeMillis, scope)
                        change.consume()
                    } else if (tapCandidate && !blocked && !change.isConsumed) {
                        onTap(touched)
                    }
                    finished = true
                    break
                }
                if (longPressed) {
                    // After a long press the gesture belongs to whoever handled it.
                    change.consume()
                    continue
                }
                tracker.addPosition(change.uptimeMillis, change.position)
                if (dragging) {
                    state.dragBy(change.positionChangeIgnoreConsumed().y)
                    change.consume()
                    continue
                }
                if (change.isConsumed) {
                    // Item content (e.g. a horizontal swipe) owns this gesture.
                    blocked = true
                    tapCandidate = false
                }
                if (blocked) continue
                val delta = change.positionChangeIgnoreConsumed()
                pendingX += delta.x
                pendingY += delta.y
                if (abs(pendingX) > slop) tapCandidate = false
                if (abs(pendingY) > slop) {
                    dragging = true
                    tapCandidate = false
                    state.beginDrag()
                    state.dragBy(pendingY - sign(pendingY) * slop)
                    change.consume()
                }
            }
        } finally {
            if (!finished && dragging) state.settleNow(scope)
        }
    }
}
