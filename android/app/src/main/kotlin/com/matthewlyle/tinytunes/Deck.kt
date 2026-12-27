package com.matthewlyle.tinytunes

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.positionInRoot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

enum class Shape { Hero, Row, Grid, Songs, Faces }

data class Shelf(
    val name: String, val shape: Shape, val entries: List<Entry> = emptyList(), val tracks: List<Track> = emptyList(), val near: List<Person> = emptyList(), val count: Int? = null,
    /** Stays when nothing in it passes the filters, and says so. */
    val stays: Boolean = false,
    /** It holds downloads, so its tiles show what's still arriving. */
    val keeps: Boolean = false,
    val list: Tab? = null,
) {
    val isNone get() = stays && shape == Shape.Grid && entries.isEmpty()
    val isEmpty get() = !isNone && entries.isEmpty() && tracks.isEmpty() && near.isEmpty()
}

sealed interface Kind {
    data class Of(val tab: Tab) : Kind
    data class Inside(val it: Collection) : Kind
    data object Songs : Kind
    data class By(val name: String) : Kind
    data object Find : Kind
    /** Picking songs for a new playlist. */
    data object New : Kind
}

/** A tab, or something opened over one. It keeps its place while it's out of sight. */
class Page(val kind: Kind, val title: String, val deep: Boolean = true, val sift: Sift? = null) {
    val list = LazyGridState()
    val rows = HashMap<String, LazyListState>()
    fun row(name: String) = rows.getOrPut(name) { LazyListState() }
    private var lines by mutableStateOf<List<Shelf>>(emptyList())
    /** Nothing shows twice in one list, even if a server lists it twice. */
    var shelves get() = lines; set(l) { lines = l.map { s -> s.copy(entries = s.entries.distinctBy { it.key }, tracks = s.tracks.distinctBy { it.id }) } }
    var count by mutableStateOf<Int?>(null); private set
    /** The place each cover in the grid has. In a new order, whatever takes a place blends in there. With some added or left out, a cover brings its place along, so it moves. */
    private var seats: Map<String, String> = emptyMap()
    private var chairs = 0
    fun seat(e: Entry) = seats[e.key] ?: e.key
    private fun sit(e: List<Entry>, stays: Boolean) {
        val l = e.map { it.key }.distinct(); val was = seats.values.toList()
        seats = if (stays && l.size == was.size) l.zip(was).toMap() else l.associateWith { seats[it] ?: "seat ${chairs++}" }
    }
    /** The row you last opened something from. The same album can be in more than one. */
    var touched: String? = null
    private var again = emptyList<Entry>()
    private var new = emptyList<Entry>()
    private var made: List<Any?>? = null
    /** Here you pick the songs for a new playlist. */
    var start by mutableStateOf<Start?>(null); private set
    private fun begin(title: String) { if (start?.era != music.era) start = Start(title) }
    val isHome get() = kind == Kind.Of(Tab.Home) && !deep

    val open = Animatable(1f)
    /** Where it grew out of. From anywhere else, it fades in. */
    var origin: Rect? = null
    var facts by mutableStateOf<Artist?>(null)

    fun read(fresh: Boolean = false) {
        val now = listOf(music.filled, music.era, music.offline, music.downloads.changes, sift?.turn, facts, music.liked, music.showsPopular)
        if (!fresh && now == made) return
        // Home changes when you go to it, never under your finger.
        val home = fresh || made == null || made!![0] != now[0] || made!![1] != now[1] || made!![2] != now[2]
        val sifted = made != null && made!![4] != now[4]
        made = now
        when (kind) {
            is Kind.Of -> if (isHome) { if (home) Lists.home().let { (a, n) -> again = a; new = n }; shelves = home() } else {
                val e = sift!!.entries(); val makes = kind.tab == Tab.Playlists && !music.offline && music.library.albums.isNotEmpty()
                grid(if (makes && e.isNotEmpty()) e + Lists.new else e, sifted)
                if (makes && e.isEmpty()) { count = null; begin(Say.firstPlaylist) } else start = null
            }
            is Kind.Inside -> grid(kind.it.albums.mapNotNull(music.byID::get).filter { !music.offline || it.id in music.downloads.some }.map { Lists.tile(it) })
            Kind.Songs -> shelves = listOf(Shelf("", Shape.Songs, tracks = music.downloads.picked)).filter { !it.isEmpty }
            is Kind.By -> {
                val e = sift!!.entries(); val f = facts
                sit(e, sifted)
                shelves = listOf(
                    Shelf(Say.albumsTab, Shape.Grid, e, count = e.size, stays = sift.isNarrow),
                    Shelf(Say.popular, Shape.Songs, tracks = f?.top.orEmpty().filter { music.showsPopular && it.album in music.byID && (!music.offline || music.downloads.has(it)) }),
                    Shelf(Say.similarArtists, Shape.Faces, near = f?.similar.orEmpty().filter { n -> music.library.albums.any { it.artist == n.name && (!music.offline || it.id in music.downloads.some) } }),
                ).filter { !it.isEmpty }
            }
            Kind.New -> begin(Say.noSongsYet)
            Kind.Find -> {}
        }
    }

    private fun grid(e: List<Entry>, sifted: Boolean = false) { sit(e, sifted); shelves = listOf(Shelf("", Shape.Grid, e, stays = sift?.isNarrow == true)).filter { !it.isEmpty }; count = e.count { it.go != Go.New } }

    private fun home(): List<Shelf> = (listOf(
        Shelf("", Shape.Hero, again.take(1)), Shelf(Say.pickUpAgain, Shape.Row, again.drop(1)), Shelf(Say.downloaded, Shape.Row, music.downloads.saved, keeps = true), Shelf(Say.newlyAdded, Shape.Row, new),
    ) + music.filledTabs.filter { it !in music.bar }.map { t -> Shelf(t.title, Shape.Row, Lists.ask(t.title.lowercase(), Sort.Played).first.filter { e -> !music.offline || e.go !is Go.By || music.library.albums.any { it.artist == e.go.name && it.id in music.downloads.some } }.take(20) + listOfNotNull(Lists.new.takeIf { t == Tab.Playlists && !music.offline }), list = t) }).filter { !it.isEmpty }

    val bare get() = when ((kind as? Kind.Of)?.tab) {
        Tab.Artists -> Say.offlineArtists
        Tab.Playlists -> Say.offlinePlaylists
        Tab.Collections -> Say.offlineCollections
        else -> Say.offlineAlbums
    }

    private fun holds(e: Entry, r: Record) = (e.go as? Go.Play)?.it == r
    fun shelf(r: Record): Shelf? = shelves.sortedByDescending { it.name == touched }.firstOrNull { s -> s.entries.any { holds(it, r) } }
    /** The one beside it, for swiping in Room. The first row carries on from the large tile above it. */
    fun beside(r: Record, by: Int): Record? {
        val s = shelf(r) ?: return null; val i = shelves.indexOf(s)
        val l = when { s.shape == Shape.Hero -> s.entries + shelves.getOrNull(i + 1)?.takeIf { it.shape == Shape.Row }?.entries.orEmpty(); i > 0 && shelves[i - 1].shape == Shape.Hero -> shelves[i - 1].entries + s.entries; else -> s.entries }
        return (l.getOrNull(l.indexOfFirst { holds(it, r) } + by)?.go as? Go.Play)?.it
    }
    /** Where a shelf starts in the list, counting its name. */
    private fun start(s: Shelf): Int { var n = 1; for (x in shelves) { if (x.name.isNotEmpty()) n++; if (x === s) return n; n += when { x.isNone -> 1; x.shape == Shape.Grid -> x.entries.size; x.shape == Shape.Songs -> x.tracks.size; else -> 1 } }; return 0 }
    /** Brings a record's tile into view, and gives the name of its place on screen. */
    fun reveal(r: Record): String? {
        val s = shelf(r) ?: return null; val i = s.entries.indexOfFirst { holds(it, r) }; val at = start(s) + if (s.shape == Shape.Grid) i else 0
        val info = list.layoutInfo; val v = info.visibleItemsInfo.find { it.index == at }
        if (v == null || v.offset.y < 60 || v.offset.y + v.size.height > info.viewportEndOffset - 260) list.requestScrollToItem(at, -(info.viewportEndOffset - (v?.size?.height ?: 500)) / 3)
        if (s.shape == Shape.Row) { val l = row(s.name); val w = l.layoutInfo.visibleItemsInfo.find { it.index == i }; if (w == null || w.offset < 0 || w.offset + w.size > l.layoutInfo.viewportEndOffset) l.requestScrollToItem(i, -200) }
        return Spots.key(this, s.name, s.entries[i].key)
    }

    companion object {
        fun of(t: Tab, deep: Boolean = false) = Page(Kind.Of(t), t.title, deep, Sift.of(t))
        fun by(name: String) = Page(Kind.By(name), name, sift = Sift("by", name, Sort.entries.filter { it != Sort.Artist }, Sort.Year, least = 4))
    }
}

object Spots {
    private val all = HashMap<String, LayoutCoordinates>()
    const val BAR = "bar"
    fun key(p: Page, shelf: String, entry: String) = "${System.identityHashCode(p)} $shelf $entry"
    fun put(k: String, c: LayoutCoordinates) { all[k] = c }
    fun drop(k: String) { all.remove(k) }
    fun of(k: String?): Rect? = all[k]?.takeIf { it.isAttached }?.let { Rect(it.positionInRoot(), androidx.compose.ui.geometry.Size(it.size.width.toFloat(), it.size.height.toFloat())) }?.takeIf { it.width > 0 && it.right > 0 && it.bottom > 0 }
}

class Pick(val name: String, val icon: Int, val apart: Boolean = false, val on: Boolean? = null, val act: () -> Unit)
class Menu(val from: Rect, val picks: () -> List<Pick>, val cover: Entry? = null, /** It stays while you choose, as sorting does. */ val stays: Boolean = false)

class Flight(val album: Album, val from: Rect)

class Deck(val motion: CoroutineScope) {
    val roots = Tab.entries.associateWith { Page.of(it) }
    val find = Page(Kind.Find, Say.search, deep = false)
    /** Null while searching. */
    var tab by mutableStateOf<Tab?>(Tab.Home); private set
    private val stacks = mutableStateMapOf<Tab?, List<Page>>()
    private fun root(t: Tab?) = t?.let(roots::getValue) ?: find
    val stack get() = listOf(root(tab)) + stacks[tab].orEmpty()
    val page get() = stack.last()

    var room by mutableStateOf<Room?>(null)
    var menu by mutableStateOf<Menu?>(null)
    var sheet by mutableStateOf<Sift?>(null)
    var settings by mutableStateOf(false)
    /** The tile whose cover is elsewhere at the moment. */
    var away by mutableStateOf<String?>(null)
    var flight by mutableStateOf<Flight?>(null)
    var dealt by mutableStateOf<Dealt?>(null)
    var greeting by mutableStateOf(false)
    /** Covers are on their way to Home, so nothing on it moves. */
    val arriving get() = dealt != null || greeting

    var filming by mutableStateOf(false); private set
    var layer: androidx.compose.ui.graphics.layer.GraphicsLayer? = null
    /** A picture of the whole screen as it is now, or nothing if the app is out of sight. */
    suspend fun film(): androidx.compose.ui.graphics.ImageBitmap? = kotlinx.coroutines.withContext(motion.coroutineContext) {
        filming = true
        try { kotlinx.coroutines.withTimeoutOrNull(400) { repeat(2) { androidx.compose.runtime.withFrameNanos { } }; runCatching { layer?.toImageBitmap() }.getOrNull() } } finally { filming = false }
    }
    /** Songs waiting for you to choose a playlist for them. */
    var adding by mutableStateOf<List<Track>?>(null)
    var question by mutableStateOf<Question?>(null)
    /** A new playlist is being saved, or is still coming together on screen. */
    var making = false; private set
    var gather by mutableStateOf<Gathering?>(null); private set
    /** Goes up when something lands in the small player. */
    var landed by mutableIntStateOf(0)
    var saying by mutableStateOf<Said?>(null); private set
    /** Where the pill goes instead of the top, while there's something up there to tap. */
    var low by mutableStateOf<androidx.compose.ui.unit.Dp?>(null)
    var pointed by mutableIntStateOf(0)
    var slim by mutableStateOf(false)
    var was by mutableStateOf<Page?>(null)
    val fade = Animatable(1f)
    var back by mutableStateOf(0f)
    var backLeft by mutableStateOf(true)

    var last: Tab? = Tab.Home; private set

    fun select(t: Tab?) {
        slim = false
        if (t == tab) { if (stacks[t].isNullOrEmpty()) motion.launch { page.list.animateScrollToItem(0) } else popAll(); return }
        Touch.step()
        Flying.from = Flying.shown(page)
        if (!calm) Flying.on = true
        if (tab != null) last = tab
        was = page
        tab = t
        page.read()
        if (t == Tab.Home && stacks[t].isNullOrEmpty()) page.read(fresh = true)
        motion.launch { fade.snapTo(0f); fade.animateTo(1f, androidx.compose.animation.core.tween(180)); was = null }
    }

    fun push(p: Page, from: Rect? = null) {
        slim = false
        p.origin = from
        p.read()
        stacks[tab] = stacks[tab].orEmpty() + p
        motion.launch { p.open.snapTo(0f); p.open.animateTo(1f, if (from != null) spring(0.42f) else androidx.compose.animation.core.tween(if (calm) 160 else 280, easing = easeOut)) }
    }
    fun pop() {
        val t = tab; val p = stacks[t]?.lastOrNull() ?: return
        slim = false
        motion.launch {
            launch { androidx.compose.animation.core.animate(back, 0f, animationSpec = spring(0.3f)) { v, _ -> back = v } }
            p.open.animateTo(0f, if (p.origin != null) spring(0.38f, still = 0.002f) else androidx.compose.animation.core.tween(180))
            stacks[t] = stacks[t].orEmpty() - p
            back = 0f
        }
    }
    private fun popAll() { stacks[tab] = stacks[tab]!!.takeLast(1); pop() }
    fun retab() { if (tab != null && tab !in music.bar) { tab = Tab.Home; page.read(fresh = true) } }

    fun toHome() { stacks.clear(); Flying.on = false; tab = Tab.Home; for (p in roots.values) p.list.requestScrollToItem(0); page.rows.clear(); page.read(fresh = true) }

    private var quiet: Job? = null
    fun say(t: String) = say(Said(t))
    fun say(s: Said) {
        quiet?.cancel()
        saying = s
        announce(s.text)
        val m = music.app.getSystemService(android.view.accessibility.AccessibilityManager::class.java); val most = if (s.button == null) 3000 else 5000
        val time = if (s.button != null && m.isTouchExplorationEnabled) 20_000 else m.getRecommendedTimeoutMillis(most, android.view.accessibility.AccessibilityManager.FLAG_CONTENT_TEXT or if (s.button != null) android.view.accessibility.AccessibilityManager.FLAG_CONTENT_CONTROLS else 0)
        quiet = motion.launch { delay(time.toLong()); saying = null }
    }
    fun hush() { quiet?.cancel(); saying = null }

    /** `from` is where its picture is now. */
    fun make(title: String, l: List<Track>, from: Rect?) {
        if (making) return
        making = true
        val start = page.start
        motion.launch {
            val art = async { music.pieces(l) }
            val p = music.make(title, l); val (top, rest) = art.await()
            if (p == null) {
                question = null; making = false; start?.making = false
                Touch.no()
                return@launch music.relist(null, true)
            }
            announce(Say.made(p.title))
            if (calm) { question = null; unveil(); Touch.done(); return@launch made(p) }
            gather = Gathering(p.title, p.count, top, rest, from, {
                unveil()
                // The page it goes to has to be laid out before it says where.
                val k = if (room == null) page.reveal(p.record()) else null
                if (k == null) made(p) else away = k
                repeat(3) { androidx.compose.runtime.withFrameNanos { } }
                if (k != null) Spots.of(k)?.let { it to coverCorner.value } ?: null.also { away = null; made(p) } else saidCover()?.let { it to 5f }
            }) { away = null; gather = null }
            question = null
            // By then it's dark enough not to see the page change.
            delay((250 * Checks.slow).toLong())
            unveil()
        }
    }
    private fun made(p: Playlist) = say(Said(Say.made(p.title), p.covers.mapNotNull(music.byID::get), Say.open) { show(p.record()) })
    /** The page you picked songs on gives way to the one with the new playlist on it. */
    private fun unveil() {
        if (!making) return
        making = false
        page.let { p -> if (p.kind == Kind.New) stacks[tab] = stacks[tab].orEmpty() - p }
        music.relist(null, true)
        page.read()
    }
    /** Opens it from anywhere, in place of what's open. */
    private fun show(r: Record) {
        motion.launch {
            room?.let { if (it.record == r) return@launch it.queue.shut(); it.leave(plain = true); androidx.compose.runtime.snapshotFlow { room }.first { x -> x == null } }
            open(r, null, null)
        }
    }

    fun open(r: Record, page: Page?, spot: String?) {
        if (room != null) return
        Touch.soft()
        val n = Room(r, page, this)
        n.enter(spot)
        room = n
        Frames.watch("room opens")
    }
    fun putAway() {
        val q = music.song ?: music.queue.firstOrNull() ?: return
        Touch.tap()
        val back = music.putAway()
        say(Said(Say.stoppedPlaying, listOf(q.album), Say.undo, back))
    }
    fun openPlaying() { val r = (music.song ?: music.queue.firstOrNull())?.record ?: return; open(r, null, Spots.BAR) }
    fun openArtist(name: String) {
        if (music.library.albums.none { it.artist == name }) return
        room?.leave(plain = true)
        push(Page.by(name))
    }
    fun open(e: Entry, page: Page, shelf: Shelf, spot: String) {
        page.touched = shelf.name
        when (val g = e.go) {
            is Go.Play -> open(g.it, page, spot)
            is Go.Group -> if (g.it === picked) push(Page(Kind.Songs, picked.title), Spots.of(spot)) else push(Page(Kind.Inside(g.it), g.it.title), Spots.of(spot))
            is Go.By -> if (shelf.keeps) { Touch.tap(); music.playKept(g.name) } else push(Page.by(g.name), if (e.look == Look.Face) null else Spots.of(spot))
            Go.New -> push(Page(Kind.New, Say.newPlaylist), Spots.of(spot))
        }
    }

    fun refuse() { pointed++; Touch.no(); announce(Say.notDownloaded) }

    fun radio(artist: String) { Touch.tap(); music.startRadio(artist); announce(Say.radioOf(artist)) }
    fun download(artist: String) {
        Touch.tap()
        Permits.ask()
        motion.launch { say(when { !music.downloads.keepRadio(artist) -> Say.couldntDownloadRadio(artist); music.net == Net.Mobile && !music.downloads.roams -> Say.radioOnWiFi(artist); else -> Say.downloadingRadioOf(artist) }) }
    }

    fun picks(record: Record? = null, song: Track? = null, artist: String? = null, play: () -> Unit, add: (Boolean) -> Unit): List<Pick> {
        val radio = song?.let { t -> { Touch.tap(); music.startRadio(t); announce(Say.radioOf(t.title)) } } ?: artist?.let { a -> { radio(a) } }
        val last = record?.let(::keeping) ?: song?.let(::keeping) ?: artist?.let { keeping(it) } ?: emptyList()
        val put = song?.let { t -> adding { listOf(t) } } ?: record?.takeIf { it.isAlbum }?.let { r -> adding { music.songs(r) } } ?: emptyList()
        return listOf(Pick(Say.play, R.drawable.ic_play_arrow) { Touch.tap(); play() }, Pick(Say.playNext, R.drawable.ic_playlist_play) { add(true) }, Pick(Say.addToQueue, R.drawable.ic_playlist_add) { add(false) }) +
            listOfNotNull(song?.let { t -> if (music.isLiked(t)) Pick(Say.unlike, R.drawable.ic_favorite_fill) { Touch.tap(); music.like(t) } else Pick(Say.like, R.drawable.ic_favorite) { Touch.tap(); music.like(t) } }, radio?.let { Pick(Say.startRadio, R.drawable.ic_graphic_eq, act = it) }) + apart(put) + apart(last) + apart(record?.let(::editing) ?: emptyList())
    }
    fun apart(l: List<Pick>) = l.mapIndexed { i, p -> if (i == 0) Pick(p.name, p.icon, true, p.on, p.act) else p }
    /** Both of these need the server. */
    fun adding(l: () -> List<Track>) = if (music.offline) emptyList() else listOf(Pick(Say.addToPlaylistMenu, R.drawable.ic_add) { Touch.tap(); adding = l() })
    fun editing(r: Record): List<Pick> = if (!music.mayEdit(r)) emptyList() else listOf(Pick(Say.renameMenu, R.drawable.ic_edit) { question = Question.Rename(music.playlist(r)!!) }, Pick(Say.deletePlaylistMenu, R.drawable.ic_delete) { question = Question.Delete(music.playlist(r)!!) })

    private fun states(s: Keep, get: Pick?, done: List<Pick>, stop: Pick) = when (s) {
        Keep.None -> listOfNotNull(get)
        Keep.Done -> done
        Keep.Stuck, Keep.Full -> listOf(Pick(Say.tryAgainMenu, R.drawable.ic_refresh) { music.downloads.retry() }, stop)
        Keep.Going, Keep.Waiting -> listOf(stop)
    }
    fun keeping(r: Record): List<Pick> = music.downloads.let { d ->
        states(d.state(r).state, if (music.mayDownload) Pick(Say.download, R.drawable.ic_arrow_downward) { Touch.tap(); Permits.ask(); d.keep(r) } else null, listOf(Pick(Say.removeDownload, R.drawable.ic_delete) { d.remove(r) }), Pick(Say.stopDownloading, R.drawable.ic_close) { d.remove(r) })
    }
    fun keeping(t: Track): List<Pick> = music.downloads.let { d ->
        if (d.isCovered(t)) emptyList() else states(d.mark(t), if (music.mayDownload) Pick(Say.download, R.drawable.ic_arrow_downward) { Touch.tap(); Permits.ask(); d.keep(t) } else null, listOf(Pick(Say.removeDownload, R.drawable.ic_delete) { d.remove(t) }), Pick(Say.stopDownloading, R.drawable.ic_close) { d.remove(t) })
    }
    fun keeping(a: String, tile: Boolean = false): List<Pick> = music.downloads.let { d ->
        states(d.state(a).state, if (!music.canGetSongs) null else Pick(Say.downloadRadio, R.drawable.ic_arrow_downward) { download(a) },
            listOfNotNull(if (tile && music.canGetSongs) Pick(Say.getNewSongs, R.drawable.ic_refresh) { download(a) } else null, Pick(if (tile) Say.removeDownload else Say.removeRadio, R.drawable.ic_delete) { d.removeRadio(a) }),
            Pick(if (tile) Say.stopDownloading else Say.stopRadio, R.drawable.ic_close) { d.removeRadio(a) })
    }

    fun add(l: List<Pair<Record, Track?>>, next: Boolean, from: Rect?) {
        val quiet = music.song == null && music.isBare
        val n = music.add(l, next)
        if (n <= 0) return
        announce(if (next) Say.playingNext else Say.addedToQueue)
        val a = l.firstOrNull()?.let { (r, t) -> if (t == null && r.isLiked) Liked.cover else music.byID[t?.album ?: r.albums.firstOrNull()] }
        val done = { Touch.done(); if (room != null) room!!.added(n) else landed++ }
        if (a == null || from == null || calm || quiet && room == null) done() else { landing = { done() }; flight = Flight(a, from) }
    }
    var landing: () -> Unit = {}; private set
    fun add(e: Go, next: Boolean, from: Rect?) = add(music.records(e).map { it to null }, next, from)
}

lateinit var deck: Deck

fun announce(t: String) { Touch.view?.let { @Suppress("DEPRECATION") it.announceForAccessibility(t) } }

/** Asks once, the first time you download, whether progress may show in a notification. */
object Permits {
    var request: () -> Unit = {}
    fun ask() { if (!settings.getBoolean("asked", false)) { settings.edit().putBoolean("asked", true).apply(); request() } }
}
