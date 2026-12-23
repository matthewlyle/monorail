package com.matthewlyle.tinytunes

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** What the welcome shows, until there's a library. */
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

/** The first library's covers, on their way out of the speaker and then onto Home. */
private class Pour {
    class Cover(val id: String, val image: ImageBitmap, val spot: Int) { val out = Animatable(0f); val home = Animatable(0f); var seat by mutableStateOf<Seat?>(null); var end by mutableStateOf(Rect.Zero) }
    val covers = mutableStateListOf<Cover>()
    /** Places on Home that none of the covers belong to. */
    var others by mutableStateOf<List<Seat>>(emptyList())
    /** How much of the library has arrived. */
    var arrived by mutableFloatStateOf(0f)
    /** Enough covers are out, or you didn't want to wait for them. */
    var enough by mutableStateOf(false)
    var landing by mutableStateOf(false)
    var cut by mutableStateOf(false)

    /** `free` gives the spots around the speaker that don't cover any words. */
    suspend fun fetch(m: Shelfmark, s: Speaker, free: () -> List<Int>): Unit = coroutineScope {
        covers.clear(); others = emptyList(); arrived = 0f; enough = calm; cut = false
        launch { while (isActive) { val p = music.progress(); if (p > arrived) arrived = minOf(1f, arrived + maxOf(0.002f, (p - arrived) * 0.12f)); delay(40) } }
        if (calm) return@coroutineScope
        suspend fun wait(ms: Int) = delay((ms * Checks.slow).toLong())
        // Some albums' covers can't be fetched, so there are a few to spare.
        val l = Piles.first(m).take(Speaker.spots.size + 4).mapIndexed { i, k -> async { Piles.heap(k, m, i) } }
        wait(420)
        val spots = free()
        for (x in l) {
            val h = x.await() ?: continue
            if (covers.size == spots.size || music.stage != Stage.Choosing) break
            val c = Cover(h.id, h.image, spots[covers.size]); covers += c
            s.thump(0.8f); Touch.step()
            launch { c.out.to(1f, tween(620, easing = throwing)) }
            wait(if (covers.size < 3) 260 else 150)
        }
        wait(420)
        enough = true
    }

    /** One big thump throws them all onto their places on Home. */
    suspend fun land(d: Deck, window: androidx.compose.ui.unit.IntSize, s: Speaker, light: suspend () -> Unit) = coroutineScope {
        val seats = seats(d, window).toMutableList()
        for (c in covers) c.seat = seats.find { s -> s.e.look in lands && s.e.covers[0].id == c.id && covers.none { it.seat === s } }?.also {
            // A stack fades in behind the cover on top of it.
            if (it.e.look != Look.Stack) seats -= it
            val w = it.r.width; c.end = if (it.e.look == Look.Stack) Rect(it.r.topLeft + Offset(w * 0.1f, w * 0.18f), androidx.compose.ui.geometry.Size(w * 0.8f, w * 0.8f)) else it.r
        }
        others = seats
        // Home's own words appear as they do when you change library, which starts later than this.
        val times = HashMap<String, Float>()
        covers.forEachIndexed { i, c -> c.seat?.let { times[it.key] = LEAD + 0.028f * i + 0.6f } }
        seats.forEachIndexed { i, x -> if (x.key !in times) times[x.key] = LEAD + 0.62f + 0.04f * i }
        Landing.now = LEAD
        Landing.times = times
        landing = true
        s.thump(1.8f); Touch.lift()
        val all = LEAD + 1.25f
        val fly = launch { paced {
            launch { light() }
            launch { animate(LEAD, all, animationSpec = tween(((all - LEAD) * 1000).toInt(), easing = LinearEasing)) { v, _ -> Landing.now = v } }
            covers.forEachIndexed { i, c -> launch { delay((28L * i * Checks.slow).toLong()); c.home.animateTo(1f, tween(620, easing = homing)) } }
            launch { delay((620 * Checks.slow).toLong()); Touch.soft() }
        } }
        val stop = launch { snapshotFlow { cut }.first { it }; fly.cancel() }
        fly.join(); stop.cancel()
    }

    companion object { private const val LEAD = 0.45f; private val lands = listOf(Look.Cover, Look.Hero, Look.Stack); private val throwing = CubicBezierEasing(0.22f, 1.15f, 0.36f, 1f); private val homing = CubicBezierEasing(0.3f, 0.05f, 0.1f, 1f) }
}

/** How many of a library's albums have arrived. */
fun getting(albums: Int, share: Float): String {
    val n = count(albums, "album"); val got = (albums * share).toInt()
    return if (got == 0) "Getting $n" else if (got >= albums) n else "Getting ${"%,d".format(got)} of $n"
}

/** Everything before there's a library: the speaker, signing in, choosing, and the covers coming out. `gone` is called once Home can be seen. */
@Composable fun WelcomeView(d: Deck, gone: () -> Unit) {
    val held = remember { arrayOf(music.welcome ?: Welcome.Hello) }; music.welcome?.let { held[0] = it }; val w = held[0]
    val (clock, foot) = insets(); val g = LocalDensity.current.density; val window = LocalWindowInfo.current.containerSize; val high = window.height / g; val wide = window.width / g
    val s = remember { Speaker() }; val pour = remember { Pour() }; val motion = rememberMotion(); val still = calm
    val black = w == Welcome.Choosing || w == Welcome.None || w is Welcome.Away; val off = black && w != Welcome.Choosing
    val dusk = remember { Animatable(if (black) 0f else 1f) }; val here = remember { Animatable(0f) }; val burst = remember { Animatable(0f) }

    if (!still && w != Welcome.Choosing) LaunchedEffect(Unit) { s.beat() }
    LaunchedEffect(black) { dusk.to(if (black) 0f else 1f, tween(500)) }
    LaunchedEffect(off) { s.off.to(if (off) 1f else 0f, tween(500)) }
    LaunchedEffect(w == Welcome.Choosing) { here.to(if (w == Welcome.Choosing) 0f else 1f, spring(0.55f, 0.1f)) }
    LaunchedEffect(Unit) { music.poured = { withTimeoutOrNull(9000) { snapshotFlow { pour.enough }.first { it } } } }
    LaunchedEffect(music.stage == Stage.Ready) {
        if (music.stage != Stage.Ready) return@LaunchedEffect
        try {
            d.toHome()
            repeat(3) { withFrameNanos { } }
            if (!still && pour.covers.isNotEmpty()) pour.land(d, window, s) { coroutineScope { launch { dusk.animateTo(0f, tween(500)) }; burst.animateTo(1f, tween(500, easing = easeOut)) } }
        } finally { Landing.times = null; pour.covers.clear(); pour.others = emptyList(); gone() }
    }

    // The speaker makes room for the words. When they still don't fit, the page scrolls.
    val needs = remember { mutableStateMapOf<Any, Float>() }
    fun gap(w: Welcome) = if (w == Welcome.None || w is Welcome.Away) 40f else if (w == Welcome.Hello) 12f else 26f
    fun place(w: Welcome): Rect {
        val off = w == Welcome.None || w is Welcome.Away
        val best = minOf(high * 0.547f, wide / Speaker.shape) * if (off) 0.8f else 1f; val low = high - foot.value - 24 - (needs[w::class] ?: 0f) - gap(w)
        val tall = minOf(best, maxOf(low - clock.value - 16, 150f)); val y = minOf(high * 0.107f - if (off) 10 else 0, maxOf(clock.value + 16, low - tall))
        return Rect(Offset((wide - tall * Speaker.shape) / 2, y), androidx.compose.ui.geometry.Size(tall * Speaker.shape, tall))
    }
    var words by remember { mutableStateOf(androidx.compose.ui.geometry.Size.Zero) }
    fun under(w: Welcome) = maxOf(16f, high * 0.85f - 24 - place(w).bottom - gap(w) - words.height)
    val letters = with(LocalDensity.current) { 17.sp.toDp().value } / 17
    fun free(w: Welcome): List<Int> {
        val y = place(w).bottom + gap(w); fun middle(y: Float, w: Float, h: Float) = Rect(Offset((wide - w) / 2, y), androidx.compose.ui.geometry.Size(w, h))
        val taken = listOf(middle(y, words.width, words.height), middle(y + words.height + under(w), 130 * letters + 48, maxOf(48f, 22 * letters + 16)))
        return Speaker.spots.indices.filter { i -> val c = Speaker.spots[i]; val r = Rect(Offset(c.x * wide, c.y * high), REST / 2); taken.none { it.overlaps(r) } }
    }
    LaunchedEffect(w) { if (w is Welcome.Getting) pour.fetch(w.it, s) { free(w) } else pour.covers.clear() }
    val to = place(w); val top = remember { Animatable(to.top) }; val tall = remember { Animatable(to.height) }
    LaunchedEffect(to.top, to.height) { if (here.value < 0.05f || still) { top.snapTo(to.top); tall.snapTo(to.height) } else { launch { top.to(to.top, spring(0.5f)) }; tall.to(to.height, spring(0.5f)) } }
    val scroll = remember(w::class) { ScrollState(0) }
    val lights = !black
    fun touched(at: Offset) = lights && to.contains(at / g)

    Box(Modifier.fillMaxSize().pointerInput(w, music.stage) {
        detectTapGestures(onPress = { if (music.stage != Stage.Ready && touched(it + Offset(0f, scroll.value.toFloat()))) { s.thump(1.5f); Touch.tap() } }) { if (music.stage == Stage.Ready) pour.cut = true else if (w is Welcome.Getting) pour.enough = true }
    }.drawBehind { drawRect(Color.Black, alpha = if (pour.landing) dusk.value else 1f) }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = dusk.value }.drawBehind { drawRect(Brush.linearGradient(*Speaker.dusk, start = Offset(size.width * 0.2f, 0f), end = Offset(size.width * 0.8f, size.height))) })
        SpeakerView(s, Modifier.graphicsLayer {
            val k = tall.value / BASE; val x = here.value.coerceAtLeast(0f); val b = burst.value; val grow = if (still) 1f else mix(0.8f, 1f, x) * mix(1f, 1.25f, b)
            scaleX = k * grow; scaleY = scaleX; translationX = (size.width.let { window.width - it }) / 2; translationY = (top.value + tall.value / 2) * g - size.height / 2 - scroll.value
            alpha = x.coerceAtMost(1f) * (1 - ease(b / 0.5f))
        }.size((BASE * Speaker.shape).dp, BASE.dp))
        if (pour.covers.isNotEmpty()) Thrown(pour, s, window, { Offset(wide / 2, top.value + tall.value * Speaker.middle.y) * g })
        AnimatedContent(w, Modifier.fillMaxSize().graphicsLayer { alpha = 1 - ease(burst.value / 0.3f) }, { fadeIn(tween(220, 120)) togetherWith fadeOut(tween(120)) using null }, contentKey = { it::class }, label = "page") { p ->
            val say = @Composable { content: @Composable ColumnScope.() -> Unit ->
                Column(Modifier.fillMaxSize().verticalScroll(if (p::class == w::class) scroll else rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
                    Spacer(Modifier.height((place(p).bottom + gap(p)).dp))
                    Column(Modifier.fillMaxWidth().onSizeChanged { needs[p::class] = it.height / g }.padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, content = content)
                    Spacer(Modifier.height(foot + 24.dp))
                }
            }
            when (p) {
                Welcome.Hello -> say {
                    Words("tinytunes", round(44, 700), modifier = Modifier.rise(350).semantics { heading() })
                    music.trouble?.let { Says(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
                    Does("Sign in with Plex", true, Modifier.rise(430).padding(top = 26.dp)) { s.thump(1.6f); Touch.tap(); music.signIn() }
                }
                Welcome.Waiting -> say {
                    Name("Finish on Plex's page.")
                    Does("Open Plex again", true, Modifier.padding(top = 26.dp)) { Touch.tap(); music.signIn() }
                    Does("Cancel", false, Modifier.padding(top = 10.dp)) { Touch.tap(); music.stopSigningIn() }
                }
                Welcome.Finding -> say { Name("Finding your libraries") }
                Welcome.Choosing -> Choose(clock, foot)
                is Welcome.Getting -> {
                    val servers = music.listing.servers; val x = servers.find { it.id == p.it.server }?.libraries?.find { it.section == p.it.section }
                    val more = servers.filter { it.reached }.sumOf { it.libraries.size } > 1; var slow by remember(p) { mutableStateOf(false) }
                    LaunchedEffect(p) { delay(5000); slow = true }
                    BackHandler(more && music.stage == Stage.Choosing) { music.chooseAgain() }
                    say {
                        Column(Modifier.onSizeChanged { words = androidx.compose.ui.geometry.Size(it.width / g, it.height / g) }, horizontalAlignment = Alignment.CenterHorizontally) {
                            Name(x?.title ?: "")
                            Words(getting(x?.albums ?: 0, pour.arrived), round(17, digits = true, align = TextAlign.Center), soft, Modifier.padding(top = 2.dp), 2)
                        }
                        // It fits between the covers at the bottom.
                        val seen by animateFloatAsState(if (slow && more) 1f else 0f, tween(300), label = "another")
                        if (seen > 0) Does("Choose another", false, Modifier.padding(top = under(p).dp).graphicsLayer { alpha = seen }, full = false) { Touch.tap(); music.chooseAgain() }
                    }
                }
                Welcome.None -> say { Bare("No music libraries", "Your Plex account can't open any. Add music to your server, or ask someone to share theirs with you.", "Check again") }
                is Welcome.Away -> say {
                    val theirs = p.name != null && music.listing.servers.none { it.name == p.name && it.owned }
                    Bare("Can't reach ${p.name ?: "Plex"}", if (p.name == null) "Check your internet connection." else if (theirs) "Ask whoever shares it to check that it's on." else "Make sure it's turned on and connected to the internet.", "Try again")
                }
            }
        }
    }
}

private const val BASE = 480f
/** A cover's side, and how wide it is while it rests by the speaker. */
private const val SIDE = 112f
private const val REST = SIDE * 0.72f
private val soft = Color.White.copy(alpha = 0.8f)

/** Comes up into place a moment after the page. */
@Composable private fun Modifier.rise(after: Int): Modifier {
    val t = remember { Animatable(0f) }; val still = calm
    LaunchedEffect(Unit) { delay((after * Checks.slow).toLong()); t.to(1f, tween(500, easing = easeOut)) }
    return graphicsLayer { alpha = t.value; if (!still) translationY = 8.dp.toPx() * (1 - t.value) }
}

@Composable private fun Name(t: String) = Words(t, round(22, 700, align = TextAlign.Center), modifier = Modifier.semantics { heading(); liveRegion = LiveRegionMode.Polite }, lines = 3)
@Composable private fun Says(t: String, modifier: Modifier = Modifier, colour: Color = soft) = Words(t, round(17, align = TextAlign.Center).copy(lineBreak = LineBreak.Heading), colour, modifier.padding(top = 8.dp).widthIn(max = 400.dp), 12)

/** A wide button. White is the one that does the thing. */
@Composable private fun Does(t: String, on: Boolean, modifier: Modifier = Modifier, full: Boolean = true, tap: () -> Unit) =
    Box(modifier.then(if (full) Modifier.widthIn(max = 440.dp).fillMaxWidth() else Modifier).press(tap = tap).background(if (on) Color.White else Color.White.copy(alpha = 0.14f), CircleShape).heightIn(min = if (full) 54.dp else 48.dp).padding(horizontal = 24.dp, vertical = 8.dp), Alignment.Center) {
        Words(t, round(17, 600, align = TextAlign.Center), if (on) Color.Black else Color.White, lines = 2)
    }

/** Nothing to play, and what to do about it. */
@Composable private fun Bare(t: String, why: String, again: String) {
    Words(t, round(28, 700, align = TextAlign.Center), modifier = Modifier.semantics { heading(); liveRegion = LiveRegionMode.Polite }, lines = 4)
    Says(why, colour = grey)
    Does(again, true, Modifier.padding(top = 26.dp)) { Touch.tap(); music.find() }
    Does("Sign out", false, Modifier.padding(top = 10.dp)) { Touch.tap(); music.signOut() }
    if (music.listing.who.isNotEmpty()) Words("Signed in as ${music.listing.who}", round(15, align = TextAlign.Center), grey, Modifier.padding(top = 16.dp), 3)
}

/** The same list as in Settings. */
@Composable private fun Choose(clock: Dp, foot: Dp) {
    val l = music.listing; val all = l.servers.filter { it.reached }.flatMap { s -> s.libraries.map { Shelfmark(s.id, it.section) } }
    LaunchedEffect(all) { Piles.show(all, true) }
    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(top = clock + 32.dp, bottom = foot + 24.dp)) {
            Words("Choose a library", round(32, 700), modifier = Modifier.rise(0).semantics { heading() }, lines = 2)
            Words("You can change it later in Settings.", round(17), grey, Modifier.rise(30).padding(top = 6.dp), 3)
            var row = 0
            l.servers.forEachIndexed { n, s -> key(s.id) {
                Column(Modifier.rise(60 + n * 60)) {
                    Named(s.name, if (!s.reached) "Can't be reached" else if (s.owned) null else "Shared with you", 22.dp)
                    if (s.reached) Column(Modifier.fillMaxWidth().background(rowColour, RoundedCornerShape(18.dp))) { s.libraries.forEachIndexed { i, x -> if (i > 0) Rule(); Shelfrow(s, x, 260 + 90 * row++) } }
                }
            } }
            music.refusal?.let { Words(it, round(15), grey, Modifier.padding(start = 14.dp, end = 14.dp, top = 14.dp).semantics { liveRegion = LiveRegionMode.Polite }, 3) }
        }
        Box(Modifier.fillMaxWidth().height(clock + 10.dp).background(Brush.verticalGradient(0.55f to Color.Black, 1f to Color.Transparent)))
    }
}

/** Covers in the air. They come out of the large cone, rest around the speaker and rock with it, and then land where they live. */
@Composable private fun Thrown(pour: Pour, s: Speaker, window: androidx.compose.ui.unit.IntSize, mouth: () -> Offset) {
    val g = LocalDensity.current.density; val side = SIDE * g; val shape = RoundedCornerShape(coverCorner)
    // The bar stays in front of covers landing under it.
    val bar = remember(pour.landing) { Path().apply { if (pour.landing) for (k in listOf("tabs", "search")) Spots.of(k)?.let { addRoundRect(RoundRect(it, CornerRadius(it.height / 2))) } } }
    Box(Modifier.fillMaxSize().clearAndSetSemantics { }.drawWithContent { if (pour.landing && Landing.now > 0.8f) clipPath(bar, ClipOp.Difference) { this@drawWithContent.drawContent() } else drawContent() }) {
        for (x in pour.others) key(x.key) {
            Box(Modifier.graphicsLayer {
                // Under a landing cover, it waits until it's nearly hidden.
                val left = Landing.left(x.key); val seen = ease(1 - left / if (pour.covers.any { it.seat === x }) 0.12f else 0.3f); val k = mix(0.92f, 1f, seen)
                translationX = x.r.left; translationY = x.r.top; alpha = seen * (1 - ease(-left / 0.12f)); scaleX = k; scaleY = k
            }.size((x.r.width / g).dp, (x.r.height / g).dp)) { Covers(if (x.e.look == Look.Hero) x.e.copy(look = Look.Cover) else x.e, Modifier.fillMaxSize()) }
        }
        for ((i, c) in pour.covers.withIndex()) key(c.id) {
            Image(c.image, null, Modifier.graphicsLayer {
                val v = c.out.value; val h = c.home.value; val seat = c.seat; val lean = Piles.angle(i); val m = mouth()
                val spot = Speaker.spots[c.spot]; val rest = Offset(spot.x * window.width, spot.y * window.height)
                val push = (rest - m) * ((s.large - 1) * 1.4f * v * (1 - h)); val at = Offset(mix(m.x, rest.x, v), mix(m.y, rest.y, v)) + push
                val end = if (seat != null) c.end.center else at; val k = mix(mix(0.1f, REST / SIDE, v), (if (seat != null) c.end.width else side * 0.6f) / side, h)
                translationX = mix(at.x, end.x, h) - side / 2; translationY = mix(at.y, end.y, h) - side / 2; scaleX = k; scaleY = k; rotationZ = lean * mix(-3f, 1f, v) * (1 - h)
                alpha = (v / 0.3f).coerceIn(0f, 1f) * if (!pour.landing) 1f else if (seat == null) 1 - ease(h * 2) else 1 - ease(-Landing.left(seat.key) / 0.12f)
            }.size(SIDE.dp).dropShadow(shape) { radius = 14 * g; offset = Offset(0f, 8 * g); alpha = 0.5f * (1 - c.home.value) }.clip(shape), contentScale = ContentScale.Crop)
        }
    }
}
