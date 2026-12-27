# Where everything is

Paths are from the top of the repo.

- `engine/`: the shared Rust engine.
- `mac/`: the Mac app. `mac/build.sh run` builds and opens it.
- `ios/`: the iPhone app.
- `android/`: the Android app. Build it with `./gradlew assembleRelease` and copy the result to `android/Monorail.apk`, which `android/try.sh` opens in a pretend Pixel.
- `words.txt`: every word in the apps. `tools/words.py` turns it into the code each app reads.
- `docs/platforms.md`: which app has which feature. `CLAUDE.md` has the rule that keeps them in step.
- `docs/`: this file, what the app does (`app.md`), how its colours work (`colour.md`), and the plans for iPhone (`iphone.md`) and Android (`android.md`).
- `mockups/`, which the docs mention, isn't here, because the mockups are full of real album covers.
- `tools/fake_plex.py`: a stand-in Plex server for tests.
- `tools/bad_line.py`: puts a slow, silent or broken connection between an app and that server. The top of the file says how.
- `tools/bad_walk.py`: takes the iPhone or Android app on walks with a bad connection, and fails if there's too much silence. It goes by the app's own playback log. The top of the file says how.
- `tools/check.sh`: run before committing. It builds every app, tests the engine and checks the table.
- `tools/release.sh`: makes a version for other people. `--publish` puts it on GitHub, where everyone's app finds it.
- `tools/check_shared.sh`: checks that the files the Mac and iPhone apps share still compile for iPhone.

To time every movement without a Plex account, start the stand-in server, then run the app with `TINYTUNES_TEST_SERVER`, `TINYTUNES_FOLDER` and `TINYTUNES_BENCH=<folder for pictures>` set. `TINYTUNES_SLOW=8` slows everything down. `TINYTUNES_PART` picks a single check: `launch` (how long opening takes, and the memory), `pages`, `slow`, `clicks`, `fast`, `scroll`, `queue`, `qslow`, `qtime`, `title`, `titlecheck`, `tabspeed`, `stack`, `press`, `plays`, `downloads` or `downloads-by-hand` (run that one twice: the second run finishes what the first one quit in the middle of). `TINYTUNES_SCENES=none` leaves the pictures out of `downloads`, so its times are right. `PORT` moves the stand-in server off 32499. `TINYTUNES_CALM=1` behaves as if Reduce Motion were on. `TINYTUNES_QUIET=1` keeps the window behind everything else.
