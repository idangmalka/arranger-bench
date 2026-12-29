import CryptoKit
import Foundation

/// Turns a line of the library into sound: finds the decoder's numbers, joins the sides and settles the loop.
///
/// For a compressed recording the numbers come from the first of these that has them: the set's RAM.KMP, what the person chose by
/// ear, and the codes themselves. If one side of a stereo recording is unsure and the other is not, the answer that sounds like
/// the other side is taken, but it keeps the mark.
public actor LibraryAudio {
    public struct Clip: Sendable {
        public var zone: Zone
        /// Nil for a recording that was never compressed. For stereo, the lower of the two sides.
        public var certainty: KorgCompression.Certainty?
        public init(zone: Zone, certainty: KorgCompression.Certainty?) { self.zone = zone; self.certainty = certainty }
    }
    typealias Coefficients = KorgCompression.Coefficients
    typealias Solution = KorgCompression.Solution

    let library: BankLibrary, store: SampleStore, keyMap: KorgKeyMap?
    /// What the person should know about where the numbers came from, in plain words. Complete once a compressed recording has been read.
    public private(set) var notes: [String] = []

    private let asked = DiskQueue(width: 2), later = DiskQueue(width: 2)
    private var memory: Memory
    private var hashes: [SampleRef: String] = [:], held: [(ref: SampleRef, codes: [UInt8])] = [], offered: [[SampleRef]: [[Coefficients?]]] = [:]
    private var waiting = 0, trial: Task<Trial, any Error>?, saving: Task<Void, Never>?

    /// `cache` is the file where found numbers are kept between visits. The choices by ear go into a file of their own beside it.
    public init(library: BankLibrary, store: SampleStore, keyMap: KorgKeyMap?, cache: URL?) {
        self.library = library; self.store = store; self.keyMap = keyMap
        memory = Memory(cache)
        // An id can stand for two different recordings. The file names only the id and the rate.
        var numbers: [Name: [Coefficients]] = [:], users: [Name: [SampleRef]] = [:]
        for s in keyMap?.samples ?? [] where s.id != 0 {
            let name = Name(id: s.id, rate: s.rate)
            if let c = s.coefficients, numbers[name]?.contains(c) != true { numbers[name, default: []].append(c) }
        }
        if !numbers.isEmpty { for ref in library.refs { let s = library[ref], name = Name(id: s.id, rate: s.rate); if s.encoding == .compressed8, numbers[name] != nil { users[name, default: []].append(ref) } } }
        self.numbers = numbers; self.users = users
    }
    private struct Name: Hashable { var id: UInt64, rate: Int }
    /// What the key map says for a name, and the compressed recordings that go by it.
    private let numbers: [Name: [Coefficients]], users: [Name: [SampleRef]]
    private func name(_ ref: SampleRef) -> Name { let s = library[ref]; return Name(id: s.id, rate: s.rate) }

    // MARK: For the window

    public func clip(_ r: Recording) async throws -> Clip {
        waiting += 1; defer { waiting -= 1 }
        let sides = try await sides(r, .userInitiated)
        return try await clip(r, sides, sides.map(\.solution?.coefficients), Self.certainty(sides))
    }

    /// Every answer for a compressed recording, the current one first. Four at most, and none for a recording that was never
    /// compressed. Answers that would sound the same are left out, so there can be only one.
    public func answers(_ r: Recording) async throws -> [Clip] {
        waiting += 1; defer { waiting -= 1 }
        let sides = try await sides(r, .userInitiated)
        guard sides.contains(where: { $0.isCompressed }) else { return [] }
        let lists = sides.map { s -> [Coefficients?] in s.solution.map { [$0.coefficients] + $0.alternatives } ?? [nil] }
        var picks = lists.count == 1 ? lists[0].map { [$0] } : lists[0].flatMap { l in lists[1].map { [l, $0] } }
        if lists.count == 2, lists[0].count > 1, lists[1].count > 1 {
            // Two unsure sides make many combinations. The sides of one recording are alike, so the ones that fit each other come first.
            let sound = try await decoded(sides, lists)
            let order = try await Self.compute(.userInitiated) { _ in
                sound[0].indices.flatMap { i in sound[1].indices.map { j in (i * sound[1].count + j, Self.likeness(sound[0][i], sound[1][j])) } }.dropFirst().sorted { $0.1 > $1.1 }.map(\.0)
            }
            picks = [picks[0]] + order.map { picks[$0] }
        }
        picks = Array(picks.prefix(4))
        var out: [Clip] = []
        for (i, p) in picks.enumerated() { out.append(try await clip(r, sides, p, i == 0 ? Self.certainty(sides) : .check)) }
        offered[Self.refs(r)] = picks
        return out
    }

    /// Remembers which of `answers` the person chose by ear. From then on it counts as `recovered`.
    public func choose(_ answer: Int, for r: Recording) async {
        guard let picks = offered[Self.refs(r)], picks.indices.contains(answer), let sides = try? await sides(r, .userInitiated) else { return }
        for (s, c) in zip(sides, picks[answer]) {
            guard let c, let old = s.solution, old.certainty == .check || old.coefficients != c, old.certainty != .exact else { continue }
            if let h = try? await hash(s.ref, .userInitiated) { memory.choices[h] = c; memory.unsaved[h] = c }
        }
        offered[Self.refs(r)] = nil
        await save()
    }
    private static func refs(_ r: Recording) -> [SampleRef] { [r.left] + (r.right.map { [$0] } ?? []) }

    /// Decodes in the background at low priority. Requests from `clip` go first. `progress` hears a few times a second how many rows
    /// are done and everything found so far. Ends early with an error when cancelled or when the disk is gone; what was found stays.
    /// A recording that can't be read is passed over.
    public func prepare(_ rows: [Recording], progress: @escaping @Sendable (_ done: Int, _ certainty: [SampleRef: KorgCompression.Certainty]) -> Void) async throws {
        let work = rows.filter { r in Self.refs(r).contains { library[$0].encoding == .compressed8 } }
        var done = rows.count - work.count, found: [SampleRef: KorgCompression.Certainty] = [:], told = ContinuousClock.now, next = 0
        do {
            try await withThrowingTaskGroup(of: [Side].self) { group in
                func add() {
                    guard next < work.count else { return }
                    let r = work[next]
                    next += 1
                    group.addTask(priority: .utility) {
                        while await self.waiting > 0 { try await Task.sleep(for: .milliseconds(20)) }
                        do { return try await self.sides(r, .utility) } catch let e as BankError {
                            if case .unavailable = e { throw e }
                            return []
                        }
                    }
                }
                for _ in 0..<max(2, ProcessInfo.processInfo.activeProcessorCount) { add() }
                while let sides = try await group.next() {
                    done += 1
                    for s in sides { if let c = s.certainty { found[s.ref] = c } }
                    if told.duration(to: .now) > .milliseconds(150) { progress(done, found); told = .now; saveSoon() }
                    try Task.checkCancellation()
                    add()
                }
            }
        } catch {
            await save()
            throw Task.isCancelled ? CancellationError() : error
        }
        progress(done, found)
        await save()
    }

    // MARK: Finding the numbers

    /// One side of a recording. Without a solution it is silent, or was never compressed.
    private struct Side: Sendable {
        var ref: SampleRef, isCompressed = true, solution: Solution? = nil, codes: [UInt8]? = nil
        var isSilent: Bool { isCompressed && solution == nil }
        var certainty: KorgCompression.Certainty? { isCompressed ? solution?.certainty ?? .proved : nil }
    }
    private static func certainty(_ sides: [Side]) -> KorgCompression.Certainty? { sides.compactMap(\.certainty).min() }

    private func sides(_ r: Recording, _ hurry: DispatchQoS.QoSClass) async throws -> [Side] {
        guard let right = r.right else { return [try await side(r.left, hurry)] }
        async let a = side(r.left, hurry), b = side(right, hurry)
        var both = try await [a, b]
        // The side that is sure settles the other one.
        for (unsure, sure) in [(0, 1), (1, 0)] {
            guard let s = both[unsure].solution, s.certainty == .check, !s.alternatives.isEmpty, both[sure].certainty != .check, !both[sure].isSilent else { continue }
            let all = [s.coefficients] + s.alternatives, one = try await decoded([both[unsure], both[sure]], [all, [both[sure].solution?.coefficients]], hurry)
            let likeness = try await Self.compute(hurry) { _ in one[0].map { Self.likeness($0, one[1][0]) } }
            if let best = likeness.indices.max(by: { likeness[$0] < likeness[$1] }), best > 0, likeness[best] >= 0.9 {
                both[unsure].solution = Solution(all[best], .check, alternatives: all.indices.filter { $0 != best }.map { all[$0] })
            }
        }
        return both
    }

    private func side(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> Side {
        let s = library[ref]
        guard s.encoding == .compressed8 else { return Side(ref: ref, isCompressed: false) }
        let named = numbers[name(ref)] ?? [], trial = named.isEmpty ? .wrong : try await tryKeyMap()
        if trial == .right, named.count == 1, try await isAlone(ref, hurry) { return Side(ref: ref, solution: Solution(named[0], .exact)) }

        let h = try await hash(ref, hurry)
        var side = Side(ref: ref, solution: memory.solution(h), codes: held.first { $0.ref == ref }?.codes)
        if side.solution == nil, !memory.saved.silent.contains(h) {
            let codes = try await codes(ref, hurry)
            side.codes = codes
            let found = try await Self.compute(hurry) { flag in
                let s = codes.withUnsafeBufferPointer { KorgCompression.recover($0) { flag.isOn } }
                try flag.check()
                return s
            }
            if let found { memory.saved.solutions[h] = found } else { memory.saved.silent.insert(h) }
            memory.changed = true
            if hurry == .userInitiated { saveSoon() }
            side.solution = memory.solution(h)
        }
        // It is not certain that the file's numbers are for this recording: they count only where they fit what was found without them.
        if trial != .wrong, let s = side.solution {
            let codes = try await codes(ref, hurry), all = [s.coefficients] + (s.certainty == .check ? s.alternatives : [])
            let fit = try await Self.compute(hurry) { _ in all.map { own in named.map { (pair: $0, likeness: Self.likeness(codes, own, $0)) }.max { $0.likeness < $1.likeness }! } }
            if fit[0].likeness >= Self.fits { side.solution = Solution(fit[0].pair, .exact) } else if let i = fit.indices.max(by: { fit[$0].likeness < fit[$1].likeness }), fit[i].likeness >= Self.fits {
                // Only a second choice fits them. That makes it the best guess, no more.
                side.solution = Solution(fit[i].pair, .check, alternatives: all.indices.filter { $0 != i }.map { all[$0] })
            }
        }
        return side
    }

    /// Whether no other recording in the folder has the same id and rate. Copies of it do not count.
    private func isAlone(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> Bool {
        let others = (users[name(ref)] ?? []).filter { $0 != ref }
        if others.isEmpty { return true }
        let h = try await hash(ref, hurry)
        for o in others {
            // One that can't be read could be any recording.
            guard library[o].frames == library[ref].frames else { return false }
            do { if try await hash(o, hurry) != h { return false } } catch is BankError { return false }
        }
        return true
    }

    /// In the Pa5X layout the place of the numbers is worked out, not known. So the file is compared with recordings whose numbers
    /// could be found without it before it is believed. This runs once and takes a moment.
    private enum Trial { case right, wrong, tooFew }
    private static let enough = 10
    private func tryKeyMap() async throws -> Trial {
        guard let keyMap, keyMap.layout == .pa5x else { return .right }
        if trial == nil {
            trial = Task {
                let all = users.filter { $0.value.count == 1 && numbers[$0.key]!.count == 1 }.map { $0.value[0] }.filter { library[$0].frames >= 1000 }
                    .sorted { (library[$0].frames, $0.bank, $0.sample) < (library[$1].frames, $1.bank, $1.sample) }
                // Short ones are quick. A step through the shorter half avoids testing one kind of sound only.
                let short = all.prefix(max(240, all.count / 2)), step = max(1, short.count / 240), pick = stride(from: 0, to: short.count, by: step).map { short[$0] }
                var compared = 0, wrong = 0
                for from in stride(from: 0, to: pick.count, by: 24) where compared < 20 {
                    try await withThrowingTaskGroup(of: Bool?.self) { group in
                        for ref in pick[from..<min(from + 24, pick.count)] {
                            let named = numbers[name(ref)]![0]
                            group.addTask {
                                let codes: [UInt8]
                                do { codes = try await self.codes(ref, .userInitiated, keep: false) } catch let e as BankError { if case .unavailable = e { throw e }; return nil }
                                return try await Self.compute(.userInitiated) { flag in
                                    let own = codes.withUnsafeBufferPointer { KorgCompression.recover($0) { flag.isOn } }
                                    try flag.check()
                                    return own.flatMap { $0.certainty >= .recovered ? Self.likeness(codes, $0.coefficients, named) >= Self.fits : nil }
                                }
                            }
                        }
                        for try await right in group { if let right { compared += 1; if !right { wrong += 1 } } }
                    }
                }
                if wrong * 10 > compared {
                    notes.append("The decoder numbers in this set's key map do not fit its recordings, so they are not used. The app works the numbers out from the sound instead.")
                    return .wrong
                }
                if compared >= Self.enough { return .right }
                notes.append("There was too little to check the decoder numbers in this set's key map against. They are used only where they fit what the app finds in the sound.")
                return .tooFew
            }
        }
        do { return try await trial!.value } catch { trial = nil; throw error }
    }

    /// From this likeness on, in dB, two pairs of numbers give nearly the same sound. RAM.KMP keeps them rounded, so they are never quite equal.
    private static let fits = 20.0
    private static func likeness(_ codes: [UInt8], _ a: Coefficients, _ b: Coefficients) -> Double { codes.withUnsafeBufferPointer { KorgSecondOpinion.likeness($0, a, b) } }

    /// How much two sides move together, 0...1.
    private static func likeness(_ a: [Float], _ b: [Float]) -> Double {
        var ab = 0.0, aa = 0.0, bb = 0.0
        a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
            for i in 0..<min(a.count, b.count) { let x = Double(a[i]), y = Double(b[i]); ab += x * y; aa += x * x; bb += y * y }
        } }
        return abs(ab) / (sqrt(aa * bb) + 1e-12)
    }

    // MARK: Reading and decoding

    private func hash(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> String {
        if let h = hashes[ref] { return h }
        let s = library[ref], b = library.banks[ref.bank], place = "\(b.url.lastPathComponent)|\(b.stamp.size)|\(b.stamp.modified)|\(s.chunk)|\(s.id)|\(s.frames)|\(s.rate)"
        // Known from last time, so nothing has to be read.
        if let h = memory.saved.places[place], memory.knows(h) { hashes[ref] = h; return h }
        let codes = try await codes(ref, hurry), h = try await Self.compute(hurry) { _ in SHA256.hash(data: codes).prefix(16).map { String(format: "%02x", $0) }.joined() }
        hashes[ref] = h; memory.saved.places[place] = h; memory.changed = true
        return h
    }

    /// The codes of a recording as the bank has them. The last few stay in memory, because listening needs them several times.
    private func codes(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass, keep: Bool = true) async throws -> [UInt8] {
        if let i = held.firstIndex(where: { $0.ref == ref }) { let h = held.remove(at: i); held.append(h); return h.codes }
        let s = library[ref], bank = library.banks[ref.bank], source = BankIndex(url: bank.url, stamp: bank.stamp, samples: [], missing: [])
        let codes = try await (hurry == .utility ? later : asked).run { try source.codes(s, $0) }
        guard keep, !held.contains(where: { $0.ref == ref }) else { return codes }
        held.append((ref, codes))
        var room = 64 << 20
        if let last = held.lastIndex(where: { room -= $0.codes.count; return room < 0 }) { held.removeFirst(min(last + 1, held.count - 1)) }
        return codes
    }

    /// The sound of each side with each of its pairs.
    private func decoded(_ sides: [Side], _ pairs: [[Coefficients?]], _ hurry: DispatchQoS.QoSClass = .userInitiated) async throws -> [[[Float]]] {
        var out: [[[Float]]] = []
        for (s, p) in zip(sides, pairs) {
            guard s.isCompressed else { out.append([try await store.audio(library[s.ref], in: library.banks[s.ref.bank]).channels[0]]); continue }
            guard s.solution != nil else { out.append([[Float](repeating: 0, count: library[s.ref].frames)]); continue }
            let codes: [UInt8]
            if let c = s.codes { codes = c } else { codes = try await self.codes(s.ref, hurry) }
            out.append(try await Self.compute(hurry) { flag in
                try p.map { c in try flag.check(); return codes.withUnsafeBufferPointer { KorgCompression.decode($0, c!) } }
            })
        }
        return out
    }

    private func clip(_ r: Recording, _ sides: [Side], _ pairs: [Coefficients?], _ certainty: KorgCompression.Certainty?) async throws -> Clip {
        let s = library[r.left]
        var channels: [[Float]]
        // Also for recordings that hold both sides themselves.
        if sides.count == 1, !sides[0].isCompressed { channels = try await store.audio(s, in: library.banks[r.left.bank]).channels } else { channels = try await decoded(sides, pairs.map { [$0] }).map { $0[0] } }
        let n = channels.map(\.count).max() ?? 0
        for i in channels.indices where channels[i].count < n { channels[i] += [Float](repeating: 0, count: n - channels[i].count) }
        var z = Zone(name: r.name, sampleRate: s.rate, channels: channels)
        // One loop serves both sides. Its end is judged by the sound itself.
        if let l = Self.refs(r).map({ library[$0] }).first(where: { $0.loopStart > 0 }) { z.setStoredLoop(LoopEnd.best(start: l.loopStart, storedEnd: l.loopEnd, channels: channels)) }
        return Clip(zone: z, certainty: certainty)
    }

    /// Long work, on threads of its own.
    private static func compute<T: Sendable>(_ hurry: DispatchQoS.QoSClass, _ work: @escaping @Sendable (CancelFlag) throws -> T) async throws -> T {
        let flag = CancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                DispatchQueue.global(qos: hurry).async { c.resume(with: Result { try flag.check(); return try work(flag) }) }
            }
        } onCancel: { flag.cancel() }
    }

    // MARK: Remembering

    private struct Memory {
        /// Everything in here can be found again, so a file that can't be read or is from another version is simply replaced.
        struct Saved: Codable {
            /// Goes up when the search gets better, so that old answers are looked for again.
            static let current = 2
            var version = current
            /// All by a hash of the codes, so copies of a recording and copies of the folder share them.
            var solutions: [String: Solution] = [:], silent: Set<String> = []
            /// Hashes by place in the bank files, so that a second visit does not have to read them.
            var places: [String: String] = [:]

            init() {}
            init?(_ url: URL) {
                guard let d = try? Data(contentsOf: url), let s = try? PropertyListDecoder().decode(Self.self, from: d), s.version == Self.current else { return nil }
                self = s
            }
        }
        let url: URL?
        var saved = Saved(), changed = false, planned = false
        /// What the person chose by ear, by the same hash, and what of it is not on the disk yet.
        var choices: [String: Coefficients] = [:], unsaved: [String: Coefficients] = [:]

        init(_ url: URL?) {
            self.url = url
            guard let url else { return }
            LibraryAudio.files.withLock {
                saved = Saved(url) ?? Saved()
                choices = (try? Choices.read(Choices.url(beside: url))) ?? [:]
            }
        }
        func knows(_ h: String) -> Bool { saved.solutions[h] != nil || saved.silent.contains(h) }
        /// What was found, with the person's choice in front.
        func solution(_ h: String) -> Solution? {
            guard let s = saved.solutions[h] else { return nil }
            guard let c = choices[h] else { return s }
            return Solution(c, .recovered, alternatives: Array(([s.coefficients] + s.alternatives).filter { $0 != c }.prefix(3)))
        }
    }
    /// The choices by ear can't be worked out again, so they have a small file of their own.
    private struct Choices: Codable {
        var choices: [String: Coefficients]
        static func url(beside cache: URL) -> URL { cache.deletingPathExtension().appendingPathExtension("choices.plist") }
        /// Empty when there is no file. An error when there is one that can't be read now.
        static func read(_ url: URL) throws -> [String: Coefficients] {
            let d: Data
            do { d = try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return [:] }
            return try PropertyListDecoder().decode(Self.self, from: d).choices
        }
        /// Adds to what is there. A file that makes no sense is put aside, not replaced.
        static func add(_ new: [String: Coefficients], to url: URL) throws -> [String: Coefficients] {
            var all: [String: Coefficients] = [:]
            do { all = try read(url) } catch is DecodingError {
                try FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString.prefix(8)).plist"))
            }
            all.merge(new) { $1 }
            try LibraryAudio.write(Self(choices: all), url)
            return all
        }
    }
    /// One at a time, also when a folder is opened again while the last visit is still saving.
    private static let files = NSLock()
    private static func write(_ v: some Encodable, _ url: URL) throws {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try e.encode(v).write(to: url, options: .atomic)
    }

    private func saveSoon() {
        guard !memory.planned, memory.url != nil else { return }
        memory.planned = true
        Task { try? await Task.sleep(for: .seconds(5)); memory.planned = false; await save() }
    }
    /// Comes back when everything known at the call is on the disk, or could not be written. That is tried again with the next change.
    private func save() async {
        while let s = saving { await s.value; if saving == s { saving = nil } }
        guard let url = memory.url, memory.changed || !memory.unsaved.isEmpty else { return }
        let new = memory.unsaved, saved = memory.changed ? memory.saved : nil
        memory.changed = false
        let work = Task {
            let (all, ok) = await Task.detached { () -> ([String: Coefficients]?, Bool) in
                Self.files.withLock {
                    let all = new.isEmpty ? [:] : try? Choices.add(new, to: Choices.url(beside: url))
                    guard var saved else { return (all, true) }
                    // Another visit may have found more in the meantime.
                    if let old = Memory.Saved(url) {
                        saved.solutions.merge(old.solutions) { a, _ in a }; saved.silent.formUnion(old.silent); saved.places.merge(old.places) { a, _ in a }
                    }
                    return (all, (try? Self.write(saved, url)) != nil)
                }
            }.value
            if let all { memory.choices.merge(all) { a, _ in a }; memory.unsaved = memory.unsaved.filter { new[$0.key] != $0.value } }
            if !ok { memory.changed = true }
        }
        saving = work
        await work.value
        if saving == work { saving = nil }
    }
}

private extension CancelFlag { var isOn: Bool { (try? check()) == nil } }
