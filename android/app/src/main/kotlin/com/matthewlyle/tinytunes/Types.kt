package com.matthewlyle.tinytunes

/** What a tile opens. */
sealed interface Go {
    data class Play(val it: Record) : Go
    data class Group(val it: Collection) : Go
    data class By(val name: String) : Go
}

/** Something that fills the screen and plays: an album or a playlist. */
class Record(val kind: String, val id: String, val title: String, val line: String, val artist: String?, val albums: List<String>, val start: Int = 0, val from: Double = 0.0) {
    val isAlbum get() = kind == ALBUM
    val source get() = Source(kind, id)
    override fun equals(other: Any?) = other is Record && kind == other.kind && id == other.id
    override fun hashCode() = id.hashCode()
    companion object { const val ALBUM = "album"; const val PLAYLIST = "playlist" }
}

/** A face is round: an artist's photo, or their newest cover when there is none. */
enum class Look { Cover, Mosaic, Stack, Hero, Face }

data class Entry(
    val go: Go, val title: String, val sub: String, val covers: List<Album>, val look: Look,
    /** Shown large while scrolling quickly. */
    val mark: String = "",
    /** The song it was left at. */
    val paused: String? = null, val photo: String? = null,
) {
    val from get() = (go as? Go.Play)?.it?.from ?: 0.0
    val key get() = when (go) { is Go.Play -> "${go.it.kind} ${go.it.id}"; is Go.Group -> "group ${go.it.id}"; is Go.By -> "by ${go.name}" }
}

/** One song on its way to playing, playing, or played. `record` is what it was started from. */
class Queued(val item: Item, val album: Album, val record: Record) {
    val id get() = item.id
    val track get() = item.track
    val index get() = item.index
    val artist get() = track.artist ?: album.artist
}

enum class Tab(val title: String, val icon: Int) {
    Home("Home", R.drawable.ic_home), Albums("Albums", R.drawable.ic_album), Artists("Artists", R.drawable.ic_artist),
    Playlists("Playlists", R.drawable.ic_queue_music), Collections("Collections", R.drawable.ic_stacks);
    companion object { val usual = listOf(Home, Albums, Playlists, Collections); const val MOST = 4 }
}

enum class Sort(val title: String, val code: String) { Artist("Artist", "artist"), Title("Title", "title"), Year("Year", "year"), Added("Newly added", "added"), Played("Last played", "played") }

/** Stands for the songs you picked one at a time. */
val picked = Collection("picked", "Songs", emptyList())

fun Album.record(start: Int = 0, from: Double = 0.0) = Record(Record.ALBUM, id, title, artist, artist, listOf(id), start, from)
fun Playlist.record() = Record(Record.PLAYLIST, id, title, count(count, "song"), null, covers)
