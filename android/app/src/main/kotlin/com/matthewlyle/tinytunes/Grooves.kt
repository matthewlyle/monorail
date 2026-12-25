package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.PaintingStyle
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.RadialGradientShader
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import kotlin.math.PI
import kotlin.math.min

private val soft = CubicBezierEasing(0.42f, 0f, 0.58f, 1f)
private fun black(vararg l: Pair<Float, Float>) = l.map { it.first to Color.Black.copy(alpha = it.second) }.toTypedArray()

/** The app's name over a record that rises from the bottom edge, which only shows where a soft light catches its grooves. The sign-in button sits where its label would be. The Mac and iPhone have the same one, in `Shared/Grooves.swift`. */
@Composable fun Grooves() {
    val still = calm
    val name = remember { Animatable(0f) }; val disc = remember { Animatable(0f) }; val breath = remember { Animatable(-1f) }
    LaunchedEffect(Unit) { name.to(1f, tween(1100, 250, soft)) }
    LaunchedEffect(Unit) { disc.to(1f, tween(1600, 800, soft)) }
    if (!still) LaunchedEffect(Unit) { breath.to(1f, infiniteRepeatable(tween(5000, easing = soft), RepeatMode.Reverse)) }
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = disc.value; compositingStrategy = CompositingStrategy.Offscreen }.drawWithCache {
            val far = size.height * 0.73f; val middle = Offset(size.width / 2, size.height); val plate = press(size, far, density)
            val glow = Brush.radialGradient(*black(0f to 0.9f, 0.45f to 0.6f, 0.75f to 0.2f, 1f to 0f), center = middle, radius = far * 1.12f)
            val shine = Brush.sweepGradient(*black(0f to 1f, 0.06f to 0.5f, 0.14f to 0.1f, 0.25f to 0.03f, 0.4f to 0.06f, 0.5f to 0.42f, 0.6f to 0.06f, 0.75f to 0.03f, 0.86f to 0.1f, 0.94f to 0.5f, 1f to 1f), center = middle)
            onDrawBehind {
                drawImage(plate, Offset(0f, size.height - plate.height))
                drawRect(glow, blendMode = BlendMode.DstIn)
                rotate(-90 + if (still) 0f else breath.value * 0.14f * 180 / PI.toFloat(), middle) { drawRect(shine, middle - Offset(far * 1.6f, far * 1.6f), Size(far * 3.2f, far * 3.2f), blendMode = BlendMode.DstIn) }
            }
        })
        val g = LocalDensity.current.density; val big = with(LocalDensity.current) { 60.dp.toSp() }
        val lit = remember(g) { object : ShaderBrush() { override fun createShader(size: Size) = RadialGradientShader(Offset(size.width / 2, size.height / 2 - 14 * g), 340 * g, listOf(Color.White, Color(0xFF8D8D92)), listOf(0.22f, 1f)) } }
        BasicText(Say.app, Modifier.align(Alignment.Center).offset(y = (-16).dp).wrapContentSize(unbounded = true).graphicsLayer {
            alpha = name.value; val b = 9 * (1 - name.value) * density; renderEffect = if (still || b < 0.3f) null else BlurEffect(b, b, TileMode.Decal)
        }.semantics { heading() }, round(60, 600).copy(brush = lit, fontSize = big, letterSpacing = (-0.029f).em), maxLines = 1, softWrap = false)
    }
}

/** The top half of a record: fine grooves, each a little louder and quieter as it goes round, with gaps between the songs. */
private fun press(s: Size, far: Float, g: Float): ImageBitmap {
    val b = ImageBitmap(s.width.toInt(), min(s.height, far).toInt()); val c = Canvas(b); val y = b.height.toFloat()
    val p = Paint().apply { style = PaintingStyle.Stroke; strokeWidth = 0.8f * g; isAntiAlias = true }
    var seed = 11L; fun some(): Float { seed = seed * 16807 % 2147483647; return seed / 2147483647f }
    val gaps = floatArrayOf(222f, 262f, 318f, 366f, 428f, 490f, 566f, 650f, 742f, 830f)
    var r = 172f
    while (r * g < far) {
        if (gaps.none { kotlin.math.abs(it - r) < 4 }) {
            val base = 0.35f + some() * 0.35f; var a = 180f
            while (a < 360) {
                val next = min(360f, a + (0.25f + some() * 0.9f) * 57.3f)
                p.color = Color.White.copy(alpha = base * (0.55f + some() * 0.45f))
                c.drawArc(s.width / 2 - r * g, y - r * g, s.width / 2 + r * g, y + r * g, a, next - a, false, p)
                a = next
            }
        }
        r += 3.4f
    }
    return b
}
