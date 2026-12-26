# Monorail

It was called tinytunes until 24 December 2026. Hidden names still say so, and have to: the app ID, the Keychain entry, the app group, the settings and the folders. Changing one signs everyone out, or makes an update a second app. **Anything a person reads says Monorail.**

A music player for Matt's own Plex library, on Mac, iPhone and Android. `docs/code.md` says where everything is.

## Every change is for every platform

What Matt asks for is meant for the Mac, iPhone and Android apps, unless they name one or it makes no sense on another. An approved look or decision carries over too. Only what a hand or a system expects differs: menus, going back, icons, touch.

1. **Before starting,** read `docs/platforms.md`. It lists every feature and which apps have it.
2. **Put it in the engine** (`engine/`) when it isn't about looks, touch or the system: rules, order, words sent to Plex, anything all three must agree on. The Mac and iPhone also share `mac/Sources/tinytunes/Shared`. Never fix a shared rule in one app only.
   The queue, similar songs, radio, sorting, filters and which files a phone keeps are all decided in the engine (`desk.rs`, `similar.rs`, `radio.rs`, `lists.rs`, `keep.rs`). Playing sound and fetching downloads stay with each app.
   **Plex Pass features need a Plex Pass.** Plex asks this of other people's apps. Anything Plex sells with it (downloads, its analysis of how music sounds) goes through `perks` in the engine, or `mayDownload` in an app.
3. **Build it on every platform in the same piece of work.** If one can't be done now, mark it `To do`. If another session has that app's files open, send it a message and still mark it `To do`: a message isn't a feature.
4. **Update `docs/platforms.md` in the same commit.** `Yes` means built and checked, and `Untested` says what wasn't. Never write `No` or `Later` for Matt: those are their decisions. Until they've decided, it's `Ask`.
5. **Run `tools/check.sh` before committing.** It builds every app here and tests the engine.
6. **End the reply** with one line per platform: changed and checked, changed but not checked, to do, or not affected.

## Working here

- **If `mockups/next.md` is here, read it first:** what's still open, and how to run the checks. It's only on Matt's Mac.
- **Before changing anything on screen, read `docs/design.md`:** how every app, and the website, should look, move and read.
- `docs/app.md` is what the apps do, and the Mac's details. `docs/iphone.md` and `docs/android.md` hold only what differs. **Decided** marks Matt's choices, so don't change those without asking.
- Commit only when Matt asks. Push only when they ask for that too: the repo is public.
- Check against `tools/fake_plex.py` and `tools/fake_sonos.py`, never Matt's account, server or speakers.
- Never print or commit `fanart-key.txt`, tokens or server addresses.
- Never quit a copy of Monorail that Matt has open.
- Every word someone reads or hears is in `words.txt`. Add or change it there, run `python3 tools/words.py`, and use it as `Say.name`. The top of that script lists the few that can't be.
- Users read "album", never "record".
- Comments say only what someone would break something without knowing: a limit, a quirk, a trap. Not what the code does, and no history.
