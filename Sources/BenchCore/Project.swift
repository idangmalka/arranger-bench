import CryptoKit
import Foundation
import os

/// What a project file on disk must be for a save to replace it.
public enum SavedMark: Equatable, Sendable {
    /// Replace whatever is there.
    case any
    /// The very save that was opened or written last, by the id `open` or `save` returned.
    case known(UUID)
    /// A file from a version of the app that wrote no marks.
    case unmarked
}

/// Everything open in the app. Saved as a folder that Finder shows as one file:
///
///     project.json            the maps and the style, and which audio file belongs to which sample
///     Audio/<content>.s16     one file for each different recording, one channel after the other, little-endian
///     Audio/<content>.f32     the same as 32-bit floats, for audio that 16 bits cannot hold exactly
///
/// An audio file is named after its content and never changes. So a save adds the files that are new, then replaces
/// project.json in one step, then removes what is no longer needed. If the app ends anywhere in between, project.json and
/// every file it names are whole. Before each of the last two steps the disk is told to write out all it holds back, so the
/// same should be true if the power fails, as far as the disk obeys. Version 1 kept each sample in Audio/<sample id>.f32; it can still be opened. Version 3 has Chord Tables that were set by hand, which version 2 would lose. Version 4 has sounds of the person's own on style tracks, and is only written where there are any.
public struct Project: Equatable, Sendable, Codable {
    public static let fileExtension = "abench"
    static let currentVersion = 4
    public var version = Project.currentVersion
    public var banks: [Multisample]
    public var style: Style
    public var model: KeyboardModel
    /// Sounds of the person's own that the style plays and that are not among the banks. On the disk they stand behind the banks.
    public var sounds: [Multisample]?

    public init(banks: [Multisample], style: Style, model: KeyboardModel, sounds: [Multisample] = []) { self.banks = banks; self.style = style; self.model = model; self.sounds = sounds.isEmpty ? nil : sounds }

    private struct AudioInfo: Codable, Hashable {
        var channels: Int, frames: Int
        /// Nil in version 1.
        var file: String?
        func name(_ id: String) -> String { file ?? id + ".f32" }
    }
    private struct Stored: Codable {
        var project: Project; var audio: [String: AudioInfo]
        /// New at every save, so that one copy of the app can tell when another has saved the same file.
        var saved: UUID?
        /// How many of the banks at the end are `sounds`.
        var own: Int?
    }
    public struct ChangedOnDisk: LocalizedError {
        public var errorDescription: String? { "Another copy of the app has saved this project in the meantime." }
    }
}

// MARK: - Saving

public extension Project {
    /// Returns the mark of this save. Refuses to replace a file that is not the expected one.
    @discardableResult func save(to url: URL, expecting known: SavedMark = .any) throws -> UUID { try save(to: url, expecting: known) { try $0() } }
    /// Nil replaces whatever is there.
    @discardableResult func save(to url: URL, expecting known: UUID?) throws -> UUID { try save(to: url, expecting: known.map(SavedMark.known) ?? .any) }
}

extension Project {
    /// `commit` runs the one step that makes the save count, and may throw instead of running it.
    /// `flush` brings everything written so far to the disk for good, a given file and its folders last.
    @discardableResult func save(to url: URL, expecting known: SavedMark, flush: (URL) throws -> Void = Project.flush, commit: (() throws -> Void) throws -> Void) throws -> UUID {
        let fm = FileManager.default, id = UUID()
        func check() throws {
            guard known != .any, fm.fileExists(atPath: url.path) else { return }
            // A file that is there but cannot be read is not the expected one either.
            guard let now = Self.mark(url), known == (now.written ? .known(now.id) : .unmarked) || known == .known(now.id) else { throw ChangedOnDisk() }
        }
        try check()
        // Keeps two copies of the app from saving into the same folder at once.
        let lock = try Self.lock(url)
        defer { if let lock { close(lock) } }
        try check()

        var stored = Stored(project: self, audio: [:], saved: id), seen = Set<UUID>()
        let extra = sounds ?? []
        stored.project.banks += extra; stored.project.sounds = nil; stored.own = extra.isEmpty ? nil : extra.count
        stored.project.version = extra.isEmpty && style.ownIDs.isEmpty ? 3 : Self.currentVersion
        for b in stored.project.banks.indices {
            // Copies of a multisample can share ids; each stored sample needs its own.
            for i in stored.project.banks[b].zones.indices where !seen.insert(stored.project.banks[b].zones[i].id).inserted {
                stored.project.banks[b].zones[i].id = UUID(); seen.insert(stored.project.banks[b].zones[i].id)
            }
        }
        let zones = stored.project.banks.flatMap(\.zones), names = Self.sideBySide(zones.count) { Self.contentName(zones[$0].channels) }

        // Beside the target if there is no project to add to, so that a failed save leaves nothing behind.
        let isProject = Self.isFolder(url.appendingPathComponent("Audio")) && fm.fileExists(atPath: url.appendingPathComponent("project.json").path)
        let work = isProject ? nil : try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { if let work { try? fm.removeItem(at: work) } }
        let top = work?.appendingPathComponent(url.lastPathComponent) ?? url, audio = top.appendingPathComponent("Audio"), json = top.appendingPathComponent("project.json")
        if !isProject { try fm.createDirectory(at: audio, withIntermediateDirectories: true) }

        let there = Self.sizes(audio)
        // Audio that is there already is kept only if it is known to be good. A damaged file is written again.
        let wanted = Array(Dictionary(zip(names, zones)) { a, _ in a })
        let good = Self.sideBySide(wanted.count) { i -> String? in
            let (name, z) = wanted[i]
            return [name + ".s16", name + ".f32"].first { there[$0] != nil && Self.isGood(AudioInfo(channels: z.channels.count, frames: z.frames, file: $0), in: top) }
        }
        var written: [String: String] = [:], new: [URL] = []
        for (w, file) in zip(wanted, good) { written[w.key] = file }
        do {
            for (z, name) in zip(zones, names) {
                if written[name] == nil {
                    let (data, ending) = Self.bytes(z.channels), to = audio.appendingPathComponent(name + ending)
                    // One that replaces a damaged file stays even if this save fails, because the old project names it.
                    if there[name + ending] == nil { new.append(to) }
                    try Self.write(data, to: to)
                    if let s = Self.state(to) { Self.verified.withLock { $0[s] = name } }
                    written[name] = name + ending
                }
                stored.audio[z.id.uuidString] = AudioInfo(channels: z.channels.count, frames: z.frames, file: written[name]!)
            }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            let text = try enc.encode(stored), before = isProject && lock == nil ? Self.audioNames(json) : []
            if isProject {
                let draft = top.appendingPathComponent(Self.draftName)
                new.append(draft)
                try Self.write(text, to: draft, whole: false)
                try flush(draft)
                // Again, because writing a large project takes a while.
                try check()
                try commit { try Self.rename(draft, to: json) }
            } else {
                try Self.write(text, to: json)
                try flush(json)
                try check()
                try commit { if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: top) } else { try fm.moveItem(at: top, to: url) } }
            }
            // From here on the new project counts, and tidying up may fail without harm.
            // The old audio has to stay as long as the old project.json could come back.
            if isProject, (try? flush(json)) != nil {
                let used = Set(written.values)
                // Without a lock, a file nobody names yet may belong to a save that is still going on elsewhere.
                for name in there.keys where !used.contains(name) && (lock != nil ? Self.isOurs(name) : before.contains(name)) { try? fm.removeItem(at: audio.appendingPathComponent(name)) }
            }
        } catch {
            if isProject { for u in new { try? fm.removeItem(at: u) } }
            throw error
        }
        return id
    }

    private static let draftName = "project.json.new"

    /// The mark of the project on disk. One without a mark of its own gets one made from its text and date, so that a
    /// change by an old version of the app is noticed too.
    private static func mark(_ url: URL) -> (id: UUID, written: Bool)? {
        (try? Data(contentsOf: url.appendingPathComponent("project.json"))).map { mark($0, url) }
    }
    fileprivate static func mark(_ json: Data, _ url: URL) -> (id: UUID, written: Bool) {
        // The mark is the last thing in the file, so there is no need to take apart a file of several megabytes.
        let end = Data(#","saved":""#.utf8), tail = json.suffix(end.count + 38)
        if tail.starts(with: end), tail.suffix(2) == Data("\"}".utf8), let id = UUID(uuidString: String(decoding: tail.dropFirst(end.count).dropLast(2), as: UTF8.self)) { return (id, true) }
        struct Peek: Decodable { var saved: UUID? }
        if let id = (try? JSONDecoder().decode(Peek.self, from: json))?.saved { return (id, true) }
        var s = stat(), h = SHA256()
        stat(url.appendingPathComponent("project.json").path, &s)
        h.update(data: json)
        // FAT keeps even seconds only.
        h.update(data: Data("\(s.st_mtimespec.tv_sec / 2)".utf8))
        let b = Array(h.finalize())
        return (UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])), false)
    }

    /// Nil if there is no folder yet, or the disk knows no locks. Waits for what another copy is doing there.
    private static func lock(_ url: URL, _ kind: Int32 = LOCK_EX) throws -> Int32? {
        let start = Date()
        while true {
            let fd = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            if flock(fd, kind | LOCK_NB) == 0 {
                var a = stat(), b = stat()
                // The folder may have been replaced by another in between.
                if fstat(fd, &a) == 0, stat(url.path, &b) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev { return fd }
                close(fd)
            } else {
                let busy = errno == EWOULDBLOCK || errno == EINTR
                close(fd)
                guard busy else { return nil }
                guard Date().timeIntervalSince(start) < 20 else { throw FormatError("Another copy of the app is saving this project. Try again in a moment.") }
                usleep(20_000)
            }
        }
    }

    private static func isFolder(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }

    /// The files in a folder and their sizes.
    private static func sizes(_ folder: URL) -> [String: Int] {
        var out: [String: Int] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            var s = stat()
            if lstat(folder.path + "/" + name, &s) == 0, s.st_mode & S_IFMT == S_IFREG { out[name] = Int(s.st_size) }
        }
        return out
    }
    /// Only names this app gives to audio, so that anything else someone put there stays.
    private static func isOurs(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false), stem = String(parts[0])
        guard parts.count == 2 || parts.count == 3 && parts[2] == "new", ["s16", "f32"].contains(parts[1]) else { return false }
        return stem.count == 32 && stem.allSatisfy(\.isHexDigit) || UUID(uuidString: stem) != nil
    }
    private static func audioNames(_ json: URL) -> Set<String> {
        struct Peek: Decodable { var audio: [String: AudioInfo] }
        guard let d = try? Data(contentsOf: json), let p = try? JSONDecoder().decode(Peek.self, from: d) else { return [] }
        return Set(p.audio.map { $1.name($0) })
    }

    fileprivate static func contentName(_ channels: [[Float]]) -> String {
        var h = SHA256()
        h.update(data: Data("\(channels.count)|".utf8))
        for c in channels { c.withUnsafeBytes { h.update(bufferPointer: $0) } }
        return Fingerprint.hex(h.finalize())
    }

    /// 16-bit if that loses nothing, which is so for anything that came from a keyboard or a CD.
    private static func bytes(_ channels: [[Float]]) -> (Data, String) {
        let count = channels.reduce(0) { $0 + $1.count }
        var exact = true
        let small = [Int16](unsafeUninitializedCapacity: count) { out, done in
            var n = 0
            for c in channels where exact {
                for v in c {
                    let s = Int16(exactly: v * 32768)
                    // Compared by bits, because a negative zero would come back as a plain one and change the content's name.
                    guard let s, (Float(s) / 32768).bitPattern == v.bitPattern else { exact = false; break }
                    out[n] = s.littleEndian; n += 1
                }
            }
            done = n
        }
        if exact { return (small.withUnsafeBytes { Data($0) }, ".s16") }
        var d = Data(capacity: count * 4)
        for c in channels { c.withUnsafeBytes { d.append(contentsOf: $0) } }
        return (d, ".f32")
    }

    /// A file that carries its final name is whole: it is written under another one and brought to the disk first.
    private static func write(_ d: Data, to u: URL, whole: Bool = true) throws {
        let draft = whole ? u.appendingPathExtension("new") : u
        do {
            try d.write(to: draft)
            try sync(draft)
            if whole { try rename(draft, to: u) }
        } catch { try? FileManager.default.removeItem(at: draft); throw error }
    }
    private static func rename(_ a: URL, to b: URL) throws {
        guard Darwin.rename(a.path, b.path) == 0 else { throw failure(b) }
    }
    private static func failure(_ u: URL) -> Error { CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO), NSFilePathErrorKey: u.path]) }

    /// Hands a file or folder over to the disk. With `whole`, the disk must also write out what it holds back itself.
    private static func sync(_ u: URL, whole: Bool = false) throws {
        let fd = Darwin.open(u.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw failure(u) }
        defer { close(fd) }
        if whole, fcntl(fd, F_FULLFSYNC) == 0 { return }
        // Some disks do not know these calls, which must not stop a save. Any other error means that the data did not arrive.
        guard fsync(fd) == 0 || [EINVAL, ENOTSUP, ENOTTY].contains(errno) else { throw failure(u) }
    }
    /// `json` is project.json or its draft. The names in its folder and in Audio are brought to the disk as well.
    static func flush(_ json: URL) throws {
        let top = json.deletingLastPathComponent()
        for u in [top.appendingPathComponent("Audio"), top] { try sync(u) }
        try sync(json, whole: true)
    }

    /// A file as it was when its content was last seen to fit its name. Another number, size or time means it has to be read again.
    private struct FileState: Hashable { var disk: Int32, number: UInt64, size: Int64, times: [Int] }
    private static func state(_ u: URL) -> FileState? {
        var s = stat()
        guard lstat(u.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
        return FileState(disk: s.st_dev, number: s.st_ino, size: s.st_size, times: [s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec, s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec])
    }
    /// Files this copy of the app wrote or read whole, and their content's name, so that saving again need not read them all.
    private static let verified = OSAllocatedUnfairLock(initialState: [FileState: String]())
    private static func isGood(_ info: AudioInfo, in url: URL) -> Bool {
        guard let file = info.file, let s = state(url.appendingPathComponent("Audio").appendingPathComponent(file)) else { return false }
        return verified.withLock { $0[s] } == String(file.dropLast(4)) || load(info, in: url)?.intact == true
    }

    /// Runs `work` for each number on several threads. The results keep their order.
    static func sideBySide<T>(_ count: Int, width: Int = 8, _ work: (Int) -> T) -> [T] {
        var out = [T?](repeating: nil, count: count), next = 0
        let lock = NSLock()
        out.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: min(width, count)) { _ in
                while let i = lock.withLock({ () -> Int? in defer { next += 1 }; return next < count ? next : nil }) { p[i] = work(i) }
            }
        }
        return out.map { $0! }
    }
}

// MARK: - Opening

extension Project {
    /// Damaged or missing audio is reported and skipped, so the rest of the project still opens. `id` is for `SavedMark.known`.
    public static func open(_ url: URL) throws -> (project: Project, warnings: [String], id: UUID?) {
        // Another copy may save meanwhile, and take away files that are still to be read. The lock makes it wait.
        // On a disk without locks, the project is read again if that happened.
        let held = (try? lock(url, LOCK_SH)) ?? nil
        defer { if let held { close(held) } }
        for _ in 0..<3 {
            let r = try read(url)
            if r.warnings.isEmpty || mark(url).map({ $0.id == r.id }) ?? true { return r }
        }
        return try read(url)
    }

    /// What a project holds, without reading its audio.
    static func outline(_ url: URL) throws -> (project: Project, seconds: Double, bytes: Int, date: Date, mark: UUID) {
        let u = url.appendingPathComponent("project.json"), json = try Data(contentsOf: u), stored = try JSONDecoder().decode(Stored.self, from: json)
        guard stored.project.version <= currentVersion else { throw FormatError("This project was made by a newer version of Arranger Bench.") }
        var seconds = 0.0, bytes = 0
        for z in stored.project.banks.flatMap(\.zones) { if let a = stored.audio[z.id.uuidString] { seconds += Double(a.frames) / Double(max(1, z.sampleRate)); bytes += a.frames * a.channels * 2 } }
        return (stored.project, seconds, bytes, (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, mark(json, url).id)
    }

    private static func read(_ url: URL) throws -> (project: Project, warnings: [String], id: UUID?) {
        guard FileManager.default.fileExists(atPath: url.path) else { throw FormatError("“\(url.lastPathComponent)” can't be found. If it is on another drive, connect it first.") }
        let json: Data
        do { json = try Data(contentsOf: url.appendingPathComponent("project.json")) } catch {
            throw FormatError("“\(url.lastPathComponent)” is not an Arranger Bench project.")
        }
        struct Peek: Decodable { struct P: Decodable { var version: Int }; var project: P }
        if let v = try? JSONDecoder().decode(Peek.self, from: json).project.version, v > currentVersion {
            throw FormatError("This project was made by a newer version of Arranger Bench.")
        }
        var stored: Stored
        do { stored = try JSONDecoder().decode(Stored.self, from: json) } catch { throw FormatError("The project file is damaged.") }
        stored.project.version = currentVersion

        // Each file once, however many samples share it.
        func key(_ z: Zone) -> AudioInfo? { stored.audio[z.id.uuidString].map { AudioInfo(channels: $0.channels, frames: $0.frames, file: $0.name(z.id.uuidString)) } }
        let files = Array(Set(stored.project.banks.flatMap(\.zones).compactMap(key)))
        let audio = Dictionary(uniqueKeysWithValues: zip(files, sideBySide(files.count) { load(files[$0], in: url) }))
        var warnings: [String] = [], seen = Set<UUID>()
        for b in stored.project.banks.indices {
            var isWhole = true
            // What was damaged is another sound now, and must not take the place of a whole one in My Sounds.
            defer { if !isWhole, stored.project.banks[b].soundVersion != nil { stored.project.banks[b].soundVersion = UUID() } }
            stored.project.banks[b].zones = stored.project.banks[b].zones.compactMap { z in
                guard let k = key(z), let a = audio[k] ?? nil else { isWhole = false; warnings.append("The audio of “\(z.name)” is missing or damaged."); return nil }
                if !a.intact { isWhole = false; warnings.append("The audio of “\(z.name)” is not as it was saved. Listen to it before you use it.") }
                var z = z
                z.channels = a.channels
                z.sanitize()
                if !seen.insert(z.id).inserted { z.id = UUID(); seen.insert(z.id) }
                return z
            }
        }
        let own = clamp(stored.own ?? 0, 0, stored.project.banks.count), extra = stored.project.banks.suffix(own).filter { !$0.zones.isEmpty && $0.soundID != nil }
        stored.project.banks.removeLast(own); stored.project.sounds = extra.isEmpty ? nil : Array(extra)
        if stored.project.banks.isEmpty { stored.project.banks = [Multisample(name: "New Multisample")] }
        stored.project.style.sanitize()
        return (stored.project, warnings, mark(json, url).id)
    }

    /// `intact` is false if the content no longer fits the file's name.
    private static func load(_ info: AudioInfo, in url: URL) -> (channels: [[Float]], intact: Bool)? {
        // The name comes from a file that anyone can edit, so it must not lead out of the folder.
        guard let file = info.file, !file.contains("/"), !file.hasPrefix("."), (1...2).contains(info.channels), info.frames > 0, info.frames < 1 << 31 else { return nil }
        let small = file.hasSuffix(".s16"), n = info.frames, u = url.appendingPathComponent("Audio").appendingPathComponent(file), before = state(u)
        guard let d = try? Data(contentsOf: u), d.count == info.channels * n * (small ? 2 : 4) else { return nil }
        let whole = d.withUnsafeBytes { p in
            (0..<info.channels).map { c -> [Float] in
                if small { return BankCodec.pcm16(UnsafeRawBufferPointer(rebasing: p[(c * n * 2)..<((c + 1) * n * 2)]), little: true) }
                return [Float](unsafeUninitializedCapacity: n) { out, done in
                    for i in 0..<n { out[i] = Float(bitPattern: UInt32(littleEndian: p.loadUnaligned(fromByteOffset: (c * n + i) * 4, as: UInt32.self))) }
                    done = n
                }
            }
        }
        let stem = String(file.dropLast(4)), named = stem.count == 32, intact = !named || contentName(whole) == stem
        if named, intact, let before, before == state(u) { verified.withLock { $0[before] = stem } }
        return (whole.map { c in c.allSatisfy(\.isFinite) ? c : c.map { $0.isFinite ? $0 : 0 } }, intact)
    }
}

extension Zone {
    /// Forces every field into range, for data that came from a hand-edited or damaged file.
    mutating func sanitize() {
        sampleRate = clamp(sampleRate, 1000, 768_000)
        root = clamp(root, 0, 127); tune = clamp(tune, -99, 99); korgLevel = clamp(korgLevel, -99, 99)
        low = clamp(low, 0, 127); high = clamp(high, low, 127)
        velLow = clamp(velLow, 1, 127); velHigh = clamp(velHigh, velLow, 127)
        if validLoop == nil { loop = nil }
        if detected?.isUsable == false { detected = nil }
    }
}

extension Style {
    mutating func sanitize() {
        ppq = clamp(ppq, 24, 32_767); bpm = bpm.isFinite ? clamp(bpm, 20, 400) : 120
        parts = parts.filter { id, cv in
            (1...id.element.count).contains(id.number) && (1...id.element.chordVariations).contains(id.cv) && cv.tracks.count == StyleTrack.allCases.count
        }
        for id in parts.keys {
            parts[id]!.bars = clamp(parts[id]!.bars, 1, 999)
            parts[id]!.beats = clamp(parts[id]!.beats, 1, 32)
            if ![1, 2, 4, 8, 16, 32].contains(parts[id]!.beatUnit) { parts[id]!.beatUnit = 4 }
            for t in 0..<StyleTrack.allCases.count {
                parts[id]!.tracks[t].notes = parts[id]!.tracks[t].notes.filter { $0.tick >= 0 && $0.length > 0 && (0...127).contains($0.key) && (1...127).contains($0.velocity) }
                var ids = Set<UUID>()
                for i in parts[id]!.tracks[t].notes.indices where !ids.insert(parts[id]!.tracks[t].notes[i].id).inserted { parts[id]!.tracks[t].notes[i].id = UUID() }
                parts[id]!.tracks[t].controls.removeAll { $0.tick < 0 }
                for k in [\TrackData.bankMSB, \.bankLSB, \.program, \.expression, \.volume] {
                    parts[id]!.tracks[t][keyPath: k] = parts[id]!.tracks[t][keyPath: k].map { clamp($0, 0, 127) }
                }
                if let c = parts[id]!.tracks[t].source { parts[id]!.tracks[t].source = SourceChord(root: (c.root % 12 + 12) % 12, type: c.type) }
            }
        }
    }
}
