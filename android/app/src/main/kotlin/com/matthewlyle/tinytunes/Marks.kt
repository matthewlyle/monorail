package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin

/** A small ring that turns while a song arrives. */
@Composable fun Spinner(colour: Color, modifier: Modifier = Modifier, side: Dp = 17.dp) {
    val turn = remember { Animatable(0f) }
    LaunchedEffect(Unit) { if (!calm) while (true) { turn.snapTo(0f); turn.to(360f, tween(900, easing = LinearEasing)) } }
    Box(modifier.size(side).drawBehind {
        val s = Stroke(2.4.dp.toPx(), cap = StrokeCap.Round); val i = 1.7.dp.toPx(); val b = Size(size.width - 2 * i, size.height - 2 * i)
        drawArc(colour.copy(alpha = 0.25f), 0f, 360f, false, Offset(i, i), b, style = s)
        drawArc(colour, turn.value - 90, 90f, false, Offset(i, i), b, style = s)
    })
}

/** The bars beside the playing song. They stop where they are when it's paused. */
@Composable fun Bars(colour: Color, moving: Boolean, modifier: Modifier = Modifier) {
    val time = remember { floatArrayOf(0f) }
    val lift by animateFloatAsState(if (moving) 1f else 0f, spring(0.35f), label = "bars")
    var frame by remember { mutableStateOf(0L) }
    LaunchedEffect(moving) { if (moving && !calm) { var was = 0L; while (true) withFrameNanos { n -> if (was != 0L) time[0] += (n - was) / 1e9f / Checks.slow; was = n; frame = n } } }
    Box(modifier.size(17.dp, 16.dp).drawBehind {
        frame
        val w = 3.dp.toPx(); val gap = (size.width - 4 * w) / 3
        for (i in 0..3) {
            val t = time[0] * 2 * PI.toFloat(); val s = 0.5f + 0.5f * sin(t * (0.9f + 0.23f * i) + i * 1.9f) * (0.7f + 0.3f * sin(t * 0.37f + i))
            val h = mix(3.dp.toPx(), size.height * (0.28f + 0.72f * s.coerceIn(0f, 1f)), if (calm && moving) 0.7f else lift)
            drawRoundRect(colour, Offset(i * (w + gap), size.height - h), Size(w, h), CornerRadius(w / 2))
        }
    })
}

/** What TalkBack says about a song's download. */
fun Keep.words(here: Boolean = true): String? = when (this) {
    Keep.None -> null
    Keep.Going -> "Downloading"
    Keep.Waiting -> if (music.downloads.needsWiFi) "Waiting for Wi-Fi" else "Waiting"
    Keep.Stuck -> "Couldn't be downloaded"
    Keep.Full -> "No space left"
    Keep.Done -> if (here) "Downloaded" else null
}

/** Whether one song is on this phone, or on its way. */
@Composable fun SongMark(k: Keep, colour: Color, modifier: Modifier = Modifier, spins: Boolean = true, saysHere: Boolean = true) {
    when (k) {
        Keep.None -> {}
        Keep.Going -> if (spins) Spinner(colour, modifier)
        Keep.Done -> if (saysHere) Box(modifier.size(17.dp).background(colour, CircleShape), Alignment.Center) { Icon(R.drawable.ic_arrow_downward, 13.dp, Color.Black) }
        Keep.Waiting -> Icon(if (music.downloads.needsWiFi) R.drawable.ic_wifi else R.drawable.ic_wifi_off, 17.dp, colour, modifier)
        Keep.Stuck -> Icon(R.drawable.ic_sync_problem, 17.dp, colour, modifier)
        Keep.Full -> Icon(R.drawable.ic_error, 17.dp, colour, modifier)
    }
}

/** Downloads what Room shows. It says how far it is and fills as songs arrive, and stays full once they're all here. `small` goes from 0, with its words, to 1, only its icon. */
@Composable fun KeepButton(r: Record, c: Colours, small: () -> Float, modifier: Modifier = Modifier, arrived: () -> Unit) {
    val d = music.downloads; val k = d.state(r); val p by animateFloatAsState(when (k.state) { Keep.None -> 0f; Keep.Done -> 1f; else -> d.progress(r) }, tween(300, easing = LinearEasing), label = "kept")
    var settled by remember(r) { mutableStateOf(k.state == Keep.Done) }
    val was = remember(r) { arrayOf(k.state) }; val pop = remember(r) { Animatable(1f) }
    LaunchedEffect(k.state) {
        val before = was[0]; was[0] = k.state
        if (before == k.state) return@LaunchedEffect
        if (k.state == Keep.Stuck || k.state == Keep.Full) Touch.no()
        if (k.state != Keep.Done) { settled = false; return@LaunchedEffect }
        if (before == Keep.None) { settled = true; return@LaunchedEffect }
        settled = false
        Touch.done(); announce("Downloaded ${r.title}"); arrived()
        if (!calm) { pop.snapTo(0.86f); pop.to(1f, spring(0.55f, 0.45f)) }
        delay(1400)
        settled = true
    }
    val (icon, text) = when (k.state) {
        Keep.None -> R.drawable.ic_arrow_downward to "Download"
        Keep.Going -> R.drawable.ic_arrow_downward to "${minOf(k.done + 1, k.of)} of ${k.of}"
        Keep.Waiting -> (if (d.needsWiFi) R.drawable.ic_wifi else R.drawable.ic_wifi_off) to if (d.needsWiFi) "Waiting for Wi-Fi" else "Waiting"
        Keep.Stuck -> R.drawable.ic_refresh to "Try again"
        Keep.Full -> R.drawable.ic_error to "No space left"
        Keep.Done -> (if (settled) R.drawable.ic_arrow_downward else R.drawable.ic_check) to "Downloaded"
    }
    val density = LocalDensity.current; val fixed = Density(density.density, 1f); val measure = rememberTextMeasurer(); val style = round(15, 600, digits = true)
    // Counting up never changes the width.
    val longest = if (k.state == Keep.Going) "${k.of} of ${k.of}".map { if (it.isDigit()) '0' else it }.joinToString("") else text
    val words = remember(longest) { measure.measure(longest, style, density = fixed).size.width }
    val wide by animateFloatAsState(words + with(density) { 48.dp.toPx() }, spring(0.42f, 0.16f), label = "wide")
    val spot = "keep"
    Box(modifier.height(44.dp).press(when (k.state) { Keep.None -> "Download"; Keep.Done -> "Downloaded"; Keep.Going -> "Downloading"; Keep.Stuck -> "Some songs couldn't be downloaded"; else -> text }, 0.9f) {
        if (k.state == Keep.None) { Touch.tap(); Permits.ask(); d.keep(r); announce("Downloading") } else Spots.of(spot)?.let { deck.menu = Menu(it, { deck.keeping(r) }, null) }
    }.semantics { if (k.state == Keep.Going) stateDescription = "${(p * 100).roundToInt()} percent" }.spot(spot), Alignment.Center) {
        Box(Modifier.graphicsLayer { scaleX = pop.value; scaleY = pop.value }.layout { m, _ ->
            val w = mix(wide, 32.dp.toPx(), small()).roundToInt(); val x = m.measure(Constraints.fixed(w, 32.dp.roundToPx())); layout(w, x.height) { x.place(0, 0) }
        }.clip(CircleShape).drawBehind { drawRect(c.ink, alpha = 0.16f); drawRect(c.ink, size = Size(size.width * p, size.height)) }.clearAndSetSemantics { }) {
            // Twice: on the button, and on the part that's filled.
            Label(icon, text, style, c.ink, small)
            Label(icon, text, style, if (c.isLight) Color.White else Color.Black, small) { p }
        }
    }
}

@Composable private fun Label(icon: Int, text: String, style: androidx.compose.ui.text.TextStyle, colour: Color, small: () -> Float, part: () -> Float = { 1f }) {
    val density = LocalDensity.current
    androidx.compose.runtime.CompositionLocalProvider(LocalDensity provides Density(density.density, 1f)) {
        androidx.compose.ui.layout.Layout({ Icon(icon, 16.dp, colour); Words(text, style, colour) }, Modifier.drawWithContent { if (part() > 0) clipRect(right = size.width * part()) { this@drawWithContent.drawContent() } }) { m, c ->
            val i = m[0].measure(Constraints()); val t = m[1].measure(Constraints())
            layout(c.maxWidth, c.maxHeight) {
                val s = small(); val x = mix((c.maxWidth - i.width - 6.dp.toPx() - t.width) / 2, (c.maxWidth - i.width) / 2f, s)
                i.place(x.roundToInt(), (c.maxHeight - i.height) / 2)
                t.placeWithLayer((x + i.width + 6.dp.toPx()).roundToInt(), (c.maxHeight - t.height) / 2) { alpha = (1 - s * 2).coerceIn(0f, 1f) }
            }
        }
    }
}
