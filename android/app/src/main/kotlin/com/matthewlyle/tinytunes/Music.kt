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
import androidx.compose.ui.graphics.ImageBitmap
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

lateinit var music: Music
lateinit var settings: SharedPreferences

/** `Choosing` is signed in, with no library opened yet. */
enum class Stage { SignedOut, Waiting, Choosing, Ready }
enum class Net { None, Mobile, Wifi }

class Music(val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val folder = File(app.filesDir, if (Checks.server != null) "checks" else "library")
    private val safe = Safe(app, if (Checks.server != null) "checks" else "account")
    private val keeps = Checks.server == null || Checks.fresh
    private val client = if (Checks.server != null) "tinytunes-test" else app.getSharedPreferences("settings", Context.MODE_PRIVATE).run {
        getString("client", null) ?: UUID.randomUUID().toString().also { edit().putString("client", it).apply() }
    }
    /** A large library takes a while to open, so it does while the rest of the app is made. */
    private var opening: Deferred<Pair<Engine, Library>>? = scope.async(Dispatchers.Default) { Engine(folder.path, client).let { it to runCatching { it.now<Library>("library") }.getOrDefault(Library()) } }
    private fun opened() = runBlocking { opening!!.await() }
    private val soon = lazy { opened().first }
    val engine by soon
    val art = Art(soon)

    var stage by mutableStateOf(Stage.Ready); private set
    var trouble by mutableStateOf<String?>(null); private set
    var library by mutableStateOf(Library()); private set
    var byID: Map<String, Album> = emptyMap(); private set
    /** Each album's colours as the engine sends them. They're only unpacked for albums on screen. */
    var palettes by mutableStateOf<Map<String, String>>(emptyMap()); private set
    private val unpacked = java.util.concurrent.ConcurrentHashMap<String, Pair<String, Colours>>()
    /** The same object until the colours change, because pictures made from them are kept by it. */
    private fun unpack(id: String, line: String) = (unpacked[id]?.takeIf { it.first == line } ?: (line to Colours(line)).also { unpacked[id] = it }).second
    /** Goes up when lists on screen have to be made again. */
    var filled by mutableIntStateOf(0); private set
    /** One that isn't known yet is worked out, and is plain until then. */
    fun colours(a: Album?) = a?.let { palettes[it.id]?.let { l -> unpack(it.id, l) } ?: run { want(it); null } } ?: Colours.plain
    private val wanted = mutableSetOf<String>()
    private val asked = mutableSetOf<String>()
    private var asking: Job? = null
    private fun want(a: Album) {
        if (a.thumb == null || !asked.add(a.id)) return
        wanted += a.id
        if (asking?.isActive == true) return
        val mine = era
        asking = scope.launch {
            while (wanted.isNotEmpty()) {
                // A page asks for all of its covers at once.
                delay(100)
                val some = wanted.toList()
                wanted.clear()
                val p = runCatching { engine.call<Map<String, String>>("colours") { put("albums", some) } }.getOrDefault(emptyMap())
                if (mine != era) return@launch
                if (p.isNotEmpty()) palettes = palettes + p
            }
        }
    }

    private var covering: Job? = null
    /** Every other cover and its colours. A large library has thousands, so they wait for Wi-Fi. */
    private fun coverRest() {
        if (covering?.isActive == true || stage != Stage.Ready || net != Net.Wifi) return
        val mine = era
        covering = scope.launch {
            var new = 0
            while (mine == era && net == Net.Wifi) {
                val c = runCatching { engine.call<Covers>("prepare_covers") { put("count", 240) } }.getOrNull() ?: break
                new += c.new
                if (!c.more) break
            }
            if (mine == era && new > 0) palettesNow().let { if (mine == era) colour(it) }
        }
    }

    var account: Account? = null; private set
    var shelfmark by mutableStateOf<Shelfmark?>(null); private set
    /** Changes with the library, so nothing begun for one ends up in another. */
    var era by mutableIntStateOf(0); private set

    /** The app is on screen. */
    @Volatile var shown = false
    val player = Player(this)
    val downloads = Downloads(this)

    fun start() {
        account = Checks.server?.takeIf { !Checks.fresh }?.let { Account("test", Server("fake", "Test", it, "test", "5")) } ?: safe.load() ?: if (Checks.half) Account("test") else null
        shelfmark = account?.library?.let { Shelfmark(it.id, it.section) }
        read(opened().second)
        engine
        opening = null
        knownPerks()
        colour(runCatching { engine.now<Map<String, String>>("palettes") }.getOrDefault(emptyMap()))
        similar = settings.getBoolean("similar", true)
        tell("set") { put("similar", similar) }
        rename()
        downloads.open()
        stage = if (account == null) Stage.SignedOut else if (account?.library == null) Stage.Choosing else Stage.Ready
        watchNet()
        Checks.watchWords(scope, ::check)
        when (stage) {
            Stage.Ready -> scope.launch { update() }
            Stage.Choosing -> find()
            // Signing in was under way when Android closed the app.
            else -> settings.getString("pin", null)?.split(' ')?.takeIf { it.size == 4 && System.currentTimeMillis() - it[2].toLong() < 600_000 }?.let { stage = Stage.Waiting; plexPage = it[3]; waitFor(it[0].toLong(), it[1]) }
        }
    }

    private fun read(l: Library) { byID = l.albums.associateBy { it.id }; library = l }
    private suspend fun palettesNow(): Map<String, String> = runCatching { engine.call<Map<String, String>>("palettes") }.getOrDefault(emptyMap())
    private fun colour(p: Map<String, String>) { palettes = p }

    private var reach by mutableStateOf(Net.Wifi)
    var staysOffline by mutableStateOf(settings.getBoolean("staysOffline", false)); private set
    /** What this phone is connected to, unless you chose to be offline. */
    val net get() = if (staysOffline) Net.None else reach
    val offline get() = net == Net.None
    var showsPopular by mutableStateOf(settings.getBoolean("popular", true)); private set
    fun showPopular(on: Boolean) { showsPopular = on; settings.edit().putBoolean("popular", on).apply() }
    var savesData by mutableStateOf(settings.getBoolean("savesData", true)); private set
    fun savesData(on: Boolean) { savesData = on; settings.edit().putBoolean("savesData", on).apply(); player.moved() }
    fun stayOffline(on: Boolean) {
        if (on == staysOffline) return
        staysOffline = on
        settings.edit().putBoolean("staysOffline", on).apply()
        shifted()
        if (!on) scope.launch { update() }
    }

    /** What `tools/bad_walk.py` asks a test build to do. */
    private fun check(l: List<String>) {
        when (l[0]) {
            "play" -> byID[l[1]]?.let { begin(it.record(), l[2].toInt()) }
            "seek" -> player.seek(l[1].toDouble())
            "next" -> next()
            "toggle" -> player.toggle()
            "keep" -> byID[l[1]]?.let { downloads.keep(it.record()) }
            "covers" -> for (a in library.albums.take(l[1].toInt())) scope.launch { art.cover(a, Art.SMALL); art.cover(a, Art.LARGE) }
        }
    }

    /** A file with how playback went, to share. Nothing leaves this phone until then. */
    suspend fun playbackLog(): String? = runCatching {
        engine.call<String>("log_text") { put("about", "${android.os.Build.MODEL}, Android ${android.os.Build.VERSION.RELEASE}, Monorail ${BuildConfig.VERSION_CODE}"); put("zone", java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000) }
    }.getOrNull()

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
            player.log("moved")
            shifted()
        }
    }

    private fun shifted() {
        allow()
        if (!offline) { player.moved(); sendLikes() }
        player.report()
        downloads.check()
        asked.clear()
        coverRest()
        filled++
    }

    /** Without a connection, only songs that are here can play. */
    private var allowed: Set<String>? = null
    fun allow() {
        val songs = if (offline) downloads.here.toSet() else null
        if (songs == allowed) return
        allowed = songs
        tell("here") { put("songs", songs) }
    }

    private var last: Network? = null
    private var wandering: Job? = null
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

    fun returned() { if (stage == Stage.Ready && account != null && (trouble != null || updated > 0 && System.currentTimeMillis() - updated > 600_000)) scope.launch { update() } }

    var showSignIn: (String) -> Unit = {}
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
            } catch (e: EngineError) { stage = Stage.SignedOut; trouble = Say.couldntReachPlex }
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
                    if (++missed > 20) { stage = Stage.SignedOut; trouble = Say.couldntReachPlex; return@launch }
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

    @Serializable private class Perks(val downloads: Boolean)
    /** The account has a Plex Pass and the server lets it download. The engine doesn't use Plex's own matching without a pass either. */
    var mayDownload by mutableStateOf(false); private set
    val canGetSongs get() = mayDownload && !offline
    private fun knownPerks() { mayDownload = runCatching { engine.now<Perks>("perks") }.getOrNull()?.downloads ?: false }
    private suspend fun checkPerks() {
        val a = account ?: return; val mine = era
        val may = runCatching { engine.call<Perks>("perks") { put("account", a.token) } }.getOrNull()?.downloads ?: return
        if (mine != era || may == mayDownload) return
        mayDownload = may
        downloads.retry()
    }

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
            scope.launch { checkPerks() }
            var l: Library
            // Again if you liked something meanwhile, because the answer may be from before.
            do { val b = beat; l = engine.call("library") } while (b !== beat)
            if (mine != era) return
            if (l != library) { read(l); filled++ }
            downloads.check()
            // With nothing new, what you're looking at is left alone.
            asked.clear()
            val new = runCatching { engine.call<Covers>("prepare_covers") { put("count", 0) }.new }.getOrDefault(0)
            scope.launch { engine.tell("prepare_artists") }
            val p = engine.call<Map<String, String>>("palettes")
            if (mine == era && (new > 0 || p.size != palettes.size)) colour(p)
            coverRest()
        } catch (e: EngineError) { if (mine == era) trouble = Say.cantReachServerNow } finally { if (updating == mine) updating = -1 }
    }

    /** The library you chose can't be reached. It's never swapped for another one, but the sign-in may have ended. */
    private suspend fun checkSignIn() {
        val a = account ?: return
        try {
            engine.call<Listing>("libraries") { put("account", a.token); put("ask", true) }
            trouble = Say.cantReachServerNow
        } catch (e: EngineError) { if (e.code == "signed-out") signOut() else trouble = Say.cantReachServerNow }
    }

    var listing by mutableStateOf(Listing()); private set
    var listed by mutableStateOf(false); private set
    /** The one being fetched. The one in use stays until it's ready. */
    var heading by mutableStateOf<Shelfmark?>(null); private set
    var refusal by mutableStateOf<String?>(null); private set
    var libraryName by mutableStateOf(Say.home); private set
    /** The library is about to change, and the screen has a last look at the old one. */
    var leaving: suspend () -> Unit = {}
    /** Waits for the new one to be on screen. Nothing on it changes before then. */
    var settled: suspend () -> Unit = {}

    private fun known(): Listing = runCatching { engine.now<Listing>("libraries") { put("account", account?.token ?: ""); put("ask", false) } }.getOrDefault(Listing())
    private fun rename() {
        val l = account?.library ?: run { libraryName = Say.home; return }
        val all = if (listing.servers.isEmpty()) known() else listing
        libraryName = all.servers.find { it.id == l.id }?.libraries?.find { it.section == l.section }?.title ?: Say.home
    }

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
                val covers = async { homeCovers(to) }
                if (a.library == null) poured()
                val first = covers.await()
                if (heading != to || mine != choices || account?.token != a.token) return@launch
                if (a.library != null) {
                    // Opening the library holds up drawing, so the line gets to finish first.
                    val filling = Piles.growing == to && Piles.arrived > 0f
                    Piles.arrived = 1f
                    if (filling) delay(300)
                    if (heading != to || mine != choices || account?.token != a.token) return@launch
                    leaving()
                }
                leaveLibrary()
                art.keep(first)
                engine.ask("open_library") { args(this) }
                account = a.copy(library = new)
                remember()
                read(engine.now("library"))
                knownPerks()
                colour(engine.now("palettes"))
                tell("set") { put("similar", similar) }
                downloads.open()
                filled++
                stage = Stage.Ready
                val now = era
                if (palettes.isEmpty()) scope.launch {
                    val all = launch { engine.tell("prepare_covers") { put("count", 0) } }
                    val large = Lists.home().first.firstOrNull()?.covers?.firstOrNull()?.id
                    while (all.isActive) { delay(250); val p = palettesNow(); if (now != era) return@launch; if (large in p) { colour(p); break } }
                    all.join()
                    if (now == era) colour(palettesNow())
                }
                settled()
                update()
            } catch (e: EngineError) {
                if (heading == to && mine == choices) { heading = null; refusal = Say.couldntGetLibrary }
            }
        }
    }

    /** What Home will show first, so its covers are there before they move. A slow server only gets so long, and the rest turn up by themselves. */
    private suspend fun homeCovers(m: Shelfmark): Map<Early, ImageBitmap> {
        val got = java.util.concurrent.ConcurrentHashMap<Early, ImageBitmap>()
        val rows = Tab.entries.filter { it != Tab.Home && it !in chosen }.map { it.name.lowercase() }
        fun JsonObjectBuilder.at() { put("server", m.server); put("section", m.section) }
        // On its own, because a question to a server that has stalled can't be called off, and would hold up the time limit too.
        val job = scope.launch {
            val turns = Semaphore(6)
            val all = runCatching { engine.call<List<Early>>("home_covers") { at(); putJsonArray("rows") { rows.forEach { add(it) } }; put("across", 8) } }.getOrDefault(emptyList())
            coroutineScope { for (k in all) launch { turns.withPermit { runCatching { engine.call<String>("home_cover") { at(); put("thumb", k.thumb); put("photo", k.photo) } }.getOrNull()?.let { art.decode(it) }?.let { got[k] = it } } } }
        }
        withTimeoutOrNull(2000) { job.join() }
        job.cancel()
        return got.toMap()
    }

    /** The first library is ready. Returns once the welcome has shown enough of its covers. */
    var poured: suspend () -> Unit = {}
    private var lack by mutableStateOf<Welcome?>(null)
    val welcome: Welcome? get() = when (stage) {
        Stage.SignedOut -> Welcome.Hello
        Stage.Waiting -> Welcome.Waiting
        Stage.Choosing -> heading?.let { Welcome.Getting(it) } ?: lack ?: if (listed) Welcome.Choosing else Welcome.Finding
        Stage.Ready -> null
    }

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

    private fun leaveLibrary() {
        era++
        covering?.cancel()
        asking?.cancel()
        wanted.clear()
        asked.clear()
        heading = null
        tell("clear", quiet = true)
        player.stop()
        items.clear()
        art.clear()
        trouble = null
        updated = 0
        unliked.clear()
        beat = null
    }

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

    /** The server hears about each change before the next one, because a song is found by its place. */
    private val editing = Mutex()
    private var edits = 0
    val isEditing get() = edits > 0
    suspend fun edited() = editing.withLock { }

    /** Nothing when it wasn't saved, and then it has already said why. */
    suspend fun edit(act: String, id: String?, args: JsonObjectBuilder.() -> Unit = {}): Edited? {
        val mine = era
        edits++
        return editing.withLock {
            var r: Edited? = null
            try {
                if (mine == era) r = engine.call<Edited>("playlist") { put("act", act); put("id", id ?: ""); args() }
            } catch (e: EngineError) {
                if (mine == era) {
                    deck.say(Said.trouble(e.code, act == "make"))
                    runCatching { engine.call<Library>("library") }.getOrNull()?.let { if (mine == era) read(it) }
                    if (e.code == "gone") scope.launch { update() }
                }
            } finally { edits-- }
            if (mine != era) return null
            val p = r?.playlist
            (p?.id ?: id)?.takeIf { r != null }?.let { k -> library = library.let { l -> l.copy(playlists = if (p == null) l.playlists.filter { it.id != k } else if (l.playlists.any { it.id == k }) l.playlists.map { if (it.id == k) p else it } else l.playlists + p) } }
            // While more changes are on their way, what's on screen is ahead of the server.
            relist(id, edits == 0)
            r
        }
    }
    /** A playlist was made, changed or deleted. */
    fun relist(id: String?, settled: Boolean) {
        if (deck.making) return
        filled++
        deck.room?.changed(id, settled)
        if (settled) downloads.check()
    }

    private val items = HashMap<Long, Queued>()
    private var desk: Desk? = null
    var song by mutableStateOf<Queued?>(null); private set
    var played by mutableStateOf<List<Queued>>(emptyList()); private set
    var queue by mutableStateOf<List<Queued>>(emptyList()); private set
    /** Similar songs, or the radio's. */
    var after by mutableStateOf<List<Queued>>(emptyList()); private set
    var radio by mutableStateOf<Radio?>(null); private set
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
            if (d.turning && desk.let { it == null || it.version < d.version }) turned++
            absorb(d)
            player.prepare()
        }
    }

    /** Where a song is in a list that may have changed since it started. */
    fun row(s: Queued, l: List<Track>) = if (l.getOrNull(s.index)?.id == s.track.id) s.index else l.indices.filter { l[it].id == s.track.id }.minByOrNull { kotlin.math.abs(it - s.index) } ?: -1

    fun songs(r: Record): List<Track> = runCatching {
        if (r.isAlbum) engine.now<List<Track>>("tracks") { put("albums", listOf(r.id)) } else engine.now("playlist_tracks") { put("id", r.id) }
    }.getOrDefault(emptyList())

    fun begin(r: Record, at: Int, from: Double = 0.0) {
        if (!r.isAlbum) heardPlaylist(r.id)
        begin(listOf(r), at, from)
    }
    private fun begin(l: List<Record>, at: Int, from: Double) { tell("begin", from) { put("from", json.encodeToJsonElement(l.map { it.source })); put("at", at) } }
    fun start(l: List<Record>) { val r = l.firstOrNull() ?: return; begin(l, r.start, r.from) }
    fun start(r: Record) = begin(r, r.start, r.from)
    fun start(g: Go) {
        val l = records(g)
        if (l.size == 1) start(l[0]) else start(l)
    }
    fun records(g: Go): List<Record> = when (g) {
        is Go.Play -> listOf(g.it)
        is Go.Group -> g.it.albums.mapNotNull { byID[it]?.record() }
        is Go.By -> library.albums.filter { it.artist == g.name }.sortedByDescending { it.year ?: 0 }.map { it.record() }
        Go.New -> emptyList()
    }
    fun play(t: Track) { val r = byID[t.album]?.record() ?: return; begin(r, songs(r).indexOfFirst { it.id == t.id }.coerceAtLeast(0)) }
    fun play(t: Track, among: List<Track>) { tell("among") { put("song", t.id); putJsonArray("list") { among.forEach { x -> addJsonArray { add(x.album); add(x.id) } } } } }
    /** Adds all of each, or its one song. It says how many songs that came to. */
    fun add(l: List<Pair<Record, Track?>>, next: Boolean): Int = tell("add") {
        put("next", next)
        putJsonArray("picks") { for ((r, t) in l) add(buildJsonObject { put("from", json.encodeToJsonElement(r.source)); t?.let { put("at", songs(r).indexOfFirst { s -> s.id == it.id }) } }) }
    }?.items?.size ?: 0
    fun playNext(ids: Set<Long>) { tell("play_next") { ids(ids) } }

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
        tune("artist") { put("artist", artist); putJsonArray("first") { first.forEach { add(it) } } }
    }
    fun startRadio(t: Track) = tune("song") { put("album", t.album); put("song", t.id) }
    private fun tune(act: String, args: JsonObjectBuilder.() -> Unit) { if (tell(act, args = args)?.let { it.play == null } == true && !player.playing) player.toggle() }
    /** Plays a downloaded radio, from a different one of the artist's songs each time. */
    fun playKept(artist: String) {
        val l = if (offline) downloads.ready(artist) else downloads.songs(artist)
        val i = l.indices.filter { byID[l[it].album]?.artist == artist }.randomOrNull() ?: 0
        if (l.isEmpty()) return
        tune("kept") { put("artist", artist); putJsonArray("songs") { (l.drop(i) + l.take(i)).forEach { t -> addJsonArray { add(t.album); add(t.id) } } } }
    }

    fun toggle() { if (song == null) tell("start") else player.toggle() }
    /** Stops the music and empties the queue. What it returns puts all of it back, at the same second. */
    fun putAway(): () -> Unit {
        val had = song != null; val at = player.seconds; val told = player.told; val on = player.playing
        tell("put_away", quiet = true)
        player.stop()
        return { tell("bring_back", quiet = true); val q = song; if (had && q != null) { player.bringBack(q, at, told, on); player.prepare() } }
    }
    fun next() { if (song != null && tell("next")?.now == null) player.stop() }
    fun previous() {
        if (player.seconds > 3 || tell("previous")?.play == null) player.seek(0.0)
    }

    fun canPlay(t: Track) = !offline || downloads.has(t) || !staysOffline && player.holds(t)
    fun can(r: Record): Boolean = !offline || if (r.isAlbum) r.id in downloads.some else r.albums.any { it in downloads.some } && songs(r).any(downloads::has)

    private val heardKey get() = "playlists-" + (shelfmark?.server ?: "")
    val heardPlaylists: Map<String, Long> get() = runCatching { json.decodeFromString<Map<String, Long>>(settings.getString(heardKey, null)!!) }.getOrDefault(emptyMap())
    private fun heardPlaylist(id: String) { settings.edit().putString(heardKey, json.encodeToString(heardPlaylists + (id to System.currentTimeMillis() / 1000))).apply() }

    fun noting(q: Queued, at: Double) { scope.launch { engine.tell("heard") { put("album", q.track.album); put("track", q.track.id); put("from", at); put("radio", q.item.stray) } } }
    /** `turn` is what the dashboard knows it by, if it was there. */
    fun counted(q: Queued, turn: Long?) { scope.launch { engine.tell("played") { put("album", q.track.album); put("track", q.track.id); put("ms", q.track.ms); put("radio", q.item.stray); if (turn != null) put("play", turn) } } }

    private var chosen by mutableStateOf(settings.getStringSet("tabs", null)?.let { l -> Tab.entries.filter { it == Tab.Home || it.name in l } } ?: Tab.entries)
    val filledTabs: List<Tab> get() = if (library.albums.isEmpty()) Tab.entries else Tab.entries.filter {
        when (it) {
            Tab.Home, Tab.Albums, Tab.Playlists -> true
            Tab.Artists -> library.artists.isNotEmpty()
            Tab.Collections -> library.collections.isNotEmpty()
        }
    }
    /** The ones along the bottom, beside search. */
    val bar get() = chosen.filter { it in filledTabs }
    fun choose(t: Tab) {
        if (t == Tab.Home) return
        chosen = Tab.entries.filter { if (it == t) t !in chosen else it in chosen }
        settings.edit().putStringSet("tabs", chosen.map { it.name }.toSet()).apply()
        filled++
    }
}
