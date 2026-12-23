package com.matthewlyle.tinytunes

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.system.ErrnoException
import android.system.OsConstants
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.put
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlin.coroutines.coroutineContext

/** Something you chose to keep. */
@Serializable data class Want(val playlist: Boolean = false, val id: String, /** Just this song of the album. */ val song: String? = null, /** An artist's radio. Its id is their name. */ val radio: Boolean = false)
private fun want(r: Record) = Want(!r.isAlbum, r.id)
private fun want(t: Track) = Want(id = t.album, song = t.id)
private fun want(artist: String) = Want(id = artist, radio = true)
/** A radio's songs, as album and song. The old ones stay until all the new ones are here. */
@Serializable private data class Picks(val songs: List<List<String>>, val old: List<List<String>>? = null)

/** `Waiting` when there's no connection it may use. `Stuck` when some songs couldn't be fetched. */
enum class Keep { None, Going, Done, Waiting, Stuck, Full }
data class Kept(val state: Keep, val done: Int = 0, val of: Int = 0)

/** Albums, playlists, artist radios and single songs kept on this phone, with their songs' own files. Each library has its own folder, because servers reuse the same numbers. */
class Downloads(private val m: Music) {
    private class Song(val name: String, val bytes: Long)
    /** Read by everything on screen that shows a download, and raised when one changes. */
    private var tick by mutableIntStateOf(0)
    /** Goes up when an album or playlist comes or goes. */
    var changes by mutableIntStateOf(0); private set
    /** Something has just landed whole. */
    var landed by mutableStateOf<String?>(null)

    private var wants = listOf<Want>()
    private val files = HashMap<String, Song>()
    private val parts = HashMap<String, Float>()
    private val failed = HashSet<String>()
    private val tries = HashMap<String, Int>()
    private var full = false
    private var tight = false
    /** You pressed Stop in the notification. It carries on when you ask, or the next time the app is opened. */
    private var held = false
    private var kept = setOf<String>()
    var some = setOf<String>(); private set
    var whole = setOf<String>(); private set
    private var songs = mapOf<Want, List<Track>>()
    private var old = mapOf<Want, List<Track>>()
    private var radios = mapOf<String, Picks>()
    private val picking = HashSet<String>()
    private var shelf: Shelfmark? = null
    private val base = File(m.app.filesDir, if (Checks.server != null) "checks-songs" else "songs")
    private val folder get() = shelf?.let { File(base, "${it.server}-${it.section}".filter { c -> c.code < 128 && (c.isLetterOrDigit() || c == '-') }) }

    /** Downloads may use mobile data. */
    var roams by mutableStateOf(settings.getBoolean("mobileDownloads", false)); private set
    fun roam(on: Boolean) { roams = on; settings.edit().putBoolean("mobileDownloads", on).apply(); restart() }

    // What's here

    private inline fun <T> seen(f: () -> T): T { tick; return f() }
    fun has(t: Track) = seen { t.id in files }
    val here: List<String> get() = seen { files.keys.toList() }
    fun file(t: Track): File? = folder?.let { d -> files[t.id]?.let { File(d, it.name) } }
    val bytes get() = seen { files.values.sumOf { it.bytes } }
    fun isWanted(r: Record) = seen { want(r) in wants }

    fun state(r: Record): Kept = seen {
        val w = want(r); val n = m.byID[r.id]?.tracks ?: 0
        // Picking every song of an album comes to the same thing.
        if (w !in wants && r.isAlbum && n > 0 && wants.count { it.song != null && it.song in kept && it.id == r.id } >= n) Kept(Keep.Done) else state(w)
    }
    fun state(artist: String): Kept = seen { state(want(artist)) }
    private fun state(w: Want): Kept {
        val l = songs[w]
        if (w !in wants || l.isNullOrEmpty()) return Kept(Keep.None)
        val missing = l.filter { it.id !in files }
        return Kept(when {
            missing.isEmpty() -> Keep.Done
            full -> Keep.Full
            held || missing.all { it.id in failed } -> Keep.Stuck
            idle -> Keep.Waiting
            else -> Keep.Going
        }, l.size - missing.size, l.size)
    }

    /** From 0 to 1. */
    fun progress(r: Record) = seen { progress(want(r)) }
    fun progress(artist: String) = seen { progress(want(artist)) }
    private fun progress(w: Want): Float { val l = songs[w]; return if (l.isNullOrEmpty()) 0f else l.sumOf { (if (it.id in files) 1f else parts[it.id] ?: 0f).toDouble() }.toFloat() / l.size }

    fun mark(t: Track): Keep = seen {
        when {
            t.id in kept -> Keep.Done
            t.id in parts -> Keep.Going
            want(t) !in wants -> Keep.None
            full -> Keep.Full
            held || t.id in failed -> Keep.Stuck
            idle -> Keep.Waiting
            else -> Keep.Going
        }
    }
    /** It comes with an album or playlist you chose, or with a radio when you didn't pick it yourself. */
    fun isCovered(t: Track): Boolean = seen { val mine = want(t) in wants; wants.any { w -> w.song == null && !(mine && w.radio) && songs[w].orEmpty().any { it.id == t.id } } }
    /** Songs you picked one at a time, newest first. One that also comes with an album or playlist is left to that. */
    val picked: List<Track> get() = seen {
        val covered = wants.filter { it.song == null && !it.radio }.flatMap { songs[it].orEmpty() }.map { it.id }.toSet()
        wants.reversed().filter { it.song != null }.flatMap { songs[it].orEmpty() }.filter { it.id !in covered && (!m.offline || it.id in files) }
    }
    fun songs(artist: String): List<Track> = seen { songs[want(artist)].orEmpty() }
    /** The ones that are here, with the old ones while new songs arrive. */
    fun ready(artist: String): List<Track> = seen { val w = want(artist); (songs[w].orEmpty() + old[w].orEmpty()).distinctBy { it.id }.filter { it.id in files } }
    fun isArriving(t: Track) = seen { t.id in parts || !idle && !full && want(t) in wants && t.id !in kept && t.id !in failed }

    /** Everything you chose, newest first. The songs you picked one at a time share a tile, before the rest. */
    val saved: List<Entry> get() = seen {
        val l = picked; val albums = l.mapNotNull { m.byID[it.album] }.distinct()
        val one = if (albums.isEmpty()) emptyList() else listOf(Entry(Go.Group(com.matthewlyle.tinytunes.picked), "Songs", count(l.size, "song"), if (albums.size == 1) albums else List(4) { albums[if (albums.size == 2 && it > 1) 3 - it else it % albums.size] }, Look.Mosaic))
        one + wants.reversed().filter { it.song == null }.mapNotNull { w ->
            when {
                w.radio -> {
                    val n = (if (m.offline) ready(w.id) else songs(w.id)).size
                    val newest = m.library.albums.filter { it.artist == w.id }.maxByOrNull { it.year ?: 0 }
                    if (n == 0 || newest == null) null else Entry(Go.By(w.id), w.id, "Radio, ${count(n, "song")}", listOf(newest), Look.Face, photo = m.library.artists.find { it.name == w.id }?.photo)
                }
                w.playlist -> m.library.playlists.find { it.id == w.id }?.let(Lists::tile)
                else -> m.byID[w.id]?.let { Lists.tile(it) }
            }?.takeIf { e -> (e.go as? Go.Play)?.let { m.can(it.it) } != false }
        }
    }

    /** Wi-Fi is what a waiting song waits for, and not any connection at all. */
    val needsWiFi get() = !roams && !m.staysOffline
    private val idle get() = m.net == Net.None || m.net == Net.Mobile && !roams

    // Keeping and removing

    fun keep(r: Record) = add(want(r))
    fun keep(t: Track) = add(want(t))

    /** Picks fifty songs for a radio and keeps them. For one that's here already, it picks others. */
    suspend fun keepRadio(artist: String): Boolean {
        if (!picking.add(artist)) return true
        try {
            val w = want(artist); val at = shelf; val was = radios[artist]?.songs.orEmpty()
            val first = runCatching { m.engine.now<List<String>?>("radio_start") { put("artist", artist) } }.getOrNull() ?: return false
            suspend fun more(not: List<String>) = runCatching { m.engine.call<List<List<String>>>("radio") { put("artist", artist); put("not", not + first[1]); put("last", listOf(artist)); put("count", 49); put("ask", true) } }.getOrDefault(emptyList())
            var l = more(was.map { it[1] })
            // The ones it had before come back only when there's too little else.
            if (l.size < 49 && was.isNotEmpty()) l = more(emptyList())
            if (shelf != at) return false
            val again = w in wants
            if (again != was.isNotEmpty()) return false
            radios = radios + (artist to Picks(listOf(first) + l, if (again) was else null))
            if (again) arrange(w) else add(w)
            return true
        } finally { picking.remove(artist) }
    }

    private fun add(w: Want) {
        if (w in wants) return
        folder?.mkdirs() ?: return
        wants = wants + w
        arrange(w)
    }

    private fun arrange(w: Want) {
        save()
        resolve()
        count()
        retry()
        changes++
        // The sharp covers too, for Room without a connection.
        val albums = songs[w].orEmpty().mapNotNull { m.byID[it.album] }.distinct()
        m.scope.launch { for (a in albums) { m.art.fetch(a, Art.SMALL); m.art.fetch(a, Art.LARGE) } }
    }

    /** Removing a whole album takes the songs you picked from it too. Stopping one on its way leaves those. */
    fun remove(r: Record) { val done = r.isAlbum && state(r).state == Keep.Done; drop(wants.filter { it == want(r) || done && it.song != null && it.id == r.id }) }
    fun remove(t: Track) = drop(listOf(want(t)))
    /** Stopping new songs on their way goes back to the old ones. New ones that took an old one's place stay. */
    fun removeRadio(artist: String) {
        val w = want(artist); val l = songs[w].orEmpty()
        val was = radios[artist]?.old ?: return drop(listOf(w))
        val new = l.filter { t -> t.id in files && was.none { it[1] == t.id } }.take((l.size - was.size).coerceAtLeast(0))
        if (was.isEmpty() && new.isEmpty()) return drop(listOf(w))
        radios = radios + (artist to Picks(was + new.map { listOf(it.album, it.id) }))
        release(l)
    }

    private fun drop(gone: List<Want>) {
        val l = gone.flatMap { songs[it].orEmpty() + old[it].orEmpty() }
        wants = wants - gone.toSet()
        radios = radios - gone.filter { it.radio }.map { it.id }.toSet()
        release(l)
    }

    /** Lets go of these songs, unless something else needs them. */
    private fun release(l: List<Track>) {
        save()
        resolve()
        val needed = needed
        for (t in l) if (t.id !in needed) { running.remove(t.id)?.cancel(); parts.remove(t.id); failed.remove(t.id); delete(t.id) }
        full = false
        count()
        feed()
        changes++
    }

    /** A radio's old songs go once the new ones are all here. */
    private fun tidy() {
        val l = wants.filter { it.radio && radios[it.id]?.old != null && state(it).state == Keep.Done }
        if (l.isEmpty()) return
        radios = radios + l.map { it.id to Picks(radios.getValue(it.id).songs) }
        save()
        resolve()
        val needed = needed
        for (id in files.keys.toList()) if (id !in needed) delete(id)
    }

    /** With no space left, a new song takes the place of one of a radio's old ones. */
    private fun swap(): Boolean {
        for (w in wants.filter { it.radio }) while (true) {
            val p = radios[w.id] ?: break
            val x = p.old?.lastOrNull() ?: break
            radios = radios + (w.id to p.copy(old = p.old.dropLast(1)))
            resolve()
            if (x[1] !in files || x[1] in needed) continue
            delete(x[1])
            if (x[1] in files) continue
            save()
            return true
        }
        return false
    }

    /** Tries again with whatever couldn't be fetched. */
    fun retry() { failed.clear(); tries.clear(); full = false; tight = false; held = false; tick++; feed() }

    /** Removes everything, in every library. */
    fun clear() {
        hold()
        base.deleteRecursively()
        wants = emptyList(); files.clear(); songs = emptyMap(); old = emptyMap(); radios = emptyMap(); failed.clear(); full = false
        count()
        changes++
    }
    /** What every library's songs take up. */
    suspend fun measure(): Long = withContext(Dispatchers.IO) { base.walk().filter { it.isFile && !it.name.endsWith(".json") }.sumOf { it.length() } }

    // Which library

    /** Shows what's here from the library in use. */
    fun open() {
        hold()
        shelf = m.shelfmark
        wants = emptyList(); files.clear(); failed.clear(); tries.clear(); full = false; radios = emptyMap()
        val d = folder
        if (d != null) {
            runCatching { wants = json.decodeFromString(File(d, "wants.json").readText()) }
            runCatching { radios = json.decodeFromString(File(d, "radios.json").readText()) }
            for (f in d.listFiles().orEmpty()) if (f.name.endsWith(".part")) f.delete() else if ('_' in f.name) files[f.name.substringBefore('_')] = Song(f.name, f.length())
        }
        resolve()
        count()
        changes++
        feed()
    }

    /** The library was just read, or there's a connection again. */
    fun check() {
        if (shelf != m.shelfmark) return open()
        resolve()
        // Songs that left a playlist or an album go. Anything the library doesn't have just now is left alone.
        if (wants.isNotEmpty() && wants.all { !songs[it].isNullOrEmpty() }) { val needed = needed; for (id in files.keys.toList()) if (id !in needed) delete(id) }
        tidy()
        count()
        if (idle) hold()
        retry()
    }

    private fun resolve() {
        val read = HashMap<String, List<Track>>()
        fun album(id: String) = read.getOrPut(id) { m.byID[id]?.let { m.songs(it.record()) }.orEmpty() }
        fun tracks(l: List<List<String>>?) = l.orEmpty().mapNotNull { x -> album(x[0]).find { it.id == x[1] } }
        songs = wants.associateWith { w ->
            when {
                w.playlist -> m.library.playlists.find { it.id == w.id }?.let { m.songs(it.record()) }.orEmpty()
                w.radio -> tracks(radios[w.id]?.songs)
                w.song != null -> album(w.id).filter { it.id == w.song }
                else -> album(w.id)
            }
        }
        old = wants.filter { it.radio && radios[it.id]?.old != null }.associateWith { tracks(radios[it.id]?.old) }
    }
    private val needed get() = (songs.values + old.values).flatten().map { it.id }.toSet()

    private fun save() {
        val d = folder ?: return
        fun put(n: String, s: String) { val t = File(d, "$n.new"); t.writeText(s); t.renameTo(File(d, n)) }
        runCatching { d.mkdirs(); put("radios.json", json.encodeToString(radios)); put("wants.json", json.encodeToString(wants)) }
    }

    /** The playing song and the next are left until later. */
    private fun delete(id: String) {
        val f = files[id] ?: return
        if (id == m.song?.track?.id || id == m.player.upcoming?.track?.id) return
        folder?.let { File(it, f.name).delete() }
        files.remove(id)
    }

    private fun count() {
        val l = songs.values.flatten().filter { it.id in files }.distinctBy { it.id }
        kept = l.map { it.id }.toSet()
        val by = l.groupingBy { it.album }.eachCount()
        some = by.keys.toSet()
        whole = by.filter { (id, n) -> n >= (m.byID[id]?.tracks ?: Int.MAX_VALUE) }.keys.toSet()
        tick++
        if (m.offline) m.allow()
    }

    // Fetching

    private val running = HashMap<String, Job>()

    /** Its file's name changes when the file on the server does. */
    private fun name(t: Track): String {
        fun plain(s: String) = s.filter { it.code < 128 && it.isLetterOrDigit() }
        return "${t.id}_${plain(t.part).takeLast(120)}.${plain(t.part.substringAfterLast('.', "audio")).ifEmpty { "audio" }}"
    }

    /** Songs still to come, and how many there were when this began, for the notification. */
    val waiting: List<Track> get() = wants.flatMap { songs[it].orEmpty() }.distinctBy { it.id }.filter { files[it.id]?.name != name(it) && it.id !in failed }
    var began = 0; private set
    var done = 0; private set

    /** Fetches what's missing, two songs at a time. The job only keeps Android from stopping the app meanwhile. */
    private fun feed() {
        if (idle || full || held || m.stage != Stage.Ready) return finish()
        val l = waiting
        if (l.isEmpty()) return finish()
        if (began == 0) { began = l.size; done = 0 } else began = done + l.size
        DownloadJob.begin(m.app, roams)
        for (t in l) { if (running.size >= 2) break; if (t.id !in running) running[t.id] = m.scope.launch { fetch(t) } }
        DownloadJob.show()
    }
    private fun finish() { if (running.isEmpty()) { began = 0; done = 0; DownloadJob.end() } }

    private suspend fun fetch(t: Track) {
        val d = folder ?: return
        val n = name(t)
        parts[t.id] = 0f
        tick++
        val part = File(d, "$n.part")
        var error: Throwable? = null
        try {
            val s = m.engine.call<Stream>("stream") { put("part", t.part) }
            withContext(Dispatchers.IO) { save(s, part, t) }
        } catch (e: Exception) { error = e }
        if (!coroutineContext.isActive) { part.delete(); return }
        running.remove(t.id)
        parts.remove(t.id)
        when {
            error == null && part.length() > 0 && part.renameTo(File(d, n)) -> {
                files[t.id]?.takeIf { it.name != n }?.let { File(d, it.name).delete() }
                files[t.id] = Song(n, File(d, n).length())
                done++
                val was = some to whole
                tidy()
                if (tight) tight = swap()
                count()
                if (was != some to whole) changes++
                if (want(t) in wants && !isCovered(t)) landed = t.title
            }
            isFull(error) -> { part.delete(); tight = swap(); full = !tight }
            else -> {
                part.delete()
                tries[t.id] = (tries[t.id] ?: 0) + 1
                if (tries.getValue(t.id) > 2) failed += t.id else { tick++; delay(3000) }
            }
        }
        tick++
        feed()
    }

    private fun isFull(e: Throwable?): Boolean = generateSequence(e) { it.cause }.any { it is ErrnoException && it.errno == OsConstants.ENOSPC }

    private suspend fun save(s: Stream, to: File, t: Track) {
        val c = URL(s.url).openConnection() as HttpURLConnection
        c.connectTimeout = 10_000
        // A redirect could carry the key to another host.
        c.instanceFollowRedirects = false
        c.readTimeout = 30_000
        c.setRequestProperty("X-Plex-Token", s.token)
        c.setRequestProperty("X-Plex-Product", "tinytunes")
        try {
            if (c.responseCode !in 200..299) throw IOException("status ${c.responseCode}")
            val all = c.contentLengthLong.takeIf { it > 0 } ?: t.bytes ?: 0
            var got = 0L; var told = 0L
            c.inputStream.use { i -> to.outputStream().use { o ->
                val b = ByteArray(1 shl 16)
                while (coroutineContext.isActive) {
                    val n = i.read(b)
                    if (n < 0) break
                    o.write(b, 0, n)
                    got += n
                    val now = System.currentTimeMillis()
                    if (now - told > 100 && all > 0) { told = now; val p = (got.toFloat() / all).coerceIn(0f, 1f); m.scope.launch { if (t.id in parts) { parts[t.id] = p; tick++ } } }
                }
            } }
            if (coroutineContext.isActive && c.contentLengthLong > 0 && got != c.contentLengthLong) throw IOException("cut short")
        } finally { c.disconnect() }
    }

    /** The server is somewhere else now. */
    fun relocated() = restart()
    private fun restart() { hold(); retry() }
    fun stop() { held = true; hold() }
    /** Stops fetching. What's missing starts again later. */
    fun hold() { for (j in running.values.toList()) j.cancel(); running.clear(); parts.clear(); tick++; finish() }
}

/** Android lets a download you started run for as long as it needs, as long as it shows how far it is. */
class DownloadJob : JobService() {
    override fun onStartJob(p: JobParameters): Boolean {
        current = this
        job = p
        val n = note(this) ?: return false.also { current = null }
        setNotification(p, 7, n, JOB_END_NOTIFICATION_POLICY_REMOVE)
        return true
    }
    override fun onStopJob(p: JobParameters): Boolean {
        current = null
        // Stopped by the person, or because the connection it needs is gone. The songs that are missing are found again later.
        if (p.stopReason == JobParameters.STOP_REASON_USER) music.downloads.stop()
        return false
    }

    companion object {
        private var current: DownloadJob? = null
        private var job: JobParameters? = null
        private var asked = false

        fun begin(c: Context, roams: Boolean) {
            if (current != null || asked) return
            asked = true
            c.getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel("downloads", "Downloads", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
            val net = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).apply { if (!roams && Checks.server == null) addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) }.build()
            val j = JobInfo.Builder(1, ComponentName(c, DownloadJob::class.java)).setUserInitiated(true).setRequiredNetwork(net).setEstimatedNetworkBytes(JobInfo.NETWORK_BYTES_UNKNOWN.toLong(), JobInfo.NETWORK_BYTES_UNKNOWN.toLong())
            // Refused when the app is out of sight. The songs still arrive while it's open.
            runCatching { c.getSystemService(JobScheduler::class.java).schedule(j.build()) }
        }
        fun show() { val c = current ?: return; val p = job ?: return; note(c)?.let { c.setNotification(p, 7, it, JOB_END_NOTIFICATION_POLICY_REMOVE) } }
        fun end() {
            asked = false
            current?.jobFinished(job, false) ?: runCatching { music.app.getSystemService(JobScheduler::class.java).cancel(1) }
            current = null
        }
        private fun note(c: Context): Notification? {
            val d = music.downloads
            if (d.began == 0) return null
            val open = PendingIntent.getActivity(c, 1, Intent(c, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
            val stop = PendingIntent.getBroadcast(c, 2, Intent("com.matthewlyle.tinytunes.STOP").setPackage(c.packageName), PendingIntent.FLAG_IMMUTABLE)
            return Notification.Builder(c, "downloads").setSmallIcon(R.drawable.ic_arrow_downward).setContentTitle("Downloading").setContentText("${(d.done + 1).coerceAtMost(d.began)} of ${d.began}")
                .setProgress(d.began, d.done, false).setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open).setCategory(Notification.CATEGORY_PROGRESS)
                .addAction(Notification.Action.Builder(null, "Stop", stop).build()).build()
        }
        /** Stop, in the notification. What's missing waits until the app is opened again or you ask. */
        fun listen(c: Context) {
            c.registerReceiver(object : BroadcastReceiver() { override fun onReceive(c: Context, i: Intent) { music.downloads.stop() } }, IntentFilter("com.matthewlyle.tinytunes.STOP"), Context.RECEIVER_NOT_EXPORTED)
        }
    }
}
