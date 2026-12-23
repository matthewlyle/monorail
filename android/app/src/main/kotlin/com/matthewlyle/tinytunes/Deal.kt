package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** The last look at the old library. Without `sheet`, Settings was closed and it only fades. */
class Dealt(val picture: ImageBitmap, val sheet: Rect?, val cards: List<Piles.Heap>, val from: Rect?, val filled: Int)

/** What's on Home stays hidden until its cover has been dealt. */
object Landing {
    var times by mutableStateOf<Map<String, Float>?>(null)
    var now by mutableFloatStateOf(0f)
    private fun since(k: String) = times?.get(k)?.let { now - it }
    fun hides(k: String) = since(k)?.let { it < 0 } == true
    fun words(k: String) = since(k)?.let { ease((it + 0.26f) / 0.3f) } ?: 1f
    /** The large tile's colours open out from its cover. */
    fun opens(k: String) = since(k)?.let { easeOut.transform(((it + 0.26f) / 0.45f).coerceIn(0f, 1f)) } ?: 1f
    /** Until its cover has landed, in seconds. */
    fun left(k: String) = times?.get(k)?.let { it - now } ?: 0f
    val names get() = if (times == null) 1f else ease((now - 0.7f) / 0.3f)
}

/** A place on Home that a cover can land on. */
class Seat(val key: String, val e: Entry, val r: Rect)
/** The ones that can be seen, one from each row in turn. */
fun seats(d: Deck, window: IntSize): List<Seat> {
    val home = d.roots.getValue(Tab.Home)
    return home.shelves.filter { it.shape == Shape.Hero || it.shape == Shape.Row }.flatMapIndexed { s, shelf -> shelf.entries.take(8).mapIndexedNotNull { i, e ->
        val k = Spots.key(home, shelf.name, e.key)
        Spots.of(k)?.takeIf { it.left < window.width && it.top < window.height }?.let { i * 2 + s to Seat(k, e, it) }
    } }.sortedBy { it.first }.take(16).map { it.second }
}

/** The new library's pile lifts out of Settings, the sheet drops away, and the covers are dealt into Home. A touch finishes it early. */
@Composable fun DealView(d: Deck) { d.dealt?.let { key(it) { Dealing(d, it) } } }

@Composable private fun Dealing(d: Deck, x: Dealt) {
    val window = LocalWindowInfo.current.containerSize; val g = LocalDensity.current.density
    class Deal(val seat: Seat, val mine: Piles.Heap?)
    var dealing by remember { mutableStateOf<List<Deal>?>(null) }
    val page = remember { Animatable(1f) }; val drop = remember { Animatable(0f) }
    val lift = remember { List(16) { Animatable(0f) } }; val deal = remember { List(16) { Animatable(0f) } }
    fun leaves(i: Int) = 0.5f + 0.045f * i
    fun lands(i: Int) = leaves(i) + 0.56f
    LaunchedEffect(Unit) {
        try {
            // If the new library doesn't open after all, nothing is left hanging.
            withTimeoutOrNull(3000) { snapshotFlow { music.filled != x.filled || music.refusal != null }.first { it } }
            val opened = music.filled != x.filled
            if (opened) d.toHome()
            repeat(3) { withFrameNanos { } }
            if (!opened || x.sheet == null) return@LaunchedEffect paced { page.animateTo(0f, tween(300)) }
            val left = x.cards.toMutableList()
            val l = seats(d, window).map { s ->
                val mine = if (s.e.look == Look.Cover || s.e.look == Look.Hero) left.find { it.id == s.e.covers[0].id } else null
                left.remove(mine)
                Deal(s, mine)
            }
            Landing.now = 0f
            Landing.times = l.mapIndexed { i, s -> s.seat.key to lands(i) }.toMap()
            dealing = l
            val all = 0.5f + 0.045f * l.size + 0.75f
            paced { coroutineScope {
                launch { androidx.compose.animation.core.animate(0f, all, animationSpec = tween((all * 1000).toInt(), easing = LinearEasing)) { v, _ -> Landing.now = v } }
                suspend fun wait(s: Float) = delay((s * 1000 * Checks.slow).toLong())
                launch { wait(0.1f); page.animateTo(0f, tween(250)) }
                launch { wait(0.12f); drop.animateTo(1f, spring(0.5f)) }
                launch { wait(0.85f); Touch.soft() }
                for (i in l.indices) {
                    launch { wait(0.04f + 0.005f * i); lift[i].animateTo(1f, spring(0.46f, 0.12f)) }
                    launch { wait(leaves(i)); deal[i].animateTo(1f, spring(0.5f, 0.14f, 0.002f)) }
                }
            } }
        } finally { Landing.times = null; if (d.dealt === x) d.dealt = null }
    }
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { if (dealing != null) d.dealt = null } }) {
        val l = dealing; val s = x.sheet; val p = x.picture
        if (s == null) Box(Modifier.fillMaxSize().graphicsLayer { alpha = page.value }.drawBehind { drawImage(p) })
        else {
            val top = s.top.toInt()
            Box(Modifier.fillMaxSize().graphicsLayer { alpha = page.value }.drawBehind { drawImage(p, IntOffset.Zero, IntSize(p.width, top), IntOffset.Zero, IntSize(p.width, top)) })
            Box(Modifier.graphicsLayer { translationY = s.top + drop.value * (s.height + 40 * g) }.size((window.width / g).dp, (s.height / g).dp).clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)).drawBehind {
                drawImage(p, IntOffset(0, top), IntSize(p.width, p.height - top), IntOffset.Zero, IntSize(p.width, p.height - top))
                // The pile is in the air now.
                if (l != null && x.from != null) { val r = x.from.translate(0f, -s.top).inflate((if (x.from.width > 60 * g) 20 else 8) * g); drawRoundRect(rowColour, r.topLeft, r.size, CornerRadius(12 * g)) }
            })
        }
        if (l == null) return@Box
        // Covers that Home doesn't show first sink back with the sheet.
        if (x.from != null) for (c in x.cards) if (l.none { it.mine === c }) Image(c.image, null, Modifier.graphicsLayer {
            translationX = x.from.left; translationY = x.from.top; rotationZ = Piles.angle(c.lean); alpha = 1 - ease(Landing.now / 0.1f)
        }.size((x.from.width / g).dp).clip(RoundedCornerShape((x.from.width / g * 0.045f).dp)), contentScale = ContentScale.Crop)
        // The bar stays in front of covers landing under it.
        val bar = remember(l) { Path().apply { for (k in listOf("tabs", "search")) Spots.of(k)?.let { addRoundRect(RoundRect(it, CornerRadius(it.height / 2))) } } }
        Box(Modifier.fillMaxSize().drawWithContent { if (Landing.now > 0.5f) clipPath(bar, ClipOp.Difference) { this@drawWithContent.drawContent() } else drawContent() }) {
            for (i in l.indices.reversed()) {
                val seat = l[i].seat; val r = seat.r; val e = seat.e; val mine = l[i].mine
                val shape = if (e.look == Look.Face) CircleShape else RoundedCornerShape(coverCorner)
                Box(Modifier.graphicsLayer {
                    val mid = Offset(window.width / 2f + Piles.angle(i) * 2, window.height * 0.4f - i * 1.2f * g); val start = x.from?.center ?: mid
                    val a = lift[i].value; val b = deal[i].value; val lean = Piles.angle(mine?.lean ?: i)
                    val w = mix(mix(x.from?.width ?: (90 * g), 150 * g, a), r.width, b)
                    translationX = mix(mix(start.x, mid.x, a), r.center.x, b) - r.width / 2; translationY = mix(mix(start.y, mid.y, a), r.center.y, b) - r.height / 2
                    scaleX = w / r.width; scaleY = scaleX; rotationZ = lean * mix(1f, 0.6f, a) * (1 - b)
                    // The page's own cover takes over, behind the bar if that's where it is.
                    alpha = (if (mine != null && x.from != null) 1f else ease((Landing.now - 0.08f) / 0.14f)) * (1 - ease((Landing.now - lands(i)) / 0.12f))
                }.size((r.width / g).dp, (r.height / g).dp).then(if (e.look == Look.Stack) Modifier else Modifier.dropShadow(shape) { radius = 12 * g; offset = Offset(0f, 8 * g); alpha = 0.45f * (1 - ease((Landing.now - leaves(i) - 0.2f) / 0.36f)) })) {
                    if (mine != null) Image(mine.image, null, Modifier.fillMaxSize().clip(shape), contentScale = ContentScale.Crop)
                    else Covers(if (e.look == Look.Hero) e.copy(look = Look.Cover) else e, Modifier.fillMaxSize())
                }
            }
        }
    }
}
