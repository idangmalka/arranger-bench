# Korg Pa style banks (.STY)

Notes for reading the `.STY` files inside a `.SET` folder. All numbers are big-endian unless stated.

**Evidence.** 13 files with 506 styles from one public set (`hawyar/korg-set`, described there as Pa4X). The styles
come from several generations: style versions 0, 2, 4 and 5, and three layouts of settings. Many are user-made and
some are near-copies of each other. No file is known to come straight from a Pa600, Pa700, Pa900, Pa1000 or Pa3X, and
nothing has been compared with a real keyboard or with a MIDI export from one.

- **Proved** means every sample obeys the rule, in a way that would be very unlikely by chance.
- **Inferred** means the data fits and no counterexample was found, but another reading is possible.

The container, the compression, and the place of the sounds and tempo come from
[korg-set-builder](https://github.com/e0534131896-eng/korg-set-builder) (MIT) and were checked again here. The rest
was worked out from the samples.

## Container (proved)

A file is one chunk `01000114`. A chunk is tag (4 bytes), length (4), body. Inside, in order:

| Tag | Content |
|---|---|
| `02000018` | 12 bytes, `KORF` at offset 7 |
| `05010018` | table of contents |
| one per entry | the resources |
| `FE000018` | `KBEG`, file offsets, `KEND`, count |

Table entry: length (2), field count (2), fields of id (2), length (2), bytes, then a 4-byte checksum (see Writing). Field 0 is type,
bank, position. Field 2 is the name, in 28 bytes. Type 2 is a style (`06000030`), type 7 its settings (`09......`).
The two share bank and position (506 of 506). The name here is the current one; the name inside the style can be stale.

korg-set-builder also documents tables `05000018` (24 bytes: name 18, type, bank, position, 3 more) and `05010118`.
The importer accepts both, but none of the 13 files had them. 17 Pa600 files in `aczwink/KORG-Tools` have the first.

If bit `20` of a resource tag is set, the body is compressed: `OC31` or `OC32`, unpacked size (4, **little-endian**),
an LZ77 stream, and the XOR of all unpacked bytes. All 1012 resources unpack with the right size and checksum. All are OC31.

**OC31 codes (proved).** Two-byte numbers are big-endian here. A copy may reach into its own output, so distance 1 repeats a byte.

| Code | Meaning |
|---|---|
| `00 n` | n + 18 plain bytes follow |
| `01 hi lo` | that many plain bytes follow; `01 00 00` is the end, before the checksum byte |
| `02` to `0F` | code + 2 plain bytes follow |
| `10` to `1F` | copy. Length: the low 3 bits + 2, but 0 means the next byte + 10, and 1 means the next two bytes. Then a word w: distance (w >> 2) + 16,385, and 16,384 more if code bit `08` is set |
| `20` to `3F` | copy. Length: the low 5 bits + 2, but 0 means the next byte + 34, and 1 means the next two bytes. Then a word w: distance (w >> 2) + 1 |
| `40` to `FF` | copy of (code >> 5) + 1 bytes, 3 to 8. One more byte b: distance (code & 31) × 64 + (b >> 2) + 1 |

The lowest 2 bits of every copy, in w or b, say how many plain bytes (0 to 3) follow it directly, without a code of their own.

## Style

The unpacked body is a tree of the same chunks. Bit `08` in a tag marks a leaf.

```
01vv0000                 vv = version: 0, 2, 4 or 5
  010x0x08               name length (1), name, 3 unknown bytes, element mask (2, see Elements), more
  02000000               phrase pool
    01000008             phrase count P (2), slot count S (2), S phrase numbers from 1 (2 each)
    0k000008 ...         P phrases
  03000000 ...           one per element
    010x0x08             setup
    02000x08             sounds
    03000008 ...         one arrangement per chord variation
```

### Event streams (proved)

Phrases and arrangements share one encoding: length in ticks (4), byte count (4), events, then a tail.
Before an event there may be a delta time: bytes that all have the top bit set, 7 bits each, high part first. No bytes means zero.

| Event | Meaning |
|---|---|
| `01 key vel` | note on |
| `00 key vel` | note off |
| `03 cc value` | controller; only 1, 2, 10, 11, 16, 64, 71, 74, 80, 81 occur |
| `05 value` | channel pressure (inferred) |
| `06 lsb msb` | pitch bend, centre `00 40` |
| `09 type len(2) data` | `2F` is the end, `7E` is an arrangement message |
| `0D key vel`, `0C key vel` | RX noise on and off; see below |

The last byte of each two-value event also has its top bit set. Event code bit `40` means one more byte follows
the code. On the first event of a phrase (379 times) it is the MIDI channel: 8 for Bass, 9 for Drum, 10 for Perc and 11 to 15 for
the accompaniment tracks. 17 times it sits on an event one tick before the end and holds 113 to 120: always 128
minus the track's channel. Why it is turned around there is unknown. The byte is skipped either way.

**RX noises.** `0D`/`0C` pairs are what Korg calls RX Noise: sounds such as string squeaks and breath, played by key like notes. 8,279 of the 8,289
in these styles use key 96 or higher, 214 are inside guitar phrases, and every one has its end in the same phrase. The Pa5X manual lists RX Noise as an event type of its own,
and `aczwink/KORG-Tools` names the two codes the same way. When the keyboard exports a style as MIDI, it writes them as normal notes, so the
importer keeps them as notes with a mark. They are exported like any note, and the preview leaves them out, because other instruments would play a wrong pitch.

All 23,532 phrases and 20,513 arrangements in the 505 intact styles parse to the last byte, and the deltas add up to
the stated length in every one. All 743,795 note-ons have a note-off in the same phrase.

**Resolution: 384 ticks per quarter (proved).** 20,512 of 20,513 arrangements are a whole number of bars in their own
time signature, over 13 signatures. The exception is one two-beat part in 4/4.

### Phrases (proved, except where marked)

The tag gives the kind: `02000008` drum, `03000008` bass, `04000008` accompaniment, `05010008` or `05000108` guitar.
Drum phrases have no tail. The others end with chord type (1) and key (1, 0 = C): what the phrase was recorded in.

Chord types 0 to 23 are read in the order of the Chord Table in Korg's Pa3X manual:

`0 Maj, 1 6, 2 M7, 3 M7b5, 4 sus4, 5 sus2, 6 M7sus4, 7 min, 8 m6, 9 m7, 10 m7b5, 11 mM7, 12 7, 13 7b5, 14 7sus4, 15 dim,
16 dimM7, 17 aug, 18 aug7, 19 augM7, 20 no 3rd, 21 no 3rd and no 5th, 22 b5, 23 dim7`

- **Proved by the notes:** 0, 2, 7, 9 and 12. For example 0, 3 and 7 semitones above the key make up 80% of the
  accompaniment notes under type 7, and 0, 4 and 7 make up 85% under type 0. The root alone is 62 to 71% of bass notes.
- **Inferred, with strong support:** the list as a whole. The Chord Tables (see Elements) pick musical families when read in this
  order. The order inside a family is taken from the manual.
- Types 3, 11, 13, 18, 20 and 21 mark few phrases, each in a single style, and their notes do not clearly spell the
  named chord, so there the person who recorded them may have left a wrong setting. The other types never occur on a phrase.

Every bass and accompaniment track is recorded in one key and chord throughout an arrangement (11,127 of 11,127).
Type `FF` occurs only on 16 guitar phrases.

Drum keys behave like General MIDI: kick (36) gathers on beats 1 and 3, snare (40) and clap (39) on 2 and 4, open
hi-hat (46) off the beat.

### Arrangements (proved, except where marked)

Tail: slot count n (1), then n pairs of kind (1: 0 drum, 1 bass, 2 accompaniment, 3 guitar) and track
(1: Drum, Perc, Bass, Acc 1 to 5).

Each arrangement takes the next n numbers from the slot list. All 41,093 slots are used up exactly, and the kind of
the pair always matches the tag of the phrase. A drum phrase may sit on an accompaniment track.

Messages (`09 7E`): `03 i 00 00` starts local slot i, `04 i` stops it. Two slots never play at once on a track. Of
41,162 plays, 40,585 last exactly as long as their phrase. The other 577 last an exact whole multiple of it, and none is shorter or in
between, so a phrase **repeats until it is stopped (proved as far as the data can show)**.
`02 p` or `02 p 00 00` is read as **tempo in percent (inferred)**: it occurs only at positions 8, 9 and 12 and mostly falls from
100 or just below to between 61 and 95.

### Elements

Setup: chord variation mask (1; bit 0 = CV1, and its bit count always matches), one extra byte in versions 0 and 2
only, then the time signature (1: beats × 8 + log2 of the unit).

Then comes the **Chord Table**: the number of chord types (1: 22 in versions 0 and 2, 24 in 4 and 5), and for each type the chord
variation that plays it (1 each, 0 = CV1). In all 5,328 elements with music the values stay within the chord variations the element
may have and never point at an empty one. The order of the types is the one listed above. The evidence is the shape of the tables:
the most common choices are 7 to 11 with 15, 16 and 23 (all minor and diminished chords), 9 to 11 (minor sevenths), and
12 to 14 with 18, 19 and 22 (sevenths and altered chords). Where a table picks between variations, 300 of 361 recorded chords belong to
the variation they were recorded in. Of the other 61, 24 were recorded in plain major.

Of 2,561 elements with more than one filled chord variation, 2,352 have a table of zeros, so only CV1 would ever play.
In all, 2,395 elements hold variations their table never picks. Most of those differ from CV1, so they are not copies.
That such variations stay silent on a keyboard follows from this reading and was not tested on one.

What follows the table (1 to 17 bytes) is unknown.

Bit n of the element mask, counted from the lowest, stands for position n in the table below. Its meaning depends on the version:

- **Before version 5** the mask names the elements that are stored (bit count matches in 76 of 76).
- **Version 5** always stores 15 elements, and the mask names those that play notes: the bit is set for all 3,729 elements with notes and clear for all 1,833
  without patterns. Of the 873 that hold only patterns without notes it is clear for 872. So an empty pattern does not count. What a keyboard does where the mask and the music disagree is not known.
  The last 2 bytes of the header are a second mask in these styles, `7FFF` in all 429, so it seems to name the stored elements, with notes or not (inferred).

| Position | Element | Status |
|---|---|---|
| 0-3 | Variation 1-4 | proved as a group: the only ones with 6 chord variations; the order 1 to 4 is assumed |
| 4, 5 / 6, 7 / 8, 9 | Intro 1, 2 / Fill 1, 2 / Ending 1, 2 | inferred from lengths, tempo slowdowns, a shared setup value |
| 10 | Break | inferred: usually one bar; fewest notes of the fill-like slots in 4 of 7 factory-derived styles; older than 13 and 14; in MIKAIL and Cinema Ballad a single hit of the whole band over a few drum notes, while position 11 there is drums only |
| 11 | Intro 3 / Count In | inferred: usually one bar, few notes, mostly drums |
| 12 | Ending 3 | inferred: short, slows down, own setup value |
| 13, 14 | Fill 3, 4 | inferred: same setup value as Fill 1, 2; only in version 5; note counts often rise through 6, 7, 13, 14 |

If the Break reading is wrong, the content of Break, Fill 3 and Fill 4 is swapped among them. Nothing else changes.

### Sounds and track settings

8 tracks of 6 bytes: volume or expression, bank MSB, bank LSB, program, lowest key, highest key. The banks
and programs are proved (drum banks on Drum and Perc, basses on Bass). MSB 120 and 121 with an LSB of 64 or more point to
sounds a user loaded (korg-set-builder names 121/64, 121/65 and 120/64 as USER01.PCG, USER02.PCG and USERDK.PCG; that 66 to 69
are user banks too is a guess). 341 styles use them, and need that set's sounds to be right. That the first byte is what the keyboard calls
Expression is inferred. So is the key range: the fifth byte is never above the sixth, 21 to 108 is the usual pair, and 92% of
recorded notes lie inside the narrower ones, which 2,605 playing bass and accompaniment slots in 134 styles have.

Newer tags add lists of 8 bytes, one per track in the same order. `02000008` has none, `02000208` four, `02000308` five,
`02000408` six.

| List | Usual value | Meaning |
|---|---|---|
| 1 | 0 | unknown, always 0 on tracks that play, but for one 255 |
| 2 | 0 | unknown; other values on under 1% of slots, some of them negative if read as signed |
| 3 | 0 | unknown; 3 and 4 on some drum tracks |
| 4 | 1 | **NTT** (inferred, below) |
| 5 | 4 | unknown, always 4 |
| 6 | 0 | unknown; 2 on a few slots |

List 4 is read in the order of the manual's NTT list, with 32 added for the Fixed type: 0 Parallel/Root, 1 Parallel/Fifth,
2 Parallel/i-Series, 3 Parallel/No Transpose, 32 Fixed/Chord, 35 Fixed/No Transpose. The manual says that No Transpose is
standard for Intro 1 and Ending 1: 1,222 of 1,498 uses of 3 are there. It recommends Fixed/Chord for chord tracks:
all 370 uses of 32 are on accompaniment tracks, none on Bass. 35 is on one pitched slot only. 2 is the weakest: i-Series patterns
should be recorded on Maj7 or min7, but only 39% of its uses are, against 8% for value 1.

## Tempo

In the settings resource, one byte in beats per minute: offset 17 of leaf `00000008` or `00010008`; offset 7 of
`04000108`; or, in `04020008`, after 8 bytes, two zero-terminated strings, and a string with a 4-byte count and no zero after it, one
flag byte then the tempo. The last two sit in `00000000` / `01000000`. The first two count only at the top level: the same tags also occur deeper in
the settings, with other content. All 506 values lie between 57 and 192. The byte
before is 1 in 22 styles; it is a flag, not a high byte, as a ballad would otherwise play at 313.

## Guitar phrases

Their keys are the commands of Korg's Guitar Mode, as the manuals list them (the same list for every model). The 16 styles hold 359
guitar phrases with 18,250 events, and every command falls where the list has one:

| Keys | Meaning | Events |
|---|---|---|
| C-1 to B-1 | chord root, with the chord type as velocity (1 to 24) | 452, all with velocity 1 to 24 |
| C0 | chord shape | 0 |
| C#0 to B0 | nothing | 0 |
| C1 to B1 | strums | 6,141 |
| C2 to B2 | strings and short strums | 4,751 |
| C3 to B6 | ordinary notes | 228 |
| C7 and up | RX noises | 6,464, and 214 more coded as `0D` |

The chord roots occur only in Intro 1 and Ending 1, as the manual says. So the meaning of the keys is **strongly supported**.
What notes a strum gives is **not known**: Korg publishes neither the fingerings of its virtual guitar nor their timing, and the Pa600 manual says
these keys play "fast strumming samples". The app therefore names the commands, keeps them and exports them as notes, and never
puts notes of its own in their place. Whether a keyboard takes them back from a MIDI file has not been tried.

For listening only, `Strum.swift` makes notes from what the names do say: the direction, the number of strings, slow, muted, a single string,
the chord's root and fifth, a power chord, and Mute All Strings as an end to what rings. The **guesses** are the fingering (the lowest frets 0 to 4 that
hold a tone of the chord, with the root as the lowest string), the four highest strings for the 4-string strums, 8 ms from string to string and 30 ms for
the slow ones, 40 ms for a muted stroke, and the recorded length for all others. Full Down Mute Body, the two double strums, Chord Shape and RX noises play
nothing. In the 367 slots of these styles, 11,703 of the 12,211 strums and strings are heard.

## Notes that start together

14.9% of the notes outside guitar phrases (109,226 of 733,834) start on a key at the moment another note starts on it, in 476 of 505 styles.
Korg's manuals have a command for them, *Delete > Duplicate Notes*, which keeps the loudest. So the keyboards hold such notes, and
thinning them is the player's choice. The export keeps them all, the shortest first, so that a reader that ends the oldest note
first finds every length again. The six MIDI exports of real keyboards in `aczwink/KORG-Tools` hold none, so how a keyboard
imports them is **not proved**.

## Not imported


- Tempo changes inside a part, and the unknown track lists. These are reported in the checklist.
- Effects, STS and pads. These are not reported.

The recorded key and chord goes into each track's `source`, and the chords of each chord variation into `chords` when the table
picks between several. Both are labels: a MIDI file cannot carry them, so they must be set on the keyboard.

## Limits

One style may unpack to 2 MB and one bank to 64 MB (the largest seen are 0.19 and 1.6 MB), and at most 4 million events are read
and placed per bank. A block's stated size counts before it is unpacked, so damaged blocks use up the limit too. Files built to be slow are refused, or read, in under a second in a release build.

## Result

505 of 506 styles are read. 16 of those have Guitar Mode tracks (367 slots that hold commands), which are shown, and heard only as a rough strum. The last one (`NGMADEN` in `USER02.STY`) has overwritten bytes inside its phrase pool although
its checksum is right, so it was damaged before it was saved. The importer returns it without patterns, but with its name and tempo (98).

A separately written Python decoder gave the same notes, controllers, sounds, bars and signatures for all 505. It follows
the reading of the format given here, so it checks the code and not the interpretation.

With RX noises and guitar commands, the 505 styles hold 971,062 notes in their sections. Exported to MIDI and read back, all remain, 143,954 of
them doubled. 33,194 end earlier, where a later note on the same key begins. Merging doubled notes used to leave 85%.

## Writing

A style that was opened from a bank can be saved as a bank again (`KorgStyleWriter`). **No keyboard has loaded one yet.**

What had to be known, beyond reading:

- **The 4 bytes at the end of a table entry (proved)** are a CRC over the rest of the entry, its length included: high bit first, polynomial `EDB88320`, start value 0. It fits all 1,012 entries.
  It covers the entry only, so a change to the music does not change it. A new name does.
- **The index at the end (proved)** holds the offsets of the table and of each resource from the start of the file, then `KEND` and how many there are. Right in all 13 files.
- **Phrases (proved)** are numbered in the order of first use, and none is left over. The pairs of an arrangement are in track order.
- **Compression.** Korg's streams begin with 4 to 17 plain bytes, never follow plain bytes with plain bytes, tie 1 to 3 loose bytes to the copy before them, copy at most 2,048 bytes back in the
  short form, and at most 49,119 in the long one. The app's own compressor keeps to the same steps. Its results are 1.4% larger than Korg's.

What is written:

- An untouched block keeps its bytes, compressed as they were. An edited track becomes one phrase as long as its section. Phrases of other tracks, all unknown bytes and the settings stay the same.
- In an edited track, the events that were there before keep their order within a tick. Korg's files often store a controller after a note of the same tick. A new event goes to a usual place: ends, then controllers, then
  beginnings. Three things may still differ: an end on the last tick comes one tick earlier, the spare byte that some events carry is left out, and a controller no Korg style uses is left out if it was added here, with a note.
- The velocity of a note's end stays with its note, also when the note itself is edited. A note that was added or copied takes it from an original note of that track with the same key, length and velocity, or else gets 64, and an RX noise 0.
- The app shows a note without length as one of 1 tick. In an edited track it keeps no length if it was there before and was not made longer. A copy of it gets 1 tick.
- A shorter section drops what lies past its new end. Where that takes away the end of a pitch bend or of the pedal (controller 64), one is written on the last tick. The MIDI export does the same.
- The element mask of version 5 follows the notes: a section that gets its first note is added, and one that loses its last is taken out. The mask of older versions, and the bit of any other section, stay.
- A drum pattern has no key and chord, also on an accompaniment track. One that is chosen there is not saved, and the writer says so.
- Notes of one key that overlap can end at other times, because the file does not say which end belongs to which note. The writer counts them and names the track.
- Strumming commands can get other times, be repeated or be left out, so bars can be inserted, cut and duplicated around them. Only commands and controllers that the track had in that chord variation are written, in one phrase, and only if all its phrases name the same chord. Patterns of 1 to 20 bars of 4/4 were seen, and a longer one is refused.
  Some commands set the chord for those after them, and what that does in a new place is not known, so the writer says to listen. A cleared guitar track becomes a guitar pattern without events, with its old key and chord: the 13 files hold 28 such patterns. Commands that were copied to a track
  without a guitar pattern are left out, and the writer names the track. It also says so when a section around strumming is edited.
- A Chord Table that was set in the app is written entry by entry, for as many chords as the bank's table has. Each entry must name a chord variation with notes.
- NTT and key range are written for bass and accompaniment tracks, for the whole section, where they are in the sound block (see above). Only NTT values that the 505 styles hold are taken: 0 to 3 on a bass, 0 to 3, 32 and 35 on an accompaniment. The lowest key can be 0 to 83 and the highest 33 to 127, the ends of what was seen on any track. Not every key between them was seen, and on a bass no lowest key above 36.
  The sound block `02000008` has no known place for the NTT, so there it stays. Guitar Mode tracks and drum patterns keep theirs. That these bytes mean what the names say is inferred from the banks, not from a keyboard.
- Track Type stays as the bank has it. The writer names the tracks where the mixer shows something else, as after a copy.
- A new tempo changes one byte of the settings. A new name changes the table entry of the style, and that of the settings only if both held the same name. In 136 of the 505 styles they differ, and there the settings keep theirs. The older name inside the style stays, as it does in 98 of the real styles.
- The bank holds the one style and its settings, at the place they had.

What is refused, because nothing seen shows how to do it safely: commands that were not on a guitar track before, or other notes on one, an edit to a track whose phrases were recorded in different chords, deleting a
chord variation that the Chord Table picks, the last one of a section or any in a version before 5, sections that an older style has no room for, more than 32 bars, and a style larger than the largest of the 505. The writer also refuses a bank that it can't first reproduce byte for byte.

**Checked** with the 505 styles and 74 more from 32 Pa600, Pa700 and Pa1000 files of KORG-Tools, some of them near-empty test styles. `KORG_BANKS=<folder>` runs the same test:

- All 45 files, and each of the 579 styles on its own, come back byte for byte when nothing is edited.
- 3,243 random edits (notes, tempo, sounds, names, lengths, emptied tracks, new tracks and sections) were written. Outside the edited section nothing differs, and inside it no other track does.
- One note was changed in each of 524 styles, in a track with a single phrase as long as its section. All 19,598 events of those tracks that were not on its old or new key kept their tick and order, but for ends on the last tick.
- korg-set-builder reads all 3,243: lengths, index, compression and its checksum, and 187,680 sound entries. It had to be told the number of the newer table, `05010018`, which it does not list. It read the tempo in the 1,271
  whose settings it knows. It does not read notes, so a separate Python reader did, and found the same 5.6 million notes as the app.

A second reader, written in Python from this document and the bytes, is in `scripts/sty-check`. It chose 14,499 edits of 34 kinds in the 505 styles by itself, among them bars inserted, cut and duplicated, copies from other styles, Chord Tables, NTT and key ranges. The app wrote 14,144 of them, and refused 355 with a reason: 150 without a key and chord on a new track, 158 copies whose bars, kind of track or strumming do not fit, 16 with unknown strumming commands, and 31 that would make a style larger than any seen.
In the written ones every requested change was there and nothing else differed, but for what is listed above: 4,065 overlapping notes that swapped ends, each counted by the app, and 2,412 notes without length, on keys that were edited or copied, that now have 1 tick.
All 505 untouched styles kept their bytes. An earlier run had found faults in the element mask, the ends of bends and pedals, the key and chord of drum patterns and the ends of notes. Each has a test now.

**Not proved:** that a keyboard takes such a file. In particular, whether it minds one phrase as long as the section, a changed style with the original's version history (field 6) and date (field 5), or a bank with one style.

A style that did not come from a `.STY` can't be saved this way. Its settings resource would have to be made from nothing, and apart from the tempo the content of that block is not understood. Copying one from another style
would copy someone else's work. The Pa5X's own `.STG` is another format, see [KORG-SET-FILES.md](KORG-SET-FILES.md).

## Later evidence

Controlled Pa600 and Pa700 files in `aczwink/KORG-Tools` settle three points above.

- **Element order: confirmed.** In a style with one drum note per section, positions 0 to 14 hold 60, 61, 62, 63, 64, 65, 67, 68, 72, 73, 71, 66, 74, 69, 70. The notes rise in the order Variation 1 to 4, Intro 1 to 3, Fill 1 to 4, Break, Ending 1 to 3, which is this document's order put back into panel order. The file does not say which note its author gave to which section, but files named after the sections that share a track agree for the Variations, Intro 1 and 3, and Fill 1 and 4.
- **`0D`/`0C` are RX noises, and the keyboard exports them as notes.** In the one sample that uses them and comes with the keyboard's own MIDI export, all 3 are plain note-ons there, on keys 0, 127 and 96. The importer keeps them.
- **LSB 66 to 69 are user banks** (USER03 to USER06): proved with a public set, where 1,537 of 1,583 such references find a sound.
