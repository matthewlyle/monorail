package com.matthewlyle.tinytunes

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.add
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

data class Filter(val genres: Set<String> = emptySet(), val decades: Set<Int> = emptySet(), val downloaded: Boolean = false, val unplayed: Boolean = false, val lossless: Boolean = false) {
    val isOn get() = genres.isNotEmpty() || decades.isNotEmpty() || downloaded || unplayed || lossless
    val names get() = genres.toList() + decades.map(::decade) + listOfNotNull("Downloaded".takeIf { downloaded }, "Not played".takeIf { unplayed }, "Lossless".takeIf { lossless })
}
fun decade(d: Int) = if (d >= 2000) "${d}s" else "${d % 100}s"

/** Turns the library into tiles. The engine decides the order. */
object Lists {
    private val month = DateTimeFormatter.ofPattern("MMMM yyyy")

    fun tile(a: Album, sub: String = a.artist, mark: String = "") = Entry(Go.Play(a.record()), a.title, sub, listOf(a), Look.Cover, mark)
    fun tile(p: Playlist, mark: String = ""): Entry? = if (p.id == Liked.ID) Entry(Go.Play(p.record()), p.title, count(p.count, "song"), listOf(Liked.cover), Look.Cover, mark) else p.covers.mapNotNull(music.byID::get).takeIf { it.isNotEmpty() }?.let { Entry(Go.Play(p.record()), p.title, count(p.count, "song"), it, Look.Mosaic, mark) }
    fun tile(c: Collection, mark: String = ""): Entry? {
        val l = c.albums.filter { !music.offline || it in music.downloads.some }.mapNotNull(music.byID::get)
        return if (l.isEmpty()) null else Entry(Go.Group(c), c.title, count(l.size, "album"), l.take(3), Look.Stack, mark)
    }

    /** `of` is albums, artists, playlists, collections, or one collection or artist with `id`. */
    fun ask(of: String, sort: Sort, id: String = "", f: Filter = Filter()): Pair<List<Entry>, Choices> {
        val m = music
        val c = runCatching {
            m.engine.now<Choices>("list") {
                put("of", of); put("id", id); put("sort", sort.code)
                putJsonObject("filter") { put("genres", f.genres); putJsonArray("decades") { f.decades.forEach { add(it) } }; put("unplayed", f.unplayed); put("lossless", f.lossless); put("downloaded", f.downloaded) }
                put("have", m.downloads.whole)
                if (m.offline) put("only", m.downloads.some)
                if (of == "playlists") putJsonObject("heard") { m.heardPlaylists.forEach { (k, v) -> put(k, v) } }
            }
        }.getOrDefault(Choices(emptyList(), emptyList(), 0))
        fun mark(i: Int): String {
            val x = (c.marks.getOrNull(i) as? JsonPrimitive)?.takeIf { it.contentOrNull != null }
            return when (sort) {
                Sort.Artist, Sort.Title -> x?.contentOrNull ?: "#"
                Sort.Year -> x?.contentOrNull ?: "No year"
                else -> x?.longOrNull?.let { month.format(Instant.ofEpochSecond(it).atZone(ZoneId.systemDefault())) } ?: if (sort == Sort.Played) "Not played" else "No date"
            }
        }
        val entries = when (of) {
            "artists" -> {
                val by = m.library.albums.groupBy { it.artist }; val photos = m.library.artists.associate { it.name to it.photo }
                c.ids.mapIndexedNotNull { i, n -> by[n]?.let { l -> Entry(Go.By(n), n, count(l.size, "album"), listOf(l.maxBy { it.year ?: 0 }), Look.Face, mark(i), photo = photos[n]) } }
            }
            "playlists" -> { val by = m.library.playlists.associateBy { it.id }; c.ids.mapIndexedNotNull { i, id -> by[id]?.let { tile(it, mark(i)) } }.filter { !m.offline || m.can((it.go as Go.Play).it) } }
            "collections" -> { val by = m.library.collections.associateBy { it.id }; c.ids.mapIndexedNotNull { i, id -> by[id]?.let { tile(it, mark(i)) } } }
            else -> c.ids.mapIndexedNotNull { i, id -> m.byID[id]?.let { a -> tile(a, if (of == "by") a.year?.takeIf { it > 0 }?.toString() ?: "" else if (sort == Sort.Year) listOfNotNull(a.artist, a.year?.takeIf { it > 0 }?.toString()).joinToString(", ") else a.artist, mark(i)) } }
        }
        return entries to c
    }

    fun home(): Pair<List<Entry>, List<Entry>> {
        val m = music
        val h = runCatching { m.engine.now<HomeList>("home") { put("playing", m.song?.album?.id) } }.getOrNull() ?: return emptyList<Entry>() to emptyList()
        val again = h.again.mapNotNull { x -> m.byID[x.album]?.let { a -> Entry(Go.Play(a.record(x.track ?: 0, x.from)), a.title, a.artist, listOf(a), Look.Cover, paused = x.title) } }.filter { m.can((it.go as Go.Play).it) }
        val new = if (m.offline) emptyList() else h.new.mapNotNull { x ->
            val l = x.albums.mapNotNull(m.byID::get)
            if (l.isEmpty()) null else if (x.artist == null) tile(l[0]) else Entry(Go.By(x.artist), x.artist, count(l.size, "album"), l.take(3), Look.Stack)
        }
        return again.mapIndexed { i, e -> if (i == 0) e.copy(look = Look.Hero) else e } to new
    }
}

/** How a page's albums are ordered and what's left out. `kept` is the name the order is remembered under for next time. Filters always start off. */
class Sift(private val of: String, private val id: String = "", val sorts: List<Sort> = emptyList(), first: Sort = Sort.Artist, private val kept: String? = null, private val least: Int = 12, val filters: Boolean = true) {
    var sort by mutableStateOf(kept?.let { settings.getString(it, null) }?.let { n -> Sort.entries.find { it.name == n } } ?: first); private set
    var filter by mutableStateOf(Filter()); private set
    var choices by mutableStateOf(Choices(emptyList(), emptyList(), 0)); private set
    /** Goes up each time you change something, so the page is read again. */
    var turn by mutableStateOf(0); private set

    fun name(s: Sort) = if (s == Sort.Artist && Sort.Title !in sorts) "Name" else s.title
    fun entries(): List<Entry> { val (l, c) = Lists.ask(of, sort, id, filter); choices = c; return l }
    /** A page you can see at a glance doesn't need them. */
    val canFilter get() = filters && (filter.isOn || choices.whole >= least)
    val canSort get() = sorts.isNotEmpty() && choices.whole >= minOf(least, 4)
    /** Something may be left out. */
    val isNarrow get() = filter.isOn

    fun pick(s: Sort) { sort = s; kept?.let { settings.edit().putString(it, s.name).apply() }; turn++ }
    fun narrow(f: Filter) { filter = f; turn++ }
    fun clear() { filter = Filter(); turn++ }

    companion object {
        private val three = listOf(Sort.Artist, Sort.Added, Sort.Played)
        fun of(t: Tab): Sift? = when (t) {
            Tab.Home -> null
            Tab.Albums -> Sift("albums", sorts = Sort.entries, kept = "sort")
            Tab.Artists -> Sift("artists", sorts = three, kept = "artistsSort", filters = false)
            Tab.Playlists -> Sift("playlists", sorts = three, first = Sort.Played, kept = "playlistsSort", filters = false)
            Tab.Collections -> Sift("collections", sorts = three, kept = "collectionsSort", filters = false)
        }
    }
}
