package com.matthewlyle.tinytunes

import android.animation.ValueAnimator
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.Image
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.withContext
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.pow

val grey = Color(0xFFABABAB)
/** The bar, menus and sheets. */
val panel = Color(0xFF1E1E1F)
val raised = Color(0xFF2A2A2C)
val coverCorner = 6.dp

// Type

@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
private fun face(w: Int, size: Float) = Font(R.font.google_sans_flex, FontWeight(w), variationSettings = FontVariation.Settings(FontVariation.weight(w), FontVariation.Setting("ROND", 100f), FontVariation.Setting("opsz", size)))
private val reading = FontFamily(face(400, 17f), face(500, 17f), face(600, 17f), face(700, 17f))
private val display = FontFamily(face(400, 34f), face(600, 34f), face(700, 34f))
fun round(size: Number, weight: Int = 400, digits: Boolean = false, align: TextAlign = TextAlign.Unspecified): TextStyle = TextStyle(
    fontFamily = if (size.toFloat() >= 26) display else reading, fontSize = size.toFloat().sp, fontWeight = FontWeight(weight), lineHeight = 1.22.em, textAlign = align,
    letterSpacing = if (size.toFloat() >= 26) (-0.01).em else 0.em, fontFeatureSettings = if (digits) "tnum" else null,
    platformStyle = PlatformTextStyle(includeFontPadding = false), lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
)

/** How the layouts follow the phone's text size. */
object Type {
    /** The largest sizes, where words need the space more than covers do. */
    val isLarge: Boolean @Composable get() = LocalConfiguration.current.fontScale >= 1.45f
    /** A height that holds text of this size, and never gets smaller than usual. */
    @Composable fun tall(h: Number, points: Number): Dp { val k = with(LocalDensity.current) { points.toFloat().sp.toDp().value } / points.toFloat(); return ceil(h.toFloat() * max(1f, k)).dp }
}

@Composable fun Words(t: String, style: TextStyle, colour: Color = Color.White, modifier: Modifier = Modifier, lines: Int = 1) =
    BasicText(t, modifier, style.copy(color = colour), maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable fun Icon(@DrawableRes id: Int, size: Dp, colour: Color = Color.White, modifier: Modifier = Modifier) =
    Image(painterResource(id), null, modifier.size(size), colorFilter = ColorFilter.tint(colour))

// Movement

/** With Remove animations on, movement becomes a short fade. Compose would make it nothing at all, so ours keeps its own pace. */
val calm get() = !ValueAnimator.areAnimatorsEnabled()
private object Pace : MotionDurationScale { override val scaleFactor get() = Checks.slow }
fun <T> spring(time: Float, bounce: Float = 0f, still: T? = null): FiniteAnimationSpec<T> = if (calm) tween(160) else SpringSpec(1 - bounce, (2 * PI / time).pow(2.0).toFloat(), still)
val easeOut = CubicBezierEasing(0.2f, 0.7f, 0.2f, 1f)
@Composable fun rememberMotion(): CoroutineScope { val s = rememberCoroutineScope(); return remember(s) { CoroutineScope(s.coroutineContext + Pace) } }
suspend fun <T> paced(f: suspend CoroutineScope.() -> T): T = withContext(Pace, f)
typealias Moving = Animatable<Float, AnimationVector1D>
suspend fun Moving.to(v: Float, spec: AnimationSpec<Float>, speed: Float = velocity) = paced { animateTo(v, spec, speed) }

fun mix(a: Float, b: Float, t: Float) = a + (b - a) * t
fun ease(t: Float) = t.coerceIn(0f, 1f).let { it * it * (3 - 2 * it) }

// Touch

/** What you feel when you touch something. The phone's own setting for this is followed. */
object Touch {
    var view: View? = null
    private fun give(c: Int) { view?.performHapticFeedback(c) }
    /** Something started, stopped or landed. */
    fun tap() = give(HapticFeedbackConstants.CONTEXT_CLICK)
    /** Something moved one step. */
    fun step() = give(HapticFeedbackConstants.SEGMENT_TICK)
    /** It would happen if you let go now, or not any more. */
    fun armed(on: Boolean) = give(if (on) HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE else HapticFeedbackConstants.GESTURE_THRESHOLD_DEACTIVATE)
    fun switch(on: Boolean) = give(if (on) HapticFeedbackConstants.TOGGLE_ON else HapticFeedbackConstants.TOGGLE_OFF)
    /** Something large opened or closed. */
    fun soft() = give(HapticFeedbackConstants.GESTURE_END)
    fun lift() = give(HapticFeedbackConstants.LONG_PRESS)
    fun done() = give(HapticFeedbackConstants.CONFIRM)
    fun no() = give(HapticFeedbackConstants.REJECT)
}

/** Shrinks under your finger instead of rippling. */
fun Modifier.press(label: String? = null, small: Float = 0.96f, enabled: Boolean = true, role: Role = Role.Button, hint: String? = null, held: (() -> Unit)? = null, tap: () -> Unit): Modifier = composed {
    val s = remember { MutableInteractionSource() }
    val on by s.collectIsPressedAsState()
    val k by animateFloatAsState(if (on && !calm) small else 1f, spring(if (on) 0.12f else 0.34f, if (on) 0f else 0.2f), label = "press")
    graphicsLayer { scaleX = k; scaleY = k; alpha = if (on && calm) 0.6f else 1f }
        .combinedClickable(s, null, enabled, role = role, onClickLabel = hint, onLongClick = held, onLongClickLabel = held?.let { "More" }, hapticFeedbackEnabled = false, onClick = tap)
        .then(if (label != null) Modifier.semantics { contentDescription = label } else Modifier)
}

@Composable fun RoundButton(@DrawableRes icon: Int, label: String, modifier: Modifier = Modifier, side: Dp = 44.dp, lit: Boolean = false, colour: Color = raised, tap: () -> Unit) {
    Box(modifier.size(48.dp).press(label, 0.88f, tap = tap), Alignment.Center) {
        Box(Modifier.size(side).background(if (lit) Color.White else colour, CircleShape), Alignment.Center) { Icon(icon, 22.dp, if (lit) Color.Black else Color.White) }
    }
}

/** One cover. Until it loads, its own main colour holds the space. */
@Composable fun CoverArt(a: Album, modifier: Modifier = Modifier, size: Int = Art.SMALL, shape: Shape = RoundedCornerShape(coverCorner), shade: Float = 0f) =
    Pictured(a.id to size, { music.art.ready(a, size) ?: if (size != Art.SMALL) music.art.ready(a, Art.SMALL) else null }, { music.art.cover(a, size) }, music.colours(a).key, a.title.takeIf { a.thumb == null }, modifier, shape, shade)

@Composable fun PhotoArt(path: String, holding: Album?, modifier: Modifier = Modifier, shape: Shape = CircleShape) =
    Pictured(path, { music.art.ready(path) }, { music.art.photo(path) }, music.colours(holding).key, null, modifier, shape, 0f)

@Composable private fun Pictured(key: Any, ready: () -> ImageBitmap?, load: suspend () -> ImageBitmap?, base: Color, name: String?, modifier: Modifier, shape: Shape, shade: Float) {
    val era = music.era
    var image by remember(key, era) { mutableStateOf(ready()) }
    val seen = remember(key, era) { Animatable(if (image != null) 1f else 0f) }
    LaunchedEffect(key, era, music.library) {
        val i = load() ?: return@LaunchedEffect
        if (i !== image) image = i
        if (seen.value < 1f) seen.to(1f, tween(160))
    }
    Box(modifier.clip(shape).drawBehind {
        drawRect(base)
        image?.let { i ->
            // Pictures that aren't square are cut at the edges, never squashed.
            val k = max(this.size.width / i.width, this.size.height / i.height); val w = this.size.width / k; val h = this.size.height / k
            drawImage(i, IntOffset(((i.width - w) / 2).toInt(), ((i.height - h) / 2).toInt()), IntSize(w.toInt(), h.toInt()), IntOffset.Zero, IntSize(ceil(this.size.width).toInt(), ceil(this.size.height).toInt()), seen.value, filterQuality = FilterQuality.Medium)
        }
        if (shade > 0) drawRect(Color.Black, alpha = shade)
    }) { if (name != null) Words(name, round(14), grey, Modifier.align(Alignment.Center), 4) }
}
