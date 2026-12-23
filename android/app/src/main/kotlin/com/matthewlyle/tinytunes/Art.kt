package com.matthewlyle.tinytunes

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.util.LruCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.put
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.cbrt
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** Covers and photos, decoded in the background and kept while there's room. */
class Art(private val engine: Engine) {
    private val cache = object : LruCache<String, ImageBitmap>(160 shl 20) { override fun sizeOf(key: String, v: ImageBitmap) = v.width * v.height * 4 }
    private val files = ConcurrentHashMap<String, String>()
    private val busy = Semaphore(6)
    @Volatile private var turn = 0

    /** Another library has other covers under the same numbers. */
    fun clear() { turn++; cache.evictAll(); files.clear(); washes.evictAll(); halos.evictAll() }

    private fun key(a: Album, size: Int) = "${a.id}-$size"
    fun ready(a: Album, size: Int): ImageBitmap? = if (a.id == Liked.ID) Liked.picture else cache[key(a, size)]
    fun ready(photo: String): ImageBitmap? = cache[photo]
    fun file(a: Album, size: Int): File? = files[key(a, size)]?.let(::File)

    suspend fun fetch(a: Album, size: Int): String? = files[key(a, size)] ?: if (a.thumb == null) null else
        runCatching { engine.call<String>("cover") { put("album", a.id); put("size", size) } }.getOrNull()?.also { files[key(a, size)] = it }

    suspend fun cover(a: Album, size: Int): ImageBitmap? = ready(a, size) ?: keep(key(a, size)) { fetch(a, size) }
    suspend fun photo(path: String): ImageBitmap? = ready(path) ?: keep(path) { picture(path, SMALL, SMALL) }
    suspend fun picture(path: String, w: Int, h: Int): String? = runCatching { engine.call<String>("picture") { put("path", path); put("width", w); put("height", h) } }.getOrNull()

    private suspend fun keep(key: String, file: suspend () -> String?): ImageBitmap? {
        val mine = turn
        val i = busy.withPermit { cache[key] ?: file()?.let { decode(it) } } ?: return null
        if (mine == turn) cache.put(key, i)
        return i
    }

    /** Straight onto the graphics chip, so showing it costs the screen nothing. */
    suspend fun decode(file: String): ImageBitmap? = withContext(Dispatchers.IO) {
        runCatching { ImageDecoder.decodeBitmap(ImageDecoder.createSource(File(file))) { d, _, _ -> d.allocator = ImageDecoder.ALLOCATOR_HARDWARE }.asImageBitmap() }.getOrNull()
    }

    // A cover's colours, as one soft picture

    private val washes = LruCache<String, ImageBitmap>(60)
    private val halos = LruCache<String, ImageBitmap>(24)
    fun wash(a: Album?, c: Colours): ImageBitmap {
        val k = (a?.id ?: "") + c.tone + c.key.value
        return washes[k] ?: draw(c.wash).also { washes.put(k, it) }
    }
    fun halo(a: Album) = halos[a.id]
    /** The cover's own light, spilling past its edges. Made once and small, so nothing blurs while it moves. */
    suspend fun halo(a: Album, key: Color): ImageBitmap? = halos[a.id] ?: withContext(Dispatchers.Default) {
        val f = fetch(a, SMALL) ?: return@withContext null
        val b = BitmapFactory.decodeFile(f, BitmapFactory.Options().apply { inSampleSize = 2 }) ?: return@withContext null
        light(b, key).also { halos.put(a.id, it) }
    }

    companion object {
        const val SMALL = 320
        const val LARGE = 800
        /** How far a cover's light reaches past each side, as a part of the cover. */
        const val SPILL = 0.35f

        private fun lin(c: Float) = if (c <= 0.04045f) c / 12.92f else ((c + 0.055f) / 1.055f).pow(2.4f)
        private fun enc(c: Float) = c.coerceIn(0f, 1f).let { if (it <= 0.0031308f) 12.92f * it else 1.055f * it.pow(1 / 2.4f) - 0.055f }

        /** 6 by 6 colours, blended in Oklab so the middles don't go grey, with a little noise so no bands show. */
        private fun draw(wash: List<Color>): ImageBitmap {
            val n = 160
            val g = Array(36) { i ->
                val c = wash[i]
                val r = lin(c.red); val gr = lin(c.green); val b = lin(c.blue)
                val x = cbrt(0.41222147f * r + 0.53633254f * gr + 0.05144599f * b); val y = cbrt(0.2119035f * r + 0.6806995f * gr + 0.10739696f * b); val z = cbrt(0.08830246f * r + 0.28171884f * gr + 0.6299787f * b)
                floatArrayOf(0.21045426f * x + 0.7936178f * y - 0.00407205f * z, 1.9779985f * x - 2.4285922f * y + 0.4505937f * z, 0.02590404f * x + 0.78277177f * y - 0.80867577f * z)
            }
            // Weights for a smooth curve through the grid, the same across and down.
            val at = Array(n) { IntArray(4) }; val w = Array(n) { FloatArray(4) }
            for (i in 0 until n) {
                val x = i / (n - 1f) * 5; val k = min(4, x.toInt()); val t = x - k; val t2 = t * t; val t3 = t2 * t
                at[i] = intArrayOf(max(0, k - 1), k, k + 1, min(5, k + 2))
                w[i] = floatArrayOf((1 - 3 * t + 3 * t2 - t3) / 6, (4 - 6 * t2 + 3 * t3) / 6, (1 + 3 * t + 3 * t2 - 3 * t3) / 6, t3 / 6)
            }
            var seed = 7
            fun put(v: Float): Int { seed = seed * 1_664_525 + 1_013_904_223; return (enc(v) * 255 + (seed ushr 24) / 256f).toInt().coerceIn(0, 255) }
            val out = IntArray(n * n); val row = Array(6) { FloatArray(3) }
            for (y in 0 until n) {
                for (x in 0 until 6) for (c in 0 until 3) { var s = 0f; for (j in 0 until 4) s += g[at[y][j] * 6 + x][c] * w[y][j]; row[x][c] = s }
                for (x in 0 until n) {
                    var l0 = 0f; var a0 = 0f; var b0 = 0f
                    for (j in 0 until 4) { val r = row[at[x][j]]; val k = w[x][j]; l0 += r[0] * k; a0 += r[1] * k; b0 += r[2] * k }
                    val a = l0 + 0.39633778f * a0 + 0.21580376f * b0; val b = l0 - 0.10556135f * a0 - 0.06385417f * b0; val d = l0 - 0.08948418f * a0 - 1.2914855f * b0
                    val l = a * a * a; val m = b * b * b; val s = d * d * d
                    out[y * n + x] = -0x1000000 or (put(4.0767417f * l - 3.3077116f * m + 0.23096993f * s) shl 16) or (put(-1.268438f * l + 2.6097574f * m - 0.3413194f * s) shl 8) or put(-0.00419609f * l - 0.7034186f * m + 1.7076147f * s)
                }
            }
            return Bitmap.createBitmap(out, n, n, Bitmap.Config.ARGB_8888).asImageBitmap()
        }

        private fun light(art: Bitmap, key: Color): ImageBitmap {
            val side = 64; val pad = (side * SPILL).toInt(); val n = side + 2 * pad
            val px = IntArray(side * side)
            Bitmap.createScaledBitmap(art, side, side, true).getPixels(px, 0, side, 0, 0, side, side)
            fun part(p: Int, s: Int) = (p shr s and 255) / 255f
            // Black gives no light, so it's left out and the colours beside it spread there. A cover that's nearly all black glows in the album's main colour.
            val bright = FloatArray(px.size) { i -> min(1f, max(part(px[i], 16), max(part(px[i], 8), part(px[i], 0))) * 3.3f) }
            val share = ((0.62f - bright.average().toFloat()) / 0.2f).coerceIn(0f, 1f)
            val c = Array(4) { FloatArray(n * n) }
            for (y in 0 until side) for (x in 0 until side) {
                val i = y * side + x; val o = (y + pad) * n + x + pad; val b = bright[i]
                val r = part(px[i], 16); val g = part(px[i], 8); val bl = part(px[i], 0); val grey = 0.2126f * r + 0.7152f * g + 0.0722f * bl
                fun mix(v: Float, k: Float) = ((grey + (v - grey) * 1.3f).coerceIn(0f, 1f)) * b + k * share * (1 - b)
                c[0][o] = mix(r, key.red); c[1][o] = mix(g, key.green); c[2][o] = mix(bl, key.blue); c[3][o] = b + share * (1 - b)
            }
            for (l in c) blur(l, n, side * 0.13f)
            val out = IntArray(n * n) { i ->
                val a = c[3][i].coerceIn(0f, 1f)
                fun v(x: Float) = if (a > 0.002f) (x / a * 255).roundToInt().coerceIn(0, 255) else 0
                ((a * 255).roundToInt() shl 24) or (v(c[0][i]) shl 16) or (v(c[1][i]) shl 8) or v(c[2][i])
            }
            return Bitmap.createBitmap(out, n, n, Bitmap.Config.ARGB_8888).asImageBitmap()
        }

        fun blur(v: FloatArray, n: Int, sigma: Float, h: Int = v.size / n) {
            val r = (sigma * 2.6f).toInt().coerceAtLeast(1); val w = FloatArray(r + 1) { exp(-it * it / (2 * sigma * sigma)) }; val all = w[0] + 2 * w.drop(1).sum()
            val t = FloatArray(v.size)
            for (y in 0 until h) for (x in 0 until n) { var s = v[y * n + x] * w[0]; for (k in 1..r) { if (x >= k) s += v[y * n + x - k] * w[k]; if (x + k < n) s += v[y * n + x + k] * w[k] }; t[y * n + x] = s / all }
            for (y in 0 until h) for (x in 0 until n) { var s = t[y * n + x] * w[0]; for (k in 1..r) { if (y >= k) s += t[(y - k) * n + x] * w[k]; if (y + k < h) s += t[(y + k) * n + x] * w[k] }; v[y * n + x] = s / all }
        }

        /** What carries on beside a wide picture: soft copies, mirrored so the colours match where they meet. */
        suspend fun sides(file: String): ImageBitmap? = withContext(Dispatchers.Default) {
            val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file, o)
            val b = BitmapFactory.decodeFile(file, BitmapFactory.Options().apply { inSampleSize = max(1, o.outHeight / 128) }) ?: return@withContext null
            val h = 96; val one = max(1, b.width * h / b.height); val w = one * 3
            val px = IntArray(one * h); Bitmap.createScaledBitmap(b, one, h, true).getPixels(px, 0, one, 0, 0, one, h)
            val c = Array(3) { k -> FloatArray(w * h) { i -> val x = i % w; val n = x / one; val u = x % one; (px[i / w * one + if (n == 1) u else one - 1 - u] shr (16 - 8 * k) and 255) / 255f } }
            for (l in c) blur(l, w, 7f, h)
            // The edges fade to black without it.
            val even = FloatArray(w * h) { 1f }.also { blur(it, w, 7f, h) }
            fun v(k: Int, i: Int) = (c[k][i] / even[i] * 255).roundToInt().coerceIn(0, 255)
            Bitmap.createBitmap(IntArray(w * h) { i -> -0x1000000 or (v(0, i) shl 16) or (v(1, i) shl 8) or v(2, i) }, w, h, Bitmap.Config.ARGB_8888).asImageBitmap()
        }
    }
}

class Colours(val key: Color, val keyInk: Color, val ink: Color, val dim: Color, val wash: List<Color>, val tone: String) {
    constructor(p: Palette) : this(hex(p.key), hex(p.keyInk), hex(p.ink), hex(p.dim), p.wash.map(::hex), p.tone)
    val isLight get() = tone == "light"
    companion object {
        /** For an album with no cover, or one whose colours aren't ready. */
        val plain = Colours(Color(0xFF2B2B2B), Color.White, Color.White, Color(0xFFABABAB), List(36) { Color(0xFF1C1C1C) }, "dark")
        private fun hex(s: String) = Color(0xFF000000L or s.drop(1).toLong(16))
    }
}
