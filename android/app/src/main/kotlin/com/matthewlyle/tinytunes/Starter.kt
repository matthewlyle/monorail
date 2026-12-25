package com.matthewlyle.tinytunes

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateRectAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.put

/** The songs picked for a new playlist so far. */
class Start(val title: String) {
    val era = music.era
    var chosen by mutableStateOf<List<Track>>(emptyList()); private set
    var offered by mutableStateOf<List<Track>>(emptyList()); private set
    var name by mutableStateOf(TextFieldValue(""))
    private var typed by mutableStateOf(TextFieldValue(""))
    var text get() = typed; set(v) { val was = typed.text; typed = v; if (v.text != was) offer() }
    var making by mutableStateOf(false)
    private var page = 0
    init { offer() }

    /** What you've picked leaves the list, and comes back to its place when you take it out. */
    val left get() = chosen.mapTo(HashSet()) { it.id }.let { l -> offered.filter { it.id !in l } }
    val searching get() = typed.text.isNotBlank()
    val ready get() = chosen.isNotEmpty() && !making && name.text.isNotBlank()

    private fun offer() { offered = runCatching { if (searching) music.engine.now<List<Track>>("find_songs") { put("text", typed.text) } else music.engine.now("picks") { put("page", page) } }.getOrDefault(emptyList()).distinctBy { it.id } }
    fun others() { repeat(8) { page++; offer(); if (left.isNotEmpty()) return } }
    fun add(t: Track) { chosen = chosen + t; if (left.isEmpty() && !searching) others() }
    fun take(t: Track) { chosen = chosen.filter { it.id != t.id } }

    class Place(val track: Track, val at: Int, val small: Boolean)
    /** The picture shows the first four albums. Every other song has a place under it. */
    val places: List<Place> get() { val albums = HashSet<String>(); var big = 0; var small = 0; return chosen.map { t -> if (big < 4 && albums.add(t.album)) Place(t, big++, false) else Place(t, small++, true) } }
}

/** Where things are, in pixels. `extra` is how many songs have a place under the picture. */
private class Plan0(val w: Float, val dp: Float, extra: Int) {
    val margin = 20 * dp; val side = 132 * dp; val lead = 154 * dp
    private val per = run { var n = 7; while ((extra + n - 1) / n > 1) n += 2; n }
    private val small = (w - 2 * margin - 6 * dp * (per - 1)) / per
    val list = lead + (if (extra == 0) 0f else (extra + per - 1) / per * (small + 6 * dp) + 4 * dp) + 14 * dp
    fun seat(i: Int, s: Boolean): Rect {
        if (s) return Rect(Offset(margin + i % per * (small + 6 * dp), lead + 10 * dp + i / per * (small + 6 * dp)), Size(small, small))
        val k = (side - 2 * dp) / 2
        return Rect(Offset(margin + i % 2 * (k + 2 * dp), i / 2 * (k + 2 * dp)), Size(k, k))
    }
}

/** A cover on its way into the picture, or back `out` of it. With nowhere to go back to, it fades. */
private class Trip(val track: Track, val from: Rect, to: Rect?, val out: Boolean) { var to by mutableStateOf(to) }

private fun corner(i: Int, on: Boolean = true) = coverCorner.let { k -> if (!on) RoundedCornerShape(k) else RoundedCornerShape(if (i == 0) k else 0.dp, if (i == 1) k else 0.dp, if (i == 3) k else 0.dp, if (i == 2) k else 0.dp) }

/** Picking songs for a new playlist. Each one's cover flies into the playlist's picture, and back out of it. */
@Composable fun StarterView(s: Start, bottom: Dp, modifier: Modifier = Modifier) {
    val density = LocalDensity.current; val g = density.density; var size by remember { mutableStateOf(IntSize.Zero) }; val root = remember { arrayOf<LayoutCoordinates?>(null) }; val spots = remember { HashMap<String, LayoutCoordinates>() }
    val trips = remember { mutableStateListOf<Trip>() }; var bump by remember { mutableIntStateOf(0) }; val turn = remember { Animatable(0f) }; val motion = rememberMotion(); val list = rememberLazyGridState()
    val naming = remember { FocusRequester() }; val manager = LocalFocusManager.current; val keys = LocalSoftwareKeyboardController.current
    val seats = s.places; val plan = remember(size, g, seats.count { it.small }) { Plan0(size.width.toFloat(), g, seats.count { it.small }) }
    fun at(id: String): Rect? { val r = root[0] ?: return null; val c = spots[id]?.takeIf { it.isAttached } ?: return null; return Rect(r.localPositionOf(c, Offset.Zero), Size(c.size.width.toFloat(), c.size.height.toFloat())).takeIf { it.top < size.height && it.bottom > plan.list } }
    fun away(t: Track) = trips.any { it.track.id == t.id }

    fun add(t: Track) {
        if (s.making || away(t)) return
        val from = at(t.id)
        Touch.tap()
        val top = !list.canScrollBackward
        s.add(t)
        if (top) list.requestScrollToItem(0)
        announce(Say.songAdded(t.title))
        if (calm || from == null) return
        val p = s.places.first { it.track.id == t.id }
        trips += Trip(t, from, Plan0(size.width.toFloat(), g, s.places.count { it.small }).seat(p.at, p.small), false)
    }
    fun take(t: Track, from: Rect) {
        if (s.making || away(t)) return
        Touch.tap()
        // A song put back above the first one in view would be out of sight.
        val top = !list.canScrollBackward
        if (!calm) trips += Trip(t, from, null, true)
        s.take(t)
        if (top) list.requestScrollToItem(0)
    }
    fun go() {
        if (!s.ready) { naming.requestFocus(); return }
        manager.clearFocus(); keys?.hide()
        s.making = true
        val o = root[0]?.positionInRoot() ?: Offset.Zero
        deck.make(s.name.text.trim(), s.chosen, (if (s.places.count { !it.small } == 4) Rect(Offset(plan.margin, 0f), Size(plan.side, plan.side)) else plan.seat(0, false)).translate(o))
    }
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress) keys?.hide() }
    LaunchedEffect(s.searching, s.text.text) { list.scrollToItem(0) }

    Box(modifier.fillMaxSize().background(Color.Black).onSizeChanged { size = it }.onPlaced { root[0] = it }) {
        if (size.width == 0) return@Box
        val under by animateFloatAsState(plan.list, spring(0.38f, 0.14f), label = "under")
        Column(Modifier.padding(horizontal = 20.dp).graphicsLayer { translationY = under }) {
            val high = Type.tall(44, 16)
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
                Row(Modifier.weight(1f).height(high).background(Color.White.copy(alpha = 0.1f), CircleShape).padding(start = 14.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    Icon(R.drawable.ic_search, 20.dp, grey)
                    Box(Modifier.weight(1f)) {
                        if (s.text.text.isEmpty()) Words(Say.findSong, round(16), grey, Modifier.clearAndSetSemantics { })
                        BasicTextField(s.text, { s.text = it }, Modifier.fillMaxWidth().semantics { contentDescription = Say.findSong }, textStyle = round(16).copy(color = Color.White), singleLine = true, cursorBrush = SolidColor(Color.White),
                            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { keys?.hide() }))
                    }
                    if (s.text.text.isNotEmpty()) Box(Modifier.size(44.dp).press(Say.clear, 0.86f) { s.text = TextFieldValue("") }, Alignment.Center) { Icon(R.drawable.ic_close, 20.dp, grey) }
                }
                if (!s.searching) Box(Modifier.size(44.dp).graphicsLayer { rotationZ = turn.value }.press(Say.showOthers, 0.86f) {
                    if (!calm) motion.launch { turn.snapTo(-360f); turn.animateTo(0f, spring(0.6f, 0.1f)) }
                    Touch.tap(); s.others(); list.requestScrollToItem(0)
                }, Alignment.Center) { Icon(R.drawable.ic_refresh, 24.dp, grey) }
            }
            if (s.searching && s.offered.isEmpty()) Words(Say.nothingInLibraryMatches, round(16, align = TextAlign.Center), grey, Modifier.fillMaxWidth().padding(top = 40.dp), 4)
            LazyVerticalGrid(GridCells.Fixed(if (Type.isLarge) 2 else 3), Modifier.fillMaxSize(), list, PaddingValues(top = 12.dp, bottom = with(density) { (plan.list).toDp() } + max(bottom, WindowInsets.ime.asPaddingValues().calculateBottomPadding() + 16.dp)), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                itemsIndexed(s.left, { _, t -> t.id }) { i, t ->
                    val gone = away(t)
                    Offer(t, gone, if (calm || s.searching || gone) null else 0.024f * i, spots, Modifier.animateItem(if (gone) tween(200) else null, spring(0.38f, 0.14f, IntOffset(1, 1)), if (calm) tween(160) else null)) { add(t) }
                }
            }
        }
        val filled = seats.count { !it.small }
        for (i in 0..3) Slot(i, plan.seat(i, false), i == filled)
        for (p in seats) key(p.track.id) {
            val target = plan.seat(p.at, p.small); val r by animateRectAsState(target, spring(0.38f, 0.14f), label = "seat"); val off = away(p.track)
            val pop = remember { Animatable(1f) }
            LaunchedEffect(bump) { if (bump > 0 && !off && !calm && p.track.id == s.chosen.lastOrNull()?.id) { pop.snapTo(1.08f); pop.to(1f, spring(0.4f, 0.4f)) } }
            val a = music.byID[p.track.album]
            Box(Modifier.put { r }.graphicsLayer { alpha = if (off) 0f else 1f; scaleX = pop.value; scaleY = pop.value }.press(p.track.title, 0.94f, hint = Say.takeOut) { take(p.track, target) }) {
                if (a != null) CoverArt(a, Modifier.fillMaxSize(), shape = corner(p.at, !p.small))
            }
        }
        // There's only so much room beside the picture, so large text gets only a little larger here.
        CompositionLocalProvider(LocalDensity provides Density(g, density.fontScale.coerceAtMost(1.2f))) { Beside(s, naming, Modifier.put { Rect(plan.margin + plan.side + 16 * g, 0f, plan.w - plan.margin, plan.lead) }, ::go) }
        for (t in trips) key(t) { Flown(t, { at(t.track.id) }) { trips -= t; if (!t.out) { bump++; Touch.step() } } }
    }
}

@Composable private fun Slot(i: Int, r: Rect, next: Boolean) {
    val on by animateFloatAsState(if (next) 1f else 0f, tween(200), label = "next")
    Box(Modifier.put { r }.background(androidx.compose.ui.graphics.lerp(Color(0xFF1F1F1F), Color(0xFF303030), on), corner(i)), Alignment.Center) { Icon(R.drawable.ic_add, 24.dp, Color(0xFFE3E3E3), Modifier.graphicsLayer { alpha = on }) }
}

@Composable private fun Beside(s: Start, naming: FocusRequester, modifier: Modifier, go: () -> Unit) {
    val n = s.chosen.size; val come by animateFloatAsState(if (n > 0) 1f else 0f, spring(0.38f, 0.14f), label = "name")
    Column(modifier) {
        AnimatedContent(n, transitionSpec = { val up = if (targetState > initialState) 1 else -1; if (calm) fadeIn(tween(160)) togetherWith fadeOut(tween(160)) else if (minOf(initialState, targetState) == 0) fadeIn(tween(200, 80)) togetherWith fadeOut(tween(80)) else (fadeIn(tween(160)) + slideInVertically(spring(0.34f, 0.2f)) { it / 2 * up }) togetherWith (fadeOut(tween(120)) + slideOutVertically(tween(160)) { -it / 2 * up }) }, label = "songs") { Words(if (it == 0) s.title else Say.songs(it), round(20, 700, digits = true), lines = 2) }
        AnimatedContent(if (n == 0) Say.pickToStart else if (n < 4) Say.addMoreOrName else Say.giveName, Modifier.padding(top = 2.dp), { fadeIn(tween(200)) togetherWith fadeOut(tween(120)) }, label = "hint") { Words(it, round(16), grey, lines = 2) }
        if (come > 0.01f) Column(Modifier.padding(top = 8.dp).graphicsLayer { alpha = come.coerceIn(0f, 1f); if (!calm) translationY = (1 - come) * 10.dp.toPx() }, Arrangement.spacedBy(8.dp)) {
            NameField(s.name, naming, Modifier.fillMaxWidth().height(44.dp), 17, go) { s.name = it }
            Box(Modifier.graphicsLayer { alpha = if (s.ready || s.making) 1f else 0.35f }.press(enabled = s.ready, tap = go).fillMaxWidth().height(44.dp).background(Color.White, CircleShape), Alignment.Center) { Words(Say.makePlaylist, round(16, 600), Color.Black) }
        }
    }
}

@Composable private fun Offer(t: Track, gone: Boolean, wait: Float?, spots: HashMap<String, LayoutCoordinates>, modifier: Modifier, tap: () -> Unit) {
    val a = music.byID[t.album]; val who = t.artist ?: a?.artist.orEmpty(); val come = remember { Animatable(if (wait == null) 1f else 0f) }
    LaunchedEffect(Unit) { if (wait != null) { delay((wait * 1000 * Checks.slow).toLong()); come.to(1f, tween(420, easing = CubicBezierEasing(0.2f, 0.9f, 0.2f, 1f))) } }
    DisposableEffect(t.id) { onDispose { spots.remove(t.id) } }
    Column(modifier.graphicsLayer { val v = come.value; alpha = v; translationY = (1 - v) * 14.dp.toPx(); val s = mix(0.96f, 1f, v); scaleX = s; scaleY = s }.press(hint = Say.addIt, tap = tap).semantics(mergeDescendants = true) { contentDescription = "${t.title}, $who" }) {
        Box(Modifier.fillMaxWidth().aspectRatio(1f).onPlaced { spots[t.id] = it }.graphicsLayer { alpha = if (gone) 0f else 1f }) { if (a != null) CoverArt(a, Modifier.fillMaxSize()) }
        Words(t.title, round(14, 600), modifier = Modifier.padding(top = 7.dp).clearAndSetSemantics { })
        Words(who, round(14), grey, Modifier.clearAndSetSemantics { })
    }
}

/** A little up and turned, then down onto its place. */
@Composable private fun Flown(t: Trip, find: () -> Rect?, done: () -> Unit) {
    val p = remember { Animatable(0f) }; val fade = remember { Animatable(1f) }; val base = t.from.width
    LaunchedEffect(Unit) {
        // Its place in the list is there a frame or two after it's put back.
        if (t.to == null) for (i in 0 until 6) { withFrameNanos { }; t.to = find(); if (t.to != null) break }
        if (t.to != null) p.to(1f, tween(460, easing = CubicBezierEasing(0.35f, 0.1f, 0.2f, 1f))) else fade.to(0f, tween(180))
        done()
    }
    val a = music.byID[t.track.album] ?: return
    Box(Modifier.graphicsLayer {
        val v = p.value; val to = t.to ?: t.from; val up = sin(v * PI.toFloat()); val s = mix(base, to.width, v) / base * (1 + 0.08f * up) * mix(0.9f, 1f, fade.value)
        translationX = mix(t.from.center.x, to.center.x, v) - base / 2; translationY = mix(t.from.center.y, to.center.y, v) - base / 2 - 46.dp.toPx() * up; scaleX = s; scaleY = s; rotationZ = -5 * up; alpha = fade.value
    }.size(with(LocalDensity.current) { base.toDp() }).dropShadow(RoundedCornerShape(coverCorner), Shadow(14.dp, Color.Black, offset = DpOffset(0.dp, 12.dp), alpha = 0.6f)).clearAndSetSemantics { }) { CoverArt(a, Modifier.fillMaxSize()) }
}
