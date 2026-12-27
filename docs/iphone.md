# Monorail for iPhone

Status: agreed by Matt, 22 December 2026. Mockups approved the same day, and building has started. The app is in `../ios/`.

**Decided** marks Matt's choices. Everything else is a proposal. Anything not mentioned works as on the Mac (`app.md`).

## What the first version is

The same player, made for on the go: your whole library, downloads for when there's no signal, and playback that carries on with the phone locked.

| In the first version | Straight after | Later |
|---|---|---|
| The four tabs, Room, the queue, similar songs, artist pages, search, sort and filters | Sonos. **Decided.** | iPad, with its own layout. **Decided.** |
| Downloads you pick. **Decided.** | Spotlight. **Built.** | CarPlay |
| Lock Screen, Dynamic Island, AirPods and AirPlay | | |
| Reduce Motion, VoiceOver and larger text | | |

- iPhone only, on iOS 27. **Decided.** Upright only.
- It's installed from Matt's Mac with their paid personal account. No App Store.

## Screens

**The bar.** Apple's own tab bar, in glass, with Home, up to three tabs you choose and a round search button beside them. **Decided.** The playing record sits above it in its own glass shape: cover, song, artist, play or pause. Scrolling down shrinks the bar and brings the record in beside it. With nothing playing, that shape isn't there. Pull it down to stop: it drops away, the queue empties, and Undo at the top brings all of it back at the same second. VoiceOver has Stop as an action.

**Tabs.** Black, with the same lists, order and titles as the Mac. Covers sit three across to start with. Pinch for two or four. The grid grows and shrinks with your fingers, one grid takes over from the other quickly with a tick you can feel, it gives a little at two and at four, and it settles on the nearest when you let go. With no connection, a small grey "Offline" sits under the camera cutout. Tapping the tab you're on goes to its top.

**Artists and choosing tabs.** An iPhone fits Home and three more tabs beside search. Tried on 22 December 2026: with a fifth, iOS moves it into a "More" tab and drops the search button. You choose the three in Settings, where a white tile is a tab you have. With three on, tapping a fourth bumps the white ones and lights up the heading, "Tabs (3 max)". Artists has no tab to start with. **Decided.** A list without a tab is a row on Home under Newly added, with the 20 you played last. Its name opens the whole list. A list with nothing in it has no tab, row or tile. **Decided.** **Built 22 December 2026.**

**Radio** is the Mac's, with the same songs and rules. A Radio button sits beside Play on an artist's page, and Start Radio is in the menu when you hold a song or a round photo. There's no screen for it. The songs are in the queue under "High Vis radio", with the same button for other songs and the same switch, and they aren't dimmed. Holding a song in the queue still picks it up to move it. **Built 22 December 2026,** after `../mockups/iphone/artists.html`.

- With no connection, a radio only picks songs that are downloaded: the artist's own first in turn, then the closest by genre, then anything else that's here. If the connection goes while one is on, the songs that can't play leave the queue and downloaded ones take their place.
- **Downloaded radios.** Tap the arrow at the end of an artist's Radio button, or hold their round photo and choose Download Radio. A ring fills around the arrow as songs arrive, and it turns solid white once they're all here. Tapping it then offers Get New Songs and Remove Download. With no connection the arrow is there only for a radio that's downloaded. (`../mockups/iphone/split.html`) It picks 50 songs by the radio's usual rules, and they join the Downloaded row on Home as a round photo that says "Radio, 50 songs". Tapping it plays them, starting from a different one of the artist's songs each time, and then the radio carries on. Holding it offers Play, Get New Songs and Remove Download. **Built 22 December 2026,** after `../mockups/iphone/downloaded.html`.
- Get New Songs keeps the old songs until all the new ones are here. When there's no space for both, each new song takes the place of an old one, so the radio is never empty. Stopping it goes back to the old ones, with any new ones that took a place.
- With no connection, the Radio button of an artist whose radio is downloaded plays that one.

**Sort and filter** are round buttons at the top of Albums, and beside "Albums" on an artist's page. A collection has only the filter. No list has a Play button at its top. Only an artist's page does, beside Radio. **Decided 22 December 2026.** Artists, Playlists and Collections sort by name, newly added or last played, and each remembers its own order.

- The filter's menu stays open while you choose, and its counts keep up. The button is white while a filter is on.
- Covers move to their new places, new ones grow in, and the count rolls.
- Albums remembers its order. Filters start clear each time.
- With nothing left, the page says "Nothing matches." with a Clear filters button.

**Room.** One record in its cover's colours. **Decided.**

- The cover sits centred with space around it, about two thirds of the width, so more songs show under it. Filling the width, and running edge to edge, were both tried. **Decided** 22 December 2026.
- The title, song numbers, time bar and controls share one left edge. The queue uses the same one.
- Scroll up and the cover shrinks into the top corner, and the title goes with it.
- The song, its times and the controls stay at the bottom, under your thumb.
- Opening a record doesn't play it. Tap Play or a song. Until then, the bottom shows one Play button, as on the Mac.
- The controls are plain, large symbols with no circle behind them, like Apple Music and the Mac. Previous and Next come out of Play when the music starts, and bounce when pressed. The time bar thickens while you drag it, and the song moves when you let go. **Decided** 22 December 2026.
- Swipe the cover sideways for the next record on the page you came from, without playing it. **Decided.**
- The cover glows in its own colours. Black parts give no light, and on a pale background the glow is weaker.
- Swipe down to close. There's no button: a small bar at the top shows it, and tapping that closes too, which is also what VoiceOver finds. The cover goes back to its place in the grid. **Decided** 22 December 2026, after a down arrow and a back button both looked out of place.
- A short pull or a quick flick is enough, from anywhere but the time bar. Once the songs are scrolled, pull from the cover and names at the top. This drag is our own: Apple's springs back unless you pull a long way.

**An artist's page.** The Mac's, laid out for a phone. Matt asked for it on 22 December 2026. Tap the artist's name in Room, or one of their covers on Home.

- All of their photo shows, across the whole screen, and melts into soft copies of itself above and below. **Decided** 22 December 2026. It ends at the logo, so the words sit on black. A photo comes before a wide picture. With neither, or when the picture can't be fetched, the top is shorter, in the colours of their newest album, with the name just under the back button. **Decided** 22 December 2026.
- Under the logo: where they're from, their genre, how many albums you have, two lines of bio and Play. Tap the bio to read all of it.
- Then the songs you've played most, their albums, newest first, and similar artists you have.
- The logo, facts, words and buttons are in the middle, as on the Mac. Songs, albums and similar artists start from the left. **Decided** on 22 December 2026, after first trying it all from the left.
- Scroll up and the logo shrinks and stays in the middle, level with the back button. Pull down and the picture grows.
- With four albums or more, you can sort and filter them. Play then plays the ones showing.

**Queue.** The button is at the bottom right of Room. The button is a black circle, and it is the queue: it grows until it fills the screen, with a rim of the room's colour around it, and takes the controls in without moving them. The close button is where the queue button was. The big cover flies to the playing song, and back again when you close. Swipe down and the shape follows your finger, then shrinks into the button. **Decided.** The playing song stays in view as you scroll. The list itself is the Mac's. Tap a song to play it, hold and drag to move it, swipe left to remove it. Holding a cover moves all of its songs. With nothing in it at all, it's a card across the bottom with room around the words, and Room stays in view above. **Decided** 22 December 2026. With nothing playing, adding to the queue doesn't start any sound: the small player appears with the song and a Play button.

**Search.** The round button gives solid black with the keyboard already up, and results as you type. **Decided.** A result's cover grows into Room, an artist opens their page, and a song plays. Holding one opens the same menu as a cover. The ✕ goes back to where you were.

**Holding a cover or a song** opens Play, Play Next, Add to Queue, Add to Playlist and Download. An open album's own cover can be held too. In the queue, holding a song lifts it: move it to drag it, or let go for its menu.

**Playlists** are the Mac's, in `app.md`. Choosing one to add to, naming one and deleting one are panels from the bottom. Messages are at the top, or just above the player while you edit a playlist's songs, so Done stays free.

**Opening an artist** from a round photo, or from their name in Room, is a fade, as on the Mac. The page you're on fades out where it is, their picture fades in, soft at first, and the words come just after. From Room, Room itself fades away over their page. Going back is a plain fade, and swiping back is Apple's slide, which follows your finger. **Decided** 22 December 2026, after trying the round photo growing into the picture. A pile of covers still grows open. Without a photo, the page starts with the colours of the artist's newest album, never black.

**Settings** opens from a round button at the top of Home. It rises from the bottom as a sheet as tall as what's in it. **Built 22 December 2026,** after the Mac's. **Made tidier on 23 December 2026:** the list of libraries had taken it over, so it's now one row. The list opens under it, on the same page, since 24 December 2026.

- The first page has the library in use with its covers, then "Downloads and data", the tabs as one row of four small tiles, "Show" with a switch for popular songs, and your email address with "Sign out". It always opens here.
- "Downloads and data" has Offline, the switches for smaller songs and for downloading on mobile data, and how much is downloaded, with "Remove all".
- The library row opens the list, which slides in from the right while the sheet changes height with it. The back button or a swipe to the right goes back. With Reduce Motion the pages fade.
- The list has every server with music and its libraries, and opens showing the one in use. Choosing another gets it ready while the old one stays, then the music stops and the sheet makes way for the new Home. Back on the first page, the row says which one is on its way.
- Signing out asks once, then goes back to the welcome.
- Signing out removes every download. Changing library keeps them.
- Each library has a small stack of its own covers beside it, and the one in use has a tick. While a library is fetched for the first time its row grows, and covers drop onto the stack as they arrive.
- Then the stack lifts out of Settings, the sheet drops away, and the covers are dealt into Home. A touch finishes it early. With Reduce Motion the page only fades.
- Home's title is the library's name.
- Downloads belong to one library, because servers reuse the same album numbers.

**The welcome and your first library.** **Built 24 December 2026,** with the pages, words and wall in `app.md`. What's different here:

- The light on the name and the record stays still. The record's shine turns a little by itself.
- Plex's page slides up over the welcome inside Monorail, and closes by itself once you've signed in. Closing it, or swiping it down, goes back to the welcome.
- A tap skips the wait.
- The first list is the one in Settings, without a tick or a row that grows.
- Until a library is open, Siri finds nothing, and the widgets and Spotlight stay empty, as when you're signed out.
- With large text the words push the buttons down, then the page scrolls.

Checked in the simulator with pretend servers. How smooth the wall is, VoiceOver and Plex's real page still need trying on a phone.

## Movements

The rule stays: things turn into other things. The springs in `app.md` carry over.

| Movement | Who makes it |
|---|---|
| A cover, or the small one in the bar, growing into Room and back | Apple's zoom, lined up on the cover. It follows your finger on the way out. |
| The bar shrinking, and the playing record joining it | Apple |
| The search button opening into search | Apple |
| The room's colours changing with the record | Us, as on the Mac |
| The cover shrinking into the corner as the songs come up | Us, tied to your scrolling |
| The queue growing from its button, and the cover flying to the playing song | Us |
| The download button filling, with a tick when it's done | Us |
| Each cover blending into the one that takes its place when you sort. The old one stays solid until it's hidden, so the page never darkens | Us, as on the Mac |
| Covers finding new places when you filter, and the grid following a pinch | Us, as on the Mac |
| Colour leaving the covers that can't play when the connection goes, and coming back | Us |
| Page titles when you change tab | The letters both names share travel, and the count rolls, as on the Mac |

A light tap you can feel marks adding to the queue, picking up a song to move it, and a swipe reaching the next record. With Reduce Motion on, movement becomes a short fade.

## Downloads

- They need a Plex Pass, on the account or its Plex Home, and a server that lets the account download. Without one the buttons and menu items aren't there. What's already on the phone still plays and can be removed.
- Which songs are needed, and which files can go, is the engine's to say (`engine/src/keep.rs`). The app only fetches and deletes.
- A "Download" button on the artist's line in Room downloads the album or playlist. It fills from left to right and counts "6 of 14", and then stays full and says "Downloaded", with a tick for a moment as it finishes. Scrolled, only its arrow shows, on solid white. At first it shrank to a tick, which didn't say enough. **Decided 22 December 2026,** from `mockups/iphone/download.html`. It replaces the round arrow and the cover that went grey.
- Each song's number is a small spinner while it downloads, and its row lights up when it lands. In a playlist the spinner is on the song's cover. At the end a ring of light spreads from the button and a shine crosses the cover, which keeps its colour throughout.
- Scrolled up, the button is a small circle at the right, where the names end.
- Tapping it while it downloads offers "Stop Downloading", and tapping "Downloaded" offers "Remove Download". Holding a cover offers the same.
- **A single song** downloads by holding it, in an album, a playlist, search or an artist's popular songs, and choosing "Download". Its number is the same small spinner, and its row lights up when it lands. Holding it again offers "Remove Download".
- **Downloaded** is a row on Home whenever there's something in it, under Pick up again. The word is said once, with the arrow beside it, so nothing in the row repeats it. A cover is dimmed from the top and clears as its songs arrive, with "6 of 14" or "Waiting for Wi-Fi" under it. Songs comes first, then albums and playlists, newest first. **Built 22 December 2026,** after `../mockups/iphone/downloaded.html`. Artist radios are in it too.
- **Songs** holds what was downloaded one song at a time, newest first. Tapping one plays it, then the ones after it. A song moves out when its album or playlist is downloaded too. The page closes when its last song is removed.
- A small filled arrow by a song's length means it's on the phone. It shows only when the album or playlist as a whole isn't downloaded, because then the button already says so. Search and an artist's most played always show it.
- With some songs downloaded, the album's button still says "Download" and fetches only the rest. Removing a downloaded album also removes the songs picked from it. Removing a playlist leaves them. A song that came with an album or a playlist has no "Remove Download" of its own.
- With nothing it may use, it says "Waiting for Wi-Fi". When a song can't be fetched, it says "Try again".
- Original files. **Decided.** They're exact copies from the server.
- Downloading carries on in the background. If the address changes on the way, such as when you leave home, it starts again at the new one.
- A playlist that changes in Plex gets its new songs the next time the app is open on Wi-Fi.
- Downloads only use Wi-Fi, unless you turn on "Download on mobile data" in Settings. The app doesn't ask each time.
- They're left out of iCloud backup, because they can be fetched again.
- With no connection, only what's on the phone shows, on every tab, on artist pages and in search. The rest comes back with the connection. Newly added goes from Home, and Downloaded stays. In an album that's only partly downloaded, the missing songs are dimmed. **Changed 22 December 2026:** at first, everything stayed in place and was dimmed.
- **Offline,** a switch in Settings, acts as if there's no connection. Nothing streams, not even a song that had already loaded to play next, and downloads wait, including any on their way. A streamed song that's playing when you turn it on carries on. It stays on until you turn it off. **Built 22 December 2026.**
- When the queue runs out with no connection, downloaded songs of a similar genre follow. **Decided.**

## Streaming

- On Wi-Fi, the original file. On mobile data, a 320 kbps version made by the server, with a switch to turn that off. **Decided.** Songs that are already that small are sent as they are.
- A downloaded song always plays from the phone.
- You can't jump around freely in a song the server is converting, so it's sent again from the new place, unless that part is already here. The Mac app already does this for Sonos.

**When the connection is weak or drops,** on the iPhone and Android:

- The song that's playing comes first. The next one waits until this one is all here, is a minute ahead, or has 5 seconds left.
- Downloads wait while the song has little in hand, and so do covers nobody is looking at. A cover on screen waits up to 8 seconds, and then they come one at a time. A good connection never gets that far. The engine decides (`engine/src/line.rs`), on the Mac too.
- A song that breaks off carries on where it stopped once the connection is back. It never starts over, and the queue stays as it is.
- The engine fetches a song the server is converting, and the player reads it from a file as it grows (`engine/src/feed.rs`). Neither system's player can pick one of these up again after a break.
- A song begun on Wi-Fi changes to the smaller version if it runs dry on mobile data.
- After 15 seconds of silence with no connection, a downloaded song plays if there's one to go to. After 2 minutes of silence the music pauses, so it doesn't start by surprise much later.
- If the server won't convert a song, the original plays.

## Listening shared with the Mac

Both apps tell the Plex server what you've played, so Pick up again matches on each. **Decided.** This also adds to play counts, history and smart playlists in Plex.

- Today neither app does this. The engine keeps it in a file on that device (`heard.json`).
- Plays without a connection are kept and sent later, with the time they happened if Plex accepts one.
- The Mac app needs a small change, which belongs to the Mac session.
- What's playing shows on the server's dashboard as "iPhone", the same as from the Mac. Stopping it there pauses the phone. Closing Monorail takes it off. Closing doesn't use the Mac's `player.quit()`, which also lets go of a paused speaker, because the Lock Screen's buttons still need that one.
- Paused and out of sight, iOS puts Monorail to sleep, so the server takes it off the dashboard in its own time.
- Songs played without a connection count once each when it's back, at the time they were played. Checked with the stand-in server switched off. Matt has the dashboard working from their iPhone.

## What's shared

**The Rust engine, as it is.** Checked on 22 December 2026: it builds for iPhone and the simulator with no changes, a small program links against it for the phone, and all 17 of its tests pass in an iPhone 17 Pro simulator on iOS 27.0. It hasn't run on a real phone. The app calls it exactly as the Mac does: `tt_open` with a folder, then `tt_call` with JSON in and out.

What the engine needs added or changed:

| Change | Why |
|---|---|
| Sign-in names macOS as the device | It's written into the address |
| Each song's size and format | To show download sizes, and to know what's worth converting |
| A converted stream for the phone | Today's is made only for Sonos |
| Telling Plex about plays | Shared Home |
| Similar songs from a given set | For playing without a connection |
| Being told where speakers are | Sonos, see below |

**Swift files**

| | Files |
|---|---|
| Shared | Everything in `mac/Sources/tinytunes/Shared`. Changes only the phone needs are behind `#if os(iOS)`. |
| Redone for touch | `Pages`, `Tiles`, `Stage`, `Queue`, `Room`, `Bar`, `Search`, `Title`, `Window`, `main` |
| Redone with Sonos | `Speakers`: its logic is shared, its list isn't |

**How the app is made.** The grids, tab bar and zoom use UIKit, with SwiftUI for words, buttons and glass. That's the Mac's split again, for two reasons: SwiftUI alone dropped about a quarter of frames there, and lining the zoom up on the cover is an option we only found in UIKit.

## Sonos

**Built 22 December 2026.** Only checked with pretend speakers, in the simulator. Not tried yet on a real speaker from a real phone.

- **Finding speakers.** The app looks with Bonjour, on Wi-Fi only, and hands the addresses to the engine. Every speaker says its own address there. The engine asking the whole network itself would need a permission that Apple [refused another developer](https://developer.apple.com/forums/thread/838025). iPhone asks once whether Monorail may use the home network.
- **The button.** Once there are speakers, the AirPlay button in Room becomes a speaker. It opens the same list as on the Mac: This iPhone, then each room. The row is the volume, plus adds a room and minus takes it out. AirPlay moved to the end of This iPhone's row. While a room plays, the button is filled and the room's name is between the times.
- **When something goes wrong,** the list opens on any screen to say what, and stays until you close it. The song is back on the iPhone, paused.
- **Locked, or in another app.** iOS puts the app to sleep, and the speaker plays on from its own list, which has up to 200 songs. Back in the app, it finds out where the speaker is.
- **Lock Screen.** Apple's own controls only work for sound from the phone, so while a room plays there's a card (a Live Activity) with the cover, song, room, pause and next. It's in the Dynamic Island too. A button wakes the app, which asks the speaker what it's on before doing anything.
- **What the card can't do.** Nobody tells it when the speaker goes on to the next song while the app sleeps. Once the song's time is up it shows the album instead, until a button is pressed or the app is opened. Paused, the card goes ten minutes after you leave the app, and its Play button works until then. If the music stops some other way, such as from the Sonos app, the card stays until Monorail is opened or iOS takes it away, after eight hours. Its cover is small, because everything in the card has to fit in 4 KB.
- **Closed completely:** a button on the card still opens the app out of sight and reaches the pretend speaker.
- **Asked twice:** iOS asks on the card whether to allow Live Activities the first time, and once more the next.
- **The simulator** doesn't draw the buttons on Apple's own player on the Lock Screen, but they're there and work.
- **Not known:** whether all this holds on a real, locked phone, and how long the temporary key lasts.

## Picking up again

The large album on Home shows a pause sign, the time you stopped at and the song. Playing it carries on from that second. The time is saved when you pause, every ten seconds, and when something else starts. In a song's last ten seconds it counts as finished.

## Siri

**Built 22 December 2026.** Matt has it working by voice on their iPhone. The simulator has no Siri to talk to, so changes here need trying on the phone.

- Siri hands over the words and Monorail's own search finds the match, so any name in the library works. It understands artists, albums, songs, playlists, "radio", "by", and "play next" or "add to queue".
- It answers both of Apple's ways of asking: the standard one every music app has (`INPlayMediaIntent`), and the newer one in iOS 27. The first build only had the newer one, and on the iPhone Siri said Monorail didn't support "Play Mogwai radio in Monorail". Adding the standard one fixed it.
- Monorail asks once whether Siri may be used. The standard way doesn't work without that.
- No names are handed to iOS to learn. "Play Monorail" is the only fixed phrase, and the only one in the Shortcuts app. It carries on with what's paused, or with the first album on Home, at the song it was left at.
- Without a connection it plays what's downloaded.
- Monorail doesn't shuffle, so asking Siri to shuffle plays in order.

## Widgets

**Built 22 December 2026**, from `mockups/iphone/widgets.html`. Matt picked both looks, and has them working on their iPhone.

- **Last Played** has the last album on its own colours, small or wide. The wide one adds the song it was left at.
- **Covers** has the last album as a full cover, or the last three side by side.
- The play button works in place, and with Monorail closed. A tap anywhere else opens that album.
- **Lock Screen:** the last album, which opens it. iOS opens the app for any tap on a Lock Screen widget, so the round play button from the mockup is a control instead. Controls go in the Lock Screen's bottom corners, in Control Center or on the Action button, and play without opening anything.
- The app writes what they show to a folder it shares with them, whenever the music or Home changes. Nothing is fetched by the widgets.
- If iOS stops Monorail while it plays, the widgets show pause until it runs again.

## Spotlight

**Built 23 December 2026.** Searching from the Home Screen finds artists, albums, playlists and collections, with their pictures, and opens them in Monorail.

- "Search in App" carries the words into Monorail's own search, which also has songs. Songs aren't in Spotlight itself, because more than 10,000 of them would crowd out the albums.
- iOS decides where Monorail sits among the results. For a well-known name, the web and Apple's own results can come first.
- iOS is told about the library a few seconds after Monorail opens, and after that only about what changed. Signing out, or changing library, clears it.
- Photos of artists come over Wi-Fi only. Until then their newest album stands in.
- Typed over an earlier search in Spotlight, "Search in App" can hand over the earlier words. That's iOS: in the simulator it was all it sent.

## Accessibility

- **Larger text:** everything follows the iPhone's text size, up to about twice as large. At the largest sizes covers sit two across, names get two lines, and song lengths make way. Round buttons keep their size, and holding one shows it larger.
- **VoiceOver:** everything has a name, and pages are read from the top. In the queue, actions move a song up or down or take it out. On an album's name, actions go to the next or previous album.
- **Reduce Motion:** screens fade instead of growing out of a cover, and nothing flies, springs or shines.
- **Touch:** a light tap when music starts, stops or skips, and when something lands. A softer one when Room or the queue opens or closes. A small tick for each place a song moves, and where letting go would remove it.

## What was checked

Confirmed in Apple's documentation or the iOS 27.1 SDK:

- **Playing while locked:** needs the `playback` audio category and the audio background mode. No permission from Apple.
- **Lock Screen:** the same Now Playing code as the Mac, plus a command for the scrubber.
- **Home network:** iOS asks once, the first time. If it's refused, home addresses and speakers can't be reached, so the server is reached at its outside address. The rule covers the Rust engine too.
- **Multicast** needs Apple's permission. Looking for one named Bonjour service isn't on Apple's list of things that do.
- **Tab bar with an attached player, shrinking on scroll, and the zoom** are all there. The attached player is iOS 26, and the zoom iOS 18.
- **Downloads** can carry on while the app is paused, and can be left out of backups.
- **Signing:** a free account's apps stop after 7 days.

A very large library, on 22 December 2026, in the simulator with a pretend server on the same Mac: 14,520 albums and 168,000 songs took about 20 seconds to open the first time and well under a second after that. The app used up to 460 MB. Sorting and search kept up.

Not confirmed:

- That a paid account's app lasts a year. That comes from [Expo](https://expo.dev/blog/apple-developer-program-explained-free-vs-paid), not from an Apple page we could read.
- That a Live Activity's buttons can reach a speaker every time while the phone is locked. Apple says they start the app without opening it, but we haven't tried the network part.
- Anything on a real iPhone.

## Order

1. **Mockups** of Home, Albums, Room at rest and scrolled, the queue, search, a download in progress, no connection, and the Lock Screen, with real covers at iPhone size. Then the main movements. Matt approves these before any app code. **Approved 22 December 2026**, in `../mockups/iphone/index.html`.
2. **Split the shared Swift** out of the Mac app, in the Mac session. The Mac app must behave the same. **Done 22 December 2026:** both apps build from `mac/Sources/tinytunes/Shared`, and both tell Plex what's been played.
3. **A bare app on Matt's phone:** sign in, load the library, play a record with the phone locked. This settles the riskiest unknowns early. **Built 22 December 2026** and run on Matt's phone the same day: signing in, the library, playing while locked and the Lock Screen controls all work.
4. **Tabs and Room,** with the zoom on the cover. Measured on the phone against the Mac's targets. **Built 22 December 2026,** not yet measured on the phone.
5. **The queue and similar songs.** **Built 22 December.** The artist's page followed the same day, to match the Mac.
6. **Search, sort and filters,** on the tabs and on an artist's page. **Built 22 December 2026.**
7. **Mobile data quality, downloads and no connection.** Settings came first, with changing library and signing out. **Built 22 December 2026.** Not yet tried away from home on a real mobile connection.
8. **Shared listening,** on both apps.
9. **Reduce Motion, VoiceOver, larger text and touch feedback.** That's the first version. **Built 22 December 2026.** Touch feedback can only be felt on the phone.
10. **Sonos.** **Built 22 December 2026,** checked only with pretend speakers.

## Open risks

- **The zoom may not match the Mac's.** Apple's grows a whole page out of the cover. Lined up on the cover it should look right, but swiping to another record and then closing has to land on the new cover. If it doesn't feel right, we build our own, as on the Mac.
- **Swipes can clash.** Down closes Room, scrolls the songs and closes the queue. Sideways changes the record, and from the left edge goes back. The mockups should settle this.
- **The gap between songs with the phone locked.** If nothing is ready in time, iOS could pause the app there. The next song is loaded ahead when the connection allows it. In the simulator, music came back by itself after 20 seconds with no signal in the background. That still needs trying on a real phone, locked.
- **The key for streaming** goes to Apple's player through an option that isn't in Apple's public headers. It works on the Mac today. If it stops, the app has to fetch the sound itself.
- **Converted songs** from Matt's real server haven't been tried, on Mac or iPhone.
- **Smoothness on a real phone.** The playback log counts late frames when Room or the queue opens, so using the app measures it.
- **Speed.** Colours should take under 5 ms a cover on iPhone, which hasn't been measured. The first launch prepares nearly 1,000 covers. Away from Wi-Fi it only gets the ones on Home and those you scroll to.
- **Signing in** must show Plex's page inside the app. Sending you to Safari would pause Monorail while it waits for the answer.
