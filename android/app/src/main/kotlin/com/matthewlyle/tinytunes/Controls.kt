package com.matthewlyle.tinytunes

import android.media.MediaRouter2
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

object Controls {
    @Composable fun words() = Type.tall(23, 18) + Type.tall(21, 16)
    @Composable fun time() = Type.tall(18, 15) - 18.dp
    @Composable fun high(): Dp = 144.dp + words() + time()
}

/** The song, its time and the buttons, under your thumb. An album that isn't playing has one Play button. */
@Composable fun Controls(r: Room, low: Dp) {
    val p = music.player; val open = r.queue.isOpen && !r.queue.small; val here = r.here || open && music.song != null; val c = if (open) Colours.plain else r.tone
    val ink by animateColorAsState(c.ink, tween(300), label = "ink"); val dim by animateColorAsState(c.dim, tween(300), label = "dim")
    val track = if (here) music.song?.track else r.tracks.getOrNull(r.pick); val long = (track?.ms ?: 0) / 1000.0
    var drag by remember { mutableStateOf<Double?>(null) }
    val at = if (here) drag ?: p.seconds.coerceAtMost(long) else r.from.coerceAtMost(long)
    val come by animateFloatAsState(if (here) 1f else 0f, spring(0.46f, 0.16f), label = "keys"); val wide by animateFloatAsState(if (drag != null) 1f else 0f, spring(0.25f), label = "bar")
    Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 26.dp + low)) {
        val shown by animateFloatAsState(if (open) 0f else 1f, tween(200), label = "words")
        AnimatedContent(track, Modifier.graphicsLayer { alpha = shown }.then(if (open) Modifier.clearAndSetSemantics { } else Modifier), { fadeIn(tween(200)) togetherWith fadeOut(tween(200)) }, contentKey = { it?.id }, label = "song") { t ->
            Row(Modifier.fillMaxWidth().height(Controls.words()), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) { Words(t?.title ?: "", round(18, 600), ink, Modifier.height(Type.tall(23, 18))); Words(t?.artist ?: t?.let { music.byID[it.album]?.artist } ?: "", round(16), dim, Modifier.height(Type.tall(21, 16))) }
                // The heart's edge is the time bar's. Behind the queue it can't be touched.
                if (t != null && (!open || shown > 0f)) HeartButton(t, ink, Modifier.offset(x = 13.dp))
            }
        }
        val go by rememberUpdatedState(here); val all by rememberUpdatedState(long)
        Box(Modifier.padding(top = 4.dp).fillMaxWidth().height(26.dp).systemGestureExclusion().pointerInput(Unit) {
            awaitEachGesture {
                val d = awaitFirstDown(); if (!go) return@awaitEachGesture
                d.consume(); Touch.step(); drag = all * (d.position.x / size.width).coerceIn(0f, 1f)
                while (true) { val x = awaitPointerEvent().changes.firstOrNull { it.id == d.id } ?: break; x.consume(); if (!x.pressed) break; drag = all * (x.position.x / size.width).coerceIn(0f, 1f) }
                drag?.let { Touch.tap(); music.player.seek(it) }; drag = null
            }
        }.semantics { contentDescription = "Time"; stateDescription = "${clock(at)} of ${clock(long)}"; if (here) { progressBarRangeInfo = ProgressBarRangeInfo(at.toFloat(), 0f..long.toFloat().coerceAtLeast(1f), 0); setProgress { music.player.seek(it.toDouble()); true } } }.drawBehind {
            val h = mix(6.dp.toPx(), 14.dp.toPx(), wide); val y = (size.height - h) / 2; val b = Rect(0f, y, size.width, y + h); val path = Path().apply { addRoundRect(RoundRect(b, CornerRadius(h / 2))) }
            clipPath(path) { drawRect(ink, b.topLeft, b.size, alpha = 0.24f); if (long > 0) drawRect(ink, b.topLeft, Size((size.width * at / long).toFloat(), h)) }
        })
        Row(Modifier.fillMaxWidth().offset(y = (-4).dp).graphicsLayer { translationY = 5.dp.toPx() * wide }.clearAndSetSemantics { }) {
            val tc = if (drag != null) ink else dim
            Words(clock(at), round(15, digits = true), tc, Modifier.height(Type.tall(18, 15))); Spacer(Modifier.weight(1f)); Words(clock(long), round(15, digits = true), tc, Modifier.height(Type.tall(18, 15)))
        }
        Box(Modifier.fillMaxWidth().height(60.dp), Alignment.Center) {
            val context = LocalContext.current; val playing = here && p.playing; val other = music.song?.album
            Box(Modifier.align(Alignment.CenterStart).offset(x = (-7).dp)) {
                AnimatedContent(if (here) 1 else if (other != null) 2 else 0, transitionSpec = { fadeIn(tween(200)) togetherWith fadeOut(tween(120)) }, label = "left") {
                    when (it) {
                        1 -> Box(Modifier.size(48.dp).press("Choose where it plays", 0.86f) { runCatching { MediaRouter2.getInstance(context).showSystemOutputSwitcher() } }, Alignment.Center) { Icon(R.drawable.ic_headphones, 24.dp, ink) }
                        2 -> Box(Modifier.size(48.dp).press("Open what's playing", 0.9f) { r.showPlaying() }, Alignment.Center) { if (other != null) CoverArt(other, Modifier.size(36.dp)) }
                        else -> {}
                    }
                }
            }
            // Previous and Next come out of the Play button once the album plays.
            for ((d, icon, name) in listOf(Triple(-1, R.drawable.ic_fast_rewind, "Previous"), Triple(1, R.drawable.ic_fast_forward, "Next"))) {
                val nudge = remember { Animatable(0f) }; var n by remember { mutableIntStateOf(0) }
                LaunchedEffect(n) { if (n > 0 && !calm) { nudge.to(1f, tween(70)); nudge.to(0f, spring(0.34f, 0.35f)) } }
                if (come > 0.01f) Box(Modifier.graphicsLayer { translationX = d * (82.dp.toPx() * come + 5.dp.toPx() * nudge.value); val s = mix(0.4f, 1f, come); scaleX = s; scaleY = s; alpha = come.coerceIn(0f, 1f) }.size(66.dp, 60.dp).press(name, 0.86f, enabled = here) { n++; Touch.tap(); if (d > 0) music.next() else music.previous() }, Alignment.Center) { Icon(icon, 38.dp, ink) }
            }
            val can = here || music.can(r.record)
            Box(Modifier.graphicsLayer { alpha = if (can) 1f else 0.4f }.size(72.dp, 60.dp).press(if (playing) "Pause" else "Play", 0.86f, enabled = can) { Touch.tap(); if (here) music.toggle() else r.play(r.pick, r.from) }, Alignment.Center) { Swap(if (playing) R.drawable.ic_pause else R.drawable.ic_play_arrow, 60.dp, ink) }
            // The black circle under it is the queue itself.
            Box(Modifier.align(Alignment.CenterEnd).offset(x = 2.dp).size(48.dp).onSpot("queue").press(if (open) "Close the queue" else "Queue", 0.86f) { r.queue.toggle() }, Alignment.Center) {
                val n = r.added
                AnimatedContent(if (n != null && !open) "+$n" else if (open) "x" else "", transitionSpec = { (fadeIn(tween(160)) + androidx.compose.animation.scaleIn(spring(0.4f, 0.2f), 0.4f)) togetherWith (fadeOut(tween(120)) + androidx.compose.animation.scaleOut(tween(140), 0.4f)) }, contentAlignment = Alignment.Center, label = "queue") {
                    if (it.startsWith("+")) Words(it, round(16, 700)) else Icon(if (it == "x") R.drawable.ic_close else R.drawable.ic_queue_music, 24.dp)
                }
            }
        }
    }
}
