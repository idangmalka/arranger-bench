**Download `Arranger-Bench.zip`, open it, and drag Arranger Bench to Applications.** It runs on Apple Silicon and Intel Macs with macOS 14 or later.

The app is not notarized by Apple, so macOS blocks it the first time:

1. Open the app once and dismiss the warning.
2. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

You only need to do this once per version.

## A library for your sample banks

- **Open a whole `.KST` or `.SET` folder, or its `PCM` folder.** Every recording is listed, with search, filters, waveforms and listening. The search narrows the instruments too.
- **Stereo recordings** are put back together, also across banks.
- **Compressed recordings** can be heard. The app uses the numbers in the set's `RAM.KMP` when it is there (not yet tried with one from a real keyboard). Otherwise it works the sound out, and marks the ones to check by ear. An uncompressed copy in the same folder settles it. The answers you choose are remembered. The list starts with the most doubtful, Return keeps a sound and goes on, and the best guess can be kept for many at once, with undo. A guess kept without listening stays marked as one. The app weighs all signs for each possible sound together, so the list is about a fifth shorter than before: 3,315 instead of 4,184 recordings on one large set. The best guess is right more often too. A recording that is not on the list can still be wrong: none of 971 was that could be compared with an uncompressed copy, but 4 of 5,818 recordings of the same set were that had been encoded for a test. While you listen, the search in the background waits.
- **Make a multisample or a drum kit** from the key maps in the set, from a suggested group, or from any selection. Or export everything as WAV files.

## Opening files

- **Only the first new sample is selected**, so typing changes one sample. **Select New** picks all the new ones at once.
- **A noise among notes** no longer takes keys from them. It gets a key of its own, and its row is marked. If most files have no clear pitch, the app says that it laid them all out as a drum kit.
- **A WAV or AIFF that breaks off** opens, with a note of how much is there and how much there should be.
- **Files with the same name** are told apart by their folder, root key or number.
- **Drums and loops** in a new multisample are recognized, and a drum kit is offered instead.
- **One message for each opening** counts every file you gave the app, whatever its kind. Files that were left out on purpose are counted apart from those that could not be opened.
- **Files that cannot be opened** are named, with the reason. Recordings longer than 5 minutes are asked about first, and a file with more than two channels says that only the first two were opened.

## Styles and the app

- **Pa5X styles** from `.STG` files open more completely: drums and other tracks that share one pattern are heard in every chord variation, chords and original keys are shown, and the pads inside a style can be opened.
- **Built-in sounds have names,** from the sound lists in Korg's manuals for the keyboard you chose. The numbers are still shown when you point at a name. What is not in a list stays a number.
- **Pads** from `.PAD` files open like styles, and sounds are shown by the names in the set's `.PCG` files.
- **One line instead of a wall of codes** when a Korg style opens. A checklist beside the editor has the details, and the mixer shows the Track Type of guitar and drum tracks, and the NTT and key range of the selected one. The Volume column is there only when the style has volumes.
- **Guitar Mode tracks** no longer open empty. You see their strumming commands by name, and they are exported. The preview strums them roughly, as a guess for the ear. You can switch that off, and only the keyboard plays them as they are meant.
- **Set's sounds:** a style from a whole `.SET` folder plays that set's user sounds with its own recordings, as far as they are in its banks. Rough as well: no filters, envelopes, effects or pan. Not for sounds saved by a Pa5X.
- **Copy from another style:** a section, a chord variation or one track, from any style or pad file the app opens. What can't come along is said before you copy.
- **Insert, cut or duplicate bars** for all tracks of a section.
- **Event list** beside the piano roll: position, note, length, velocity and controllers of a track, all of them editable.
- **Chord Table, NTT and key range** can be edited, and are saved in `.STY` and `.STG` files. Only NTT values seen in real files are offered.
- **A warning while you edit** says at once if a style can no longer be saved in its own Korg format, and why.
- **Doubled notes** of a Korg style are no longer merged in the export.
- **RX noises** of a Korg style are kept and exported. You don't hear them in the preview.
- **First start:** choose your keyboard once. Exports and their steps follow it.
- **Messages** appear in a bar and no longer stop your work.
- **Safety copies:** each running copy of the app keeps its own, and offers only the work of one that is gone. A copy is made a few seconds after a change.
- **Projects** saved by this version cannot be opened by older ones. Older projects open here.

## Going to the keyboard

- **Help > Try It on Your Keyboard** makes a small test kit for your model: the app's own sounds, a short style for a Pa, and a one-page checklist of what you should see and hear.
- **USB sticks stay clean:** exports no longer leave hidden “._” files, which a keyboard can show as broken samples.
- **Pa5X steps are rewritten from its manual:** file types, the Import menu, the USR bank, Compression, the Chord Table, and a FAT32 stick. Older models have their own steps.
- **One chord variation** now takes its track volumes along to a Pa5X.
- **Drum kits** keep their velocity layers: every file name says its key and velocity range. For a Pa5X it also says the drum family, so one import brings in a whole folder. Several kits each get a folder of their own.
- **SoundFont** steps now go as far as a finished Sound.
- **Experimental:** *Korg style bank* saves a style you opened from a `.STY` bank in that format again, in a new `.SET` folder. Everything you did not change is kept. Strumming commands can be moved, repeated and cut, but new ones can't be saved, and a guitar does not come along when you copy a section to a place without one. The app says so. Nobody has loaded one on a keyboard yet. Make a backup, and load the one style, not the whole folder. A Pa5X has to convert the folder first, and Korg promises that only for data from a Pa4X.
- **Experimental:** *Pa5X style (.STG)* saves a style you opened from a `.STG` file as a new `.STG` file. Everything you did not change is kept. What can't be saved is refused, with the reason. Nobody has loaded one on a keyboard yet. Make a backup, try it from **Drives** first, and save it to an empty User location.
- **Experimental:** *Pa5X Sound (TX16Wx)* writes a file that a Pa5X with system 1.3 or later imports as a finished Sound, with key map, velocity layers and stereo. Nobody has tried it on a keyboard yet.
- The export window grows with what it has to say. Dangers have a warning mark. What is left out or changed is one short line each, with the details a click away. Names that the keyboard will list differently are shown. The steps for your keyboard are one click away. New checks: loops too short to compress, more than 24 oscillators, velocities at which nothing plays or two layers play at once, music before the first section marker of a MIDI file, too many layers on a drum key, and more samples than a Pa1000 or Pa700 can hold.

**Be careful with `.KST` folders:** on a Pa5X, loading a whole `.KST` that holds samples deletes every user sample already in the keyboard. This app never writes a `.KST`. Its exports are imported, which adds to what is there. The one exception is the experimental style bank, from which you load a single style.

## Not yet proved

Exported files have been checked against Korg's manuals and with the app's own readers, and the sample formats with an independent one, but **not yet on a real keyboard**. Back up your keyboard before importing anything. If you try it, please [say how it went](https://github.com/idangmalka/arranger-bench/issues), including your keyboard model.
