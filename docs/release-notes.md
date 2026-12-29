**Download `Arranger-Bench.zip`, open it, and drag Arranger Bench to Applications.** It runs on Apple Silicon and Intel Macs with macOS 14 or later.

The app is not notarized by Apple, so macOS blocks it the first time:

1. Open the app once and dismiss the warning.
2. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

You only need to do this once per version.

## A library for your sample banks

- **Open a whole `.KST` or `.SET` folder, or its `PCM` folder.** Every recording is listed, with search, filters, waveforms and listening.
- **Stereo recordings** are put back together, also across banks.
- **Compressed recordings** can be heard. The app uses the numbers in the set's `RAM.KMP` when it is there (not yet tried with one from a real keyboard). Otherwise it works the sound out, and marks the ones to check by ear. The answers you choose are remembered.
- **Make a multisample or a drum kit** from the key maps in the set, from a suggested group, or from any selection. Or export everything as WAV files.

## Styles and the app

- **Pads** from `.PAD` files open like styles, and sounds are shown by the names in the set's `.PCG` files.
- **RX noises** of a Korg style are kept and exported. You don't hear them in the preview.
- **First start:** choose your keyboard once. Exports and their steps follow it.
- **Messages** appear in a bar and no longer stop your work.
- **Safety copies:** each running copy of the app keeps its own, and offers only the work of one that is gone.
- **Projects** saved by this version cannot be opened by older ones. Older projects open here.

## Going to the keyboard

- **Pa5X steps are rewritten from its manual:** file types, the Import menu, the USR bank, Compression, the Chord Table, and a FAT32 stick. Older models have their own steps.
- **One chord variation** now takes its track volumes along to a Pa5X.
- **Drum kits** keep their velocity layers: every file name says its key and velocity range. For a Pa5X it also says the drum family, so one import brings in a whole folder. Several kits each get a folder of their own.
- **SoundFont** steps now go as far as a finished Sound.
- **Experimental:** *Pa5X Sound (TX16Wx)* writes a file that a Pa5X with system 1.3 or later imports as a finished Sound, with key map, velocity layers and stereo. Nobody has tried it on a keyboard yet.
- The export window names problems first. New checks: loops too short to compress, more than 24 oscillators, velocities at which nothing plays, too many layers on a drum key, and more samples than a Pa1000 or Pa700 can hold.

**Be careful with `.KST` folders:** on a Pa5X, loading a whole `.KST` that holds samples deletes every user sample already in the keyboard. This app never writes such a folder. Its exports are imported, which adds to what is there.

## Not yet proved

Exported files have been checked against Korg's manuals and with the app's own readers, and the sample formats with an independent one, but **not yet on a real keyboard**. Back up your keyboard before importing anything. If you try it, please [say how it went](https://github.com/idangmalka/arranger-bench/issues), including your keyboard model.
