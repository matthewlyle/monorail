package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.lazy.grid.LazyGridItemInfo
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln

/** How many covers across, on every page. */
var across by mutableIntStateOf(0)
fun savedAcross() = settings.getInt("across", 3).coerceIn(2, 4)

/** Two, three or four covers across. The grid follows two fingers, and settles on the nearest when they let go. */
class Pinch(private val p: Page, private val motion: CoroutineScope, val picture: GraphicsLayer) {
    /** The grid at rest: how many across, a cover's width, and where the held cover and the page are. */
    private class Rest(val n: Int, val side: Float, val at: Offset, val head: Float, val row: Int, val into: Int)

    var edge = 0f; var gap: (Int) -> Float = { 0f }; var under = 0f
    var isOn by mutableStateOf(false); private set
    /** While it's on, what the grid draws is kept in `picture`. */
    var isShooting by mutableStateOf(false); private set
    /** The grid shows `to` once there is one. This is a picture of `from`. */
    var ghost by mutableStateOf<ImageBitmap?>(null); private set
    var title by mutableStateOf<ImageBitmap?>(null); private set
    /** Where the page's name ends in each picture. */
    var ghostFrom by mutableFloatStateOf(0f); private set
    var titleEnd = 0f; private set
    private var from by mutableStateOf<Rest?>(null); private var to by mutableStateOf<Rest?>(null)
    private var side by mutableFloatStateOf(1f); private var drag by mutableStateOf(Offset.Zero)
    private val front = Animatable(1f); private val back = Animatable(1f)
    private var held = -1; private var level = 0; private var want = 1f; private var isOver = false; private var isTurning by mutableStateOf(false); private var isLetGo = false; private var speed = 0f
    private var settling: Job? = null
    /** The one with fewer across goes in front. Shrunk, it doesn't reach the screen's edges, and the other one always does. */
    val ghostInFront get() = to?.let { it.n > (from?.n ?: 0) } ?: true

    private val info get() = p.list.layoutInfo
    private fun side(n: Int) = (info.viewportSize.width - 2 * edge - gap(n) * (n - 1)) / n
    private fun covers() = info.visibleItemsInfo.filter { it.size.width < info.viewportSize.width / 2 }
    private fun centre(i: LazyGridItemInfo) = Offset(i.offset.x + edge + i.size.width / 2f, i.offset.y + info.beforeContentPadding + under + i.size.width / 2f)
    private fun head() = info.visibleItemsInfo.firstOrNull { it.index == 0 }?.let { it.offset.y + info.beforeContentPadding + it.size.height.toFloat() } ?: 0f
    private fun rest(): Rest? = covers().firstOrNull { it.index == held }?.let { Rest(across, it.size.width.toFloat(), centre(it), head(), p.list.firstVisibleItemIndex, p.list.firstVisibleItemScrollOffset) }

    suspend fun PointerInputScope.watch() = awaitEachGesture {
        awaitFirstDown(false, PointerEventPass.Initial)
        var base = 0f; var scale = 1f; var start = Offset.Zero; var was = 0L; speed = 0f
        do {
            val e = awaitPointerEvent(PointerEventPass.Initial)
            if (e.changes.count { it.pressed } > 1) {
                val c = e.calculateCentroid(true)
                if (base == 0f) { if (!begin(c)) continue; base = side; want = side; start = c - drag; was = e.changes[0].uptimeMillis }
                val z = e.calculateZoom(); val now = e.changes[0].uptimeMillis
                if (now > was) { speed = mix(speed, ln(z) / (now - was) * 1000, 0.5f); was = now }
                scale *= z
                e.changes.forEach { it.consume() }
                drag = c - start; want = base * scale
                follow()
            } else if (base != 0f) e.changes.forEach { it.consume() }
        } while (e.changes.any { it.pressed })
        if (base != 0f) { isLetGo = true; if (!isTurning) settle() }
    }

    private fun begin(c: Offset): Boolean {
        isLetGo = false
        if (from != null) { settling?.cancel(); settling = null; return true }
        held = covers().minByOrNull { centre(it).let { o -> hypot(o.x - c.x, o.y - c.y) } }?.index ?: return false
        val r = rest() ?: return false
        from = r; to = null; side = r.side; drag = Offset.Zero; level = r.n; isOver = false; isOn = true; isTurning = true
        motion.launch { shoot(r); isTurning = false; follow(); if (isLetGo && !isTurning) settle() }
        fetch()
        return true
    }

    /** The covers that four across would show, so none of them arrives blank. */
    private fun fetch() {
        val l = p.shelves.lastOrNull { it.shape == Shape.Grid }?.entries ?: return; val i = held - (info.totalItemsCount - l.size); val most = (info.viewportSize.height / side(4)).toInt() * 4 + 4
        for (e in l.subList((i - most).coerceIn(0, l.size), (i + most).coerceIn(0, l.size))) motion.launch { if (e.photo != null) music.art.photo(e.photo) else e.covers.take(4).forEach { music.art.cover(it, Art.SMALL) } }
    }

    private fun follow() {
        if (isTurning) return
        val a = from ?: return
        val least = side(4); val most = side(2); val past = if (want > most) want / most else if (want < least) least / want else 1f
        val give = 1 + (if (want > most) 0.14f else 0.08f) * (1 - 1 / (1 + 2 * (past - 1)))
        side = if (want > most) most * give else if (want < least) least / give else want
        if (past > 1.03f) { if (!isOver) { isOver = true; Touch.soft() } } else isOver = false
        val b = to
        if (b != null && (side - b.side) * (b.side - a.side) > 0 && 2 * b.n - a.n in 2..4) { feel(b.n); turn(b, 2 * b.n - a.n) }
        else if (if (b == null) side != a.side else (side - a.side) * (b.side - a.side) < 0) {
            val n = a.n + if (side > a.side) -1 else 1
            if (n in 2..4) turn(a, n)
        }
        if (!isTurning && to != null) feel(if (progress > turning) to!!.n else a.n)
    }

    private suspend fun shoot(a: Rest) {
        isShooting = true
        withFrameNanos { }; withFrameNanos { }
        val i = runCatching { picture.toImageBitmap() }.getOrNull()
        isShooting = false
        ghostFrom = a.head.coerceAtLeast(0f); ghost = i
        if (title == null) { titleEnd = ghostFrom; title = i }
    }

    /** Lays the grid out again with `n` across, the held cover as near to where it was as the page's ends allow. */
    private fun turn(a: Rest, n: Int) {
        isTurning = true
        motion.launch {
            if (a !== from) shoot(a)
            from = a; to = null
            front.snapTo(1f); back.snapTo(0f)
            across = n
            p.list.requestScrollToItem(held, (info.beforeContentPadding + under + side(n) / 2 - a.at.y).toInt())
            withFrameNanos { }; withFrameNanos { }
            to = rest()
            isTurning = false
            if (to == null) { finish(); return@launch }
            // `back` is whichever has more across.
            if (n > a.n) { front.snapTo(1f); back.snapTo(0f) } else { front.snapTo(0f); back.snapTo(1f) }
            follow()
            if (isLetGo && !isTurning) settle()
        }
    }

    /** The width that's drawn. Fingers can be faster than the next grid is laid out, and until it is, nothing shows beside this one. */
    private val shown: Float get() {
        val a = from ?: return side; val b = to
        return if (b == null) side.coerceIn(a.side * 0.9f, a.side * 1.3f) else if (isTurning) side.coerceIn(minOf(a.side, b.side), maxOf(a.side, b.side)) else side
    }
    private val progress: Float get() { val a = from ?: return 0f; val b = to ?: return 0f; return ln(shown / a.side) / ln(b.side / a.side) }
    /** Where one grid takes over: nearer the one with fewer across, so its sides are almost at the edges by then. */
    private val turning: Float get() = if ((to?.n ?: 0) < (from?.n ?: 0)) 0.6f else 0.4f

    /** Two grids mixed together are hard to look at, so one takes over from the other quickly however slowly the fingers move. */
    private fun feel(n: Int) {
        if (n == level) return
        level = n
        Touch.step()
        val a = from ?: return; val b = to ?: return; val isFront = n == minOf(a.n, b.n)
        motion.launch { back.animateTo(if (isFront) 0f else 1f, tween(if (isFront) 160 else 60, if (isFront) 100 else 0)) }
        motion.launch { front.animateTo(if (isFront) 1f else 0f, tween(180, easing = easeOut)) }
    }

    private fun GraphicsLayerScope.place(r: Rest, size: Size) {
        val a = from ?: return; val b = to ?: a; val t = progress; val s = shown / r.side; val c = Offset(size.width / 2, size.height / 2)
        val x = mix(a.at.x, b.at.x, t) + drag.x - c.x - s * (r.at.x - c.x); val y = mix(a.at.y, b.at.y, t) + drag.y - c.y - s * (r.at.y - c.y)
        // Enlarged, it always covers the screen. Shrunk, it always stays inside it.
        val w = abs(s - 1) * c.x; val h = abs(s - 1) * c.y
        scaleX = s; scaleY = s; translationX = x.coerceIn(-w, w); translationY = y.coerceIn(-h, h)
    }
    fun GraphicsLayerScope.placeGrid() {
        val a = from ?: return
        if (to == null) { if (ghost != null) alpha = 0f; return }
        place(to!!, size); alpha = if (ghostInFront) back.value else front.value
    }
    fun GraphicsLayerScope.placeGhost() { val a = from ?: return; place(a, size); alpha = if (ghostInFront) front.value else back.value }
    fun GraphicsLayerScope.placeTitle() { val a = from ?: return; translationY = mix(a.head, (to ?: a).head, progress) - titleEnd }

    private fun settle() {
        val a = from ?: return; val b = to ?: a
        val coming = side * exp((speed * 0.12f).coerceIn(-0.5f, 0.5f))
        val end = if (to != null && ln(coming / a.side) / ln(b.side / a.side) > turning) b else a
        feel(end.n)
        val s = side; val d = drag; val way = end.side - s
        settling = motion.launch {
            Animatable(0f).animateTo(1f, spring(0.4f, 0.14f), if (abs(way) > 1) (speed * s / way).coerceIn(-12f, 12f) else 0f) { side = mix(s, end.side, value); drag = d * (1 - value) }
            settling = null
            finish()
        }
    }

    /** A scroll began before it had settled. */
    fun rest(isScrolling: Boolean) { if (isScrolling && settling != null) { settling?.cancel(); settling = null; motion.launch { finish() } } }

    private suspend fun finish() {
        val a = from ?: return
        if (level == a.n && across != a.n) {
            side = a.side; drag = Offset.Zero; to = null; front.snapTo(1f); back.snapTo(1f)
            across = a.n
            p.list.requestScrollToItem(a.row, a.into)
            withFrameNanos { }; withFrameNanos { }
        }
        from = null; to = null; ghost = null; title = null; isOn = false; isTurning = false
        settings.edit().putInt("across", across).apply()
    }
}
