package com.matthewlyle.tinytunes

import android.system.Os
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Lets a test build use a pretend server, pretend connections and slow motion. Set with `adb shell setprop debug.tinytunes.…`. The app you use ignores all of it. */
object Checks {
    private fun read(name: String): String? = if (!BuildConfig.CHECKS) null else
        runCatching { ProcessBuilder("/system/bin/getprop", "debug.tinytunes.$name").start().inputStream.bufferedReader().readText().trim() }.getOrNull()?.ifEmpty { null }

    val server = read("server")?.also { Os.setenv("TINYTUNES_TEST_SERVER", it, true) }
    /** Remembers signing in as the app you use does, and starts signed out. */
    val fresh = server != null && read("fresh") != null
    /** Starts signed in, with no library chosen. */
    val half = fresh && read("fresh") == "half"
    val slow = read("slow")?.toFloatOrNull() ?: 1f
    val net get() = Net.entries.find { it.name.equals(read("net"), ignoreCase = true) }

    /** Where to look for a newer version. */
    val updates = read("updates")

    /** A number and what to do, such as `3_play_1201_0`. The number makes the same thing new again. */
    fun watchWords(scope: CoroutineScope, f: (List<String>) -> Unit) {
        if (server == null) return
        scope.launch { var was = read("do"); while (true) { delay(200); val n = read("do"); if (n != null && n != was) { was = n; f(n.split('_').drop(1)) } } }
    }

    fun watchNet(scope: CoroutineScope, f: (Net) -> Unit) { scope.launch { var was = net; while (true) { delay(300); val n = net; if (n != null && n != was) { was = n; f(n) } } } }
}
