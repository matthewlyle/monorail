# What each app has

The rule is in `../CLAUDE.md`: a change is for every platform, and this table changes in the same commit.

- **Yes:** built and checked.
- **Untested:** built, and what nobody has checked.
- **To do:** wanted there, not built.
- **Later:** Matt put it off.
- **No:** it doesn't belong there, and why.
- **Ask:** missing, and Matt hasn't decided.

Android has only been checked in a simulator with a pretend server, by the session that built it, on 24 December 2026. None of it has run on a real phone.

| Feature | Mac | iPhone | Android |
|---|---|---|---|
| **Your library** | | | |
| Signing in on Plex's own page | Yes | Yes | Yes |
| The welcome: the name over a record, choosing the first library, its wall of albums becoming Home | Yes | Untested: how smooth it is on a real phone | Untested: how smooth it is on a real phone |
| No music libraries, or Plex or a server that can't be reached | Yes | Yes | Yes |
| Home, Albums, Artists, Playlists, Collections | Yes | Yes | Yes |
| Choosing which tabs show | Yes | Yes | Yes |
| Settings opens on one row for the library, and the list opens under it | Yes | Yes | Yes |
| Changing library, with the covers dealt out | Yes | Yes | Yes |
| A thin line that fills while a library is fetched | Yes | Yes | Yes |
| Search | Yes | Yes | Yes |
| Sorting | Yes | Yes | Yes |
| A scrollbar you can drag on every page | Yes | Yes | Yes |
| Covers blend in place when sorting | Yes | Yes | Yes |
| Singles and EPs always show, with no switch to hide them | Yes | Yes | Yes |
| Filtering albums | Yes | Yes | Yes |
| Liking songs, and Liked Songs first in Playlists | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| Adding songs, albums and queued songs to a playlist, with Undo | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| Making a playlist: the first one, the New Playlist tile, Save as Playlist, and the moment it's made | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| Renaming, deleting, reordering and removing songs in your own playlists | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| Updating itself, for friends | Untested: from GitHub | No: Apple only allows it through the App Store or TestFlight | Untested: from GitHub, and on a real phone |
| Artist pages | Yes | Yes | Yes |
| Artist pages in the middle, not from the left | Yes | Yes | Yes |
| Popular songs on an artist's page, with a switch in Settings | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| The day an album came out, after its songs | Untested: against a real Plex server | Untested: against a real Plex server | Untested: against a real Plex server |
| **Playing** | | | |
| Room, in the album's colours | Yes | Yes | Yes |
| The queue | Yes | Yes | Yes |
| Similar songs when the queue ends | Yes | Yes | Yes |
| Radio | Yes | Yes | Yes |
| Picking up a song where it stopped | Yes | Yes | Yes |
| Pulling the playing song down out of the bar to stop, with Undo | Yes | Yes | Yes |
| Sonos, one room or several | Yes | Yes | Later |
| AirPlay | Later | Yes | No: Android has its own list of outputs |
| **Plex** | | | |
| Plays count in Plex | Yes | Yes | Yes |
| Shows on the server's dashboard while it plays | Yes | Yes | Yes |
| **Away from home** | | | |
| Downloads, downloaded radios and Offline | Untested: against a real Plex server | Yes | Yes |
| Only with a Plex Pass: new downloads, and Plex's own matching for similar songs and radio | Untested: against a real account without one | Untested: against a real account without one | Untested: against a real account without one |
| Smaller songs on mobile data | No: a Mac has no mobile data | Yes | Yes |
| Music carries on where it was after a weak or broken connection | Untested: on a real connection | Untested: on a real phone and mobile connection | Untested: on a real phone and mobile connection |
| The song goes first: downloads and covers wait while it has little in hand | Untested: with a bad connection | Untested: on a real phone and mobile connection | Untested: on a real phone and mobile connection |
| Covers you haven't scrolled to wait for Wi-Fi | No: a Mac has no mobile data | Untested: on a real mobile connection | Untested: on a real mobile connection |
| A playback log to share, in Settings | Untested: sharing it | Yes | Yes |
| Late frames in that log | Ask | Untested: on a real phone | Untested: on a real phone |
| **The system** | | | |
| The system's own player controls | Yes | Yes | Yes |
| Home Screen and Lock Screen widgets | Ask | Yes | Later |
| Siri, or asking out loud | Ask | Yes | Ask |
| Finding your library from the system's own search | Ask | Yes | Ask |
| Keyboard shortcuts | Yes | No: no keyboard | No: no keyboard |
| Less movement, when the system asks for it | Yes | Yes | Yes |
| Screen reader | Untested: nobody has listened to it | Yes | Untested: nobody has listened to it |
| Larger text | Ask | Yes | Yes |
| In the car | No: a Mac isn't in the car | Later | Later |
| Tablets | No: a Mac isn't a tablet | Later | Later |
