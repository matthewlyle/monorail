# Colour

How Monorail turns a cover into the colours of the window. The code is in `../colour`, it runs in `../mockups/tinytunes-room.html`, and `../mockups/colour-48-random.png` shows 48 covers picked at random.

Status: method chosen, 21 December 2026, approved by Matt for Room. It has run on all 810 covers in the library that have a stored image.

## What it must do

1. Feel like the cover. You should be able to guess the album from the window's colours.
2. Always leave text readable.
3. Give the same answer for the same cover every time, on Mac and iPhone.
4. Never make the listener wait.
5. Use rules only. No cover gets a hand-picked colour.

## What comes out

One small saved album per cover, a few hundred bytes:

| Name | What it is | Where it shows |
|---|---|---|
| `tone` | dark, light or vivid | The whole window |
| `wash` | A 6 by 6 grid of soft colours | Behind the album in Room |
| `ink` | Main text colour | Titles, playing track, controls |
| `dim` | Quieter text colour | Artist, other tracks, times |
| `key` | The one colour you'd remember | Holding a cover's space until it loads |
| `key ink` | Text colour that reads on `key` | Anything set on `key` |
| `version` | Which version of these rules made it | Not shown |

The code still works out a version per tone, from when the queue mixed several covers in one wash. The app only needs the album's own tone.

## The method: setting and subject

The room comes from the outer part of the cover, and the key colour from what stands out in it. The idea comes from [sheraff/palette](https://github.com/sheraff/palette). The code and the numbers are ours, tuned by eye on this library.

All colour maths is in Oklab, where equal steps look equal to the eye. There is no randomness.

1. **Skip thin plain borders,** up to 14% of the cover, so a white frame doesn't decide the room.
2. **Check for black and white.** If 95% of pixels have almost no colour, add none.
3. **Find the setting:** the outer 16% on each side. Strong colours count for more than dull ones, an idea from [OverTone](https://www.nuget.org/packages/overtone).
4. **Find the subject.** Group the cover's colours, then pick the one that is vivid, stands out from its surroundings and differs from the setting. That's the key colour.
5. **Choose the tone:**
   - Vivid: a bright, colourful setting. The room is the cover's own colour, with dark text.
   - Light: a bright, plain setting. A dark picture with a pale edge stays dark.
   - Dark: everything else, and strong reds. A red light enough for dark text is pink.
6. **Paint the wash.** Setting colours stay on the side of the cover they came from, with a glow of the subject at the bottom right. The glow is fainter when the two colours are opposites, because they mix to brown. Flat covers get a nearly flat wash.
7. **Brighten murky yellows** in the key colour, as [Google's disliked-colour fix](https://github.com/material-foundation/material-color-utilities/blob/main/typescript/dislike/dislike_analyzer.ts) does.
8. **Make it readable** at the worst grid square of the wash:

| | Contrast ratio | APCA, dark and light | APCA, vivid |
|---|---|---|---|
| Main text | 7:1 | 75 | 60 |
| Quieter text | 4.5:1 | 55 | 45 |

APCA is a second opinion and [isn't part of WCAG 3 as of April 2026](https://adrianroselli.com/2026/04/wcag3-contrast-as-of-april-2026.html). Vivid rooms have a lower APCA target on purpose: at 75, orange turned to pale peach.

## Methods we dropped

- **Hue vote,** after Google's Material colour scoring: one winning colour fills the room. It turned dark covers pale.
- **Regions,** after OverTone: the whole cover's colours, in place. It turned white covers black and gave muddier rooms.

## Drawing it

- The wash is still. Nothing is drawn while an album plays.
- When the album changes, the new wash sweeps across as one wide, soft edge, in the same direction as the cover: from the right for the next album, from the left for the previous one. It takes 0.62 seconds, and most of the change happens early.
- The cover slides over the old one on a spring of about 0.42 seconds. The words fade out, change colour while hidden, and fade back in.
- Opening the queue doesn't change the colours or move the playing album.
- A new change can interrupt one in progress. It starts from what's on screen, with no jump.
- Blend in Oklab so the middle of a change doesn't go grey.
- Add fine noise to the wash so slow gradients don't show bands.
- With Reduce Motion on, everything fades and nothing slides.

## The queue

The queue is black with white text, on every album. It takes no colour from the covers, and opening it doesn't change the room.

## When it runs

- Once per cover, in the background: Home's first, then any that are on screen, then the rest. The answer is saved.
- Again only when the cover changes or the rules' `version` goes up.
- If an album plays before its colours are ready, keep the current wash and flow when they arrive.
- With no cover, use a neutral dark wash.

## Speed

Measured on an M3 Pro: about 6 ms a cover, not counting opening the image. All 810 covers took 0.9 seconds, 6 at a time.

Targets: under 5 ms a cover on iPhone, and no colour work when changing albums. Neither has been measured yet.

## Results on the library

- 568 dark rooms, 201 light and 41 vivid.
- Every cover passes the contrast rules in all three tones, checked at the wash's grid squares.
- Running it twice gives identical results.

## Known limits

- Strong orange-reds, such as *Send A Prayer My Way*, get a rust room. The cover's own orange can't carry small text at our contrast.
- Covers close to the light and dark cut-off could go either way.

## How we'll know it works

- Matt approved the look in Room. Check new covers against it.
- Changing a rule re-runs the whole library and lists every cover whose tone or key colour moved, so one fix can't quietly spoil another cover.
- The contrast rules are automatic tests over the whole library.
- Mac and iPhone give identical answers for the same 300 px copy.
