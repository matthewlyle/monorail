package com.matthewlyle.tinytunes

import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.put

/** `playlist` is nothing when it's gone or has no songs left, and `added` is the songs that weren't in it before. */
@Serializable class Edited(val playlist: Playlist? = null, val added: List<String> = emptyList())

/** What just happened, in a pill that goes by itself. */
class Said(val text: String, val covers: List<Album> = emptyList(), val button: String? = null, val act: () -> Unit = {}) {
    companion object {
        fun trouble(code: String, making: Boolean) = Said(when (code) {
            "not-allowed" -> if (making) Say.cantMakePlaylists else Say.cantChangePlaylist
            "gone" -> Say.playlistGone
            "changed" -> Say.playlistChanged
            "unreachable" -> Say.cantReachServer
            else -> Say.couldntSave
        })
    }
}

/** Something that has to be answered before anything else. */
sealed interface Question {
    class Name(val tracks: List<Track>) : Question
    class Rename(val it: Playlist) : Question
    class Delete(val it: Playlist) : Question
}

/** A playlist to add to. `has` is when every one of the songs is in it already. */
class Target(val playlist: Playlist, val covers: List<Album>, val has: Boolean)

fun Music.playlist(r: Record) = if (r.isAlbum) null else library.playlists.find { it.id == r.id }
/** How a playlist is now. The one a page was opened with can have an older name or number of songs. */
fun Music.now(r: Record): Record = playlist(r)?.record()?.let { Record(it.kind, it.id, it.title, it.line, null, it.albums, r.start, r.from) } ?: r
/** What Room shows. A playlist keeps its own picture, whichever song is playing. */
fun Music.picture(r: Record, face: Album): List<Album> {
    if (r.isAlbum) return listOf(face)
    val l = if (r.isLiked) listOf(Liked.cover) else now(r).albums.mapNotNull(byID::get)
    return if (l.isEmpty()) listOf(face) else if (l.size < 4) l.take(1) else l.take(4)
}
/** Changing it needs the server. */
fun Music.mayEdit(r: Record) = !offline && playlist(r)?.yours == true

/** Your own playlists, the one last added to first. */
fun Music.targets(l: List<Track>): List<Target> {
    val has = runCatching { engine.now<List<String>>("in_playlists") { put("tracks", l.map { it.id }) } }.getOrDefault(emptyList())
    return Lists.ask("playlists", Sort.Played).first.mapNotNull { e -> (e.go as? Go.Play)?.it?.let(::playlist)?.takeIf { it.yours }?.let { Target(it, e.covers, it.id in has) } }
}

fun Music.tracks(g: Go) = records(g).flatMap(::songs)
/** Everything the queue is going to play, starting with what's on. Similar songs you didn't ask for aren't in it. */
val Music.queued get() = (listOfNotNull(song) + queue + if (radio == null) emptyList() else after).map { it.track }

/** The covers a playlist's picture is made of: four, or one when it has fewer. */
fun Music.face(l: List<Track>): List<Album> = l.map { it.album }.distinct().take(4).mapNotNull(byID::get).let { if (it.size < 4) it.take(1) else it }

suspend fun Music.make(title: String, l: List<Track>) = edit("make", null) { put("title", title); put("tracks", l.map { it.id }) }?.playlist

fun Music.add(l: List<Track>, p: Playlist) {
    val cover = listOfNotNull(byID[(l.firstOrNull() ?: return).album])
    scope.launch {
        val r = edit("add", p.id) { put("tracks", l.map { it.id }) } ?: return@launch
        if (r.added.isEmpty()) return@launch deck.say(Said(Say.alreadyIn(p.title), cover))
        Touch.done()
        deck.say(Said(if (l.size == 1) Say.addedTo(p.title) else Say.songsAddedTo(Say.songs(r.added.size), p.title), cover, Say.undo) { change("take_back", p.id) { put("tracks", r.added) } })
    }
}

fun Music.remove(t: Track, i: Int, from: Record) {
    scope.launch {
        edit("remove", from.id) { put("index", i); put("track", t.id) } ?: return@launch
        deck.say(Said(Say.removedFrom(now(from).title), listOfNotNull(byID[t.album]), Say.undo) { change("put_back", from.id) { put("index", i); put("track", t.id) } })
    }
}

/** `to` is its place once it has been taken out. */
fun Music.move(t: Track, from: Int, to: Int, r: Record) = change("move", r.id) { put("from", from); put("to", to); put("track", t.id) }
fun Music.rename(p: Playlist, title: String) { if (title != p.title) change("rename", p.id) { put("title", title) } }
fun Music.delete(p: Playlist) {
    val cover = p.covers.mapNotNull(byID::get)
    scope.launch { if (edit("delete", p.id) != null) deck.say(Said(Say.deleted(p.title), cover)) }
}
private fun Music.change(act: String, id: String, args: JsonObjectBuilder.() -> Unit) { scope.launch { edit(act, id, args) } }
