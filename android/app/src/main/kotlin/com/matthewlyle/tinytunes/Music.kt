package com.matthewlyle.tinytunes

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import kotlinx.serialization.json.addJsonArray
import kotlinx.serialization.json.add
import java.io.File
import java.util.UUID

lateinit var music: Music
lateinit var settings: SharedPreferences

/** `Choosing` is signed in, with no library opened yet. */
enum class Stage { SignedOut, Waiting, Choosing, Ready }
enum class Net { None, Mobile, Wifi }

/** Everything about the music that no screen decides: signing in, the library, the connection and the queue. */
class Music(val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val folder = File(app.filesDir, if (Checks.server != null) "checks" else "library")
    private val safe = Safe(app, if (Checks.server != null) "checks" else "account")
    /** Other checks never touch an account. */
    private val keeps = Checks.server == null || Checks.fresh
    private val client = if (Checks.server != null) "tinytunes-test" else app.getSharedPreferences("settings", Context.MODE_PRIVATE).run {
        getString("client", null) ?: UUID.randomUUID().toString().also { edit().putString("client", it).apply() }
    }
    val engine = Engine(folder.path, client)
    val art = Art(engine)

    var stage by mutableStateOf(Stage.Ready); private set
    var trouble by mutableStateOf<String?>(null); private set
    var library by mutableStateOf(Library()); private set
    var byID: Map<String, Album> = emptyMap(); private set
    var palettes by mutableStateOf<Map<String, Colours>>(emptyMap()); private set
    /** Goes up when lists on screen have to be made again. */
    var filled by mutableIntStateOf(0); private set
    fun colours(a: Album?) = a?.let { palettes[it.id] } ?: Colours.plain

    var account: Account? = null; private set
    var shelfmark by mutableStateOf<Shelfmark?>(null); private set
    /** Changes with the library, so nothing begun for one ends up in another. */
    var era by mutableIntStateOf(0); private set

    val player = Player(this)
    val downloads = Downloads(this)

    fun start() {
        account = Checks.server?.takeIf { !Checks.fresh }?.let { Account("test", Server("fake", "Test", it, "test", "5")) } ?: safe.load() ?: if (Checks.half) Account("test") else null
        shelfmark = account?.library?.let { Shelfmark(it.id, it.section) }
        read(runCatching { engine.now<Library>("library") }.getOrDefault(Library()))
        colour(runCatching { engine.now<Map<String, Palette>>("palettes") }.getOrDefault(emptyMap()))
        similar = settings.getBoolean("similar", true)
        tell("set") { put("similar", similar) }
        rename()
        downloads.open()
        stage = if (account == null) Stage.SignedOut else if (account?.library == null) Stage.Choosing else Stage.Ready
        watchNet()
        when (stage) {
            Stage.Ready -> scope.launch { update() }
            Stage.Choosing -> find()
            // Signing in was under way when Android closed the app.
            else -> settings.getString("pin", null)?.split(' ')?.takeIf { it.size == 4 && System.currentTimeMillis() - it[2].toLong() < 600_000 }?.let { stage = Stage.Waiting; plexPage = it[3]; waitFor(it[0].toLong(), it[1]) }
        }
    }

    private fun read(l: Library) { byID = l.albums.associateBy { it.id }; library = l }
    private suspend fun palettesNow(): Map<String, Palette> = runCatching { engine.call<Map<String, Palette>>("palettes") }.getOrDefault(emptyMap())
    private fun colour(p: Map<String, Palette>) { palettes = p.mapValues { Colours(it.value) } }

    // Connection

    private var reach by mutableStateOf(Net.Wifi)
    var staysOffline by mutableStateOf(settings.getBoolean("staysOffline", false)); private set
    /** What this phone is connected to, unless you chose to be offline. */
    val net get() = if (staysOffline) Net.None else reach
    val offline get() = net == Net.None
    /** On mobile data, the server sends smaller songs. */
    var savesData by mutableStateOf(settings.getBoolean("savesData", true)); private set
    fun savesData(on: Boolean) { savesData = on; settings.edit().putBoolean("savesData", on).apply(); player.moved() }
    fun stayOffline(on: Boolean) {
        if (on == staysOffline) return
        staysOffline = on
        settings.edit().putBoolean("staysOffline", on).apply()
        shifted()
        if (!on) scope.launch { update() }
    }

    private var settling: Job? = null
    private fun watchNet() {
        Checks.net?.let { n -> reach = n; Checks.watchNet(scope, ::reached); shifted(); return }
        val c = app.getSystemService(ConnectivityManager::class.java)
        fun kind(n: NetworkCapabilities?) = when {
            n == null || !n.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> Net.None
            n.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) -> Net.Wifi
            n.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || n.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Net.Wifi
            else -> Net.Mobile
        }
        reach = kind(c.getNetworkCapabilities(c.activeNetwork))
        c.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, n: NetworkCapabilities) { scope.launch { reached(kind(n)); wandered(network) } }
            override fun onLost(network: Network) { scope.launch { reached(Net.None) } }
        })
        shifted()
    }

    /** A moment without one, such as moving from Wi-Fi to mobile data, doesn't count. */
    private fun reached(n: Net) {
        settling?.cancel()
        if (n == reach) return
        settling = scope.launch {
            if (n == Net.None) delay(1000)
            reach = n
            shifted()
        }
    }

    private fun shifted() {
        allow()
        if (!offline) { player.moved(); sendLikes() }
        player.report()
        downloads.check()
        filled++
    }

    /** Without a connection, only songs that are here can play. */
    private var allowed: Set<String>? = null
    fun allow() {
        val songs = if (offline) downloads.here.toSet() else null
        if (songs == allowed) return
        allowed = songs
        tell("here") { put("songs", songs); put("albums", if (offline) downloads.some else null) }
    }

    private var last: Network? = null
    private var wandering: Job? = null
    /** Another network. The server may have a better address from here. */
    private fun wandered(n: Network) {
        if (n == last) return
        last = n
        wandering?.cancel()
        wandering = scope.launch {
            delay(1000)
            if (stage != Stage.Ready) return@launch
            if (trouble != null) update() else locate()
        }
    }

    private suspend fun locate() {
        val a = account ?: return
        val old = a.library ?: return
        if (Checks.server != null) return
        val s = runCatching { engine.call<Server>("locate") { put("account", a.token) } }.getOrNull() ?: return
        if (account?.library?.id != s.id || account?.library?.section != s.section || s == old) return
        account = a.copy(library = s)
        remember()
        downloads.relocated()
        if (s.url != old.url) player.moved()
    }

    /** Back in the app. Songs may have been played on another device meanwhile. */
    fun returned() { if (stage == Stage.Ready && account != null && (trouble != null || updated > 0 && System.currentTimeMillis() - updated > 600_000)) scope.launch { update() } }

    // Plex

    /** Plex's page for signing in has to be shown. */
    var showSignIn: (String) -> Unit = {}
    /** It worked, so that page can go. */
    var signedIn: () -> Unit = {}
    private var waiting: Job? = null
    private var plexPage: String? = null

    /** Asking again while it waits only shows Plex's page again. */
    fun signIn() {
        if (stage == Stage.Waiting) { plexPage?.let(showSignIn); return }
        if (stage != Stage.SignedOut) return
        trouble = null
        plexPage = null
        stage = Stage.Waiting
        waiting?.cancel()
        waiting = scope.launch {
            try {
                val p = engine.call<Pin>("pin") { put("platform", "Android") }
                settings.edit().putString("pin", "${p.id} ${p.code} ${System.currentTimeMillis()} ${p.url}").apply()
                plexPage = p.url
                showSignIn(p.url)
                waitFor(p.id, p.code)
            } catch (e: EngineError) { stage = Stage.SignedOut; trouble = "Couldn't reach Plex." }
        }
    }

    private fun waitFor(id: Long, code: String) {
        waiting?.cancel()
        waiting = scope.launch {
            val end = System.currentTimeMillis() + 600_000
            var missed = 0
            while (System.currentTimeMillis() < end && stage == Stage.Waiting) {
                delay(1500)
                val token = try { engine.call<String?>("pin_token") { put("id", id); put("code", code) }.also { missed = 0 } } catch (e: EngineError) {
                    // Android can hold back the connection while Plex's page is in front.
                    if (++missed > 20) { stage = Stage.SignedOut; trouble = "Couldn't reach Plex."; return@launch }
                    null
                } ?: continue
                account = Account(token)
                settings.edit().remove("pin").apply()
                remember()
                stage = Stage.Choosing
                signedIn()
                find()
                return@launch
            }
            if (stage == Stage.Waiting) stage = Stage.SignedOut
        }
    }

    fun stopSigningIn() { waiting?.cancel(); settings.edit().remove("pin").apply(); if (stage == Stage.Waiting) stage = Stage.SignedOut }

    private fun remember() {
        shelfmark = account?.library?.let { Shelfmark(it.id, it.section) }
        rename()
        if (keeps) account?.let(safe::save)
    }

    private var updated = 0L
    private var updating = -1

    /** Reads the library again. */
    suspend fun update() {
        if (staysOffline && library.albums.isNotEmpty()) return
        val mine = era
        if (updating == mine) return
        updating = mine
        try {
            val s = account?.library ?: return
            engine.tell("use_server") { put("server", json.encodeToJsonElement(s)) }
            downloads.check()
            if (!engine.tell("sync")) {
                if (mine != era) return
                locate()
                if (!engine.tell("sync")) { if (mine == era) checkSignIn(); return }
            }
            if (mine != era) return
            trouble = null
            updated = System.currentTimeMillis()
            var l: Library
            // Again if you liked something meanwhile, because the answer may be from before.
            do { val b = beat; l = engine.call("library") } while (b !== beat)
            if (mine != era) return
            if (l != library) { read(l); filled++ }
            downloads.check()
            // With nothing new, what you're looking at is left alone.
            val new = runCatching { engine.call<Int>("prepare_covers") }.getOrDefault(0)
            // Artists take a while the first time, and nothing waits for them.
            scope.launch { engine.tell("prepare_artists") }
            val p = engine.call<Map<String, Palette>>("palettes")
            if (mine == era && (new > 0 || p.size != palettes.size)) colour(p)
        } catch (e: EngineError) { if (mine == era) trouble = "Can't reach your Plex server." } finally { if (updating == mine) updating = -1 }
    }

    /** The library you chose can't be reached. It's never swapped for another one, but the sign-in may have ended. */
    private suspend fun checkSignIn() {
        val a = account ?: return
        try {
            engine.call<Listing>("libraries") { put("account", a.token); put("ask", true) }
            trouble = "Can't reach your Plex server."
        } catch (e: EngineError) { if (e.code == "signed-out") signOut() else trouble = "Can't reach your Plex server." }
    }

    // Which library

    var listing by mutableStateOf(Listing()); private set
    var listed by mutableStateOf(false); private set
    /** The one being fetched. The one in use stays until it's ready. */
    var heading by mutableStateOf<Shelfmark?>(null); private set
    var refusal by mutableStateOf<String?>(null); private set
    /** What the library in use is called. */
    var libraryName by mutableStateOf("Home"); private set
    /** The library is about to change, and the screen has a last look at the old one. */
    var leaving: suspend () -> Unit = {}
    /** Waits for the new one to be on screen. Nothing on it changes before then. */
    var settled: suspend () -> Unit = {}

    private fun known(): Listing = runCatching { engine.now<Listing>("libraries") { put("account", account?.token ?: ""); put("ask", false) } }.getOrDefault(Listing())
    private fun rename() {
        val l = account?.library ?: run { libraryName = "Home"; return }
        val all = if (listing.servers.isEmpty()) known() else listing
        libraryName = all.servers.find { it.id == l.id }?.libraries?.find { it.section == l.section }?.title ?: "Home"
    }

    /** Shows what was there last time at once, then asks every server again. */
    fun list() {
        val a = account ?: return
        refusal = null
        if (!listed) listing = known()
        scope.launch {
            val l = runCatching { engine.call<Listing>("libraries") { put("account", a.token); put("ask", true) } }.getOrNull()
            if (account?.token != a.token) return@launch
            if (l != null) { listing = l; rename() }
            listed = true
        }
    }

    private var choices = 0
    /** Changes to another library, or opens the first. Choosing the one in use stays there after all. */
    fun change(to: Shelfmark) {
        val a = account ?: return
        if (heading == to) return
        refusal = null
        if (heading != null) runCatching { engine.ask("stop_preparing") {} }
        heading = if (to == shelfmark) null else to
        val mine = ++choices
        if (heading == null) return
        scope.launch {
            fun args(b: JsonObjectBuilder) { b.put("server", to.server); b.put("section", to.section) }
            try {
                val new = engine.call<Server>("prepare_library") { put("account", a.token); args(this) }
                if (a.library == null) poured()
                if (heading != to || mine != choices || account?.token != a.token) return@launch
                if (a.library != null) leaving()
                leaveLibrary()
                engine.ask("open_library") { args(this) }
                account = a.copy(library = new)
                remember()
                read(engine.now("library"))
                colour(engine.now("palettes"))
                tell("set") { put("similar", similar) }
                downloads.open()
                filled++
                stage = Stage.Ready
                // The first time, its colours are found while its covers are dealt.
                val now = era
                if (palettes.isEmpty()) scope.launch {
                    val all = launch { engine.tell("prepare_covers") }
                    // The large card on Home doesn't wait for the others.
                    val large = Lists.home().first.firstOrNull()?.covers?.firstOrNull()?.id
                    while (all.isActive) { delay(250); val p = palettesNow(); if (now != era) return@launch; if (large in p) { colour(p); break } }
                    all.join()
                    if (now == era) colour(palettesNow())
                }
                settled()
                update()
            } catch (e: EngineError) {
                if (heading == to && mine == choices) { heading = null; refusal = "Couldn't get that library." }
            }
        }
    }

    // The first time

    /** The first library is ready. Returns once the welcome has shown enough of its covers. */
    var poured: suspend () -> Unit = {}
    private var lack by mutableStateOf<Welcome?>(null)
    /** What the welcome shows, until there's a library. */
    val welcome: Welcome? get() = when (stage) {
        Stage.SignedOut -> Welcome.Hello
        Stage.Waiting -> Welcome.Waiting
        Stage.Choosing -> heading?.let { Welcome.Getting(it) } ?: lack ?: if (listed) Welcome.Choosing else Welcome.Finding
        Stage.Ready -> null
    }

    /** Finds every library there is. A single one opens by itself. */
    fun find() {
        val a = account ?: return
        if (stage != Stage.Choosing || heading != null) return
        val again = lack != null
        lack = null; listed = false; refusal = null
        scope.launch {
            // Asking again takes long enough to see, even when the answer is the same.
            val least = async { if (again) delay(900) }
            fun here() = account?.token == a.token && stage == Stage.Choosing
            try {
                val l = engine.call<Listing>("libraries") { put("account", a.token); put("ask", true) }
                least.await()
                if (!here()) return@launch
                listing = l
                listed = true
                val all = l.servers.filter { it.reached }.flatMap { s -> s.libraries.map { Shelfmark(s.id, it.section) } }
                if (all.isEmpty()) lack = (l.servers.find { !it.reached }?.name ?: l.silent.firstOrNull())?.let { Welcome.Away(it) } ?: Welcome.None
                else if (all.size == 1 && l.servers.size == 1) change(all[0])
            } catch (e: EngineError) {
                least.await()
                if (here()) { if (e.code == "signed-out") signOut() else lack = Welcome.Away(null) }
            }
        }
    }

    /** Stops fetching the first library, to choose another one. */
    fun chooseAgain() {
        if (stage != Stage.Choosing || heading == null) return
        runCatching { engine.ask("stop_preparing") {} }
        heading = null
        choices++
    }

    suspend fun progress(): Float = runCatching { engine.call<Float>("progress") }.getOrDefault(0f)

    fun signOut() {
        if (stage != Stage.Ready && stage != Stage.Choosing) return
        if (heading != null) runCatching { engine.ask("stop_preparing") {} }
        lack = null
        leaveLibrary()
        runCatching { engine.ask("forget") { account?.let { put("account", it.token) } } }
        if (keeps) safe.forget()
        account = null
        shelfmark = null
        listing = Listing()
        listed = false
        read(Library())
        palettes = emptyMap()
        downloads.clear()
        staysOffline = false
        settings.edit().remove("staysOffline").apply()
        stage = Stage.SignedOut
        filled++
    }

    /** Stops the music and lets go of everything that belongs to this library. */
    private fun leaveLibrary() {
        era++
        heading = null
        player.stop()
        items.clear()
        desk = null
        show()
        allowed = null
        art.clear()
        trouble = null
        updated = 0
        unliked.clear()
        beat = null
    }

    // Likes

    val liked get() = library.playlists.find { it.id == Liked.ID }
    fun isLiked(t: Track) = t.id in library.liked
    /** When you liked it. A song you've just stopped liking still has its date. */
    fun liked(t: Track) = library.liked[t.id] ?: unliked[t.id] ?: 0
    private val unliked = HashMap<String, Long>()
    var beat by mutableStateOf<Beat?>(null); private set

    @Serializable private class Reply(val at: Long? = null, val playlist: Playlist? = null)
    /** It's kept here at once, and the server hears about it as soon as it can. */
    fun like(t: Track) {
        val l = library; val on = !isLiked(t)
        val r = runCatching { engine.now<Reply>("like") { put("track", t.id); put("on", on) } }.getOrNull() ?: return
        l.liked[t.id]?.let { unliked[t.id] = it }
        library = l.copy(liked = if (r.at != null) l.liked + (t.id to r.at) else l.liked - t.id, playlists = listOfNotNull(r.playlist) + l.playlists.filter { it.id != Liked.ID })
        beat = Beat(t.id, on)
        if (on && r.playlist != null && downloads.isWanted(r.playlist.record())) downloads.check()
        if (!offline) sendLikes()
    }
    private fun sendLikes() { scope.launch { engine.tell("send_likes") } }

    // The queue

    private val items = HashMap<Long, Queued>()
    private var desk: Desk? = null
    var song by mutableStateOf<Queued?>(null); private set
    /** The last few songs, oldest first. */
    var played by mutableStateOf<List<Queued>>(emptyList()); private set
    /** The songs that play next: the rest of what's playing, and the ones you've added. */
    var queue by mutableStateOf<List<Queued>>(emptyList()); private set
    /** A similar album's songs, or the radio's. */
    var after by mutableStateOf<List<Queued>>(emptyList()); private set
    var radio by mutableStateOf<Radio?>(null); private set
    /** Whether anything follows the queue. */
    var goesOn by mutableStateOf(true); private set
    private var similar = true
    /** Goes up when other songs take the place of what follows. */
    var turned by mutableIntStateOf(0); private set
    val isBare get() = song == null && queue.isEmpty() && played.isEmpty() && after.isEmpty()

    private fun absorb(d: Desk) {
        for (i in d.items) {
            val a = byID[i.track.album] ?: continue
            val r = if (i.from.kind == Record.PLAYLIST) library.playlists.find { it.id == i.from.id }?.record() else byID[i.from.id]?.record()
            items[i.id] = Queued(i, a, r ?: a.record())
        }
        // An answer from the server can arrive after something else was done. Its songs still count, and its order doesn't.
        if (desk.let { it == null || it.version < d.version }) desk = d
        show()
    }

    private fun show() {
        val d = desk
        fun all(l: List<Long>?) = l?.mapNotNull(items::get) ?: emptyList()
        played = all(d?.played)
        queue = all(d?.queue)
        after = all(d?.after)
        song = d?.now?.let(items::get)
        radio = d?.radio
        goesOn = d?.goesOn ?: similar
        if (items.size > 3000) items.keys.retainAll((played + queue + after + listOfNotNull(song)).map { it.id }.toSet())
    }

    /** Does something to the queue, and plays what comes of it. */
    fun tell(act: String, from: Double = 0.0, quiet: Boolean = false, args: JsonObjectBuilder.() -> Unit = {}): Desk? {
        val d = runCatching { engine.now<Desk>("queue") { put("do", act); args() } }.getOrNull() ?: return null
        absorb(d)
        val s = song
        if (d.play != null && s != null && !quiet) player.play(s, d.play.forward, if (d.play.same) from else 0.0)
        player.prepare()
        if (d.look) look()
        return d
    }

    private var looking: Job? = null
    private fun look() {
        val mine = era
        looking = scope.launch {
            val e = runCatching { engine.call<kotlinx.serialization.json.JsonElement>("queue_look") }.getOrNull()
            if (e == null || e is JsonNull || mine != era) return@launch
            val d = json.decodeFromJsonElement(Desk.serializer(), e)
            // New covers are there before the old ones turn over, unless they're slow to come.
            val albums = d.items.take(8).mapNotNull { byID[it.track.album] }.distinct()
            withTimeoutOrNull(1500) { coroutineScope { albums.map { async { art.cover(it, Art.SMALL) } }.awaitAll() } }
            if (mine != era) return@launch
            if (d.turning) turned++
            absorb(d)
            player.prepare()
        }
    }

    fun songs(r: Record): List<Track> = runCatching {
        if (r.isAlbum) engine.now<List<Track>>("tracks") { put("albums", listOf(r.id)) } else engine.now("playlist_tracks") { put("id", r.id) }
    }.getOrDefault(emptyList())

    fun begin(r: Record, at: Int, from: Double = 0.0) {
        if (!r.isAlbum) heardPlaylist(r.id)
        tell("begin", from) { put("from", json.encodeToJsonElement(r.source)); put("at", at) }
    }
    fun start(r: Record) = begin(r, r.start, r.from)
    fun start(g: Go) {
        val l = records(g)
        start(l.firstOrNull() ?: return)
        for (r in l.drop(1)) tell("add") { put("from", json.encodeToJsonElement(r.source)); put("next", false) }
    }
    fun records(g: Go): List<Record> = when (g) {
        is Go.Play -> listOf(g.it)
        is Go.Group -> g.it.albums.mapNotNull { byID[it]?.record() }
        is Go.By -> library.albums.filter { it.artist == g.name }.sortedByDescending { it.year ?: 0 }.map { it.record() }
    }
    /** Plays one song, then the rest of its album. */
    fun play(t: Track) { val r = byID[t.album]?.record() ?: return; begin(r, songs(r).indexOfFirst { it.id == t.id }.coerceAtLeast(0)) }
    /** Plays one song, then the ones after it in a list. */
    fun play(t: Track, among: List<Track>) { tell("among") { put("song", t.id); putJsonArray("list") { among.forEach { x -> addJsonArray { add(x.album); add(x.id) } } } } }
    fun add(r: Record, song: Track?, next: Boolean) { tell("add") { put("from", json.encodeToJsonElement(r.source)); song?.let { put("song", it.id) }; put("next", next) } }
    fun add(l: List<Record>, next: Boolean) { (if (next) l.reversed() else l).forEach { add(it, null, next) } }

    private fun JsonObjectBuilder.ids(ids: Set<Long>) { putJsonArray("ids") { ids.forEach { add(it) } } }
    fun remove(ids: Set<Long>) { tell("remove") { ids(ids) } }
    fun move(ids: Set<Long>, to: Int) { tell("move") { ids(ids); put("to", to) } }
    fun jump(id: Long) { tell("jump") { put("id", id) } }
    fun refresh() { tell("refresh") }
    fun toggleFollowing() {
        tell("toggle")
        if (radio == null) { similar = goesOn; settings.edit().putBoolean("similar", similar).apply() }
    }

    fun startRadio(artist: String) {
        if (offline && downloads.ready(artist).isNotEmpty()) return playKept(artist)
        val first = runCatching { engine.now<List<String>?>("radio_start") { put("artist", artist); put("only", if (offline) downloads.here else null) } }.getOrNull() ?: return
        tell("artist") { put("artist", artist); putJsonArray("first") { first.forEach { add(it) } } }
    }
    fun startRadio(t: Track) { tell("song") { put("album", t.album); put("song", t.id) } }
    /** Plays a downloaded radio, from a different one of the artist's songs each time. */
    fun playKept(artist: String) {
        val l = if (offline) downloads.ready(artist) else downloads.songs(artist)
        val i = l.indices.filter { byID[l[it].album]?.artist == artist }.randomOrNull() ?: 0
        if (l.isEmpty()) return
        tell("kept") { put("artist", artist); putJsonArray("songs") { (l.drop(i) + l.take(i)).forEach { t -> addJsonArray { add(t.album); add(t.id) } } } }
    }

    /** With nothing playing, Play starts the queue, or goes back to the last song. */
    fun toggle() { if (song == null) tell("start") else player.toggle() }
    fun next() { if (song != null && tell("next")?.now == null) player.stop() }
    fun previous() {
        // Previous goes to the song's start first.
        if (player.seconds > 3 || tell("previous")?.play == null) player.seek(0.0)
    }

    fun canPlay(t: Track) = !offline || downloads.has(t) || !staysOffline && player.holds(t)
    /** Whether anything in it plays now. */
    fun can(r: Record): Boolean = !offline || if (r.isAlbum) r.id in downloads.some else r.albums.any { it in downloads.some } && songs(r).any(downloads::has)

    // What has been heard

    private val heardKey get() = "playlists-" + (shelfmark?.server ?: "")
    /** When each of this server's playlists was last played here. */
    val heardPlaylists: Map<String, Long> get() = runCatching { json.decodeFromString<Map<String, Long>>(settings.getString(heardKey, null)!!) }.getOrDefault(emptyMap())
    private fun heardPlaylist(id: String) { settings.edit().putString(heardKey, json.encodeToString(heardPlaylists + (id to System.currentTimeMillis() / 1000))).apply() }

    fun noting(q: Queued, at: Double) { scope.launch { engine.tell("heard") { put("album", q.track.album); put("track", q.track.id); put("from", at); put("radio", q.item.stray) } } }
    /** `turn` is what the dashboard knows it by, if it was there. */
    fun counted(q: Queued, turn: Long?) { scope.launch { engine.tell("played") { put("album", q.track.album); put("track", q.track.id); put("ms", q.track.ms); put("radio", q.item.stray); if (turn != null) put("play", turn) } } }

    // Tabs

    private var chosen by mutableStateOf(settings.getStringSet("tabs", null)?.let { l -> Tab.entries.filter { it == Tab.Home || it.name in l } } ?: Tab.usual)
    /** The lists with something in them. Until there's a library, that's all of them. */
    val filledTabs: List<Tab> get() = if (library.albums.isEmpty()) Tab.entries else Tab.entries.filter {
        when (it) {
            Tab.Home, Tab.Albums -> true
            Tab.Artists -> library.artists.isNotEmpty()
            Tab.Playlists -> library.playlists.isNotEmpty()
            Tab.Collections -> library.collections.isNotEmpty()
        }
    }
    val tabs get() = chosen.filter { it in filledTabs }
    /** The ones along the bottom, beside search. */
    val bar get() = tabs.take(Tab.MOST)
    fun choose(t: Tab) {
        if (t == Tab.Home) return
        chosen = Tab.entries.filter { if (it == t) t !in chosen else it in chosen }
        settings.edit().putStringSet("tabs", chosen.map { it.name }.toSet()).apply()
        filled++
    }
}
