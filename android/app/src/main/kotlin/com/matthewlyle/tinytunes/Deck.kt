package com.matthewlyle.tinytunes

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.animation.core.Animatable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.positionInRoot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

enum class Shape { Hero, Row, Grid, Songs, Faces }

/** One part of a page: a row, a grid or a list. */
data class Shelf(
    val name: String, val shape: Shape, val entries: List<Entry> = emptyList(), val tracks: List<Track> = emptyList(), val near: List<Person> = emptyList(), val count: Int? = null,
    /** Stays when nothing in it passes the filters, and says so. */
    val stays: Boolean = false,
    /** It holds downloads, so its tiles show what's still arriving. */
    val keeps: Boolean = false,
    /** The list its name opens. */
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
    val isHome get() = kind == Kind.Of(Tab.Home) && !deep

    // Opening
    val open = Animatable(1f)
    /** Where it grew out of. From anywhere else, it fades in. */
    var origin: Rect? = null
    var facts by mutableStateOf<Artist?>(null)

    /** Reads what it shows, if anything has changed since. */
    fun read(fresh: Boolean = false) {
        val now = listOf(music.filled, music.era, music.offline, music.downloads.changes, sift?.turn, facts, music.liked)
        if (!fresh && now == made) return
        // Home changes when you go to it, never under your finger.
        val home = fresh || made == null || made!![0] != now[0] || made!![1] != now[1] || made!![2] != now[2]
        val sifted = made != null && made!![4] != now[4]
        made = now
        when (kind) {
            is Kind.Of -> if (isHome) { if (home) Lists.home().let { (a, n) -> again = a; new = n }; shelves = home() } else grid(sift!!.entries(), sifted)
            is Kind.Inside -> grid(kind.it.albums.mapNotNull(music.byID::get).filter { !music.offline || it.id in music.downloads.some }.map { Lists.tile(it) })
            Kind.Songs -> shelves = listOf(Shelf("", Shape.Songs, tracks = music.downloads.picked)).filter { !it.isEmpty }
            is Kind.By -> {
                val e = sift!!.entries(); val f = facts
                sit(e, sifted)
                shelves = listOf(
                    Shelf("Your most played", Shape.Songs, tracks = f?.top.orEmpty().filter { it.album in music.byID && (!music.offline || music.downloads.has(it)) }),
                    Shelf("Albums", Shape.Grid, e, count = e.size, stays = sift.isNarrow),
                    Shelf("Similar artists you have", Shape.Faces, near = f?.similar.orEmpty().filter { n -> music.library.albums.any { it.artist == n.name && (!music.offline || it.id in music.downloads.some) } }),
                ).filter { !it.isEmpty }
            }
            Kind.Find -> {}
        }
    }

    private fun grid(e: List<Entry>, sifted: Boolean = false) { sit(e, sifted); shelves = listOf(Shelf("", Shape.Grid, e, stays = sift?.isNarrow == true)).filter { !it.isEmpty }; count = e.size }

    private fun home(): List<Shelf> = (listOf(
        Shelf("", Shape.Hero, again.take(1)), Shelf("Pick up again", Shape.Row, again.drop(1)), Shelf("Downloaded", Shape.Row, music.downloads.saved, keeps = true), Shelf("Newly added", Shape.Row, new),
        // The lists without a tab, the latest you played first.
    ) + music.filledTabs.filter { it !in music.bar }.map { t -> Shelf(t.title, Shape.Row, Lists.ask(t.title.lowercase(), Sort.Played).first.filter { e -> !music.offline || e.go !is Go.By || music.library.albums.any { it.artist == e.go.name && it.id in music.downloads.some } }.take(20), list = t) }).filter { !it.isEmpty }

    /** What it says when nothing it shows is on this phone. */
    val bare get() = when ((kind as? Kind.Of)?.tab) {
        Tab.Artists -> "Artists with a downloaded album show here when you're offline."
        Tab.Playlists -> "Playlists you download show here when you're offline."
        Tab.Collections -> "Collections with a downloaded album show here when you're offline."
        else -> "Albums you download show here when you're offline."
    }

    // Records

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

/** Where covers are on screen, for others to grow out of them. */
object Spots {
    private val all = HashMap<String, LayoutCoordinates>()
    const val BAR = "bar"
    fun key(p: Page, shelf: String, entry: String) = "${System.identityHashCode(p)} $shelf $entry"
    fun put(k: String, c: LayoutCoordinates) { all[k] = c }
    fun drop(k: String) { all.remove(k) }
    fun of(k: String?): Rect? = all[k]?.takeIf { it.isAttached }?.let { Rect(it.positionInRoot(), androidx.compose.ui.geometry.Size(it.size.width.toFloat(), it.size.height.toFloat())) }?.takeIf { it.width > 0 && it.right > 0 && it.bottom > 0 }
}

/** A choice in a menu. A line goes above one that starts a new part. */
class Pick(val name: String, val icon: Int, val apart: Boolean = false, val on: Boolean? = null, val act: () -> Unit)
class Menu(val from: Rect, val picks: () -> List<Pick>, val lifted: String?, val cover: Entry? = null, /** It stays while you choose, as sorting does. */ val stays: Boolean = false)

/** A cover on its way to the queue. */
class Flight(val album: Album, val from: Rect)

/** Where you are in the app. */
class Deck(val motion: CoroutineScope) {
    val roots = Tab.entries.associateWith { Page.of(it) }
    val find = Page(Kind.Find, "Search", deep = false)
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
    /** The welcome is on screen. */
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
    /** Goes up when something lands in the small player. */
    var landed by mutableIntStateOf(0)
    var saying by mutableStateOf<String?>(null); private set
    /** Goes up to light up why something can't be opened. */
    var pointed by mutableIntStateOf(0)
    /** The bar is small. */
    var slim by mutableStateOf(false)
    /** The tab you came from, while its page fades. */
    var was by mutableStateOf<Page?>(null)
    val fade = Animatable(1f)
    /** Where the pushed page's edge is while your finger goes back. */
    var back by mutableStateOf(0f)
    var backLeft by mutableStateOf(true)

    /** The tab before searching. */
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
    /** A tab that's gone from the bar takes you Home. */
    fun retab() { if (tab != null && tab !in music.bar) { tab = Tab.Home; page.read(fresh = true) } }

    /** Another library starts at the top of Home. */
    fun toHome() { stacks.clear(); Flying.on = false; tab = Tab.Home; for (p in roots.values) p.list.requestScrollToItem(0); page.rows.clear(); page.read(fresh = true) }

    private var quiet: Job? = null
    /** A few words that drop in at the top and leave by themselves. */
    fun say(t: String) { quiet?.cancel(); saying = t; announce(t); quiet = motion.launch { delay(2400); saying = null } }

    // Opening things

    fun open(r: Record, page: Page?, spot: String?) {
        if (room != null) return
        Touch.soft()
        val n = Room(r, page, this)
        n.enter(spot)
        room = n
    }
    /** The small player's cover grows into Room. */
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
        }
    }

    /** Not downloaded, and there's no connection. */
    fun refuse() { pointed++; Touch.no(); announce("Not downloaded") }

    fun radio(artist: String) { Touch.tap(); music.startRadio(artist); announce("$artist radio") }
    fun download(artist: String) {
        Touch.tap()
        Permits.ask()
        motion.launch { say(when { !music.downloads.keepRadio(artist) -> "Couldn't download $artist radio"; music.net == Net.Mobile && !music.downloads.roams -> "$artist radio will download on Wi-Fi"; else -> "Downloading $artist radio" }) }
    }

    /** What you can do with something you're holding. */
    fun picks(record: Record? = null, song: Track? = null, artist: String? = null, play: () -> Unit, add: (Boolean) -> Unit): List<Pick> {
        val radio = song?.let { t -> { Touch.tap(); music.startRadio(t); announce("${t.title} radio") } } ?: artist?.let { a -> { radio(a) } }
        val last = record?.let(::keeping) ?: song?.let(::keeping) ?: artist?.let { keeping(it) } ?: emptyList()
        return listOf(Pick("Play", R.drawable.ic_play_arrow) { Touch.tap(); play() }, Pick("Play Next", R.drawable.ic_playlist_play) { add(true) }, Pick("Add to Queue", R.drawable.ic_playlist_add) { add(false) }) +
            listOfNotNull(song?.let { t -> if (music.isLiked(t)) Pick("Unlike", R.drawable.ic_favorite_fill) { Touch.tap(); music.like(t) } else Pick("Like", R.drawable.ic_favorite) { Touch.tap(); music.like(t) } }, radio?.let { Pick("Start Radio", R.drawable.ic_graphic_eq, act = it) }) + last.mapIndexed { i, p -> if (i == 0) Pick(p.name, p.icon, true, act = p.act) else p }
    }

    private fun states(s: Keep, get: Pick?, done: List<Pick>, stop: Pick) = when (s) {
        Keep.None -> listOfNotNull(get)
        Keep.Done -> done
        Keep.Stuck, Keep.Full -> listOf(Pick("Try Again", R.drawable.ic_refresh) { music.downloads.retry() }, stop)
        Keep.Going, Keep.Waiting -> listOf(stop)
    }
    fun keeping(r: Record): List<Pick> = music.downloads.let { d ->
        states(d.state(r).state, Pick("Download", R.drawable.ic_arrow_downward) { Touch.tap(); Permits.ask(); d.keep(r) }, listOf(Pick("Remove Download", R.drawable.ic_delete) { d.remove(r) }), Pick("Stop Downloading", R.drawable.ic_close) { d.remove(r) })
    }
    fun keeping(t: Track): List<Pick> = music.downloads.let { d ->
        if (d.isCovered(t)) emptyList() else states(d.mark(t), Pick("Download", R.drawable.ic_arrow_downward) { Touch.tap(); Permits.ask(); d.keep(t) }, listOf(Pick("Remove Download", R.drawable.ic_delete) { d.remove(t) }), Pick("Stop Downloading", R.drawable.ic_close) { d.remove(t) })
    }
    fun keeping(a: String, tile: Boolean = false): List<Pick> = music.downloads.let { d ->
        states(d.state(a).state, if (music.offline) null else Pick("Download Radio", R.drawable.ic_arrow_downward) { download(a) },
            listOfNotNull(if (tile && !music.offline) Pick("Get New Songs", R.drawable.ic_refresh) { download(a) } else null, Pick(if (tile) "Remove Download" else "Remove Downloaded Radio", R.drawable.ic_delete) { d.removeRadio(a) }),
            Pick(if (tile) "Stop Downloading" else "Stop Downloading Radio", R.drawable.ic_close) { d.removeRadio(a) })
    }

    /** Adds it, and sends its cover to where the queue is. */
    fun add(l: List<Pair<Record, Track?>>, next: Boolean, from: Rect?) {
        val before = music.queue.size
        val quiet = music.song == null && music.isBare
        for ((r, t) in if (next) l.reversed() else l) music.add(r, t, next)
        val n = music.queue.size - before
        if (n <= 0) return
        announce(if (next) "Playing next" else "Added to queue")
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
