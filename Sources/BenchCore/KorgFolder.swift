import Foundation

/// What a .SET or .KST folder, or any folder, holds. Decided by the first bytes of each file, because one extension means
/// different things on different keyboards: a .KSC is a sample list for a Triton and a Keyboard Set on a Pa5X.
public struct KorgFolder: Sendable, Equatable {
    public enum Kind: Sendable {
        case sampleBank, keyMap, styleBank, padBank, soundBank, pa5xStyle, pa5xPad
        /// Known, and of no use here: global settings, voice presets, Keyboard Sets, SongBook.
        case ignored
        /// Not a Pa file, or a version this app does not know. The app's other readers decide.
        case other
    }
    public var banks: [URL] = [], keyMap: URL?, styles: [URL] = [], pads: [URL] = [], sounds: [URL] = [], ignored: [URL] = [], other: [URL] = []
    /// Filled when more than one set was given. `keyMap` is the one whose set has the most banks here.
    public var otherKeyMaps: [URL] = []
    public init() {}

    /// Everyday files that no Korg container hides behind, so a folder of thousands of recordings is not opened one by one.
    private static let plain: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "mp3", "m4a", "mid", "midi", "kar", "sf2", "ksf",
                                             "txt", "pdf", "csv", "xml", "htm", "html", "jpg", "jpeg", "png", "zip", "doc", "docx"]

    /// Reads a few kilobytes at the front, whatever the size of the file. Never throws: a file that names itself a Pa file but is
    /// damaged goes to the reader for its extension, which can say what is wrong.
    public static func kind(of url: URL) -> Kind {
        let ext = url.pathExtension.lowercased()
        guard !plain.contains(ext) else { return .other }
        let named: Kind = switch ext { case "pcm": .sampleBank; case "sty": .styleBank; case "pad": .padBank; case "pcg": .soundBank; default: .other }
        let f: RangedFile, front: [UInt8]
        do {
            f = try RangedFile(url)
            f.expectScatteredReads()
            front = try f.read(at: 0, count: min(f.stamp.size, 1 << 14))
        } catch { return named }
        if front.starts(with: [1, 0, 1, 0x14]) {
            do { return try container(f, front) } catch { return ext == "kmp" ? .keyMap : ["prf", "sbd"].contains(ext) ? .ignored : named }
        }
        if front.starts(with: Array("Root\0".utf8)) { return tree(f, front, ext) }
        return .other
    }

    private static func container(_ f: RangedFile, _ front: [UInt8]) throws -> Kind {
        let damaged = FormatError("This Korg file is damaged.")
        func bytes(_ at: Int, _ n: Int) throws -> [UInt8] { at + n <= front.count ? Array(front[at..<at + n]) : try f.read(at: at, count: n) }
        func be32(_ at: Int) throws -> Int { try bytes(at, 4).reduce(0) { $0 << 8 | Int($1) } }
        guard try be32(8) == 0x0200_0018, try bytes(23, 4) == Array("KORF".utf8) else { throw damaged }
        let at = 16 + (try be32(12)), tag = try be32(at), size = try be32(at + 4)
        guard [0x0500_0018, 0x0501_0018, 0x0501_0118].contains(tag) else { return .other }
        guard size <= 1 << 22 else { throw damaged }
        let kinds = Set(try KorgSet.entries(tag: tag, try bytes(at + 8, size)).compactMap(\.id.first))
        // Style banks also hold settings (7), and so does the SongBook.
        if kinds.contains(6) { return .sampleBank }
        if kinds.contains(2) { return .styleBank }
        if kinds.contains(9) { return .padBank }
        if kinds.contains(4) { return .soundBank }
        // Sets from before the Pa3X keep their multisamples in a layout this app cannot read.
        if kinds.contains(5) { return try be32(at + 8 + size) >> 24 == 0x11 ? .keyMap : .ignored }
        return .ignored
    }

    /// The Pa5X's own files. What lies at the top tells them apart, and only a chord sequence needs its extension.
    private static func tree(_ f: RangedFile, _ front: [UInt8], _ ext: String) -> Kind {
        guard front.count >= 11, front[5] == 1, front[6] == 0 else { return .other }
        var p = 11, names: [String] = []
        while p < f.stamp.size, names.count < 64 {
            guard let head = p + 512 <= front.count ? Array(front[p..<p + 512]) : try? f.read(at: p, count: min(512, f.stamp.size - p)) else { break }
            let parts = head.split(separator: 0, maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, parts[2].count >= 4 else { break }
            names.append(String(decoding: parts[1], as: UTF8.self))
            p += parts[0].count + parts[1].count + 6 + parts[2].prefix(4).reduce(0) { $0 << 8 | Int($1) }
        }
        if names.contains("StageDescription.xml") || ext == "stg" { return .pa5xStyle }
        return ext == "pdc" || names.contains("Main.mid") && !["csc", "msc", "ksc"].contains(ext) ? .pa5xPad : .ignored
    }

    /// Files directly given are sorted the same way as the contents of folders.
    /// Pa5X pads go to `ignored` for now: they cannot be read before a real one has been seen.
    public static func scan(_ urls: [URL]) -> KorgFolder {
        var files: [URL] = [], seen = Set<String>()
        func add(_ u: URL) { if seen.insert(u.resolvingSymlinksInPath().path).inserted { files.append(u) } }
        func isProject(_ u: URL) -> Bool { u.pathExtension.lowercased() == Project.fileExtension }
        func isFolder(_ u: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
        for given in urls {
            // A link to a folder has to be resolved first, or it looks empty.
            let u = given.resolvingSymlinksInPath()
            guard isFolder(u), !isProject(u) else { add(given); continue }
            // Hidden files matter here: a Mac leaves a “._RAM01.PCM” beside every bank it copies to a stick.
            guard let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey], options: .skipsHiddenFiles) else { continue }
            for case let x as URL in all {
                let v = try? x.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                // Links to folders found inside are left alone: one may lead back here, or to the whole disk.
                if v?.isSymbolicLink == true, isFolder(x) { continue }
                guard v?.isDirectory == true else { add(x); continue }
                // An app or a project is one thing to the person. A set stays a folder, even if some other app claims its extension.
                if isProject(x) || v?.isPackage == true && !["set", "kst"].contains(x.pathExtension.lowercased()) { all.skipDescendants() }
            }
        }
        var out = KorgFolder(), maps: [URL] = []
        for u in files.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
            switch kind(of: u) {
            case .sampleBank: out.banks.append(u)
            case .keyMap: maps.append(u)
            case .styleBank, .pa5xStyle: out.styles.append(u)
            case .padBank: out.pads.append(u)
            case .soundBank: out.sounds.append(u)
            case .pa5xPad, .ignored: out.ignored.append(u)
            case .other: out.other.append(u)
            }
        }
        /// MULTISMP/RAM.KMP and PCM/RAM01.PCM share the folder two levels up.
        func set(_ u: URL) -> String { u.standardizedFileURL.deletingLastPathComponent().deletingLastPathComponent().path }
        let banks = Dictionary(grouping: out.banks, by: set).mapValues(\.count)
        if let best = maps.indices.max(by: { (banks[set(maps[$0])] ?? 0, $1) < (banks[set(maps[$1])] ?? 0, $0) }) { out.keyMap = maps.remove(at: best) }
        out.otherKeyMaps = maps
        return out
    }
}
