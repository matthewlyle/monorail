package com.matthewlyle.tinytunes

import android.os.Handler
import android.os.Looper
import android.view.FrameMetrics
import android.view.Window
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.put

/** Counts frames that came late, for the log. A simulator's numbers mean nothing. */
object Frames {
    var of: Window? = null
    private var on = false

    fun watch(what: String, time: Long = 800) {
        val w = of ?: return
        if (on) return
        on = true
        val each = 1_000_000_000L / (w.decorView.display?.refreshRate?.toLong() ?: 60).coerceAtLeast(30)
        var count = 0; var late = 0; var longest = 0L
        val l = Window.OnFrameMetricsAvailableListener { _, m, missed ->
            val t = m.getMetric(FrameMetrics.TOTAL_DURATION)
            count += 1 + missed; late += missed
            if (t > each * 3 / 2) late++
            longest = maxOf(longest, t)
        }
        w.addOnFrameMetricsAvailableListener(l, Handler(Looper.getMainLooper()))
        music.scope.launch {
            delay(time)
            w.removeOnFrameMetricsAvailableListener(l)
            on = false
            if (count > 0) music.player.log("frames") { put("name", what); put("count", count); put("late", late); put("longest", longest / 1_000_000) }
        }
    }
}
