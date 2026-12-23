# tinytunes for Android

Status: agreed by Matt, 22 December 2026, who asked for it to be built the same night, before any mockups. **Built 23 December 2026,** everything but Sonos. Not yet tried on a real phone, on a real Plex account, or by ear.

**Decided** marks Matt's choices. Everything else is a proposal. Anything not mentioned works as on the iPhone (`iphone.md`).

## In short

- It's the iPhone app's twin: the same Room, black pages, covers, springs and words. The bar, menus, going back, typeface, icons and touch feedback become Android's.
- It uses the same Rust engine. The queue and radio rules move into it, so there's one set of rules.
- It's drawn with Jetpack Compose, Android's own modern way to build screens. The cover growing into Room is our own movement, because Android's ready-made one doesn't yet reliably follow your finger.
- It needs Android 14 or newer, and is made for a recent Pixel first.
- The biggest gap: a simulator can't show whether it's smooth or how it feels to touch. A real Pixel is needed early, even if only borrowed.

## What the first version is

| In the first version | Straight after | Later |
|---|---|---|
| Tabs, Room, the queue, similar songs, radio, artist pages, search, sort and filters | Sonos. **Decided.** | Widget |
| Downloads, downloaded radios, Offline, smaller songs on mobile data | | Android Auto |
| Playing while locked, headphones and Bluetooth, the system's player | | A layout for tablets and open foldables |
| Larger text, TalkBack (Android's screen reader) and Remove animations | | Cast |

- For Matt and a few friends. **Decided.** They get a file to install, not a store page.
- A recent Pixel first. Other phones get support when a tester needs it. **Decided.**
- Upright only on phones. Lyrics are left out, as elsewhere. Android's player joins songs without a gap by itself.

## What stays and what becomes Android's

**The rule:** what makes it tinytunes stays. What your hand already knows from other apps is Android's.

| Stays the same | Becomes Android's |
|---|---|
| Room, its colours and its glow | Going back, from either edge |
| Black pages, and covers with 6-point corners | The bar's material |
| Things turning into other things, and the springs | Menus and filters |
| Letters that travel between tab titles | Typeface and icons |
| The black queue growing out of its button | Touch feedback |
| Every word in the app, apart from "This iPhone" | Lock screen, notification and choosing headphones |

White is still the only highlight. Material You, which colours apps from your wallpaper, isn't used, because colour here comes from covers.

### Everywhere

- **Going back.** Android's back swipe works from both edges and shows where you're going before you let go. It closes the queue, then Room, then an open page, then goes Home, then leaves the app.
- **Typeface: Google Sans Flex, at full roundness. Decided.** It's the closest relative of SF Rounded and belongs on Android. It's free to include, and shipping it in the app means a Samsung looks the same as a Pixel. Numbers keep equal widths so times don't jump. 
- **Icons: Material Symbols, rounded and filled.** Also free to include. The weight is matched to the text.
- **Edges.** Pages run under the clock and the gesture line, as on the iPhone. Both turn dark or light with Room's colours.
- **Touch feedback.** The same moments as on the iPhone, using Android's named kinds: a tick for each place a song moves, a threshold when letting go would close or remove, and a confirm when something lands.
- **Press.** Covers and buttons shrink under your finger, as on the iPhone. No ripple: it would draw over the covers.
- **Text size.** Android goes up to twice as large. The iPhone app's large-text layouts carry over.
- **Remove animations,** Android's version of Reduce Motion, turns movement into short fades. Our own movements have to check for it themselves.

### Screen by screen

| Screen | Same as iPhone | Android's | Why |
|---|---|---|---|
| **Bar** | Floats. Home and up to three more, a round search button, the small player above. It shrinks as you scroll and takes the player in beside it. | Solid dark grey, not glass. **Decided.** The highlight is a pill behind the icon, and it slides between tabs. | Glass is Apple's look. A solid floating pill is what Google's newest apps use, and it costs nothing while scrolling. |
| **Home, Albums and the other lists** | Everything: rows, titles, counts, pinching for two to four across. | The edges stretch when you pull past the end. | Android's own habit. |
| **Room** | Layout, colours, glow, swiping to the next album, one Play button until it plays. | Back from the edge closes it too, with the cover following your finger to its place in the grid. The AirPlay button becomes Android's list of outputs. | Swiping down stays, because it's ours. Back is what an Android hand tries first. |
| **Queue** | The black shape, times, covers once per album, dragging, the switch and refresh. | Back shrinks it into its button. | |
| **Holding a cover** | The same choices. The cover lifts. | A menu in Material's shape grows out of the cover. The page behind dims but doesn't blur. | |
| **Sort** | The round button. Each cover blends into the one that takes its place, and the old one stays solid until it's hidden. Covers only move when you filter. **Decided.** | A Material menu grows from it. | |
| **Filters** | The same choices, with counts that keep up. | A sheet from the bottom, with choices as chips you tap. You can drag it away. | Filters in a bottom sheet are common on Android, and the covers stay in view above while they move. |
| **Artist's page** | Photo, logo, bio, Play and Radio, most played, albums. The logo, facts, bio and buttons are centred, as on the Mac and iPhone. Songs, albums and similar artists start from the left. **Decided.** The logo stays in the middle as it shrinks. | Back shows the page behind. | |
| **Search** | Black, keyboard already up, results as you type. | The field is at the top. The first back hides the keyboard, the second closes search. | Where Android apps have it. |
| **Settings** | Two pages. The first has one row for the library in use, then Downloads and data, the tabs, and the account. The row opens Library, the list of every library, and the sheet changes height with it. **Decided.** The covers are dealt into Home when you change library. | Material's sheet and switches, in white. Back goes from Library to the first page, then closes Settings, and the page follows your finger. The four tabs are side by side, two by two with larger text, and one to a row with the largest. | |
| **Welcome and signing in** | The speaker, then Plex's own page inside the app. | It's a Chrome tab, so a friend already signed in to Plex in Chrome stays signed in. The app comes back by itself when it's done. While it waits there's "Open Plex again", because the tab can be closed. | |
| **Choosing a library** | The same list as in Settings. | Going back while a library is being fetched is the same as "Choose another". | |
| **Getting it** | Covers come out of the speaker and land on Home. | Covers skip the spots where they'd hide the words, on small screens or with large text. Remove animations gives a still speaker and plain fades. | |
| **Nothing to play** | A grey speaker, why, and two buttons. | | |
| **Lock screen** | Cover, song, times, previous, play, next. | Android draws it, in its own colours from the cover. | There's no way to style it, and it's what people expect. |

**One clash to settle:** swiping from the edge is Back, so a drag on the time bar or a swipe on a song that starts right at the edge could close the page instead. The time bar can ask Android to leave its edges alone. The mockups keep the rest clear of the edge.

## The engine

**It can be used as it is, with a thin layer between it and the app.** That layer is a small Rust file which passes text in and out. Tools that write such layers exist, but they're heavy for three functions.

- It hasn't been built for Android yet. The one part in doubt is the encryption library it uses for https, which is made in C. Its makers say they build and test it for Android phones. This is the first thing to try.
- One version covers recent Pixels and the simulator on this Mac. Older 32-bit phones are left out.
- Calls wait for their answer, so the app makes them in the background, as the Apple apps do.

| Change in the engine | Why |
|---|---|
| Signing in names macOS as the device | It should name the device it's on. The iPhone says macOS today too. |
| The queue, similar songs and radio rules move in | See below |
| Sorting, filtering and their counts move in | The same |
| Room's soft colour picture is made there | So Room is the same colour on every device |

Finding speakers doesn't need a change: the engine already takes addresses from the app, because of the iPhone.

### The rules that move into Rust

`app.md` already says the queue rules move into Rust when Android starts. **Decided.** Today they're in Swift, in `mac/Sources/tinytunes/Shared/`:

| File | What happens |
|---|---|
| `Music` | Its queue, similar and radio rules go into the engine. Signing in, changing library and watching the network are rewritten in Kotlin. |
| `Lists`, `Filter` | Go into the engine |
| `Pictures` | The colour picture goes into the engine. The blurs are Android's own. |
| `Player` | Rewritten, because playing sound is each system's own. The rules for handing a song between speakers should go into the engine when Sonos is built. |
| `Speakers`, `Piles`, `Motion`, `Colours`, `Art`, `Account`, `Device`, `Types`, `Artist`, `Engine` | Rewritten in Kotlin. Mostly small. |

**How to do it without risk to the apps you use:** the new rules are added to the engine beside what's there, so the Mac and iPhone don't notice. Android uses them first. Each Apple app changes over later, in its own session, once they've proved themselves. Until then there are two copies of the rules, and a change to one has to be made in the other.

Names have to sort the same everywhere, and Apple's sorting is its own ("Album 2" before "Album 10", and accents). The Rust version is checked against the Swift one on a whole library.

## How it's drawn

**Jetpack Compose, with one Activity (Android's word for a window).**

- **Room's opening is ours.** One number, from closed to open, places the cover, the colours and the words. Your finger, the back swipe and the spring all move that same number, so it can turn around at any moment. Compose has a ready-made version, but its notes list problems with following and reversing the back swipe. The fixes are only in test versions today.
- The queue, the travelling letters and covers finding new places work the same way.
- **The risk:** Compose prepares every frame on the app's main thread. On the Mac, SwiftUI alone dropped about a quarter of its frames. So this is tested on a real phone before anything is built on it. If it isn't smooth enough, the grid and Room are drawn with Android's older Views, and Compose keeps the words, buttons and menus.
- **Fast screens.** Recent Pixels go up to 120 frames a second. Android raises the rate by itself for touch and movement, and ours can ask for it.
- **Colours.** The wash sweeping across Room is a small program on the graphics chip, blended in the same way as on Apple's.
- **Blur** is only for things that turn over or fade in softly: refresh, an artist's photo, title letters. Soft copies are made once and small, as on the iPhone. Nothing is blurred live under the bar.

**Android 14 or newer. Decided.** About 56% of all Android phones had it in October 2026, but nearly every Pixel or Samsung sold since late 2021 can. It gives one way to do downloads, all the touch feedback and all the drawing we need. Android 13 is possible if a friend needs it, and mostly means a second way to download. Android 12 or older would mean drawing Room's colours another way too.

The app says it's made for Android 16, not 17. It still runs on 17. Saying 17 means asking everyone for permission to use the home network, and stricter rules about sound in the background. Only the Play Store would make us, so it can wait.

## Playing

- **Media3,** Google's own player, does the sound, the notification, the lock screen and headphone buttons. It has two songs at a time: this one and the next. What comes next is always the engine's choice.
- It keeps playing while locked, as a service Android knows is playing music. It needs no permission for that, or for its notification.
- It pauses for calls and when headphones are pulled out. Both are switched off in Media3 until you ask for them.
- The key to the server goes in a header, never in an address. Media3 has a proper way to do that, unlike Apple's.
- After a restart, Android's own player can offer the last album again.
- **Apple Lossless doesn't play by itself on Android.** Those songs come from the server as 320 kbps, the version the iPhone uses on mobile data. If that matters, Google has an add-on for full quality that we'd have to build ourselves.
- FLAC is only promised up to 48 kHz. Above that, it depends on the phone, so it needs a test.
- **Some makers stop apps in the background to save battery,** Samsung among them. It's a thing to check with a tester, not to build for yet.

## Downloads

- Each is a job you started, which Android lets run for as long as it needs, on Wi-Fi only unless you say otherwise. The older ways are now cut off after six hours or slowed down while music plays.
- Android insists on a notification while it downloads: "6 of 14", with Stop. It asks once whether tinytunes may show notifications, the first time you download. Playing never needs that.
- Songs are plain files in the app's own private space. They go when the app is removed, and are kept out of Google's backup.
- If someone stops the app from Android's own list of running apps, the downloads stop too. They carry on the next time it's opened.
- A playlist's new songs are fetched when the app is open on Wi-Fi, as on the iPhone.

## Signing in and the account

- Plex's page opens in a Chrome tab over the app. The app remembers the code, so it still works if Android closes it meanwhile.
- The sign-in is locked with a key in the phone's own secure store (Keystore), and is left out of backups. It has to be readable while the phone is locked, which needs a test.

## Sonos, straight after

- Android should do better than the iPhone here. A player can say its sound is somewhere else, so the normal lock screen controls and the volume buttons can control the room, and the app can stay awake to follow it.
- Finding rooms uses Android's version of Bonjour, and hands the addresses to the engine as on the iPhone.
- Not known: whether Android lets the app stay awake when the phone itself is silent. That's tested first.
- No permission is needed while the app says it's made for Android 16.

## Giving it to friends

- You send a file, and they allow installing from wherever they opened it. A new version is a new file. The app can't update itself.
- Every version is signed with one key. It stays out of the repo, and it has to be backed up: without it, friends would have to remove the app and start again.
- **From 2027, Google wants the people who make apps to register,** even outside the store. There's a free kind for up to 50 devices that doesn't ask for ID. That's yours to do, and can wait until you're ready to share.
- Friends use their own Plex account and server. That means libraries we've never seen, which is a good test.

## Testing

| | What for |
|---|---|
| A simulated Pixel on the newest Android | Everyday work, and what you look at |
| A simulated phone on Android 14 | The oldest we support. This Mac already has it. |
| A real Pixel | Smoothness, touch feedback, sound while locked, battery |
| A friend's Samsung | Its own battery rules and text sizes |

- **The pretend servers work as they are.** A setting in Android's tools lets the simulator reach the Mac's ports as if they were its own. The engine only accepts pretend servers at that kind of address, and test builds can switch it to them.
- **Smoothness** is measured like the Mac's bench: a run that opens Room, scrolls, changes tab and opens the queue, and counts late frames. Google says simulator numbers can't be trusted, so only a real phone counts.
- Test builds keep a count of late frames, with no names or addresses in it. A friend can send you a picture of it.
- A slow-motion switch, as on the other two, for looking at movements in the simulator.
- The queue rules get tests in Rust, without any app.

**On this Mac already:** the Android tools, build tools, Java 17, and one simulator system (Android 14).

**To download, with your OK, when building starts:** the Rust parts for Android, a small build helper, the newest Android and its simulator system, a newer simulator (this one is from 2023), and Google's libraries. The disk has about 59 GB free. Android Studio is also from 2023, but the app can be built without it. The simulator is shared with your work on react-native-client, so the update should wait until nothing there is running.

## Order

Each step ends with something to try.

1. **Mockups** of what differs most: Home with the bar, Room with the back swipe, the queue, holding a cover, and filters. In the new typeface and icons, beside the iPhone's.
2. **A bare app.** Sign in, load the library, play an album with the screen locked. *Try:* play from the simulator's lock screen. *Settles:* the engine on Android, playing in the background, the account.
3. **The movement test.** A grid of real covers, and one of them growing into Room and back, by tap, swipe and back swipe. *Try:* it on a real Pixel. *Settles:* Compose or not.
4. **The queue rules in Rust,** with tests. *Try:* albums that run on into something similar, and a radio, from a plain list.
5. **Tabs, the bar and Room,** finished. *Try:* everyday listening.
6. **The queue,** then **artist pages.**
7. **Search, sort and filters, and Settings.** *Try:* changing library.
8. **Downloads, Offline and mobile data.** *Try:* airplane mode.
9. **Larger text, TalkBack, Remove animations and touch feedback.** That's the first version, and it goes to friends.
10. **Sonos.**

## Plex's dashboard

**Decided** on 23 December 2026: what's playing shows on the server's dashboard, as on the Mac and iPhone. The rules are the engine's (`playing`, in `app.md`). Only this is Android's:

- The player reports it, not the screens, so it carries on with the phone locked and the app out of sight.
- The device's name is the one in Android's own settings.
- The engine tells times through a song apart by a number the player gives each one, because going back to a song in the queue keeps the queue's own number.
- Without a connection nothing is reported. The play is saved, and counts once when the server is back.
- Swiping the app away while paused clears the dashboard. While it plays, the music carries on, and so does the dashboard.

## Building it

- Test build: `./gradlew assembleDebug`. The one to share: `./gradlew assembleRelease`. Speed checks: `assembleBench`, which is as fast as the shared one and can use a pretend server.
- A test build reads `debug.tinytunes.server`, `.slow`, `.net` (`wifi`, `mobile` or `none`) and `.fresh` (`1` starts signed out and `half` signed in with no library chosen, and both remember signing in), set with `adb shell setprop` before it starts.
- **Until Chrome has been opened once,** its own setup page opens instead of Plex's, as a separate app. Android then won't let tinytunes come back to the front, so you switch back yourself. A new simulator is like this.
- **The shared build is signed with its own key,** in `~/.android/tinytunes` on Matt's Mac, with its password in `signing.properties` beside it. Without that folder the shared build comes out unsigned. **Keep a copy somewhere safe:** without it, nobody can update without deleting the app first. A copy signed with the old test key has to be deleted once.
- Its version number is the number of commits, so a later build always installs over an earlier one.
- It holds no keys, accounts or server addresses, and none of this Mac's folder names. TheAudioDB's key is the free one everyone shares.
- It uses the Compose release from September 2026. The newer one needs an Android part whose licence Matt hasn't accepted yet.

## Open risks

- **Smoothness can't be judged without a real phone.** This is the largest risk, because the whole look depends on movement.
- **The engine's https part** might not build for Android. If so, it has a replacement that does the same job.
- **Friends' phones.** Each maker changes Android a little. We fix what a tester finds.
- **Two copies of the queue rules** until the Mac and iPhone change over.
- **iPhone is still changing.** The two should be compared at each step, so they don't drift.

## Later

- **Android Auto** needs the library offered in Google's own list format. An app from outside the store only shows up after a hidden setting in Android Auto is switched on.
- **A widget** with the playing album or Pick up again.
- **Tablets and open foldables** get the phone's layout until they have their own.

## What was checked

Read in the official documentation on 22 December 2026, unless marked.

- Versions: [Compose 1.13.1 and Material 3 1.5.0](https://developer.android.com/develop/ui/compose/bom/bom-mapping), [Media3 1.11.2](https://developer.android.com/jetpack/androidx/releases/media3).
- [Shared element movements in Compose](https://developer.android.com/jetpack/androidx/releases/compose-animation) are stable. The fixes for reversing them, and for [following the back swipe](https://developer.android.com/jetpack/androidx/releases/navigation3), are in test versions.
- [The back swipe's preview](https://developer.android.com/about/versions/16/behavior-changes-16) is on by itself for apps made for Android 16. The same page covers running edge to edge.
- [Material's floating toolbar](https://developer.android.com/reference/kotlin/androidx/compose/material3/HorizontalFloatingToolbar.composable) is the closest thing to our bar. We found no floating tab bar, so ours is custom.
- [Graphics programs](https://developer.android.com/reference/android/graphics/RuntimeShader) need Android 13. [Screen speeds](https://developer.android.com/develop/ui/views/animations/adaptive-refresh-rate).
- [Google Sans Flex](https://github.com/google/fonts/tree/main/ofl/googlesansflex) has a roundness setting and an open licence. [Material Symbols](https://github.com/google/material-design-icons) are Apache 2.0.
- [Playing in the background](https://developer.android.com/media/media3/session/background-playback), [notification permission](https://developer.android.com/develop/ui/views/notifications/notification-permission), [formats](https://developer.android.com/media/platform/supported-formats), [Android 17's rules on background sound](https://developer.android.com/about/versions/17/changes/bg-audio).
- [Downloads the user starts](https://developer.android.com/develop/background-work/background-tasks/uidt) need Android 14. [Backups](https://developer.android.com/identity/data/autobackup).
- [The home network permission](https://developer.android.com/privacy-and-security/local-network-permission) starts with apps made for Android 17, and covers the Rust engine too.
- [The list of outputs](https://developer.android.com/reference/android/media/MediaRouter2) can be opened from an app since Android 14.
- [Registering as a developer](https://developer.android.com/developer-verification/guides/limited-distribution), and [Google's announcement](https://android-developers.googleblog.com/2026/03/android-developer-verification.html).
- [Measuring on a simulator](https://developer.android.com/topic/performance/benchmarking/macrobenchmark-overview) is discouraged.
- The share of phones on each Android comes from [a third party](https://composables.com/android-distribution-chart) repeating Google's figures.

Not confirmed:

- That the engine builds and runs on Android. Nothing has been compiled.
- That downloads carry on if someone refuses notifications.
- That the account can be read while the phone is locked.
- That the app can stay awake while only a speaker plays.
- How FLAC above 48 kHz sounds on a Pixel.
- That Samsung or others leave the music alone in the background.
- That Google Sans Flex looks right beside SF Rounded. The mockup will show it.
