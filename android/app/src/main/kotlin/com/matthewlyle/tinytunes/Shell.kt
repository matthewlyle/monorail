package com.matthewlyle.tinytunes

import android.app.Activity
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.navigationBarsIgnoringVisibility
import androidx.compose.foundation.layout.statusBarsIgnoringVisibility
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class Cut(private val r: Rect, private val corner: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline = Outline.Rounded(RoundRect(r, CornerRadius(corner)))
}
fun mix(a: Rect, b: Rect, t: Float) = Rect(mix(a.left, b.left, t), mix(a.top, b.top, t), mix(a.right, b.right, t), mix(a.bottom, b.bottom, t))

@OptIn(ExperimentalLayoutApi::class) @Composable fun insets(): Pair<Dp, Dp> {
    val d = LocalDensity.current
    return WindowInsets.statusBarsIgnoringVisibility.getTop(d).let { with(d) { it.toDp() } } to WindowInsets.navigationBarsIgnoringVisibility.getBottom(d).let { with(d) { it.toDp() } }
}

var wantsRoom by mutableStateOf(false)

@Composable fun Shell() {
    val motion = rememberMotion()
    val d = remember { Deck(motion).also { deck = it; it.page.read() } }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    SideEffect { Permits.request = { ask.launch(android.Manifest.permission.POST_NOTIFICATIONS) } }
    val out = music.stage != Stage.Ready
    remember { d.greeting = out }; val veil = remember { Animatable(if (out) 1f else 0f) }; var over by remember { mutableStateOf(false) }
    // Nothing on Home changes while covers are on their way to it.
    LaunchedEffect(Unit) { music.settled = { androidx.compose.runtime.snapshotFlow { d.arriving }.first { !it } } }
    LaunchedEffect(out, over) { if (out) { over = false; d.greeting = true; veil.to(1f, tween(300)) } else if (over) { veil.to(0f, tween(200)); d.greeting = false; over = false } }
    val covered by remember { androidx.compose.runtime.derivedStateOf { veil.value == 1f } }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (!out || !covered) Pages(d)
        if (d.greeting || out) Box(Modifier.fillMaxSize().graphicsLayer { alpha = veil.value }) { WelcomeView(d) { over = true } }
    }
}

@Composable private fun Pages(d: Deck) {
    val (top, foot) = insets(); val density = LocalDensity.current; val window = LocalWindowInfo.current.containerSize
    val all = Rect(0f, 0f, window.width.toFloat(), window.height.toFloat())
    val has = music.song != null || music.queue.isNotEmpty()
    val bottom = foot + 8.dp + 64.dp + (if (has) 64.dp else 0.dp) + 28.dp
    LaunchedEffect(music.bar) { d.retab() }
    LaunchedEffect(music.song?.album?.id) { music.song?.album?.let { music.art.halo(listOf(it), music.colours(it).key) } }
    LaunchedEffect(wantsRoom, has) {
        if (!wantsRoom || !has) return@LaunchedEffect
        withFrameNanos { }; wantsRoom = false
        if (d.room == null) d.openPlaying()
    }
    PredictiveBackHandler(d.room != null || d.stack.size > 1 || d.tab != Tab.Home) { l ->
        val r = d.room; val q = r != null && r.queue.isOpen; val sorts = r != null && !q && r.sorting
        try {
            l.collect { e -> val p = e.progress; val left = e.swipeEdge == androidx.activity.BackEventCompat.EDGE_LEFT
                if (q) r!!.queue.back = p else if (sorts) Unit else if (r != null) r.lean(p, left, e.touchY) else if (d.stack.size > 1) { d.backLeft = left; d.back = p } }
            when { q -> r!!.queue.shut(); sorts -> r!!.sort(false); r != null -> r.leave(); d.stack.size > 1 -> d.pop(); d.tab == null -> d.select(d.last); else -> d.select(Tab.Home) }
        } catch (e: CancellationException) { if (q) r!!.queue.unback() else if (r != null) r.unlean() else d.motion.launch { androidx.compose.animation.core.animate(d.back, 0f, animationSpec = spring(0.3f)) { v, _ -> d.back = v } } }
    }
    val scroll = remember { object : NestedScrollConnection { var run = 0f
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            val y = consumed.y; if (y != 0f) { if (y < 0 != run < 0) run = 0f; run += y; if (run < -48) d.slim = true else if (run > 48) d.slim = false }
            return Offset.Zero
        }
    } }
    val r = d.room
    val view = LocalView.current
    val dark = r != null && r.tone.isLight && r.open.targetValue == 1f && !r.queue.over && r.pullY.value < 60 && d.menu == null && d.question == null && d.adding == null && d.gather == null
    SideEffect { (view.context as? Activity)?.window?.let { WindowCompat.getInsetsController(it, view).run { isAppearanceLightStatusBars = dark; isAppearanceLightNavigationBars = dark && !r!!.queue.isOpen } } }

    val film = androidx.compose.ui.graphics.rememberGraphicsLayer(); SideEffect { d.layer = film }
    Box(Modifier.fillMaxSize().drawWithContent { if (d.filming) { film.record { this@drawWithContent.drawContent() }; drawLayer(film) } else drawContent() }) {
        Box(Modifier.fillMaxSize().graphicsLayer { val o = r?.open?.value ?: 0f; if (!calm) { val s = 1 - 0.07f * o; scaleX = s; scaleY = s } }.then(if (r != null && r.settled) Modifier.clearAndSetSemantics { } else Modifier)) {
            Box(Modifier.fillMaxSize().nestedScroll(scroll)) {
                d.was?.let { p -> key(p) { Show(p, top, bottom) } }
                val stack = d.stack; val t = stack.last()
                val from = if (stack.size > 1 && (t.open.value < 1f || d.back > 0f)) stack.size - 2 else stack.size - 1
                for (i in from until stack.size) key(stack[i]) {
                    val p = stack[i]
                    Box(Modifier.fillMaxSize().graphicsLayer {
                        if (i == 0) { alpha = if (stack.size == 1) d.fade.value else 1f; return@graphicsLayer }
                        if (p !== t) return@graphicsLayer
                        val v = p.open.value; val b = d.back; val o = p.origin
                        if (calm || o == null) { alpha = v; if (!calm) translationY = (1 - v) * 28.dp.toPx() } else {
                            val w = mix(o, all, v); val s = w.width / all.width
                            transformOrigin = TransformOrigin(0f, 0f); scaleX = s; scaleY = s; translationX = w.left; translationY = w.top
                            alpha = (v * 2.4f).coerceIn(0f, 1f); clip = v < 1f; shape = Cut(Rect(0f, 0f, all.width, w.height / s), mix(6.dp.toPx() / s, 30.dp.toPx(), v))
                        }
                        if (b > 0) { val s = 1 - 0.09f * b; scaleX *= s; scaleY *= s; translationX += all.width * (1 - s) / (if (d.backLeft) 1f else 8f) * v; translationY += all.height * (1 - s) / 2 * v; clip = true; if (o == null || v == 1f) shape = RoundedCornerShape((36 * minOf(1f, b * 6)).dp) }
                    }) { Show(p, top, bottom) }
                }
            }
            Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(bottom).background(Brush.verticalGradient(0f to Color.Transparent, 0.5f to Color.Black.copy(alpha = 0.75f), 0.7f to Color.Black.copy(alpha = 0.97f), 1f to Color.Black)))
            TitleFlight(d, top)
            Notice(d, top)
            Bar(d, has, foot, Modifier.align(Alignment.BottomCenter))
        }
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = (r?.open?.value ?: 0f) * 0.5f }.background(Color.Black))
        if (r != null) key(r) { RoomView(r, top, foot) }
        FlightView(d)
        MenuView(d)
        FilterSheet(d)
        SettingsSheet(d)
        DealView(d)
        Above(d, top)
    }
}

@Composable private fun Show(p: Page, top: Dp, bottom: Dp) {
    when (p.kind) {
        Kind.Find -> SearchView(p, top, bottom)
        is Kind.By -> ArtistView(p, p.kind.name, top, bottom)
        else -> PageView(p, top, bottom)
    }
}

/** Puts something in a place that moves, without composing it again. */
fun Modifier.put(r: () -> Rect) = layout { m, c -> val x = r(); val p = m.measure(Constraints.fixed(x.width.roundToInt().coerceAtLeast(0), x.height.roundToInt().coerceAtLeast(0))); layout(c.maxWidth, c.maxHeight) { p.place(x.left.roundToInt(), x.top.roundToInt()) } }
private val shadow = Shadow(18.dp, Color.Black, offset = DpOffset(0.dp, 6.dp), alpha = 0.5f)

@Composable private fun Bar(d: Deck, has: Boolean, foot: Dp, modifier: Modifier) {
    val real = LocalDensity.current; val tabs = music.bar; val measure = rememberTextMeasurer(); val name = round(11, 600)
    // It never gets taller, so large text gets only a little larger here.
    CompositionLocalProvider(LocalDensity provides Density(real.density, real.fontScale.coerceAtMost(1.2f))) {
        val slim = remember { Animatable(0f) }; val here = remember { Animatable(if (has) 1f else 0f) }; val at = remember { Animatable(tabs.indexOf(d.tab).coerceAtLeast(0).toFloat()) }
        LaunchedEffect(d.slim) { slim.to(if (d.slim) 1f else 0f, spring(0.4f, 0.12f)) }
        LaunchedEffect(has) { here.to(if (has) 1f else 0f, spring(0.42f, 0.14f)) }
        val i = tabs.indexOf(d.tab)
        LaunchedEffect(i, tabs.size) { if (i >= 0) at.to(i.toFloat(), spring(0.36f, 0.16f)) }
        val lit by animateFloatAsState(if (i >= 0) 1f else 0f, tween(160), label = "lit")
        val full = 184.dp
        Box(modifier.padding(horizontal = 14.dp).padding(bottom = foot + 8.dp).fillMaxWidth().height(full)) {
            fun Density.row() = mix(64.dp.toPx(), 54.dp.toPx(), slim.value)
            val w = LocalWindowInfo.current.containerSize.width - with(real) { 28.dp.toPx() }; val h = with(real) { full.toPx() }; val gap = with(real) { 8.dp.toPx() }
            fun Density.pill() = row().let { r -> Rect(Offset(0f, h - r), Size(mix(w - r - gap, r, slim.value), r)) }
            Box(Modifier.put { with(real) { pill() } }.onPlaced { Spots.put("tabs", it) }.dropShadow(CircleShape, shadow).clip(CircleShape).background(panel)) {
                Box(Modifier.fillMaxSize().then(if (d.slim) Modifier.press(Say.showTabs) { d.slim = false } else Modifier))
                // Each tab is as wide as its word needs, so five fit, and they shrink together when they don't.
                val words = remember(tabs, LocalDensity.current) { tabs.map { measure.measure(it.title, name).size.width.toFloat() } }
                val room = with(real) { w - 64.dp.toPx() - gap - 12.dp.toPx() }; val wants = words.map { with(real) { max(it + 6.dp.toPx(), 48.dp.toPx()) } }
                val fit = min(1f, room / wants.sum()); val slots = wants.map { it * fit + max(0f, room - wants.sum()) / tabs.size }
                fun Density.middle(n: Int) = 6.dp.toPx() + slots.take(n).sum() + slots[n] / 2
                fun Density.left(n: Float): Float { val a = n.toInt().coerceIn(0, tabs.lastIndex); val b = (a + 1).coerceAtMost(tabs.lastIndex); return mix(if (b == a) middle(a) + (n - a) * slots[a] else mix(middle(a), middle(b), n - a), pill().width / 2, slim.value) }
                Box(Modifier.put { with(real) { val x = min(56.dp.toPx(), slots.min()); Rect(Offset(left(at.value) - x / 2, mix(8.dp.toPx(), (row() - 32.dp.toPx()) / 2, slim.value)), Size(x, 32.dp.toPx())) } }.graphicsLayer { alpha = lit * (1 - slim.value) }.background(Color.White.copy(alpha = 0.16f), CircleShape))
                for ((n, t) in tabs.withIndex()) key(t) {
                    val on = t == d.tab; val c by animateColorAsState(if (on) Color.White else Color(0xFFB8B8BA), tween(160), label = "tab")
                    val shows = on || d.tab == null && n == 0
                    Column(Modifier.put { with(real) { val r = pill(); val cw = if (slim.value > 0.5f) r.width else slots[n]; Rect(Offset(left(n.toFloat()) - cw / 2, 0f), Size(cw, r.height)) } }.graphicsLayer { alpha = if (shows) 1f else (1 - slim.value * 1.8f).coerceAtLeast(0f) }
                        .then(if (d.slim) Modifier.clearAndSetSemantics { } else Modifier.press(null, 0.92f, role = Role.Tab) { d.select(t) }.semantics { selected = on }), horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(t.icon, 24.dp, c, Modifier.graphicsLayer { translationY = mix(12.dp.toPx(), (row() - 24.dp.toPx()) / 2, slim.value) })
                        Words(t.title, name, c, Modifier.graphicsLayer { translationY = 18.dp.toPx(); scaleX = fit; scaleY = fit; alpha = (1 - slim.value * 2.5f).coerceAtLeast(0f) }.wrapContentWidth(unbounded = true))
                    }
                }
            }
            val find = d.tab == null
            Box(Modifier.put { with(real) { val r = row(); Rect(Offset(w - r, h - r), Size(r, r)) } }.onPlaced { Spots.put("search", it) }.press(Say.search, 0.9f, role = Role.Tab) { d.select(null) }.semantics { selected = find }.dropShadow(CircleShape, shadow).background(if (find) Color.White else panel, CircleShape), Alignment.Center) { Icon(R.drawable.ic_search, 26.dp, if (find) Color.Black else Color.White) }
            if (has || here.value > 0.01f) Box(Modifier.graphicsLayer { alpha = here.value.coerceIn(0f, 1f); translationY = (1 - here.value) * 40.dp.toPx() }.put {
                with(real) { val s = slim.value; val r = row(); val x = mix(0f, r + gap, s); val tall = mix(56.dp.toPx(), r, s); Rect(Offset(x, mix(h - 64.dp.toPx() - gap - 56.dp.toPx(), h - r, s)), Size(mix(w, w - 2 * (r + gap), s), tall)) }
            }) { Small(d) { slim.value } }
        }
    }
}

@Composable private fun Small(d: Deck, slim: () -> Float) {
    val now = music.song ?: music.queue.firstOrNull(); var last by remember { mutableStateOf(now) }; if (now != null) last = now
    val q = last ?: return; val on = music.player.playing
    val drop = remember { Animatable(0f) }; val far = with(LocalDensity.current) { 96.dp.toPx() }
    LaunchedEffect(now == null) { if (now != null) drop.to(0f, spring(0.36f, 0.16f)) else drop.to(far, tween(160)) }
    val pull = androidx.compose.foundation.gestures.rememberDraggableState { y -> d.motion.launch { drop.snapTo((drop.value + y).coerceAtLeast(0f)) } }
    val pop = remember { Animatable(1f) }
    LaunchedEffect(d.landed) { if (d.landed > 0 && !calm) { pop.snapTo(1.28f); pop.to(1f, spring(0.5f, 0.35f)) } }
    Row(Modifier.fillMaxSize().graphicsLayer { if (!calm) translationY = drop.value; alpha = 1 - (drop.value / far).coerceIn(0f, 1f) }
        .draggable(pull, androidx.compose.foundation.gestures.Orientation.Vertical, enabled = now != null, onDragStopped = { v -> if (drop.value > far * 0.36f || drop.value > far * 0.09f && v > far * 5) d.putAway() else d.motion.launch { drop.to(0f, spring(0.36f, 0.16f)) } })
        .press(small = 0.98f, hint = Say.openAlbum) { d.openPlaying() }.semantics(mergeDescendants = true) { contentDescription = "${q.track.title}, ${q.artist}"; customActions = listOf(androidx.compose.ui.semantics.CustomAccessibilityAction(Say.stop) { d.putAway(); true }) }.dropShadow(CircleShape, shadow).clip(CircleShape).background(raised).padding(start = 10.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.graphicsLayer { scaleX = pop.value; scaleY = pop.value }.spot(Spots.BAR)) { CoverArt(q.album, Modifier.size(38.dp), shape = RoundedCornerShape(8.dp)) }
        AnimatedContent(q, Modifier.weight(1f).padding(start = 11.dp, end = 4.dp), { fadeIn(tween(200)) togetherWith fadeOut(tween(160)) }, contentKey = { it.id }, label = "song") { s ->
            Column { Words(s.track.title, round(15, 600)); Words(s.artist, round(14), Color(0xFFC4C4C4)) }
        }
        Box(Modifier.size(48.dp).press(if (on) Say.pause else Say.play, 0.86f) { Touch.tap(); music.toggle() }, Alignment.Center) { Swap(if (on) R.drawable.ic_pause else R.drawable.ic_play_arrow, 28.dp, Color.White) }
        if (music.song != null) Box(Modifier.layout { m, _ -> val x = m.measure(Constraints.fixed(48.dp.roundToPx(), 48.dp.roundToPx())); layout((x.width * (1 - slim())).roundToInt().coerceAtLeast(0), x.height) { x.place(0, 0) } }.graphicsLayer { alpha = (1 - slim() * 2).coerceIn(0f, 1f) }.press(Say.next, 0.86f, enabled = !d.slim) { Touch.tap(); music.next() }, Alignment.Center) { Icon(R.drawable.ic_fast_forward, 26.dp) }
    }
}

@Composable fun Swap(icon: Int, side: Dp, colour: Color) {
    AnimatedContent(icon, transitionSpec = {
        if (calm) fadeIn(tween(160)) togetherWith fadeOut(tween(160)) else (fadeIn(tween(120)) + androidx.compose.animation.scaleIn(spring(0.3f, 0.2f), 0.5f)) togetherWith (fadeOut(tween(90)) + androidx.compose.animation.scaleOut(tween(120), 0.5f))
    }, label = "icon") { Icon(it, side, colour) }
}

@Composable private fun Notice(d: Deck, top: Dp) {
    val off = music.offline; val t = if (off) Say.offline else if (music.library.albums.isEmpty()) null else music.trouble
    var said by remember { mutableStateOf(t ?: "") }; if (t != null) said = t
    val p by animateFloatAsState(if (t != null) 1f else 0f, spring(0.5f, if (t != null) 0.25f else 0f), label = "notice"); val pop = remember { Animatable(1f) }; val glow = remember { Animatable(0f) }
    LaunchedEffect(d.pointed) { if (d.pointed > 0) { launch { glow.snapTo(1f); glow.to(0f, tween(900)) }; if (!calm) { pop.snapTo(1.25f); pop.to(1f, spring(0.6f, 0.3f)) } } }
    if (p > 0) Box(Modifier.fillMaxWidth().offset(y = top - 13.dp).height(18.dp).graphicsLayer { alpha = p.coerceIn(0f, 1f); if (!calm) { val s = mix(0.7f, 1f, p) * pop.value; scaleX = s; scaleY = s; translationY = (1 - p) * -14.dp.toPx() } }.semantics { liveRegion = LiveRegionMode.Polite }, Alignment.Center) {
        val c = androidx.compose.ui.graphics.lerp(grey, Color.White, glow.value)
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) { if (off) Icon(R.drawable.ic_wifi_off, 14.dp, c); Words(said, round(13, 600), c) }
    }
}

@Composable private fun FlightView(d: Deck) {
    val f = d.flight ?: return; val p = remember(f) { Animatable(0f) }; var to by remember(f) { mutableStateOf<Rect?>(null) }
    LaunchedEffect(f) {
        androidx.compose.runtime.withFrameNanos { }
        to = Spots.of(if (d.room != null) "queue" else Spots.BAR)
        if (to != null) p.to(1f, tween(460, easing = androidx.compose.animation.core.CubicBezierEasing(0.5f, 0f, 0.3f, 1f)))
        if (d.flight === f) { d.landing(); d.flight = null }
    }
    val side = minOf(f.from.width, with(LocalDensity.current) { 120.dp.toPx() })
    Box(Modifier.graphicsLayer {
        val t = to; val v = p.value; val e = if (t == null) f.from.center else { val a = f.from.center; val b = t.center; Offset(mix(a.x, b.x, v), mix(a.y, b.y, v) - kotlin.math.sin(v * Math.PI.toFloat()) * 40.dp.toPx()) }
        val s = mix(1f, (t?.width ?: side).coerceAtMost(side) / side, v); translationX = e.x - side / 2; translationY = e.y - side / 2; scaleX = s; scaleY = s; alpha = if (v > 0.9f) (1 - v) * 10 else 1f
    }.size(with(LocalDensity.current) { side.toDp() }).dropShadow(RoundedCornerShape(coverCorner), shadow)) { CoverArt(f.album, Modifier.fillMaxSize()) }
}
