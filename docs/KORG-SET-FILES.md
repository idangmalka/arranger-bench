# The other files in a Korg set

Companion to [KORG-STY-FORMAT.md](KORG-STY-FORMAT.md). **Proved** means checked on every item of the files named below. **Reported** means taken from public descriptions of files that were not available here.

Evidence: one public Pa4X set (`hawyar/korg-set`, 53 files without its audio) and the controlled Pa600, Pa700 and Pa1000 test sets of `aczwink/KORG-Tools`. No Pa5X file was available.

## Up to the Pa4X: `.SET`

All of these use the container and compression of a style bank.

| File | Kind | Content | Read |
|---|---|---|---|
| `SOUND/*.PCG` | 4 | Sounds and drum kits | names, addresses, links to multisamples and drum samples |
| `KEYBOARDSET/*.PRF`, `PERFORM/*.PRF` | 1 | Keyboard Sets | name and four sounds |
| `PAD/*.PAD` | 9 | pads | everything a style gives |
| `SONGBOOK/SONGDB.SBD/*.SBD` | 11, with 7 for the settings | songs | name, genre, artist, tempo |
| `MULTISMP/RAM.KMP` | 5 | samples, drum samples, zones, multisamples | everything listed below |
| `GLOBAL/*`, `VOICEPRESET/*` | 3, 10, 15 | settings | no |

**Sound addresses (proved).** `USERnn.PCG` answers to bank 121, LSB 63 + nn. `USERDKnn.PCG` answers to bank 120, LSB 63 + nn. The program is the place in the bank.

**Sounds (proved).** Versions `0700 00/02/03` and `10 00/01/02/03` follow korg-set-builder. Versions `10 05` and `10 06` have a head of 313 bytes, then 198 or 200 bytes per oscillator. An oscillator starts with two references of 15 bytes: identity (8), number (2), source (1: 1 = user), 4 more; then delay, velocity switch, lowest and highest velocity, lowest and highest key. A kit has one oscillator, 128 keys of 20 bytes, one byte, a count (top bit: identities present), then layers of 24 + 8 bytes. Follow the identity, because the number is often stale.

**Pads (proved).** A pad is a style with the tag `0C` instead of `06`. The music is in Variation 1, and its place is always the first track, whatever the kind of pattern.

**SongBook (proved, one layout).** Leaf `00000008`: `03`, genre, zero, artist, zero, tempo.

**RAM.KMP `1105` (proved).** Version (2), four counts (2 each), then samples of 111 bytes, drum samples of 48, zones of 20 and multisamples of 166.

- Sample: name at 80 (16), identity at 96 (8). The two compression numbers are at 60 and 62, signed, divided by 16384.
- Drum sample: left and right sample (2 each), identity at 40.
- Zone: sample (2), top key at 3, original key at 4.
- Multisample: name at 2 (24), first zone at 26, zone of each key at 28 (128), number of zones at 156, identity at 158.

## Pa5X: `.KST`

The Pa5X manual lists `.STG` for a style, `.KSC` for a Keyboard Set, `.PDC` for a pad and `.CSC` for a chord sequence, one item per file. The layout is **reported** by two independent projects that agree, `Hogzzmeade/pa5x-set-tool` and `phamgia75/AIArranger`. Only the facts were used, no code.

`Root`, zero, `01`, zero, length (4), then nodes: `Branch` or `Leaf`, zero, name, zero, length (4), content. The leaves are MIDI files (384 ticks per quarter) and XML. A style's patterns are in `Main.ssn / … / <name>.stc / Main.ssn / Var1.scn / Bass.pdc / Main.mid`. The first MIDI track is a set-up bar with the sound, and the music starts where it ends.

**Chord variations (reported by one project only).** Tracks 2 to 7 of a clip's `Main.mid` are chord variations 1 to 6. One that was not recorded is an empty track if a later one follows. `ClipDescription.xml` holds a `CHORD_TABLE` with 24 chord types, each with the variation that plays it (`<Min cv="2"/>`), and an `ORIGINAL_CHORD` with key and chord for each variation. The order of the table's names here follows the older styles, and that the key counts from C = 0 is assumed. Time signatures store the unit as a power of two.

The reader expects this shape: at most 6 filled tracks for a Variation and 2 for the other elements, no notes in the set-up track or before its end, each track once, and a readable `ClipDescription.xml` beside every track with notes, because only that tells strumming commands from notes. `SceneDescription.xml` must be readable if it is there; without a time signature 4/4 is assumed and a note says so. Any other section comes back empty and is named in the notes. A Chord Table with an unknown name or number is not used, and chords it gives to a variation without notes are listed. If the tracks of one section have different lengths, that is reported too, because whether the keyboard repeats the short ones is not known.

`.PDC` pads and `.KSC` Keyboard Sets are recognised but not opened: no real file was available.

`SOUND/*.PCG`, `PCM/*.PCM` and `RAM.KMP` stay in the older container. `RAM.KMP` is reported as `11080018`: version `0103`, four counts of 4 bytes, then records of 122, 126, 16 and 176 bytes.

The place of the two compression numbers in the 122 bytes is unknown, so the reader searches for it: the one place that holds a stable filter in every compressed sample and zeros in every plain one. Only samples from banks that were read take part. The same search on two real Pa4X files gives the known place (60), also with parts of the samples missing.

## What a folder holds

`KorgFolder` looks at the first bytes and not at the extension, because `.KMP` and `.KSC` mean other things on a Triton. `01000114` is a Pa bank, and the types in its table of contents say which. `Root`, zero, `01`, zero is a Pa5X file. Other versions of either are not opened. Hidden files, such as the `._RAM01.PCM` a Mac leaves on a stick, are skipped. A link to a folder is followed if it was given itself, but not if it lies inside another folder.
