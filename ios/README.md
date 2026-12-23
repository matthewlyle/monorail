# tinytunes for iPhone

The plan is in [docs/iphone.md](../docs/iphone.md), and the approved look is in [mockups/iphone](../mockups/iphone/index.html).

Built so far: signing in, the four tabs, the small player, Room, the queue, similar records and artist pages. Search, sorting, downloads and settings come next.

Open `tinytunes.xcodeproj` and run it. Xcode builds the Rust engine first, with `engine.sh`. It signs with Matt's personal team.

- The music code is the Mac app's, in `../mac/Sources/tinytunes/Shared`. A change there changes both apps.
- `App` opens the window, `Model` holds what only the phone does, `Tabs` and `Page` are the tabs and grids, `Room` and `Controls` are an open record, `Queue` is the queue, `ArtistPage` is an artist's page, and `Title` is the letters that travel when you change tab.
- To try it without a real account, start `tools/fake_plex.py` and launch in a simulator with `SIMCTL_CHILD_TINYTUNES_TEST_SERVER=http://127.0.0.1:32499`.
- The log has timings and error codes only: subsystem `com.matthewlyle.tinytunes`. It counts late frames each time Room opens, closes or changes record, and each time the queue opens or closes.
- To test songs changing while locked, give `fake_plex.py` a short silent song.
