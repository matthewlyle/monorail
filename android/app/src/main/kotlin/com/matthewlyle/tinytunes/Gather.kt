package com.matthewlyle.tinytunes

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** A playlist being made. `top` makes up its picture, one cover or four, and `rest` lands under it. `from` is where the picture is now, and `leave` is where it goes, with its corners there. */
class Gathering(val title: String, val songs: Int, val top: List<Album>, val rest: List<Album>, val from: Rect?, val leave: suspend () -> Pair<Rect, Float>?, val finish: () -> Unit)

/** Its covers, already read. It can't wait for slow ones, so those stay as their colour. */
suspend fun Music.pieces(l: List<Track>): Pair<List<Album>, List<Album>> {
    val all = l.map { it.album }.distinct().take(12).mapNotNull(byID::get); val top = if (all.size < 4) 1 else 4
    withTimeoutOrNull(1500) { coroutineScope { all.mapIndexed { i, a -> async { art.cover(a, if (i == 0 && top == 1) Art.LARGE else Art.SMALL) } }.awaitAll() } }
    return all.take(top) to all.drop(top)
}

private val glide = CubicBezierEasing(0.2f, 0.9f, 0.2f, 1f)
private const val STEP = 0.052f

private class Tossed(val album: Album, val start: Offset, val small: Float, val turn: Float, val to: Rect, val under: Boolean, val wait: Float, val fades: Boolean, val shape: RoundedCornerShape) { val go = Animatable(0f); val show = Animatable(if (fades) 0f else 1f) }
private class Letter0(val look: TextLayoutResult, val at: Offset, val wait: Float) { val go = Animatable(0f); val show = Animatable(0f) }

@Composable fun GatherView(d: Deck) { d.gather?.let { key(it) { Gathered(it) } } }

/** The covers fly in and square up into its picture, its name comes up, and it leaves for where it lives. A touch gets on with it. */
@Composable private fun Gathered(x: Gathering) {
    val window = LocalWindowInfo.current.containerSize; val density = LocalDensity.current; val g = density.density; val w = window.width.toFloat(); val h = window.height.toFloat()
    val side = min(250 * g, w - 100 * g); val box = Rect(Offset((w - side) / 2, (h - side) * 0.35f), Size(side, side)); val one = x.top.size == 1
    val c = music.colours(x.top.firstOrNull()); val wash = remember { music.art.wash(x.top.firstOrNull(), c) }
    fun part(i: Int, r: Rect) = if (one) r else Rect(Offset(r.left + i % 2 * r.width / 2, r.top + i / 2 * r.height / 2), Size(r.width / 2, r.height / 2))
    val cards = remember {
        (x.rest + x.top).mapIndexed { i, a ->
            val n = i - x.rest.size; val under = n < 0; val to = if (under) box else part(n, box); val angle = i * 2.4f + 0.6f; val from = x.from?.takeIf { !under }?.let { part(n, it) }
            Tossed(a, from?.center ?: (to.center + Offset(cos(angle) * 330 * g, sin(angle) * 264 * g)), from?.let { it.width / to.width } ?: 0.34f, if (from != null) 0f else (if (i % 2 == 0) -1 else 1) * (14f + i * 3), to, under,
                if (under) i * STEP else x.rest.size * STEP * 0.75f + n * 0.07f, from == null, if (under || one) RoundedCornerShape(coverCorner) else coverCorner.let { k -> RoundedCornerShape(if (n == 0) k else 0.dp, if (n == 1) k else 0.dp, if (n == 3) k else 0.dp, if (n == 2) k else 0.dp) })
        }
    }
    val there = cards.maxOf { it.wait } + 0.43f
    // It has to fit on one line, so large text gets only a little larger here.
    val fixed = Density(g, density.fontScale.coerceAtMost(1.3f)); val measure = rememberTextMeasurer()
    val letters = remember {
        val room = w - 48 * g; val wide = measure.measure(x.title, round(34, 700), softWrap = false, density = fixed).size.width; val style = round((34 * min(1f, room / wide)).coerceAtLeast(20f), 700)
        val all = measure.measure(x.title, style, TextOverflow.Ellipsis, softWrap = false, maxLines = 1, constraints = Constraints(maxWidth = room.toInt()), density = fixed); val left = (w - all.size.width) / 2; val y = box.bottom + 24 * g
        // Scripts whose letters join come up as a whole.
        if (all.hasVisualOverflow || x.title.any { it.code >= 0x590 }) listOf(Letter0(all, Offset(left, y), there))
        else x.title.mapIndexedNotNull { i, l -> if (l == ' ') null else Letter0(measure.measure(l.toString(), style, density = fixed), Offset(left + all.getBoundingBox(i).left, y), there + min(i * 0.026f, 0.36f)) }
    }
    var skip by remember { mutableStateOf(false) }; var whole by remember { mutableStateOf(false) }; var leaving by remember { mutableStateOf(false) }; var to by remember { mutableStateOf<Pair<Rect, Float>?>(null) }; var n by remember { mutableIntStateOf(1) }
    val dark = remember { Animatable(if (x.from != null) 0.5f else 0f) }; val glow = remember { Animatable(0f) }; val number = remember { Animatable(0f) }; val off = remember { Animatable(0f) }; val fade = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        suspend fun wait(s: Float) = delay((s * 1000 * Checks.slow).toLong())
        try {
            paced {
                val all = launch {
                    launch { dark.animateTo(1f, tween(200)) }
                    launch { wait(0.42f); glow.animateTo(1f, tween(600)) }
                    for (k in cards) launch {
                        wait(k.wait)
                        if (k.fades) launch { k.show.animateTo(1f, tween(90)) }
                        if (!k.under) launch { wait(0.24f); Touch.tap() }
                        k.go.animateTo(1f, if (k.under) tween(620, easing = glide) else spring(0.46f, if (k.fades) 0.36f else 0.3f))
                    }
                    for (l in letters) launch { wait(l.wait); launch { l.show.animateTo(1f, tween(120)) }; l.go.animateTo(1f, spring(0.4f, 0.4f)) }
                    launch { wait(there); Touch.done(); wait(0.26f); number.animateTo(1f, tween(260)) }
                    launch { wait(there + 0.33f); whole = true }
                    launch { animate(1f, x.songs.toFloat(), animationSpec = tween(((there + 0.75f) * 1000).toInt(), easing = LinearEasing)) { v, _ -> n = v.toInt() } }
                }
                withTimeoutOrNull(((there + 1.6f) * 1000 * Checks.slow).toLong()) { snapshotFlow { skip }.first { it } }
                all.cancel()
                whole = true; leaving = true
                launch { fade.animateTo(1f, tween(360)) }
                to = x.leave()
                off.animateTo(1f, spring(if (to != null) 0.46f else 0.25f, if (to != null) 0.14f else 0f))
            }
        } finally { x.finish() }
    }
    BackHandler { skip = true }
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { skip = true } }.clearAndSetSemantics { }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = 0.88f * dark.value * (1 - fade.value) }.background(Color.Black))
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = glow.value * (1 - fade.value) }.drawBehind { wash(wash) })
        if (!leaving) for (k in cards) key(k) {
            Box(Modifier.graphicsLayer {
                val p = k.go.value; val at = Offset(mix(k.start.x, k.to.center.x, p), mix(k.start.y, k.to.center.y, p))
                translationX = at.x - k.to.width / 2; translationY = at.y - k.to.height / 2; val s = mix(k.small, 1f, p); scaleX = s; scaleY = s; rotationZ = k.turn * (1 - p); alpha = k.show.value
            }.size((k.to.width / g).dp)) { CoverArt(k.album, Modifier.fillMaxSize(), if (one && !k.under) Art.LARGE else Art.SMALL, k.shape) }
        }
        if (whole) Box(Modifier.graphicsLayer {
            val t = to; val v = off.value; val r = if (t == null) box else mix(box, t.first, v); translationX = r.center.x - side / 2; translationY = r.center.y - side / 2; val s = r.width / side; scaleX = s; scaleY = s
            if (t == null) alpha = (1 - v).coerceIn(0f, 1f)
        }.size((side / g).dp).dropShadow(RoundedCornerShape(coverCorner)) { radius = 30 * g; offset = Offset(0f, 20 * g); alpha = 0.4f * (1 - fade.value) }.graphicsLayer { val t = to; clip = true; shape = RoundedCornerShape((if (t == null) 6f else mix(6f, t.second * side / t.first.width, off.value.coerceIn(0f, 1f))).coerceAtLeast(0f).dp) }) {
            Four(x.top, Modifier.fillMaxSize(), 0.dp, if (one) Art.LARGE else Art.SMALL)
        }
        val gone = { (1 - fade.value * 2.6f).coerceIn(0f, 1f) }
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = gone() }.drawBehind {
            for (l in letters) if (l.show.value > 0) withTransform({ translate(l.at.x, l.at.y + l.look.size.height * 0.4f * (1 - l.go.value)); val s = mix(0.8f, 1f, l.go.value); scale(s, s, Offset(l.look.size.width / 2f, l.look.size.height / 2f)) }) { drawText(l.look, c.ink, alpha = l.show.value) }
        })
        Words(count(n, "song"), round(20, digits = true, align = TextAlign.Center), c.dim, Modifier.graphicsLayer { translationY = box.bottom + 24 * g + (letters.firstOrNull()?.look?.size?.height ?: 0) + 6 * g; alpha = number.value * gone() }.fillMaxWidth())
    }
}
