# charpente

![the opening: the frame raised beam by beam, then the title](screenshots/opening.png)

Against the eight-bar loop that never becomes a song. Record four
layers of eight bars (a rhythm, a bass, chords, a melody), draw the
energy of the piece on the grid, one column per section, and press K3:
charpente raises a piece from them. A filtered intro, a sparse verse, a
build-up, the drop, a break, a reprise, an ending; layers come in and
go out, filters open and close, and the fills are cut from your own
rhythm layer: snare rolls, stutters, half-time bars, a reverse swell
and a riser into each drop. On the screen the piece is a roof frame:
the energy curve is the roofline, each section a bay whose members are
the layers that play in it. No instrument at hand? The demo band plays
four layers of its own.

## Install

- **norns-js**: open the scripts store (the bag button, top right), find it on the *made for
  norns-js* shelf, press **get**, then **restart** when the page asks.
- **norns**: in maiden, `;install https://github.com/pinktentacle/charpente`,
  then SYSTEM > RESTART once so its engine is loaded.

In a browser, the page may ask to use the microphone: charpente records
from the input (the demo band needs none). A quiet microphone (a phone's
has no gain control of its own) is heard as a loud one: the onset
detector hears the input lifted from the room's own floor, by 30 dB at
most, and an onset counts only if it stands out of that floor; a take
with something in it is then brought to the demo band's level (raised by
40 dB at most, never lowered), an empty one left as it was.

## Play

| | |
|---|---|
| K3 | on the roof: play the piece / stop (no layers yet: the demo band records its four, then the piece plays) |
| K3 | on the layers: record the layer / cancel |
| K2 | on the roof: the next curve; on the layers: play / stop the loop (no layers yet: the demo band) |
| E1 | page: the layers, the roof |
| E2 | a section (the roof), a layer (the layers) |
| E3 | the section's energy (the roof), the tempo (the layers) |

**The roof** — E2 a section, E3 its energy (0: no section there). K2
goes through the curves: *classic*, *slow build*, *two drops*, and
*yours* once you have drawn one. K3 plays the piece from the start,
K1 + K3 from the section under the cursor. K1 + E2 other fills (the
same piece, other choices of roll, stutter and half-time), K1 + E3 the
ending (a tape stop or a fade). The name of the section is at the top
left, its energy and the length of the piece at the top right; while
it plays, the bay under the playhead lights up member by member with
what sounds.

This is the *roof* page: the name of the section is at the top left, and at the top right the energy (e2) and the length of the piece (2:58). The tall bays are the high sections. Under the ground line, four strips show which layers play.

![the roof: a bay per section, as tall as its energy; under the ground, the layers bar by bar](screenshots/roof.png)

In a build, the top right shows the bar (7 of 8). The bay under the playhead is lit, and only some of its members are up: the rhythm and the bass are out for the snare roll.

![a build: the rhythm and the bass are out for the snare roll, the filter opens](screenshots/build.png)

In the drop, every member of the bay is up.

![the drop: every member of the bay is up](screenshots/drop.png)

**The layers** — E2 a layer, K3 records it: four clicks of count-in,
then eight bars. The other layers go on looping while you play, and K3
again cancels: the layer stays as it was. K2 plays or stops the loop.
E3 sets the tempo before the first layer; after it, the tempo is the
layers' until they are all cleared. K1 + E3 the layer's level, K1 + K2
twice clears it, K1 + K3 has the demo band record all four layers (it
asks again before it replaces anything you recorded). With *record
from* set to the demo band, K3 records the demo's part for that layer
only.

On the *layers* page, each lane is a layer (rhythm, bass, chords, melody) drawn as its recorded sound over the eight bars, the chosen one in white. The bar line is the loop's playhead. At the top are the bar of the loop (3 of 8) and the tempo.

![the layers: four lanes, the loop's playhead](screenshots/layers.png)

While a layer records, its lane fills as the take goes by and the other layers keep looping.

![recording the bass while the other layers loop](screenshots/recording.png)

**The grid**: sixteen columns, one per section of eight bars; press a
key to set that section's energy (the bottom row is 1, the top 8),
press the lit top again to remove the section. While the piece plays,
its section's column lights up and beats. A grid of 64 shows eight
sections, those of the cursor: hold K1 and press its left half for 1 to 8,
its right half for 9 to 16. On a grid of 256, rows 10 to 13 show which
layers play in each section (rhythm, bass, chords, melody), and a key of the
last row plays the piece from that section.

**Recording.** Set the tempo first. The click plays during the count-in
and, by default, while you record (*click: count-in only* to hear only
the loop). Everything heard by the input is recorded, the loop is not:
with speakers, keep the loop low or use headphones. If your takes land
late, raise *input latency* (40 ms by default): it is how much earlier
the take is read.

## How it works

**The tape.** Each layer is recorded into its own buffer, in memory, a
little before and after its eight bars; a take goes into a spare buffer
and replaces the layer only when it is complete, so a cancelled or a
failed take never breaks the loop. While it records, the engine's
spectral onset detector marks each hit, with its levels under 160 Hz,
around 1.8 kHz and over 6 kHz: a kick is mostly low, a hat mostly high,
a snare in between. Those of the rhythm layer are what the fills are
cut from.

**The sections.** The curve's columns are the sections, eight bars each
(one pass of the loop). The first is the intro, the last the outro; a
section that rises into a high one (6 or more) is a build, and the high
one after it a drop; a fall after a high is a break, and what climbs
back after a break, short of a drop, a reprise; the others are verses.

**What plays.** The energy chooses the layers and the low-pass: at 1
the chords alone, at 2 the rhythm and the chords, at 3 and 4 the bass
too, at 5 the melody from the middle of the section, from 6 all of
them. The
low-pass is at 500 Hz at 1, 900 Hz at 2, 1.8 kHz at 3, 5 kHz at 4, open
from 5. The intro opens slowly; a build brings in what is missing on
bars 3, 5 and 7 while its filter opens over the eight bars and the
reverb grows; a drop is everything, open; a break takes the rhythm out
and leaves the chords and the melody filtered in a wide reverb (the
bass under them, low, when the break is not too low); the outro takes
out the melody, the rhythm, then the bass, and closes the filter.

**The way from one section to the next.** Into a drop: a snare roll
made of the rhythm layer's own snare (eighths, sixteenths, then
thirty-seconds, rising in level, pitch and brightness), the rhythm and
the bass out for the last bar, a noise riser, a beat of silence with
the first beat of the chords played backwards, and an impact on the
drop's one. Up: the filter opens toward the next section's, and a
short roll or a stutter. Down: the last bar at half speed and a wash of
reverb. Level: a fill on the eighth bar (a stutter, a roll, half-time),
and in the high sections a stutter in the fourth too. At the end: a
tape stop (the loop slows to nothing in half a bar) or a fade over four
bars.

**The strips.** Each layer plays through its own strip: gain, a 24 dB
low-pass, a high-pass, a send to the one reverb, and a playback rate
for the tape stop. Every move is a ramp that the engine starts from
where the value is, so nothing jumps; the script plans each section a
little ahead and sends each move and each slice when it is due, from
its own clock.

**The demo band** was written for this script: eight bars of house in
D minor (Dm9, Bbmaj9, Gm9, A7sus4), a four-on-the-floor kit, an offbeat
bass, an electric piano and a lead line, all synthesized in the engine.
It plays into the same tape as the input, so its rhythm layer is
sliced the same way as yours.

## Measured

In the browser build of norns, with the real engine, the demo band
recorded and its piece played through (the classic curve, eleven
sections): RMS about 0.05 in the intro, 0.06 to 0.07 in the verses,
0.09 in the builds and the drops, 0.04 in the break; peaks under 0.7.
The rhythm layer gave about 120 onsets for its eight bars (the same
before and after the microphone's lift). From a synthetic microphone
(taps at -45 dBFS in a -65 dBFS room) it gave 37 onsets (23 without the
lift) and was raised 40 dB; at -55 dBFS 35; from the room alone none,
and the take was left as it was. A piece kept
and loaded back: four 16-bit wavs and its plan, the same onsets, the
same piece. The engine at 2.6 % CPU on average, 7.3 % at its peak. Not
tried here: your own takes through a microphone, a grid -- and whether
the piece's turns please your ear is for you to say.

## Parameters

- **charpente**: tempo, record from (the input, the demo band), click,
  input latency, ending, riser and impact
- **each layer**: level, pan, width
- **input**: input gain, hear the input, onset sensitivity
- **pieces**: piece 1-8, keep this piece, load the piece
- **effects**: reverb, reverb size, reverb damping, compression, bass,
  treble, level

Nothing you record leaves the norns, and nothing is written unless you
ask: the layers stay in memory, **keep this piece** writes them (four
16-bit wav files) and the curve in `dust/data/charpente/piece1/` (to
`piece8/`); the settings are kept in `dust/data/charpente/`. Nothing is
ever sent anywhere.

## Licence

MIT.
