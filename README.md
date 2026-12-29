# Arranger Bench

A free Mac app for preparing samples and styles for Korg Pa arranger keyboards, from the Pa300 to the Pa5X. Drop in recordings and it finds their root keys, tunes them and maps them. Open a style and edit it in a piano roll. Then export files your keyboard can import, with the steps for your model.

**[Download the latest version](https://github.com/idangmalka/arranger-bench/releases/latest)** (macOS 14 or later, Apple Silicon and Intel)

> **Not yet tried on a real keyboard.** The exports follow Korg's manuals, and the sample formats were read back correctly by [libgig](https://www.linuxsampler.org/libgig/). Back up your keyboard before importing anything, and please [report how it goes](https://github.com/idangmalka/arranger-bench/issues).

This is an independent project. It is not affiliated with or endorsed by Korg or Yamaha.

## Opening it the first time

The app is not notarized by Apple, so macOS blocks it once. Open it, dismiss the warning, then go to **System Settings > Privacy & Security** and click **Open Anyway**.

## Library

Open a whole `.KST` or `.SET` folder, or only its `PCM` folder, and every recording in it is listed. Nothing on the disk is changed.

- **Search** by name, and filter by length, loop, and mono or stereo. Press Space to listen.
- **Stereo** recordings are put back together, also when left and right lie in different banks. Where only the names suggest it, the app says "Stereo?".
- **Compressed recordings** need numbers from the set's `RAM.KMP`. The app uses that file when it is there, but this has not been tried with one from a real keyboard. Without it the app works the sound out, and lists the ones it is not sure of under **Check by Ear**. There you can compare the possible sounds and keep the right one.
- **Instruments** come from the key maps of the set. Without them, the app suggests groups by name, and you check the proposal before it is made.
- **Make** a multisample or a drum kit from any selection, put a sliced loop back together, or export everything as WAV files with a list.

## Samples

![Sample editor](docs/samples.png)

- **Open** WAV, AIFF, FLAC, MP3 and other audio, whole folders, Korg KMP, KSF and KSC, the `.PCM` sample banks inside a `.KST` or `.SET` folder, and SF2.
- **Find the pitch** of recordings as you open them, with a mark on the ones worth checking by ear.
- **Map** by root key, as a drum kit, or as velocity layers by loudness.
- **Edit** level, attack, fades, trims and loops. You can zoom to the loop points and see the join.
- **Play** with the mouse or a MIDI keyboard.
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

- **Open** Korg `.STY` style banks, `.PAD` pads and whole `.SET` folders straight from the keyboard, MIDI files exported by a Korg, plain MIDI files, and MIDI-based Yamaha styles with their chord tables.
- **Edit** all 15 sections in a piano roll, with up to six chord variations for each Variation and two for the rest.
- **Record** from a MIDI keyboard over the loop, with metronome and quantize.
- **Preview** on other chords. This is a rough guide, not the keyboard's own chord handling.
- **Sound names** come from the set's own `.PCG` files when you open the whole folder.
- **Export** a MIDI file with Korg's section markers, plus a text file listing what to set on the keyboard.

Playback uses the Mac's built-in General MIDI sounds, so a style will sound different on the keyboard.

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
| `.STG` styles (`.KST`) | **Experimental.** The format was worked out without Korg's help. Compare with the keyboard. A MIDI export is the safer way. |
| `.PCM` sample banks | Yes. For compressed samples the app has to work out missing numbers when the set's `RAM.KMP` is not there, and marks the ones it is not sure of. |
| `.PAD` pads (`.SET`) | Yes. The Pa5X's own `.PDC` pads do not open. |
| `.PCG` Sounds | Only their names, to show which sound a style uses |
| Keyboard Sets, SongBook, global settings | No |

### From the Mac to the keyboard

> **Before you load a whole `.KST` that holds samples: it deletes every user sample already in the keyboard.** This is how the Pa5X works, not something this app does. Save your own samples first, or load single Sounds from the folder instead. Arranger Bench never writes a `.KST` or `.SET`. Its files are *imported*, which adds to what is there.

Click **Export** and choose your model. The app names the problems first, then what it will write, then the import steps for that model. The steps are saved beside the export as a text file. It covers the Pa5X, Pa4X, Pa1000, Pa700, Pa3X, Pa900, Pa600 and Pa300, plus KRONOS and Triton for samples.

A style's tempo, track volumes, chord table and Key/Chord do not travel in a whole-style import. The text file lists the ones the app knows, so you can set them by hand. For a Korg style it also repeats what the original file asked for, such as NTT, key ranges and sounds that come from the set.

**File > Export This Chord Variation** writes one chord variation. The keyboard then replaces all 8 tracks of the chord variation you choose there. On a Pa5X, pick **Generic MIDI file** as the file type. This file also carries the track volumes, which the Pa5X reads if you tick **Import track parameter (initialization)**.

## What it cannot do

- Save Korg `.STY`, `.STG`, `.SET` or `.KST` files. Styles go back to the keyboard as MIDI files.
- Show a Korg style's Guitar Mode tracks, which hold strumming commands instead of notes. They open empty, and the app says so.
- Open the Sounds and Drum Kits in Korg `.PCG` files. Only their names are read.
- Play RX noises, such as string squeaks. They are kept and exported, but only the keyboard has their sounds.
- Read compressed KSF files, or samples split across disks.
- Use SF2 envelopes, filters and modulators.
- Slice audio loops.

## How it reads Korg styles

Korg does not publish the `.STY` format. [docs/KORG-STY-FORMAT.md](docs/KORG-STY-FORMAT.md) describes what was worked out from 506 real styles, and marks what is proved and what is a good guess. The least certain part is which section is Break and which are Fill 3 and 4. The container layout comes from [korg-set-builder](https://github.com/e0534131896-eng/korg-set-builder) (MIT).

## Building it yourself

You need Xcode 16 or later.

```sh
./scripts/build-app.sh   # writes "dist/Arranger Bench.app"
./scripts/test.sh        # runs the tests
```

`Sources/BenchCore` holds the file formats, pitch detection and playback, and can be used as a Swift package on its own. `Sources/ArrangerBench` holds the interface.

## License

[MIT](LICENSE). See also the [third-party notices](THIRD-PARTY.md).
