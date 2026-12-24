package com.matthewlyle.tinytunes

sealed interface Go {
    data class Play(val it: Record) : Go
    data class Group(val it: Collection) : Go
    data class By(val name: String) : Go
    /** Picking songs for a new playlist. */
    data object New : Go
}

class Record(val kind: String, val id: String, val title: String, val line: String, val artist: String?, val albums: List<String>, val start: Int = 0, val from: Double = 0.0) {
    val isAlbum get() = kind == ALBUM
    val source get() = Source(kind, id)
    override fun equals(other: Any?) = other is Record && kind == other.kind && id == other.id
    override fun hashCode() = id.hashCode()
    companion object { const val ALBUM = "album"; const val PLAYLIST = "playlist" }
}

enum class Look { Cover, Mosaic, Stack, Hero, Face, Blank }

data class Entry(
    val go: Go, val title: String, val sub: String, val covers: List<Album>, val look: Look,
    /** Shown large while scrolling quickly. */
    val mark: String = "",
    val paused: String? = null, val photo: String? = null,
) {
    val from get() = (go as? Go.Play)?.it?.from ?: 0.0
    val key get() = when (go) { is Go.Play -> "${go.it.kind} ${go.it.id}"; is Go.Group -> "group ${go.it.id}"; is Go.By -> "by ${go.name}"; Go.New -> "new" }
}

/** One song on its way to playing, playing, or played. `record` is what it was started from. */
class Queued(val item: Item, val album: Album, val record: Record) {
    val id get() = item.id
    val track get() = item.track
    val index get() = item.index
    val artist get() = track.artist ?: album.artist
}

enum class Tab(val title: String, val icon: Int) {
    Home(Say.home, R.drawable.ic_home), Albums(Say.albumsTab, R.drawable.ic_album), Artists(Say.artistsTab, R.drawable.ic_artist),
    Playlists(Say.playlistsTab, R.drawable.ic_queue_music), Collections(Say.collectionsTab, R.drawable.ic_stacks);
    companion object { val usual = listOf(Home, Albums, Playlists, Collections); const val MOST = 4 }
}

enum class Sort(val title: String, val code: String) { Artist(Say.artist, "artist"), Title(Say.title, "title"), Year(Say.year, "year"), Added(Say.newlyAdded, "added"), Played(Say.lastPlayed, "played") }

/** Stands for the songs you picked one at a time. */
val picked = Collection("picked", Say.songsTitle, emptyList())

fun Album.record(start: Int = 0, from: Double = 0.0) = Record(Record.ALBUM, id, title, artist, artist, listOf(id), start, from)
fun Playlist.record() = Record(Record.PLAYLIST, id, title, Say.songs(count), null, covers)
