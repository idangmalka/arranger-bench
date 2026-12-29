**Download `Arranger-Bench.zip`, open it, and drag Arranger Bench to Applications.** It runs on Apple Silicon and Intel Macs with macOS 14 or later.

The app is not notarized by Apple, so macOS blocks it the first time:

1. Open the app once and dismiss the warning.
2. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

You only need to do this once per version.

## New: make styles with your own samples

- **Import Samples…** in the Sound menu of every style track turns your files into a sound, and the track plays it at once.
- **My Sounds** keeps every multisample and drum kit you make, so it is there the next time you open the app, in any project. The list is at the left in Samples. For a sound of an older project, choose **Multisample > Keep “…” in My Sounds**.
- **Use in Style** in Samples gives a sound to Drum, Perc, Bass or Acc 1 to 5.
- **All sections:** a track gets the sound in the section on screen, where it has no notes yet, and wherever it had the same sound before. If other sections keep another sound, the app says so and offers **Use in Every Section**.
- **The piano roll and the event list** name the keys of a drum kit after your samples. **Remap Drums** works for your own kits, also on other tracks.
- **The checklist** marks notes for which your sound has no sample.
- **Projects keep their own copy** of the sounds a style plays, so deleting one from My Sounds changes no project.

## Good to know

- **An exported style does not hold your samples.** It names a number, and the keyboard plays the sound it has there. Export your sounds from Samples, put them on the keyboard, and type their numbers under **Bank and Program Numbers**. The checklist and the export window remind you.
- **A very large sound** may not play on every key in Styles. The app says so. In Samples it plays in full.
- **My Sounds takes room on the disk,** because it holds a copy of the audio.
- A project whose style plays your own sounds needs this version or a later one. Other projects still open in 0.4.0, and older projects open here.

**Be careful with `.KST` folders:** on a Pa5X, loading a whole `.KST` that holds samples deletes every user sample already in the keyboard. This app never writes a `.KST`. Its exports are imported, which adds to what is there. The one exception is the experimental style bank, from which you load a single style.

## Not yet proved

Exported files have been checked against Korg's manuals and with the app's own readers, and the sample formats with an independent one, but **not yet on a real keyboard**. Back up your keyboard before importing anything. If you try it, please [say how it went](https://github.com/idangmalka/arranger-bench/issues), including your keyboard model.
