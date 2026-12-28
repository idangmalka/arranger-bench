# Arranger Bench

A native macOS app for preparing samples and styles for Korg Pa arranger keyboards. It runs on Apple Silicon and Intel and needs macOS 14 or later.

This is an independent project. It is not affiliated with or endorsed by Korg or Yamaha. It was written from Korg's published manuals.

**Status: early version. Exported files have not yet been tried on a real keyboard.** Back up your keyboard's data before importing anything.

## Samples

![Sample editor](docs/samples.png)

- Opens WAV, AIFF and other audio, Korg KSC, KMP and KSF, and SF2.
- Detects each sample's root key and tuning, then maps it across the keyboard.
- Has drum mapping, velocity layers, normalize, loudness matching, attack trimming, fades, loop finding and loop crossfade.
- Exports Korg KSC/KMP/KSF banks, SF2, and WAV with root key and loop.

KMP files cannot hold velocity layers or stereo. Each layer and each side is exported as its own multisample, to be combined in the keyboard's Sound Edit.

## Styles

![Style editor](docs/styles.png)

- Edits variations, intros, fills and endings, with up to six chord variations, in a piano roll.
- Has mute, solo, sound and expression for all eight style tracks.
- Opens marker-separated MIDI files exported by a Korg, plain MIDI files, and MIDI-based Yamaha styles.
- Exports a format 0 MIDI file with Korg's markers.

To move a style to the keyboard:

1. Export the style and copy the MIDI file to a USB stick.
2. On the keyboard, open Style Record > Import > Import SMF and select the file.
3. Hold SHIFT and touch Execute, so that every section is imported.
4. Set Key/Chord, tempo and track volumes on the keyboard. A MIDI import does not carry them.

These steps come from the Pa4X manual. Menus may differ on other models.

## Not supported

- Korg `.STY`, `.SET`, `.PCG` and Pa5X files. Korg does not publish these formats.
- Compressed KSF files and samples split across disks.
- Recording from a MIDI keyboard, audio loop slicing, and X7L export.
- SF2 envelopes, filters and modulators.

## Build

Requires Xcode 15 or later.

```sh
./scripts/build-app.sh   # writes "dist/Arranger Bench.app"
swift test
```

`Sources/BenchCore` holds the file formats, pitch detection and playback. `Sources/ArrangerBench` holds the interface.

## License

[MIT](LICENSE)
