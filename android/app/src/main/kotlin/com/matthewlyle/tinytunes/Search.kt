package com.matthewlyle.tinytunes

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.put

/** What a result opens: a page or an album, or one song in its album. */
private class Found(val hit: Hit, val album: Album) {
    val song: Track? = if (hit.kind == "song") music.songs(album.record()).getOrNull(hit.n) else null
    val go: Go? = when (hit.kind) {
        "artist" -> Go.By(hit.id); "playlist" -> music.library.playlists.find { it.id == hit.id }?.let { Go.Play(it.record()) }
        "collection" -> music.library.collections.find { it.id == hit.id }?.let { Go.Group(it) }; "song" -> null; else -> Go.Play(album.record())
    }
    val record get() = if (hit.kind == "song") album.record() else (go as? Go.Play)?.it
    val can get() = !music.offline || when (val g = go) { null -> song?.let(music.downloads::has) == true; is Go.Play -> music.can(g.it); is Go.By -> music.library.albums.any { it.artist == g.name && it.id in music.downloads.some }; is Go.Group -> g.it.albums.any { it in music.downloads.some } }
    val key get() = "${hit.kind} ${hit.id} ${hit.album} ${hit.n}"
}

/** What was typed stays when you come back. */
private object Typed { var text by mutableStateOf(TextFieldValue("")); var era = -1 }

/** Results as you type. */
@OptIn(ExperimentalLayoutApi::class) @Composable fun SearchView(p: Page, top: Dp, bottom: Dp) {
    if (Typed.era != music.era) { Typed.era = music.era; Typed.text = TextFieldValue("") }
    val focus = remember { FocusRequester() }; val manager = LocalFocusManager.current; val keys = LocalSoftwareKeyboardController.current; val list = rememberLazyListState(); val up = WindowInsets.isImeVisible
    val t = Typed.text.text.trim()
    val hits = remember(t, music.filled, music.offline, music.liked) { if (t.isEmpty()) emptyList() else runCatching { music.engine.now<List<Hit>>("search") { put("text", t); put("limit", 30) } }.getOrDefault(emptyList()).mapNotNull { h -> (if (h.kind == "playlist" && h.id == Liked.ID) Liked.cover else music.byID[h.album])?.let { Found(h, it) } }.filter { (it.go != null || it.song != null) && it.can }.distinctBy { it.key } }
    LaunchedEffect(Unit) { if (deck.room == null && deck.page === p) { Typed.text = Typed.text.copy(selection = TextRange(0, Typed.text.text.length)); focus.requestFocus(); keys?.show() } }
    LaunchedEffect(t) { list.scrollToItem(0) }
    LaunchedEffect(list.isScrollInProgress) { if (list.isScrollInProgress) keys?.hide() }
    fun done() { keys?.hide(); manager.clearFocus() }
    BackHandler(up && deck.room == null) { done() }
    val high = Type.tall(48, 17)
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(top = top + 8.dp + high + 10.dp, bottom = bottom)) {
            itemsIndexed(hits, { _, h -> h.key }) { _, h -> Result(h, Modifier.animateItem(fadeInSpec = null, placementSpec = null, fadeOutSpec = null), ::done) }
        }
        Box(Modifier.fillMaxWidth().height(top + high + 22.dp).background(Brush.verticalGradient(0f to Color.Black, 0.85f to Color.Black, 1f to Color.Transparent)))
        Row(Modifier.padding(start = 16.dp, end = 16.dp, top = top + 6.dp).fillMaxWidth().height(high).background(panel, CircleShape).padding(start = 14.dp, end = 2.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(R.drawable.ic_search, 22.dp, grey)
            Box(Modifier.weight(1f)) {
                if (Typed.text.text.isEmpty()) Words("Search", round(17), grey, Modifier.clearAndSetSemantics { })
                BasicTextField(Typed.text, { Typed.text = it }, Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = "Search" }, textStyle = round(17).copy(color = Color.White), singleLine = true, cursorBrush = SolidColor(Color.White),
                    keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { done() }))
            }
            if (Typed.text.text.isNotEmpty()) Box(Modifier.size(44.dp).press("Clear", 0.86f) { Typed.text = TextFieldValue(""); focus.requestFocus(); keys?.show() }, Alignment.Center) { Icon(R.drawable.ic_close, 22.dp, grey) }
        }
        if (t.isNotEmpty() && hits.isEmpty()) Words(if (music.offline) "Nothing you've downloaded matches." else "Nothing in your library matches.", round(17), grey, Modifier.padding(start = 20.dp, end = 20.dp, top = top + high + 30.dp), 4)
    }
}

/** One result: its cover, its name, what it's from, and what it is. */
@Composable private fun Result(f: Found, modifier: Modifier, done: () -> Unit) {
    val h = f.hit; val a = f.album; val k = "hit ${f.key}"; val mark = f.song?.let(music.downloads::mark) ?: Keep.None; val artist = h.kind == "artist"
    val sub = when (h.kind) { "artist", "collection" -> count(h.n, "album"); "playlist" -> count(h.n, "song"); "song" -> "${a.artist}, ${a.title}"; else -> a.artist }
    val kind = if (h.kind == "record" || h.kind == "album") "Album" else h.kind.replaceFirstChar { it.uppercase() }
    fun play() { val s = f.song; if (s != null) music.begin(a.record(), h.n) else f.go?.let(music::start) }
    val photo = if (artist) music.library.artists.find { it.name == h.id }?.photo else null
    Row(modifier.fillMaxWidth().height(22.dp + Type.tall(22, 17) + Type.tall(20, 15)).press(small = 0.98f, hint = if (f.song != null) "Play" else "Open", held = {
        Spots.of(k)?.let { at -> done(); Touch.lift(); deck.menu = Menu(at, { deck.picks(if (f.song == null) f.record else null, f.song, if (artist) h.id else null, ::play) { n -> f.song?.let { deck.add(listOf(a.record() to it), n, at) } ?: f.go?.let { deck.add(it, n, at) } } }, k, Entry(f.go ?: Go.Play(a.record()), h.title, sub, listOf(a), if (artist) Look.Face else Look.Cover, photo = photo)) }
    }) {
        done()
        when (val g = f.go) {
            null -> { Touch.tap(); play(); deck.open(a.record(), null, k) }
            is Go.Play -> deck.open(g.it, null, k)
            is Go.By -> deck.push(Page.by(g.name))
            is Go.Group -> deck.push(Page(Kind.Inside(g.it), g.it.title), Spots.of(k))
        }
    }.semantics(mergeDescendants = true) { contentDescription = listOfNotNull(h.title, sub, kind, mark.words()).joinToString(", ") }.padding(horizontal = 20.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        val m = Modifier.size(48.dp).spot(k)
        if (photo != null) PhotoArt(photo, a, m) else CoverArt(a, m, shape = if (artist) CircleShape else androidx.compose.foundation.shape.RoundedCornerShape(coverCorner))
        Column(Modifier.weight(1f).clearAndSetSemantics { }) { Words(h.title, round(17, 600)); Words(sub, round(15), grey) }
        SongMark(mark, grey)
        // Large text needs the width more than it needs to say what kind of thing it is.
        if (!Type.isLarge) Words(kind, round(15), grey, Modifier.clearAndSetSemantics { })
    }
}
