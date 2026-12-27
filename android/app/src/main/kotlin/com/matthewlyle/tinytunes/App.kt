package com.matthewlyle.tinytunes

import android.app.Application
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.browser.customtabs.CustomTabsIntent
import androidx.browser.customtabs.CustomTabColorSchemeParams
import androidx.core.net.toUri

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        settings = getSharedPreferences(if (Checks.server != null) "checks" else "settings", MODE_PRIVATE)
        music = Music(this)
        music.start()
        DownloadJob.listen(this)
        Updates.start()
    }
}

class MainActivity : ComponentActivity() {
    override fun onCreate(state: Bundle?) {
        enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        super.onCreate(state)
        window.isNavigationBarContrastEnforced = false
        Touch.view = window.decorView
        music.showSignIn = { url ->
            val black = CustomTabColorSchemeParams.Builder().setToolbarColor(0xFF000000.toInt()).build()
            runCatching { CustomTabsIntent.Builder().setColorScheme(CustomTabsIntent.COLOR_SCHEME_DARK).setDefaultColorSchemeParams(black).setShowTitle(true).build().launchUrl(this, url.toUri()) }
        }
        // Coming back to the front closes Plex's page.
        music.signedIn = { startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)) }
        setContent { Shell() }
        if (state == null) heed(intent)
        Frames.of = window
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); heed(intent) }
    /** You tapped the song in the notification or on the lock screen. */
    private fun heed(i: Intent) { if (i.action == "room") wantsRoom = true }

    override fun onStart() { super.onStart(); music.shown = true; music.returned(); Updates.shown(this) }
    override fun onStop() { super.onStop(); music.shown = false; Updates.hidden(this) }
    override fun onDestroy() { if (Touch.view === window.decorView) Touch.view = null; if (Frames.of === window) Frames.of = null; super.onDestroy() }
}
