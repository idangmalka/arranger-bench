**Download `Arranger-Bench.zip`, open it, and drag Arranger Bench to Applications.** It runs on Apple Silicon and Intel Macs with macOS 14 or later.

The app is not notarized by Apple, so macOS blocks it the first time:

1. Open the app once and dismiss the warning.
2. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

You only need to do this once per version.

## New: play with the Mac's keyboard

- **Musical Typing (⌘K)** has the same keys as in Logic Pro: notes on A to ', octave on Z and X, velocity on C and V, bend, modulation and sustain. It plays samples, a recording in the Library, or the chosen track of a style, and it records into the piano roll. The metronome is now ⇧⌘K.
- **Right-click a piano key** to choose the samples on it, or to give the chosen samples that root, lowest or highest key. **Right-click a sample** to detect its pitch, process it or select the others.

## Samples and drum kits

- **Drums go to their usual keys.** Samples named after a drum land on its General MIDI key: kick on C2, snare on D2, closed hi-hat on F#2. The names decide this, so check them.
- **Soft and hard takes** of one note or drum, by their names, share its key as velocity layers.
- **Several samples on one root key** at the same velocities are pointed out, with a button that makes velocity layers.
- **A noise among notes** no longer takes keys from them. It gets a key of its own, and its row is marked.
- **A WAV or AIFF that breaks off** opens, with a note of how much is there and how much there should be.
- **Files with the same name** are told apart by their folder, root key or number.

## Styles

- **Copy from another style:** a section, a chord variation or one track, from any style or pad file the app opens. What can't come along is said before you copy.
- **Insert, cut or duplicate bars** for all tracks of a section.
- **Event list** beside the piano roll: position, note, length, velocity and controllers of a track, all of them editable.
- **Chord Table, NTT and key range** can be edited, and are saved in `.STY` and `.STG` files. Only NTT values seen in real files are offered.
- **Built-in sounds have names,** from the sound lists in Korg's manuals for the keyboard you chose. What is not in a list stays a number.
- **Warnings while you edit:** the checklist now says what an export for your keyboard would leave out or change. A line above the editor says when a Korg style can no longer be saved in its own format.
- **Strumming commands** can be moved, repeated and cut in a Korg style bank. New ones still can't be saved.

## Library

- **Check by Ear is about a fifth shorter:** 3,315 instead of 4,184 recordings on one large set, and the best guess is right more often. After the update the app searches your compressed recordings once more. What you chose by ear stays.
- **A recording that is not on the list can still be wrong.** None of 971 was that could be compared with an uncompressed copy. In a harder test with recordings unlike those the app learned from, 4 of 1,760 were, about 1 in 440. All of them come from one set.
- **The search narrows the instruments too**, and the background search waits while you listen.

## Projects

- Projects saved by this version cannot be opened by older ones. Older projects open here.

## Screens

- Shorter texts, with the details a click away. In the export window, dangers have a warning mark, and names that the keyboard will list differently are shown.

**Be careful with `.KST` folders:** on a Pa5X, loading a whole `.KST` that holds samples deletes every user sample already in the keyboard. This app never writes a `.KST`. Its exports are imported, which adds to what is there. The one exception is the experimental style bank, from which you load a single style.

## Not yet proved

Exported files have been checked against Korg's manuals and with the app's own readers, and the sample formats with an independent one, but **not yet on a real keyboard**. Back up your keyboard before importing anything. If you try it, please [say how it went](https://github.com/idangmalka/arranger-bench/issues), including your keyboard model.
