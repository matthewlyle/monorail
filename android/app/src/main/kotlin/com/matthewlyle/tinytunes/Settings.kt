package com.matthewlyle.tinytunes

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.roundToInt
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.put

/** A few covers from every library, for choosing between them, and the pile that grows while one is being fetched. */
object Piles {
    class Heap(val id: String, val image: ImageBitmap, val lean: Int)
    /** The last one is on top. */
    val cards = mutableStateMapOf<Shelfmark, List<Heap>>()
    var growing by mutableStateOf<Shelfmark?>(null)
    /** How much of the library has arrived. */
    var arrived by mutableFloatStateOf(0f)
    /** How far a card leans, in degrees. */
    fun angle(lean: Int) = listOf(-5f, 4f, -8f, 7f, -2f, 9f, -6f, 3f, -9f, 5f, -3f, 8f)[lean % 12]
    fun clear() { cards.clear(); growing = null }

    private suspend fun known(m: Shelfmark, ask: Boolean) = runCatching { music.engine.call<List<Card>>("pile") { put("server", m.server); put("section", m.section); put("ask", ask) } }.getOrDefault(emptyList())
    private suspend fun heap(k: Card, m: Shelfmark, lean: Int): Heap? = runCatching { music.engine.call<String>("pile_cover") { put("server", m.server); put("section", m.section); put("thumb", k.thumb) } }.getOrNull()?.let { music.art.decode(it) }?.let { Heap(k.id, it, lean) }

    suspend fun show(all: List<Shelfmark>, ask: Boolean) = coroutineScope {
        all.filter { it != growing }.map { m -> async {
            val new = ArrayList<Heap>()
            // Some albums' covers can't be fetched, so there are a few to spare.
            for (k in known(m, ask).take(8)) if (new.size < 3) heap(k, m, new.size)?.let { new.add(0, it) }
            if (m != growing && new.isNotEmpty()) cards[m] = new
        } }.awaitAll()
    }

    /** Drops covers on the pile as the library arrives, until it's cancelled. */
    suspend fun grow(m: Shelfmark, albums: Int): Unit = coroutineScope {
        // A library that was open before is there at once.
        delay(150)
        growing = m; arrived = 0f
        try {
            launch { while (isActive) { val p = music.progress(); if (p > arrived) arrived = minOf(1f, arrived + maxOf(0.002f, (p - arrived) * 0.12f)); delay(40) } }
            // What's on top at the end is what Home shows first.
            val drop = known(m, true).ifEmpty { known(m, false) }.take(if (albums > 3000) 24 else 12).asReversed()
            for ((i, k) in drop.withIndex()) {
                val h = heap(k, m, drop.size - 1 - i)
                // A small library arrives in one piece, so covers don't wait long for the count.
                withTimeoutOrNull(if (i < 8) 450 else 1500) { while (arrived < 0.92f * i / drop.size) delay(40) }
                if (h != null) cards[m] = cards[m].orEmpty().filter { it.id != h.id } + h
                delay(130)
            }
            kotlinx.coroutines.awaitCancellation()
        } finally { if (growing == m) { growing = null; cards[m]?.let { cards[m] = it.takeLast(3) } } }
    }
}

private val box = Color(0xFF262626)
private val small @Composable get() = round(15)
private val strong @Composable get() = round(17, 600)
private val block = RoundedCornerShape(18.dp)

/** The library in use, downloads and data, the tabs, and signing out. Every library is on a page of its own. */
@Composable fun SettingsSheet(d: Deck) {
    val close = { d.settings = false }
    var inside by remember { mutableStateOf(false) }
    var dealt by remember { mutableStateOf<Dealt?>(null) }; val context = LocalContext.current
    LaunchedEffect(Unit) {
        music.leaving = {
            // The new library's pile lifts out of here, and its covers are dealt into Home.
            val m = music.heading; val at = if (inside) Spots.of("pile $m") else null
            if (m != null && d.settings) dealt = Dealt(Piles.cards[m].orEmpty(), at, music.filled)
            d.settings = false
        }
    }
    LaunchedEffect(d.settings) { if (d.settings) inside = false else { delay(1200); if (!d.settings) Piles.clear() } }
    Sheet(d.settings, "Settings", 0.5f, 0.92f, close) {
        val l = music.listing; val all = l.servers.flatMap { s -> s.libraries.map { Shelfmark(s.id, it.section) } }
        LaunchedEffect(all, music.listed) { Piles.show(all, music.listed) }
        LaunchedEffect(music.heading) { music.heading?.let { m -> Piles.grow(m, l.servers.find { it.id == m.server }?.libraries?.find { it.section == m.section }?.albums ?: 0) } }
        var used by remember { mutableLongStateOf(0) }
        LaunchedEffect(music.downloads.bytes) { used = music.downloads.measure() }
        val first = rememberScrollState()
        Leaf(inside, { inside = false }, {
            Row(Modifier.fillMaxWidth().padding(start = 34.dp, end = 18.dp), verticalAlignment = Alignment.CenterVertically) {
                Words("Settings", round(22, 700), modifier = Modifier.weight(1f).semantics { heading() })
                RoundButton(R.drawable.ic_close, "Close") { close() }
            }
            Column(Modifier.verticalScroll(first).navigationBarsPadding().padding(horizontal = 20.dp).padding(top = 10.dp, bottom = 24.dp)) {
                InUse { Touch.tap(); inside = true }
                Named("Downloads and data")
                Column(Modifier.background(box, block)) {
                    Choice("Offline", "Only what you've downloaded", music.staysOffline) { music.stayOffline(!music.staysOffline) }
                    Rule()
                    Choice("Smaller songs on mobile data", null, music.savesData) { music.savesData(!music.savesData) }
                    Rule()
                    Choice("Download on mobile data", null, music.downloads.roams) { music.downloads.roam(!music.downloads.roams) }
                    if (used > 0) {
                        Rule()
                        Ask("${android.text.format.Formatter.formatFileSize(context, used)} downloaded", "Remove all", "Remove every download?", "This covers all your libraries. Nothing on your server changes.") { music.downloads.clear(); used = 0 }
                    }
                }
                TabPicker()
                Box(Modifier.padding(top = 20.dp).background(box, block)) {
                    Ask(l.who.ifEmpty { "Plex" }, "Sign out", "Sign out of Plex?", if (used > 0) "The music stops and your downloads are removed. Nothing on your server changes." else "The music stops. Nothing on your server changes.") { d.settings = false; music.signOut() }
                }
            }
        }) {
            Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 34.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                RoundButton(R.drawable.ic_arrow_back, "Back") { inside = false }
                Words("Library", round(22, 700), modifier = Modifier.weight(1f).semantics { heading() })
            }
            val list = rememberScrollState()
            LaunchedEffect(Unit) {
                withFrameNanos { }
                val at = Spots.of("pile ${music.shelfmark}") ?: return@LaunchedEffect; val top = Spots.of("libraries") ?: return@LaunchedEffect
                list.scrollTo((at.center.y - top.top - list.viewportSize / 2).toInt())
            }
            Column(Modifier.verticalScroll(list).onPlaced { Spots.put("libraries", it) }.navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 24.dp)) {
                if (l.servers.isEmpty()) Row(Modifier.fillMaxWidth().height(110.dp), Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) { if (!music.listed) Spinner(grey); Words(if (music.listed) "Can't reach Plex." else "Finding your libraries", small, grey) }
                l.servers.forEachIndexed { n, s -> key(s.id) {
                    Named(s.name, if (!s.reached) "Can't be reached" else if (s.owned) null else "Shared with you", if (n == 0) 14.dp else 28.dp)
                    Column(Modifier.fillMaxWidth().background(box, block)) {
                        s.libraries.forEachIndexed { i, x -> if (i > 0) Rule(); Shelfrow(s, x) }
                        if (s.libraries.isEmpty()) Words("It has to be on for its libraries to show.", small, grey, Modifier.padding(horizontal = 14.dp, vertical = 22.dp), 3)
                    }
                } }
                if (l.servers.isNotEmpty()) Words(music.refusal ?: "Changing library stops the music and empties the queue.", small, grey, Modifier.padding(start = 14.dp, end = 14.dp, top = 10.dp), 4)
            }
        }
    }
    dealt?.let { DealView(it) { dealt = null } }
}

/** Two pages in one sheet. The second slides in from the right, and the sheet is as tall as the one you're on. */
@Composable private fun Leaf(inside: Boolean, back: () -> Unit, a: @Composable ColumnScope.() -> Unit, b: @Composable ColumnScope.() -> Unit) {
    val t = remember { Animatable(if (inside) 1f else 0f) }; val still = calm
    LaunchedEffect(inside) { t.to(if (inside) 1f else 0f, spring(0.38f, still = 0.001f)) }
    PredictiveBackHandler(inside) { l ->
        try { l.collect { if (!still) t.snapTo(1 - 0.2f * it.progress) }; back() }
        catch (e: CancellationException) { withContext(NonCancellable) { t.to(1f, spring(0.3f)) } }
    }
    Layout(listOf({ if (!inside || t.value < 1f) Column(Modifier.fillMaxWidth(), content = a) }, { if (inside || t.value > 0f) Column(Modifier.fillMaxWidth(), content = b) }), Modifier.fillMaxWidth().clipToBounds()) { (x, y), c ->
        val one = x.firstOrNull()?.measure(c.copy(minHeight = 0)); val two = y.firstOrNull()?.measure(c.copy(minHeight = 0)); val w = c.maxWidth
        val tall = if (one == null || two == null) (one ?: two)?.height ?: 0 else if (still) (if (inside) two else one).height else mix(one.height.toFloat(), two.height.toFloat(), t.value).roundToInt()
        layout(w, tall) {
            one?.placeWithLayer(0, 0) { if (!still) translationX = -0.3f * w * t.value; alpha = (1 - t.value).coerceIn(0f, 1f) }
            two?.placeWithLayer(0, 0) { if (!still) translationX = w * (1 - t.value); alpha = t.value.coerceIn(0f, 1f) }
        }
    }
}

/** The library in use. It opens the list of every library. */
@Composable private fun InUse(open: () -> Unit) {
    val m = music.shelfmark; val s = music.listing.servers.find { it.id == m?.server }; val x = s?.libraries?.find { it.section == m?.section }
    val n = count(x?.albums ?: music.library.albums.size, "album"); val under = listOfNotNull(s?.name ?: music.account?.library?.name, n).joinToString(", "); val name = x?.title ?: music.libraryName.takeIf { it != "Home" } ?: "Library"
    Row(Modifier.fillMaxWidth().press(small = 0.98f, hint = "Show every library", tap = open).semantics(mergeDescendants = true) { contentDescription = "Library, $name, $under" }.background(box, block).heightIn(min = 68.dp).padding(horizontal = 14.dp, vertical = 8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        Pile(m?.let { Piles.cards[it] }.orEmpty(), 46.dp)
        Column(Modifier.weight(1f).clearAndSetSemantics { }, Arrangement.spacedBy(2.dp)) { Words(name, strong, lines = if (Type.isLarge) 2 else 1); Words(under, round(15, digits = true), grey, lines = if (Type.isLarge) 3 else 1) }
        Icon(R.drawable.ic_chevron_right, 22.dp, grey)
    }
}

@Composable private fun Rule() = Box(Modifier.padding(start = 14.dp).fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.08f)))

@Composable private fun Named(t: String, note: String? = null, above: Dp = 28.dp, lit: Float = 0f) = Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = above, bottom = 8.dp)) {
    Words(t, round(15, 600), androidx.compose.ui.graphics.lerp(grey, Color.White, lit), Modifier.weight(1f).semantics { heading() }, if (Type.isLarge) 2 else 1)
    if (note != null) Words(note, small, grey)
}

@Composable private fun Choice(t: String, why: String?, on: Boolean, change: () -> Unit) = Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(start = 14.dp, end = 12.dp).padding(vertical = if (why == null) 6.dp else 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
    Column(Modifier.weight(1f).clearAndSetSemantics { }, Arrangement.spacedBy(2.dp)) { Words(t, strong, lines = 3); if (why != null) Words(why, small, grey, lines = 6) }
    Toggle(on, if (why == null) t else "$t. $why", change = change)
}

/** A question before something that can't be undone. */
@Composable private fun Ask(t: String, button: String, sure: String, why: String, act: () -> Unit) {
    var asking by remember { mutableStateOf(false) }; val answers = remember { androidx.compose.foundation.relocation.BringIntoViewRequester() }
    val room = with(LocalDensity.current) { 140.dp.toPx() }
    LaunchedEffect(asking) { if (asking) { delay(240); answers.bringIntoView(Rect(0f, 0f, 1f, room)) } }
    Column(Modifier.fillMaxWidth().animateContentSize(spring(0.25f)).padding(horizontal = 14.dp, vertical = if (asking) 14.dp else 10.dp), Arrangement.spacedBy(14.dp)) {
        val words = @Composable { m: Modifier -> Column(m, Arrangement.spacedBy(2.dp)) { Words(if (asking) sure else t, round(17, 600, digits = true), lines = 2); if (asking) Words(why, small, grey, lines = 6) } }
        if (Type.isLarge) { words(Modifier); if (!asking) Pill(button, false) { asking = true } } else Row(Modifier.heightIn(min = 44.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { words(Modifier.weight(1f)); if (!asking) Pill(button, false) { asking = true } }
        if (asking) Row(Modifier.bringIntoViewRequester(answers), Arrangement.spacedBy(10.dp)) { Pill("Cancel", false, Modifier.weight(1f)) { asking = false }; Pill(button, true, Modifier.weight(1f)) { Touch.done(); asking = false; act() } }
    }
}

/** White tiles are the tabs beside Home. When they're all taken, you switch one off first. */
@Composable private fun TabPicker() {
    var full by remember { mutableIntStateOf(0) }; val lit = remember { Animatable(0f) }; val bump = remember { Animatable(1f) }
    LaunchedEffect(full) { if (full > 0) { launch { lit.to(1f, tween(120)); delay(1400); lit.to(0f, tween(600)) }; if (!calm) { bump.to(0.94f, tween(100)); bump.to(1f, spring(0.4f, 0.4f)) } } }
    // Four fit side by side until the text is larger.
    val scale = LocalConfiguration.current.fontScale; val slim = scale <= 1.15f; val across = if (slim) 4 else if (Type.isLarge) 1 else 2; val gap = if (slim) 6.dp else 10.dp
    Named("Tabs, up to three", lit = lit.value)
    Column(if (slim) Modifier.background(box, RoundedCornerShape(22.dp)).padding(8.dp) else Modifier, Arrangement.spacedBy(gap)) {
        for (l in music.filledTabs.drop(1).chunked(across)) Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
            for (t in l) key(t) {
                val on = t in music.bar; val back by animateColorAsState(if (on) Color.White else box, tween(160), label = "tab"); val ink by animateColorAsState(if (on) Color.Black else grey, tween(160), label = "ink")
                val tile = Modifier.weight(1f).graphicsLayer { if (on) { scaleX = bump.value; scaleY = bump.value } }.press(role = Role.Checkbox) { if (!on && music.bar.size == Tab.MOST) { Touch.no(); full++; announce("Three fit beside Home. Switch one off first.") } else { Touch.step(); music.choose(t) } }.semantics { selected = on }
                if (slim) Column(tile.background(back, RoundedCornerShape(15.dp)).height(66.dp), Arrangement.spacedBy(6.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) { Icon(t.icon, 24.dp, ink); Words(t.title, round(12, 600), ink) }
                else Column(tile.background(back, block).heightIn(min = 88.dp).padding(14.dp), Arrangement.spacedBy(10.dp)) { Icon(t.icon, 28.dp, ink); Words(t.title, strong, ink) }
            }
            if (l.size < across && !slim) Box(Modifier.weight(1f))
        }
    }
}

/** A small stack of a library's covers. While it's being fetched, more of them fall onto it. */
@Composable private fun Pile(cards: List<Piles.Heap>, side: Dp, modifier: Modifier = Modifier, falling: Shelfmark? = null, on: Boolean = false) {
    Box(modifier.size(side).background(Color.White.copy(alpha = if (cards.isEmpty()) 0.07f else 0f), RoundedCornerShape(side * 0.17f)), Alignment.Center) {
        val tick by animateFloatAsState(if (on) 1f else 0f, spring(0.3f, 0.3f), label = "tick")
        if (tick > 0) Icon(R.drawable.ic_check, 24.dp, modifier = Modifier.graphicsLayer { alpha = tick.coerceIn(0f, 1f); scaleX = mix(0.5f, 1f, tick); scaleY = scaleX })
        cards.forEachIndexed { i, c -> key(c.id) {
            val fall = remember { Animatable(if (falling != null && !calm) 0f else 1f) }
            LaunchedEffect(Unit) { if (fall.value < 1f) { fall.to(1f, spring(0.4f, 0.25f)); if (falling != null && Piles.growing == falling) Touch.step() } }
            Image(c.image, null, Modifier.fillMaxSize().graphicsLayer { val f = fall.value; rotationZ = Piles.angle(c.lean) * mix(3f, 1f, f); translationY = -120.dp.toPx() * (1 - f); translationX = Piles.angle(c.lean + 3) * 3 * (1 - f); scaleX = mix(1.35f, 1f, f); scaleY = scaleX; alpha = f.coerceIn(0f, 1f) }
                .then(if (cards.size - 1 - i < 4) Modifier.dropShadow(RoundedCornerShape(side * 0.045f), Shadow(4.dp, Color.Black, offset = DpOffset(0.dp, 1.dp), alpha = 0.5f)) else Modifier).clip(RoundedCornerShape(side * 0.045f)), contentScale = ContentScale.Crop)
        } }
    }
}

/** One library. While it's fetched, its row grows and covers fall onto its pile. */
@Composable private fun Shelfrow(s: Listing.Place, l: Listing.Shelf) {
    val m = Shelfmark(s.id, l.section); val big = Piles.growing == m; val on = music.heading == null && music.shelfmark == m; val n = count(l.albums, "album"); val v by animateFloatAsState(if (big) 1f else 0f, spring(0.45f, if (big) 0.22f else 0f), label = "big")
    val side = androidx.compose.ui.unit.lerp(46.dp, 116.dp, v.coerceAtLeast(0f))
    Row(Modifier.fillMaxWidth().graphicsLayer { alpha = if (s.reached) 1f else 0.45f }.press(small = 0.98f, enabled = s.reached) { Touch.step(); music.change(m) }.semantics(mergeDescendants = true) { selected = on; contentDescription = "${l.title}, ${if (music.heading == m) "getting " else ""}$n" }
        .heightIn(min = androidx.compose.ui.unit.lerp(68.dp, 176.dp, v)).padding(start = androidx.compose.ui.unit.lerp(14.dp, 30.dp, v), end = 14.dp, top = 8.dp, bottom = 8.dp), Arrangement.spacedBy(androidx.compose.ui.unit.lerp(14.dp, 28.dp, v)), Alignment.CenterVertically) {
        Pile(if (on) emptyList() else Piles.cards[m].orEmpty(), side, Modifier.spot("pile $m"), m.takeIf { big }, on)
        Column(Modifier.weight(1f).clearAndSetSemantics { }, Arrangement.spacedBy(2.dp)) {
            Words(l.title, strong, lines = if (Type.isLarge || big) 2 else 1)
            val got = (l.albums * Piles.arrived).toInt()
            Words(if (!big) n else if (got == 0) "Getting $n" else if (got >= l.albums) n else "${"%,d".format(got)} of $n", round(15, digits = true), grey, lines = 2)
        }
    }
}

// Changing library

class Dealt(val cards: List<Piles.Heap>, val from: Rect?, val filled: Int)

/** The covers from the new library's pile lift to the middle and are dealt into Home. A touch finishes it early. */
@Composable private fun DealView(d: Dealt, over: () -> Unit) {
    val window = LocalWindowInfo.current.containerSize; val g = LocalDensity.current.density; var seats by remember { mutableStateOf<List<Pair<Entry, Rect>>?>(null) }; val veil = remember { Animatable(1f) }
    val lift = remember { List(12) { Animatable(0f) } }; val deal = remember { List(12) { Animatable(0f) } }
    LaunchedEffect(d) {
        if (calm) return@LaunchedEffect over()
        val home = deck.roots.getValue(Tab.Home)
        // If the new library doesn't open after all, nothing is left hanging.
        withTimeoutOrNull(3000) { androidx.compose.runtime.snapshotFlow { music.filled }.first { it != d.filled } } ?: return@LaunchedEffect over()
        deck.toHome()
        repeat(3) { withFrameNanos { } }
        val l = home.shelves.filter { it.shape == Shape.Hero || it.shape == Shape.Row }.flatMap { s -> s.entries.mapNotNull { e -> Spots.of(Spots.key(home, s.name, e.key))?.takeIf { it.left < window.width && it.top < window.height }?.let { e to it } } }.take(12)
        seats = l
        paced {
            launch { delay((100 * Checks.slow).toLong()); veil.animateTo(0f, tween(300)) }
            for (i in l.indices) {
                launch { delay(((40 + 5 * i) * Checks.slow).toLong()); lift[i].animateTo(1f, spring(0.46f, 0.12f)) }
                launch { delay(((500 + 45 * i) * Checks.slow).toLong()); deal[i].animateTo(1f, spring(0.5f, 0.14f, 0.002f)); if (i == 0) Touch.soft() }
            }
        }
        over()
    }
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { over() } }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = veil.value }.background(Color.Black))
        val l = seats ?: return@Box
        for (i in l.indices.reversed()) {
            val (e, r) = l[i]
            Box(Modifier.graphicsLayer {
                val mid = Offset(window.width / 2f + Piles.angle(i) * 2, window.height * 0.4f - i * 1.2f * g); val side = 150 * g; val start = d.from?.center ?: mid; val a = lift[i].value; val b = deal[i].value; val lean = Piles.angle(i)
                val c = Offset(mix(mix(start.x, mid.x, a), r.center.x, b), mix(mix(start.y, mid.y, a), r.center.y, b)); val w = mix(mix(d.from?.width ?: (90 * g), side, a), r.width, b)
                translationX = c.x - r.width / 2; translationY = c.y - r.height / 2; scaleX = w / r.width; scaleY = scaleX; rotationZ = lean * mix(1f, 0.6f, a) * (1 - b); alpha = (a * 4).coerceIn(0f, 1f)
            }.size((r.width / g).dp, (r.height / g).dp).dropShadow(RoundedCornerShape(coverCorner), Shadow(12.dp, Color.Black, offset = DpOffset(0.dp, 8.dp), alpha = 0.45f))) { Covers(if (e.look == Look.Hero) e.copy(look = Look.Cover) else e, Modifier.fillMaxSize()) }
        }
    }
}
