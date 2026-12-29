# Arranger Bench

A free Mac app for preparing samples and styles for Korg Pa arranger keyboards, from the Pa300 to the Pa5X. Drop in recordings and it finds their root keys, tunes them and maps them. Open a style and edit it in a piano roll. Then export files your keyboard can import, with the steps for your model.

**[Download the latest version](https://github.com/idangmalka/arranger-bench/releases/latest)** (macOS 14 or later, Apple Silicon and Intel)

> **Not yet tried on a real keyboard.** The exports follow Korg's manuals, and the sample formats were read back correctly by [libgig](https://www.linuxsampler.org/libgig/). Back up your keyboard before importing anything, and please [report how it goes](https://github.com/idangmalka/arranger-bench/issues). **Help > Try It on Your Keyboard** makes a small folder of test sounds, and a style for a Pa, with a one-page checklist of what you should see and hear.

This is an independent project. It is not affiliated with or endorsed by Korg or Yamaha.

## Opening it the first time

The app is not notarized by Apple, so macOS blocks it once. Open it, dismiss the warning, then go to **System Settings > Privacy & Security** and click **Open Anyway**.

## Library

Open a whole `.KST` or `.SET` folder, or only its `PCM` folder, and every recording in it is listed with its waveform. Nothing on the disk is changed.

- **Search** by name, in the recordings and the instruments together, and filter by length, loop, and mono or stereo. Press Space to listen.
- **Stereo** recordings are put back together, also when left and right lie in different banks. Where only the names suggest it, the app says "Stereo?".
- **Compressed recordings** need numbers from the set's `RAM.KMP`. The app uses that file when it is there, but this has not been tried with one from a real keyboard. Without it the app works the sound out, and lists the ones it is not sure of under **Check by Ear**. The most doubtful come first. There you can compare the possible sounds with the keys 1 to 4, keep one and go on with Return, or keep the best guess for all selected at once, and undo it. A best guess that you kept without listening stays marked, and gives way when an uncompressed copy or a better search settles the sound. Expect a long list: on one large set 4 in 10 of the compressed recordings were on it (3,315 of 8,385), and about 9 in 10 of those already had the right sound. You can use all of them without checking, but some will be wrong. With made-up sounds the best guess was right about 6 times in 7: half of the most doubtful fifth, nearly all of the least doubtful two fifths. Listening to one settles only that recording and its exact copies. Others of the same instrument are not settled with it, because that would not prove them right. A recording that is not on the list can still be wrong. How often is only an observed rate. In that set, 971 recordings that were not listed could be compared with an uncompressed copy, and none was wrong. For a harder test, the uncompressed recordings of the set were put through a copy of the encoder. The app learned from one half of the banks. In the other half, 4 of the 5,818 that were not listed were wrong. That figure flatters the app, because many of those had their other side, a copy or a namesake in the half it learned from. Of the 1,760 that had none, 4 were wrong too: about 1 in 440, which fits any rate up to about 1 in 190. It has not been tested on the set of another owner.
- **Instruments** come from the key maps of the set. Without them, the app suggests groups by name, and you check the proposal before it is made. Under each name stands the bank it begins in, because many have the same name. Before it stand its keys, if the key map or the names of all its recordings give them, or the length of a sliced loop.
- **Make** a multisample or a drum kit from any selection. If nothing in it has a clear pitch, the app offers a drum kit instead. You can also put a sliced loop back together, or export everything as WAV files with a list.

## Samples

![Sample editor](docs/samples.png)

- **Open** WAV, AIFF, FLAC, MP3 and other audio, whole folders, Korg KMP, KSF and KSC, the `.PCM` sample banks inside a `.KST` or `.SET` folder, and SF2.
  Only the first new sample is selected, and **Select New** picks them all. A recording longer than 5 minutes is asked about first.
- **Find the pitch** of recordings as you open them, with a mark on the ones worth checking by ear. A noise among notes gets a key of its own, far from the notes, and a mark. If most files have no clear pitch, all are laid out as a drum kit, one key each, and the app says so.
- **Incomplete files:** if a WAV or AIFF breaks off, the app opens what is there and says how much is missing. Files that were written without a known length, as some recorders do, are not reported, because the app cannot tell.
- **Equal names** are told apart by folder, root key or number.
- **Map** by root key, as a drum kit, or as velocity layers by loudness.
  In a drum kit, samples named after a drum go to that drum's General MIDI key: a kick to C2, a snare to D2, a closed hi-hat to F#2. The names decide this, so check them.
  Samples whose names differ only in how hard they were played, such as "soft" and "hard" or "v1" and "v2", share their keys as velocity layers. The slices of a loop keep their order. If several samples have one root key and nothing tells them apart, the app says so and offers to make layers by loudness.
- **Edit** level, attack, fades, trims and loops. You can zoom to the loop points and see the join.
- **Play** with the mouse, a MIDI keyboard, or the Mac's own keys: **Musical Typing (⌘K)** has the same keys as in Logic Pro.
  A to ' are the white keys and the row above has the black ones. Z and X change the octave, C and V the velocity, 1 and 2 bend the pitch, 3 to 8 set the modulation, and Tab is the sustain pedal.
  In the Library it plays the chosen recording on all keys, and in Styles the chosen track. The metronome is now ⇧⌘K.
- **Right-click** a piano key to choose the samples on it or to give the chosen ones that root, lowest or highest key. Right-click a sample to detect its pitch, process it or select the others.
- **My Sounds:** every multisample and drum kit you make is also kept in the app, so it is there the next time you open it, in any project. The list is at the left. Double-click a sound to open it. Projects keep their own copies, so deleting a sound from the list changes no project.
- **Use in Style** gives the sound to a track of the style: Drum, Perc, Bass or Acc 1 to 5.
- **Export** in the format that suits the job:

| Format | What arrives on the keyboard | Handwork left |
|---|---|---|
| Korg multisamples (KMP) | One multisample for each velocity layer, and for each side of a stereo sound | Combine them into a Sound. The export steps say how. |
| SoundFont (SF2) | One multisample for each velocity layer. The Pa5X manual also lists stereo. | The same, but with one file to import. Not for the Pa3X. |
| Drum kit samples | One WAV for each key and velocity layer, named by both. Several kits each get a folder of their own. For a Pa5X the names also carry the drum family, so one import brings in a whole folder. | Assign them to the keys of a Drum Kit. |
| Pa5X Sound (TX16Wx), **experimental** | A finished Sound, with key map, velocity layers and stereo samples. Needs system 1.3 or later. | Pick a name and a location. |
| WAV | Plain samples for other programs, with root key and loop inside | |

Leave **Compression** unticked when the keyboard offers it. It cannot be undone, and it fails on silent samples and very short loops.

## Styles

![Style editor](docs/styles.png)

- **Open** Korg `.STY` style banks, `.PAD` pads, Pa5X `.STG` styles with their pads, and whole `.SET` folders straight from the keyboard, MIDI files exported by a Korg, plain MIDI files, and MIDI-based Yamaha styles with their chord tables.
- **Edit** all 15 sections in a piano roll, with up to six chord variations for each Variation and two for the rest.
- **Your own sounds:** the Sound menu of each track lists My Sounds, and **Import Samples…** there turns your files into a sound and plays the track with it. The track gets it in the section on screen, in the sections where it has no notes yet, and wherever it had the same sound before. The piano roll names the keys of a drum kit after your samples.
  An exported style never holds the sounds. It names a number, and the keyboard plays the sound it has there. So export the sounds from Samples, put them on the keyboard, and type their numbers under **Bank and Program Numbers**. The checklist reminds you, and marks notes that have no sample.
- **Copy** a section, a chord variation or a single track from another style or pad file, or within the style. The app says beforehand what can't come along.
- **Insert, cut or duplicate bars** for all tracks of a section at once.
- **Event list:** every note and controller of a track with its exact position and value, to read or to change. The list button beside the piano roll shows it.
- **Chord Table, NTT and key range** can be changed, and go back into `.STY` and `.STG` files. The Mac's preview ignores the NTT and the key range.
- **A warning while you edit**, not only at export, if a Korg style can no longer be saved in its own format.
- **Record** from a MIDI keyboard or with Musical Typing (⌘K) over the loop, with metronome and quantize. Notes are recorded, but not pitch bend or modulation.
- **Preview** on other chords. This is a rough guide, not the keyboard's own chord handling.
- **Sound names** come from the set's own `.PCG` files when you open the whole folder. Built-in sounds are named after the lists in Korg's manuals for the keyboard you chose, from the Pa300 to the Pa5X. Point at a name to see its bank and program numbers. A sound that is not in the list stays a number. That includes sounds in bank 0 of a `.STG` or MIDI file, which does not say for certain what is meant, and Korg's Local sounds, whose names are not published. The app then shows what the lists say, if anything.
- **Checklist:** what is silent or only roughly played here, what to set on the keyboard, what an export for your keyboard leaves out or changes, and what differs from the original. Click a place to go there. The mixer shows the Track Type of guitar and drum tracks, and the NTT and key range of the selected one.
- **Guitar Mode** tracks of a Korg style show their strumming commands by name, such as Full Down or String 5. **Strum** plays them as plain chords, on the chord they were recorded in or the one you choose. It is a guess for the ear only, marked *approximate*, and it can be switched off. It is never saved or exported.
- **Set's sounds:** open a style from a whole `.SET` folder, and the user sounds of that set are played with its own recordings while the style runs. The app says how many tracks that is, and also when it cannot read the set's sounds. It follows keys, velocities and tuning, but not filters, envelopes, effects or pan, so it is a rough picture too. A sound that also uses the keyboard's built-in samples, or a bank that is missing, stays with the Mac's sounds. A drum kit is taken key by key. This is only for listening, and a saved project does not keep it. If a sound is louder in the set than a file can hold, the whole sound is played a little softer, so that nothing is cut off.
- **Export** a MIDI file with Korg's section markers, plus a text file listing what to set on the keyboard.
- **Save as a Korg style bank (experimental).** A style you opened from a `.STY` bank can go back into that format, with everything you did not change kept as it was. Nobody has loaded one on a keyboard yet. See [below](#a-style-as-a-korg-bank-experimental).
- **Save as a Pa5X style (experimental).** The same for a style you opened from a `.STG` file. Nobody has loaded one on a keyboard yet. See [below](#a-pa5x-style-experimental).

Apart from your own sounds, all other playback uses the Mac's built-in General MIDI sounds, so a style will sound different on the keyboard.

## Getting files onto the keyboard

### From the keyboard to the Mac

Use a USB stick formatted as FAT32 or FAT16. How you save depends on the model:

| | Pa5X | Pa4X, Pa1000, Pa700, Pa3X, Pa900, Pa600, Pa300 |
|---|---|---|
| Save your data | **FILE > Internal**, select what you want, then **Save** in the page menu, and **Create New .KST** for the target | **Media > Save**, touch **New SET**, and save into it |
| What you get | a `.KST` folder | a `.SET` folder |
| One style as MIDI | **Style Edit > Menu > Import/Export > Export SMF**, then **Execute**. It is always the whole style. | **Style Record**, Export SMF page, then **hold SHIFT** and touch **Execute**. Without SHIFT you get one section only. |

Factory styles are not part of a normal save, so copy one to a User location first.

Then open the whole folder, not single files from it. The parts of one recording can lie in different banks, and the key map is in a file of its own.

| In the folder | Opens? |
|---|---|
| `.STY` style banks (`.SET`) | Yes |
| `.STG` styles (`.KST`) | **Experimental.** The format was worked out without Korg's help, from three real styles. Compare with the keyboard. A MIDI export is the safer way. Open one `.STG` on its own to see the pads inside it too. |
| `.PCM` sample banks | Yes. For compressed samples the app has to work out missing numbers when the set's `RAM.KMP` is not there, and marks the ones it is not sure of. |
| `.PAD` pads (`.SET`) | Yes. The Pa5X's own `.PDC` pad files do not open, only pads that are part of a `.STG` style. |
| `.PCG` Sounds | Only their names, to show which sound a style uses |
| Keyboard Sets, SongBook, global settings | No |

### From the Mac to the keyboard

> **Before you load a whole `.KST` that holds samples: it deletes every user sample already in the keyboard.** This is how the Pa5X works, not something this app does. Save your own samples first, or load single Sounds from the folder instead. Arranger Bench never writes a `.KST`. Its files are *imported*, which adds to what is there. The one exception is the experimental style bank below, a `.SET` folder from which you load a single style.

Click **Export** and choose your model. The app says what it will write, then every danger on that model with a warning mark, then what is left out or changed. Click a line to read more. If a multisample or a Korg sample gets another name in the files, for example one in Hebrew letters, the app and the text file say which name to look for. **Steps on the Keyboard** shows the import steps for that model. The steps are saved beside the export as a text file. No hidden “._” files are left on a USB stick, unless one holds something of yours, such as a Finder tag. The app covers the Pa5X, Pa4X, Pa1000, Pa700, Pa3X, Pa900, Pa600 and Pa300, plus KRONOS and Triton for samples. A KRONOS forgets loaded samples when you switch it off.

A style's tempo, track volumes, chord table and Key/Chord do not travel in a whole-style import. The text file lists the ones the app knows, so you can set them by hand. For a Korg style it also repeats what the original file asked for, such as NTT, key ranges and sounds that come from the set.

Korg styles often hit one key twice at the same moment. All hits are exported. To thin them out, use **Delete > Duplicate Notes** in the keyboard's style editor.

**File > Export This Chord Variation** writes one chord variation. The keyboard then replaces all 8 tracks of the chord variation you choose there. On a Pa5X, pick **Generic MIDI file** as the file type. This file also carries the track volumes, which the Pa5X reads if you tick **Import track parameter (initialization)**.

### A style as a Korg bank (experimental)

**Not yet tried on a keyboard.** Make a backup first, and load the one style, never the whole `.SET` folder.

If the style came from a `.STY` bank, choose **Korg style bank** under Format in the export window. You get a new `.SET` folder with only that style. The original file is never changed.

- **Saved:** notes, controllers, sounds, expression, bars, time signature, tempo, name, the key and chord of a track, the Chord Table, and the NTT and key range of a track. For the NTT the app offers only values found in public Korg styles, and for the key range only limits between the lowest and the highest found there. The oldest kind of bank has no known place for the NTT, so there it stays.
- **Kept as it was:** everything else, also what the app does not show, such as effects. That includes the Track Type of each track, and all settings of Guitar Mode tracks.
- **Not saved:** mixer volumes. The app says so.
- **Not copied:** strumming commands, when you copy a section to a place where the original has no Guitar Mode track. Tempo changes inside a section are not copied either. A whole section brings its Chord Table, a single chord variation does not. The app names the places.
- **Not in the folder:** user sounds and samples that the style plays. They must already be on the keyboard.
- **Refused, with the reason:** what the app can't do safely. For example, strumming commands that a Guitar Mode track did not have before, new notes on an empty one, or a style larger than any seen. The commands a track has can be moved, repeated and cut, and so can the bars around them. Whether the keyboard's guitar then plays them well can only be heard there.

| Keyboard | What Korg's manual says about loading such a folder |
|---|---|
| Pa5X | Not directly. **File > Menu > Data Conversion** makes a `.KST` folder from it first. Korg says it can only convert data created with a Pa4X. Other data may work, but may behave in unexpected ways. |
| Pa4X | Loads its own styles, and those of the Pa3X, Pa900, Pa600, Pa300 and older models |
| Pa1000, Pa700 | Load their own and each other's styles, and those of the Pa4X, Pa3X, Pa900, Pa600, Pa300 and older models |
| Pa900 | Loads its own styles, and those of the Pa3X, Pa600 and older models |
| Pa600 | Loads its own styles, and those of the Pa3X and older models |
| Pa300 | Loads its own styles, and those of the Pa3X, Pa900, Pa600 and older models |
| Pa3X | Loads its own styles, and those of older models |

### A Pa5X style (experimental)

**Not yet tried on a keyboard.** Make a backup first, and save to an empty User location.

If the style came from a `.STG` file, choose Pa5X as the keyboard and **Pa5X style (.STG)** under Format in the export window. You get a new `.STG` file. The file you opened is never changed.

- **Saved:** notes, controllers, sounds, volume, expression, bars, tempo, name, the key and chord of a track, the Chord Table, the NTT and key range of a track, and chord variations or sections you add, copy, clear or delete.
- **Kept as it was:** everything else, also what the app does not show, such as effects, Keyboard Sets, pads and the chord progression of an intro or ending.
- **Changed along with your edit:** each track has a Chord Table of its own. If you change the table of a section, all its tracks follow the new one. If two chord variations shared a pattern and you change one, the app gives it its own pattern and points the right chords to it. The export window lists it. Where tracks choose their patterns in different ways, an edit can also be heard on chords for which the app shows something else. The keyboard notes name those tracks and chords.
- **Said, not done:** user sounds and samples are not in the file. If you delete a chord variation that some chords still choose, the keyboard is silent on those chords.
- **Refused, with the reason:** another time signature, strumming commands that a Guitar Mode track did not have before, RX noises, more than 32 bars, an original key with a sharp or flat that this file spells nowhere, and a new track or section when the style has nothing like it to show how one is stored.

You can try the file without loading it: put it in an ordinary folder on a USB stick, touch the style's name on the keyboard, then **Drives**, and open it from there. Nothing in the memory changes until you choose **Save Style**.

## What it cannot do

- Save a style that did not come from a `.STY` bank or a `.STG` file in Korg's own format, turn one of these formats into the other, or save `.KST` folders. Those styles go back to the keyboard as MIDI files.
- Play a Korg style's Guitar Mode tracks as the keyboard does. They hold strumming commands, and Korg does not publish how its virtual guitar turns them into notes. The app's own strum takes simple fingerings and leaves out what Korg does not describe: Mute Body, the double strums, chord shapes and RX noises. The commands are shown, kept and exported as the notes that record them. Set the Track Type to Guitar on the keyboard. Nobody has tried that import on a keyboard yet.
- Open the Sounds and Drum Kits in Korg `.PCG` files. Their names are read, and with a whole set the app follows them to the recordings for the preview. It does not show or change them. Sounds saved by a Pa5X are not understood: only their names.
- Play RX noises, such as string squeaks. They are kept and exported, but only the keyboard has their sounds.
- Read compressed KSF files, or samples split across disks.
- Use SF2 envelopes, filters and modulators.
- Slice audio loops.
- Open more than two channels of a recording. It opens the first two as left and right, and says so.

## How it reads Korg styles

Korg does not publish the `.STY` format. [docs/KORG-STY-FORMAT.md](docs/KORG-STY-FORMAT.md) describes what was worked out from 506 real styles, and marks what is proved and what is a good guess. The least certain part is which section is Break and which are Fill 3 and 4. The container layout comes from [korg-set-builder](https://github.com/e0534131896-eng/korg-set-builder) (MIT). What is known about the Pa5X's `.STG` is in [docs/KORG-SET-FILES.md](docs/KORG-SET-FILES.md).

## Building it yourself

You need Xcode 16 or later.

```sh
./scripts/build-app.sh   # writes "dist/Arranger Bench.app"
./scripts/test.sh        # runs the tests
```

`Sources/BenchCore` holds the file formats, pitch detection and playback, and can be used as a Swift package on its own. `Sources/ArrangerBench` holds the interface.

## License

[MIT](LICENSE). See also the [third-party notices](THIRD-PARTY.md).
