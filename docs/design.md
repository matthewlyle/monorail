# How Monorail should look and feel

It covers the Mac, iPhone and Android apps. The website follows it too.

Read this before changing anything on screen. It holds what's true everywhere. What each screen does is in `app.md`, what differs on a phone is in `iphone.md` and `android.md`, and how a cover becomes a room's colours is in `colour.md`. **Decided** marks Matt's choices, so don't change those without asking.

## The idea

The covers are the design. Everything else is black, white and quiet until you open an album, and then the window becomes that album.

## Colour

- **Pages are always black.** Colour belongs to Room, so opening an album feels like walking into it. **Decided.**
- **White is the only highlight:** what's chosen, what's on, the main button, the ring that follows the keys. Never yellow.
- Colour comes from covers and never changes on its own, only when the album does.
- Quieter text is a dimmer version of the same colour, not a smaller size.

## Shape

- **Every cover has the same corners, 6 points,** wherever it is and while it moves.
- **Glass** is only for the bar and small floating controls. Never on covers, lists or the queue.
- The queue is a black shape, not a panel of glass. **Decided.**

## Type and icons

| | Mac and iPhone | Android |
|---|---|---|
| Typeface | SF Rounded. **Decided.** | Google Sans Flex at full roundness. **Decided.** |
| Icons | SF Symbols, filled. **Decided.** | Material Symbols, rounded and filled |

Numbers that change keep equal widths, so times don't jump.

## Motion

**Things turn into other things.** If something is on screen before and after, it moves. It doesn't fade out in one place and appear in another. A cover becomes Room's cover. A button becomes its menu. The play button becomes the controls. The full list is under Motion in `app.md`.

Before adding a movement, say what turns into what. If nothing does, a short fade is enough.

**Springs move things.** Short fades are for things that only appear, disappear or change brightness.

| Spring | Time | Bounce | For |
|---|---|---|---|
| Quick | 0.3 s | 0 | Going from one page or album to another |
| Smooth | 0.42 s | 0 | Closing things, covers finding new places |
| Lively | 0.34 s | 0.14 | The bar changing shape |
| Snappy | 0.46 s | 0.16 | Menus and the queue opening, things being added |

- **Large things don't bounce.** Small ones bounce a little. Only a moment, like a heart filling, bounces more.
- **Closing is calmer than opening:** a little quicker, with no bounce, back to exactly where it came from.
- **Anything can be interrupted.** It turns round from where it is and keeps its speed. One number from closed to open, moving everything together, makes that easy.
- **Fingers move things directly.** Letting go hands your speed to the spring.
- **Keys are instant** when they move a selection through covers.
- **Switching tabs is a quick fade.** Only the highlight slides, because tabs aren't places next to each other.
- **Things you press dip,** and come back if you slide off.
- **On the Mac, buttons brighten a little** under the pointer. Covers don't react.
- **With Reduce Motion on,** movement becomes a short fade. Nothing flies, springs or shines.

## Waiting

- No grey placeholder shapes. A cover holds its space in its own main colour, then fades in.
- Open the page at once with what's already here, and let the rest arrive.
- Say something only when a wait is long enough to wonder about.

## Moments

A few things are allowed to be a show: the welcome, a new library arriving, making a playlist, liking a song. They're rare, they use your own covers, and a click or a key skips the long ones. Everything you do many times a day stays quick.

## Words

- Say what's there or what to do. No marketing voice.
- "Album", never "record".
- Every word is in `words.txt`, so all three apps say the same thing.

## What each system decides

The look, the rules and the springs are shared. Menus, going back, touch feedback and the shape of the bar belong to the system, so each app feels at home where it is.
