# tinytunes

A music player for your own Plex library. Mac first.

- `engine/`: the shared Rust engine.
- `mac/`: the Mac app. `mac/build.sh run` builds and opens it.
- `android/`: the Android app. `android/try.sh` opens `android/tinytunes.apk` in a pretend Pixel.
- `docs/`: what the app does (`app.md`), how its colours work (`colour.md`), and the plans for iPhone (`iphone.md`) and Android (`android.md`).
- `mockups/`: the approved mockup, and one for filters.
- `tools/fake_plex.py`: a stand-in Plex server for tests.
- `tools/check_shared.sh`: checks that the files the Mac and iPhone apps share still compile for iPhone.

To time every movement without a Plex account, start the stand-in server, then run the app with `TINYTUNES_TEST_SERVER`, `TINYTUNES_FOLDER` and `TINYTUNES_BENCH=<folder for pictures>` set. `TINYTUNES_SLOW=8` slows everything down. `TINYTUNES_PART` picks a single check: `pages`, `slow`, `clicks`, `fast`, `scroll`, `queue`, `qslow`, `qtime`, `title`, `titlecheck`, `tabspeed`, `stack`, `press` or `plays`. `PORT` moves the stand-in server off 32499. `TINYTUNES_CALM=1` behaves as if Reduce Motion were on. `TINYTUNES_QUIET=1` keeps the window behind everything else.
