package com.matthewlyle.tinytunes

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * The first library's albums, on a wall that turns away into the dark. Then it comes round to face you and becomes Home.
 * The Mac and iPhone have the same one, in `Shared/Wall.swift`. Everything here is in dp, and it's all one drawing.
 * `seats` is where Home is about to show the albums that have a place there. `line` is any cover the wall's grid can line up with.
 */
class Wall(private val size: Size, private val side: Float, private val step: Float, line: Offset, seats: List<Pair<String, Rect>>, rest: List<String>) {
    class Seat(val id: String, val rect: Rect, val corner: Float)
    private class Cell(val rect: Rect, val far: Float, val id: String) {
        val level = if (far < 0.35f) 0 else if (far < 0.65f) 1 else 2
        val light = mix(1f, 0.14f, far)
        val sharp = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG); val soft = Paint(Paint.FILTER_BITMAP_FLAG)
        var blurred: Bitmap? = null; var shown = -1f; var was = 0f
        var seat: Seat? = null; var down = 0f; var soon = false
        fun seen(now: Float) = if (shown < 0) 0f else light * ease((now - shown) / 0.5f)
    }

    private val cells = lay(line, seats, rest)
    /** Only drawing reads these, so moving never composes anything. */
    private var now by mutableFloatStateOf(0f)
    private var landing by mutableStateOf(false)
    private var began = 0f; private var from = 0f; private var speed = 0f
    private var latest = 0f
    val covers get() = cells.count { it.shown >= 0 }
    val rested get() = now - latest
    /** How much of the black behind the wall is left. */
    private val share get() = if (landing) ((now - began) / TURN).coerceIn(0f, 1f) else 0f

    /** Keeps time until it's cancelled. After a held-up frame it carries on from where it was. */
    suspend fun run(): Nothing {
        var was = 0L
        while (true) withFrameNanos { t -> if (was != 0L) now += ((t - was) / 1e9f).coerceAtMost(0.05f) / Checks.slow; was = t }
    }

    /** The albums on it, the nearest first. */
    val albums = cells.sortedBy { it.far }.map { it.id }.distinct()

    private fun lay(line: Offset, seats: List<Pair<String, Rect>>, rest: List<String>): List<Cell> {
        val left = ceil(line.x / step).toInt() + 4; val up = ceil(line.y / step).toInt() + 3
        val free = ArrayList<Rect>(); val out = ArrayList<Cell>(); val m = FloatArray(9); turned(0f, m)
        for (r in 0 until up * 2 + (size.height / step).toInt()) for (c in 0 until left + (size.width / step).toInt() + 9) {
            val q = Rect(Offset(line.x + (c - left) * step, line.y + (r - up) * step), Size(side, side)); val x = q.center.x - size.width / 2; val y = q.center.y - size.height / 2
            val z = m[6] * x + m[7] * y + m[8]
            if (z > 0.1f && abs((m[0] * x + m[1] * y + m[2]) / z) < size.width / 2 + side * 0.9f && abs((m[3] * x + m[4] * y + m[5]) / z) < size.height / 2 + side * 0.9f) free += q
        }
        fun nearest(p: Offset) = free.indices.minByOrNull { (free[it].center - p).getDistance() }
        fun put(i: Int, id: String) { val r = free.removeAt(i); out += Cell(r, (r.center.x / (size.width * 2)).coerceIn(0f, 1f), id) }
        for ((id, r) in seats) { val i = nearest(r.center) ?: break; if ((free[i].center - r.center).getDistance() < step * 1.6f) put(i, id) }
        // Each spare place gets the album whose nearest copy is farthest away. A library too small for that leaves it black.
        val used = HashMap<String, ArrayList<Offset>>(); for (c in out) used.getOrPut(c.id) { ArrayList() } += c.rect.center
        val all = (seats.map { it.first } + rest).distinct(); val middle = Offset(size.width * 0.4f, size.height * 0.45f)
        while (true) {
            val i = nearest(middle) ?: break; val q = free[i].center
            var best: String? = null; var most = step * 3.8f
            for (id in all) { val d = used[id]?.minOf { (it - q).getDistance() } ?: Float.MAX_VALUE; if (d > most) { best = id; most = d } }
            if (best == null) { free.removeAt(i); continue }
            used.getOrPut(best) { ArrayList() } += q
            put(i, best)
        }
        return out
    }

    /** Its cover comes up out of the dark, wherever it is. */
    suspend fun show(id: String, image: ImageBitmap) {
        val mine = cells.filter { it.id == id && it.shown < 0 }; val b = image.asAndroidBitmap()
        val soft = withContext(Dispatchers.Default) { mine.map { it.level }.distinct().filter { it > 0 }.associateWith { blurred(b, BLURS[it] / side) } }
        for (c in mine) {
            // Far covers come blurred already, as blurring this many while they move would cost too much.
            c.blurred = soft[c.level]
            c.sharp.shader = BitmapShader(b, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                filterMode = BitmapShader.FILTER_MODE_LINEAR
                val k = max(side / b.width, side / b.height); setLocalMatrix(Matrix().apply { setScale(k, k); postTranslate((side - b.width * k) / 2, (side - b.height * k) / 2) })
            }
            c.shown = max(now, 0.05f + c.far * 0.5f)
        }
        latest = now
    }

    /** Comes round to face you, with every cover that Home has a place for on its way there. `card` is the picture behind Home's first album, which nothing should be in front of. */
    fun land(seats: List<Seat>, card: Rect?) {
        val left = cells.filter { it.shown >= 0 }.toMutableList(); val taken = ArrayList<Cell>()
        for (s in seats) {
            val c = left.filter { it.id == s.id }.minByOrNull { (it.rect.center - s.rect.center).getDistance() } ?: continue
            if ((c.rect.center - s.rect.center).getDistance() < step * 1.8f) { left -= c; c.seat = s; taken += c }
        }
        for (c in left) {
            // A row that's going lower or higher takes its spare covers with it.
            c.down = taken.minByOrNull { abs(it.rect.center.y - c.rect.center.y) }?.let { it.seat!!.rect.center.y - it.rect.center.y } ?: 0f
            c.soon = card?.overlaps(c.rect.translate(0f, c.down)) == true
        }
        for (c in cells) c.was = c.seen(now)
        from = wander(now); speed = cos(now * DRIFT / 40) * DRIFT
        began = now; landing = true
    }

    private fun wander(t: Float) = 40 * sin(t * DRIFT / 40)

    private val matrix = Matrix(); private val values = FloatArray(9); private val box = RectF(); private val edge = Paint()

    /** Where the wall is, a share of the way round, about the middle of the screen. */
    private fun turned(k: Float, m: FloatArray) {
        val o = 1 - k; val a = 50 * o; val near = 380 * o; val x = 3 * o * PI.toFloat() / 180; val y = 15 * o * PI.toFloat() / 180
        val sx = sin(x); val cx = cos(x); val sy = sin(y); val cy = cos(y)
        m[0] = cy; m[1] = 0f; m[2] = a * cy
        m[3] = sy * sx; m[4] = cx; m[5] = a * sy * sx
        m[6] = sy * cx / LENS; m[7] = -sx / LENS; m[8] = 1 - (near - a * sy * cx) / LENS
    }

    fun draw(d: DrawScope) = with(d) {
        val x = share; val k = if (landing) along(x) else 0f; val t = now
        val c = drawContext.canvas.nativeCanvas
        c.drawColor((255 * (1 - ease((k - 0.86f) / 0.14f))).roundToInt() shl 24)
        c.save()
        c.scale(density, density)
        c.translate(this@Wall.size.width / 2, this@Wall.size.height / 2)
        turned(k, values); matrix.setValues(values); c.concat(matrix)
        c.translate(-this@Wall.size.width / 2 + if (landing) (from + speed * x * TURN) * (1 - k) else wander(t), -this@Wall.size.height / 2)
        for (q in cells) if (q.seat == null) cell(c, q, k, t)
        for (q in cells) if (q.seat != null) cell(c, q, k, t)
        c.restore()
        val dark = 1 - ease(k / 0.8f)
        if (dark > 0) {
            if (edge.shader == null) edge.shader = RadialGradient(0f, 0f, 1f, intArrayOf(0, 0, -0x1000000), floatArrayOf(0f, 0.35f, 1f), Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply { setScale(size.width * 0.72f, size.height * 0.72f); postTranslate(size.width / 2, size.height / 2) })
            }
            edge.alpha = (255 * dark).roundToInt()
            c.drawRect(0f, 0f, size.width, size.height, edge)
        }
    }

    private fun cell(c: Canvas, q: Cell, k: Float, t: Float) {
        val s = q.seat
        val alpha = if (!landing) q.seen(t) else if (s != null) mix(q.was, 1f, ease((k - 0.2f) / 0.8f)) else q.was * (1 - if (q.soon) ease((k - 0.06f) / 0.3f) else ease((k - 0.35f) / 0.4f))
        if (alpha <= 0.004f) return
        val at = if (s == null) q.rect.topLeft + Offset(0f, q.down * k) else Offset(mix(q.rect.left, s.rect.left, k), mix(q.rect.top, s.rect.top, k)); val w = if (s == null) 1f else mix(side, s.rect.width, k) / side
        c.save(); c.translate(at.x, at.y); c.scale(w, w)
        val clear = if (q.blurred == null) 1f else if (s == null || !landing) 0f else ease(k / 0.45f)
        q.blurred?.let {
            q.soft.alpha = (255 * alpha * if (s == null || !landing) 1f else 1 - ease((k - 0.3f) / 0.4f)).roundToInt()
            if (q.soft.alpha > 0) { box.set(-side * MARGIN, -side * MARGIN, side * (1 + MARGIN), side * (1 + MARGIN)); c.drawBitmap(it, null, box, q.soft) }
        }
        if (clear > 0) {
            q.sharp.alpha = (255 * alpha * clear).roundToInt()
            val r = (if (s == null || !landing) 14f else mix(14f, s.corner, k)) / w
            c.drawRoundRect(0f, 0f, side, side, r, r, q.sharp)
        }
        c.restore()
    }

    companion object {
        /** How long it takes to come round, in seconds. */
        const val TURN = 1.35f
        private const val LENS = 2600f; private const val DRIFT = 18f; private const val MARGIN = 0.1f
        private val BLURS = floatArrayOf(0f, 1.4f, 3.2f)
        private val turning = androidx.compose.animation.core.CubicBezierEasing(0.45f, 0f, 0.12f, 1f)
        fun along(x: Float) = turning.transform(x)

        /** A cover with its round corners, blurred past its edges. `by` is a share of its side. */
        private fun blurred(b: Bitmap, by: Float): Bitmap {
            val s = 120; val m = (s * MARGIN).toInt(); val n = s + 2 * m
            val from = if (b.config == Bitmap.Config.HARDWARE) b.copy(Bitmap.Config.ARGB_8888, false) else b
            val out = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888); val k = max(s.toFloat() / b.width, s.toFloat() / b.height)
            val p = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            p.shader = BitmapShader(Bitmap.createScaledBitmap(from, (b.width * k).roundToInt(), (b.height * k).roundToInt(), true), Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(Matrix().apply { setTranslate(m.toFloat(), m.toFloat()) }) }
            Canvas(out).drawRoundRect(m.toFloat(), m.toFloat(), (m + s).toFloat(), (m + s).toFloat(), s * 0.095f, s * 0.095f, p)
            val px = IntArray(n * n); out.getPixels(px, 0, n, 0, 0, n, n)
            val l = Array(4) { FloatArray(n * n) }
            for (i in px.indices) { val a = (px[i] ushr 24) / 255f; l[3][i] = a; for (j in 0..2) l[j][i] = (px[i] shr (16 - 8 * j) and 255) * a }
            for (x in l) Art.blur(x, n, by * s)
            for (i in px.indices) {
                val a = l[3][i]
                fun v(j: Int) = if (a > 0.002f) (l[j][i] / a).roundToInt().coerceIn(0, 255) else 0
                px[i] = ((a * 255).roundToInt().coerceIn(0, 255) shl 24) or (v(0) shl 16) or (v(1) shl 8) or v(2)
            }
            return Bitmap.createBitmap(px, n, n, Bitmap.Config.ARGB_8888)
        }
    }
}
