# Monorail: tabs, motion and icons

Status: draft for Matt to review, 21 December 2026. The tabs, Room and the queue are mocked up in `../mockups/tabs/index.html`, using Matt's real library. The Mac app is in `../mac`, and so far has signing in, the tabs, the bar, Room, playback, the queue, filters, search and similar songs. Colour has its own spec in `colour.md`.

**Decided** marks Matt's choices. Everything else is a proposal.

## The parts

| Part | What it is |
|---|---|
| Tabs | Home, Albums, Artists, Playlists, Collections. **Decided.** |
| Bar | A glass bar floating at the bottom, with the playing album beside it. **Decided.** |
| Room | One album or playlist fills the window. **Decided.** |
| Queue | A black shape that grows out of its button, top right. The room keeps its colour. **Decided.** |
| Search | Start typing anywhere. **Decided.** |

## Choosing tabs

- In Settings, under Tabs, a white tile is a tab you have. Home always has one, so it isn't shown there. All five are on to start with. On the iPhone, Artists is off, because a fifth tab doesn't fit beside search. Android builds its own bar, so all five fit there. **Decided.**
- A list with nothing in it isn't shown anywhere: no tab, no row on Home, no tile in Settings and no place in the View menu. It comes back when there's something in it, with the choice you made. **Decided.**
- The order is always Home, Albums, Artists, Playlists, Collections. The Mac fits all five.
- Lists without a tab are rows on Home, under Newly added: round photos for Artists, covers for the rest. Each shows 20, the last played first. Its name opens the whole list over Home, with a back button.
- Switching off the tab you're on takes you Home.

## The bar

- Up to five tabs, each an icon with one word. The selected tab has a glass highlight that slides between them.
- The playing album sits to the right of the tabs in its own glass shape: small cover, song, artist, play or pause. Click it to open Room.
- The Sonos control is a round glass button at the end of the bar. It opens a list of speakers. **Decided.** In Room it stays, next to the tab button.
- With nothing playing, that shape isn't there. It grows out of the bar when music starts.
- Pull it down, or swipe down on it with two fingers, to stop. Command-period and Stop in the Song menu do the same. It drops out of the window, the music stops and the queue empties. "Stopped playing" shows for 5 seconds, and its Undo brings back the song at the same second and the whole queue, paused if it was paused. A short pull springs back.
- In Room, for the album that's playing, the bar shrinks to one round button showing the tab you came from. The small cover has become Room's cover, so it isn't shown twice.
- Command and a number switches tabs, counting from the left. The View menu also opens lists without a tab. Plain letters always search.
- Each tab remembers where you scrolled. Clicking the tab you're on goes back to its top, or closes an open collection or artist first.

## Home

Two sections. **Decided.**

1. **Pick up again.** What you played most recently, newest first. The last one is large, with its cover on its own colours. Up to eight more sit in a row beside it. An album you left partway says which song you'd reached and starts there.
2. **Newly added.** One row of the 20 latest, newest first. When three or more albums by one artist arrive within three days, they share one stack, which opens that artist's page.

- The same album never appears in both. Pick up again wins.
- When something is playing, it isn't also in Pick up again.
- Songs a radio plays don't bring their album into it. Only albums you chose are there. **Decided.** The other app can't tell which plays were a radio's, so there they still count.
- Before any listening history exists, Home shows only Newly added.

About 930 of the 968 albums were added this year, nearly all in the last month, so Newly added stays one short row and never becomes a second Albums tab.

## Albums

- A grid of every album, with the title and artist under each.
- Sorted by artist to start with. A sort menu offers Artist, Title, Year, Newly added and Last played. The app remembers your choice.
- Sorted by artist, one artist's albums sit together, oldest first.
- While you scroll quickly, a large letter, year or month shows where you are.
- Singles and EPs are always included.
- One round filter button sits beside the sort button and grows into a menu: Genre, Decade, and Only show (Not played, Lossless). Pages inside collections and artists have it too once they hold 12 albums or more.
- Any of the genres or decades you pick can match, and different sections must all match. Each choice shows how many albums it would leave, and ones that would leave none are dimmed.
- What you've chosen sits beside the title as white pills, and a click takes one off. Albums that stay slide to their new places. Play only plays what's shown. Filters are cleared when you quit.
- Plex's many small genres are filed under a few large ones (`engine/src/genre.rs`). Lossless means every song on the album is.
- A scrollbar shows on the right while a page scrolls, and you can drag it. On the Mac it's the system's own, wider when you point at it, and dragging it quickly brings up the large letter. A mouse gets the same one, not the wide bar that's always there. The iPhone has the system's too: hold it, then drag. Android draws its own, on pages at least three screens long.
- Pinch, or Command-plus and Command-minus, changes the cover size, on every grid at once. On the Mac each cover grows or shrinks where it is, while the one that belongs there next fades in over it, and a new column slides in from the side. A pinch follows your fingers and settles on the nearest size, and the row you were looking at stays put.

## Playlists

- Large tiles, most recently played first, then by name.
- A playlist's picture is made from the first four different covers in it. **Its page keeps that picture whichever song is playing.** Only the colours behind it follow the song. **Decided 24 December 2026.** With fewer than four covers, it's the first one.
- In Room, each of its songs has its album's cover where an album's have a number, and the artist on a second line. **Decided.**
- Under it: the name and how many songs.
- Playlists with no music in them, such as Electronic/Other Radar, are hidden. So are video playlists.
- Smart playlists made in Plex, such as Recently Played, are included and keep updating.
- Opening one shows Room.

### Making and changing them

Built on 24 December 2026 from `mockups/playlists`, on all three.

- **Add to Playlist** is in the menu of every song, album and queued song. An album adds all its songs. The playlist you last added to comes first, and one that has the song already has a tick. Songs already in it are left out. A small message says what happened, with Undo.
- **New Playlist** there asks for a name. Nothing is made until it has one, so there's never an empty playlist.
- **Save as Playlist** is at the top of the queue. It takes the song playing and everything you queued after it, not the similar ones.
- **The first one.** With no playlists yet, the Playlists page is an empty cover of four slots with songs to pick beside it, or below it on a phone. A song you pick flies into its slot and leaves the list, and the others close the gap. Clicking one you picked sends it back where it came from. After four, the rest are in a small row under the cover. A search field finds any song, and the refresh button beside it, the queue's own, shows others.
- After that, a **New Playlist** tile with four empty slots is always last on the page, and opens the same thing.
- **Making one is a moment.** The page goes dark, its covers fly in and square up into its picture, the name arrives letter by letter and the songs count up. Then it flies to its tile, or into a message with Open when its tile isn't on this page. A click or a key skips it. With less movement on, there's only the message.
- **Your own playlists** have a button with dots in Room: Rename and Delete Playlist, which asks first. On the Mac you drag songs into another order and right-click one to remove it. On the phones, Edit Songs shows a minus and a handle on each, until Done.
- Smart playlists and Liked Songs have no dots and aren't offered when adding, because Plex or the app decides what's in them.
- A change shows straight away. If Plex says no, it goes back and a message says so. Changes are sent one at a time, because Plex finds a song by its place in the playlist.
- Removing the last song deletes the playlist, as Plex does.
- Offline, all of this is hidden.
- **Not known:** whether Plex lets someone you share your library with keep playlists on your server. Each person would only see their own.

## Liked songs

Built on 23 December 2026 from `mockups/likes`, on all three.

- The playing song has a heart at the right end of its title in Room. It fills and beats twice, like the speaker in the icon. Emptying it only fades. With less movement on, both fade.
- On the Mac, pointing at a song shows the plus and then a heart, and Command-L likes what's playing. Every song's menu has Like or Unlike.
- A song you like has a small heart beside its time.
- **Liked Songs** comes first in Playlists, in every order, once you like something. Its picture is a heart in the icon's speaker. Its page keeps the heart, and only the colours behind it follow the song, like any playlist.
- The newest is first, and each song says when you liked it: Today, Yesterday or Dec 21, with the year when it's another one. The phones show that in place of the time.
- One you stop liking there goes dim and stays until you leave, so a mistake is easy to undo. Playing it plays its album from that song, and Room goes along.
- A like is five stars in Plex, so every device has the same ones, and songs with five stars already are liked. Liking a song with fewer stars replaces them, and unliking takes the stars away.
- It's saved here first and sent straight after. One that can't be sent waits, and goes before the library is next read. The code is `engine/src/likes.rs`.
- On the iPhone, a song you like joins a downloaded Liked Songs at once. One you stop liking is removed when the library is next read.
- **Not known yet:** whether a real server clears stars with a rating of -1, gives the date (`lastRatedAt`), and lets someone rate songs on a library shared with them. Without its date, the app uses the one it saved.

## Collections

- One tile for each collection with albums in it, which is 32 of the 36 today: a small stack of three covers, the name, and how many albums.
- Sorted by name.
- Opening one fans the stack out into a grid of its albums. It looks and works like Albums.
- The grid has no Play button. You choose an album in it.
- None of the collections has its own picture, so the stack is always made from covers.

## Artists

- A grid of round photos with the name and number of albums under each, centred. An artist without a photo gets their newest cover.
- The sort button offers Name, Newly added and Last played.
- No filters on the list itself. Plex's genres often disagree with a collection's name (Folk would miss Folk Punk), and the names already say it. Tried in `mockups/collection-filters` on 22 December 2026. **Decided.**

## Radio

- **An artist's:** a Radio button beside Play on their page. It starts with one of their songs, usually one you play a lot, and comes back to them about every four songs.
- **A song's:** Start Radio in a song's right-click menu, in Room, on an artist's page and in the queue. It starts with that song and wanders further. If the song is already playing, it carries on.
- There's no screen for it. The songs are in the queue, under "High Vis radio", where "Similar" usually is, with the same refresh button and switch. They aren't dimmed, because you asked for them. **Decided.**
- It keeps going until you play something else. Songs you add yourself play first.
- Your server says which songs sound alike. The app picks from those, so no artist plays twice in a row and no song plays twice until it has been through everything. If the server can't say, it goes by genre. Anything under a minute is left out.
- It doesn't use Plex's own artist radio, which has no version for songs and can't promise that order.

## Sorting playlists and collections

- Playlists and Collections have the same sort button: Name, Newly added and Last played. Playlists start with the last played, Collections by name. Each list remembers its own choice.
- A collection was last played when any of its albums was. A playlist you play here moves to the front of Last played, even though the server isn't told.

## An artist's page

- At the top, their picture and logo. Without a wide picture, their square photo, shown the same way. With neither, a shorter top in the newest album's colours. Without a logo, their name in letters.
- The picture, logo, words and buttons are all in the middle. Songs, albums and similar artists fill the width, starting from the left. **Decided** on 22 December 2026.
- The picture ends at the logo, so the words under it always sit on black. It is at most half as tall as the window is wide, and leaves Play above the tab bar. **Decided.**
- Under it: where they're from, one genre and how many albums you have. Then two lines of their bio, at most 500 points wide. Click it to read all of it.
- Albums are a grid, newest first each time you open the page. From four albums up, they have the same filter and sort buttons as the Albums tab. What you choose here doesn't change that tab, and Play plays only what's shown.
- "Popular" comes after the albums. It shows the artist's six songs with the most listeners on Last.fm, which Plex keeps count of, and it replaced "Your most played". Click one to play it. **Decided** on 23 December 2026, from `mockups/popular`.
- A song on several albums is there once, from the first full album it was on. Songs by someone else are left out. An artist with one album, or fewer than three songs anyone counted, has no Popular, because it would only repeat the album.
- "Similar artists you have" is one row at the bottom, after Popular. Click one to open their page, and Back returns to this one.
- Scrolling shrinks the logo into the top, in the middle, level with the back button. The photo falls back behind it, at under half the page's speed, growing slightly and going a little soft. It's gone before the logo lands, and only then does the top turn solid, with a faint glow of the photo's colours. Rows of albums after the first rise into place as they come in. With Reduce Motion, the photo only fades and the rows stay put. **Decided** on 22 December 2026, between how it was and a stronger version.
- Pages open from what's saved. The app learns about the 40 artists you played last, slowly in the background after reading the library, and again after 60 days. Anyone else is looked up when you open their page.
- It has a Play button, and it closes back to wherever you came from.

## Opening something

**Decided:** opening an album doesn't play it.

1. Click a cover. It grows into Room's cover, and the window takes its colours. What's playing carries on, and stays in the bar.
2. Under the cover are the first song, its length and one round Play button. Up and down choose a different song to start from.
3. Press Return, press Play, or click a song. Previous and Next come out from behind the Play button, and the bar shrinks away.
4. Escape, a swipe right, or the round tab button takes you back. The cover shrinks into the exact spot it came from.

- Left and right go to the neighbouring album in the grid you came from, without playing it.
- When a page scrolls, what goes under the top of the window blurs and fades to black. macOS's own scroll edge effect was tried and draws nothing on these pages.
- Every cover has the same corners, 6 points, in grids, Room and the queue, and while it moves between them.
- Right-click a cover, or a song in Room, for Play, Play Next, Add to Queue and Add to Playlist. In Room, pointing at a song also shows a plus that adds it, and a heart. An album or a playlist is added as all of its songs.
- The queue is a list of songs, each with the time it starts: the last five you played, the one playing, what's next, then something similar. **Decided.**
- Open, it's 400 points wide and only as tall as its songs, up to three quarters of the window, then it scrolls. It stays clear of the bar, which doesn't change.
- Songs in a row from one album share a cover, which stays in view while they scroll past. **Decided.**
- Played songs are dimmed, above the one playing. Click one to go back to it, and everything after it follows again.
- Click a song to play it, which skips the ones before it. Click a cover to select its songs. Drag a song to move it, or a cover to move all of its songs. Shift with the up and down arrows moves them too, and Delete removes them.
- Playing something else replaces the rest of the last album, and keeps the songs you added yourself.
- The queue button is just an icon. **Decided.** When you add something, its cover drops into the button, which gives a small bounce.
- Command-Return on a cover plays it straight away. Shift-Return adds it to the queue, and its cover drops into the queue button.

- The whole right side of Room scrolls as one: title, artist, year and songs. The cover and controls stay put. **Decided.**
- After an album's songs comes the day it came out, small and quiet. An album Plex only knows the year of has nothing there, because the year is already under its title. **Decided** on 23 December 2026. Its label, type, styles, moods and quality were tried there the same day and taken out: too much.
- Two things on one line, like an artist and a year, have a dot between them, never a comma. **Decided** on 23 December 2026.
- It scrolls by itself only to keep the current song in view.
- The controls under the cover follow Apple Music: large plain symbols, and the times under a bar with no knob, which thickens while you drag it. The song jumps when you let go. **Decided.**

## Similar songs

- When the queue runs out, similar songs follow, one each from different artists and albums, until you pause. **Decided** on 26 December 2026. It was a whole similar album before, which Matt didn't like.
- They're like the last three songs you chose. Plex has already analysed how each song sounds, and the server says which ones are closest. Songs by the artist you were playing are left out, and so are ones you played in the last week, unless there's nothing else.
- If the server can't say, songs from albums that share a genre play. It's the same without a Plex Pass, because Plex sells that analysis with it. Radio works the same way.
- There are 25 at first, found as soon as the end of the queue changes, so there's no wait. They show dimmed at the end of the queue under "Similar". More are added before they run out. They don't become part of your queue as they play, so the rest stay dimmed.
- A song that played this way doesn't put its album in "Pick up again", as with radio.
- A switch on that same line turns it on or off, and it's remembered. The line stays when it's off, and the music stops after the last song. Your own songs come back into view, and the queue never shrinks below about 60% of the window. **Decided.**
- The refresh button picks others. It blurs every cover and song into the new ones, in one slow wave down the list. They arrive bright, then dim. The switch makes them melt away and back. The refresh button doesn't move, so it can be pressed again and again.
- Return or a click plays one now, and the rest still follow. Delete removes one.

## Search

- Type a letter anywhere, on a tab, in Room or in the queue, and search opens over it on solid black. **Decided.** Escape, or a click beside the results, goes back to it.
- It finds artists, albums, songs, playlists and collections, up to six at once, with the closest name first.
- Accents, dots and apostrophes don't matter, and A$AP is found as asap. An artist and a title together find a song, such as "kendrick humble".
- Up and down choose. Return opens an album, plays a song, or opens an artist or a collection. Command-Return plays an album without opening it, and Shift-Return adds it to the queue.
- A result's cover grows into Room, or slides in if Room is already open.

## Motion

**The rule: things turn into other things.** If something is on screen before and after, it moves. It doesn't fade out in one place and appear in another.

| This | Turns into this |
|---|---|
| A cover in a grid | Room's cover |
| A playlist's four covers | The same four in Room, and back |
| The small cover in the bar | Room's cover |
| A search result's cover | Room's cover |
| The queue button | The black queue |
| A song's cover in the queue | Room's cover, except in a playlist |
| A collection's stack | A grid of its albums |
| Play button | Playback controls |
| Play icon | Pause icon |
| The old song's times | The new song's times |
| The sort button | The sort menu |
| A cover, when you sort | The one that takes its place. It stays solid until the new one hides it, so the page never darkens |
| The filter button | The filter menu |
| The Sonos button | The list of speakers |
| The full bar | One round button |

**Springs.** Everything that moves uses a spring, with no fixed curves.

| Spring | Time | Bounce | Used for |
|---|---|---|---|
| Quick | 0.3 s | 0 | Going from one page or album to another: a cover opening into Room or closing, the next cover sliding in |
| Smooth | 0.42 s | 0 | Closing the queue, covers finding new places |
| Lively | 0.34 s | 0.14 | The bar changing shape |
| Snappy | 0.46 s | 0.16 | The queue opening, things being added |

- Large things don't bounce. Small ones bounce a little.
- Any movement can be interrupted. It turns around from where it is and keeps its speed.
- Swipes and pinches move things directly, under your fingers. Letting go hands your speed to the spring.
- Moving a selection with the arrow keys in a grid is instant.
- Switching tabs fades the page quickly. Only the highlight slides, because tabs aren't places next to each other.
- When the song or album changes, only the digits that differ roll, up for next and down for previous. Ordinary ticking doesn't move. SwiftUI has this built in as a numeric text transition.
- Colour never changes on its own. It changes only when the album in Room does.
- With Reduce Motion on, movement becomes a short fade.

## Look

- **Font:** SF Rounded. **Decided.**
- **Width:** the song list is never wider than 520, so a time stays close to its song's name. In a larger window the cover and the list sit in the middle together. **Decided** on 22 December 2026.
- **Sizes:** album title 44, artist 20, song under the cover 18, track list 16, times and small labels 15 to 16.
- **App icon:** a tiny speaker, the whole icon being its front. **Decided.** Plum to coral with dark cones in light mode, and black with coral rings in dark mode. Both apps use `icon/AppIcon.icon`, which opens in Icon Composer. The other directions are in `mockups/icon`.
- **Icons:** SF Symbols everywhere, filled. **Decided.** Tabs use `house.fill`, `opticaldisc.fill`, `music.note.list` and `square.stack.fill`. Playback uses `play.fill`, `pause.fill`, `backward.fill` and `forward.fill`. Icon changes use the built-in symbol animations.
- **Glass:** only on the bar and small floating controls, never on covers, lists or the queue. Apple says to keep it off content.
- **Tab pages** are always black. **Decided.** Colour belongs to Room, so opening an album feels like walking into it.

## Titles, hover and press

- **Page titles:** changing tab makes the letters travel. Letters both names share move to their new place, the rest blur in or out, and the number counts to its new value. Opening a collection, or a list from Home, is quieter, because names there can be long: the back button and the title fade in together with a small slide. **Decided** ("Letters travel", `../mockups/titles`).
- Opened collections and artists, and titles you've scrolled away, fade instead. So does everything with Reduce Motion on.
- **Press:** a cover shrinks slightly while held, and comes back if you slide off it. Buttons dip.
- **Hover:** buttons brighten a little under the pointer. Covers don't react to hover.
- **Stacks** open from and close onto the cover on their front, even when the page inside is in another order or filtered.

## What Apple gives us, and what we build

Checked in the macOS 27 SDK and Apple's design guidance.

| Needed | On iPhone | On Mac |
|---|---|---|
| Cover grows into Room | Built in (`zoom`) | Not available. We build it. |
| Playing album attached to the tab bar | Built in | Not available. We build it. |
| Bar shrinks as you scroll | Built in | Not available. We build it. |
| Glass shapes merging and splitting | Built in | Built in |
| Springs | Built in | Built in |

- Apple's guidance describes a floating tab bar for iPhone. For the Mac it has no tab bar advice of its own, so a bottom bar there is our choice.
- The tab bar, motion and materials pages we read had no advice specific to iOS 27. The latest motion and glass changes there are from September 2025.
- Because the Mac needs its own cover movement, we should build and test that first. It's the riskiest part of the look.

## Working with the system

A proposal. Move anything between the columns.

| | First version | Later |
|---|---|---|
| **Mac** | Now Playing in Control Center, media keys, AirPods controls, AirPlay, downloads, keyboard shortcuts, normal window and full screen behavior, Reduce Motion, VoiceOver | Menu bar mini player, Dock menu, widgets, Shortcuts and Siri, Spotlight search for your albums |
| **iPhone** | Background playback, Lock Screen and Dynamic Island controls, AirPods controls, AirPlay, downloads, haptics, Reduce Motion, VoiceOver, larger text | Widgets, a Control Center button, Shortcuts and Siri, Spotlight search, CarPlay |
| **iPad** | Everything on iPhone, plus resizable windows, keyboard shortcuts and pointer support | The same as iPhone |

- Now Playing is one piece of work that covers Control Center, media keys, AirPods and the Lock Screen.
- Shortcuts, Siri, Spotlight and widget buttons can share one set of actions, such as "play an album", so they're best built together.
- CarPlay needs Apple's permission before it can run in a car.
- Shortcuts must not clash with typing to search, so they all use Command, apart from Space, Return, Escape, Tab, Delete and the arrow keys.

### VoiceOver on the Mac

- Everything has a name, and what's on top covers the rest: during a search, or with a question open, nothing behind it can be reached.
- Moving to an album or a song in the queue scrolls it into view. Its menu is the one a right click gives.
- In the queue, actions move a song up or down or take it out. On an album's name, actions go to the next or previous album.
- Said out loud: what the arrow keys land on, the first thing a search finds, "Added to queue", "Playing next", and the messages at the bottom.
- `TINYTUNES_PART=voice` lists every screen the way VoiceOver gets it, without turning it on. The display has to be awake.

## Speed

- A tab appears at once. The library's list is kept on the Mac, so nothing waits for the server.
- Covers near the screen load first. A missing cover holds its space in its own main colour, then fades in.
- Scrolling all 968 albums and every movement above must keep up with the screen's full refresh rate.

On the Mac, a cover sets off before anything else on the page changes, both ways. `TINYTUNES_PART=hitch` prints how long each click keeps the app busy.

## Artist logos

Checked on 21 December 2026 with the same 60 artists, picked at random.

| Source | Artists with a logo |
|---|---|
| Plex | None, out of all 419 artists |
| TheAudioDB | 34 of 60 |
| fanart.tv | 29 of 60 |
| Both together | 35 of 60 |

- fanart.tv added only one artist, Friko, so TheAudioDB alone is enough.
- Every TheAudioDB logo belonged to the right act, going by MusicBrainz ID.
- Plex already holds the rest. Of 442 artists, 432 have a photo, 364 a bio and 312 a background, mostly 1920 × 1080. So only the logo has to come from TheAudioDB, by the MusicBrainz ID Plex keeps.
- TheAudioDB also has where they're from and one good genre.
- Built on 22 December 2026 from the mockup in `mockups/artist`. **Decided.**
- TheAudioDB is only told an artist's MusicBrainz ID. It never gets anything from Plex, such as the sign-in or this device's ID.
- A logo's empty edges are cut off, and a dark one is shown in white.

## Signing in

The first time anyone sees the app. Built on 24 December 2026 from `mockups/welcome-depth`, which Matt approved. It replaced a big beating speaker that threw the covers out. **Decided.**

- The welcome is black, with the app's name in the middle and "Sign in with Plex" below it. The name comes out of a blur, then the button rises from under the bottom edge.
- Behind them is a record, its middle at the bottom edge, that only shows where a soft light catches its grooves. On the Mac the light on the name and the record leans slowly towards the pointer. It never swings or goes round.
- No covers are shown before you've signed in.
- The button opens Plex's own sign-in page in the browser. The app never sees your password. While it waits you can open the page again or cancel.
- When Plex confirms, the app comes back to the front and finds your libraries.
- With several libraries, you choose one from the same list Settings has. With just one, it opens by itself. If you quit before choosing, it asks again next time.
- While the first library is fetched, its albums come up out of the dark, the nearest first, on a wall that turns away from you and drifts. The far side is dimmer and softer. When it's ready the wall comes round to face you, Home's covers slide to their own places, and the rest fade. A click or Space skips the wait.
- An album is only on the wall twice if the copies are well apart, so a small library leaves some places black.
- Nothing is written over the wall unless it takes a while: the count after 3 seconds, and "Choose another" after 5.
- A new library opens once its albums and songs are here. Playlists and collections get 4 seconds more, and after that they turn up by themselves, because some libraries have thousands and each is asked for separately.
- With no music libraries, or a server or Plex that can't be reached, the page is plain black. It says what's wrong and lets you try again or sign out.
- With Reduce Motion there's no wall, and everything only fades.
- It keeps the sign-in in the Mac's Keychain, so you only do this once.

## Settings

A small window from the Monorail menu, or with ⌘ and comma. Built on 22 December 2026 from `mockups/settings`, and made tidier the day after from `mockups/settings-tidy` ("One row"), because the list of libraries had taken it over. **Decided.**

- It opens on one row for the library in use, then Downloads, the tabs, what to show, and your email address with Sign out. On phones, Downloads is a page of its own with data.
- "Show" has one switch, Popular songs, which starts on. **Decided.**
- Clicking the library opens the list right under it, on the same page, and the window or sheet grows to fit. Clicking it again folds the list away, and so does the left arrow when the ring is in the list. It's never taller than the app's window, and a long page scrolls. Settings always opens with the list folded. **Decided** on 24 December 2026, instead of a page of its own.
- On the iPhone, Settings rises from the bottom like any other sheet. **Decided** on 24 December 2026: growing out of the gear, it had too far to go.
- The list has every server with music on it, and each one's libraries. You use one library at a time. Folding the list while one is being fetched doesn't stop it: the row says "Getting" and carries on.
- Choosing another gets it ready while the old albums stay. Then the music stops, the queue empties, and Home opens on the new one. A library that was open before is there at once.
- Each library has a small stack of its own covers beside it, the ones Home would show first. The library in use has a tick there instead, because its covers are out on the page. Built on 22 December 2026 from `mockups/switching`.
- While a library is fetched for the first time, its row grows and covers drop onto a pile. The count under its name follows how much has really arrived, and so does a thin white line under the count. The line only shows after about a second, and once the first albums are in. A small library comes in one piece, so it never has one. Built on 24 December 2026 from `mockups/library-progress`. **Decided.** Changing your mind closes the pile up.
- Every cover, photo and colour that Home opens with is loaded before anything moves, on every app. A slow server gets 2 seconds, and what's still missing then turns up by itself.
- When it's ready, the covers on screen fly back to their own stack, the pile lifts out of Settings, Settings closes, and the pile is dealt into Home. A click or a key finishes it early. With Reduce Motion, or with Settings already closed, the page only fades.
- A library is fetched in pages, three at a time, and only once when it's opened. On 22 December 2026 a shared one with 14,657 albums and 156,926 songs took about 30 seconds the first time. Libraries of up to 1,304 albums took 5 seconds or less. Changing your mind stops the fetching.
- A server that's off is dimmed, with the libraries it had last time. Someone else's server that has never answered isn't listed.
- Your choice is never changed for you. If that library can't be reached, the app says so and keeps showing its saved albums.
- Servers number their albums separately, so each library has its own folder for covers, colours and history. The first one is in the app's own folder, the others in `libraries`.
- **Playback log,** above your email address, has Share. The app notes how long songs take to start, every silence and how it ended, changes of connection, and late frames when Room opens on a phone. It never leaves the device unless you share it, and it has no names of songs, servers or accounts. It keeps the last few thousand lines, and signing out deletes it. The engine writes it and puts it into words (`engine/src/journal.rs`). Built on 27 December 2026.
- **Sign out** asks once, stops the music, and removes everything the app saved on the Mac, the sign-in included. Plex is told too, so the old sign-in stops working. Without a connection it's only removed here. Nothing changes on the server.

## Updates

Friends' copies keep themselves up to date from the repo's Releases page on GitHub. Built on 24 December 2026.

- **Mac:** [Sparkle](https://sparkle-project.org) looks once a day, fetches a new version quietly and installs it when you quit. Settings then has **Update ready** with Restart. After a week without quitting, a message offers it when you come back to the app. **Check for Updates…** is in the app's menu.
- **Android:** the app looks once a day while it's open, on Wi-Fi, and installs a few minutes after you leave, unless music is playing or songs are downloading. The first time, a message offers it and Android asks you to allow Monorail to install apps. If Android wants a yes again, the message comes back.
- **iPhone:** no. Apple doesn't allow it outside the App Store and TestFlight.
- A copy from `mac/build.sh` has nowhere to look, so Matt's own is never replaced. `mac/dmg.sh` adds the address.
- **The version is the number of commits,** on both.
- **`tools/release.sh` makes a version** in `build/release`, and `--publish` puts it on GitHub. It refuses unless everything is committed and pushed and the repo is public.
- **Two keys.** The Mac's update key is in Matt's keychain as "tinytunes", and both the list of versions and the app have to be signed with it. Android's is in `docs/android.md`. **Keep a copy of both somewhere safe.**
- Sparkle adds about 3 ms to opening the app, and 4 MB.
- **Checked** with pretend updates. On the Mac: installing on quit, Restart, and refusing a changed list. On Android: the first yes, installing while you're away, waiting for music, and refusing an app signed with another key. **Not checked:** GitHub itself, and a real Android phone.

## Moving between pages

- Home's title is the library's name.
- From a round photo, in Artists or under "Similar artists you have", the page you were on fades out at once, photo and all, and the wide picture fades in, soft at first. Going back is the same fade. The photo doesn't move. **Decided** on 22 December 2026, after trying it opening into the picture, and heading for the logo and the middle.
- The page opens at once. If the wide picture isn't here yet, a soft copy of the photo holds its place, and the picture fades in over it. The picture starts loading as you press, not as you let go.
- A picture is never cropped to fit, except that a very tall photo keeps only the square nearer its top. It's shown whole, in the middle, and melts into a soft mirrored copy of itself at each side. The sides have the picture's own brightness where they meet it, so there's no line on a light photo, and get darker towards the window's edges. In a very wide window they reach black before the people in the copy show. The picture is at most 700 points tall. **Decided** on 22 December 2026, instead of filling the top and cutting off faces.
- An artist's page opened from anywhere else starts with the colours of their newest album, never with black.
- On 22 December 2026 every change of page was filmed against a slow stand-in server. `TINYTUNES_PART=film` does it again.
- In Settings, the arrows and Tab move a white ring through whatever is on the page showing. Return or Space chooses. Escape closes Settings. Signing out asks first, with the ring on Cancel.
- While Settings is open, the main window goes soft and dark behind it. A click or a key there closes Settings. With Reduce Transparency on, it only goes dark.

## When the server can't be reached

- One plain line of text for the first version.
- If only some playlists or collections can't be read, it tries again, then keeps the last ones it saved.

When the app opens, and when you come back to it after ten minutes, it asks the server for the newest change to an artist, an album and a song, and how many there are. If that's all as it was, it only fetches new plays and likes, and the playlists and collections. If anything was added, edited or removed, it reads the whole library, and it does that once a day in any case. A play or a like taken back in another app may only show then, and so may a collection put in another order.

Home's covers come first, with their colours. Any other album's colours are worked out when it's first on screen. The rest of the covers follow 240 at a time, saved as they come, and phones wait for Wi-Fi.

The server is reached at its home address whenever that answers, and at one that works from outside otherwise. It's checked at launch and when the network changes. Only plex.tv can end a sign-in: a server that refuses or doesn't answer leaves the albums and the account as they are.

## How the Mac app is built

- **Rust engine** (`../engine`): Plex, the saved library, covers and colours. The iPhone app will use the same one.
- **AppKit and Core Animation:** the window, the grid, and every cover and colour that moves. macOS draws these itself, so they stay smooth while the app is busy. SwiftUI alone was tried first, and about a quarter of the frames came late when opening an album.
- **SwiftUI:** words, buttons and glass.
- Covers are prepared in the background in the screen's own pixel layout and colours. Without that, macOS converts each one as it appears, so scrolling stutters, and keeps both copies, which more than doubles the memory.
- Opening waits only for Home. The other pages fill just after the window shows, or as you go to one. Each album's colours are kept as one line of text, on every app, and only unpacked when it's on screen: unpacking 14,657 of them took longer than the rest of opening.
- When an album opens or changes, the cover sets off first. The words are built while they're hidden. The old list of songs keeps its own colours as it goes: recolouring every row on every frame made the rest stutter.

Measured on Matt's Mac on 21 December 2026, against a stand-in server on the same machine:

| What | Result |
|---|---|
| Opening the saved library | 6 ms |
| A press to the cover setting off | 3 to 8 ms |
| Asking for a song to it playing | 45 to 65 ms |
| Late frames in a normal scroll | 1 to 3 of about 275 the first time, none after that |

## Downloads on the Mac

The rules are the iPhone's ([iphone.md](iphone.md#downloads)): what needs a Plex Pass, which songs are fetched, and what shows without a connection. Built on 25 December 2026 from `mockups/mac-downloads`. What's different here:

- The button is at the right end of the artist's line. It fills and counts "6 of 14", and then says "Downloaded", with a tick at first. A shine crosses the cover as it finishes. Pressing it again opens a menu under it.
- Right-click a cover, a song or an artist's Radio button for the same things.
- **Offline** is a switch in Settings, as on the phones. There's no button for it on Home. **Decided.**
- Without a connection a small "Offline" shows at the top of the window. If the connection dropped by itself, it says "No connection".
- Rows on Home that have nothing left fade, and the ones under them slide up. The other pages close up as they do for a filter.
- Songs that can't play are dimmed in an album and in the queue. Saving the queue and changing playlists wait for the connection.
- The Mac has no mobile data to save, so it never waits for Wi-Fi.
- Settings says how much is downloaded, and Remove all asks first.

## Telling Plex what you've played

- A song counts once you're nine tenths of the way through it, the same as in Plex's own apps. Jumping there while paused doesn't count.
- It adds to play counts and history in Plex, with the time it happened.
- What's playing shows on the server's dashboard while it plays, as it does from Plexamp: the song, how far along it is, and whether it's paused. The app says so whenever that changes, and every ten seconds. Music in a room shows too, for as long as the app is open.
- Stopping it from the dashboard pauses the music here, within about ten seconds. Paused for ten minutes, it comes off the dashboard until you play again.
- The server counts a song on its dashboard by itself once it's past nine tenths. So the time it's told stays just short of that until the app counts the song, and a play is never counted twice.
- A play is saved first (`plays.json`), then sent as part of what's on the dashboard. If the server can't be reached, it waits and goes with the next one, or the next time the library is read. Plays go in the order they happened.
- The library is read when the app opens, and when you come back to it after ten minutes or more. So an album played on another device leads Pick up again here.
- What's still only on this Mac is the exact song you stopped in (`heard.json`). Another device picks up at the last song you finished most of.
- Checked with the stand-in server (`plays`, `live`). Matt has seen it work on the real server's dashboard.

## What the Mac and iPhone apps share

- `mac/Sources/tinytunes/Shared` holds everything that no screen decides: the engine, account, tiles, player, speakers, downloads, colours and movement. The queue, similar songs, radio, sorting, filters and download rules are in the engine, for Android too.
- `Music` is the heart of it, and `Portable` adds downloads and being offline. Each app has its own `Model` on top, which fills in the few functions under "What each app does".
- Nothing in there may use AppKit. What differs between devices is in `Device.swift`. `tools/check_shared.sh` checks that it all still compiles for iPhone.

## After the first version

- An AirPlay button.
- The Mac and iPhone apps using the engine's queue and list rules, which Android already does. Until then a change goes in both places. **Decided.**
