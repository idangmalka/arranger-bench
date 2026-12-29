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
    public static let maxSampleFrames = 1_048_576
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

    /// How to bring a whole style in. The last two arguments leave out steps the style does not need.
    public func styleSteps(setChords: Bool = true, chordTable: Bool = true) -> [String] {
        guard isPa else { return ["This keyboard has no arranger styles. Choose a Pa model."] }
        let hand = "listed in the keyboard notes"
        if self == .pa5x {
            return ["Copy the file to a USB stick and plug it into the keyboard.",
                    "Go to Style Edit. For a new style, touch New Style in the menu. For a style that came from the keyboard, open that same style first.",
                    "Choose Menu > Import/Export > Import SMF and select the file. Set the file type to “MIDI file of an exported Style/Pad” and touch Execute. Sounds are imported only into empty tracks."]
                + (setChords ? ["In Style Edit > Main, set each track's Chord Root and Type as \(hand)."] : [])
                + ["For a new style, or if you changed them, set the tempo and track volumes \(hand).", "Choose Save Style from the page menu."]
        }
        return ["Copy the file to a USB stick formatted as FAT32 and plug it into the keyboard.",
                "Press STYLE PLAY. For a style that came from the keyboard, select that same style first. A Factory style must be copied to a User location before you can change it. Press RECORD, then choose to record a new Style, or to edit the current one.",
                "Go to \(importPage) and select the file. Tick Initialize only for a new Style.",
                "Hold SHIFT and touch Execute, so that every section is imported."]
            + (setChords ? ["In the Record pages, set each track's Key/Chord as \(hand), or the track will follow chords from the wrong key."] : [])
            + (chordTable ? ["In the Chord Table, choose which chords play which chord variation, as \(hand)."] : [])
            + ["Write the Style. Pick an empty User location for a new one.",
               "For a new style, or if you changed them, set the tempo and track volumes \(hand)."
                + (isRecent ? " If you still hear other sounds than you chose, tick Original Sound Set on the Main > Volume page." : "") + " Then write the Style Settings."]
    }
    /// How to bring in a file that holds one chord variation.
    public func singleSteps(_ part: PartID) -> [String] {
        guard isPa else { return styleSteps() }
        let target = "\(part.title), chord variation \(part.cv)"
        if self == .pa5x {
            return ["In Style Edit, select \(target).", "Choose Menu > Import/Export > Import SMF and select the file.", "Touch Execute, then save the Style."]
        }
        return ["Select the style and press RECORD to edit it.", "Go to \(importPage) and select the file.", "Set To E/CV to \(target).",
                "Touch Execute without holding SHIFT, then write the Style."]
    }
    public func sampleSteps(stereo: Bool = false, layered: Bool = false) -> [String] {
        // From the Sound chapter of every Pa manual: each oscillator has a High and a Low multisample.
        let assign = "Choose the multisample by name as the High one of oscillator 1, and set Velocity SW L->H to 001."
            + (layered ? " Give every other velocity layer an oscillator of its own in the same way, and set each oscillator's Velocity Zone to the range listed for that layer." : "")
            + (stereo && layered ? " Left and right sides need separate oscillators too, panned fully left (\(stereoSuffixes[0])) and right (\(stereoSuffixes[1]))." : "")
            + (stereo && !layered ? " Do the same for the right side (\(stereoSuffixes[1])) on oscillator 2, and pan the two fully left and right." : "")
        return switch self {
        case .pa5x: ["Copy the exported folder to a USB stick and plug it into the keyboard.", "Open Sample Edit > Menu > Import/Export > Import, and import each KMP file in the export.",
                     "In Sound Edit, start from an initialized Sound. \(assign) Then save the Sound."]
        case .workstation: ["Copy the export to a USB stick or disk.", "Load the KSC file from the Disk or Media page. It loads every multisample in the export.", "Build a Program from the multisamples."]
        default: ["Copy the exported folder to a USB stick formatted as FAT32 and plug it into the keyboard.",
                  "Press SOUND, then RECORD to enter Sampling mode. Choose Import from the page menu, and import each KMP file in the export.",
                  "Leave Sampling mode, and start a new Sound" + (isRecent ? " with Initialize Sound in the page menu" : "") + ".",
                  "Go to the Sound's Basic > OSC page and choose the RAM bank. \(assign) Then write the Sound."]
        }
    }
    public static let exportFromKorg = "On the keyboard, open the style in Style Record, go to the Export SMF page, hold SHIFT and touch Execute. SHIFT exports the whole style, not one section."
}
