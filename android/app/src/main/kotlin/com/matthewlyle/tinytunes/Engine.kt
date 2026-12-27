package com.matthewlyle.tinytunes

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

object Native {
    init { System.loadLibrary("tinytunes_android") }
    @JvmStatic external fun open(folder: ByteArray, client: ByteArray): Long
    @JvmStatic external fun call(app: Long, request: ByteArray): ByteArray
}

class EngineError(val code: String) : Exception(code)

val json = Json { ignoreUnknownKeys = true; explicitNulls = false; encodeDefaults = true }

/** The Rust engine. Its calls block, so each one runs in the background, apart from `now`. */
class Engine(folder: String, client: String) {
    val raw = Native.open(folder.toByteArray(), client.toByteArray())

    @Serializable class Reply<T>(val ok: T? = null, val error: String? = null)

    fun reply(op: String, args: JsonObjectBuilder.() -> Unit) = String(Native.call(raw, buildJsonObject { put("op", op); args() }.toString().toByteArray()))
    /** Read straight into what it is. A large library's reply is megabytes, and going through a tree of it takes twice as long. */
    inline fun <reified T> read(reply: String): T {
        val r = json.decodeFromString<Reply<T>>(reply)
        r.error?.let { throw EngineError(it) }
        return r.ok ?: json.decodeFromJsonElement(JsonNull)
    }
    fun ask(op: String, args: JsonObjectBuilder.() -> Unit): JsonElement = read<JsonElement?>(reply(op, args)) ?: JsonNull

    /** For answers already in memory. */
    inline fun <reified T> now(op: String, noinline args: JsonObjectBuilder.() -> Unit = {}): T = read(reply(op, args))
    suspend inline fun <reified T> call(op: String, noinline args: JsonObjectBuilder.() -> Unit = {}): T = withContext(Dispatchers.IO) { now<T>(op, args) }
    /** For calls that only say whether they worked. */
    suspend fun tell(op: String, args: JsonObjectBuilder.() -> Unit = {}): Boolean = withContext(Dispatchers.IO) { runCatching { ask(op, args) }.isSuccess }
}

fun JsonObjectBuilder.put(key: String, l: Iterable<String>?) { put(key, l?.let { JsonArray(it.map(::JsonPrimitive)) } ?: JsonNull) }

@Serializable data class Album(
    val id: String, val title: String, val artist: String, val year: Int? = null, val added: Long = 0, val played: Long? = null, val thumb: String? = null,
    val tracks: Int = 0, val genres: List<String> = emptyList(), val lossless: Boolean = false, val released: String? = null,
)
@Serializable data class Track(
    val id: String, val album: String, val title: String, val artist: String? = null, val number: Int = 0, val ms: Long = 0, val part: String = "",
    val kbps: Int? = null, val bytes: Long? = null,
)
@Serializable data class Playlist(val id: String, val title: String, val count: Int, val covers: List<String>, val added: Long = 0, val played: Long? = null, /** You may change it. */ val yours: Boolean = false)
@Serializable data class Collection(val id: String, val title: String, val albums: List<String>, val added: Long = 0)
/** `more` is whether there are others still to get. */
@Serializable data class Covers(val new: Int, val more: Boolean)
@Serializable data class Person(val name: String, val photo: String? = null)
@Serializable data class Library(
    val albums: List<Album> = emptyList(), val playlists: List<Playlist> = emptyList(), val collections: List<Collection> = emptyList(), val artists: List<Person> = emptyList(),
    /** When you liked each song you do. 0 is a date nobody knows. */
    val liked: Map<String, Long> = emptyMap(),
)
@Serializable data class HomeList(val again: List<Again>, val new: List<New>) {
    @Serializable data class Again(val album: String, val track: Int? = null, val title: String? = null, val from: Double = 0.0)
    @Serializable data class New(val albums: List<String>, val artist: String? = null)
}
@Serializable data class Server(val id: String, val name: String, val url: String, val token: String, val section: String, val others: List<String> = emptyList())
@Serializable data class Account(val token: String, val library: Server? = null)

@Serializable data class Listing(
    val who: String = "", val servers: List<Place> = emptyList(),
    /** Other people's servers that didn't answer and never have. They may have music. */
    val silent: List<String> = emptyList(),
) {
    @Serializable data class Shelf(val section: String, val title: String, val albums: Int)
    /** `reached` is false for a server that's switched off. Its libraries are the ones it had last time. */
    @Serializable data class Place(val id: String, val name: String, val owned: Boolean, val reached: Boolean, val libraries: List<Shelf>)
}
data class Shelfmark(val server: String, val section: String)

@Serializable data class Palette(val tone: String, val key: String, @SerialName("key_ink") val keyInk: String, val ink: String, val dim: String, val wash: List<String>)
@Serializable data class Source(val kind: String, val id: String)
@Serializable data class Item(val id: Long, val from: Source, val track: Track, val index: Int, val mine: Boolean, val stray: Boolean)
@Serializable data class Radio(val name: String, val artist: String, val track: String? = null)
@Serializable data class Desk(
    val version: Long, val played: List<Long>, val now: Long? = null, val queue: List<Long>, val after: List<Long>, val items: List<Item>, val radio: Radio? = null,
    @SerialName("goes_on") val goesOn: Boolean, val look: Boolean = false, val play: Start? = null, val arriving: List<Long> = emptyList(), val turning: Boolean = false,
) { @Serializable data class Start(val forward: Boolean, val same: Boolean) }
@Serializable data class Choices(
    val ids: List<String>, val marks: List<JsonElement>, val whole: Int, val genres: List<Pair2<String>> = emptyList(), val decades: List<Pair2<Int>> = emptyList(),
    val unplayed: Int = 0, val lossless: Int = 0, val downloaded: Int = 0,
)
/** A name and how many albums choosing it would leave, sent as two things in a row. */
@Serializable(with = Pair2.Reader::class) data class Pair2<T>(val name: T, val count: Int) {
    class Reader<T>(private val of: kotlinx.serialization.KSerializer<T>) : kotlinx.serialization.KSerializer<Pair2<T>> {
        override val descriptor = JsonElement.serializer().descriptor
        override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): Pair2<T> {
            val l = (decoder as JsonDecoder).decodeJsonElement().jsonArray
            return Pair2(decoder.json.decodeFromJsonElement(of, l[0]), l[1].jsonPrimitive.int)
        }
        override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: Pair2<T>) = error("never sent")
    }
}
@Serializable data class Stream(val url: String, val token: String)
@Serializable data class Pin(val id: Long, val code: String, val url: String)
/** `kind` is artist, record, song, playlist or collection. */
@Serializable data class Hit(val kind: String, val id: String, val title: String, val album: String, val n: Int)
@Serializable data class Card(val id: String, val thumb: String, val place: Int? = null)

@Serializable data class Artist(
    val name: String, val bio: String = "", val kind: String = "", val from: String = "", val similar: List<Person> = emptyList(), val top: List<Track> = emptyList(),
    val logo: String? = null, val back: String? = null, val photo: String? = null, val art: String? = null, val known: Boolean = false,
) {
    val hasPicture get() = art != null || back != null || photo != null
    fun facts(albums: Int) = listOf(from, kind, Say.albums(albums)).filter { it.isNotEmpty() }.joinToString(DOT)
}
/** Between two things on one line, like an artist and a year. */
const val DOT = "  ·  "

fun clock(s: Double): String {
    val n = s.toInt()
    return if (n >= 3600) "%d:%02d:%02d".format(n / 3600, n / 60 % 60, n % 60) else "%d:%02d".format(n / 60, n % 60)
}
