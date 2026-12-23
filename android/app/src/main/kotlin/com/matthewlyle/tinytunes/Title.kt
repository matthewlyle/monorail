package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The page's title while you change tab. Letters both names share travel to their new places, and the rest blur out and in around them. At rest, the page's own words take over again. */
object Flying {
    var on by mutableStateOf(false)
    var from: Shown? = null
    class Shown(val text: String, val count: Int?, val buttons: Int, val drop: Float)

    /** What a page says at its top, unless it's scrolled away. */
    fun shown(p: Page): Shown? {
        if (p.deep || p.kind == Kind.Find || p.list.firstVisibleItemIndex > 0 || p.list.firstVisibleItemScrollOffset > 60) return null
        val s = p.sift
        return Shown(if (p.isHome) music.libraryName else p.title, p.count, if (p.isHome) 1 else (if (s?.canFilter == true) 1 else 0) + if (s?.canSort == true) 1 else 0, -p.list.firstVisibleItemScrollOffset.toFloat())
    }

    /** The longest run of letters both words have, in order, so none of them cross. From a place in the new word to one in the old. */
    fun shared(a: String, b: String): Map<Int, Int> {
        val d = Array(a.length + 1) { IntArray(b.length + 1) }; val out = HashMap<Int, Int>()
        for (i in a.indices.reversed()) for (j in b.indices.reversed()) d[i][j] = if (a[i] == b[j]) d[i + 1][j + 1] + 1 else maxOf(d[i + 1][j], d[i][j + 1])
        var i = 0; var j = 0
        while (i < a.length && j < b.length) if (a[i] == b[j]) { out[j] = i; i++; j++ } else if (d[i + 1][j] >= d[i][j + 1]) i++ else j++
        return out
    }
}

private class Letter(val c: String, x: Float, y: Float, shows: Boolean, look: TextLayoutResult, val colour: Color = Color.White) {
    var look by mutableStateOf(look)
    val x = Animatable(x); val y = Animatable(y); val alpha = Animatable(if (shows) 1f else 0f); val scale = Animatable(if (shows) 1f else 0.7f); val blur = Animatable(if (shows) 0f else 1f)
}

@Composable fun TitleFlight(d: Deck, top: Dp) {
    val measure = rememberTextMeasurer(); val density = LocalDensity.current; val width = LocalWindowInfo.current.containerSize.width.toFloat()
    val letters = remember { mutableStateListOf<Letter>() }; var number by remember { mutableStateOf<Letter?>(null) }; val state = remember { arrayOf<String?>(null) }
    val high = Type.tall(44, 34)
    LaunchedEffect(d.tab) {
        val was = Flying.from; Flying.from = null
        val to = Flying.shown(d.page)
        if (calm || was == null && to == null && !Flying.on) return@LaunchedEffect
        val left = with(density) { 20.dp.toPx() }; val mid = with(density) { (top + 4.dp + high / 2).toPx() }
        fun set(s: Flying.Shown) = headFit(s.text, s.count, s.buttons, false, width, measure, density).let { f -> f to measure.measure(s.text, f.style, maxLines = 1, softWrap = false, density = density) }
        fun one(c: String, f: HeadFit) = measure.measure(c, f.style, density = density)
        fun digits(n: Int) = measure.measure("%,d".format(n), round(20, digits = true), density = density)
        val rest = with(density) { 10.dp.toPx() to 2.5.dp.toPx() }
        if (!Flying.on || state[0] == null) {
            letters.clear(); number = null
            was?.let { s -> val (f, l) = set(s); s.text.forEachIndexed { i, c -> letters += Letter(c.toString(), left + l.getBoundingBox(i).left, mid - l.size.height / 2f + s.drop, true, one(c.toString(), f)) }
                s.count?.let { n -> number = digits(n).let { Letter("#", left + l.size.width + rest.first, mid - it.size.height / 2f + rest.second + s.drop, true, it, grey) } } }
        }
        val old = letters.toList(); val word = to?.text ?: ""
        val keep = Flying.shared(old.joinToString("") { it.c }, word)
        state[0] = word
        Flying.on = true
        paced {
            fun leave(l: Letter, after: Long) = launch { delay((after * Checks.slow).toLong()); launch { l.x.animateTo(l.x.value - 14, spring(0.24f)) }; launch { l.blur.animateTo(1f, tween(160)) }; launch { l.scale.animateTo(0.75f, spring(0.24f)) }; l.alpha.animateTo(0f, tween(160)); letters.remove(l); if (number === l) number = null }
            fun CoroutineScope.move(l: Letter, x: Float, y: Float) { launch { l.x.animateTo(x, spring(0.36f, 0.28f)) }; launch { l.y.animateTo(y, spring(0.36f, 0.28f)) }; launch { l.alpha.animateTo(1f, tween(100)) }; launch { l.scale.animateTo(1f, spring(0.3f)) }; launch { l.blur.animateTo(0f, tween(100)) } }
            fun enter(l: Letter, after: Long) = launch { val x = l.x.value; l.x.snapTo(x + 24); delay((after * Checks.slow).toLong()); launch { l.x.animateTo(x, spring(0.3f)) }; launch { l.scale.animateTo(1f, spring(0.3f)) }; launch { l.blur.animateTo(0f, tween(260)) }; l.alpha.animateTo(1f, tween(170)) }
            old.forEachIndexed { i, l -> if (i !in keep.values) leave(l, 7L * i) }
            if (to != null) {
                val (f, l) = set(to); val y = mid - l.size.height / 2f + to.drop
                letters.clear(); letters += old.filterIndexed { i, _ -> i !in keep.values }
                word.forEachIndexed { j, c ->
                    val x = left + l.getBoundingBox(j).left; val k = keep[j]
                    if (k != null) { val o = old[k]; o.look = one(o.c, f); letters += o; move(o, x, y) } else { val o = Letter(c.toString(), x, y, false, one(c.toString(), f)); letters += o; enter(o, 10 + 14L * j) }
                }
                val n = number; val c = to.count
                if (c == null) n?.let { leave(it, 0) } else {
                    val g = digits(c); val x = left + l.size.width + rest.first; val ny = mid - g.size.height / 2f + rest.second + to.drop
                    if (n == null) { val o = Letter("#", x, ny, false, g, grey); number = o; enter(o, 100) } else {
                        val a = was?.count ?: c
                        move(n, x, ny)
                        launch { Animatable(0f).animateTo(1f, tween(320, easing = easeOut)) { n.look = digits((a + (c - a) * value).toInt()) } }
                    }
                }
            } else number?.let { leave(it, 0) }
            delay((620 * Checks.slow).toLong())
        }
        Flying.on = false
        letters.clear(); number = null; state[0] = null
    }
    // Scrolling lets the page's own title take over at once.
    LaunchedEffect(d.page.list.isScrollInProgress) { if (d.page.list.isScrollInProgress && Flying.on) { Flying.on = false; letters.clear(); number = null; state[0] = null } }
    if (Flying.on) Box(Modifier.clearAndSetSemantics { }) { for (l in letters + listOfNotNull(number)) key(l) { Glyph(l) } }
}

@Composable private fun Glyph(l: Letter) {
    val look = l.look; val d = LocalDensity.current; val pad = 14.dp
    Box(Modifier.graphicsLayer {
        translationX = l.x.value - pad.toPx(); translationY = l.y.value - pad.toPx(); alpha = l.alpha.value; scaleX = l.scale.value; scaleY = l.scale.value
        val b = l.blur.value * 7.dp.toPx()
        renderEffect = if (b > 0.4f) BlurEffect(b, b, TileMode.Decal) else null
    }.size(with(d) { look.size.width.toDp() } + pad * 2, with(d) { look.size.height.toDp() } + pad * 2).drawBehind { drawText(look, l.colour, androidx.compose.ui.geometry.Offset(pad.toPx(), pad.toPx())) })
}
