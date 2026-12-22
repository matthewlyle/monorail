# tinytunes for iPhone

The plan is in [docs/iphone.md](../docs/iphone.md), and the approved look is in [mockups/iphone](../mockups/iphone/index.html).

This is the bare app from step 3: sign in, load the library, play a record with the phone locked. Its screens are plain on purpose.

Open `tinytunes.xcodeproj` and run it. Xcode builds the Rust engine first, with `engine.sh`. It signs with Matt's personal team.

- `Phone.swift` stands in for the shared half of the Mac's `Model`, and `Sound.swift` for its `Player`. Both go once those are split out of the Mac app.
- `Engine.swift` and `Account.swift` are the Mac app's own files.
- To try it without a real account, start `tools/fake_plex.py` and launch in a simulator with `SIMCTL_CHILD_TINYTUNES_TEST_SERVER=http://127.0.0.1:32499`.
- The log has timings and error codes only: subsystem `com.matthewlyle.tinytunes`. It says when each song started, and whether the app was in the background.
- The simulator doesn't draw the Lock Screen player, so check that on a phone.
