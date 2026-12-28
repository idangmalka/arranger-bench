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

Table entry: length (2), field count (2), fields of id (2), length (2), bytes, then 4 unknown bytes. Field 0 is type,
bank, position. Field 2 is the name, in 28 bytes. Type 2 is a style (`06000030`), type 7 its settings (`09......`).
The two share bank and position (506 of 506). The name here is the current one; the name inside the style can be stale.

korg-set-builder also documents tables `05000018` (24 bytes: name 18, type, bank, position, 3 more) and `05010118`.
The importer accepts both, but no sample had them.

If bit `20` of a resource tag is set, the body is compressed: `OC31` or `OC32`, unpacked size (4, **little-endian**),
an LZ77 stream, and the XOR of all unpacked bytes. All 1012 resources unpack with the right size and checksum. All are OC31.

## Style

The unpacked body is a tree of the same chunks. Bit `08` in a tag marks a leaf.

```
01vv0000                 vv = version: 0, 2, 4 or 5
  010x0x08               name length (1), name, 3 unknown bytes, element mask (2), more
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
| `0D key vel`, `0C key vel` | a second kind of note on and off; see below |

The last byte of each two-value event also has its top bit set. Event code bit `40` means a MIDI channel byte follows
the code. At the start of a phrase it is 8 for Bass, 9 for Drum, 10 for Perc and 11 to 15 for the accompaniment tracks.

All 23,532 phrases and 20,513 arrangements in the 505 intact styles parse to the last byte, and the deltas add up to
the stated length in every one. All 743,795 note-ons have a note-off in the same phrase.

**Resolution: 384 ticks per quarter (proved).** 20,512 of 20,513 arrangements are a whole number of bars in their own
time signature, over 13 signatures. The exception is one two-beat part in 4/4.

### Phrases (proved, except where marked)

The tag gives the kind: `02000008` drum, `03000008` bass, `04000008` accompaniment, `05010008` or `05000108` guitar.
Drum phrases have no tail. The others end with chord type (1) and key (1, 0 = C): what the phrase was recorded in.

Chord types confirmed by the notes, as intervals above the key: 0 major, 2 major 7, 7 minor, 9 minor 7, 12 dominant 7.
For example 0, 3 and 7 semitones make up 80% of the accompaniment notes under type 7, and 0, 4 and 7 make up 85% under
type 0. The root alone is 62 to 71% of bass notes. Other types exist and are not identified. `FF` seems to mean none.

Drum keys behave like General MIDI: kick (36) gathers on beats 1 and 3, snare (40) and clap (39) on 2 and 4, open
hi-hat (46) off the beat.

### Arrangements (proved, except where marked)

Tail: slot count n (1), then n pairs of kind (1: 0 drum, 1 bass, 2 accompaniment, 3 guitar) and track
(1: Drum, Perc, Bass, Acc 1 to 5).

Each arrangement takes the next n numbers from the slot list. All 41,093 slots are used up exactly, and the kind of
the pair always matches the tag of the phrase. A drum phrase may sit on an accompaniment track.

Messages (`09 7E`): `03 i 00 00` starts local slot i, `04 i` stops it. Two slots never play at once on a track. 98%
of slots play for exactly the length of their phrase. The rest play longer, which is read as **repeating (inferred)**.
`02 p` or `02 p 00 00` is read as **tempo in percent (inferred)**: it occurs only at positions 8, 9 and 12 and mostly falls from
100 or just below to between 61 and 95.

### Elements

Setup: chord variation mask (1; bit 0 = CV1, and its bit count always matches), one extra byte in versions 0 and 2
only, then the time signature (1: beats × 8 + log2 of the unit). A table of 22 or 24 small values follows,
probably the Chord Table (inferred).

Version 5 always has 15 elements. Older versions store only those in the element mask (bit count matches in 76 of 76).

| Position | Element | Status |
|---|---|---|
| 0-3 | Variation 1-4 | proved as a group: the only ones with 6 chord variations; the order 1 to 4 is assumed |
| 4, 5 / 6, 7 / 8, 9 | Intro 1, 2 / Fill 1, 2 / Ending 1, 2 | inferred from lengths, tempo slowdowns, a shared setup value |
| 10 | Break | inferred, **the least certain**: usually one bar; fewest notes of the fill-like slots in 4 of 7 factory-derived styles; older than 13 and 14 |
| 11 | Intro 3 / Count In | inferred: usually one bar, few notes, mostly drums |
| 12 | Ending 3 | inferred: short, slows down, own setup value |
| 13, 14 | Fill 3, 4 | inferred: same setup value as Fill 1, 2; only in version 5; note counts often rise through 6, 7, 13, 14 |

If the Break reading is wrong, the content of Break, Fill 3 and Fill 4 is swapped among them. Nothing else changes.

Sounds: 8 tracks of 6 bytes: volume or expression, bank MSB, bank LSB, program, lowest key, highest key. The banks
and programs are proved (drum banks on Drum and Perc, basses on Bass). That the first byte is what the keyboard calls
Expression, and the last two the key range, is inferred.

## Tempo

In the settings resource, one byte in beats per minute: offset 17 of leaf `00000008` or `00010008`; offset 7 of
`04000108`; or, in `04020008`, after 8 bytes, two zero-terminated strings, and a counted string with its zero, one
flag byte then the tempo. The last two sit in `00000000` / `01000000`. All 506 values lie between 57 and 192. The byte
before is 1 in 22 styles; it is a flag, not a high byte, as a ballad would otherwise play at 313.

## Not imported

- **Guitar phrases.** Their keys are strum and string commands (inferred), not pitches. The track is left empty.
- **`0D`/`0C` notes** (8,289 of them). Mostly keys 96 to 127, probably RX noises.
- Tempo changes inside a part, the chord table, key ranges, effects, STS and pads.

The importer reports the first three, and the recorded key and chord, for each style.

## Result

505 of 506 styles import. The other (`NGMADEN` in `USER02.STY`) has overwritten bytes inside its phrase pool although
its checksum is right, so it was damaged before it was saved. The importer returns it empty with a note. A separate
Python decoder gave identical notes, controllers, sounds, bars and signatures for all 505, but it was written from
the same reading of the format, so it checks the code and not the interpretation.
