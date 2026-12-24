package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.animateIntAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridItemScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** Reaches past the page's margins, for rows that scroll off both edges. */
fun Modifier.bleed(by: Dp) = layout { m, c -> val b = by.roundToPx() * 2; val p = m.measure(c.copy(minWidth = c.maxWidth + b, maxWidth = c.maxWidth + b)); layout(c.maxWidth, p.height) { p.place(-b / 2, 0) } }

@Composable fun Count(n: Int, style: TextStyle, modifier: Modifier = Modifier) {
    val v by animateIntAsState(n, tween(if (calm) 0 else 320, easing = easeOut), label = "count")
    Words("%,d".format(v), style, grey, modifier)
}

/** A page's name at the size that fits: smaller when it's long, then on two lines. */
class HeadFit(val style: TextStyle, val lines: Int)
fun headFit(t: String, count: Int?, buttons: Int, deep: Boolean, width: Float, m: TextMeasurer, d: Density): HeadFit = with(d) {
    val big = round(34, 700); val room = width - (40 + buttons * 52 + if (deep) 54 else 0).dp.toPx() - if (count != null) 10.dp.toPx() + m.measure("%,d".format(count), round(20, digits = true), density = d).size.width else 0f
    val one = m.measure(t, big, softWrap = false, density = d).size.width.toFloat()
    if (deep && one * 0.6f > room) HeadFit(round(19, 700), 2) else HeadFit(if (one > room) round((34 * ((room - 2) / one).coerceAtLeast(0.6f)).toInt(), 700) else big, 1)
}

@Composable private fun Head(p: Page) {
    val measure = rememberTextMeasurer(); val density = LocalDensity.current; val width = LocalWindowInfo.current.containerSize.width.toFloat()
    val t = if (p.isHome) music.libraryName else p.title; val n = p.count; val s = p.sift
    val buttons = if (p.isHome) 1 else (if (s?.canFilter == true) 1 else 0) + if (s?.canSort == true) 1 else 0
    val fit = remember(t, n, buttons, density, width) { headFit(t, n, buttons, p.deep, width, measure, density) }
    Column {
        Row(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 4.dp).height(Type.tall(44, 34)), verticalAlignment = Alignment.CenterVertically) {
            if (p.deep) { RoundButton(R.drawable.ic_arrow_back, Say.back, Modifier.offset(x = (-2).dp)) { deck.pop() }; Spacer(Modifier.width(6.dp)) }
            Row(Modifier.weight(1f).graphicsLayer { alpha = if (Flying.on && !p.deep) 0f else 1f }.semantics(mergeDescendants = true) { heading(); if (n != null) stateDescription = "%,d".format(n) }, verticalAlignment = Alignment.CenterVertically) {
                Words(t, fit.style, lines = fit.lines, modifier = Modifier.weight(1f, fill = false))
                if (n != null) Count(n, round(20, digits = true), Modifier.padding(start = 10.dp, top = 5.dp))
            }
            if (p.isHome) RoundButton(R.drawable.ic_settings, Say.settings, Modifier.offset(x = 2.dp)) { music.list(); deck.settings = true }
            if (s != null) SiftButtons(s)
        }
        if (p.kind == Kind.Songs) {
            val l = music.downloads.picked; val here = l.count { music.downloads.mark(it) == Keep.Done }
            Row(Modifier.padding(start = 54.dp).height(6.dp + Type.tall(21, 15)), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                SongMark(Keep.Done, grey)
                Words(if (here == l.size) Say.isDownloaded(here) else Say.ofDownloaded(here, l.size), round(15, digits = true), grey)
            }
        }
    }
}

@Composable fun SiftButtons(s: Sift) {
    val k = "sift ${System.identityHashCode(s)}"
    if (s.canFilter) RoundButton(R.drawable.ic_filter_list, Say.filter, Modifier.offset(x = 2.dp).semantics { if (s.filter.isOn) stateDescription = s.filter.names.joinToString(", ") }, lit = s.filter.isOn) { deck.sheet = s }
    if (s.canSort) RoundButton(R.drawable.ic_swap_vert, Say.sort, Modifier.offset(x = 2.dp).semantics { stateDescription = s.name(s.sort) }.spot(k)) {
        Spots.of(k)?.let { deck.menu = Menu(it, { s.sorts.map { o -> Pick(s.name(o), 0, on = o == s.sort) { s.pick(o) } } }) }
    }
}

@Composable private fun Name(p: Page, s: Shelf) {
    val open = s.list?.let { t -> { deck.push(Page.of(t, deep = true)) } }
    Row(Modifier.fillMaxWidth().height(27.dp + Type.tall(27, 22) + 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Row((if (open != null) Modifier.press(hint = Say.showAllOfThem, tap = open) else Modifier).semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.CenterVertically) {
            Words(s.name, round(22, 700))
            if (s.count != null) Count(s.count, round(22, 700, digits = true), Modifier.padding(start = 7.dp))
            if (s.keeps) SongMark(Keep.Done, grey, Modifier.padding(start = 8.dp)) else if (open != null) Icon(R.drawable.ic_chevron_right, 22.dp, grey, Modifier.padding(start = 2.dp))
        }
        Spacer(Modifier.weight(1f))
        if (s.shape == Shape.Grid && p.sift != null) SiftButtons(p.sift)
    }
}

/** A tab, or everything in a collection. After sorting, each cover blends into the one that takes its place. After filtering, covers move to their new places. */
@Composable fun PageView(p: Page, top: Dp, bottom: Dp, clear: Boolean = false, lead: (@Composable () -> Unit)? = null) {
    val large = Type.isLarge
    if (across == 0) across = savedAcross()
    val n = if (large) 2 else across
    LaunchedEffect(music.filled, music.era, music.offline, music.downloads.changes, p.sift?.turn, p.facts, music.liked, music.showsPopular) { p.read(); if (p.kind == Kind.Songs && p.shelves.isEmpty() && deck.page === p) deck.pop() }
    val motion = rememberMotion(); val picture = rememberGraphicsLayer(); val pinch = remember(p) { Pinch(p, motion, picture) }
    with(LocalDensity.current) { pinch.edge = 20.dp.toPx(); pinch.gap = { (if (it == 4) 10.dp else 14.dp).toPx() }; pinch.under = (if (p.shelves.lastOrNull { it.shape == Shape.Grid }?.name.isNullOrEmpty()) 14.dp else 2.dp).toPx() }
    LaunchedEffect(pinch) { snapshotFlow { p.list.isScrollInProgress }.collect(pinch::rest) }

    Box(Modifier.fillMaxSize().then(if (clear) Modifier else Modifier.background(Color.Black))) {
        val k = n
        fun <T> LazyGridItemScope.finds(): Modifier = if (pinch.isOn || deck.arriving) Modifier else Modifier.animateItem(tween(if (calm) 160 else 200), if (calm) null else spring<IntOffset>(0.44f, 0.16f, IntOffset(1, 1)), tween(160))
        if (!pinch.ghostInFront) Ghost(pinch)
        LazyVerticalGrid(
            GridCells.Fixed(k), Modifier.fillMaxSize().pointerInput(large, pinch) { if (!large) with(pinch) { watch() } }
                .graphicsLayer { with(pinch) { placeGrid() } }
                .drawWithContent { if (pinch.isShooting) { picture.record { this@drawWithContent.drawContent() }; drawLayer(picture) } else drawContent() },
            state = p.list, contentPadding = PaddingValues(20.dp, if (lead == null) top else 0.dp, 20.dp, bottom), horizontalArrangement = Arrangement.spacedBy(if (k == 4) 10.dp else 14.dp),
        ) {
            val all: androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope.() -> GridItemSpan = { GridItemSpan(maxLineSpan) }
            item("head", all, "head") { Box((if (lead != null) Modifier.bleed(20.dp) else Modifier).graphicsLayer { alpha = if (pinch.title != null && !pinch.isShooting) 0f else 1f }) { if (lead != null) lead() else Head(p) } }
            for (s in p.shelves) {
                if (s.name.isNotEmpty()) item("name ${s.name}", all, "name") { Box(finds<Unit>().then(if (p.isHome) Modifier.graphicsLayer { alpha = Landing.names; translationY = 8.dp.toPx() * (1 - Landing.names) } else Modifier)) { Name(p, s) } }
                when {
                    s.isNone -> item("none", all) { Nothing { p.sift?.clear() } }
                    s.shape == Shape.Hero -> items(s.entries, { "hero" }, { GridItemSpan(maxLineSpan) }, { "hero" }) { Box(Modifier.padding(top = 14.dp)) { Tile(it, p, s) } }
                    s.shape == Shape.Row -> item("row ${s.name}", all, "row") {
                        val w = Sizes.wide()
                        LazyRow(finds<Unit>().bleed(20.dp).fillMaxWidth(), p.row(s.name), PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            items(s.entries, { it.key }, { it.look }) { Tile(it, p, s, Modifier.width(w).height(w + 4.dp + Sizes.under()).then(if (deck.arriving) Modifier else Modifier.animateItem())) }
                        }
                    }
                    s.shape == Shape.Faces -> item("faces", all) {
                        LazyRow(Modifier.bleed(20.dp).fillMaxWidth(), p.row(s.name), PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) { items(s.near, { it.name }) { Face(it) { deck.push(Page.by(it.name)) } } }
                    }
                    s.shape == Shape.Songs -> items(s.tracks, { "song ${it.id}" }, { GridItemSpan(maxLineSpan) }, { "song" }) { t ->
                        SongTile(t, p.kind == Kind.Songs, finds<Unit>()) { if (p.kind == Kind.Songs) music.play(t, s.tracks) else music.play(t) }
                    }
                    else -> items(s.entries, p::seat, contentType = { it.look }) { e ->
                        val named = k < 4
                        Seat(e, p, s, finds<Unit>().padding(top = if (s.name.isEmpty()) 14.dp else 2.dp, bottom = if (named) 2.dp else 0.dp).then(if (named) Modifier.height(cell(k) + Sizes.under() + 4.dp) else Modifier), named)
                    }
                }
            }
        }
        p.start?.let { s -> androidx.compose.runtime.key(s) { Box(Modifier.padding(top = top + 22.dp + Type.tall(44, 34))) { StarterView(s, bottom) } } }
        if (pinch.ghostInFront) Ghost(pinch)
        pinch.title?.let { g -> Box(Modifier.fillMaxSize().graphicsLayer { with(pinch) { placeTitle() } }.drawBehind { clipRect(bottom = pinch.titleEnd) { drawImage(g) } }) }
        if (lead == null) {
            Box(Modifier.fillMaxWidth().height(top + 10.dp).background(Brush.verticalGradient(0.55f to Color.Black, 1f to Color.Transparent)))
            if (p.shelves.lastOrNull()?.shape == Shape.Grid) ScrollBar(p.list, k, top, bottom)
            val none = music.library.albums.isEmpty()
            if (none || p.shelves.isEmpty() && music.offline) Words(if (none) music.trouble ?: Say.readingLibrary else p.bare, round(16, align = TextAlign.Center), grey, Modifier.align(Alignment.Center).padding(horizontal = 40.dp), 6)
        }
    }
}

@Composable private fun cell(n: Int): Dp { val w = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }; return (w - 40.dp - 14.dp * (n - 1)) / n }

@Composable private fun Nothing(clear: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(top = 70.dp, bottom = 40.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
        Words(Say.nothingMatches, round(20, 600))
        Pill(Say.clearFilters, false, tap = clear)
    }
}

@Composable fun Pill(t: String, on: Boolean, modifier: Modifier = Modifier, icon: Int? = null, enabled: Boolean = true, tap: () -> Unit) {
    Row(modifier.graphicsLayer { alpha = if (enabled) 1f else 0.4f }.press(enabled = enabled, tap = tap).background(if (on) Color.White else Color.White.copy(alpha = 0.14f), CircleShape).height(22.dp + Type.tall(22, 17)).padding(horizontal = 18.dp), Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
        val c = if (on) Color.Black else Color.White
        if (icon != null) Icon(icon, 22.dp, c)
        Words(t, round(if (icon != null) 17 else 16, 600), c)
    }
}

@Composable private fun Ghost(pinch: Pinch) {
    pinch.ghost?.let { g -> Box(Modifier.fillMaxSize().graphicsLayer { with(pinch) { placeGhost() } }.drawBehind { clipRect(top = pinch.ghostFrom) { drawImage(g) } }) }
}
