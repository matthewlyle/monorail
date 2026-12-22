# Sonos

Status: 22 December 2026. Built in the app, and tried on the Era and the Beam, one at a time and together.

## What was checked

- Read from the speakers on the home network, without playing anything: an Era 100 ("Era"), and a Beam with a Sub Mini ("Living Room 2"). All on software 27.5. Both rooms offer playback, volume, grouping and a queue of their own over the network.
- This way of controlling them is the older one (UPnP). Sonos leaves it on but calls it unsupported, and there's a switch for it in the Sonos app under Account, Privacy & Security. It could go away one day. AirPlay is the fallback.
- Sonos plays up to 48 kHz. 24-bit FLAC plays (see the test). Anything higher has to be converted by the Plex server, which hasn't been tried.

## Two ways

| | AirPlay | Direct |
|---|---|---|
| Who plays the music | The Mac sends it | The speaker fetches it from the Plex server |
| Mac asleep or closed | Music stops | Music carries on |
| Made by | Apple's speaker picker | Us, in the Rust engine, so iPhone gets it too |
| Risk | Developers report the picker not moving the sound on the Mac | Sonos doesn't support it officially |

Recommended: direct.

## How it would feel

- A round glass button at the end of the bar opens a list: This Mac, then each room. It only appears when there are speakers on the network.
- Choosing a room moves the song there, at the same second. Choosing This Mac brings it back.
- The queue, skipping, seeking and Room work the same. Each room has its own volume in the list.
- Changes made in the Sonos app show up in tinytunes.
- The speaker gets the queue too, so with tinytunes closed it plays to the end of it. See "Playing on without the app".

## The key to the server

The speaker fetches the music itself, so it needs a way in. It would get a temporary key made by the server, never the account's own. The speaker can only take it in the address, which breaks the rule in `app.md` that a token never goes in one, so this is an exception. Matt agreed to it, first for the test song and then for the app. If the server won't make a temporary key, it fails closed: no Sonos.

## Order

1. Mock up the button and the list of rooms.
2. Test one quiet song on the Era: the temporary key, an https address, 24-bit FLAC, and seeking.
3. Build finding rooms, playing, pausing, skipping, seeking and volume.
4. Give the speaker the whole queue, and follow changes made elsewhere.
5. Group rooms.

## The test

One 24-bit, 44.1 kHz FLAC song on the Era, 21 December 2026, sent straight from the Plex server with a temporary key.

- The server made a temporary key, and the speaker took the https address.
- The song had been playing for a second 1.2 s after it was sent. Jumping to 1:30 took 1.3 s to be playing there. Pause and play worked.
- The Era's volume was put back to 45 and the link taken off it.
- It used the server's public address, because that's the one the app has saved. The home address also answers over https from this Mac, but the Era hasn't tried it.
- Not tried: songs above 48 kHz, going straight from one song to the next, how long the key lasts, and the Beam.

## Playing on without the app

**Decided.** Quitting, or the Mac going to sleep, doesn't stop a room. To stop it, pause before quitting, or use the Sonos app.

- The room gets the list as it is on screen: up to 200 songs, topped up as it plays. That includes the similar album already in the list. A further one needs tinytunes open.
- Songs go after whatever is already in the room's own Sonos queue. Only songs from here are ever taken out, and shuffle or repeat is put back afterwards.
- Changing the list changes only what's different on the speaker. A long list goes in parts, so pausing never waits for it.
- Opening tinytunes again finds the room and shows the song it's on, the list and the rooms playing along. If it has finished, any songs from here come off its queue.
- Songs chosen in the Sonos app, forward or back, show in tinytunes.
- Each song's address says which copy of the app sent it, so the Mac and the phone don't take over each other's music.
- Songs that finished meanwhile count as played in Plex only when the room is on a later song or came to the end by itself, and enough time went by to have heard them all.
- After waking, tinytunes gives the network 45 seconds before it decides a room is gone.
- The key stays on the speaker until the music is moved, let go of, or found finished. **Not known:** how long the server keeps it working. If it runs out, or the server restarts, the room stops there.

**On both real rooms, 22 December 2026,** at volume 7, for a little under two minutes. These are the speakers' own reports:

- The Era took a list of 42 songs in about 2.5 seconds, and played after 1 second.
- With tinytunes closed it went on to the next song by itself, one the server converts from 96 kHz.
- Opened again, tinytunes showed that song at the right second. Taking a song out, skipping, and adding the Beam worked.
- Taking the Era out moved the whole list to the Beam, without a jump. It went on to the next song there too.
- At the end the Beam stopped and went back to the first place in its queue. Opening tinytunes took the songs off it.
- Both had empty queues beforehand, so keeping someone's own songs and shuffle is only checked with pretend speakers. So is the Mac going to sleep.

## The speaker list

**Decided.** The row is the volume: the white fill behind a room's name shows how loud it is, and dragging across the row changes it. A click alone never changes the volume. Clicking another room moves the music there; plus adds a room, minus takes it out. In Room the list opens to the right of its button, clear of the song controls. Mockup: `mockups/sonos/index.html`.

## What's built

Checked with pretend speakers (`tools/fake_sonos.py`), and with one song on the Era at volume 7 on 21 December 2026, over the server's home address:

- Moving a song from the Mac at 1:01 took 4.5 s until the Era was playing it from there. The key and the song's details take about 0.02 s of that. The rest is the speaker loading the song and finding its place, so it can't be made ready earlier.
- The Era's time and tinytunes' stayed within a second. Pause and play worked. Jumping to 2:00 took 0.6 s.
- Moving back stopped the Era, took the link off it, and its volume was put back.
- Still not tried on a real speaker: one song into the next, and converted songs.

- The button is in the bar only when there are rooms. The list, moving a song at the same second, play, pause, skip, jump and volume work. The speaker has the whole list, so it goes straight on.
- Pausing, stopping or changing the volume in the Sonos app shows here.
- When a room can't be reached or plays something else, the song moves back to this Mac **paused**, and the list says why. The mockup had it carry on playing on the Mac. Paused is safer: a dropped connection shouldn't start music out of a laptop.
- Quitting tinytunes leaves a room playing. Quitting while it's paused lets go of it and takes the key off.
- Songs Sonos can't play as they are (above 48 kHz, more than two channels) are converted by the server to 320 kbps MP3. Jumping in one sends it again from there. Not tried against the real server.
- A room that couldn't be reached is stopped once it answers again, for up to five minutes.

**Several rooms.** Once a speaker is playing, every other room has a plus, which turns into a minus when it has joined. Sonos keeps joined rooms in step itself (`x-rincon:` on the joining room), and the first one carries on without a break. Each room keeps its own volume. This Mac can't be kept in step with a speaker, so it has neither sign.

- Minus on a joined room quiets it. Minus on the first room moves the song to the next one with the handover below.
- Clicking another room, or This Mac, moves the music there and stops all the others.
- Rooms joined or taken out in the Sonos app show in the list while it's open. If the first is taken out there, tinytunes follows the one that carries on.
- With the arrow keys on a room: + and - do the same, left and right change its volume.

**The handover.** The wait is hidden instead. The song keeps playing where it is while the new room loads it muted, aims for where the song will be by then, and corrects itself until it's within about a second. Then the room is heard and the old place stops. It works from the Mac to a room and from room to room; back to the Mac was already quick. If the room fails, the music never stops. Pausing, skipping or jumping on the way stops the old place at once. In a song's last 15 seconds it moves the plain way. A converted song can't be corrected, so it may be a little out.

On the Era, one song moved from the Mac twice (from 0:41 and 1:31): the switch came after 0.9 s and 0.8 s, the Mac played until then, and the Era was about a quarter of a second out of step. Why the move took 4.5 s in the earlier test isn't known. Room to room is under the next test.

**Both real rooms, 22 December 2026.** One original-quality song at volume 7, for about 45 seconds. These are the speakers' own reports, nobody measured the sound:

- The Beam joined the Era 0.2 s after plus, and left 0.3 s after minus. The Era's clock didn't slip either time (within 0.1 s).
- The Era paused and resumed for the group. The Beam's own answers don't show a pause while it's joined: it says it's playing.
- Taking the first room out (Era to Beam) took 1.25 s. The two overlapped for about 0.1 s, but the Beam came in about 0.7 s ahead, so the song skips a little. The Beam is also quiet while it gets ready, because it leaves the group first. That's why it now asks Sonos to pass the group on (`DelegateGroupCoordinationTo`, which both speakers offer). With pretend speakers nothing is skipped or silent. A speaker that refuses still gets the old way. Not tried on the real ones yet.
- The Era joined the Beam 0.4 s after plus, and This Mac stopped both. Both were empty, on their own, and put back to 45 and 37 afterwards.

**Again with the new handover, 22 December 2026.** One song at volume 7 for about a minute, from the speakers' own reports:

- Taking the first room out (Era to Beam) no longer skips. The Beam had the song about half a second after minus, within about 0.1 s of where the Era was.
- The Beam was then told to leave from outside tinytunes, with the same command its own app is assumed to use. The Era carried on by itself, but tinytunes showed paused: a real speaker stops and keeps the song's address, and the pretend one didn't. tinytunes now follows the room that carries on, and takes the address off the other. That fix is only checked with pretend speakers, which now behave like the real one.

**Two songs on both rooms, 22 December 2026,** at volume 7 for about a minute. An ordinary FLAC file, then one at 96 kHz:

- The first went straight into the second. The Era never reported a stop between them.
- The server converted the 96 kHz song and both rooms were given it. Jumping to 1:00 sent it again, and pause and play worked.
- With the Era taken out from outside tinytunes, the app followed the Beam about a second later and stayed in charge.
- **But the Beam went on to the next song.** A converted song is one stream, and another room can't pick it up partway. So minus on the first room now loads a converted song fresh in the other one, with a small skip, and when it's taken out elsewhere tinytunes brings the song back. Both are only checked with pretend speakers, which now do the same as the Beam.
- Not tried: how long the key lasts.

The checks are the `rooms`, `roomtrouble`, `handover`, `both`, `long`, `leave` and `back` parts of the bench (`back` opens the app again after `leave`), each with its own pair of pretend speakers in `TINYTUNES_SPEAKERS`. With a test server and no `TINYTUNES_SPEAKERS`, the app finds no rooms at all, so a check can't reach a real one.
