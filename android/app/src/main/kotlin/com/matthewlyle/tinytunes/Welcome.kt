package com.matthewlyle.tinytunes

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull

sealed interface Welcome {
    data object Hello : Welcome
    data object Waiting : Welcome
    data object Finding : Welcome
    data object Choosing : Welcome
    data class Getting(val it: Shelfmark) : Welcome
    /** The account has no music libraries. */
    data object None : Welcome
    /** A server that may have some didn't answer. Without a name, it's Plex itself. */
    data class Away(val name: String?) : Welcome
}

/** The first library on its way: its wall of albums, and how much of it has been read. */
private class Pour {
    var wall by mutableStateOf<Wall?>(null)
    var arrived by mutableFloatStateOf(0f)
    var filled by mutableStateOf(false)
    var skipped by mutableStateOf(false)
    var landing by mutableStateOf(false)
    var cut by mutableStateOf(false)

    suspend fun fetch(m: Shelfmark, size: androidx.compose.ui.geometry.Size, side: Float, place: (Int) -> Rect): Unit = coroutineScope {
        arrived = 0f; filled = false; skipped = false; cut = false
        launch { while (isActive) { val p = music.progress(); if (p > arrived) arrived = minOf(1f, arrived + maxOf(0.002f, (p - arrived) * 0.12f)); delay(40) } }
        if (calm) return@coroutineScope
        val l = async { Piles.first(m) }
        // The name is gone before anything else comes.
        delay((400 * Checks.slow).toLong())
        val known = l.await(); val all = Rect(Offset.Zero, size)
        val w = Wall(size, side, side + 14, place(2).topLeft, known.mapNotNull { k -> k.place?.let { k.id to place(it) } }.filter { it.second.overlaps(all) }, known.map { it.id })
        wall = w
        val turns = Semaphore(8)
        w.albums.mapNotNull { id -> known.find { it.id == id } }.map { k -> launch { turns.withPermit { Piles.heap(k, m, 0)?.let { w.show(k.id, it.image) } } } }.joinAll()
        filled = true
    }

    /** The library is ready. Its covers get a moment to come up, unless you've touched the screen. */
    suspend fun poured() {
        if (calm) return
        withTimeoutOrNull((4000 * Checks.slow).toLong()) { snapshotFlow { filled || skipped }.first { it } }
        while (!skipped) { val w = wall; if (w == null || w.covers == 0 || w.rested >= 1) break; delay(30) }
    }

    suspend fun land(d: Deck, window: androidx.compose.ui.unit.IntSize, g: Float) = coroutineScope {
        val w = wall ?: return@coroutineScope
        fun Rect.dp() = Rect(left / g, top / g, right / g, bottom / g)
        val all = seats(d, window); val hero = all.find { it.e.look == Look.Hero }?.r?.dp()
        w.land(all.filter { it.e.look == Look.Cover || it.e.look == Look.Hero || it.e.look == Look.Stack }.map { s ->
            val r = s.r.dp(); val k = r.width
            Wall.Seat(s.e.covers[0].id, if (s.e.look == Look.Stack) Rect(r.topLeft + Offset(k * 0.1f, k * 0.18f), androidx.compose.ui.geometry.Size(k * 0.8f, k * 0.8f)) else r, coverCorner.value)
        }, hero?.let { Rect(20f, it.top - 16, window.width / g - 20, it.bottom + 16) })
        landing = true
        Touch.tap()
        val turn = launch { launch { delay((Wall.TURN * 550 * Checks.slow).toLong()); Touch.soft() }; delay(((Wall.TURN + 0.03f) * 1000 * Checks.slow).toLong()) }
        val stop = launch { snapshotFlow { cut }.first { it }; turn.cancel() }
        turn.join(); stop.cancel()
    }
}

fun getting(albums: Int, share: Float, short: Boolean = false): String {
    val n = Say.albums(albums); val got = (albums * share).toInt()
    return if (got == 0) Say.getting(n) else if (got >= albums) n else "%,d".format(got).let { if (short) Say.of(it, n) else Say.gettingOf(it, n) }
}

/** Everything before there's a library: the name, signing in, choosing, and the wall of albums that becomes Home. `gone` is called once Home can be seen. */
@Composable fun WelcomeView(d: Deck, gone: () -> Unit) {
    val held = remember { arrayOf(music.welcome ?: Welcome.Hello) }; music.welcome?.let { held[0] = it }; val w = held[0]
    val (clock, foot) = insets(); val g = LocalDensity.current.density; val window = LocalWindowInfo.current.containerSize; val high = window.height / g; val wide = window.width / g
    val pour = remember { Pour() }; val still = calm; val leaves = remember { Animatable(0f) }

    // Where the covers of Home's first two rows go, one from each in turn, before there's a page.
    val side = Sizes.wide().value; val first = clock.value + 8 + Type.tall(44, 34).value + 14; val hero = Sizes.hero().value; val name = 29 + Type.tall(27, 22).value
    val row = first + hero + name; val next = row + side + 4 + Sizes.under().value + name
    fun place(n: Int) = if (n == 0) Rect(Offset(36f, first + (hero - 112) / 2), androidx.compose.ui.geometry.Size(112f, 112f)) else Rect(Offset(20 + (if (n % 2 == 0) n / 2 - 1 else n / 2) * (side + 14), if (n % 2 == 0) row else next), androidx.compose.ui.geometry.Size(side, side))

    LaunchedEffect(Unit) { music.poured = { withTimeoutOrNull((9000 * Checks.slow).toLong()) { pour.poured() } } }
    LaunchedEffect(music.stage == Stage.Ready) {
        if (music.stage != Stage.Ready) return@LaunchedEffect
        try {
            d.toHome()
            repeat(3) { withFrameNanos { } }
            if (!still && (pour.wall?.covers ?: 0) > 0) coroutineScope { launch { leaves.to(1f, tween(200)) }; pour.land(d, window, g) }
        } finally { gone() }
    }
    LaunchedEffect(w, window) { if (w is Welcome.Getting) { if (music.stage != Stage.Ready) { pour.wall = null; pour.fetch(w.it, androidx.compose.ui.geometry.Size(wide, high), side, ::place) } } else pour.wall = null }
    LaunchedEffect(pour.wall) { pour.wall?.run() }

    val named = w == Welcome.Hello || w == Welcome.Waiting || w == Welcome.Finding
    Box(Modifier.fillMaxSize().pointerInput(w, music.stage) { detectTapGestures { if (music.stage == Stage.Ready) pour.cut = true else if (w is Welcome.Getting) pour.skipped = true } }) {
        Box(Modifier.fillMaxSize().drawBehind { val l = pour.wall; if (l != null) l.draw(this) else if (!pour.landing) drawRect(Color.Black) })
        AnimatedContent(named, Modifier.fillMaxSize(), { fadeIn(tween(1)) togetherWith fadeOut(tween(1, (450 * Checks.slow).toInt())) using null }, label = "name") { on ->
            if (on) {
                val go = remember { Animatable(0f) }
                LaunchedEffect(named) { go.to(if (named) 0f else 1f, tween(450)) }
                Box(Modifier.graphicsLayer { alpha = 1 - go.value; val b = 7 * go.value * density; renderEffect = if (still || b < 0.3f) null else BlurEffect(b, b, TileMode.Decal) }) { Grooves() }
            }
        }
        AnimatedContent(w, Modifier.fillMaxSize().graphicsLayer { alpha = 1 - leaves.value }, { fadeIn(tween(220, 120)) togetherWith fadeOut(tween(120)) using null }, contentKey = { it::class }, label = "page") { p ->
            when (p) {
                Welcome.Hello -> Said(high, clock, foot, true, { music.trouble?.let { Line(it) } }) { Does(Say.signIn, true, Modifier.fromBelow()) { Touch.tap(); music.signIn() } }
                Welcome.Waiting -> Said(high, clock, foot, true, { Line(Say.finishOnPlex) }) {
                    Does(Say.openPlexAgain, true) { Touch.tap(); music.signIn() }
                    Does(Say.cancel, false, Modifier.padding(top = 10.dp)) { Touch.tap(); music.stopSigningIn() }
                }
                Welcome.Finding -> Said(high, clock, foot, true, { Line(Say.findingLibraries, Modifier.rise(350)) }) { }
                Welcome.Choosing -> Choose(clock, foot)
                is Welcome.Getting -> {
                    val servers = music.listing.servers; val x = servers.find { it.id == p.it.server }?.libraries?.find { it.section == p.it.section }
                    val more = servers.filter { it.reached }.sumOf { it.libraries.size } > 1; var slow by remember(p) { mutableIntStateOf(if (still) 1 else 0) }
                    LaunchedEffect(p) { if (!still) delay((3000 * Checks.slow).toLong()); slow = 1; delay((2000 * Checks.slow).toLong()); slow = 2 }
                    BackHandler(more && music.stage == Stage.Choosing) { music.chooseAgain() }
                    // Nothing is written over the wall unless it takes a while.
                    val a by animateFloatAsState(if (slow > 0) 1f else 0f, tween(400), label = "count"); val b by animateFloatAsState(if (slow > 1 && more) 1f else 0f, tween(300), label = "another")
                    if (a > 0) Box(Modifier.fillMaxSize().graphicsLayer { alpha = a }) {
                        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(260.dp).background(Brush.verticalGradient(0f to Color.Transparent, 0.6f to Color.Black.copy(alpha = 0.85f))))
                        Column(Modifier.align(Alignment.BottomCenter).padding(start = 32.dp, end = 32.dp, bottom = maxOf(64.dp, foot + 16.dp)), horizontalAlignment = Alignment.CenterHorizontally) {
                            Words(getting(x?.albums ?: 0, pour.arrived), round(17, digits = true, align = TextAlign.Center), Color.White, lines = 2)
                            if (more) Box(Modifier.padding(top = 16.dp).graphicsLayer { alpha = b }) { if (b > 0) Does(Say.chooseAnother, false) { Touch.tap(); music.chooseAgain() } else Spacer(Modifier.height(48.dp)) }
                        }
                    }
                }
                Welcome.None -> Lack(high, clock, foot, Say.noLibraries, Say.noLibrariesWhy, Say.checkAgain)
                is Welcome.Away -> {
                    val theirs = p.name != null && music.listing.servers.none { it.name == p.name && it.owned }
                    Lack(high, clock, foot, Say.cantReach(p.name ?: Say.plex), if (p.name == null) Say.checkInternet else if (theirs) Say.checkSharedServer else Say.checkServer, Say.tryAgain)
                }
            }
        }
    }
}

/** The words sit under the name, or in the middle without it, and the buttons at the bottom. With large text the words push the buttons down, and after that it scrolls. */
@Composable private fun Said(high: Float, clock: Dp, foot: Dp, named: Boolean, words: @Composable ColumnScope.() -> Unit, buttons: @Composable ColumnScope.() -> Unit) {
    Layout({
        Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, content = words)
        Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, content = buttons)
    }, Modifier.fillMaxSize().verticalScroll(rememberScrollState())) { m, c ->
        val (a, b) = m.map { it.measure(c.copy(minHeight = 0)) }; val h = high.dp.roundToPx()
        val top = if (named) h / 2 + 34.dp.roundToPx() else maxOf((clock + 24.dp).roundToPx(), (h - a.height) / 2 - 16.dp.roundToPx())
        val y = maxOf(h - maxOf(64.dp, foot + 16.dp).roundToPx() - b.height, top + a.height + 24.dp.roundToPx())
        layout(c.maxWidth, if (b.height == 0) h else maxOf(h, y + b.height + (foot + 12.dp).roundToPx())) { a.place(0, top); b.place(0, y) }
    }
}

/** Comes up from under the screen once the name is there. */
@Composable private fun Modifier.fromBelow(): Modifier {
    val t = remember { Animatable(0f) }; val still = calm
    LaunchedEffect(Unit) { delay((1200 * Checks.slow).toLong()); t.to(1f, if (still) tween(300) else spring(0.9f, 0.15f)) }
    return graphicsLayer { if (still) alpha = t.value else translationY = 122.dp.toPx() * (1 - t.value) }
}

@Composable private fun Modifier.rise(after: Int): Modifier {
    val t = remember { Animatable(0f) }; val still = calm
    LaunchedEffect(Unit) { delay((after * Checks.slow).toLong()); t.to(1f, tween(500, easing = easeOut)) }
    return graphicsLayer { alpha = t.value; if (!still) translationY = 8.dp.toPx() * (1 - t.value) }
}

@Composable private fun Line(t: String, modifier: Modifier = Modifier) = Words(t, round(17, align = TextAlign.Center).copy(lineBreak = LineBreak.Heading), grey, modifier.widthIn(max = 400.dp).semantics { liveRegion = LiveRegionMode.Polite }, 12)

@Composable private fun Does(t: String, on: Boolean, modifier: Modifier = Modifier, tap: () -> Unit) =
    Box(modifier.press(tap = tap).background(if (on) Color.White else Color.White.copy(alpha = 0.14f), CircleShape).heightIn(min = 48.dp).padding(horizontal = 28.dp, vertical = 8.dp), Alignment.Center) {
        Words(t, round(17, 600, align = TextAlign.Center), if (on) Color.Black else Color.White, lines = 2)
    }

@Composable private fun Lack(high: Float, clock: Dp, foot: Dp, t: String, why: String, again: String) = Said(high, clock, foot, false, {
    Words(t, round(28, 700, align = TextAlign.Center), modifier = Modifier.semantics { heading(); liveRegion = LiveRegionMode.Polite }, lines = 4)
    Line(why, Modifier.padding(top = 8.dp))
    if (music.listing.who.isNotEmpty()) Words(Say.signedInAs(music.listing.who), round(15, align = TextAlign.Center), grey, Modifier.padding(top = 16.dp), 3)
}) {
    Does(again, true) { Touch.tap(); music.find() }
    Does(Say.signOut, false, Modifier.padding(top = 10.dp)) { Touch.tap(); music.signOut() }
}

@Composable private fun Choose(clock: Dp, foot: Dp) {
    val l = music.listing; val all = l.servers.filter { it.reached }.flatMap { s -> s.libraries.map { Shelfmark(s.id, it.section) } }
    LaunchedEffect(all) { Piles.show(all, true) }
    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(top = clock + 32.dp, bottom = foot + 24.dp)) {
            Words(Say.chooseLibrary, round(32, 700), modifier = Modifier.rise(0).semantics { heading() }, lines = 2)
            Words(Say.chooseLater, round(17), grey, Modifier.rise(30).padding(top = 6.dp), 3)
            var row = 0
            l.servers.forEachIndexed { n, s -> key(s.id) {
                Column(Modifier.rise(60 + n * 60)) {
                    Named(s.name, if (!s.reached) Say.cantBeReached else if (s.owned) null else Say.sharedWithYou, 22.dp)
                    if (s.reached) Column(Modifier.fillMaxWidth().background(rowColour, RoundedCornerShape(18.dp))) { s.libraries.forEachIndexed { i, x -> if (i > 0) Rule(); Shelfrow(s, x, 260 + 90 * row++) } }
                }
            } }
            music.refusal?.let { Words(it, round(15), grey, Modifier.padding(start = 14.dp, end = 14.dp, top = 14.dp).semantics { liveRegion = LiveRegionMode.Polite }, 3) }
        }
        Box(Modifier.fillMaxWidth().height(clock + 10.dp).background(Brush.verticalGradient(0.55f to Color.Black, 1f to Color.Transparent)))
    }
}
