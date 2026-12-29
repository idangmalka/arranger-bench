# Arranger Bench

A free Mac app for preparing samples and styles for Korg Pa arranger keyboards. Drop in recordings and it finds their root keys, tunes them and maps them. Open a style and edit it in a piano roll. Then export files your keyboard can import, with the steps for your model.

**[Download the latest version](https://github.com/idangmalka/arranger-bench/releases/latest)** (macOS 14 or later, Apple Silicon and Intel)

> **Not yet tried on a real keyboard.** The exports follow Korg's manuals, and the sample formats were read back correctly by [libgig](https://www.linuxsampler.org/libgig/). Back up your keyboard before importing anything, and please [report how it goes](https://github.com/idangmalka/arranger-bench/issues).

This is an independent project. It is not affiliated with or endorsed by Korg or Yamaha.

## Opening it the first time

The app is not notarized by Apple, so macOS blocks it once. Open it, dismiss the warning, then go to **System Settings > Privacy & Security** and click **Open Anyway**.

## Samples

![Sample editor](docs/samples.png)

- **Open** WAV, AIFF, FLAC, MP3 and other audio, whole folders, Korg KMP, KSF and KSC, the `.PCM` sample banks inside a `.SET`, and SF2.
- **Find the pitch** of recordings as you open them, with a mark on the ones worth checking by ear.
- **Map** by root key, as a drum kit, or as velocity layers by loudness.
- **Edit** level, attack, fades, trims and loops. You can zoom to the loop points and see the join.
- **Play** with the mouse or a MIDI keyboard.
- **Export** Korg multisamples, SF2, WAV, or numbered samples for a drum kit.

Korg multisamples cannot hold velocity layers or stereo, so each layer and side becomes its own multisample. You combine them in the keyboard's Sound Edit, and the export steps say how.

## Styles

![Style editor](docs/styles.png)

- **Open** Korg `.STY` banks and `.SET` folders straight from the keyboard, MIDI files exported by a Korg, plain MIDI files, and MIDI-based Yamaha styles with their chord tables.
- **Edit** all 15 sections in a piano roll, with up to six chord variations for each Variation and two for the rest.
- **Record** from a MIDI keyboard over the loop, with metronome and quantize.
- **Preview** on other chords. This is a rough guide, not the keyboard's own chord handling.
- **Export** a MIDI file with Korg's section markers, plus a text file listing what to set on the keyboard.

Playback uses the Mac's built-in General MIDI sounds, so a style will sound different on the keyboard.

## Getting files onto the keyboard

To get your styles off the keyboard, save them to a USB stick: go to **Media > Save**, touch **New SET**, and save the User styles into it. Then open the `.SET` folder in Arranger Bench. Factory styles are not part of a normal save, so copy one to a User location first.

Click **Export** and choose your model. The app shows that model's limits, warns about anything that will not survive, and gives the import steps. It covers the Pa5X, Pa4X, Pa1000, Pa700, Pa3X, Pa900, Pa600 and Pa300, plus KRONOS and Triton for samples.

A style's tempo, track volumes and Key/Chord do not travel in a MIDI import. The text file lists the ones the app knows, so you can set them by hand. For a Korg style it also repeats what the original file asked for, such as NTT, key ranges and sounds that come from the set.

To bring a style from the keyboard as MIDI instead of `.STY`, open it in Style Record, go to the Export SMF page, **hold SHIFT** and touch Execute. Without SHIFT you get one section only.

## What it cannot do

- Save Korg `.STY` or `.SET` files. Styles go back to the keyboard as MIDI files.
- Show a Korg style's Guitar Mode tracks, which hold strumming commands instead of notes. They open empty, and the app says so.
- Open Korg `.PCG` files, or the 8-bit compressed samples in a `.PCM` bank. The bank's other samples open, one per key, because the key map is in another file.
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
