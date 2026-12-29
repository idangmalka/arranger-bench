# The other files in a Korg set

Companion to [KORG-STY-FORMAT.md](KORG-STY-FORMAT.md). **Proved** means checked on every item of the files named below. **Reported** means taken from public descriptions of files that were not available here.

Evidence: one public Pa4X set (`hawyar/korg-set`, 53 files without its audio) and the controlled Pa600, Pa700 and Pa1000 test sets of `aczwink/KORG-Tools`. For the Pa5X, three styles and one Keyboard Set that owners made.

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

**From a sound to its recordings (proved up to the Pa4X).** The identity in an oscillator is the one of a multisample in `RAM.KMP`, and the identity in a kit's layer is the one of a drum sample there. Both lead to samples, and a sample's identity is the first 8 bytes of its header in the PCM banks. Checked on two public sets. In one from a Pa600, complete with its banks, every user multisample was found, and all 6 that could be measured without an octave change were in tune. In one from a Pa4X, 973 of 1,091 references had their multisample; 47 of the others were all zeros.

- The four bytes after the source are level (0 to 127), reversed, start offset, and one unknown. Older versions leave out the last ones.
- Counted from the end of the two references: delay 0, velocity switch 1, lowest and highest velocity 2 and 3, lowest and highest key 4 and 5, trigger mode 7. In `10 05` and `10 06`, octave 37, transposition 38 (both signed) and tuning in cents 39 (2, signed). In `10 02` and `10 03` those are 2 lower. The octave is proved by pitch: of four reeds of one accordion sound, two came from 24 semitones off to 0, one landed an octave above and one an octave below. No sound with a transposition could be measured.
- The first reference plays from the velocity switch up, the second below it. Trigger modes: 0 normal, 2 not legato, 9 random. A delay of 97 or more is not a time: the oscillator sounds when the key is let go.
- A kit's key: first layer (2), then the number of layers at 2, and from 10 on the top velocity of each. The table of `10 05` and `10 06` begins one byte later than the oscillator ends, and there the last two are at 4 and 12.
- A kit's layer: bank (0 is built in), reversed, number (2), level, transposition, tuning. The level is relative, and its curve is not known.
- **Not proved:** a Pa5X writes its sounds in a newer version, and no such file was at hand. The app reads only their names.

**Pads (proved).** A pad is a style with the tag `0C` instead of `06`. The music is in Variation 1, and its place is always the first track, whatever the kind of pattern.

**SongBook (proved, one layout).** Leaf `00000008`: `03`, genre, zero, artist, zero, tempo.

**RAM.KMP `1105` (proved).** Version (2), four counts (2 each), then samples of 111 bytes, drum samples of 48, zones of 20 and multisamples of 166.

- Sample: name at 80 (16), identity at 96 (8). The two compression numbers are at 60 and 62, signed, divided by 16384.
- Drum sample: left and right sample (2 each), identity at 40.
- Zone: sample (2), top key at 3, original key at 4.
- Multisample: name at 2 (24), first zone at 26, zone of each key at 28 (128), number of zones at 156, identity at 158.

## Pa5X: `.KST`

The Pa5X manual lists `.STG` for a style, `.KSC` for a Keyboard Set, `.PDC` for a pad and `.CSC` for a chord sequence, one item per file. The layout was first **reported** by two independent projects that agree, `Hogzzmeade/pa5x-set-tool` and `phamgia75/AIArranger`. Only the facts were used, no code. Then it was checked with three `.STG` and one `.KSC` that owners of a Pa5X made. Those files are private, so only facts about the format are given here. **Proved** below means true for every item of these four files. That is little: 22 sections and 148 patterns.

### The tree (proved)

`Root`, zero, `01`, zero, length (4), then nodes: `Branch` or `Leaf`, zero, name, zero, length (4), content. The leaves are MIDI files (384 ticks per quarter) and XML.

| Place | Content |
|---|---|
| `StageDescription.xml` | tempo in microseconds per quarter (`Tempo value`), and the settings of the tracks |
| `Main.ssn / SongStyle1.scn / <name>.stc` | the style |
| `… / <name>.stc / ClipDescription.xml`, `MFX.mid` | the tempo again (`Tempo bpm`, whole), and the effects |
| `… / <name>.stc / Main.ssn / Var1.scn / Bass.pdc` | one track of one section: `Main.mid` and `ClipDescription.xml` |
| `… / SessionDescription.xml`, `SceneDescription.xml` | lists of what lies beside them, with `RESOURCE` lines |
| `Main.ssn / SongStyle1.scn / *.pdc`, or `Main.ssn / PadSet1.scn / *.pdc` | the style's own pads |
| `Main.ssn / … / *.ksc` | its Keyboard Sets |

A name is given twice: by the node, and by the `RESOURCE` line in the list beside it.

**Sections.** In the list, each has a number (`scenenum`) and a role: `Intro1` 1, 4. `Intro2` 2, 5. `CountIn` (Intro 3) 3, 11. `Var1` to `Var4` 4 to 7, 0 to 3. `Fill1` 8, 6. `Fill2` 9, 7. `Fill3` 10, 13. `Fill4` 11, 14. `Break` 12, 10. `End1` 13, 8. `End2` 14, 9. `End3` 15, 12. A style need not have all of them. In a section, Bass is track 1, then Drum, Perc and Acc1 to Acc5.

**Patterns.** The first MIDI track of `Main.mid` is a set-up bar with the sound, volume, expression, other controllers, the tempo and Korg SysEx (`42 7F 78 …`). The music starts where it ends. Tracks 2 to 7 are chord variations 1 to 6. One that was not recorded is an empty track if a later one follows. Up to two chord variations were seen. That it goes on to six is **reported**. Time signatures store the unit as a power of two.

**Chord Table.** Each track has its own, in its `ClipDescription.xml`: 24 chord types, each with the chord variation that plays it (`<Min cv="2"/>`). So the tracks choose on their own, and drums recorded once can play on every chord. In these files all tracks of a section have the same table, and it can name a chord variation the track does not have.

**NTT and key range.** The same file has `NTT` with a value of 0 to 3, `NTR` with 0 or 1, `KeyLow`, `KeyHigh` and `KeyRange`, which is always `enabled`. They are one for all chord variations of a track, and drum patterns have none. The key limits seen, 0 or 21 and 80, 108 or 127, are plain MIDI keys. **Inferred:** `NTR` 1 is Korg's Fixed type and `NTT` the table within it, in the order of the manual. A `.STY` bank has one number for both, with 32 for Fixed, and the same values. `NTR` 1 was seen only with `NTT` 0. No keyboard has confirmed it.

**Original chord.** `ORIGINAL_CHORD` holds a `CV1`, `CV2` and so on with `root` and `chord`, and is empty if nothing was set. The root is a letter. Only `A` and `C` were seen. **How a sharp or flat is spelled is not proved.** The reader takes `#`, `b` and their signs in Unicode, and also a number from C = 0.

**Chord progression.** A section can hold `Chords.csc`. Its `Main.mid` has a set-up bar too, and then text events such as `B 6 / F#`. The app says what they are, but plays the section as recorded.

**Keyboard Sets.** A `.KSC` holds `Lower.mid`, `Upper1.mid` to `Upper3.mid` and `MFX.mid`, each with a set-up bar. They lie at the top, or as `Main.ssn / RTTracks.scn / Lower.plc / Main.mid`. Both forms were seen inside styles.

### What the reader does

It expects at most 6 filled tracks for a Variation and 2 for the other elements, no notes in the set-up track or before its end, each track once, and a readable `ClipDescription.xml` beside every track with notes, because only that tells strumming commands from notes. `SceneDescription.xml` must be readable if it is there; without a time signature 4/4 is assumed and a note says so. Any other section comes back empty and is named in the notes.

- **Tables that differ.** For each chord it takes the chord variation that shows best what the tracks play. A track that plays the pattern of another one is shown there too, and the notes say which. If the tracks make more mixes than can be shown, the section is named, and the chords stay visible.
- A Chord Table with an unknown name or number is not used, and chords it gives to a variation without notes are listed.
- A track with several patterns but no Chord Table, or one without a table beside tracks that choose, is named. What the keyboard does with it is not known; the app assumes pattern 1 on every chord. No such track was seen in a real file.
- Controllers in a pattern without notes are read and shown with their track. Real files have many. If the chord variation is empty, or shows the pattern of another one, they are not shown, and the writer says so when an edit replaces them.
- If the tracks of one section have different lengths, that is reported too, because whether the keyboard repeats the short ones is not known.

A `.PDC` on its own is recognised but not opened, because no real file was available. Pads inside a style are read. A `.KSC` is not opened by the app.

### Writing a `.STG` (experimental)

The app keeps the file a style came from and changes only what was edited. The rules, all taken from the files above:

- Every byte that is not understood stays. An edited pattern keeps its other events, their order and their bytes. Lengths are counted anew.
- A pattern that two chord variations share is split when only one of them is edited, and the Chord Table of that track follows. A chord on which the track played something else than is shown is left alone. If its music changes all the same, because it plays the pattern that was edited, the app names the track and the chord. If the tables can't be made to fit this way, the edited tracks first take all chords of their chord variation, and if that is not enough, all tracks of the section get the table shown on screen, and the app says so.
- A Chord Table that was set in the app goes to every track of the section, because the app shows one for all of them. A track whose table can't be read makes the writer refuse.
- Strumming on a Guitar Mode track can get other times, be repeated or be left out, but only with commands and controllers that the track had in that chord variation. The three real files have no such track, so this rests on made-up ones.
- NTT and key range go into the tags that carry their names. The writer takes only NTT values seen on such a track, 0, 1 and 3 on Bass and 0 to 3 and Fixed/Chord on an accompaniment, and the key limits seen in the older `.STY` banks. Where the chord variations of a section disagree, the file keeps its own, and the app says so.
- A new track or section is built like one the same file has, in the same time signature, with its settings. The lists get their lines.
- A new tempo goes into both places and into every set-up bar that held the old one.
- The result is read again before it is saved. Notes, controllers, sounds, chords and what each chord plays must be what was asked for, or nothing is written.

**Checked.** `STG_FILES=<folder>` and `BENCH_STG=<new folder>` run the same tests.

- The three real styles come back byte for byte when nothing is edited, 447,895 bytes in all. A separate reader in Python finds the same 3,032 notes in them.
- 8,000 made-up styles were edited at random (notes, controllers, sounds, volume, original chords, tempo, names, lengths, cleared, deleted and added chord variations, copied sections) and written. Both the app and `scripts/check-stg.py`, which shares no code with it, read back what was asked for, and the same for each chord. A chord that the original plays in another way than it is shown stayed as it was or was named, and so did controllers in patterns without notes. In 143 of the styles all tracks had to get one table. Nothing else had changed.
- 4,000 more were edited with the later jobs among the rest: bars inserted, cut and duplicated, sections, chord variations and tracks copied within a style and from another file, Chord Tables, strumming, NTT and key ranges. The Python script works out from the music before what 1,821 bar jobs, 630 copies, 478 new Chord Tables and 1,134 new NTTs or key ranges have to give, and found all of it. When one number in a job was changed on purpose, it noticed all 623 times. Styles that could not be written were refused with a reason, about 1 in 10.
- The Python reader noticed 1,791 of 1,800 single bits that were changed on purpose. Most of those it missed can't be heard, such as the speed at which a key is released.

**Not proved:** that a keyboard takes such a file. No real style was edited, because their makers do not allow it. Also open are the spelling of sharps and flats (the writer uses only a spelling that the file itself has), more than two chord variations, how a Guitar Mode track takes its commands in new places, RX noises, which the writer refuses, and whether the SysEx in a set-up bar has to match the sound.

**Why other styles can't be saved this way.** A style made in the app, or opened from MIDI or `.STY`, would need the rest of the file made from nothing: about 25 elements with 47 settings in `StageDescription.xml`, 250 to 350 bytes of effect data in `MFX.mid`, the SysEx of every set-up bar, and Keyboard Sets. What these mean is not known, so the file could only be guessed, and no test here could tell whether the guess is right. Taking them from another style would copy someone else's work.

`SOUND/*.PCG`, `PCM/*.PCM` and `RAM.KMP` stay in the older container. `RAM.KMP` is reported as `11080018`: version `0103`, four counts of 4 bytes, then records of 122, 126, 16 and 176 bytes.

The place of the two compression numbers in the 122 bytes is unknown, so the reader searches for it: the one place that holds a stable filter in every compressed sample and zeros in every plain one. Only samples from banks that were read take part. The same search on two real Pa4X files gives the known place (60), also with parts of the samples missing.

## What a folder holds

`KorgFolder` looks at the first bytes and not at the extension, because `.KMP` and `.KSC` mean other things on a Triton. `01000114` is a Pa bank, and the types in its table of contents say which. `Root`, zero, `01`, zero is a Pa5X file. Other versions of either are not opened. Hidden files, such as the `._RAM01.PCM` a Mac leaves on a stick, are skipped. A link to a folder is followed if it was given itself, but not if it lies inside another folder.
