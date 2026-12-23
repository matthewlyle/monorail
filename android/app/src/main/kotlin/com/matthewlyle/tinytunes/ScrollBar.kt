package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** How far down a long page is, from 0 to 1. The first item is the page's name, and the rest are in rows of `k`. */
private fun LazyGridState.far(k: Int): Float {
    val i = layoutInfo; val seen = i.visibleItemsInfo; val first = seen.firstOrNull() ?: return 0f
    if (!canScrollForward) return 1f
    val row = first.index + if (first.index == 0) 0f else k * firstVisibleItemScrollOffset / first.size.height.coerceAtLeast(1).toFloat()
    return (row / (i.totalItemsCount - seen.size).coerceAtLeast(1)).coerceIn(0f, 1f)
}

/** Shows while a long page scrolls, and drags through it. */
@Composable fun BoxScope.ScrollBar(grid: LazyGridState, k: Int, top: Dp, bottom: Dp) {
    val long by remember(grid) { derivedStateOf { grid.layoutInfo.totalItemsCount > grid.layoutInfo.visibleItemsInfo.size * 3 } }
    if (!long) return
    var held by remember { mutableStateOf<Float?>(null) }
    var high by remember { mutableIntStateOf(0) }; var grab by remember { mutableFloatStateOf(0f) }
    val shown = remember { Animatable(0f) }; val there by remember { derivedStateOf { shown.value > 0f } }
    val busy = grid.isScrollInProgress || held != null
    LaunchedEffect(busy) { if (busy) shown.animateTo(1f, tween(120)) else { delay(900); shown.animateTo(0f, tween(250)) } }
    val wide by animateDpAsState(if (held != null) 8.dp else 4.dp, tween(if (calm) 0 else 150), label = "bar")

    Box(Modifier.align(Alignment.TopEnd).padding(top = top, bottom = bottom).fillMaxHeight().width(32.dp).onSizeChanged { high = it.height }) {
        if (there) Box(
            Modifier.offset { IntOffset(0, ((held ?: grid.far(k)) * (high - 56.dp.roundToPx())).toInt()) }.width(32.dp).height(56.dp).systemGestureExclusion()
                .pointerInput(grid, k) {
                    detectVerticalDragGestures({ grab = grid.far(k); held = grab; Touch.tap() }, { held = null }, { held = null }) { c, by ->
                        c.consume()
                        grab += by / (high - size.height).coerceAtLeast(1)
                        val f = grab.coerceIn(0f, 1f); held = f
                        val i = grid.layoutInfo; val to = f * (i.totalItemsCount - i.visibleItemsInfo.size).coerceAtLeast(1)
                        if (to < 1) grid.requestScrollToItem(0) else {
                            val row = ((to - 1) / k).toInt(); val tall = i.visibleItemsInfo.lastOrNull()?.size?.height ?: 0
                            grid.requestScrollToItem(1 + row * k, ((to - 1 - row * k) / k * tall).toInt())
                        }
                    }
                }.graphicsLayer { alpha = shown.value },
            Alignment.CenterEnd,
        ) { Box(Modifier.padding(end = 4.dp).width(wide).height(56.dp).background(Color.White.copy(alpha = 0.6f), CircleShape)) }
    }
}
