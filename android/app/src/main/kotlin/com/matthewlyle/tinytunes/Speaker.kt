package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer

/** The icon's little speaker, for the welcome. It moves to a slow beat, thumps when asked, and can be switched off. The Mac and iPhone draw the same one, in `Shared/Speaker.swift`. */
class Speaker {
    /** Only drawing reads it, so the beat never composes anything. */
    private var now by mutableFloatStateOf(-0.35f)
    private class Thump(val at: Float, val k: Float)
    private val thumps = ArrayList<Thump>()
    /** Off, it's grey and still. */
    val off = Animatable(0f)

    /** Keeps the beat until it's cancelled. After a held-up frame it carries on from where it was. */
    suspend fun beat(): Nothing {
        var was = 0L
        while (true) withFrameNanos { t ->
            if (was != 0L) now += ((t - was) / 1e9f).coerceAtMost(0.05f) / Checks.slow
            was = t
            thumps.removeAll { now - it.at > 0.4f }
        }
    }
    fun thump(k: Float = 1f) { if (!calm) thumps += Thump(now, k) }

    /** The large cone, the cap in it, and the small one. A thump goes on top of the beat, not instead of it. */
    val large get() = pulse(LARGE, LARGE_AT, 0.035f, 0.34f)
    private val cap get() = pulse(CAP, CAP_AT, 0.15f, 0.36f)
    private val small get() = pulse(SMALL, SMALL_AT, 0.05f, 0.3f)

    private fun pulse(v: FloatArray, at: FloatArray, far: Float, time: Float): Float {
        val t = now
        var s = if (t < 0) 1f else along(v, at, t % BEAT / BEAT)
        for (x in thumps) { val p = (t - x.at) / time; if (p in 0f..1f) s += along(THUMP, THUMP_AT, p) * far * x.k }
        return s
    }

    fun DrawScope.paint(on: Boolean) = withTransform({ val k = size.height / FRAME.height; scale(k, k, Offset.Zero); translate(-FRAME.left, -FRAME.top) }) {
        for (c in if (on) lit else unlit) {
            drawCircle(if (on) Color(0xFF120616) else Color.Black, c.r, c.at)
            if (!on) drawCircle(Color(0xFF2C2C31), c.r - 2, c.at, style = Stroke(4f))
            scale(if (!on) 1f else if (c === lit[1]) large else small, c.at) { drawCircle(c.cone, c.r * 0.86f, c.at) }
            scale(if (!on) 1f else if (c === lit[1]) cap else small, c.at) { drawCircle(c.cap, c.r * 0.4f, c.at) }
        }
    }

    private class Cone(val at: Offset, val r: Float, on: Boolean) {
        val cone = Brush.radialGradient(0f to Color(if (on) 0xFF120616 else 0xFF0C0C0E), 0.45f to Color(if (on) 0xFF2B1430 else 0xFF17171A), 1f to Color(if (on) 0xFF5A3558 else 0xFF2C2C31), center = at, radius = r * 0.86f)
        val cap = Brush.radialGradient(0f to Color(if (on) 0xFFFFF1EA else 0xFF4A4A50), 1f to Color(if (on) 0xFFFF8F7A else 0xFF2A2A2E), center = at + Offset(-0.12f, -0.18f) * (r * 0.8f), radius = r * 0.64f)
    }

    companion object {
        /** Its shape, in the icon's own numbers. */
        private val FRAME = Rect(150f, 90f, 874f, 934f)
        val shape = FRAME.width / FRAME.height
        private val mouth = Offset(512f, 634f)
        /** The middle of the large cone, where covers come out, as a share of the whole. */
        val middle = Offset((mouth.x - FRAME.left) / FRAME.width, (mouth.y - FRAME.top) / FRAME.height)
        private val lit = listOf(Cone(Offset(512f, 222f), 112f, true), Cone(mouth, 278f, true))
        private val unlit = listOf(Cone(Offset(512f, 222f), 112f, false), Cone(mouth, 278f, false))
        /** The icon's background. */
        val dusk = arrayOf(0f to Color(0xFF3A1145), 0.52f to Color(0xFFA02A5E), 1f to Color(0xFFF0705F))

        /** Where covers rest around it, as a share of the screen, in the order they come out. */
        val spots = listOf(0.13f to 0.13f, 0.88f to 0.12f, 0.07f to 0.36f, 0.94f to 0.38f, 0.1f to 0.61f, 0.91f to 0.62f, 0.5f to 0.06f, 0.17f to 0.85f, 0.83f to 0.86f, 0.5f to 0.93f, 0.31f to 0.76f, 0.7f to 0.77f).map { Offset(it.first, it.second) }

        private const val BEAT = 2.2f
        private val LARGE = floatArrayOf(1f, 1.028f, 0.994f, 1f, 1f, 1.018f, 1f, 1f); private val LARGE_AT = floatArrayOf(0f, 0.05f, 0.16f, 0.26f, 0.5f, 0.55f, 0.68f, 1f)
        private val CAP = floatArrayOf(1f, 1.11f, 0.98f, 1f, 1f, 1.07f, 1f, 1f); private val CAP_AT = floatArrayOf(0f, 0.05f, 0.18f, 0.28f, 0.5f, 0.55f, 0.7f, 1f)
        private val SMALL = floatArrayOf(1f, 1f, 1.07f, 1f, 1f, 1.07f, 1f, 1f); private val SMALL_AT = floatArrayOf(0f, 0.24f, 0.28f, 0.38f, 0.74f, 0.78f, 0.88f, 1f)
        private val THUMP = floatArrayOf(0f, 1f, -0.25f, 0f); private val THUMP_AT = floatArrayOf(0f, 0.18f, 0.55f, 1f)
        private val out = CubicBezierEasing(0f, 0f, 0.58f, 1f)
        private fun along(v: FloatArray, at: FloatArray, t: Float): Float {
            var i = 1; while (i < at.size - 1 && t > at[i]) i++
            return mix(v[i - 1], v[i], out.transform(((t - at[i - 1]) / (at[i] - at[i - 1])).coerceIn(0f, 1f)))
        }
    }
}

@Composable fun SpeakerView(s: Speaker, modifier: Modifier) = Box(modifier) {
    Box(Modifier.fillMaxSize().graphicsLayer { alpha = 1 - s.off.value }.drawBehind { with(s) { paint(true) } })
    Box(Modifier.fillMaxSize().graphicsLayer { alpha = s.off.value }.drawBehind { with(s) { paint(false) } })
}
