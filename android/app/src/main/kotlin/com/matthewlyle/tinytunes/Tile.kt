package com.matthewlyle.tinytunes

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.times

object Sizes {
    @Composable fun under() = 7.dp + (if (Type.isLarge) 2 else 1) * Type.tall(18, 14) + Type.tall(17, 13)
    @Composable fun hero() = 22.dp + Type.tall(80, 22) + Type.tall(42, 16)
    @Composable fun wide() = if (Type.isLarge) 164.dp else 124.dp
}

fun DrawScope.wash(i: androidx.compose.ui.graphics.ImageBitmap, alpha: Float = 1f) = drawImage(i, IntOffset.Zero, IntSize(i.width, i.height), IntOffset.Zero, IntSize(size.width.toInt() + 1, size.height.toInt() + 1), alpha, filterQuality = FilterQuality.High)

/** Remembers where this is on screen, and goes when its picture is somewhere else. */
fun Modifier.spot(k: String): Modifier = onPlaced { Spots.put(k, it) }.graphicsLayer { alpha = if (deck.away == k || Landing.hides(k)) 0f else 1f }

@Composable fun Covers(e: Entry, modifier: Modifier = Modifier) {
    when {
        e.look == Look.Face -> if (e.photo != null) PhotoArt(e.photo, e.covers[0], modifier) else CoverArt(e.covers[0], modifier, shape = CircleShape)
        e.look == Look.Mosaic && e.covers.size >= 4 -> Column(modifier.clip(RoundedCornerShape(coverCorner))) {
            for (y in 0..1) Row(Modifier.weight(1f)) { for (x in 0..1) CoverArt(e.covers[y * 2 + x], Modifier.weight(1f).fillMaxHeight(), shape = RectangleShape) }
        }
        e.look == Look.Blank -> Column(modifier.clip(RoundedCornerShape(coverCorner)), Arrangement.spacedBy(2.dp)) {
            for (y in 0..1) Row(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) { for (x in 0..1) Box(Modifier.weight(1f).fillMaxHeight().background(Color(0xFF1F1F1F)), Alignment.Center) { if (x + y == 0) Icon(R.drawable.ic_add, 24.dp, Color(0xFFE3E3E3)) } }
        }
        e.look == Look.Stack -> androidx.compose.ui.layout.Layout({ e.covers.take(3).asReversed().forEachIndexed { j, a -> CoverArt(a, shade = listOf(0f, 0.3f, 0.5f)[minOf(3, e.covers.size) - 1 - j]) } }, modifier) { m, c ->
            val w = c.maxWidth; val n = m.size
            val p = m.mapIndexed { j, x -> val i = n - 1 - j; val s = (w * 0.8f * (1 - 0.1f * i)).toInt(); Triple(i, s, x.measure(androidx.compose.ui.unit.Constraints.fixed(s, s))) }
            layout(w, w) { for ((i, s, x) in p) x.place((w - s) / 2, (w * (0.18f - 0.08f * i) + (w * 0.8f - s) / 2 - w * 0.04f * i).toInt()) }
        }
        else -> CoverArt(e.covers[0], modifier)
    }
}

fun arriving(g: Go): Pair<Float, String?> {
    val d = music.downloads
    fun left(k: Kept, p: Float): Pair<Float, String?> {
        val left = (1 - p).coerceAtLeast(0.001f)
        return when (k.state) {
            Keep.None, Keep.Done -> 0f to null
            Keep.Going -> left to Say.of(k.done, k.of)
            Keep.Waiting -> left to if (d.needsWiFi) Say.waitingWiFi else Say.waiting
            Keep.Stuck -> left to Say.couldntFinish
            Keep.Full -> left to Say.noSpace
        }
    }
    return when (g) {
        is Go.By -> left(d.state(g.name), d.progress(g.name))
        is Go.Play -> left(d.state(g.it), d.progress(g.it))
        Go.New -> 0f to null
        is Go.Group -> { val l = d.picked; val n = l.count { d.mark(it) == Keep.Done }; 0f to if (n == l.size) null else Say.of(n, Say.songs(l.size)) }
    }
}

private class Sitting(var now: Entry) { var old by mutableStateOf<Entry?>(null) }
private const val BLEND = 0.36f

/** A place in a grid. What sat here before stays solid until the new cover hides it, so the page never darkens. */
@Composable fun Seat(e: Entry, page: Page, shelf: Shelf, modifier: Modifier, named: Boolean) {
    val s = remember { Sitting(e) }
    val t = remember(e.key) { Animatable(if (s.now.key == e.key) BLEND else 0f) }
    if (s.now.key != e.key) s.old = s.now
    s.now = e
    LaunchedEffect(e.key) { if (t.value < BLEND) t.to(BLEND, tween((BLEND * 1000).toInt(), easing = LinearEasing)); s.old = null }
    val inside = if (named) Modifier.fillMaxSize() else Modifier.fillMaxWidth()
    Box(modifier) {
        s.old?.let { o -> key(o.key, "old") {
            Column(inside.clearAndSetSemantics { }) {
                Covers(o, Modifier.fillMaxWidth().aspectRatio(1f).graphicsLayer { alpha = 1 - ease((t.value - 0.24f) / 0.12f) })
                if (named) Under(o, null, false, Modifier.graphicsLayer { alpha = 1 - ease(t.value / 0.14f) })
            }
        } }
        key(e.key) {
            if (s.old == null) Tile(e, page, shelf, inside, named)
            else Tile(e, page, shelf, inside, named, Modifier.graphicsLayer { alpha = ease(t.value / 0.26f) }, Modifier.graphicsLayer { alpha = ease((t.value - 0.08f) / 0.2f) })
        }
    }
}

@Composable private fun Under(e: Entry, words: String?, keeps: Boolean, modifier: Modifier = Modifier) = Column(modifier) {
    val face = e.look == Look.Face; val a = if (face) TextAlign.Center else TextAlign.Start
    Spacer(Modifier.height(7.dp))
    Words(e.title, round(14, 600, align = a), modifier = Modifier.fillMaxWidth().clearAndSetSemantics { }, lines = if (Type.isLarge) 2 else 1)
    if (!face || keeps) Words(words ?: e.sub, round(13, digits = true, align = a), grey, Modifier.fillMaxWidth().clearAndSetSemantics { })
}

@Composable fun Tile(e: Entry, page: Page, shelf: Shelf, modifier: Modifier = Modifier, named: Boolean = true, cover: Modifier = Modifier, under: Modifier = Modifier) {
    val k = Spots.key(page, shelf.name, e.key)
    DisposableEffect(k) { onDispose { Spots.drop(k) } }
    if (e.look == Look.Hero) return Hero(e, k, modifier.press(hint = Say.open, small = 0.98f, held = { hold(e, shelf, k) }) { deck.open(e, page, shelf, k) })
    val (left, words) = if (shelf.keeps) arriving(e.go) else 0f to null
    val pop = remember(k) { Animatable(1f) }
    if (shelf.keeps) { val was = remember(k) { floatArrayOf(left) }; LaunchedEffect(left == 0f) { if (left == 0f && was[0] > 0 && !calm) { pop.snapTo(1.06f); pop.to(1f, spring(0.5f, 0.4f)) }; was[0] = left } }
    val face = e.look == Look.Face
    Column(modifier.press(small = 0.96f, hint = if (shelf.keeps && face) Say.play else Say.open, held = { hold(e, shelf, k) }) { deck.open(e, page, shelf, k) }
        .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(e.title, e.sub, words).joinToString(", ").replace(DOT, ", ") }) {
        val low by animateFloatAsState(left, tween(300), label = "left")
        val shape = if (face) CircleShape else RoundedCornerShape(coverCorner)
        Box(cover.fillMaxWidth().aspectRatio(1f).graphicsLayer { scaleX = pop.value; scaleY = pop.value }.spot(k)) {
            Covers(e, Modifier.fillMaxSize())
            if (shelf.keeps) Box(Modifier.fillMaxSize().clip(shape).drawBehind { if (low > 0) drawRect(Color.Black, size = Size(size.width, size.height * low), alpha = 0.66f) })
        }
        if (named) Under(e, words, shelf.keeps, if (page.isHome) under.graphicsLayer { alpha = Landing.words(k) } else under)
    }
}

private fun hold(e: Entry, shelf: Shelf, k: String) {
    if (e.go == Go.New) return
    val at = Spots.of(k) ?: return
    Touch.lift()
    val go = e.go
    deck.menu = Menu(at, {
        when {
            go is Go.Group && go.it === picked -> { val l = music.downloads.picked; deck.picks(play = { l.firstOrNull()?.let { music.play(it, l) } }, add = { n -> deck.add(l.mapNotNull { t -> music.byID[t.album]?.record()?.let { it to t } }, n, at) }) }
            shelf.keeps && go is Go.By -> listOf(Pick(Say.play, R.drawable.ic_play_arrow) { Touch.tap(); music.playKept(go.name) }) + deck.keeping(go.name, tile = true)
            else -> deck.picks((go as? Go.Play)?.it, null, (go as? Go.By)?.name, { music.start(go) }) { deck.add(go, it, at) }
        }
    }, e)
}

@Composable private fun Hero(e: Entry, k: String, modifier: Modifier) {
    val a = e.covers[0]; val c = music.colours(a); val w = remember(a.id, c) { music.art.wash(a, c) }
    val left = if (e.from >= 1) clock(e.from) else null
    val was = remember(a.id) { arrayOf(w, w) }; val bloom = remember(w) { Animatable(if (was[1] === w) 1f else 0f) }
    if (was[1] !== w) { was[0] = was[1]; was[1] = w }
    LaunchedEffect(w) { if (bloom.value < 1f) bloom.to(1f, tween(600)) }
    val ink by animateColorAsState(c.ink, tween(600), label = "ink"); val dim by animateColorAsState(c.dim, tween(600), label = "dim")
    Box(modifier) {
    Box(Modifier.fillMaxWidth().height(Sizes.hero()).graphicsLayer { val o = Landing.opens(k); alpha = (o * 4).coerceAtMost(1f); clip = true; shape = if (o < 1) Cut(androidx.compose.ui.geometry.Rect(0f, 0f, mix(144.dp.toPx(), size.width, o), size.height), 16.dp.toPx()) else RoundedCornerShape(16.dp) }.drawBehind { if (bloom.value < 1f) wash(was[0]); wash(w, bloom.value) })
    Row(Modifier.fillMaxWidth().height(Sizes.hero()).padding(horizontal = 16.dp)
        .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(e.title, e.sub, e.paused?.let { if (left != null) Say.pausedAtIn(left, it) else Say.pausedIn(it) }).joinToString(", ") }, Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
        CoverArt(a, Modifier.size(112.dp).spot(k))
        Column(Modifier.weight(1f).graphicsLayer { alpha = ease((Landing.opens(k) - 0.8f) / 0.2f) }.clearAndSetSemantics { }) {
            Words(e.title, round(22, 700), ink, lines = 3)
            Spacer(Modifier.height(4.dp))
            Words(e.sub, round(16), dim)
            if (e.paused != null) Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(R.drawable.ic_pause, 15.dp, dim, Modifier.offset(x = (-2).dp))
                Words(listOfNotNull(left, e.paused).joinToString(" · "), round(16, digits = true), dim, Modifier.padding(start = 3.dp), if (Type.isLarge) 2 else 1)
            }
        }
    }
    }
}

/** A song outside its album. `alone` is among songs from anywhere, all of them downloads. */
@Composable fun SongTile(t: Track, alone: Boolean, modifier: Modifier = Modifier, play: () -> Unit) {
    val a = music.byID[t.album]; val k = "song ${t.id} $alone"
    val sub = if (alone) t.artist ?: a?.artist else a?.title; val m = music.downloads.mark(t)
    DisposableEffect(k) { onDispose { Spots.drop(k) } }
    Row(modifier.fillMaxWidth().height(18.dp + Type.tall(21, 16) + Type.tall(19, 14)).press(small = 0.98f, hint = Say.play, held = {
        Spots.of(k)?.let { at -> Touch.lift(); deck.menu = Menu(at, { deck.picks(song = t, play = play) { n -> a?.let { deck.add(listOf(it.record() to t), n, at) } } }, a?.let { Lists.tile(it) }) }
    }) { Touch.tap(); play() }.semantics(mergeDescendants = true) { contentDescription = listOfNotNull(t.title, sub, m.words(!alone), if (music.isLiked(t)) Say.liked else null).joinToString(", ") }, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        if (a != null) CoverArt(a, Modifier.size(44.dp).spot(k)) else Spacer(Modifier.size(44.dp))
        Column(Modifier.weight(1f).clearAndSetSemantics { }) { Words(t.title, round(16, 500)); Words(sub ?: "", round(14), grey) }
        SongMark(m, grey, saysHere = !alone)
        if (!alone) Heart(t, 17.dp, grey)
        if (alone) Words(clock(t.ms / 1000.0), round(15, digits = true), grey, Modifier.clearAndSetSemantics { })
    }
}

@Composable fun Face(p: Person, tap: () -> Unit) {
    val side = if (Type.isLarge) 140.dp else 104.dp
    Column(Modifier.width(side).press(p.name, hint = Say.open, tap = tap), horizontalAlignment = Alignment.CenterHorizontally) {
        if (p.photo != null) PhotoArt(p.photo, null, Modifier.size(side)) else Box(Modifier.size(side).background(raised, CircleShape), Alignment.Center) { Words(p.name.take(1), round(38, 700), grey) }
        Spacer(Modifier.height(8.dp))
        Words(p.name, round(14, 500, align = TextAlign.Center), modifier = Modifier.fillMaxWidth().clearAndSetSemantics { }, lines = if (Type.isLarge) 2 else 1)
    }
}
