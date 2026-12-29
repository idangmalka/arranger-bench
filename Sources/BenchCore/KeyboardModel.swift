import Foundation

/// What each target keyboard accepts. Every value comes from Korg's own user manuals.
public enum KeyboardModel: String, CaseIterable, Codable, Sendable, Identifiable {
    case pa5x = "Pa5X", pa4x = "Pa4X", pa1000 = "Pa1000", pa700 = "Pa700", pa3x = "Pa3X", pa900 = "Pa900"
    case pa600 = "Pa600", pa300 = "Pa300", workstation = "KRONOS / Triton"
    public var id: String { rawValue }
    public var isPa: Bool { self != .workstation }

    /// Uncompressed user sample memory in megabytes.
    public var sampleMemoryMB: Int? {
        switch self {
        case .pa5x: 4096
        case .pa4x: 1536
        case .pa1000: 480
        case .pa700, .pa3x: 128
        case .pa900: 192
        case .pa600: 96
        case .pa300: 32
        case .workstation: nil
        }
    }
    /// The most samples it holds, where Korg gives a number. The Pa4X and Pa5X manuals speak of a limit without naming it.
    public var maxSamples: Int? { [.pa1000, .pa700].contains(self) ? 15_048 : nil }
    /// Korg states that these models can compress samples to about half their size.
    public var compressesSamples: Bool { [.pa5x, .pa4x, .pa1000, .pa700, .pa3x].contains(self) }
    /// Each velocity layer, and each side of a KMP pair, takes an oscillator of its own.
    public var maxOscillators: Int? { isPa ? 24 : nil }
    public var maxDrumLayers: Int? { !isPa ? nil : self == .pa5x ? 16 : 6 }
    /// Turns a TX16Wx program into a finished Sound, from system version 1.3 on.
    public var readsTXPrograms: Bool { self == .pa5x }
    /// Takes track volumes from a file that holds one chord variation. In a whole style every model leaves them to the person.
    public var importsVolumes: Bool { self == .pa5x }
    public static let maxSampleFrames = 1_048_576
    /// Korg cannot compress a sample with a shorter loop.
    public static let shortestLoop = 16
    public static let sampleRates = 11_025...48_000

    /// Pa5X pairs stereo multisamples by _L and _R; earlier models use a hyphen.
    public var stereoSuffixes: [String] { self == .pa5x ? ["_L", "_R"] : ["-L", "-R"] }
    /// Only Triton-family workstations load a KSC list. On a Pa5X that extension means a Keyboard Set.
    public var writesKSC: Bool { self == .workstation }
    public var readsSoundFonts: Bool { self != .pa3x }

    /// Controllers the style recorder keeps. Everything else is dropped by the keyboard on import.
    public var styleControllers: Set<Int> {
        var s: Set<Int> = [1, 2, 10, 11, 12, 13, 64, 71, 74, 80, 81, 82]
        if self != .pa900, self != .pa3x { s.insert(16) }
        if self == .pa5x { s.formUnion([72, 73, 91, 93, 94]) }
        return s
    }

    private var isRecent: Bool { [.pa4x, .pa1000, .pa700].contains(self) }
    private var importPage: String { isRecent ? "Style/Pad Record > Import/Export > Import SMF" : "Style Record > Import: Import SMF" }
    private var chordTablePage: String {
        self == .pa5x ? "Style Edit > Menu > Chord/Variation Table > Chord Table" : isRecent ? "Style Record > Chord Table & Variation > Chord Table" : "Style Record > Style Element Chord Table"
    }
    private var trackTypePage: String { "\(self == .pa5x ? "Style Edit > Menu > Track Type" : "Style Record > Style Track Controls") > Type/Trigger/Tension" }
    private func copyStep(_ what: String) -> String { "Copy the \(what) to a USB stick formatted as FAT32 and plug it into the keyboard." }

    /// A Pa keeps imported samples in its internal memory. A KRONOS or Triton holds them only until it is switched off.
    public var losesSamplesAtPowerOff: Bool { !isPa }
    /// To be said wherever samples are loaded, because the silence afterwards looks like a bad export.
    public static let powerOffWarning = "The keyboard forgets loaded samples when you switch it off. Finish before you do, or load the files again afterwards."

    /// How to keep a copy first. No copy holds everything, so what it leaves out is named, and so is the price of loading it.
    public func backupSteps() -> [String] {
        switch self {
        case .pa5x:
            return ["Plug in a USB stick and press FILE. Touch Internal, and with the All folder selected choose Save from the page menu.",
                    "Touch the Select button beside the target, choose Create New .KST from the page menu, and press EXIT. Leave Replace All unticked, then touch Save.",
                    "Keep that folder as it is. Load it only if you must go back: loading a whole .KST deletes all user samples in the keyboard first."]
        case .workstation:
            return ["Save everything you want to keep to a disk or USB stick, with Save All where the keyboard has it.", "Load it again only if you must go back, because loading replaces what is in the keyboard."]
        default:
            // The Pa700, Pa1000 and Pa4X manuals say what the backup leaves out. The others do not, and none of them mentions samples.
            let songs = "the songs on the drives", own = "your own samples"
            return ["Plug in a USB stick with enough free space. Go to Media > Utility, choose Full \(self == .pa3x ? "Resources" : "Resource") Backup, and save it to the stick.",
                    (isRecent ? "That backup leaves out \(songs) and the Direct banks, and Korg's manual does not say that it holds \(own)." : "Korg's manual does not say that this backup holds \(own) or \(songs).")
                        + " Copy the songs\(isRecent ? " and banks" : "") separately. For the samples, go to Media > Save, save All to a New SET, and tick \([.pa700, .pa1000].contains(self) ? "User Sample" : "PCM").",
                    "Restore the backup only if you must go back, because restoring deletes \(self == .pa3x ? "all changed data in the keyboard" : "every type of data you tick, your own included"). Loading a whole SET that holds samples deletes the samples in the keyboard first."]
        }
    }

    // MARK: Styles

    /// How to bring a whole style in. The first two arguments leave out steps the style does not need.
    /// Without `chordsKnown`, the style does not say for every chord variation which chords it is for.
    public func styleSteps(setChords: Bool = true, chordTable: Bool = true, chordsKnown: Bool = true, volumes: Bool = true, trackTypes: Bool = false) -> [String] {
        guard isPa else { return ["This keyboard has no arranger styles. Choose a Pa model."] }
        let hand = "listed in the keyboard notes", mix = volumes ? "tempo and track volumes" : "tempo"
        let table = chordTable ? ["Go to \(chordTablePage) and choose which chords play which chord variation" + (chordsKnown ? ", as \(hand)." : ". The style does not name the chords for all of them, so choose by ear where the keyboard notes list none.")] : []
        let types = trackTypes ? ["Go to \(trackTypePage) and set the Track Type where the keyboard notes name one. Do this in every section."] : []
        if self == .pa5x {
            return [copyStep("file"),
                    "Go to Style Edit. For a new style, touch New Style in the menu. For a style that came from the keyboard, open that same style first. A Factory style must be copied to the User area before you can change it.",
                    "Choose Menu > Import/Export > Import SMF. Set the file type to “MIDI file of an exported style”, then select the file.",
                    "Tick “Import track parameter (initialization)” only for a new style, because it resets the settings of every section in the file. Then touch Execute. Sounds are imported only into empty tracks."]
                + (setChords ? ["In Style Edit > Main, set each track's Chord Root and Type as \(hand)."] : [])
                + types + table
                + ["Choose Save Style from the page menu. For a new style, touch To and open the folder it should go to. Do not touch a style in that folder, because it would be replaced.",
                   "For a new style, or if you changed them, go back to the Home page, set the \(mix) \(hand), and save the style again. The import leaves \(volumes ? "both" : "it") out."]
        }
        return [copyStep("file"),
                "Press STYLE PLAY. For a style that came from the keyboard, select that same style first. A Factory style must be copied to a User location before you can change it. Press RECORD, then choose to record a new Style, or to edit the current one.",
                "Go to \(importPage) and select the file. Tick Initialize only for a new Style.",
                "Hold SHIFT and touch Execute, so that every section is imported."]
            + (setChords ? ["In the Record pages, set each track's Key/Chord as \(hand), or the track will follow chords from the wrong key."] : [])
            + types + table
            + ["Write the Style. Pick an empty User location for a new one.",
               "For a new style, or if you changed them, set the \(mix) \(hand)."
                + (isRecent ? " If you still hear other sounds than you chose, tick Original Sound Set on the Main > Volume page." : "") + " Then write the Style Settings."]
    }
    /// How to bring in a file that holds one chord variation. No keyboard notes come with it, so `trackTypes` names each track, as in "Acc 1 to Guitar".
    public func singleSteps(_ part: PartID, trackTypes: [String] = []) -> [String] {
        guard isPa else { return styleSteps() }
        let target = "\(part.title), chord variation \(part.cv)"
        let last = (trackTypes.isEmpty ? [] : ["Go to \(trackTypePage) and set the Track Type for \(part.title): \(trackTypes.joined(separator: ", "))."])
            + ["Go to \(chordTablePage) and choose which chords play this chord variation."]
        if self == .pa5x {
            return [copyStep("file"),
                    "Open the style in Style Edit. A Factory style must be copied to the User area first.",
                    "Choose Menu > Import/Export > Import SMF. Set the file type to “Generic MIDI file”, because this file holds one chord variation, then select the file.",
                    "Set Element/CV to \(target). All 8 tracks of that chord variation are replaced, also those that are empty in the file.",
                    "Tick “Import track parameter (initialization)” if this is the first chord variation you import into \(part.title). It brings the track volumes and resets the other settings of \(part.title). Leave it clear for the next ones.",
                    "Touch Execute.",
                    "In Style Edit > Main, set each track's Chord Root and Type by hand. The mixer in Arranger Bench shows them, if the style came with them."]
                + last + ["Choose Save Style from the page menu."]
        }
        return [copyStep("file"),
                "Select the style and press RECORD to edit it. A Factory style must be copied to a User location first.",
                "Go to \(importPage) and select the file. Tick Initialize if this is the first chord variation you import into \(part.title), and leave it clear for the next ones, because it resets the settings of \(part.title).",
                "Set To E/CV to \(target).",
                "Touch Execute without holding SHIFT.",
                "In the Record pages, set each track's Key/Chord by hand. The mixer in Arranger Bench shows them, if the style came with them."]
            + last + ["Write the Style."]
    }
    /// How to get a style off the keyboard, for editing here.
    public func exportFromKorg() -> String {
        switch self {
        case .workstation: "This keyboard has no arranger styles. Choose a Pa model."
        case .pa5x: "On the keyboard, open the style in Style Edit, choose Menu > Import/Export > Export SMF and touch Execute. This always exports the whole style as one MIDI file. To take many styles at once, press FILE, touch Internal, select the styles, choose Save from the page menu, and make a folder with Create New .KST."
        default: "On the keyboard, open the style in Style Record, go to the Export SMF page, hold SHIFT and touch Execute. SHIFT exports the whole style, not one section. To take many styles at once, go to Media > Save, touch New SET, and save the User styles into it."
        }
    }

    /// What to show after opening a style. A file with one section only gets the way to export all of them from this keyboard.
    public func openingNotes(_ notes: [String]) -> [String] {
        isPa ? notes.flatMap { $0 == Style.oneSectionNote ? [$0, exportFromKorg()] : [$0] } : notes
    }

    // MARK: Samples

    /// How to import a KMP export. Stereo and velocity layers each need more oscillators.
    public func sampleSteps(stereo: Bool = false, layered: Bool = false) -> [String] {
        switch self {
        case .pa5x:
            return [copyStep("exported folder"), importStep("KORG Multisample (KMP)", "one of the KMP files")]
                + [compression + " Do the same for every KMP file listed in the export."]
                + (stereo ? ["For a stereo pair, import the _L file first and look at the new multisample. If the keyboard already shows it as stereo, leave out the _R file and use one oscillator for both sides. Korg's manual does not say which you will see."] : [])
                + pa5xSound(perLayer: stereo ? 2 : 1, stereo: stereo, layered: layered)
        case .workstation: return ["Copy the export to a USB stick or disk.", "Load the KSC file from the Disk or Media page. It loads every multisample in the export. If the keyboard asks where the samples go, choose Append, because Clear deletes the samples now in memory.", "Build a Program from the multisamples.", Self.powerOffWarning]
        default:
            return [copyStep("exported folder"),
                    "Press SOUND, then RECORD to enter Sampling mode. Choose Import from the page menu, and import each KMP file in the export."] + olderSound(stereo: stereo, layered: layered)
        }
    }
    /// How to import a SoundFont, as far as a finished Sound.
    public func soundFontSteps(stereo: Bool = false, layered: Bool = false) -> [String] {
        guard isPa, readsSoundFonts else { return [] }
        let whole = "Choose Complete Bank to bring in everything in the file."
        if self == .pa5x {
            return [copyStep("file"), importStep("SoundFont (SF2)", "the SF2 file"), whole + " " + compression] + pa5xSound(perLayer: 1, stereo: false, layered: layered)
        }
        return [copyStep("file"), "Press SOUND, then RECORD to enter Sampling mode. Choose Import from the page menu and select the SF2 file. " + whole] + olderSound(stereo: false, layered: layered)
    }
    /// How to build a Drum Kit from a folder of WAV files. `wide` is for samples on more than one key, `several` for more than one kit.
    public func drumKitSteps(layered: Bool = false, wide: Bool = false, several: Bool = false) -> [String] {
        let steps = kitSteps((wide ? " Where a file name gives two keys, such as 036-040 C2-E2, give that sample to both and to every key between them." : "") + (layered ? " Where the list shows several files for a key, give the key that many layers, softest first, and set the velocity switches to the ranges in the list." : ""))
        return several ? ["The export holds one folder for each kit. Follow these steps for one folder at a time, and make a Drum Kit for each."] + steps : steps
    }
    private func kitSteps(_ layers: String) -> [String] {
        switch self {
        case .pa5x:
            return [copyStep("exported folder"),
                    "Press REC/EDIT, choose Sample Edit, and go to Menu > Import/Export > Import. In the Import menu, choose to import samples in a folder.",
                    "Touch Path, open the exported folder and press EXIT. Choose “Drum Sample (Family from filename prefix)”, untick Compression, and touch Execute. All the files come in at once, each in its drum family.",
                    "Go to Sound Edit. Choose a Drum Kit like the one you want, or start from a blank one with Initialize Sound in the page menu.",
                    "Go to Menu > Drum Kit > Drumkit. Press a key, and choose its sample from the USR bank. The number and note at the start of each file name say which key it is for.\(layers)",
                    "Choose Save Sound from the page menu. \(emptyPlace)"]
        case .workstation:
            return ["Copy the folder to a USB stick and load the WAV files in Sampling mode.", "Create a Drum Kit, and give each key below its sample.\(layers)", Self.powerOffWarning]
        default:
            return [copyStep("exported folder"),
                    "Press SOUND, then RECORD to enter Sampling mode. For each file, choose Load Sample from the page menu, then write it as a new Sample.",
                    "Leave Sampling mode, and select a Drum Kit like the one you want.",
                    "Go to the \(isRecent ? "DrumKit > DrumKit" : "DrumKit: Sample Setup") page. Press a key, and choose its sample from the RAM bank. The number and note at the start of each file name say which key it is for.\(layers)",
                    "Write the Drum Kit to an empty User location for Drum Kits. \(dashes)"]
        }
    }
    /// How to import a TX16Wx program, which arrives as a finished Sound.
    public func txSoundSteps() -> [String] {
        guard readsTXPrograms else { return [] }
        return ["Check that the keyboard has system version 1.3 or later. Older versions cannot read this format.",
                copyStep("exported folder") + " Keep the Samples folder beside the TXPROG file.",
                importStep("TX Sound (.txprog)", "the TXPROG file"),
                "Type a name and choose an empty User location. \(dashes) " + compression,
                "Play the new Sound on every key and at every strength. This format has not been tried on a real keyboard yet. If something is wrong, export Korg multisamples instead."]
    }

    /// The import page of a Pa5X, with the format to pick there.
    private func importStep(_ format: String, _ file: String) -> String {
        "Press REC/EDIT, choose Sample Edit, and go to Menu > Import/Export > Import. In the Import menu, choose \(format). Touch Path, select \(file), press EXIT, then touch Execute."
    }
    private var compression: String { "Untick Compression before you confirm. It lowers the quality for good, and it fails on silent samples and on loops shorter than \(Self.shortestLoop) samples." }

    private func pa5xSound(perLayer: Int, stereo: Bool, layered: Bool) -> [String] {
        let count = layered ? (perLayer == 2 ? "twice the number of velocity layers, one for each side" : "the number of velocity layers") : perLayer == 2 ? "2, one for each side" : "1"
        return ["Go to Sound Edit and choose Initialize Sound from the page menu. In Menu > Basic > Sound, set Oscillators Count to \(count).",
                "Go to Menu > Basic > Oscillator. For each oscillator, choose its multisample by name from the USR bank as the High one, and set Vel SW L->H to 1."]
            + (layered ? ["In Menu > Basic > Velocity/Range, set each oscillator's Velocity Zone to the range listed for its layer."] : [])
            + (stereo ? ["In Menu > Amp > Level/Pan, pan the \(stereoSuffixes[0]) oscillators fully left and the \(stereoSuffixes[1]) oscillators fully right."] : [])
            + ["Save the Sound from the page menu. \(emptyPlace)"]
    }
    private var dashes: String { "Empty ones are shown as dashes. Anything already in the location you choose is deleted." }
    /// A Pa5X offers the place of the Sound that editing began with.
    private var emptyPlace: String { "Touch Browse and choose an empty User location. \(dashes)" }
    private func olderSound(stereo: Bool, layered: Bool) -> [String] {
        // From the Sound chapter of every Pa manual: each oscillator has a High and a Low multisample.
        let assign = "Choose the multisample by name as the High one of oscillator 1, and set Velocity SW L->H to 001."
            + (layered ? " Give every other velocity layer an oscillator of its own in the same way, and set each oscillator's Velocity Zone to the range listed for that layer." : "")
            + (stereo && layered ? " Left and right sides need separate oscillators too, panned fully left (\(stereoSuffixes[0])) and right (\(stereoSuffixes[1]))." : "")
            + (stereo && !layered ? " Do the same for the right side (\(stereoSuffixes[1])) on oscillator 2, and pan the two fully left and right." : "")
        return ["Leave Sampling mode, and start a new Sound" + (isRecent ? " with Initialize Sound in the page menu" : "") + ". Set Oscillators Count to the number of oscillators you need.",
                "Go to the Sound's Basic > OSC page and choose the RAM bank. \(assign) Then write the Sound to an empty User location. \(dashes)"]
    }
}

/// The drum families of a Pa5X. A sample whose name starts with the prefix is filed under that family on import.
public enum DrumFamily: String, CaseIterable, Sendable {
    case bassDrum = "B_", snare = "S_", hiHat = "H_", tom = "T_", cymbal = "C_", latin = "L_", ethnic = "E_", effect = "X_"

    /// Whole words, and the longer ones also inside a word, such as "kick" in "Kickdrum".
    private var words: (whole: Set<String>, inside: [String]) {
        switch self {
        case .hiHat: (["hh", "chh", "ohh", "phh", "hat", "hats"], ["hihat", "openhat", "closedhat", "pedalhat"])
        case .bassDrum: (["bd", "kik", "bdrum"], ["kick", "bassdrum"])
        case .snare: (["sd", "sn", "rim", "sdrum"], ["snare", "rimshot", "sidestick", "crossstick"])
        case .cymbal: (["ride", "cym", "china"], ["crash", "cymbal", "splash"])
        case .ethnic: (["riq", "daf", "udu", "zarb", "duff", "dhol", "davul"], ["darbuka", "darabuka", "derbak", "doumbek", "dumbek", "djembe", "tabla", "bendir", "taiko", "tombak", "katem", "dohola", "sagat"])
        case .latin: (["clave", "claves", "block"], ["conga", "bongo", "timbale", "cowbell", "guiro", "cabasa", "maraca", "shaker", "agogo", "cuica", "tambourin", "triangle", "surdo", "pandeiro", "cajon", "woodblock", "vibraslap", "guacharaca"])
        case .tom: (["tom", "toms"], ["tomtom", "floortom"])
        case .effect: ([], [])
        }
    }
    /// The family a name speaks of, or nil if it does not say. A key number proves nothing, because any sample can sit on any key.
    public static func named(in name: String) -> DrumFamily? {
        if let f = allCases.first(where: { name.uppercased().hasPrefix($0.rawValue) }) { return f }
        // A triangle wave is a synthesizer sound, not the instrument.
        let text = Array(asciiFold(name).replacingOccurrences(of: "triangle[ _-]*wave", with: " ", options: [.regularExpression, .caseInsensitive]))
        var words: [String] = [], last: Character = " "
        for (i, c) in text.enumerated() {
            if c.isLetter {
                // A word starts at a capital after a small letter, and at the last capital of a run: "HH" and "Closed" in "HHClosed".
                let next = i + 1 < text.count && text[i + 1].isLowercase
                if !last.isLetter || c.isUppercase && (last.isLowercase || next) { words.append("") }
                words[words.count - 1].append(contentsOf: c.lowercased())
            }
            last = c
        }
        // "Hi-Hat" and "Bass Drum" are one word in two pieces.
        let all = words + zip(words, words.dropFirst()).map { $0 + $1 }
        return [hiHat, bassDrum, snare, cymbal, ethnic, latin, tom].first { f in
            let w = f.words
            return all.contains { a in w.whole.contains(a) || w.inside.contains { a.contains($0) } }
        }
    }
}

public extension Style {
    /// What File > Export This Chord Variation writes, the steps that go with it, and what goes wrong without them.
    func partExport(_ part: PartID, for model: KeyboardModel) throws -> (data: Data, steps: [String], warning: String?) {
        let types = tracks(of: [part]) { $0.trackType != nil }.map { "\($0.title) to \(parts[part]!.tracks[$0.rawValue].trackType!)" }
        return (try singleMIDI(part, for: model).data(), model.singleSteps(part, trackTypes: types), guitarNote([part]))
    }
    /// One chord variation as a file of its own. Where the keyboard takes volumes from it, each track that plays starts with its volume.
    func singleMIDI(_ part: PartID, for model: KeyboardModel) throws -> MIDIFile {
        var f = midi(only: Optional(part), for: Optional(model)), used = Set<Int>()
        for e in f.events { if case let .channel(st, _, _) = e.kind, st & 0xF0 == 0x90 { used.insert(Int(st & 15)) } }
        guard !used.isEmpty else { throw FormatError("\(part.title), chord variation \(part.cv), has no notes inside its bars, so there is nothing to export.") }
        guard model.importsVolumes, let tracks = parts[part]?.tracks else { return f }
        f.events.removeAll { if case let .channel(st, 7, _) = $0.kind { return st & 0xF0 == 0xB0 }; return false }
        // After the sounds, which stand first, and before anything is played. 100 is what MIDI assumes for a track that names no volume.
        let at = f.events.firstIndex { e in
            guard e.tick == 0 else { return true }
            guard case let .channel(st, a, _) = e.kind else { return false }
            return !(st & 0xF0 == 0xC0 || st & 0xF0 == 0xB0 && [0, 11, 32].contains(a))
        } ?? f.events.endIndex
        f.events.insert(contentsOf: StyleTrack.allCases.filter { used.contains($0.channel) }.map {
            MIDIEvent(0, .channel(status: 0xB0 | UInt8($0.channel), d1: 7, d2: UInt8(clamp(tracks[$0.rawValue].volume ?? 100, 0, 127))))
        }, at: at)
        return f
    }
}
