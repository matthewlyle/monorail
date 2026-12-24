package com.matthewlyle.tinytunes

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp

/** Above every screen: the playlists to add to, a question to answer, the pill that says what happened, and a new playlist coming together. */
@Composable fun Above(d: Deck, top: Dp) {
    AddSheet(d)
    QuestionSheet(d)
    SaidPill(d, top)
    GatherView(d)
}

/** A playlist's picture: four covers, or one. */
@Composable fun Four(l: List<Album>, modifier: Modifier = Modifier, corner: Dp = coverCorner, size: Int = Art.SMALL) {
    if (l.size < 4) { if (l.isEmpty()) Box(modifier.background(raised, RoundedCornerShape(corner))) else CoverArt(l[0], modifier, size, RoundedCornerShape(corner)) } else Column(modifier.clip(RoundedCornerShape(corner))) {
        for (y in 0..1) Row(Modifier.weight(1f)) { for (x in 0..1) CoverArt(l[y * 2 + x], Modifier.weight(1f).fillMaxSize(), size, androidx.compose.ui.graphics.RectangleShape) }
    }
}

@Composable private fun SaidPill(d: Deck, top: Dp) {
    var said by remember { mutableStateOf<Said?>(null) }; d.saying?.let { said = it }
    val s = said ?: return; val low = remember(s) { d.low }
    val p by animateFloatAsState(if (d.saying != null) 1f else 0f, if (d.saying != null) spring(0.4f, 0.2f) else tween(200), label = "say")
    if (p > 0 || d.saying != null) Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp).offset(y = low ?: (top + 2.dp)), Alignment.TopCenter) {
        Row(Modifier.onSpot("said").graphicsLayer { alpha = p.coerceIn(0f, 1f); if (!calm) translationY = (1 - p) * (if (low == null) -30 else 30).dp.toPx() }
            .dropShadow(RoundedCornerShape(24.dp), Shadow(18.dp, Color.Black, offset = DpOffset(0.dp, 8.dp), alpha = 0.45f)).background(raised, RoundedCornerShape(24.dp)).heightIn(min = 48.dp)
            .padding(start = if (s.covers.isEmpty()) 20.dp else 8.dp, end = if (s.button == null) 20.dp else 8.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (s.covers.isNotEmpty()) Four(s.covers, Modifier.padding(end = 12.dp).size(32.dp), 5.dp)
            Words(s.text, round(16, 600), modifier = Modifier.weight(1f, fill = false), lines = 2)
            if (s.button != null) Box(Modifier.padding(start = 14.dp).press(small = 0.94f) { Touch.tap(); d.hush(); s.act() }.background(Color.White.copy(alpha = 0.16f), CircleShape).heightIn(min = 32.dp).padding(horizontal = 14.dp), Alignment.Center) { Words(s.button, round(16, 600)) }
        }
    }
}
/** Where the pill's cover is, for a new playlist's picture to fly to. */
fun saidCover(): Rect? = Spots.of("said")?.let { val g = music.app.resources.displayMetrics.density; Rect(Offset(it.left + 8 * g, it.center.y - 16 * g), Size(32 * g, 32 * g)) }

@Composable private fun AddSheet(d: Deck) {
    val had = remember { arrayOf<Pair<List<Track>, List<Target>>?>(null) }
    d.adding?.let { if (had[0]?.first !== it) had[0] = it to music.targets(it) }
    Sheet(d.adding != null, "Add to Playlist", 0.5f, 0.7f, { d.adding = null }) {
        val (tracks, all) = had[0] ?: return@Sheet
        Words("Add to Playlist", round(22, 700), modifier = Modifier.padding(start = 24.dp, end = 24.dp, top = 4.dp, bottom = 8.dp).semantics { heading() })
        Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = 12.dp)) {
            Choice("New Playlist", null, false, { Box(Modifier.size(48.dp).background(Color(0xFF333335), RoundedCornerShape(coverCorner)), Alignment.Center) { Icon(R.drawable.ic_add, 26.dp) } }) { d.adding = null; d.question = Question.Name(tracks) }
            for (t in all) Choice(t.playlist.title, count(t.playlist.count, "song"), t.has, { Four(t.covers, Modifier.size(48.dp)) }) { d.adding = null; music.add(tracks, t.playlist) }
        }
    }
}

@Composable private fun Choice(name: String, sub: String?, has: Boolean, cover: @Composable () -> Unit, tap: () -> Unit) {
    Row(Modifier.fillMaxWidth().press(small = 0.98f) { Touch.tap(); tap() }.semantics(mergeDescendants = true) { selected = has; contentDescription = listOfNotNull(name, sub).joinToString(", ") }.heightIn(min = 22.dp + Type.tall(22, 17) + Type.tall(20, 15)).padding(horizontal = 24.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        cover()
        Column(Modifier.weight(1f).clearAndSetSemantics { }) { Words(name, round(17, 600)); if (sub != null) Words(sub, round(15), grey) }
        if (has) Icon(R.drawable.ic_check, 22.dp)
    }
}

/** `write` is white round the field while you type in it. */
@Composable fun NameField(v: TextFieldValue, focus: FocusRequester, modifier: Modifier = Modifier, points: Int = 19, done: () -> Unit, change: (TextFieldValue) -> Unit) {
    var writing by remember { mutableStateOf(false) }; val shape = RoundedCornerShape(12.dp)
    Box(modifier.background(Color.White.copy(alpha = 0.1f), shape).then(if (writing) Modifier.border(2.dp, Color.White, shape) else Modifier).padding(horizontal = 14.dp), Alignment.CenterStart) {
        if (v.text.isEmpty()) Words("Name", round(points, 600), Color(0xFF999999), Modifier.clearAndSetSemantics { })
        BasicTextField(v, change, Modifier.fillMaxWidth().focusRequester(focus).onFocusChanged { writing = it.isFocused }.semantics { contentDescription = "Playlist name" }, textStyle = round(points, 600).copy(color = Color.White), singleLine = true, cursorBrush = SolidColor(Color.White),
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { done() }))
    }
}

/** Naming a new playlist, renaming one, or making sure about deleting it. */
@Composable private fun QuestionSheet(d: Deck) {
    var last by remember { mutableStateOf<Question?>(null) }; d.question?.let { last = it }
    val q = last; val close = { if (!d.making) d.question = null }; val keys = LocalSoftwareKeyboardController.current
    Sheet(d.question != null, if (q is Question.Delete) "Delete Playlist" else if (q is Question.Rename) "Rename Playlist" else "New Playlist", 0.5f, 0.92f, close, { d.gather != null }) {
        if (q == null) return@Sheet
        var name by remember(q) { mutableStateOf((q as? Question.Rename)?.it?.title.orEmpty().let { TextFieldValue(it, TextRange(it.length)) }) }; val focus = remember { FocusRequester() }
        val ready = q is Question.Delete || name.text.isNotBlank()
        fun go() {
            if (!ready || d.making || d.question !== q) return
            keys?.hide()
            when (q) {
                is Question.Name -> return d.make(name.text.trim(), q.tracks, Spots.of("question"))
                is Question.Rename -> music.rename(q.it, name.text.trim())
                is Question.Delete -> music.delete(q.it)
            }
            Touch.tap()
            d.question = null
        }
        LaunchedEffect(q) { if (q !is Question.Delete) { focus.requestFocus(); keys?.show() } }
        Column(Modifier.verticalScroll(rememberScrollState()).windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars)).padding(start = 24.dp, end = 24.dp, top = 4.dp, bottom = 16.dp)) {
            if (q is Question.Delete) {
                Words("Delete ${q.it.title}?", round(22, 700), modifier = Modifier.semantics { heading() }, lines = 3)
                Words("It's deleted from Plex too. The songs stay in your library.", round(16), grey, Modifier.padding(top = 6.dp), 8)
            } else {
                Words(if (q is Question.Name) "New Playlist" else "Rename Playlist", round(22, 700), modifier = Modifier.semantics { heading() })
                val l = (q as? Question.Name)?.tracks; val p = (q as? Question.Rename)?.it
                Row(Modifier.padding(top = 18.dp), Arrangement.spacedBy(18.dp), Alignment.CenterVertically) {
                    Four(if (l != null) music.face(l) else p!!.covers.mapNotNull(music.byID::get), Modifier.size(96.dp).onSpot("question"))
                    Column(Modifier.weight(1f), Arrangement.spacedBy(8.dp)) {
                        NameField(name, focus, Modifier.fillMaxWidth().height(Type.tall(48, 19)), done = ::go) { name = it }
                        Words(if (l == null) count(p!!.count, "song") else if (l.size == 1) l[0].title + DOT + (l[0].artist ?: music.byID[l[0].album]?.artist.orEmpty()) else count(l.size, "song"), round(16), grey, Modifier.padding(start = 2.dp))
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(top = 22.dp), Arrangement.spacedBy(10.dp)) {
                Pill("Cancel", false, Modifier.weight(1f), tap = close)
                Pill(when (q) { is Question.Name -> "Make Playlist"; is Question.Rename -> "Rename"; is Question.Delete -> "Delete" }, true, Modifier.weight(1f), enabled = ready, tap = ::go)
            }
        }
    }
}
