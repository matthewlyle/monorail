package com.matthewlyle.tinytunes

import android.content.ComponentName
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import java.io.File
import kotlin.math.abs
import kotlin.math.max

/** Plays one song at a time. The next one waits behind it with its start already loaded, so skipping doesn't wait. */
@OptIn(UnstableApi::class)
class Player(private val m: Music) {
    private val http = DefaultHttpDataSource.Factory().setUserAgent(Say.app).setConnectTimeoutMs(8000).setReadTimeoutMs(12000)
    /** The key for each server address. It goes in a header, never in the address, and only to that server. */
    private val keys = java.util.concurrent.ConcurrentHashMap<String, String>()
    private fun place(u: Uri) = "${u.scheme}://${u.authority}"
    /** Where the server is now. A song that was begun at another address carries on from this one. */
    @Volatile private var here: String? = null
    private val web = ResolvingDataSource.Factory(DefaultDataSource.Factory(m.app, http)) { d: DataSpec ->
        val was = place(d.uri)
        val at = here?.takeIf { keys.containsKey(was) } ?: was
        val k = keys[at]
        if (k == null) d else d.withUri(Uri.parse(at + d.uri.toString().removePrefix(was))).withAdditionalHeaders(mapOf("X-Plex-Token" to k, "X-Plex-Product" to Say.app))
    }
    private val feeds = Feeds(m.engine)
    private val source = DataSource.Factory { Either(web.createDataSource(), FeedSource(m.engine, feeds)) }
    val exo: ExoPlayer = ExoPlayer.Builder(m.app).setMediaSourceFactory(DefaultMediaSourceFactory(source).setLoadErrorHandlingPolicy(Patient))
        .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(30_000, 120_000, 1500, 3000).setTargetBufferBytes(48 shl 20).build())
        // It pauses for calls, and when headphones come out.
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
        .setHandleAudioBecomingNoisy(true).setWakeMode(C.WAKE_MODE_NETWORK).build().apply {
            preloadConfiguration = ExoPlayer.PreloadConfiguration(10_000_000)
        }
    val front = Front(exo)

    var playing by mutableStateOf(false); private set
    var seconds by mutableDoubleStateOf(0.0); private set
    var forward by mutableStateOf(true); private set
    /** Milliseconds from asking for a song to hearing it. */
    val startTimes = ArrayList<Long>()
    private var asked = 0L

    private var song: Queued? = null
    private var noted = 0.0
    var told = false; private set
    /** This time through this song. Going back to one starts another. */
    private var turn = 0L
    /** Where each song's own clock starts, for one the server makes smaller as it goes. It can only be played through, so jumping asks for it again. */
    private val base = HashMap<String, Double>()
    /** Songs that have to be sent the other way, because this one didn't work. */
    private val other = HashSet<String>()
    private var broken = false
    private var tries = 0
    private class Hush(val since: Long, val why: String, val second: Double) { var said = false }
    /** The sound isn't there though it should be. */
    private var hush: Hush? = null
    private var jumped = 0L

    private fun hushed() {
        if (hush == null && playing && song != null) hush = Hush(SystemClock.elapsedRealtime(), if (asked != 0L) "start" else if (SystemClock.elapsedRealtime() - jumped < 2000) "jump" else "dry", seconds)
    }
    private fun heardAgain(end: String) {
        val h = hush ?: return
        hush = null
        val after = (SystemClock.elapsedRealtime() - h.since) / 1000.0
        // A start is logged by itself, and nobody hears a moment.
        if (!h.said && (h.why != "dry" || after <= 0.3) || h.why == "start" && end == "back") return
        log("heard") { put("why", h.why); put("second", h.second); put("after", after); put("end", end) }
    }
    /** Something for the log on this phone. */
    fun log(what: String, more: JsonObjectBuilder.() -> Unit = {}) {
        val q = song; val at = System.currentTimeMillis(); val net = m.net.name.lowercase(); val away = !m.shown
        val kind = if (q != null && base.containsKey(q.id.toString())) "smaller" else if (q != null && m.downloads.file(q.track) != null) "here" else "whole"
        m.scope.launch { m.engine.tell("log") { put("what", what); put("at", at); put("net", net); put("kind", kind); put("away", away); more() } }
    }

    init {
        exo.addListener(object : androidx.media3.common.Player.Listener {
            override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                if (reason == androidx.media3.common.Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) moveOn(item)
            }
            override fun onPlayWhenReadyChanged(on: Boolean, reason: Int) {
                if (on == playing || song == null) return
                playing = on
                hurry(on)
                if (!on) {
                    note()
                    heardAgain("left")
                    if (reason == androidx.media3.common.Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS || reason == androidx.media3.common.Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY) log("taken")
                }
                report()
            }
            override fun onIsPlayingChanged(on: Boolean) { if (on) { heardAgain("back"); began() }; tick(on) }
            override fun onPlaybackStateChanged(state: Int) { if (state == androidx.media3.common.Player.STATE_BUFFERING) hushed(); wait(state == androidx.media3.common.Player.STATE_BUFFERING); if (state == androidx.media3.common.Player.STATE_ENDED && song != null) m.next() }
            override fun onPlayerError(e: PlaybackException) = failed(e)
        })
    }

    private fun item(q: Queued, at: Double = 0.0): MediaItem {
        val t = q.track
        val b = MediaItem.Builder().setMediaId(q.id.toString()).setMediaMetadata(MediaMetadata.Builder().setTitle(t.title).setArtist(q.artist).setAlbumTitle(q.album.title)
            .setDurationMs(t.ms).setArtworkUri(m.art.file(q.album, Art.LARGE)?.let(Uri::fromFile)).build())
        base.remove(q.id.toString())
        m.downloads.file(t)?.let { return b.setUri(Uri.fromFile(it)).build() }
        if (wantsSmall(t) != (t.id in other)) {
            base[q.id.toString()] = kotlin.math.floor(at)
            return b.setUri(Feeds.uri(t, at)).build()
        }
        val s = runCatching { m.engine.now<Stream>("stream") { put("part", t.part) } }.getOrElse { Stream("https://127.0.0.1/none", "") }
        if (s.token.isNotEmpty()) place(Uri.parse(s.url)).let { keys[it] = s.token; here = it }
        return b.setUri(s.url).build()
    }

    /** Gives up the ones that aren't in the player any more. */
    private fun tidy() = feeds.keep((0 until exo.mediaItemCount).mapNotNull { exo.getMediaItemAt(it).localConfiguration?.uri }.toSet())

    /** On mobile data, unless the song is already that small. Android can't play Apple Lossless either. */
    private fun wantsSmall(t: Track): Boolean {
        val large = t.kbps?.let { it > 330 } ?: (m.byID[t.album]?.lossless == true)
        val apple = t.part.endsWith(".m4a", true) && (t.kbps ?: 0) > 400
        return apple || large && m.net == Net.Mobile && m.savesData
    }

    fun play(q: Queued, forward: Boolean = true, from: Double = 0.0) {
        val was = song
        if (was != null && was.album.id != q.album.id) note()
        this.forward = forward
        heardAgain("left")
        song = q
        turn++
        told = false
        noted = from
        seconds = from
        playing = true
        broken = false
        asked = SystemClock.elapsedRealtime()
        PlayService.begin(m.app)
        val n = if (exo.mediaItemCount > exo.currentMediaItemIndex + 1) exo.getMediaItemAt(exo.currentMediaItemIndex + 1) else null
        if (from == 0.0 && n?.mediaId == q.id.toString() && exo.playerError == null) {
            exo.seekToNextMediaItem()
            exo.removeMediaItems(0, exo.currentMediaItemIndex)
            tidy()
        } else load(q, from)
        exo.play()
        hurry(true)
        report()
        dress(q)
    }

    /** Goes on with a song that was put away. `told` is whether it already counted as played. */
    fun bringBack(q: Queued, at: Double, told: Boolean, on: Boolean) {
        play(q, from = at)
        this.told = told
        if (!on) pause()
    }

    private fun load(q: Queued, at: Double) {
        val i = item(q, at)
        exo.setMediaItem(i, if (base.containsKey(i.mediaId)) 0L else (at * 1000).toLong())
        exo.prepare()
        tidy()
    }

    /** The song has little in hand, so downloads leave the connection to it. */
    @Volatile var hurried = false; private set
    private var hurrying: Job? = null
    private fun hurry(on: Boolean) {
        hurrying?.cancel()
        hurried = false
        if (!on) return
        hurrying = m.scope.launch {
            while (true) {
                val q = song ?: break
                val ahead = (exo.bufferedPosition - exo.currentPosition) / 1000.0
                val whole = m.downloads.file(q.track) != null || q.track.ms > 0 && seconds + ahead > q.track.ms / 1000.0 - 1.5
                hurried = runCatching { m.engine.now<Boolean>("ahead") { put("seconds", ahead); put("whole", whole) } }.getOrDefault(false)
                delay(1000)
            }
            hurried = false
        }
    }

    private var waiting: Job? = null
    /** It has run out of sound and waits for more. A broken connection is tried again and again meanwhile. */
    private fun wait(on: Boolean) {
        waiting?.cancel()
        if (!on) return
        waiting = m.scope.launch {
            for (n in 1..120) {
                delay(1000)
                val q = song ?: return@launch
                if (!playing) continue
                hush?.takeIf { !it.said }?.let { h -> h.said = true; log("quiet") { put("why", h.why); put("second", h.second) } }
                // Begun on Wi-Fi, and too large for the mobile connection it's on now.
                if (n >= 3 && !m.offline && !base.containsKey(q.id.toString()) && m.downloads.file(q.track) == null && wantsSmall(q.track) != (q.track.id in other)) load(q, seconds)
                if (n >= 15 && m.offline && upcoming != null) { heardAgain("next"); m.next(); return@launch }
            }
            // Music that comes back much later would be a surprise.
            if (playing) { heardAgain("paused"); exo.pause() }
        }
    }

    private fun moveOn(item: MediaItem?) {
        note(over = true)
        m.tell("next", quiet = true)
        val q = m.song
        if (q == null) return stop()
        if (q.id.toString() != item?.mediaId) return play(q)
        song = q
        turn++
        told = false
        noted = 0.0
        seconds = 0.0
        forward = true
        asked = SystemClock.elapsedRealtime()
        if (exo.currentMediaItemIndex > 0) exo.removeMediaItems(0, exo.currentMediaItemIndex)
        tidy()
        began()
        report()
        dress(q)
    }

    fun toggle() {
        if (song == null) return
        if (playing) { exo.pause() } else {
            // The time spent paused isn't part of the wait.
            if (asked != 0L) asked = SystemClock.elapsedRealtime()
            if (broken || exo.playerError != null) { broken = false; load(song!!, seconds) }
            PlayService.begin(m.app)
            exo.play()
            wait(exo.playbackState == androidx.media3.common.Player.STATE_BUFFERING)
        }
    }
    fun pause() { exo.pause() }

    fun seek(to: Double) {
        val q = song ?: return
        val end = q.track.ms / 1000.0
        val at = to.coerceIn(0.0, max(0.0, end - 0.5))
        seconds = at
        jumped = SystemClock.elapsedRealtime()
        if (base.containsKey(q.id.toString())) load(q, at) else exo.seekTo((at * 1000).toLong())
        report()
    }

    fun stop() {
        note()
        heardAgain("left")
        song = null
        playing = false
        hurry(false)
        seconds = 0.0
        exo.stop()
        exo.clearMediaItems()
        tidy()
        base.clear()
        keys.clear()
        here = null
        report()
    }

    /** Keeps the server's dashboard up to date. Stopped from there, the music pauses. Without a connection there's nothing to show. */
    fun report(quitting: Boolean = false) {
        val q = song
        val over = runCatching {
            m.engine.now<Boolean>("playing") {
                put("quitting", quitting)
                if (q != null && !quitting && !m.offline) putJsonObject("song") {
                    put("play", turn); put("track", q.track.id); put("ms", q.track.ms); put("at", (seconds * 1000).toLong().coerceAtLeast(0)); put("playing", playing); put("device", device)
                }
            }
        }.getOrDefault(false)
        if (over && playing) exo.pause()
    }
    private val device = Settings.Global.getString(m.app.contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL

    val upcoming get() = (m.queue.asSequence() + m.after.asSequence()).firstOrNull { m.canPlay(it.track) }

    /** Loads the start of whatever comes next. Called again when the queue changes. */
    fun prepare() {
        val q = song ?: return
        val u = upcoming
        val i = exo.currentMediaItemIndex + 1
        val has = if (exo.mediaItemCount > i) exo.getMediaItemAt(i).mediaId else null
        if (has == u?.id?.toString() || exo.mediaItemCount == 0 || q !== m.song) return
        if (has != null) exo.removeMediaItems(i, exo.mediaItemCount)
        if (u != null) exo.addMediaItem(item(u))
        tidy()
    }

    /** The server is somewhere else, or the next song has to be another size. */
    fun moved() {
        if (song == null) return
        m.engine.now<Boolean?>("feed_again")
        runCatching { m.engine.now<Stream>("stream") { put("part", "/") } }.getOrNull()?.let { s -> place(Uri.parse(s.url)).let { keys[it] = s.token; here = it } }
        val i = exo.currentMediaItemIndex + 1
        if (exo.mediaItemCount > i) exo.removeMediaItems(i, exo.mediaItemCount)
        prepare()
        if (broken && playing) { broken = false; load(song!!, seconds); exo.play() }
    }

    /** Whether the next song is already loaded nearly to its end, so it plays without a connection. */
    fun holds(t: Track): Boolean = false

    private fun failed(e: PlaybackException) {
        val q = song ?: return
        val network = e.errorCode in 2000..2003
        log("failed") { put("code", e.errorCode) }
        when {
            !network && tries++ < 1 -> { if (!other.add(q.track.id)) other.remove(q.track.id); load(q, seconds); exo.play() }
            m.offline && upcoming != null -> m.next()
            network -> { broken = true; exo.pause(); playing = false; note() }
            upcoming != null -> m.next()
            else -> { broken = true; exo.pause(); playing = false }
        }
    }

    private fun began() {
        val q = song ?: return
        tries = 0
        if (asked == 0L) return
        val after = SystemClock.elapsedRealtime() - asked
        startTimes += after
        log("began") { put("after", after / 1000.0) }
        asked = 0
        m.noting(q, seconds)
        prepare()
    }

    /** A song that's all but over is left at its start. */
    private fun note(over: Boolean = false) {
        val q = song ?: return
        noted = seconds
        m.noting(q, if (over || q.track.ms / 1000.0 - seconds < 10) 0.0 else seconds)
    }

    private var ticker: Job? = null
    private fun tick(on: Boolean) {
        ticker?.cancel()
        if (!on) return
        ticker = m.scope.launch {
            while (true) {
                val q = song ?: return@launch
                val was = seconds
                seconds = exo.currentPosition / 1000.0 + (base[q.id.toString()] ?: 0.0)
                // A song counts once nine tenths of it has gone by, the same as in Plex's own apps. A jump on its own doesn't count.
                if (!told && seconds - was in 0.0..5.0 && q.track.ms > 0 && seconds >= q.track.ms / 1000.0 * 0.9) { told = true; m.counted(q, turn.takeIf { !m.offline }) }
                if (abs(seconds - noted) >= 10) { note(); report() }
                delay(250)
            }
        }
    }
    val left get() = song?.let { max(0.0, it.track.ms / 1000.0 - seconds) } ?: 0.0

    private fun dress(q: Queued) {
        if (m.art.file(q.album, Art.LARGE) != null) return
        m.scope.launch {
            val f = m.art.fetch(q.album, Art.LARGE) ?: return@launch
            val i = exo.currentMediaItem ?: return@launch
            if (i.mediaId != q.id.toString()) return@launch
            exo.replaceMediaItem(exo.currentMediaItemIndex, i.buildUpon().setMediaMetadata(i.mediaMetadata.buildUpon().setArtworkUri(Uri.fromFile(File(f))).build()).build())
        }
    }

    /** What the lock screen and headphones see: one song, whose next and previous are the queue's. */
    inner class Front(exo: ExoPlayer) : ForwardingSimpleBasePlayer(exo) {
        override fun getState(): State {
            val s = super.getState()
            val q = song
            val b = s.buildUpon().setAvailableCommands(s.availableCommands.buildUpon()
                .addAll(COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_PREVIOUS, COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM, COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM)
                .removeAll(COMMAND_SET_SHUFFLE_MODE, COMMAND_SET_REPEAT_MODE, COMMAND_CHANGE_MEDIA_ITEMS, COMMAND_SET_MEDIA_ITEM).build())
            val from = q?.let { base[it.id.toString()] }
            if (q != null && from != null && s.playlistSize() > 0) {
                val at = (from * 1000).toLong()
                b.setContentPositionMs { this@Player.exo.currentPosition + at }
            }
            return b.build()
        }
        private fun State.playlistSize() = timeline.windowCount
        override fun handleSeek(index: Int, positionMs: Long, command: Int): ListenableFuture<*> {
            when (command) {
                COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> m.next()
                COMMAND_SEEK_TO_PREVIOUS, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> m.previous()
                else -> seek(if (positionMs == C.TIME_UNSET) 0.0 else positionMs / 1000.0)
            }
            return Futures.immediateVoidFuture()
        }
        override fun handleSetPlayWhenReady(on: Boolean): ListenableFuture<*> {
            if (on != playing) this@Player.toggle()
            return Futures.immediateVoidFuture()
        }
    }
}
