package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.overscroll
import androidx.compose.foundation.rememberOverscrollEffect
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

private enum class Part { Played, Now, Next, After }
/** A song's place in the list, and how many seconds after the song that's playing it starts. */
private class Line(val song: Queued, val part: Part, val y: Float, val high: Float, val head: Boolean, val at: Double)
/** Songs in a row from one album share a cover, which stays in view while they scroll past. */
private class Run(val id: Long, val album: Album, val part: Part, val y: Float, var end: Float, val songs: List<Long>)
/** Songs under your finger. `order` is the queue as it would be if you let go. */
private class Lift(val ids: Set<Long>, val songs: List<Queued>, val rest: List<Queued>, val mids: List<Float>, val whole: Boolean, val grab: Float, val order: List<Queued>, val to: Int, val first: Float)

private val glide = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

private abstract class Piece(y: Float) {
    val y = Animatable(y); val show = Animatable(1f); val rise = Animatable(1f); val x = Animatable(0f)
    val soft = Animatable(0f); val glow = Animatable(0f); val drift = Animatable(0f)
    var gone = false
    var far = 1f
}
private class Cell(val song: Queued, y: Float) : Piece(y) {
    var part by mutableStateOf(Part.Next); var high by mutableFloatStateOf(0f); var at by mutableStateOf(0.0); val two = Animatable(1f)
    var held by mutableStateOf<Pair<Boolean, Boolean>?>(null)
    var shift by mutableFloatStateOf(0f)
}
private class Disc(var id: Long, album: Album, y: Float, end: Float) : Piece(y) {
    var album by mutableStateOf(album); var part by mutableStateOf(Part.Next); val end = Animatable(end); var held by mutableStateOf(false); var shift by mutableFloatStateOf(0f)
}

/** Sizes, in pixels. */
private class Size0(val w: Float, val h: Float, val top: Float, val dp: Float, val one: Float, val other: Float, val head: Float, val until: Float, val foot: Float, val tail: Float, val nothing: Float, val hint: Float) {
    val two = 15 * dp + one + other; val plain = 20 * dp + one; val side = 46 * dp
    val portTop = top + head + until + 5 * dp; val high = max(1f, h - foot - portTop)
    val full = Rect(8 * dp, 8 * dp, w - 8 * dp, h - 8 * dp); val wide = full.width - 8 * dp
    val button = Rect(Offset(w - 64 * dp, h - 78 * dp), Size(44 * dp, 44 * dp))
    val card = (34 * dp + nothing + hint + 84 * dp + 26 * dp).let { Rect(full.left, full.bottom - it, full.right, full.bottom) }
}

/** One black shape in Room. Closed, it's the round button in the corner. Open, it's a list of songs: the last few played, the one playing, what's next, then something similar or a radio. With none of those, it's a card at the bottom. */
class Queue(private val room: Room, private val motion: CoroutineScope) {
    var isOpen by mutableStateOf(false); private set
    var small by mutableStateOf(false); private set
    val p = Animatable(0f); val pull = Animatable(0f)
    var back by mutableFloatStateOf(0f)
    val bump = Animatable(1f); private val fade = Animatable(1f)
    /** The playing song's cover and Room's are the same cover. */
    val flying by derivedStateOf { !small && !calm && p.value > 0f }
    val over by derivedStateOf { isOpen && !small && pull.value < 40 && p.value > 0.6f }
    val key get() = listOf(music.song?.id, music.played, music.queue, music.after, music.radio, music.goesOn, music.turned)

    private var m = Size0(1f, 1f, 0f, 1f, 1f, 1f, 1f, 1f, 1f, 1f, 1f, 1f)
    private var offset by mutableFloatStateOf(0f)
    private var lines = emptyList<Line>(); private var runs = emptyList<Run>()
    private var heading by mutableStateOf<Float?>(null); private val tailY = Animatable(0f); private val tailRise = Animatable(1f)
    private var tall = 0f; private var rest = 0f; private var hold = 0f; private var turned = 0
    private val cells = mutableStateListOf<Cell>(); private val discs = mutableStateListOf<Disc>(); private val old = mutableStateListOf<Piece>()
    private var lift by mutableStateOf<Lift?>(null); private var finger by mutableFloatStateOf(0f); private var pressed by mutableLongStateOf(-1)
    private var base by mutableLongStateOf(0)
    private var until by mutableStateOf("")
    private var time: (Long) -> String = { "" }
    private val most get() = max(0f, max(tall + 60 * m.dp, max(rest, hold) + m.high) - m.high)
    private val scroll = ScrollableState { d -> val was = offset; offset = (offset - d).coerceIn(0f, max(most, was)); was - offset }

    private fun plan() {
        val s = m; val g = s.dp; val now = music.song; val l = lift; val queue = l?.order ?: music.queue; val had = runs
        var y = 4 * g; var at = 0.0
        val lines = ArrayList<Line>(); val runs = ArrayList<Run>(); var head: Float? = null
        fun put(q: List<Queued>, p: Part, bare: (Int, Int) -> Boolean = { _, _ -> false }) {
            var i = 0
            while (i < q.size) {
                fun up(k: Int) = l?.whole == true && q[k].id in l.ids
                var j = i + 1; while (j < q.size && q[j].album.id == q[i].album.id && up(j) == up(i)) j++
                val plain = bare(i, j)
                if (lines.isNotEmpty()) y += (if (p == Part.Now || lines.last().part == Part.Now) 8 else 10) * g
                val run = if (plain) null else Run(q[i].id, q[i].album, p, y, y, q.subList(i, j).map { it.id }).also(runs::add)
                for (k in i until j) {
                    val first = k == i && !plain; val h = if (p == Part.Now) s.two + 2 * g else if (first) s.two else s.plain
                    lines += Line(q[k], p, y, h, first, at); y += h
                    if (p == Part.Next || p == Part.After) at += q[k].track.ms / 1000.0
                }
                run?.end = y; i = j
            }
        }
        // Songs beside the playing one from its own album need no cover: it has it.
        val played = music.played
        put(played, Part.Played) { i, j -> j == played.size && played[i].album.id == now?.album?.id }
        rest = if (played.isEmpty()) 0f else max(0f, y - 116 * g)
        if (now != null) put(listOf(now), Part.Now)
        put(queue, Part.Next) { i, _ -> i == 0 && now != null && queue[0].album.id == now.album.id }
        // The line stays when it's switched off, so the switch is always in the same place.
        if (lines.isNotEmpty()) { y += 10 * g; head = y; y += s.tail; put(music.after, Part.After) }
        tall = y; heading = head; this.lines = lines; this.runs = runs
        // When a run's first song goes, its cover stays for the rest.
        val ids = runs.mapTo(HashSet()) { it.id }; val known = discs.filter { !it.gone }.associateByTo(HashMap()) { it.id }
        for (r in runs) if (r.id !in known) had.firstOrNull { o -> o.album.id == r.album.id && o.id in known && o.id !in ids && (o.part == Part.After) == (r.part == Part.After) }?.let { o -> known.remove(o.id)!!.let { it.id = r.id; known[r.id] = it } }
    }

    private fun near(y: Float, end: Float, room: Float = 200 * m.dp) = end > offset - room && y < offset + m.high + room
    private val nowCell get() = cells.firstOrNull { it.part == Part.Now && !it.gone }
    private fun pinned(y: Float) = min(max(y, offset + 4 * m.dp), offset + m.high - 36 * m.dp - m.two)
    private fun under(bottom: Float): Float { val n = nowCell ?: return 1f; return if (n.y.value >= offset + 4 * m.dp) 1f else ((bottom - offset - m.two + 10 * m.dp) / (14 * m.dp)).coerceIn(0f, 1f) }
    private fun dims(p: Part) = p == Part.Played || p == Part.After && music.radio == null

    private fun top(c: Cell) = if (c.held != null && lift != null) offset + finger - lift!!.grab + c.shift else if (c.part == Part.Now) pinned(c.y.value) else c.y.value
    private fun top(d: Disc): Float = when {
        d.held && lift != null -> offset + finger - lift!!.grab + d.shift + 5 * m.dp
        d.part == Part.Now -> pinned(d.y.value) + 6 * m.dp
        else -> max(d.y.value + 5 * m.dp, min(offset + if (d.part == Part.Played) 8 * m.dp else m.two + 14 * m.dp, d.end.value - m.side - 5 * m.dp))
    }

    /** Makes the rows and covers near the visible part, and lets go of the rest. Ones that are already there move to their places. */
    private fun place(moves: Boolean, time: Float = 0.42f, fresh: Boolean = false) {
        val by = cells.filter { !it.gone }.associateBy { it.song.id }; val dy = discs.filter { !it.gone }.associateBy { it.id }; val up = lift
        val seen = HashSet<Any>(); val add = ArrayList<Cell>(); val addDiscs = ArrayList<Disc>()
        for (l in lines) {
            val held = up != null && l.song.id in up.ids; var c = by[l.song.id]
            if (!(l.part == Part.Now || held || near(l.y, l.y + l.high) || moves && c != null)) continue
            val two = if (l.head || l.part == Part.Now) 1f else 0f
            if (c == null) { c = Cell(l.song, l.y).also(add::add); snap(c.two, two); if (moves) { snap(c.show, 0f); go(c.show, 1f, time) } } else if (moves) { go(c.y, l.y, time); go(c.two, two, time) } else if (c.y.targetValue != l.y) snap(c.y, l.y)
            c.part = l.part; c.high = l.high; c.at = l.at; seen += c
            c.held = if (held) (l.song.id == up!!.songs.first().id) to (l.song.id == up.songs.last().id) else null
            if (held) c.shift = l.y - up!!.first
            if (fresh) rise(c, l.y)
        }
        for (r in runs) {
            val held = up != null && r.songs.all { it in up.ids }; var d = dy[r.id]
            if (!(r.part == Part.Now || held || near(r.y, r.end) || moves && d != null)) continue
            if (d == null) { d = Disc(r.id, r.album, r.y, r.end).also(addDiscs::add); if (moves) { snap(d.show, 0f); go(d.show, 1f, time) } } else if (moves) { go(d.y, r.y, time); go(d.end, r.end, time) } else { if (d.y.targetValue != r.y) snap(d.y, r.y); if (d.end.targetValue != r.end) snap(d.end, r.end) }
            d.album = r.album; d.part = r.part; d.held = held; if (held) d.shift = r.y - up!!.first; seen += d
            if (fresh && r.part != Part.Now) rise(d, r.y)
        }
        fun <T : Piece> clear(l: MutableList<T>) { for (x in l.toList()) if (x !in seen && !x.gone) if (moves) { x.gone = true; if (x is Cell) x.held = null; if (x is Disc) x.held = false; motion.launch { x.show.animateTo(0f, tween(150)); l.remove(x) } } else l.remove(x) }
        clear(cells); clear(discs)
        cells += add; discs += addDiscs
        heading?.let { if (moves) go(tailY, it, time) else snap(tailY, it) }
        if (fresh) heading?.let { h -> val d = nearness(h); motion.launch(start = CoroutineStart.UNDISPATCHED) { tailRise.snapTo(0f); wait(0.04f + 0.09f * d); tailRise.animateTo(1f, spring(0.46f, 0.16f)) } }
    }
    private fun snap(a: Moving, v: Float) { motion.launch(start = CoroutineStart.UNDISPATCHED) { a.snapTo(v) } }
    private fun go(a: Moving, v: Float, time: Float) { if (a.targetValue != v || a.value != v && !a.isRunning) motion.launch { a.animateTo(v, spring(time)) } }
    private suspend fun wait(s: Float) = delay((s * 1000 * Checks.slow).toLong())
    private fun nearness(y: Float) = ((m.high - (y - offset)) / m.high).coerceIn(0f, 1f)
    private fun rise(x: Piece, y: Float) { val d = nearness(y); x.far = 1 - d; motion.launch(start = CoroutineStart.UNDISPATCHED) { x.rise.snapTo(0f); wait(0.04f + 0.09f * d); x.rise.animateTo(1f, spring(0.46f, 0.16f)) } }

    private fun write() {
        androidx.compose.runtime.snapshots.Snapshot.withoutReadObservation {
            base = System.currentTimeMillis() + (music.player.left * 1000).toLong()
            val n = music.queue.size; val end = base + music.queue.sumOf { it.track.ms.toLong() }
            until = if (n > 0) "${count(n, "song")}, until ${time(end)}" else if (music.song == null) "Nothing queued" else if (music.radio != null && music.goesOn) "Keeps going" else "This is the last song"
        }
    }

    /** The queue changed. Songs move to their new places, and anything new fades in. */
    fun changed() {
        if (!isOpen || small) return
        val turning = music.turned != turned && !calm; turned = music.turned
        val home = abs(offset - rest) < 2; val l = lift; val ids0 = music.queue.mapTo(HashSet()) { it.id }
        if (l != null && !ids0.containsAll(l.ids)) lift = null else if (l != null) { val rest = music.queue.filter { it.id !in l.ids }; lift = pick(l.ids, l.songs, rest, l.whole, l.grab, min(l.to, rest.size)) }
        if (turning) hold = offset
        val going = if (turning) take() else emptyList(); val had = lines
        plan(); write()
        // The first song in view that's still in the list keeps its place, so removing what's above it doesn't lose where you were.
        val by = lines.associateBy { it.song.id }
        val stay = if (home || lift != null) null else had.firstOrNull { it.part != Part.Now && it.y > offset + m.two + 2 && by[it.song.id]?.part == it.part }
        val shift = stay?.let { by[it.song.id]!!.y - it.y } ?: 0f
        place(true)
        val to = if (home && lift == null) min(rest, most) else (offset + shift).coerceIn(0f, most)
        if (!scroll.isScrollInProgress && abs(to - offset) > 0.5f) motion.launch { var was = offset; Animatable(offset).animateTo(to, spring(0.42f)) { if (!scroll.isScrollInProgress) { offset += value - was }; was = value } }
        if (turning) turnOver(going)
    }

    fun landed() { if (!isOpen && !calm) motion.launch { bump.snapTo(1.28f); bump.animateTo(1f, spring(0.5f, 0.35f)) } }
    fun toggle() { if (isOpen) shut() else show() }
    fun show() {
        if (isOpen) return
        Touch.tap()
        val fresh = p.value < 0.05f
        if (fresh || !music.isBare) small = music.isBare
        isOpen = true; hold = 0f; turned = music.turned; back = 0f; snap(pull, 0f); snap(fade, 1f)
        if (!small) { plan(); if (fresh) { cells.clear(); discs.clear(); offset = rest.coerceIn(0f, most) }; write(); place(false, fresh = fresh && !calm) }
        motion.launch { p.animateTo(1f, spring(if (small) 0.42f else 0.46f, if (small) 0.2f else 0.16f)) }
    }
    fun shut() {
        if (!isOpen) return
        Touch.tap()
        drop(false)
        isOpen = false; old.clear()
        motion.launch { fade.animateTo(0f, tween(110)) }
        motion.launch { launch { pull.animateTo(0f, spring(0.42f)) }; launch { androidx.compose.animation.core.animate(back, 0f, animationSpec = spring(0.3f)) { v, _ -> back = v } }; p.animateTo(0f, spring(if (small) 0.36f else 0.42f, still = 0.001f)); cells.clear(); discs.clear() }
    }
    fun unback() { motion.launch { androidx.compose.animation.core.animate(back, 0f, animationSpec = spring(0.3f)) { v, _ -> back = v } } }

    private fun pick(ids: Set<Long>, songs: List<Queued>, rest: List<Queued>, whole: Boolean, grab: Float, to: Int): Lift {
        // Where the others would be without it, so the gap doesn't flicker as they move.
        lift = Lift(ids, songs, rest, emptyList(), whole, grab, rest, to, 0f); plan()
        val mids = lines.filter { it.part == Part.Next }.map { it.y + it.high / 2 }
        lift = Lift(ids, songs, rest, mids, whole, grab, rest.take(to) + songs + rest.drop(to), to, 0f); plan()
        return Lift(ids, songs, rest, mids, whole, grab, lift!!.order, to, lines.first { it.song.id in ids }.y)
    }

    private fun drag() {
        val l = lift ?: return; val top = offset + finger - l.grab; val to = l.mids.count { it < top }
        if (to == l.to) return
        Touch.step()
        lift = pick(l.ids, l.songs, l.rest, l.whole, l.grab, to); plan(); write(); place(true, 0.28f)
    }

    private fun drop(keep: Boolean) {
        val l = lift ?: return; val by = offset + finger - l.grab
        for (c in cells) if (c.held != null) { snap(c.y, by + c.shift); c.held = null }
        for (d in discs) if (d.held) { snap(d.y, by + d.shift); snap(d.end, by + d.shift + m.two); d.held = false }
        lift = null
        val was = music.queue.map { it.id }
        if (keep) { Touch.done(); music.move(l.ids, l.to) }
        // Nothing moved, so the queue won't say so itself.
        if (music.queue.map { it.id } == was && isOpen) { plan(); place(true) }
    }

    private fun take(): List<Piece> {
        old.clear()
        val l = cells.filter { it.part == Part.After && !it.gone } + discs.filter { it.part == Part.After && !it.gone }
        cells.removeAll(l.toSet()); discs.removeAll(l.toSet()); old += l
        return l
    }
    private fun turnOver(going: List<Piece>) {
        val top = max((heading ?: 0f) + m.tail, offset)
        fun after(y: Float) = 0.06f + max(0f, y - top) / m.dp / 42 * 0.045f
        for (o in going) motion.launch {
            wait(after(o.y.value) - if (o is Disc) 0.06f else 0f)
            launch { o.soft.animateTo(1f, tween(260)) }; launch { o.drift.animateTo(-5f, tween(400, easing = glide)) }
            o.show.animateTo(0f, tween(if (o is Disc) 340 else 240)); old.remove(o)
        }
        for (c in cells + discs) if (c.part0 == Part.After && !c.gone) motion.launch(start = CoroutineStart.UNDISPATCHED) {
            c.show.snapTo(0f); c.soft.snapTo(1f); c.glow.snapTo(1f); c.drift.snapTo(5f)
            wait(after(c.y.value) + if (c is Disc) 0.08f else 0.14f)
            launch { c.soft.animateTo(0f, tween(460, easing = easeOut)) }; launch { c.drift.animateTo(0f, tween(500, easing = glide)) }
            launch { wait(0.5f); c.glow.animateTo(0f, tween(500)) }
            c.show.animateTo(1f, tween(260))
        }
    }
    private val Piece.part0 get() = when (this) { is Cell -> part; is Disc -> part; else -> Part.Next }

    @Composable fun View(top: Dp, low: Dp, cover: () -> Rect) {
        val density = LocalDensity.current; val window = LocalWindowInfo.current.containerSize; val large = Type.isLarge; val measure = rememberTextMeasurer(); val g = density.density; val context = LocalContext.current
        val one = Type.tall(22, 17); val other = Type.tall(19, 15); val head = Type.tall(40, 34); val until0 = Type.tall(23, 17); val foot = 148.dp + Controls.time(); val tail = if (large) 14.dp + Type.tall(22, 17) * 2 else 36.dp + Type.tall(22, 17); val none = Type.tall(30, 20)
        val hint = "Hold an album or a song and choose Add to Queue."
        val s = remember(density, window, top, low) { with(density) { Size0(window.width.toFloat(), window.height - low.toPx(), max(28.dp.toPx(), top.toPx() + 4.dp.toPx()), g, one.toPx(), other.toPx(), head.toPx(), until0.toPx(), foot.toPx(), tail.toPx(), none.toPx(), measure.measure(hint, round(16), constraints = Constraints(maxWidth = window.width - 72.dp.roundToPx()), density = density).size.height.toFloat()) } }
        if (m !== s) { m = s; if (isOpen && !small) { plan(); place(false) } }
        val format = remember(context) { android.text.format.DateFormat.getTimeFormat(context) }; time = { format.format(java.util.Date(it)) }
        LaunchedEffect(isOpen) { while (isOpen) { delay(15_000); write() } }
        LaunchedEffect(isOpen) { if (isOpen) { var last = offset; snapshotFlow { offset }.collect { if (abs(it - last) > 60 * m.dp) { last = it; if (lift == null) place(false) } } } }
        val effect = rememberOverscrollEffect()

        Box(Modifier.fillMaxSize()) {
            if (isOpen && small) Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { shut() } })
            Box(Modifier.fillMaxSize().graphicsLayer {
                val v = p.value; val q = pull.value + back * 90 * g; val f = s.full
                val open = if (small) s.card.translate(0f, q * 0.3f) else { val i = min(q * 0.05f, 14 * g); Rect(f.left + i, f.top + q, f.right - i, max(f.bottom, f.top + q + 170 * g)) }
                val r = if (calm) (if (isOpen || v > 0) open else s.button) else mix(s.button, open, v)
                transformOrigin = TransformOrigin(s.button.center.x / size.width, s.button.center.y / size.height); scaleX = bump.value; scaleY = bump.value
                clip = true; shape = Cut(r, if (calm && v > 0) 40 * g else mix(22 * g, 40 * g, v.coerceIn(0f, 1f))); alpha = if (calm && v > 0) v else 1f
            }.drawBehind { drawRect(Color.Black) }) {
                if (small && (isOpen || p.value > 0)) Card(s, hint) else if (isOpen || cells.isNotEmpty()) Box(Modifier.fillMaxSize().semantics { paneTitle = "Up next" }.graphicsLayer { translationY = pull.value + back * 90 * g; alpha = fade.value }.gestures(s)) {
                    Box(Modifier.graphicsLayer { translationX = 20 * g; translationY = s.top - 4 * g; alpha = ((p.value - 0.25f) / 0.5f).coerceIn(0f, 1f) }) {
                        Row(Modifier.width(with(density) { (s.w - 40 * g).toDp() }), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                            Words("Up next", round(34, 700), modifier = Modifier.weight(1f).semantics { heading() })
                            val any = music.queued.isNotEmpty()
                            if (!music.offline) androidx.compose.runtime.CompositionLocalProvider(LocalDensity provides Density(g, density.fontScale.coerceAtMost(1.2f))) {
                                Box(Modifier.graphicsLayer { alpha = if (any) 1f else 0.4f }.press(small = 0.94f, enabled = any) { Touch.tap(); deck.question = Question.Name(music.queued) }.background(Color.White.copy(alpha = 0.14f), CircleShape).height(36.dp).padding(horizontal = 14.dp), Alignment.Center) { Words("Save as Playlist", round(15, 600)) }
                            }
                        }
                    }
                    Box(Modifier.graphicsLayer { translationX = 20 * g; translationY = s.top + s.head; alpha = ((p.value - 0.25f) / 0.5f).coerceIn(0f, 1f) }.width(with(density) { (s.w - 40 * g).toDp() })) { Words(until, round(17, digits = true), grey, Modifier.height(until0)) }
                    Box(Modifier.offset(8.dp, with(density) { s.portTop.toDp() }).size(with(density) { s.full.width.toDp() }, with(density) { s.high.toDp() }).graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
                        drawContent()
                        val h = max(40 * g, size.height - pull.value - back * 90 * g)
                        drawRect(Brush.verticalGradient(0f to Color.Transparent, 4 * g / h to Color.Black, 1 - 34 * g / h to Color.Black, 1f to Color.Transparent, endY = h), blendMode = BlendMode.DstIn)
                    }.overscroll(effect).scrollable(scroll, Orientation.Vertical, effect, isOpen && lift == null)) {
                        for (x in old) key(x) { if (x is Cell) Song(x, s, large) else if (x is Disc) Cover(x, s) }
                        for (c in cells) key(c) { Song(c, s, large) }
                        for (d in discs) key(d) { Cover(d, s) }
                        if (heading != null) Tail(s, tail, large)
                    }
                }
            }
            if (flying && room.here && p.value < 1f) music.song?.album?.let { a ->
                Box(Modifier.graphicsLayer {
                    val d = discs.firstOrNull { it.part == Part.Now }; val c = cover(); val to = d?.let { Rect(Offset(20 * g, s.portTop + top(it) - offset + pull.value + back * 90 * g), Size(s.side, s.side)) } ?: c
                    val r = mix(c, to, p.value); val big = 300 * g; transformOrigin = TransformOrigin(0f, 0f); translationX = r.left; translationY = r.top; scaleX = r.width / big; scaleY = r.width / big
                }.size(300.dp).graphicsLayer { clip = true; val c = cover(); shape = RoundedCornerShape(coverCorner.toPx() * 300 * g / mix(c.width, s.side, p.value.coerceIn(0f, 1f))) }) { CoverArt(a, Modifier.fillMaxSize(), Art.LARGE, androidx.compose.ui.graphics.RectangleShape) }
            }
        }
    }

    @Composable private fun Card(s: Size0, hint: String) {
        val g = s.dp; val d = LocalDensity.current; val b = s.button
        Box(Modifier.fillMaxSize().pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(); val v = VelocityTracker(); var y = 0f
                while (true) { val x = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break; v.addPosition(x.uptimeMillis, x.position); y = x.position.y - down.position.y; if (y > 0) { x.consume(); snap(pull, y) }; if (!x.pressed) break }
                if (y > 50 * g || v.calculateVelocity().y > 500 * g) shut() else motion.launch { pull.animateTo(0f, spring(0.42f, 0.16f)) }
            }
        }) {
            Box(Modifier.graphicsLayer { val k = ease((p.value - 0.35f) / 0.6f); translationX = s.card.left + 28 * g + 14 * g * (1 - k); translationY = s.card.top + 28 * g + 22 * g * (1 - k); alpha = if (isOpen) k else fade.value * k }.width(with(d) { (s.card.width - 56 * g).toDp() })) {
                Words("Nothing queued", round(20, 700), modifier = Modifier.semantics { heading() })
                Words(hint, round(16), grey, Modifier.offset(y = with(d) { s.nothing.toDp() } + 6.dp), 6)
            }
            Box(Modifier.graphicsLayer { translationX = b.left - 2 * g; translationY = b.top - 2 * g }.size(48.dp).press("Close the queue", 0.86f) { shut() }, Alignment.Center) { Swap(if (isOpen) R.drawable.ic_close else R.drawable.ic_queue_music, 24.dp, Color.White) }
        }
    }

    private fun androidx.compose.ui.graphics.GraphicsLayerScope.look(x: Piece, g: Float, y: Float, strength: Float) {
        val e = x.rise.value; translationX = x.x.value + (1 - e) * (10 + 40 * x.far) * g; translationY = y + (1 - e) * (50 + 60 * x.far) * g + x.drift.value * g
        alpha = (x.show.value * e * strength).coerceIn(0f, 1f)
        val b = x.soft.value * 7 * g; renderEffect = if (b > 0.5f) BlurEffect(b, b, TileMode.Decal) else null
    }

    @Composable private fun Song(c: Cell, s: Size0, large: Boolean) {
        val g = s.dp; val q = c.song; val now = c.part == Part.Now; val timed = (c.part == Part.Next || c.part == Part.After) && !large; val d = LocalDensity.current; val stays = c.part == Part.Now || music.canPlay(q.track)
        val lit by animateFloatAsState(if (now || c.held != null) 1f else 0f, spring(0.3f), label = "card"); val down by animateFloatAsState(if (pressed == q.id) 0.6f else 1f, tween(120), label = "down")
        val high = with(d) { c.high.toDp() }; val wide = with(d) { s.wide.toDp() }; val `when` = if (timed || large && !now && c.part != Part.Played) time(base + (c.at * 1000).toLong()) else ""
        Box(Modifier.zIndex(if (c.held != null) 6f else if (now) 3f else 1f).layout { m, _ -> val x = m.measure(Constraints.fixed(s.wide.toInt(), c.high.toInt())); layout(0, 0) { x.place(0, 0) } }.graphicsLayer {
            val y = top(c); look(c, g, y - offset, if (now || c.held != null) 1f else under(y + c.high)); translationX += 4 * g - c.x.value
        }.clearAndSetSemantics {
            role = Role.Button; contentDescription = "${q.track.title}, ${q.artist}"
            stateDescription = listOf(when (c.part) { Part.Now -> "Now playing"; Part.Played -> "Played"; Part.Next -> "Up next"; Part.After -> if (music.radio == null) "Similar" else "From the radio" }, `when`).filter { it.isNotEmpty() }.joinToString(", ")
            onClick(if (now) "Play or pause" else "Play") { tapped(setOf(q.id)); true }
            fun act(n: String, f: () -> Unit) = CustomAccessibilityAction(n) { f(); true }
            fun step(by: Int) { val i = music.queue.indexOfFirst { it.id == q.id }; if (i >= 0 && i + by >= 0) music.move(setOf(q.id), i + by) }
            val put = if (music.offline) emptyList() else listOf(act("Add to Playlist") { deck.adding = listOf(q.track) })
            customActions = if (now) put else listOf(act("Play Next") { music.playNext(setOf(q.id)) }) + put + (if (c.part == Part.Next) listOf(act("Move Up") { step(-1) }, act("Move Down") { step(1) }) else emptyList()) + act("Remove") { music.remove(setOf(q.id)) }
        }) {
            Box(Modifier.align(Alignment.CenterEnd).padding(end = 22.dp).graphicsLayer { alpha = if (now) 0f else ((-c.x.value - 16 * g) / (44 * g)).coerceIn(0f, 1f) }) { Icon(R.drawable.ic_delete, 22.dp, grey) }
            Box(Modifier.fillMaxSize().graphicsLayer { translationX = c.x.value; alpha = down }.drawBehind {
                if (lit <= 0f) return@drawBehind
                val h = c.held; val r = CornerRadius(14 * g); val a = if (h?.first != false) r else CornerRadius.Zero; val b = if (h?.second != false) r else CornerRadius.Zero
                drawPath(Path().apply { addRoundRect(RoundRect(0f, 0f, size.width, size.height, a, a, b, b)) }, Color(0xFF262626), lit)
            }) {
                val room = 8 + if (now) 24 else if (timed) 84 else 0
                Box(Modifier.graphicsLayer { alpha = (if (stays) 1f else 0.45f) * if (dims(c.part)) mix(0.5f, 1f, c.glow.value) else 1f }.fillMaxSize()) {
                    val block = (s.one + s.other - g) / 2
                    Words(q.track.title, round(17, 600), modifier = Modifier.width(wide - 66.dp - room.dp).graphicsLayer { translationX = 66 * g; translationY = mix((s.plain - s.one) / 2, (if (now) s.two + 2 * g else s.two) / 2 - block, c.two.value) })
                    Words(q.artist, round(15), grey, Modifier.width(wide - 66.dp - room.dp).graphicsLayer { translationX = 66 * g; translationY = (if (now) s.two + 2 * g else s.two) / 2 - block + s.one - g; alpha = c.two.value.coerceIn(0f, 1f) })
                    if (timed) Words(`when`, round(15, digits = true, align = TextAlign.End), grey, Modifier.align(Alignment.CenterEnd).padding(end = 8.dp))
                    if (now) Box(Modifier.align(Alignment.CenterEnd).padding(end = 10.dp)) { Bars(Color.White, music.player.playing) }
                }
            }
        }
    }

    @Composable private fun Cover(d: Disc, s: Size0) {
        val g = s.dp; val now = d.part == Part.Now
        Box(Modifier.zIndex(if (d.held) 7f else if (now) 4f else 2f).layout { m, _ -> val x = m.measure(Constraints.fixed(s.side.toInt(), s.side.toInt())); layout(0, 0) { x.place(0, 0) } }.graphicsLayer {
            val y = top(d); val dim = if (dims(d.part)) mix(0.45f, 1f, d.glow.value) else 1f
            look(d, g, y - offset, dim * if (now || d.held) 1f else under(y + s.side + 5 * g)); translationX += 12 * g
            if (now && flying && p.value < 1f && room.here) alpha = 0f
        }.clearAndSetSemantics { }) { CoverArt(d.album, Modifier.fillMaxSize()) }
    }

    @Composable private fun Tail(s: Size0, high: Dp, large: Boolean) {
        val radio = music.radio; val g = s.dp; val spin = remember { Animatable(0f) }; val on by animateFloatAsState(if (music.goesOn) 1f else 0f, tween(180), label = "again"); val name = radio?.let { "${it.name} radio" } ?: "Then something similar"
        Row(Modifier.width(with(LocalDensity.current) { s.wide.toDp() }).height(high).graphicsLayer { val e = tailRise.value; translationX = 4 * g + (1 - e) * 20 * g; translationY = tailY.value - offset + (1 - e) * 70 * g; alpha = e.coerceIn(0f, 1f) * under(tailY.value + s.tail - 10 * g) }.padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (radio != null) Icon(R.drawable.ic_graphic_eq, 24.dp, grey, Modifier.padding(end = 0.dp))
            Words(name, round(17), grey, Modifier.weight(1f).padding(start = if (radio != null) 9.dp else 0.dp, end = 8.dp), if (large) 2 else 1)
            Box(Modifier.size(48.dp).graphicsLayer { alpha = on; rotationZ = spin.value }.press(if (radio == null) "Find something else similar" else "Pick other songs", 0.86f, enabled = music.goesOn) { if (!calm) motion.launch { spin.snapTo(-360f); spin.animateTo(0f, spring(0.6f, 0.1f)) }; Touch.tap(); music.refresh() }, Alignment.Center) { Icon(R.drawable.ic_refresh, 24.dp, grey) }
            Toggle(music.goesOn, name) { music.toggleFollowing() }
        }
    }

    private fun tapped(ids: Set<Long>) { val id = ids.first(); if (id == music.song?.id) { Touch.tap(); music.toggle() } else { Touch.tap(); music.jump(id) } }

    /** `at` is the row's place in the list. */
    private fun offer(ids: Set<Long>, part: Part) {
        val l = lines.filter { it.song.id in ids }; val first = l.firstOrNull() ?: return; val s = m; val y = s.portTop + (if (part == Part.Now) pinned(first.y) else first.y) - offset
        val go = if (part == Part.Now) emptyList() else listOf(Pick("Play Next", R.drawable.ic_playlist_play) { Touch.tap(); music.playNext(ids) })
        val put = deck.adding { l.map { it.song.track } }; val away = if (part == Part.Now) emptyList() else listOf(Pick("Remove", R.drawable.ic_delete) { Touch.tap(); music.remove(ids) })
        val all = go + (if (go.isEmpty()) put else deck.apart(put)) + deck.apart(away)
        if (all.isNotEmpty()) deck.menu = Menu(Rect(Offset(12 * s.dp, y), Size(s.wide, first.high)), { all })
    }

    private fun hit(x: Float, y: Float): Triple<Set<Long>, Part, Boolean>? {
        nowCell?.let { val t = top(it); if (y >= t && y < t + it.high) return Triple(setOf(it.song.id), Part.Now, false) }
        discs.firstOrNull { d -> !d.gone && d.part != Part.Now && top(d).let { y > it - 4 * m.dp && y < it + m.side + 4 * m.dp } && x > 6 * m.dp && x < 64 * m.dp }?.let { d -> runs.find { it.id == d.id }?.let { return Triple(it.songs.toSet(), it.part, true) } }
        return lines.firstOrNull { y >= it.y && y < it.y + it.high }?.let { Triple(setOf(it.song.id), it.part, false) }
    }

    private fun Modifier.gestures(s: Size0) = pointerInput(s) {
        val g = s.dp; val slop = viewConfiguration.touchSlop
        awaitEachGesture {
            val down = awaitFirstDown(false, PointerEventPass.Initial); if (!isOpen) return@awaitEachGesture
            val a = down.position; val inList = a.y > s.portTop && a.y < s.portTop + s.high; val busy = scroll.isScrollInProgress
            val h = if (inList && !busy) hit(a.x - 8 * g, a.y - s.portTop + offset) else null
            val on = h != null && heading?.let { t -> (a.y - s.portTop + offset).let { it < t || it > t + s.tail } || h.second == Part.Now } != false
            val speed = VelocityTracker(); var mode = 0; var start = Offset.Zero; val pieces: List<Piece> = if (!on || h == null) emptyList() else cells.filter { !it.gone && it.song.id in h.first } + runs.filter { it.songs.toSet() == h.first && (h.third || it.songs.size == 1) }.mapNotNull { r -> discs.find { it.id == r.id && !it.gone } }
            val far = min(90 * g, max(30 * g, a.x * 0.6f)); var armed = false; val still = h?.second == Part.Now; var creep: Job? = null; val began = down.uptimeMillis; var t = Offset.Zero; var held = Offset.Zero; var still0 = true
            while (true) {
                val left = 300 - (System.nanoTime() / 1_000_000 - began)
                val e = if (mode == 0 && on) withTimeoutOrNull(max(1, left)) { awaitPointerEvent(PointerEventPass.Initial) } else awaitPointerEvent(PointerEventPass.Initial)
                if (e == null) {
                    pressed = -1
                    if (h!!.second != Part.Next) { mode = 6; Touch.lift(); offer(h.first, h.second); continue }
                    val first = lines.firstOrNull { it.song.id in h!!.first } ?: break; val songs = music.queue.filter { it.id in h!!.first }; val at = music.queue.indexOfFirst { it.id in h!!.first }
                    if (songs.isEmpty() || at < 0) break
                    mode = 4; held = t; Touch.lift(); finger = a.y + t.y - s.portTop
                    lift = pick(h!!.first, songs, music.queue.filter { it.id !in h.first }, h.third, a.y - s.portTop + offset - first.y, at); plan(); place(true, 0.3f)
                    creep = motion.launch { while (isActive && lift != null) { withFrameNanos { }; val hi = 90 * g - finger; val lo = finger - (s.high - 70 * g); val by = if (hi > 0) -min(hi, 60 * g) / 9 else if (lo > 0) min(lo, 60 * g) / 9 else 0f; if (by != 0f) { offset = (offset + by).coerceIn(0f, most); drag() } } }
                    continue
                }
                val x = e.changes.firstOrNull { it.id == down.id } ?: break
                speed.addPosition(x.uptimeMillis, x.position); t = x.position - a
                if (mode == 0) {
                    if (on && x.pressed && x.uptimeMillis - began > 50) pressed = h!!.first.first()
                    if (t.getDistance() > slop) {
                        pressed = -1; start = t
                        mode = if (t.x < 0 && abs(t.x) > abs(t.y) * 1.2f && on) 1 else if (t.y > abs(t.x) && (offset <= 0.5f || !inList)) 2 else 3
                    } else if (!x.pressed) { pressed = -1; if (on) { x.consume(); tapped(if (h!!.third) h.first.take(1).toSet() else h.first) }; break }
                }
                if (mode == 3) break
                val d = t - start
                if (mode != 0) x.consume()
                when (mode) {
                    1 -> { val v = min(0f, if (still) d.x * 0.2f else d.x); for (o in pieces) snap(o.x, v); if (!still && (v < -far) != armed) { armed = !armed; Touch.armed(armed) } }
                    2 -> snap(pull, max(0f, d.y))
                    4 -> { if ((t - held).getDistance() > 8 * g) still0 = false; finger = x.position.y - s.portTop; drag() }
                }
                if (!x.pressed) {
                    val v = speed.calculateVelocity()
                    when (mode) {
                        1 -> if (!still && (d.x < -far || v.x < -700 * g && d.x < -20 * g)) { for ((i, o) in pieces.withIndex()) motion.launch { wait(0.014f * min(i, 12)); o.x.animateTo(-s.w, spring(0.34f), v.x) }; motion.launch { wait(0.12f); music.remove(h!!.first) } } else for (o in pieces) motion.launch { o.x.animateTo(0f, spring(0.42f)) }
                        2 -> if (d.y > 110 * g || v.y > 900 * g) shut() else motion.launch { pull.animateTo(0f, spring(0.46f, 0.16f)) }
                        4 -> { creep?.cancel(); drop(true); if (still0) offer(h!!.first, Part.Next) }
                    }
                    mode = 5; break
                }
            }
            pressed = -1; creep?.cancel(); if (mode == 4) drop(false) else if (mode == 1) for (o in pieces) motion.launch { o.x.animateTo(0f, spring(0.42f)) }
        }
    }
}

@Composable fun Toggle(on: Boolean, name: String, modifier: Modifier = Modifier, change: () -> Unit) {
    val v by animateFloatAsState(if (on) 1f else 0f, spring(0.3f, 0.15f), label = "switch")
    Box(modifier.size(56.dp, 48.dp).press(small = 0.94f, role = Role.Switch) { Touch.switch(!on); change() }.semantics { contentDescription = name; toggleableState = ToggleableState(on) }.drawBehind {
        val w = 52.dp.toPx(); val h = 32.dp.toPx(); val o = Offset((size.width - w) / 2, (size.height - h) / 2); val k = v.coerceIn(0f, 1f)
        drawRoundRect(androidx.compose.ui.graphics.lerp(Color(0xFF48484A), Color.White, k), o, Size(w, h), CornerRadius(h / 2))
        drawCircle(androidx.compose.ui.graphics.lerp(Color(0xFFD0D0D2), Color.Black, k), mix(9.dp.toPx(), 12.dp.toPx(), k), Offset(o.x + mix(16.dp.toPx(), w - 16.dp.toPx(), v), size.height / 2))
    })
}

@Composable fun QueueView(r: Room, q: Queue, top: Dp, low: Dp, cover: () -> Rect) = q.View(top, low, cover)
