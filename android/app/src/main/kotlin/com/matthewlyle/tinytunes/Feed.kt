package com.matthewlyle.tinytunes

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.put
import java.io.InterruptedIOException
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicLong

/** A song the server makes smaller, in the file the engine is still fetching it into. */
@Serializable data class Feed(val id: Long, val path: String)
@Serializable data class Fed(val bytes: Long, val done: Boolean, val failed: Boolean)

@OptIn(UnstableApi::class)
class Feeds(private val engine: Engine) {
    private val all = HashMap<Uri, Feed>()

    /** Begun only when the player gets to it. Two at once are more than a weak signal can carry, and the song that's playing goes first. */
    @Synchronized fun get(u: Uri): Feed = all.getOrPut(u) { engine.now("feed") { put("track", u.lastPathSegment); put("at", u.getQueryParameter("at")!!.toDouble()); put("ms", u.getQueryParameter("ms")!!.toLong()) } }

    /** Gives up the ones that aren't in the player any more. */
    @Synchronized fun keep(l: Set<Uri>) { for (u in all.keys - l) all.remove(u)?.let { f -> engine.now<Boolean?>("feed_stop") { put("id", f.id) } } }

    companion object {
        private val count = AtomicLong()
        fun owns(u: Uri) = u.scheme == "monorail-feed"
        fun uri(t: Track, at: Double): Uri = Uri.parse("monorail-feed://${count.incrementAndGet()}/${t.id}?at=$at&ms=${t.ms}")
    }
}

/** Reads one of those. Google's player would begin it again from the start after the connection breaks, so it never hears about that: it only waits. */
@OptIn(UnstableApi::class)
class FeedSource(private val engine: Engine, private val feeds: Feeds) : BaseDataSource(false) {
    private var from: Uri? = null
    private var file: RandomAccessFile? = null
    private var id = 0L
    private var at = 0L
    private var here = 0L

    /** With any other code it would pass for a broken connection, and the song's own file would never be tried. */
    private fun refused() = DataSourceException(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)

    override fun open(d: DataSpec): Long {
        transferInitializing(d)
        from = d.uri
        val f = runCatching { feeds.get(d.uri) }.getOrNull() ?: throw refused()
        id = f.id
        file = RandomAccessFile(f.path, "r").apply { seek(d.position) }
        at = d.position
        here = 0
        transferStarted(d)
        return C.LENGTH_UNSET.toLong()
    }

    override fun read(b: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        while (here <= at) {
            val f = runCatching { engine.now<Fed>("fed") { put("id", id) } }.getOrNull()
            if (f == null || f.failed) throw refused()
            here = f.bytes
            if (here > at) break
            if (f.done) return C.RESULT_END_OF_INPUT
            try { Thread.sleep(100) } catch (_: InterruptedException) { throw InterruptedIOException() }
        }
        val n = file!!.read(b, offset, minOf(length.toLong(), here - at).toInt())
        if (n > 0) { at += n; bytesTransferred(n) }
        return n
    }

    override fun getUri() = from
    override fun close() {
        if (file == null) return
        file?.close()
        file = null
        transferEnded()
    }
}

@OptIn(UnstableApi::class)
class Either(private val web: DataSource, private val feed: DataSource) : DataSource {
    private var on = web
    override fun addTransferListener(l: TransferListener) { web.addTransferListener(l); feed.addTransferListener(l) }
    override fun open(d: DataSpec): Long { on = if (Feeds.owns(d.uri)) feed else web; return on.open(d) }
    override fun read(b: ByteArray, offset: Int, length: Int) = on.read(b, offset, length)
    override fun getUri() = on.uri
    override fun getResponseHeaders() = on.responseHeaders
    override fun close() = on.close()
}

/** A broken connection is tried again for as long as the song is wanted. Anything the server refuses is given up on as usual. */
@OptIn(UnstableApi::class)
object Patient : DefaultLoadErrorHandlingPolicy() {
    override fun getMinimumLoadableRetryCount(type: Int) = Int.MAX_VALUE
    override fun getRetryDelayMsFor(e: LoadErrorHandlingPolicy.LoadErrorInfo): Long =
        if (e.exception is HttpDataSource.InvalidResponseCodeException && e.errorCount > 3 || (e.exception as? DataSourceException)?.reason == PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND) C.TIME_UNSET else super.getRetryDelayMsFor(e).let { if (it == C.TIME_UNSET) it else minOf(it, 3000) }
}
