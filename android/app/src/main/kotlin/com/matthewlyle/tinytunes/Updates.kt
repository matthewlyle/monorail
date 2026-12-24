package com.matthewlyle.tinytunes

import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageInstaller.SessionParams
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.core.net.toUri
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * Finds a newer version, fetches it on Wi-Fi and installs it while you're away. Android asks the first time.
 * Android only accepts one signed with the same key as this one.
 */
object Updates {
    @Serializable private class Newest(val version: Long)
    private const val DAY = 86_400_000L
    /** GitHub's name for whichever version is newest. A test build has nowhere to look unless it's told. */
    private val from get() = if (BuildConfig.CHECKS) Checks.updates else "https://github.com/matthewlyle/monorail/releases/latest/download"
    private val app get() = music.app
    private val file get() = File(app.cacheDir, "update.apk")
    private val mine by lazy { app.packageManager.getPackageInfo(app.packageName, 0).longVersionCode }

    var ready by mutableStateOf(false); private set
    private var looking: Job? = null
    private var offered = false
    /** You said yes, and Android's own page about installing apps is open. */
    private var allowing = false
    /** Android wants you to say yes to this one. */
    private var asks = false
    var front: MainActivity? = null; private set

    private val allowed get() = app.packageManager.canRequestPackageInstalls()

    fun start() {
        ready = isNewer(file)
        if (!ready) file.delete()
    }

    private fun isNewer(f: File) = f.exists() && app.packageManager.getPackageArchiveInfo(f.path, 0)?.let { it.packageName == app.packageName && it.longVersionCode > mine } == true

    fun shown(a: MainActivity) {
        front = a
        app.getSystemService(JobScheduler::class.java).cancel(UpdateJob.ID)
        if (allowing) { allowing = false; if (allowed) return install() }
        offer()
        look()
    }

    fun hidden(a: MainActivity) {
        if (front === a) front = null
        if (ready && allowed && !asks) UpdateJob.plan(app)
    }

    private fun look() {
        val base = from ?: return
        val now = System.currentTimeMillis()
        if (music.net != Net.Wifi || looking?.isActive == true || now - settings.getLong("looked", 0) in 0 until DAY) return
        looking = music.scope.launch {
            try {
                val newest = withContext(Dispatchers.IO) { fetch("$base/android.json") { Json.decodeFromString<Newest>(it.reader().readText()) } }
                if (newest.version > mine && !(ready && has(newest.version))) {
                    val part = File(app.cacheDir, "update.part")
                    withContext(Dispatchers.IO) { fetch("$base/Monorail.apk") { i -> part.outputStream().use { i.copyTo(it) } } }
                    if (!isNewer(part) || !part.renameTo(file)) throw IOException("not an update")
                    ready = true
                    asks = false
                    offer()
                }
                settings.edit { putLong("looked", now) }
            } catch (_: IOException) {
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    private fun has(v: Long) = app.packageManager.getPackageArchiveInfo(file.path, 0)?.longVersionCode == v

    private fun <T> fetch(url: String, read: (java.io.InputStream) -> T): T {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = 10_000
        c.readTimeout = 30_000
        try {
            if (c.responseCode != 200) throw IOException("status ${c.responseCode}")
            return c.inputStream.use(read)
        } finally { c.disconnect() }
    }

    /** Only when Android wouldn't let it happen by itself. */
    private fun offer() {
        if (!ready || offered) return
        music.scope.launch {
            // The app is still opening.
            delay(1500)
            if (!ready || offered || front == null || music.stage != Stage.Ready || allowed && !asks) return@launch
            offered = true
            deck.say(Said("An update is ready", button = "Update") { update() })
        }
    }

    fun update() {
        if (allowed) return install()
        allowing = true
        front?.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:${app.packageName}".toUri()))
    }

    private var installing = false
    fun install(sentIt: () -> Unit = {}) {
        if (!ready || installing) return sentIt()
        installing = true
        music.scope.launch {
            val sent = withContext(Dispatchers.IO) { runCatching {
                val i = app.packageManager.packageInstaller
                i.mySessions.forEach { runCatching { i.abandonSession(it.sessionId) } }
                val p = SessionParams(SessionParams.MODE_FULL_INSTALL)
                p.setAppPackageName(app.packageName)
                p.setRequireUserAction(SessionParams.USER_ACTION_NOT_REQUIRED)
                i.openSession(i.createSession(p)).use { s ->
                    s.openWrite("tinytunes", 0, file.length()).use { o -> file.inputStream().use { it.copyTo(o) }; s.fsync(o) }
                    // Android fills in how it went, so this can't be immutable.
                    s.commit(PendingIntent.getBroadcast(app, 3, Intent(app, Installed::class.java), PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT).intentSender)
                }
            } }
            sentIt()
            if (sent.isFailure) { installing = false; if (front != null) deck.say(Said("The update couldn't be installed")) }
        }
    }

    fun went(i: Intent) {
        installing = false
        when (i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_SUCCESS -> Unit
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                asks = true
                val ask = i.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                if (front == null) offered = false else if (ask != null) front?.startActivity(ask)
            }
            // You said no. It's still in Settings.
            PackageInstaller.STATUS_FAILURE_ABORTED -> asks = true
            else -> { ready = false; file.delete(); if (front != null) deck.say(Said("The update couldn't be installed")) }
        }
    }
}

class Installed : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) = Updates.went(i)
}

/** A few minutes after you leave, so coming straight back doesn't find it closed. */
class UpdateJob : JobService() {
    override fun onStartJob(p: JobParameters): Boolean {
        if (Updates.front != null) return false
        if (music.player.playing || music.downloads.began > 0) { plan(this); return false }
        Updates.install { jobFinished(p, false) }
        return true
    }
    override fun onStopJob(p: JobParameters) = false

    companion object {
        const val ID = 2
        fun plan(c: Context) {
            c.getSystemService(JobScheduler::class.java).schedule(JobInfo.Builder(ID, ComponentName(c, UpdateJob::class.java)).setMinimumLatency(5 * 60_000L).build())
        }
    }
}
