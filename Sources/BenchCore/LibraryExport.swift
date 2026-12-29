import Foundation

/// Writes recordings as WAV files, a few at a time, so that a whole library needs no more memory than one recording.
public enum LibraryExport {
    public struct Options: Sendable, Equatable {
        public var folderPerBank = false, keepLoops = true, joinSides = true
        public init() {}
    }
    public struct Item: Sendable {
        public var recording: Recording
        /// Inside the export folder.
        public var path: String
        public var bytes: Int
        var side = ""
    }
    public struct Plan: Sendable {
        public var items: [Item] = [], options = Options()
        var bankNames: [String] = [], slots: [SampleRef: Int] = [:]
        public var bytes: Int { items.reduce(0) { $0 + $1.bytes } }
        /// What the files take on this disk, which hands out space in blocks.
        public func bytes(on folder: URL) -> Int {
            var s = statfs()
            let block = statfs(folder.path, &s) == 0 ? max(1, Int(s.f_bsize)) : 4096
            return items.reduce(0) { $0 + ($1.bytes + block - 1) / block * block }
        }
    }
    public struct Failure: Sendable, Equatable {
        public var name: String, reason: String
        public init(name: String, reason: String) { self.name = name; self.reason = reason }
    }
    public struct Outcome: Sendable {
        public var folder: URL, written = 0, failures: [Failure] = []
        /// Not tried, because the person stopped it.
        public var skipped = 0
        public var hasIndex = false
        /// The disk with the banks went away, which ended it.
        public var sourceGone = false
    }
    static let diskFull = "The disk is full.", bankUnreadable = "The bank file is missing or can't be read.", sourceGone = "The disk with the samples is not connected.", targetGone = "The folder to export to can't be reached."

    /// A FAT32 folder has room for about this many files with long names.
    public static let filesPerFolder = 5000
    /// Header, `smpl` chunk with one loop, and the audio.
    static func fileBytes(frames: Int, channels: Int) -> Int { 112 + frames * channels * 2 }

    public static func plan(_ recordings: [Recording], in library: BankLibrary, _ options: Options = Options()) -> Plan {
        var o = options
        if recordings.count > filesPerFolder { o.folderPerBank = true }
        var p = Plan(options: o, bankNames: library.banks.map { $0.url.deletingPathExtension().lastPathComponent })
        var used = Set<String>(), next: [String: Int] = [:]
        func add(_ r: Recording, _ name: String, side: String) {
            let bank = p.bankNames[r.left.bank], folder = o.folderPerBank ? fileName(bank) + "/" : "", base = fileName(name)
            func key(_ s: String) -> String { (folder + s).precomposedStringWithCanonicalMapping.lowercased() }
            var stem = base
            if used.contains(key(stem)) {
                if !o.folderPerBank { stem = "\(base) (\(fileName(bank)))" }
                let first = stem
                while used.contains(key(stem)) { let n = next[key(first), default: 2]; next[key(first)] = n + 1; stem = "\(first) \(n)" }
            }
            used.insert(key(stem))
            for x in [r.left] + (r.right.map { [$0] } ?? []) { p.slots[x] = library[x].slot > 0 ? library[x].slot : x.sample }
            p.items.append(Item(recording: r, path: folder + stem + ".wav", bytes: fileBytes(frames: r.frames, channels: r.isStereo ? 2 : 1), side: side))
        }
        for r in recordings {
            guard !o.joinSides, let right = r.right else { add(r, r.name, side: ""); continue }
            for (x, s) in [(r.left, "L"), (right, "R")] {
                var one = r
                one.left = x; one.right = nil; one.pairing = .mono; one.frames = library[x].frames
                add(one, "\(r.name) \(s)", side: s)
            }
        }
        return p
    }

    /// Safe on every disk a Mac writes, FAT32 sticks included.
    public static func fileName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var t = String(s.unicodeScalars.map { bad.contains($0) ? "_" : Character($0) }).trimmingCharacters(in: .whitespaces)
        t = String(t.prefix(80))
        while t.hasSuffix(".") || t.hasSuffix(" ") { t.removeLast() }
        if t.hasPrefix(".") { t = "_" + t.dropFirst() }
        return t.isEmpty ? "Recording" : t
    }

    public static func freeBytes(at folder: URL) -> Int? {
        var s = statfs()
        return statfs(folder.path, &s) == 0 ? Int(s.f_bavail) * Int(s.f_bsize) : nil
    }

    /// A folder that did not exist before, so that nothing in it can be replaced.
    public static func newFolder(_ name: String, in parent: URL) throws -> URL {
        for n in 1... {
            let u = parent.appendingPathComponent(n == 1 ? name : "\(name) \(n)", isDirectory: true)
            if mkdir(u.path, 0o777) == 0 { Companion.remove(for: u); return u }
            guard errno == EEXIST else { throw FormatError(errno == ENOSPC ? diskFull : "“\(parent.lastPathComponent)” can't be written to.") }
        }
        fatalError()
    }

    /// Writes every item it can. Cancelling the task stops it; what has been written stays, whole files only.
    public static func run(_ plan: Plan, audio: LibraryAudio, into folder: URL, width: Int = 4, progress: @escaping @Sendable (_ done: Int) -> Void = { _ in }) async -> Outcome {
        var out = Outcome(folder: folder), rows = [Int: Row](), failed: [Int: String] = [:], stopped: String?, next = 0
        let library = audio.library, homes = await away { Dictionary(library.banks.map { $0.url.deletingLastPathComponent() }.map { ($0, SourceFolder($0)) }) { a, _ in a } }
        for f in Set(plan.items.compactMap { $0.path.contains("/") ? String($0.path.split(separator: "/")[0]) : nil }) { let u = folder.appendingPathComponent(f); mkdir(u.path, 0o777); Companion.remove(for: u) }
        await withTaskGroup(of: (Int, Result<Row, any Error>, gone: Bool).self) { group in
            func add() {
                guard next < plan.items.count, stopped == nil, !Task.isCancelled else { return }
                let i = next, item = plan.items[i], options = plan.options
                next += 1
                group.addTask {
                    do { return (i, .success(try await write(item, options, audio, to: folder.appendingPathComponent(item.path))), false) } catch {
                        guard case BankError.unavailable = error else { return (i, .failure(error), false) }
                        // One bad file must not end the export of all the others.
                        let from = Set([item.recording.left, item.recording.right].compactMap { $0.map { library.banks[$0.bank].url.deletingLastPathComponent() } })
                        return (i, .failure(error), await away { from.contains { homes[$0]?.isGone == true } })
                    }
                }
            }
            for _ in 0..<max(1, width) { add() }
            for await (i, r, gone) in group {
                switch r {
                case .success(let row): out.written += 1; rows[i] = row
                case .failure(is CancellationError): out.skipped += 1
                case .failure(let e):
                    let why = reason(e, gone: gone)
                    if why == diskFull || why == targetGone || why == sourceGone { stopped = why }
                    failed[i] = why; rows[i] = Row(problem: why)
                }
                progress(out.written + failed.count)
                add()
            }
        }
        out.sourceGone = stopped == sourceGone
        // Nothing is left out without being counted.
        for i in next..<max(next, plan.items.count) {
            if let stopped { failed[i] = stopped; rows[i] = Row(problem: stopped) } else { out.skipped += 1 }
        }
        out.failures = failed.sorted { $0.key < $1.key }.map { Failure(name: plan.items[$0.key].recording.name, reason: $0.value) }
        out.hasIndex = (try? place(Data(index(plan, rows).utf8), at: folder.appendingPathComponent("index.csv"))) != nil
        return out
    }

    /// One recording, for a drag to the Finder.
    public static func write(_ r: Recording, audio: LibraryAudio, to url: URL) async throws {
        _ = try await write(Item(recording: r, path: url.lastPathComponent, bytes: 0), Options(), audio, to: url)
    }

    struct Row: Sendable { var loop: SampleLoop?, standing: LibraryAudio.Standing?, problem = "" }

    private static let disk = DispatchQueue(label: "bench.library-export", qos: .userInitiated, attributes: .concurrent)

    private static func write(_ item: Item, _ o: Options, _ audio: LibraryAudio, to url: URL) async throws -> Row {
        let clip = try await audio.clip(item.recording)
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { c in
            disk.async {
                c.resume(with: Result {
                    var z = clip.zone
                    if !o.keepLoops { z.loop = nil }
                    let root = RootGuess(z, note: item.recording.note)
                    if let n = root.note { z.root = n; z.tune = 0 }
                    var data = AudioFiles.wav(z)
                    // Samplers take a root key in the file as fact, so none is written unless it is known or a loop needs the chunk.
                    if z.validLoop == nil, root.note == nil { data = without("smpl", data) }
                    try place(data, at: url)
                    return Row(loop: z.validLoop, standing: clip.standing)
                })
            }
        }
    }

    static func without(_ chunk: String, _ d: Data) -> Data {
        let b = [UInt8](d)
        var at = 12
        while at + 8 <= b.count {
            let size = Int(b[at + 4]) | Int(b[at + 5]) << 8 | Int(b[at + 6]) << 16 | Int(b[at + 7]) << 24, end = at + 8 + size + size % 2
            guard end <= b.count else { return d }
            if b[at..<at + 4].elementsEqual(chunk.utf8) {
                var w = ByteWriter()
                w.tag("RIFF"); w.le32(b.count - (end - at) - 8); w.data.append(contentsOf: b[8..<at]); w.data.append(contentsOf: b[end...])
                return w.data
            }
            at = end
        }
        return d
    }

    /// Writes beside the target and then renames, so a file with the final name is always whole and never takes another's place.
    static func place(_ data: Data, at url: URL) throws {
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(8)).part")
        let fd = open(part.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o666)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var failure: Int32 = data.withUnsafeBytes { p in
            var at = 0
            while at < p.count {
                let n = Darwin.write(fd, p.baseAddress! + at, min(p.count - at, 1 << 20))
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return n < 0 ? errno : ENOSPC }
                at += n
            }
            return 0
        }
        // Some disks only find out here that they are full.
        if close(fd) != 0, failure == 0 { failure = errno }
        if failure == 0, renamex_np(part.path, url.path, UInt32(RENAME_EXCL)) != 0 {
            failure = errno
            // FAT disks do not know this kind of rename.
            if failure == ENOTSUP || failure == EINVAL { failure = access(url.path, F_OK) == 0 ? EEXIST : rename(part.path, url.path) == 0 ? 0 : errno }
        }
        if failure != 0 { unlink(part.path) }
        // The rename can leave the companion of the old name behind.
        Companion.remove(for: part)
        guard failure == 0 else { throw POSIXError(.init(rawValue: failure) ?? .EIO) }
        Companion.remove(for: url)
    }

    private static func away<T>(_ f: @escaping () -> T) async -> T { await withCheckedContinuation { c in disk.async { c.resume(returning: f()) } } }

    /// Without the recording's name, so that equal causes can be counted together. `gone` says that the whole disk is away
    /// (see `SourceFolder`), not just this file.
    public static func reason(_ e: any Error, gone: Bool = false) -> String {
        switch e {
        case BankError.unavailable: return gone ? sourceGone : bankUnreadable
        case BankError.changed: return "The bank changed since it was read. Open the folder again."
        case BankError.damaged: return "The recording is damaged."
        case BankError.unsupported: return "This kind of compression could not be decoded."
        case let e as POSIXError where [.ENOSPC, .EDQUOT].contains(e.code): return diskFull
        case let e as POSIXError where [.ENOENT, .ENXIO, .ENODEV].contains(e.code): return targetGone
        case let e as POSIXError where e.code == .EEXIST: return "A file with this name appeared in the meantime. It was not replaced."
        case let e as POSIXError where [.EROFS, .EACCES, .EPERM].contains(e.code): return "The folder can't be written to."
        default: return e.localizedDescription
        }
    }

    /// Every item has a line, whether it could be written or not.
    static func index(_ plan: Plan, _ rows: [Int: Row]) -> String {
        func cell(_ s: String) -> String { s.contains(where: { ",\"\n\r;".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        func place(_ r: SampleRef?) -> [String] { r.map { [plan.bankNames[$0.bank], String((plan.slots[$0] ?? $0.sample) + 1)] } ?? ["", ""] }
        // The mark at the front makes Excel read accents correctly.
        var out = "\u{FEFF}File,Name,Bank,Position,Right bank,Right position,Channels,Rate,Frames,Seconds,Loop start,Loop end,Sound,Problem\r\n"
        for (i, x) in plan.items.enumerated() {
            let r = x.recording, row = rows[i] ?? Row(problem: "Not exported: stopped.")
            let sound = !r.isCompressed ? "Uncompressed" : row.standing.map { s -> String in
                if s.certainty == .recovered, let p = s.pick { return p == .byEar ? "Chosen by ear" : "Best guess, not listened to" }
                return switch s.certainty { case .exact: "Decoded exactly"; case .proved: "Decoded, confirmed"; case .recovered: "Decoded from the audio alone"; case .check: "Check by ear" }
            } ?? "Compressed"
            let cells = [row.problem.isEmpty ? x.path : "", x.side.isEmpty ? r.name : "\(r.name) \(x.side)"] + place(r.left) + place(r.right)
                + [r.isStereo ? "2" : "1", "\(r.rate)", "\(r.frames)", String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), r.duration),
                   row.loop.map { "\($0.start)" } ?? "", row.loop.map { "\($0.end)" } ?? "", sound, row.problem]
            out += cells.map(cell).joined(separator: ",") + "\r\n"
        }
        return out
    }
}

/// A folder with banks. Tells a disk that was pulled out from a single file that can't be read.
public struct SourceFolder: Sendable {
    let path: String, disk: Int32?
    public init(_ folder: URL) { path = folder.path; disk = Self.disk(path) }
    /// Asks the disk, so not for the main thread. A mount folder can stay behind when its stick is gone.
    public var isGone: Bool { let now = Self.disk(path); return now == nil || disk != nil && now != disk }
    private static func disk(_ p: String) -> Int32? { var s = stat(); return stat(p, &s) == 0 ? s.st_dev : nil }
}

/// The most likely root key of a recording, from its sound and from the note in its name.
public struct RootGuess: Sendable, Equatable {
    /// Nil if neither says anything.
    public var note: Int?
    /// Why a person should check it, in plain words.
    public var doubt: String?
    public var detected: PitchEstimate?
    /// The name or the sound says which note it is. Drums and loops often give no pitch, or a poor guess.
    public let isClear: Bool

    /// In a name the letter is nearly always right and the octave often is not, so the octave comes from the sound.
    public init(_ z: Zone, note named: Int?) {
        detected = z.detected ?? PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate)
        isClear = named != nil || detected?.isUncertain == false
        switch (detected, named) {
        case (let d?, let n?):
            let off = ((d.note - n) % 12 + 12) % 12
            if off == 0 { note = d.note } else if off == 1 || off == 11 {
                // A slightly mistuned recording of the named note.
                note = d.note + (off == 1 ? -1 : 1)
            } else { note = n; if !d.isUncertain { doubt = "Named \(noteName(n)), but sounds like \(noteName(d.note))" } }
        case (let d?, nil): note = d.note; if d.isUncertain { doubt = "Root key hard to hear" }
        case (nil, let n?): note = n
        case (nil, nil): doubt = "No clear pitch"
        }
        note = note.map { clamp($0, 0, 127) }
    }
}
