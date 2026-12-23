package com.matthewlyle.tinytunes

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Shader
import android.text.format.DateFormat
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Liked Songs, a playlist the engine makes from the songs you like. */
object Liked {
    const val ID = "liked"
    /** Its picture goes everywhere a cover does. */
    val cover = Album(ID, "Liked Songs", "", thumb = ID)

    /** A heart in the icon's speaker. */
    val picture: ImageBitmap by lazy {
        val n = 800; val b = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888); val c = Canvas(b); val p = Paint(Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)
        fun rgb(vararg l: Int) = IntArray(l.size) { l[it] or (0xFF shl 24) }
        // A hundred across.
        c.scale(n / 100f, n / 100f)
        p.shader = LinearGradient(16f, -7f, 84f, 107f, rgb(0x3a1145, 0xa02a5e, 0xf0705f), floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, 100f, 100f, p)
        p.shader = null; p.color = rgb(0x120616)[0]
        c.drawCircle(50f, 50f, 35f, p)
        p.shader = RadialGradient(50f, 50f, 33f, rgb(0x120616, 0x2b1430, 0x5a3558), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP)
        c.drawCircle(50f, 50f, 30f, p)
        val h = Path().apply {
            moveTo(50f, 66.5f)
            cubicTo(43f, 61f, 33.5f, 54.5f, 33.5f, 45.8f); cubicTo(33.5f, 40.3f, 37.6f, 36.5f, 42.3f, 36.5f); cubicTo(45.6f, 36.5f, 48.5f, 38.3f, 50f, 41.3f)
            cubicTo(51.5f, 38.3f, 54.4f, 36.5f, 57.7f, 36.5f); cubicTo(62.4f, 36.5f, 66.5f, 40.3f, 66.5f, 45.8f); cubicTo(66.5f, 54.5f, 57f, 61f, 50f, 66.5f)
            close()
        }
        p.shader = RadialGradient(46f, 45.5f, 26f, rgb(0xffe9df, 0xff9d85), null, Shader.TileMode.CLAMP)
        p.style = Paint.Style.FILL_AND_STROKE; p.strokeWidth = 2f; p.strokeJoin = Paint.Join.ROUND
        c.drawPath(h, p)
        b.asImageBitmap()
    }

    /** Today, Yesterday or Dec 21, with the year when it's another one. */
    fun day(t: Long, now: LocalDate = LocalDate.now()): String {
        if (t <= 0) return ""
        val d = Instant.ofEpochSecond(t).atZone(ZoneId.systemDefault()).toLocalDate(); val l = Locale.getDefault()
        return when (d) {
            now -> "Today"
            now.minusDays(1) -> "Yesterday"
            else -> DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(l, if (d.year == now.year) "MMMd" else "yMMMd"), l).format(d)
        }
    }
}

val Record.isLiked get() = !isAlbum && id == Liked.ID

/** A song you just liked or stopped liking, so its heart can beat. */
class Beat(val track: String, val on: Boolean)

private val spread = CubicBezierEasing(0.2f, 0.7f, 0.3f, 1f)

/** A song's heart. It fills and beats twice, like the speaker in the icon. Without an `outline`, it's only there while you like the song. */
@Composable fun Heart(t: Track, side: Dp, colour: Color, modifier: Modifier = Modifier, outline: Boolean = false) {
    val on = music.isLiked(t); val beat = music.beat
    val full = remember(t.id) { Animatable(if (on) 1f else 0f) }; val size = remember(t.id) { Animatable(1f) }; val ring = remember(t.id) { Animatable(1f) }
    LaunchedEffect(t.id, on) { full.to(if (on) 1f else 0f, tween(180)) }
    // One from before this heart was on screen doesn't count.
    val seen = remember(t.id) { arrayOf(beat) }
    LaunchedEffect(t.id, beat) {
        if (beat === seen[0]) return@LaunchedEffect
        seen[0] = beat
        if (beat?.track != t.id) return@LaunchedEffect
        size.snapTo(1f); ring.snapTo(1f)
        if (!beat.on || calm) return@LaunchedEffect
        size.snapTo(0.3f); ring.snapTo(0f)
        launch { ring.to(1f, tween(520, 90, spread)) }
        size.to(1f, keyframes { durationMillis = 620; 0.3f at 0 using easeOut; 1.32f at 160 using FastOutSlowInEasing; 0.94f at 285 using FastOutSlowInEasing; 1.16f at 385 using FastOutSlowInEasing })
    }
    if (outline || on || full.value > 0f) Box(modifier.drawBehind {
        val r = ring.value
        if (r > 0f && r < 1f) drawCircle(colour, side.toPx() * 0.8f * mix(0.5f, 1.75f, r), alpha = 0.55f * (1 - r), style = Stroke(2.dp.toPx()))
    }) {
        if (outline) Icon(R.drawable.ic_favorite, side, colour, Modifier.graphicsLayer { alpha = 1 - full.value })
        Icon(R.drawable.ic_favorite_fill, side, colour, Modifier.graphicsLayer { alpha = full.value; scaleX = size.value; scaleY = size.value })
    }
}

/** Likes a song, or stops. */
@Composable fun HeartButton(t: Track, colour: Color, modifier: Modifier = Modifier) =
    Box(modifier.requiredSize(48.dp).press(if (music.isLiked(t)) "Unlike ${t.title}" else "Like ${t.title}", 0.86f) { Touch.tap(); music.like(t) }, Alignment.Center) { Heart(t, 26.dp, colour, outline = true) }
