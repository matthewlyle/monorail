package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationScope
import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.DecayAnimationSpec
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateTo
import androidx.compose.animation.core.calculateTargetValue
import androidx.compose.animation.core.tween
import androidx.compose.animation.rememberSplineBasedDecay
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.ScrollableDefaults
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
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
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** One album in its cover's colours. One number, from closed to open, places everything, and your finger, the back swipe and the springs all move it. */
class Room(r: Record, private val page: Page?, private val deck: Deck) {
    var record by mutableStateOf(r); private set
    var tracks by mutableStateOf<List<Track>>(emptyList()); private set
    /** The album whose colours fill Room. In a playlist they change with the song, and the picture stays. */
    var face by mutableStateOf<Album?>(null); private set
    var pick by mutableIntStateOf(0); private set
    /** Where the song starts, when it was left partway. */
    val from get() = if (pick == record.start) record.from else 0.0
    val here get() = music.song?.record == record
    val tone get() = music.colours(face)
    var added by mutableStateOf<Int?>(null); private set
    val queue = Queue(this, deck.motion)

    val open = Animatable(0f)
    val settled by derivedStateOf { open.value > 0.999f }
    val pullX = Animatable(0f); val pullY = Animatable(0f); val lean = Animatable(0f); val plain = Animatable(1f)
    var leanLeft = true; var leanY = 0.5f
    var origin by mutableStateOf<Rect?>(null); private set
    var round = false; private set
    private var fromBar = false
    var leaving = false; private set

    val list = LazyListState()
    val words = Animatable(1f)
    var front by mutableStateOf<Shown?>(null); private set
    var coming by mutableStateOf<Shown?>(null); private set
    /** The next song in a playlist brings only its colours. */
    var stays by mutableStateOf(false); private set
    /** The next picture fades in where it is, and doesn't slide. */
    var fades by mutableStateOf(calm); private set
    /** Its picture is the cover of what's playing, so the queue can take it. */
    val showsSong get() = front?.picture?.singleOrNull()?.id.let { it != null && it == music.song?.album?.id }
    var way by mutableIntStateOf(0); private set
    /** From 0, this cover, to 1, the next one. The colours take a little longer. */
    val slide = Animatable(0f); val sweep = Animatable(0f); val rub = Animatable(0f)
    var travel = 1f

    init { read(); front = face?.let { Shown(it, music.picture(record, it)) } }

    private fun read() {
        tracks = music.songs(record)
        val s = music.song
        pick = if (here) place(s!!) else record.start.coerceIn(0, max(0, tracks.size - 1))
        face = if (here) s!!.album else tracks.getOrNull(pick)?.let { music.byID[it.album] } ?: record.albums.firstOrNull()?.let(music.byID::get)
    }

    /** Liked Songs can change while it plays, so there a song is found by name. */
    private fun place(s: Queued) = if (record.isLiked) tracks.indexOfFirst { it.id == s.track.id } else music.row(s, tracks)
    fun play(i: Int, from: Double = 0.0) {
        val t = tracks.getOrNull(max(0, i)) ?: return
        // The server finds a song by its place, so changes to the places are saved first.
        if (music.isEditing) { deck.motion.launch { music.edited(); val n = tracks.indexOfFirst { it.id == t.id }; if (n >= 0) play(n, from) }; return }
        if (!record.isLiked) return music.begin(record, i, from)
        val at = music.songs(record).indexOfFirst { it.id == t.id }
        if (at >= 0) music.begin(record, at, from) else { music.play(t); showPlaying() }
    }

    /** Taking songs out and dragging them, in a playlist of yours. */
    var sorting by mutableStateOf(false); private set
    fun sort(on: Boolean) {
        if (on == sorting) return
        Touch.tap()
        sorting = on
        held = null
        // More songs fit with the cover small.
        if (on) deck.motion.launch { if (list.firstVisibleItemIndex == 0 && list.canScrollForward) list.animateScrollBy(travel - list.firstVisibleItemScrollOffset, spring(0.36f)) }
    }
    /** The same song can be in a playlist twice. */
    val keys by derivedStateOf { val n = HashMap<String, Int>(); tracks.map { t -> val k = n.merge(t.id, 1, Int::plus); "${t.id} $k" } }
    var held by mutableStateOf<Held?>(null)

    /** It's done on screen first. If Plex says no, it goes back. */
    fun remove(t: Track, at: Int) {
        val i = if (tracks.getOrNull(at)?.id == t.id) at else tracks.indexOfFirst { it.id == t.id }
        if (i < 0) return
        Touch.tap()
        // The last one takes the playlist with it, so the page closes once Plex has done it.
        if (tracks.size > 1) {
            tracks = tracks.filterIndexed { k, _ -> k != i }
            pick = if (pick == i && here) -1 else if (pick > i || pick == tracks.size) pick - 1 else pick
        }
        music.remove(t, i, record)
    }
    /** Moves it on screen. Plex hears about it when you let go. */
    fun shift(i: Int, to: Int) {
        val first = list.firstVisibleItemIndex; val by = list.firstVisibleItemScrollOffset
        tracks = tracks.toMutableList().apply { add(to, removeAt(i)) }
        if (pick == i) pick = to else if (pick >= 0) { if (i < pick) pick--; if (to <= pick) pick++ }
        // Otherwise the list follows the song that was at the top.
        list.requestScrollToItem(first, by)
    }
    fun changed(id: String?, settled: Boolean) {
        if (record.isAlbum || record.isLiked || leaving || id != null && id != record.id) return
        if (music.playlist(record) == null) { fromBar = false; return leave() }
        if (!settled || held != null) return
        front?.let { f -> val p = music.picture(record, f.album); if (p != (coming ?: f).picture) change(Shown((coming ?: f).album, p), 1, true) }
        val new = music.songs(record)
        if (new.map { it.id } == tracks.map { it.id }) return
        tracks = new
        pick = if (here) place(music.song!!) else pick.coerceIn(0, max(0, new.size - 1))
    }

    /** The one cover Room's picture grows out of, in the bar or in search, or shrinks back into. It's over the picture meanwhile. */
    var worn by mutableStateOf<Album?>(null); private set
    private fun wear(a: Album?) { worn = a?.takeIf { !calm && front?.picture != listOf(it) } }
    fun enter(spot: String?) {
        fromBar = spot == Spots.BAR
        origin = Spots.of(spot)
        wear(if (fromBar) music.song?.album else if (page == null) front?.picture?.first() else null)
        deck.away = spot
        deck.motion.launch {
            open.animateTo(1f, spring(0.42f))
            for (by in listOf(1, -1)) beside(by)?.let { r -> r.albums.firstOrNull()?.let(music.byID::get)?.let { a -> val p = music.picture(r, a); music.art.halo(p, music.colours(p[0]).key) } }
        }
    }

    /** `plain` fades it out where it is, for a page that's opening behind it. */
    fun leave(plain: Boolean = false) {
        if (leaving) return
        leaving = true
        Touch.soft()
        deck.motion.launch {
            if (plain) { this@Room.plain.animateTo(0f, tween(200)); return@launch gone() }
            val s = if (fromBar && here) Spots.BAR else page?.takeIf { it === deck.page }?.reveal(record) ?: if (here) Spots.BAR else null
            deck.slim = deck.slim && s != Spots.BAR
            deck.away = s
            wear(if (s == Spots.BAR) music.song?.album else null)
            withFrameNanos { }
            val at = Spots.of(s) ?: run { withFrameNanos { }; Spots.of(s) }
            val k = if (calm) 1f else 1 - 0.07f * open.value; val w = LocalSize.width / 2f; val h = LocalSize.height / 2f
            origin = at?.let { Rect(Offset(w + (it.left - w) / k, h + (it.top - h) / k), it.size) }
            val quick = spring<Float>(if (calm) 0.16f else 0.38f, still = 0.001f)
            launch { pullX.animateTo(0f, spring(0.34f)) }; launch { pullY.animateTo(0f, spring(0.34f)) }; launch { lean.animateTo(0f, spring(0.34f)) }
            open.animateTo(0f, quick)
            gone()
        }
    }
    private fun gone() { deck.away = null; deck.room = null }

    fun lean(p: Float, left: Boolean, y: Float) { leanLeft = left; leanY = (y / LocalSize.height).coerceIn(0f, 1f); deck.motion.launch(start = CoroutineStart.UNDISPATCHED) { lean.snapTo(p) } }
    fun unlean() { deck.motion.launch { lean.animateTo(0f, spring(0.3f)) } }
    fun pull(x: Float, y: Float) { deck.motion.launch(start = CoroutineStart.UNDISPATCHED) { pullX.snapTo(x); pullY.snapTo(max(0f, y)) } }
    fun unpull() { deck.motion.launch { launch { pullX.animateTo(0f, spring(0.4f, 0.1f)) }; pullY.animateTo(0f, spring(0.4f, 0.1f)) } }

    fun beside(by: Int) = page?.beside(record, by)
    var comingTo: Record? = null; private set

    fun drag(x: Float, width: Float) {
        val d = if (x < 0) 1 else -1
        if (d != way || coming == null && comingTo == null) {
            coming = null; way = d; comingTo = beside(d)
            val r = comingTo
            val a = r?.let { music.song?.takeIf { s -> s.record == r }?.album ?: music.songs(r).getOrNull(r.start)?.let { t -> music.byID[t.album] } ?: music.byID[r.albums.firstOrNull()] }
            stays = false; fades = calm
            if (a == null) comingTo = null else coming = Shown(a, music.picture(r!!, a))
        }
        deck.motion.launch(start = CoroutineStart.UNDISPATCHED) { if (coming == null) rub.snapTo(x * 0.25f) else { rub.snapTo(0f); min(1f, abs(x) / width).let { slide.snapTo(it); sweep.snapTo(it) } } }
    }
    fun drop(x: Float, v: Float, width: Float) {
        val r = comingTo; val d = if (x < 0) 1 else -1
        val far = abs(x + v * 0.15f) > width * 0.4f && (v == 0f || (v < 0) == (d == 1) || abs(v) < 200)
        if (r != null && coming != null && far) { Touch.tap(); finish(true, abs(v) / width); go(r, d, true) } else if (coming != null) finish(false) else deck.motion.launch { rub.animateTo(0f, spring(0.4f, 0.1f)) }
        comingTo = null
    }

    private var moving: Job? = null
    private fun finish(on: Boolean, speed: Float = 0f) {
        moving = deck.motion.launch {
            launch { slide.animateTo(if (on) 1f else 0f, spring(0.34f), if (on) speed else 0f) }
            sweep.animateTo(if (on) 1f else 0f, tween(if (calm) 160 else if (on) 550 else 300, easing = CubicBezierEasing(0f, 0f, 0.58f, 1f)))
            settle(on)
        }
    }
    private suspend fun settle(on: Boolean) { if (on && coming != null) front = coming; coming = null; stays = false; fades = calm; way = 0; slide.snapTo(0f); sweep.snapTo(0f) }

    private fun change(to: Shown, d: Int, fade: Boolean = false) {
        if (to == (coming ?: front)) return
        moving?.cancel()
        if (coming != null) front = coming
        stays = to.picture == front?.picture; fades = calm || fade
        coming = to; way = d
        moving = deck.motion.launch(start = CoroutineStart.UNDISPATCHED) {
            slide.snapTo(0f); sweep.snapTo(0f)
            launch { slide.animateTo(1f, spring(0.34f)) }
            sweep.animateTo(1f, tween(if (calm) 160 else 550, easing = CubicBezierEasing(0f, 0f, 0.58f, 1f)))
            settle(true)
        }
    }

    private fun go(to: Record, d: Int, brought: Boolean = false) {
        val y = if (list.firstVisibleItemIndex > 0) travel else min(list.firstVisibleItemScrollOffset.toFloat(), travel)
        record = to
        sorting = false
        read()
        if (!brought) face?.let { change(Shown(it, music.picture(record, it)), d) }
        fromBar = fromBar && here
        list.requestScrollToItem(0, y.toInt())
        deck.away = null
        deck.motion.launch { words.snapTo(0f); words.animateTo(1f, tween(220)) }
    }

    fun follow(was: Record?) {
        val s = music.song ?: return; val d = if (music.player.forward) 1 else -1
        if (s.record == record) { pick = place(s); if (s.album.id != face?.id) { face = s.album; change(Shown(s.album, music.picture(record, s.album)), d) } } else if (was == record) go(s.record, d)
    }
    fun showPlaying() { music.song?.record?.let { fromBar = true; go(it, 1) } }

    private var counting: Job? = null
    fun added(n: Int) { queue.landed(); added = n; counting?.cancel(); counting = deck.motion.launch { delay(1100); added = null } }

    companion object { var LocalSize = IntSize(1, 1) }
}

/** A picture and the album whose colours are behind it. */
data class Shown(val album: Album, val picture: List<Album>)

/** A song being dragged. `y` is where it's under your finger, from the top of the first song. */
class Held(key: String, val track: Track, val from: Int, y: Float) { var key by mutableStateOf(key); var y by mutableFloatStateOf(y); var let by mutableStateOf(false) }

/** Where things are in Room, in pixels. */
class Plan(val w: Float, val h: Float, val top: Float, val title: Float, val line: Float, val large: Boolean, val row: Float, val foot: Float, val dp: Float) {
    val big = (w * if (large) 0.5f else 0.68f).roundToInt().toFloat()
    val head = top + big + 16 * dp + title + 12 * dp + line
    private val small = title * 0.62f + line * 0.75f
    val travel = head - top - if (large) max(78 * dp, small + 18 * dp) else 78 * dp

    class At(val cover: Rect, val name: Offset, val nameScale: Float, val who: Offset, val whoScale: Float)
    /** Where the cover and words are once the songs have been scrolled this far, from 0 to 1. */
    fun at(t: Float): At {
        val u = (t / 0.7f).coerceIn(0f, 1f); val side = mix(big, 60 * dp, u); val k = mix(1f, 0.62f, u); val s = mix(1f, 0.83f, u)
        // The words stay under the cover while it shrinks, then step round its corner.
        val x = mix(20 * dp, 94 * dp, ease((t - 0.66f) / 0.2f))
        val y = mix(top + side + (16 - 6 * u) * dp, top + ((60 * dp - small) / 2).let { if (large) max(0f, it) else it }, ease((t - 0.8f) / 0.2f))
        return At(Rect(Offset(mix((w - big) / 2, 20 * dp, u), top), Size(side, side)), Offset(x, y), k, Offset(x, y + title * k + 3 * dp * (1 - u)), s)
    }
}

/** It stops with the cover big or small, never in between. */
private class Snap(val y: () -> Float, val travel: () -> Float, val usual: FlingBehavior, val decay: DecayAnimationSpec<Float>) : FlingBehavior {
    override suspend fun ScrollScope.performFling(initialVelocity: Float): Float {
        val t = travel(); val from = y(); val end = decay.calculateTargetValue(from, initialVelocity)
        suspend fun snap(v: Float) { val to = if (abs(v) < 60) (if (y() > t / 2) t else 0f) else if (v > 0) t else 0f; var was = y(); AnimationState(was, v).animateTo(to, spring(0.36f)) { scrollBy(value - was); was = value } }
        if (from >= t && end >= t) { val left = with(usual) { performFling(initialVelocity) }; return left }
        if (from < t && end > t) return with(usual) { performFling(initialVelocity) }
        snap(initialVelocity)
        return 0f
    }
}

@Composable fun RoomView(r: Room, top: Dp, foot: Dp) {
    val density = LocalDensity.current; val window = LocalWindowInfo.current.containerSize; Room.LocalSize = window
    val dp = density.density; val large = Type.isLarge; val measure = rememberTextMeasurer(); val w = window.width.toFloat(); val h = window.height.toFloat()
    val c = r.tone; val head = round(28, 700); val low = (foot - 24.dp).coerceAtLeast(0.dp)
    val row = if (!r.record.isAlbum) 18.dp + Type.tall(22, 17) + Type.tall(20, 15) else if (large) 14.dp + Type.tall(21, 17) * 2 else Type.tall(46, 17); val high = Controls.high(); val line = Type.tall(24, 18)
    val rec = if (r.record.isLiked) r.record else music.now(r.record); val mine = music.mayEdit(r.record)
    val two = remember(r.record, rec.title, density, w) { measure.measure(rec.title, head, maxLines = 2, constraints = Constraints(maxWidth = (w - 40 * dp).toInt()), density = density) }
    val g = remember(two, density, window, top, row) { with(density) { Plan(w, h, max(top.toPx(), 20 * dp) + 10 * dp, two.size.height.toFloat(), line.toPx(), large, row.toPx(), (high + low).toPx(), dp) } }
    r.travel = g.travel
    fun y() = if (r.list.firstVisibleItemIndex > 0) max(g.travel, g.head) else r.list.firstVisibleItemScrollOffset.toFloat()
    fun now() = (y() / g.travel).coerceIn(0f, 1f)
    fun place() = g.at(now())
    val day = if (r.record.isAlbum) r.face?.released else null; var more by remember(r.record) { mutableFloatStateOf(0f) }
    val rows = r.tracks.size * g.row + if (day != null) more else 0f; val space = h - g.head - g.foot - 27 * dp; val long = rows > space
    val motion = rememberMotion(); val sorts by animateFloatAsState(if (r.sorting) 1f else 0f, spring(0.3f), label = "sorts")
    LaunchedEffect(mine) { if (!mine) r.sort(false) }
    DisposableEffect(r.sorting, g) { deck.low = if (r.sorting) ((h - g.foot) / dp - 56).dp else null; onDispose { deck.low = null } }

    var was by remember { mutableStateOf(music.song?.record) }
    LaunchedEffect(music.song?.id) { r.follow(was); was = music.song?.record }
    LaunchedEffect(r.queue.key) { r.queue.changed() }
    val rest by animateFloatAsState(if (r.here && !music.player.playing) 1f else 0f, spring(0.5f, 0.1f), label = "rest")
    val spread = remember { Animatable(0f) }; val keepAt = remember { arrayOf(Offset.Zero) }

    fun near() = if (r.origin == null || calm) 1f else ((r.open.value - 0.3f) / 0.55f).coerceIn(0f, 1f)
    fun words() = near() * r.words.value
    /** Holding an album's cover offers what holding it anywhere else does. */
    fun offer() { val at = coverRect(r, place(), rest); val a = r.face ?: return; deck.menu = Menu(at, { deck.picks(r.record, play = { music.start(r.record) }) { deck.add(listOf(r.record to null), it, at) } }, Lists.tile(a)) }
    val sort = remember(r, g) { Sorting(r, g, motion) { min(y(), 99_999f).let { if (r.list.firstVisibleItemIndex > 0) g.head + (r.list.firstVisibleItemIndex - 1) * g.row + r.list.firstVisibleItemScrollOffset else it } } }
    val rest0 = Modifier.graphicsLayer { alpha = words() }
    val foot0 = Modifier.graphicsLayer { alpha = near() }

    Box(Modifier.fillMaxSize().semantics { paneTitle = rec.title }
        .pointerInput(r, g, long) {
            awaitEachGesture {
                val down = awaitFirstDown(false, PointerEventPass.Initial); val at = down.position; val up = h - at.y - low.toPx(); val extra = max(0f, g.foot - low.toPx() - 188 * dp)
                if (r.queue.isOpen || r.sorting || r.leaving || r.open.value < 0.6f || up > 90 * dp && up < 152 * dp + extra) return@awaitEachGesture
                val p = place(); var mode = 0; var start = Offset.Zero; val speed = VelocityTracker(); val began = y() <= 4 || at.y < max(p.cover.bottom, p.who.y + g.line) + 10 * dp
                val holds = r.record.isAlbum && p.cover.contains(at)
                while (true) {
                    val left = viewConfiguration.longPressTimeoutMillis - (System.nanoTime() / 1_000_000 - down.uptimeMillis)
                    val e = if (holds && mode == 0) withTimeoutOrNull(max(1, left)) { awaitPointerEvent(PointerEventPass.Initial) } else awaitPointerEvent(PointerEventPass.Initial)
                    if (e == null) { mode = 5; Touch.lift(); offer(); continue }
                    val x = e.changes.firstOrNull { it.id == down.id } ?: break
                    if (e.changes.count { it.pressed } > 1 && mode == 0) break
                    speed.addPosition(x.uptimeMillis, x.position)
                    val t = x.position - at
                    if (mode == 0 && t.getDistance() > viewConfiguration.touchSlop) {
                        mode = if (abs(t.x) > abs(t.y) * 1.2f && at.x > 24 * dp && at.x < w - 24 * dp && p.cover.inflate(20 * dp).contains(at)) 1 else if (t.y > abs(t.x) && began && (y() <= 4 || at.y < p.cover.bottom + 40 * dp)) 2 else 3
                        start = t
                    }
                    if (mode == 3) break
                    val d = t - start
                    if (mode != 0) { x.consume(); if (mode == 1) r.drag(d.x, w) else if (mode == 2 && !calm) r.pull(d.x, d.y) }
                    if (!x.pressed) {
                        val v = speed.calculateVelocity()
                        if (mode == 1) r.drop(d.x, v.x, w) else if (mode == 2) { if (v.y > 300 * dp || d.y > 60 * dp && v.y > -60 * dp) r.leave() else r.unpull() }
                        break
                    }
                }
            }
        }
        .graphicsLayer {
            val y = r.pullY.value; val b = r.lean.value; val k = (1 - 0.16f * min(1f, y / (400 * dp))) * (1 - 0.12f * b)
            scaleX = k; scaleY = k; translationX = r.pullX.value * 0.35f + (if (r.leanLeft) 1 else -1) * b * 14 * dp; translationY = y * 0.7f + (r.leanY - 0.5f) * b * 40 * dp
            alpha = r.plain.value * if (calm || r.origin == null) r.open.value.coerceIn(0f, 1f) else 1f
            if (r.origin == null && !calm) translationY += (1 - r.open.value) * h * 0.14f
        }
        .graphicsLayer {
            val p = r.open.value; val o = r.origin; val moved = r.pullY.value > 0 || r.lean.value > 0
            if (o != null && !calm && p < 1f) { clip = true; shape = Cut(mix(o, Rect(0f, 0f, w, h), p.coerceAtLeast(0f)), mix(6 * dp, 40 * dp, p.coerceAtLeast(0f))) } else if (moved || o == null && p < 1f) { clip = true; shape = RoundedCornerShape((44 * min(1f, r.pullY.value / 40 + r.lean.value * 8 + (1 - p) * 4)).dp) }
        }
        .graphicsLayer {
            // Everything is drawn around the cover, which starts and ends exactly over the one in the page.
            val o = r.origin ?: return@graphicsLayer; if (calm) return@graphicsLayer
            val a = place().cover; val p = r.open.value; val k = o.width / a.width
            transformOrigin = TransformOrigin(0f, 0f); val s = mix(k, 1f, p); scaleX = s; scaleY = s; translationX = mix(o.left - a.left * k, 0f, p); translationY = mix(o.top - a.top * k, 0f, p)
        }) {
        Box(Modifier.fillMaxSize().graphicsLayer { if (r.origin != null && !calm) alpha = ease(r.open.value / 0.4f) }) { Washes(r, spread, keepAt) }
        val state = r.list; val usual = ScrollableDefaults.flingBehavior(); val decay = rememberSplineBasedDecay<Float>()
        val snap = remember(usual, g) { Snap({ y() }, { g.travel }, usual, decay) }
        val apart = music.downloads.state(r.record).state == Keep.None; val hides = if (r.queue.isOpen) Modifier.clearAndSetSemantics { } else Modifier
        LazyColumn(rest0.then(hides).fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
            drawContent()
            val p = place(); val a = max(p.cover.bottom, p.who.y + g.line * p.whoScale) + 8 * dp
            drawRect(Brush.verticalGradient(listOf(Color.Transparent, Color.Black), a, a + 22 * dp), Offset.Zero, Size(size.width, a + 22 * dp), blendMode = BlendMode.DstIn)
            val z = h - g.foot - 17 * dp
            drawRect(Brush.verticalGradient(listOf(Color.Black, Color.Transparent), z - 35 * dp, z), Offset(0f, z - 35 * dp), Size(size.width, h - z + 35 * dp), blendMode = BlendMode.DstIn)
        }, state, PaddingValues(bottom = with(density) { (if (!long) 0f else max(g.foot + 27 * dp, h + g.travel - g.head - rows)).toDp() }), flingBehavior = snap, userScrollEnabled = long && !r.queue.isOpen) {
            item { Spacer(Modifier.height(with(density) { g.head.toDp() })) }
            itemsIndexed(r.tracks, { i, _ -> r.keys[i] }, { _, _ -> 0 }) { i, t -> Song(r, t, i, c, row, apart, large, { sorts }, sort, if (r.record.isAlbum || r.record.isLiked || r.held?.key == r.keys[i]) Modifier else Modifier.animateItem(null, if (calm) null else spring(0.32f, 0f, IntOffset(1, 1)), if (calm) null else tween(140))) { deck.add(listOf((if (r.record.isLiked && !music.isLiked(t)) music.byID[t.album]?.record() ?: r.record else r.record) to t), it, coverRect(r, place(), rest)) } }
            // The songs' fade starts above where they stop, so this stops higher.
            if (day != null) item(contentType = 1) { Words(day, round(15), c.dim, Modifier.onSizeChanged { more = it.height.toFloat() }.padding(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 26.dp)) }
        }
        Box(Modifier.graphicsLayer { alpha = if (r.queue.flying && r.here) 0f else 1f }) {
            for (n in 0..1) (if (n == 0) r.front else r.coming.takeIf { !r.stays })?.let { a ->
                Box(Modifier.graphicsLayer {
                    val p = place().cover; val k = p.width / g.big; val s = k * mix(1f, 0.94f, rest * r.open.value.coerceIn(0f, 1f))
                    translationX = p.center.x - g.big / 2 + if (r.fades || r.stays) r.rub.value else (if (n == 0) -r.way * r.slide.value * w + r.rub.value else r.way * (1 - r.slide.value) * w); translationY = p.center.y - g.big / 2; scaleX = s; scaleY = s
                    if (r.fades && n == 1) alpha = r.slide.value
                }) { Slab(a, with(density) { g.big.toDp() }, { rest }, { 6 * dp / max(0.05f, place().cover.width / g.big) }, { if (n == 0) spread.value else 0f }, { r.open.value }, r.worn.takeIf { !r.settled }) }
            }
        }
        val year = if (r.record.isAlbum) r.face?.year?.takeIf { it > 0 } else null; val who = (r.record.artist ?: if (r.record.isLiked) Say.songs(music.liked?.count ?: 0) else rec.line) + (year?.let { "$DOT$it" } ?: "")
        val keep = @Composable {
            if (music.mayDownload || music.downloads.state(r.record).state != Keep.None) KeepButton(r.record, c, { ease((now() - 0.55f) / 0.45f) }, Modifier.layout { m, _ ->
                val p = place(); val go = ease((now() - 0.55f) / 0.45f); val x = m.measure(Constraints()); keepAt[0] = Offset(w - 20 * dp - (if (mine) 42 * dp else 0f) - x.width / 2, mix(p.who.y + 5 * dp + g.line / 2, g.top + 30 * dp, go))
                layout(0, 0) { x.placeWithLayer((keepAt[0].x - x.width / 2).roundToInt(), (keepAt[0].y - x.height / 2).roundToInt()) { alpha = words() * (1 - sorts) } }
            }.then(if (r.sorting) Modifier.clearAndSetSemantics { } else Modifier)) { if (!calm) motion.launch { spread.snapTo(0f); spread.animateTo(1f, tween(1100, easing = CubicBezierEasing(0.2f, 0.6f, 0.3f, 1f))); spread.snapTo(0f) } }
        }
        Words(rec.title, head, c.ink, hides.layout { m, _ ->
            val p = place(); val go = ease((now() - 0.55f) / 0.45f); val wide = if (go > 0) min(w - 40 * dp, (mix(w - 20 * dp, w - (if (mine) mix(118f, 92f, sorts) else 76f) * dp, go) - p.name.x) / p.nameScale) else w - 40 * dp
            val x = m.measure(Constraints.fixedWidth(wide.toInt())); layout(0, 0) { x.placeWithLayer(0, 0) { transformOrigin = TransformOrigin(0f, 0f); translationX = p.name.x; translationY = p.name.y; scaleX = p.nameScale; scaleY = p.nameScale; alpha = words() } }
        }.semantics {
            heading()
            customActions = (if (r.record.isAlbum) listOf(CustomAccessibilityAction(Say.more) { offer(); true }) else emptyList()) + listOf(Say.nextAlbum to 1, Say.previousAlbum to -1).map { (n, d) -> CustomAccessibilityAction(n) { r.beside(d)?.let { r.drag(-d * 1f, w); r.drop(-d * w, 0f, w); true } ?: false } }
        }, if (two.lineCount > 1) 2 else 1)
        Box(hides.layout { m, _ ->
            val p = place(); val x = m.measure(Constraints(maxWidth = ((w - 30 * dp - mix(150 * dp, 46 * dp, ease((now() - 0.55f) / 0.45f)) - (if (mine) 42 * dp else 0f) - p.who.x) / p.whoScale).toInt().coerceAtLeast(0)))
            layout(0, 0) { x.placeWithLayer(0, 0) { transformOrigin = TransformOrigin(0f, 0f); translationX = p.who.x; translationY = p.who.y - 8 * dp * p.whoScale; scaleX = p.whoScale; scaleY = p.whoScale; alpha = words() } }
        }.press(enabled = r.record.artist != null, hint = Say.openArtist) { r.record.artist?.let(deck::openArtist) }.padding(vertical = 8.dp)) { Words(who, round(18), c.dim, Modifier.height(line)) }
        androidx.compose.runtime.key(r.record) { Box(hides) { keep() } }
        if (mine) Box(hides.layout { m, _ ->
            val p = place(); val x = m.measure(Constraints()); layout(0, 0) { x.placeWithLayer((w - 20 * dp - x.width + 6 * dp * (1 - sorts)).roundToInt(), (mix(p.who.y + 5 * dp + g.line / 2, g.top + 30 * dp, ease((now() - 0.55f) / 0.45f)) - x.height / 2).roundToInt()) { alpha = words() } }
        }) { Dots(r, c) }
        Box(rest0.then(hides).offset { IntOffset(((w - 200 * dp) / 2).toInt(), (g.top - 40 * dp).toInt()) }.size(200.dp, 38.dp).press(Say.close, 1f) { r.leave() }, Alignment.BottomCenter) { Box(Modifier.padding(bottom = 10.dp).size(36.dp, 5.dp).background(c.ink.copy(alpha = 0.35f), CircleShape)) }

        val under = @Composable { Box(foot0) { QueueView(r, r.queue, top, low) { coverRect(r, place(), rest) } } }
        val over = @Composable { Box(foot0.align(Alignment.BottomCenter)) { Controls(r, low) } }
        // The card covers the controls. The whole list goes behind them.
        if (r.queue.small) { over(); under() } else { under(); over() }
    }
}

/** What you can do with a playlist of yours. While you're changing its songs, it's how you finish. */
@Composable private fun Dots(r: Room, c: Colours) {
    val real = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(real.density, real.fontScale.coerceAtMost(1.2f))) {
        val on = c.ink; val off = if (c.isLight) Color.White else Color.Black
        if (r.sorting) Box(Modifier.height(44.dp).press(Say.done, 0.9f) { r.sort(false) }, Alignment.Center) { Box(Modifier.background(on, CircleShape).height(32.dp).padding(horizontal = 14.dp), Alignment.Center) { Words(Say.done, round(15, 600), off) } }
        else Box(Modifier.size(44.dp).press(Say.more, 0.86f) {
            Spots.of("dots")?.let { deck.menu = Menu(it, { listOf(Pick(Say.editSongs, R.drawable.ic_list) { r.sort(true) }) + deck.editing(r.record) }) }
        }.onSpot("dots"), Alignment.Center) { Box(Modifier.size(32.dp).background(on.copy(alpha = 0.16f), CircleShape), Alignment.Center) { Icon(R.drawable.ic_more_vert, 20.dp, on) } }
    }
}

/** Dragging a song to another place. It keeps going when it's near an edge. */
private class Sorting(val r: Room, val g: Plan, val motion: CoroutineScope, val scrolled: () -> Float) {
    private var creep: Job? = null; private var finger = 0f; private var last = 0f
    /** `y` is your finger's place on the screen, because the song itself moves. */
    fun begin(key: String, t: Track, i: Int, y: Float) {
        r.held?.let { return }
        Touch.lift()
        finger = i * g.row - scrolled(); last = y
        val h = Held(key, t, i, i * g.row); r.held = h
        creep = motion.launch {
            while (isActive) {
                withFrameNanos { }
                val y = finger + g.head; val hi = g.top + 84 * g.dp - y; val lo = y + g.row - (g.h - g.foot - 50 * g.dp)
                val by = if (hi > 0 && r.list.firstVisibleItemIndex + r.list.firstVisibleItemScrollOffset > 0 && scrolled() > g.travel) -min(min(hi, 60 * g.dp) / 9, scrolled() - g.travel) else if (lo > 0) min(lo, 60 * g.dp) / 9 else 0f
                if (by != 0f) { r.list.scrollBy(by); follow() }
            }
        }
    }
    fun drag(y: Float) { finger += y - last; last = y; follow() }
    private fun follow() {
        val h = r.held ?: return; if (h.let) return
        h.y = (finger + scrolled()).coerceIn(-g.row * 0.3f, (r.tracks.size - 0.7f) * g.row)
        val i = r.keys.indexOf(h.key); val to = (h.y / g.row).roundToInt().coerceIn(0, r.tracks.size - 1)
        if (i >= 0 && i != to) { Touch.step(); r.shift(i, to); h.key = r.keys[to] }
    }
    fun drop() {
        creep?.cancel()
        val h = r.held ?: return; val to = r.keys.indexOf(h.key)
        if (h.let) return
        h.let = true
        Touch.soft()
        if (to >= 0 && to != h.from) music.move(h.track, h.from, to, r.record)
        motion.launch { animate(h.y, to * g.row, animationSpec = spring(0.3f, 0.12f)) { v, _ -> h.y = v }; if (r.held === h) r.held = null }
    }
}

private fun coverRect(r: Room, p: Plan.At, rest: Float): Rect { val k = mix(1f, 0.94f, rest); val s = p.cover.width * k; return Rect(p.cover.center - Offset(s / 2, s / 2), Size(s, s)) }

@Composable private fun Washes(r: Room, spread: Moving, keep: Array<Offset>) {
    val a = r.front?.album; val b = r.coming?.album; val ca = music.colours(a); val cb = music.colours(b)
    val i = remember(a?.id, ca) { music.art.wash(a, ca) }; val j = remember(b?.id, cb) { b?.let { music.art.wash(it, cb) } }
    Box(Modifier.fillMaxSize().drawBehind { wash(i) })
    if (j != null) Box(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen; alpha = if (calm) r.sweep.value else 1f }.drawBehind {
        wash(j)
        if (calm) return@drawBehind
        val p = r.sweep.value; val w = size.width
        val x = if (r.way > 0) w * (1 - 1.5f * p) else w * (1.5f * p - 1.5f)
        val brush = if (r.way > 0) Brush.horizontalGradient(0f to Color.Transparent, 0.33f to Color.Black, 1f to Color.Black, startX = x, endX = x + w * 1.5f) else Brush.horizontalGradient(0f to Color.Black, 0.67f to Color.Black, 1f to Color.Transparent, startX = x, endX = x + w * 1.5f)
        drawRect(brush, blendMode = BlendMode.DstIn)
    })
    if (spread.value > 0) Box(Modifier.fillMaxSize().drawBehind {
        val p = spread.value; val rad = 130.dp.toPx() * mix(0.1f, 4.4f, p); val ink = r.tone.ink
        drawCircle(Brush.radialGradient(0f to ink.copy(alpha = 0f), 0.66f to ink.copy(alpha = 0f), 0.88f to ink, 1f to ink.copy(alpha = 0f), center = keep[0], radius = rad), rad, keep[0], alpha = 0.55f * (1 - p))
    })
}

@Composable private fun Slab(s: Shown, side: Dp, rest: () -> Float, corner: () -> Float, shine: () -> Float, open: () -> Float, worn: Album?) {
    val c = music.colours(s.album); val p = s.picture; val key = music.colours(p[0]).key; var halo by remember(p) { mutableStateOf<ImageBitmap?>(music.art.lit(p)) }; val glow = remember(p) { Animatable(if (halo != null) 1f else 0f) }
    LaunchedEffect(p, key) { if (halo == null) { halo = music.art.halo(p, key); glow.to(1f, tween(if (calm) 0 else 120)) } }
    // Light doesn't show on a pale background, where other colours would only look like a smudge.
    val strength = if (c.isLight) 0.4f else 1f
    Box(Modifier.size(side)) {
        // Faded any other way, Android cuts both off at the cover's edges.
        halo?.let { i -> Box(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.ModulateAlpha; alpha = strength * glow.value * mix(1f, 0.45f, rest()) * open().coerceIn(0f, 1f) }.drawBehind { val e = size.width * Art.SPILL; drawImage(i, IntOffset.Zero, IntSize(i.width, i.height), IntOffset(-e.toInt(), -e.toInt()), IntSize((size.width + 2 * e).toInt(), (size.height + 2 * e).toInt())) }) }
        Box(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.ModulateAlpha; alpha = open().coerceIn(0f, 1f) }.dropShadow(RoundedCornerShape(coverCorner), Shadow(22.dp, Color.Black, offset = DpOffset(0.dp, 18.dp), alpha = 0.34f)))
        Box(Modifier.fillMaxSize().graphicsLayer { clip = true; shape = RoundedCornerShape(corner()) }.drawWithContent {
            drawContent()
            val t = shine(); if (t > 0 && t < 0.75f) { val x = mix(-0.6f, 1.6f, FastOutSlowInEasing.transform(t / 0.75f)) * size.width; drawRect(Brush.linearGradient(0f to Color.Transparent, 0.5f to Color.White.copy(alpha = 0.6f), 1f to Color.Transparent, start = Offset(x - size.width * 0.15f, 0f), end = Offset(x + size.width * 0.15f, size.height * 0.12f))) }
        }) {
            Four(p, Modifier.fillMaxSize(), 0.dp, Art.LARGE)
            if (worn != null) CoverArt(worn, Modifier.fillMaxSize().graphicsLayer { alpha = 1 - ease(open() / 0.6f) }, Art.LARGE, androidx.compose.ui.graphics.RectangleShape)
        }
    }
}

@Composable private fun Song(r: Room, t: Track, i: Int, c: Colours, high: Dp, apart: Boolean, large: Boolean, sorts: () -> Float, sort: Sorting, modifier: Modifier, add: (Boolean) -> Unit) {
    val key = r.keys[i]; val held = r.held?.takeIf { it.key == key }; val tall = with(LocalDensity.current) { high.toPx() }; val lift by animateFloatAsState(if (held != null && !held.let) 1f else 0f, spring(0.3f), label = "lift"); val s = sorts(); val grip = remember { arrayOf<LayoutCoordinates?>(null) }
    val on = i == r.pick; val here = r.here; val can = music.canPlay(t); val k = "room $i"; val ink = if (on) c.ink else c.dim; val coming = music.downloads.isArriving(t); val mark = music.downloads.mark(t)
    val shake = remember { Animatable(0f) }; val lamp = remember(t.id) { Animatable(0f) }; val motion = rememberMotion()
    val was = remember(t.id) { booleanArrayOf(coming) }
    LaunchedEffect(coming) { if (was[0] && !coming && music.downloads.has(t)) { lamp.snapTo(0.2f); lamp.to(0f, tween(700)) }; was[0] = coming }
    val digits = max(2, r.tracks.size.toString().length); val names = with(LocalDensity.current) { (digits * 10.5f * fontScale).dp + 13.dp }
    val album = if (r.record.isAlbum) null else music.byID[t.album]; val who = t.artist ?: album?.artist
    val name = who?.let { "${t.title}, $it" } ?: t.title; val liked = music.isLiked(t); val time = if (r.record.isLiked) Liked.day(music.liked(t)) else clock(t.ms / 1000.0)
    // One you stop liking stays until you leave, so a wrong tap is easy to undo.
    val stays by animateFloatAsState(if (r.record.isLiked && !liked) 0.45f else 1f, tween(180), label = "stays")
    Row(modifier.zIndex(if (held != null || lift > 0) 1f else 0f).fillMaxWidth().height(high).graphicsLayer { translationX = shake.value; alpha = stays; if (held != null) translationY = held.y - i * tall }.drawBehind {
        if (lift > 0) drawRoundRect(c.wash[c.wash.size / 2], Offset(10.dp.toPx(), 0f), Size(size.width - 20.dp.toPx(), size.height), androidx.compose.ui.geometry.CornerRadius(12.dp.toPx()), alpha = lift)
        if (lamp.value > 0) drawRoundRect(c.ink, Offset(12.dp.toPx(), 4.dp.toPx()), Size(size.width - 24.dp.toPx(), size.height - 8.dp.toPx()), androidx.compose.ui.geometry.CornerRadius(12.dp.toPx()), alpha = lamp.value) }
        .then(if (r.sorting) Modifier else Modifier.press(small = 0.985f, hint = if (on && here) Say.playOrPause else Say.play, held = if (!can) null else {
            { Spots.of(k)?.let { at -> Touch.lift(); deck.menu = Menu(at, { deck.picks(song = t, play = { r.play(i) }, add = add) + if (!r.record.isAlbum && music.mayEdit(r.record)) listOf(Pick(Say.removeFromPlaylist, R.drawable.ic_remove, true) { r.remove(t, i) }) else emptyList() }) } }
        }) {
            if (on && here) { Touch.tap(); music.toggle() } else if (!can) { deck.refuse(); if (!calm) motion.launch { for (x in listOf(-5f, 4f, 0f)) shake.animateTo(x * 3, tween(73)) } } else { Touch.tap(); r.play(i) }
        }).semantics(mergeDescendants = true) { selected = on
            if (r.sorting) customActions = listOfNotNull(CustomAccessibilityAction(Say.removeFromPlaylist) { r.remove(t, i); true }, if (i > 0) CustomAccessibilityAction(Say.moveUp) { r.shift(i, i - 1); music.move(t, i, i - 1, r.record); true } else null, if (i < r.tracks.size - 1) CustomAccessibilityAction(Say.moveDown) { r.shift(i, i + 1); music.move(t, i, i + 1, r.record); true } else null)
             contentDescription = listOf("${i + 1}", name, time).filter { it.isNotEmpty() }.joinToString(", "); listOfNotNull(if (liked) Say.liked else null, if (coming) Say.downloading else if (!can) Say.notDownloaded else if (apart) mark.words() else null).takeIf { it.isNotEmpty() }?.let { stateDescription = it.joinToString(", ") } }
        .onSpot(k).padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
        val faint = if (can) 1f else 0.4f
        if (s > 0) Box(Modifier.width(40.dp * s).height(48.dp).graphicsLayer { alpha = s }) {
            Box(Modifier.requiredWidth(48.dp).height(48.dp).offset(x = 4.dp * s - 4.dp).press(Say.removeThing(t.title), 0.86f, enabled = r.sorting) { r.remove(t, i) }.clearAndSetSemantics { }, Alignment.CenterStart) { Box(Modifier.size(26.dp).background(c.ink, CircleShape), Alignment.Center) { Icon(R.drawable.ic_remove, 20.dp, if (c.isLight) Color.White else Color.Black) } }
        }
        if (album != null) Box(Modifier.padding(end = 13.dp).size(44.dp), contentAlignment = Alignment.Center) {
            val busy = on && here || coming
            CoverArt(album, Modifier.fillMaxSize().graphicsLayer { alpha = faint }, shade = if (busy) 0.5f else 0f)
            if (on && here) Bars(Color.White, music.player.playing) else if (coming) Spinner(Color.White)
        } else Box(Modifier.width(names)) { if (on && here) Bars(ink, music.player.playing) else if (coming) Spinner(ink) else Words("${i + 1}", round(17, digits = true), ink, Modifier.graphicsLayer { alpha = faint }.clearAndSetSemantics { }) }
        if (album != null) Column(Modifier.weight(1f).graphicsLayer { alpha = faint }.clearAndSetSemantics { }) {
            Words(t.title, round(17, if (on) 600 else 400), c.ink)
            Words(who.orEmpty(), round(15), ink)
        } else Words(t.artist?.let { t.title + DOT + it } ?: t.title, round(17, if (on) 600 else 400), ink, Modifier.weight(1f).graphicsLayer { alpha = faint }.clearAndSetSemantics { }, if (large) 2 else 1)
        if (r.sorting) { Box(Modifier.padding(start = 10.dp).width(36.dp).fillMaxHeight().graphicsLayer { alpha = s }.onPlaced { grip[0] = it }.pointerInput(key, sort) {
            awaitEachGesture {
                val down = awaitFirstDown(); down.consume()
                val c0 = grip[0] ?: return@awaitEachGesture
                sort.begin(key, t, r.keys.indexOf(key), c0.localToRoot(down.position).y)
                try { while (true) { val x = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break; if (c0.isAttached) sort.drag(c0.localToRoot(x.position).y); x.consume(); if (!x.pressed) break } } finally { sort.drop() }
            }
        }, Alignment.CenterEnd) { Icon(R.drawable.ic_drag_handle, 24.dp, ink) }; return@Row }
        if (apart) SongMark(mark, ink, Modifier.padding(start = 10.dp), spins = false)
        if (!r.record.isLiked) Heart(t, 15.dp, ink, Modifier.padding(start = 10.dp).graphicsLayer { alpha = faint })
        if (!large) Words(time, round(15, digits = true, align = TextAlign.End), ink, Modifier.padding(start = if (r.record.isLiked) 10.dp else 6.dp).then(if (r.record.isLiked) Modifier else Modifier.width(Type.tall(42, 15))).graphicsLayer { alpha = faint }.clearAndSetSemantics { })
    }
}

fun Modifier.onSpot(k: String) = onPlaced { Spots.put(k, it) }
