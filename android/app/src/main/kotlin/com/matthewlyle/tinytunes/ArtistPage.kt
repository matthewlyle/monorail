package com.matthewlyle.tinytunes

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.put
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Where an artist's picture, logo and words go, in pixels. */
private class Stage0(val w: Float, high: Float, val top: Float, aspect: Float?, bare: Boolean, val mark: Size, val dp: Float) {
    /** All of the picture shows, across the whole screen. A tall one loses its bottom, and a wide one starts under the clock. */
    val span: Rect; val hero: Float
    init {
        if (aspect != null) {
            val h = w / aspect; val y = if (h < w) min(max(0f, top - 6 * dp), w - h) else 0f
            span = Rect(Offset(0f, if (h > w) (w - h) * 0.22f else y), Size(w, h)); hero = min(w, y + h) + if (y > 4 * dp) 34 * dp else 0f
        } else { span = Rect.Zero; hero = if (bare) top + 208 * dp else min(w, high * 0.46f) }
    }
    /** The logo sits across the picture's bottom edge, and everything under it is on black. */
    val from = if (bare) top + 56 * dp else max(top + 56 * dp, hero - mark.height * 0.6f)
}

/** What's been found for an artist, kept with their page. */
private class Facts { var logo by mutableStateOf<ImageBitmap?>(null); var picture by mutableStateOf<ImageBitmap?>(null); var settled by mutableStateOf(false); var bare by mutableStateOf(false); val words = Animatable(0f); val image = Animatable(0f); var open by mutableStateOf(false) }

/** An artist: their picture and logo, a little about them, the songs you've played most, their albums, and similar artists. */
@Composable fun ArtistView(p: Page, name: String, top: Dp, bottom: Dp) {
    val f = remember(p) { Facts() }; val density = LocalDensity.current; val window = LocalWindowInfo.current.containerSize; val measure = rememberTextMeasurer(); val g = density.density
    val a = p.facts; val motion = rememberMotion()
    LaunchedEffect(p, music.era) {
        val now = runCatching { music.engine.now<Artist>("artist") { put("name", name); put("ask", false) } }.getOrNull()
        if (now != null) p.facts = now
        val ask = async { if (now?.known == true) null else runCatching { music.engine.call<Artist>("artist") { put("name", name); put("ask", true) } }.getOrNull() }
        // A first visit waits a moment for the logo, and then goes without it.
        val got = (if (now?.known == true) now else withTimeoutOrNull(1500) { ask.await() }) ?: now ?: Artist(name)
        p.facts = got
        f.logo = got.logo?.let { music.art.decode(it) }
        f.bare = !got.hasPicture
        f.settled = true
        val i = async { (got.photo?.let { music.art.picture(it, 1200, 1200) } ?: got.art?.let { music.art.picture(it, 1200, 675) } ?: got.back)?.let { music.art.decode(it) } }
        // How tall the top is depends on the picture, so the words wait a moment for one that isn't here.
        val first = withTimeoutOrNull(800) { i.await() }
        if (first == null && i.isCompleted) f.bare = true
        f.picture = first
        motion.launch { f.words.animateTo(1f, tween(220)) }
        if (first != null) motion.launch { f.image.animateTo(1f, tween(300)) } else { f.picture = i.await(); if (f.picture == null) f.bare = true else motion.launch { f.image.animateTo(1f, tween(300)) } }
        // Anything slower to arrive still fills in below.
        if (now?.known != true) ask.await()?.let { p.facts = it }
    }
    val room = window.width - 40 * g
    val style = round(48, 700, align = TextAlign.Center); val long = remember(density, room) { measure.measure(name, style, softWrap = false, density = density).size.width }
    val letters = remember(density, room) { measure.measure(name, style, maxLines = 2, constraints = Constraints(maxWidth = if (long * 0.62f > room) max(room, long * 0.62f).toInt() else 99_999), density = density) }
    val logo = f.logo
    val mark = if (logo != null) { val k = logo.width / logo.height.toFloat(); val w = min(sqrt(22_000 * k) * g, min(room * 0.9f, 116 * k * g)); Size(w, w / k) } else min(1f, room / letters.size.width).let { Size(letters.size.width * it, letters.size.height * it) }
    val i = f.picture; val aspect = i?.let { it.width / it.height.toFloat() }
    val s = remember(density, window, top, aspect, f.bare, mark) { Stage0(window.width.toFloat(), window.height.toFloat(), with(density) { top.toPx() }, aspect, f.bare && aspect == null, mark, g) }
    val from by animateFloatAsState(s.from, spring(if (f.words.value == 0f) 0.01f else 0.42f), label = "from"); val hero by animateFloatAsState(s.hero, spring(if (f.words.value == 0f) 0.01f else 0.42f), label = "hero")
    val cover = p.shelves.firstOrNull { it.shape == Shape.Grid }?.entries?.firstOrNull()?.covers?.firstOrNull(); val c = music.colours(cover); val wash = remember(cover?.id, c) { music.art.wash(cover, c) }
    var soft by remember(i, s) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(i, s) { if (i != null) soft = melt(i, s.span, Size(s.w, s.hero)) }
    fun y() = if (p.list.firstVisibleItemIndex > 0) 99_999f else p.list.firstVisibleItemScrollOffset.toFloat()
    val mid = s.top + 26 * g; val end = max(1f, s.from + mark.height / 2 - mid)
    fun t() = (y() / end).coerceIn(0f, 1f)

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        // The picture follows at half the speed.
        Box(Modifier.fillMaxWidth().height(with(density) { hero.toDp() }).graphicsLayer { val y = y().coerceAtMost(end * 2); translationY = -y * if (calm) 1f else 0.55f; alpha = (1 - y / (end * 1.7f)).coerceAtLeast(0f) }.clipToBounds()) {
            Box(Modifier.fillMaxSize().graphicsLayer { alpha = 0.6f }.drawBehind { wash(wash) })
            soft?.let { b -> Box(Modifier.fillMaxSize().graphicsLayer { alpha = f.image.value }.drawBehind { drawImage(b, IntOffset.Zero, IntSize(b.width, b.height), IntOffset.Zero, IntSize(size.width.toInt() + 1, size.height.toInt() + 1), filterQuality = FilterQuality.High) }) }
            if (i != null) Box(Modifier.fillMaxSize().graphicsLayer { alpha = f.image.value; compositingStrategy = CompositingStrategy.Offscreen }.drawBehind {
                val r = s.span; drawImage(i, IntOffset.Zero, IntSize(i.width, i.height), IntOffset(0, r.top.toInt()), IntSize(r.width.toInt(), r.height.toInt()), filterQuality = FilterQuality.High)
                // It melts into the soft copies above and below it.
                if (r.top > 4 * g) drawRect(Brush.verticalGradient(0f to Color.Transparent, 0.04f to Color.Black.copy(alpha = 0.1f), 0.1f to Color.Black.copy(alpha = 0.5f), 0.16f to Color.Black.copy(alpha = 0.9f), 0.2f to Color.Black, 0.8f to Color.Black, 0.84f to Color.Black.copy(alpha = 0.9f), 0.9f to Color.Black.copy(alpha = 0.5f), 0.96f to Color.Black.copy(alpha = 0.1f), 1f to Color.Transparent, startY = r.top, endY = r.bottom), Offset(0f, r.top), r.size, blendMode = BlendMode.DstIn)
            })
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color.Transparent, 0.56f to Color.Transparent, 0.66f to Color.Black.copy(alpha = 0.13f), 0.77f to Color.Black.copy(alpha = 0.4f), 0.88f to Color.Black.copy(alpha = 0.73f), 0.95f to Color.Black.copy(alpha = 0.93f), 1f to Color.Black)))
            Box(Modifier.fillMaxWidth().height(top + 50.dp).background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.45f), Color.Transparent))))
        }
        PageView(p, top, bottom, clear = true) { Lead(p, f, name, with(density) { (from + mark.height).toDp() } + 14.dp) }
        Box(Modifier.fillMaxWidth().height(top + 84.dp).graphicsLayer { alpha = ((t() - 0.7f) * 3.4f).coerceIn(0f, 1f) }.background(Brush.verticalGradient(0f to Color.Black, 0.8f to Color.Black, 1f to Color.Transparent)))
        // Scrolling carries the logo up to the back button's height, getting smaller as it goes.
        Box(Modifier.graphicsLayer {
            val h = mark.height; val small = min(1f, min((if (logo == null) (if (h > 70 * g) 44 else 32) else 28) * g / h, (window.width - 148 * g) / mark.width)); val e = ease(t()); val z = mix(1f, small, e)
            transformOrigin = TransformOrigin(0f, 0f); scaleX = z; scaleY = z; translationX = (window.width - mark.width * z) / 2; translationY = max(mid, from + h / 2 - y()) - h * z / 2; alpha = f.words.value
        }.size(with(density) { mark.width.toDp() }, with(density) { mark.height.toDp() }).semantics { heading(); contentDescription = name }) {
            if (logo != null) Image(logo, null, Modifier.fillMaxSize(), filterQuality = FilterQuality.High)
            else Box(Modifier.drawBehind { val k = mark.width / letters.size.width; drawContext.canvas.save(); drawContext.canvas.scale(k, k); drawText(letters, Color.White); drawContext.canvas.restore() })
        }
        RoundButton(R.drawable.ic_arrow_back, "Back", Modifier.padding(start = 18.dp, top = top + 2.dp), colour = Color(0x99222224)) { deck.pop() }
    }
}

/** What's under the logo: where they're from, their bio and Play. */
@Composable private fun Lead(p: Page, f: Facts, name: String, top: Dp) {
    val a = p.facts; val albums = p.shelves.firstOrNull { it.shape == Shape.Grid }?.entries.orEmpty(); val density = LocalDensity.current; val measure = rememberTextMeasurer(); val wide = LocalWindowInfo.current.containerSize.width - with(density) { 40.dp.roundToPx() }
    val style = round(16, align = TextAlign.Center).copy(lineHeight = 24.sp); val bio = a?.bio ?: ""
    val (short, all) = remember(bio, wide, density) { if (bio.isEmpty()) 0 to 0 else measure.measure(bio, style, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, constraints = Constraints(maxWidth = wide), density = density).size.height to measure.measure(bio, style, constraints = Constraints(maxWidth = wide), density = density).size.height }
    val high by animateFloatAsState((if (f.open) all else short).toFloat(), spring(0.42f), label = "bio"); val o by animateFloatAsState(if (f.open) 1f else 0f, tween(200), label = "words")
    Column(Modifier.fillMaxWidth().padding(top = top).padding(horizontal = 20.dp).graphicsLayer { alpha = f.words.value }, horizontalAlignment = Alignment.CenterHorizontally) {
        Words(a?.facts(albums.size) ?: "", round(16, 500), Color.White.copy(alpha = 0.9f), Modifier.height(Type.tall(22, 16)))
        if (bio.isNotEmpty()) Box(Modifier.padding(top = 8.dp).fillMaxWidth().height(with(density) { high.toDp() }).clipToBounds().press(small = 1f, enabled = all > short, hint = if (f.open) "Show less" else "Show all of it") { f.open = !f.open }) {
            // The same words twice: two lines that end in dots, and all of them. Only the dots change as it opens.
            if (o < 1f) Words(bio, style, Color.White.copy(alpha = 0.78f), Modifier.fillMaxWidth().graphicsLayer { alpha = 1 - o }, 2)
            if (o > 0f) Words(bio, style, Color.White.copy(alpha = 0.78f), Modifier.fillMaxWidth().graphicsLayer { alpha = o }, 999)
        }
        Row(Modifier.padding(top = 18.dp, bottom = 8.dp), Arrangement.spacedBy(10.dp)) {
            val can = albums.isNotEmpty(); val tall = 22.dp + Type.tall(22, 17)
            Pill("Play", true, icon = R.drawable.ic_play_arrow, enabled = can) { Touch.tap(); albums.firstNotNullOfOrNull { (it.go as? Go.Play)?.it }?.let { r -> music.start(r); albums.drop(1).mapNotNull { (it.go as? Go.Play)?.it }.let { l -> music.add(l, false) } } }
            Row(Modifier.graphicsLayer { alpha = if (can) 1f else 0.4f }.background(Color.White.copy(alpha = 0.17f), CircleShape).height(tall), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.press("$name radio", enabled = can) { deck.radio(name) }.height(tall).padding(start = 16.dp, end = 12.dp), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) { Icon(R.drawable.ic_graphic_eq, 22.dp); Words("Radio", round(17, 600)) }
                RadioKeep(name, tall)
            }
        }
    }
}

/** The other half of the Radio button. It downloads the radio, and a ring fills as its songs arrive. */
@Composable private fun RadioKeep(name: String, high: Dp) {
    val d = music.downloads; val k = d.state(name).state; if (k == Keep.None && music.offline) return
    val busy = k != Keep.None && k != Keep.Done; val p by animateFloatAsState(if (k == Keep.None) 0f else d.progress(name), tween(300), label = "radio"); val spot = "radio keep"
    Box(Modifier.width(48.dp).height(high).drawBehind { drawRect(Color.White, Offset(0f, size.height * 0.25f), Size(1.dp.toPx(), size.height * 0.5f), alpha = 0.22f) }.press("Download $name radio", 0.86f) { if (k == Keep.None) deck.download(name) else Spots.of(spot)?.let { deck.menu = Menu(it, { deck.keeping(name, tile = true) }, null) } }
        .semantics { k.words()?.let { stateDescription = it } }.spot(spot), Alignment.Center) {
        Box(Modifier.size(26.dp).background(if (k == Keep.Done) Color.White else Color.Transparent, CircleShape).drawBehind {
            if (busy) { val w = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round); val i = 1.5.dp.toPx(); val b = Size(size.width - 2 * i, size.height - 2 * i); drawArc(Color.White.copy(alpha = 0.25f), 0f, 360f, false, Offset(i, i), b, style = w); drawArc(Color.White, -90f, 360 * p, false, Offset(i, i), b, style = w) }
        }, Alignment.Center) { Swap(when (k) { Keep.Waiting -> if (d.needsWiFi) R.drawable.ic_wifi else R.drawable.ic_wifi_off; Keep.Stuck -> R.drawable.ic_refresh; Keep.Full -> R.drawable.ic_error; else -> R.drawable.ic_arrow_downward }, if (busy) 15.dp else 20.dp, if (k == Keep.Done) Color.Black else Color.White) }
    }
}

/** A picture's mirrored copies above and below it, very soft. It's drawn small, because blur hides the rest. */
private suspend fun melt(i: ImageBitmap, at: Rect, size: Size): ImageBitmap = withContext(Dispatchers.Default) {
    val w = 80; val k = w / size.width; val h = max(1, (size.height * k).toInt()); val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888); val c = Canvas(b)
    val from = i.asAndroidBitmap().let { if (it.config == Bitmap.Config.HARDWARE) it.copy(Bitmap.Config.ARGB_8888, false) else it }; val tall = at.height * k; val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    val small = Bitmap.createScaledBitmap(from, w, max(1, tall.toInt()), true)
    for (n in -1..1) c.drawBitmap(small, Matrix().apply { if (n != 0) postScale(1f, -1f, 0f, small.height / 2f); postTranslate(0f, at.top * k + n * tall) }, paint)
    val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h)
    val v = Array(3) { s -> FloatArray(px.size) { x -> (px[x] shr (16 - 8 * s) and 255).toFloat() } }; val even = FloatArray(px.size) { 1f }
    for (x in v) Art.blur(x, w, 4f, h); Art.blur(even, w, 4f, h)
    fun q(s: Int, x: Int) = (v[s][x] / even[x]).toInt().coerceIn(0, 255)
    Bitmap.createBitmap(IntArray(px.size) { x -> 255 shl 24 or (q(0, x) shl 16) or (q(1, x) shl 8) or q(2, x) }, w, h, Bitmap.Config.ARGB_8888).asImageBitmap()
}
