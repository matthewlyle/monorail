package com.matthewlyle.tinytunes

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

private fun Modifier.wall(tap: () -> Unit) = pointerInput(Unit) { detectTapGestures { tap() } }

/** What you can do with something you're holding. The menu grows out of it. */
@Composable fun MenuView(d: Deck) {
    var shown by remember { mutableStateOf<Menu?>(null) }; val p = remember { Animatable(0f) }; val veil = remember { Animatable(0f) }
    LaunchedEffect(d.menu) {
        val m = d.menu
        if (m != null) { shown = m; p.snapTo(0f); launch { veil.to(1f, tween(160)) }; p.to(1f, spring(0.34f, 0.2f)) } else if (shown != null) { launch { veil.to(0f, tween(150)) }; p.to(0f, spring(0.24f, still = 0.01f)); shown = null }
    }
    val m = shown ?: return
    BackHandler(d.menu != null) { d.menu = null }
    val density = LocalDensity.current; val window = LocalWindowInfo.current.containerSize; val picks = remember(m, d.menu == null) { m.picks() }
    val lift = m.cover != null
    Box(Modifier.fillMaxSize().semantics { paneTitle = "Menu"; dismiss { d.menu = null; true } }.wall { d.menu = null }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = veil.value * if (lift) 0.6f else 0.3f }.background(Color.Black))
        if (m.cover != null) with(density) {
            val round = m.cover.look == Look.Face; val shape = if (round) CircleShape else RoundedCornerShape(coverCorner)
            Box(Modifier.graphicsLayer { translationX = m.from.left; translationY = m.from.top; val s = mix(1f, if (m.from.width < 200) 1.12f else 1.05f, p.value); scaleX = s; scaleY = s }.size(m.from.width.toDp(), m.from.height.toDp())
                .then(if (m.cover.look == Look.Stack) Modifier else Modifier.dropShadow(shape, Shadow(24.dp, Color.Black, offset = DpOffset(0.dp, 12.dp), alpha = 0.6f)))) { Covers(if (m.cover.look == Look.Hero) m.cover.copy(look = Look.Cover) else m.cover, Modifier.fillMaxSize()) }
        }
        Layout({
            Column(Modifier.width(if (Type.isLarge) 300.dp else 236.dp).dropShadow(RoundedCornerShape(24.dp), Shadow(28.dp, Color.Black, offset = DpOffset(0.dp, 10.dp), alpha = 0.5f)).clip(RoundedCornerShape(24.dp)).background(raised).pointerInput(Unit) { detectTapGestures { } }.verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) {
                for (x in picks) {
                    if (x.apart) Box(Modifier.padding(vertical = 6.dp).fillMaxWidth().height(1.dp).background(Color.White.copy(alpha = 0.1f)))
                    Row(Modifier.fillMaxWidth().press(small = 0.97f) { if (d.menu != null) { if (x.on != null) Touch.step(); d.menu = null; x.act() } }.semantics { if (x.on != null) { selected = x.on } }.heightIn(min = 48.dp).padding(horizontal = 18.dp, vertical = 6.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                        if (x.icon != 0) Icon(x.icon, 22.dp)
                        Words(x.name, round(16, if (x.on == true) 600 else 500), modifier = Modifier.weight(1f), lines = 2)
                        if (x.on == true) Icon(R.drawable.ic_check, 20.dp)
                    }
                }
            }
        }, Modifier.graphicsLayer {
            // It grows from the corner nearest to what you're holding.
            val below = m.from.bottom + size.height * 0 < window.height * 0.56f; val right = m.from.center.x > window.width * 0.6f
            transformOrigin = TransformOrigin(if (right) m.from.right / window.width else m.from.left / window.width, (if (below) m.from.bottom else m.from.top) / window.height)
            val s = if (calm) 1f else mix(0.35f, 1f, p.value); scaleX = s; scaleY = s; alpha = (p.value * 2.2f).coerceIn(0f, 1f)
        }) { l, c ->
            val edge = 12.dp.roundToPx(); val gap = (if (lift) 14 else 6).dp.roundToPx(); val top = 60.dp.roundToPx(); val low = c.maxHeight - 40.dp.roundToPx()
            val b = l[0].measure(Constraints(maxHeight = low - top)); val under = m.from.bottom.roundToInt() + gap
            val y = if (under + b.height <= low) under else (m.from.top.roundToInt() - gap - b.height).let { if (it >= top) it else (low - b.height).coerceAtLeast(top) }
            val x = (if (m.from.center.x > c.maxWidth * 0.6f) m.from.right.roundToInt() - b.width else m.from.left.roundToInt()).coerceIn(edge, c.maxWidth - b.width - edge)
            layout(c.maxWidth, c.maxHeight) { b.place(x, y) }
        }
    }
}

/** A sheet from the bottom, as tall as what's in it. Drag it down, tap above it or go back to close it. */
@Composable fun Sheet(open: Boolean, name: String, veil: Float, most: Float, close: () -> Unit, gone: () -> Boolean = { false }, content: @Composable ColumnScope.() -> Unit) {
    var here by remember { mutableStateOf(false) }; val p = remember { Animatable(0f) }; var tall by remember { mutableFloatStateOf(1f) }; val pull = remember { Animatable(0f) }; val motion = rememberMotion()
    LaunchedEffect(open) { if (open) { here = true; pull.snapTo(0f); p.to(1f, spring(0.42f)) } else if (here) { if (gone()) p.snapTo(0f) else p.to(0f, spring(0.36f, still = 0.002f)); here = false } }
    if (!here) return
    BackHandler(open, close)
    fun drag(by: Float) { motion.launch { pull.snapTo((pull.value + by).coerceAtLeast(0f)) } }
    fun end(v: Float) { if (v > 900 || pull.value > tall * 0.3f && v > -300) close() else motion.launch { pull.animateTo(0f, spring(0.4f)) } }
    val nested = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset = if (pull.value > 0 && available.y < 0) { val y = available.y.coerceAtLeast(-pull.value); drag(y); Offset(0f, y) } else Offset.Zero
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset = if (available.y > 0 && source == NestedScrollSource.UserInput) { drag(available.y); available } else Offset.Zero
            override suspend fun onPreFling(available: Velocity): Velocity = if (pull.value > 0) { end(available.y); available } else Velocity.Zero
        }
    }
    val window = LocalWindowInfo.current.containerSize; val density = LocalDensity.current
    Box(Modifier.fillMaxSize().semantics { paneTitle = name; dismiss { close(); true } }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = p.value * veil * (1 - pull.value / tall).coerceIn(0f, 1f) }.background(Color.Black).wall(close))
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().heightIn(max = with(density) { (window.height * most).toDp() }).onSizeChanged { tall = it.height.toFloat() }
            .graphicsLayer { translationY = if (calm) 0f else (1 - p.value) * size.height + pull.value; alpha = if (calm) p.value else 1f }
            .onPlaced { Spots.put("sheet $name", it) }.clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)).background(panel).pointerInput(Unit) { detectTapGestures { } }
            .draggable(rememberDraggableState { drag(it) }, Orientation.Vertical, onDragStopped = { end(it) }).nestedScroll(nested)) {
            Box(Modifier.fillMaxWidth().height(24.dp), Alignment.Center) { Box(Modifier.size(32.dp, 4.dp).background(Color.White.copy(alpha = 0.35f), CircleShape)) }
            content()
        }
    }
}

/** Filters as chips you tap, with counts that keep up. The covers move behind them. */
@Composable fun FilterSheet(d: Deck) {
    var last by remember { mutableStateOf<Sift?>(null) }
    d.sheet?.let { last = it }
    Sheet(d.sheet != null, "Filters", 0.12f, 0.6f, { d.sheet = null }) {
        val s = last ?: return@Sheet; val f = s.filter; val c = s.choices
        Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 16.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Words("Filters", round(22, 700), modifier = Modifier.weight(1f).semantics { heading() })
            if (f.isOn) Pill("Clear", false) { Touch.step(); s.narrow(Filter()) }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = 24.dp)) {
            Part("Only show", listOf(Chip("Downloaded", c.downloaded, f.downloaded) { s.narrow(f.copy(downloaded = !f.downloaded)) }, Chip("Not played", c.unplayed, f.unplayed) { s.narrow(f.copy(unplayed = !f.unplayed)) }, Chip("Lossless", c.lossless, f.lossless) { s.narrow(f.copy(lossless = !f.lossless)) }))
            Part("Decade", c.decades.map { x -> Chip(decade(x.name), x.count, x.name in f.decades) { s.narrow(f.copy(decades = if (x.name in f.decades) f.decades - x.name else f.decades + x.name)) } })
            Part("Genre", c.genres.map { x -> Chip(x.name, x.count, x.name in f.genres) { s.narrow(f.copy(genres = if (x.name in f.genres) f.genres - x.name else f.genres + x.name)) } })
        }
    }
}

private class Chip(val name: String, val n: Int, val on: Boolean, val tap: () -> Unit)

@Composable private fun Part(name: String, l: List<Chip>) {
    if (l.isEmpty()) return
    Words(name, round(15, 600), grey, Modifier.padding(top = 16.dp, bottom = 4.dp).semantics { heading() })
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (x in l) {
            val can = x.n > 0 || x.on; val ink = if (x.on) Color.Black else Color.White
            Box(Modifier.heightIn(min = 48.dp).graphicsLayer { alpha = if (can) 1f else 0.35f }.press(enabled = can, role = Role.Checkbox) { Touch.step(); x.tap() }.semantics(mergeDescendants = true) { selected = x.on; contentDescription = "${x.name}, ${count(x.n, "album")}" }, Alignment.Center) {
                Row(Modifier.background(if (x.on) Color.White else Color.White.copy(alpha = 0.1f), CircleShape).heightIn(min = 38.dp).padding(horizontal = 14.dp, vertical = 6.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Words(x.name, round(16, 500), ink)
                    Words("%,d".format(x.n), round(14, digits = true), if (x.on) Color(0xFF555555) else grey)
                }
            }
        }
    }
}
