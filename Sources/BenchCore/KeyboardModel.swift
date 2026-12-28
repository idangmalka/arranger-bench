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

    public var styleSteps: [String] {
        guard isPa else { return ["This keyboard has no arranger styles. Choose a Pa model."] }
        if self == .pa5x {
            return ["Open Style Edit, then Menu > Import/Export > Import SMF, and select the file.",
                    "Set the file type to “MIDI file of an exported Style/Pad”.",
                    "Touch Execute. Sounds are imported only into empty tracks.",
                    "Set tempo and track volumes in Home mode, then save the Style."]
        }
        let menu = [.pa4x, .pa1000, .pa700].contains(self) ? "Style/Pad Record > Import/Export > Import SMF" : "Style Record > Import: Import SMF"
        return ["Open \(menu) and select the file.",
                "Tick Initialize for a new Style. Leave it off if the file came from a Style already on the keyboard.",
                "Hold SHIFT and touch Execute, so that every section is imported.",
                "Set tempo and track volumes in the Style Settings, then save the Style."]
    }
    public var sampleSteps: [String] {
        switch self {
        case .pa5x: ["Open Sample Edit > Menu > Import/Export > Import.", "Import each KMP file in the export, then build a Sound from the multisamples."]
        case .workstation: ["Load the KSC file from the Disk or Media page. It loads every multisample in the export."]
        default: ["Open Sampling, then choose Import.", "Import each KMP file in the export, then build a Sound from the multisamples."]
        }
    }
}
