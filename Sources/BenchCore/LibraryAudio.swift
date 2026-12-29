import CryptoKit
import Foundation
import os

/// Turns a line of the library into sound: finds the decoder's numbers, joins the sides and settles the loop.
///
/// For a compressed recording the numbers come from the first of these that has them: the set's RAM.KMP, what the person chose by ear,
/// an uncompressed copy in the same folder, and the codes themselves. A best guess kept without listening counts only while none of
/// these is sure. If one side of a stereo recording is unsure and the other is not,
/// the answer closest to the other side's is taken, but it keeps the mark.
public actor LibraryAudio {
    /// How the person took a sound off the list to check.
    public enum Pick: Sendable { case byEar, unheard }
    /// How sure the sound of a compressed recording is.
    public struct Standing: Equatable, Sendable {
        public var certainty: KorgCompression.Certainty
        /// 0 to 1, for the order of the list to check.
        public var doubt: Double, pick: Pick?
        public init(_ c: KorgCompression.Certainty, doubt: Double = 0, pick: Pick? = nil) { certainty = c; self.doubt = doubt; self.pick = pick }
        /// Of both sides: the lower certainty and the greater doubt.
        public static func & (a: Self, b: Self) -> Self { Self(min(a.certainty, b.certainty), doubt: max(a.doubt, b.doubt), pick: a.pick == .unheard || b.pick == .unheard ? .unheard : a.pick ?? b.pick) }
    }
    public struct Clip: Sendable {
        public var zone: Zone
        /// Nil for a recording that was never compressed.
        public var standing: Standing?
        public var certainty: KorgCompression.Certainty? { standing?.certainty }
        public init(zone: Zone, _ standing: Standing?) { self.zone = zone; self.standing = standing }
    }
    /// What `prepare` has done so far. `share` is the part of the work, 0 to 1, which the number of rows does not tell: some are a thousand times longer.
    public struct Progress: Sendable { public var done = 0, share = 0.0, found: [SampleRef: Standing] = [:] }
    /// The choices as they were before a step.
    public struct Undo: Sendable { fileprivate var choices: [String: Choice?] = [:]; public var isEmpty: Bool { choices.isEmpty } }
    typealias Coefficients = KorgCompression.Coefficients
    typealias Solution = KorgCompression.Solution

    let library: BankLibrary, store: SampleStore, keyMap: KorgKeyMap?
    /// What the person should know about where the numbers came from, in plain words. Complete once a compressed recording has been read.
    public private(set) var notes: [String] = []

    private let asked = DiskQueue(width: 2), later = DiskQueue(width: 2)
    private var memory: Memory
    private var hashes: [SampleRef: String] = [:], held: [(ref: SampleRef, codes: [UInt8])] = [], inHand: [SampleRef: [UInt8]] = [:], offered: [[SampleRef]: [[Coefficients?]]] = [:]
    /// How many requests of the person are being served. The search in the background holds still for them.
    private var waiting = 0 { didSet { guests.set(waiting) } }
    private let guests = Guests()
    /// How many recordings the background still has in hand. None when it is done.
    var inHandCount: Int { inHand.count }
    private var wanted: [SampleRef] = [], measured: [SampleRef: Coefficients] = [:], strangers = Set<SampleRef>(), trial: Task<Trial, any Error>?, saving: Task<Void, Never>?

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
        var plain: [Title: [SampleRef]] = [:]
        for ref in library.refs { let s = library[ref]; if s.encoding != .compressed8 { plain[Title(s), default: []].append(ref) } }
        self.plain = plain
    }
    private struct Name: Hashable { var id: UInt64, rate: Int }
    /// What the key map says for a name, and the compressed recordings that go by it.
    private let numbers: [Name: [Coefficients]], users: [Name: [SampleRef]]
    private func name(_ ref: SampleRef) -> Name { let s = library[ref]; return Name(id: s.id, rate: s.rate) }

    /// Uncompressed recordings by their names. Many a bank holds a recording that another one has compressed.
    private let plain: [Title: [SampleRef]]
    private struct Title: Hashable {
        var name: String, rate: Int
        init(_ s: BankSample) { name = s.name.trimmingCharacters(in: .whitespaces).lowercased(); rate = s.rate }
    }

    // MARK: For the window

    public func clip(_ r: Recording) async throws -> Clip {
        waiting += 1; defer { waiting -= 1 }
        let sides = try await sides(r, .userInitiated)
        return try await clip(r, sides, sides.map(\.solution?.coefficients), Self.standing(sides))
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
        for (i, p) in picks.enumerated() { out.append(try await clip(r, sides, p, i == 0 ? Self.standing(sides) : Standing(.check))) }
        offered[Self.refs(r)] = picks
        return out
    }

    /// Remembers which of `answers` the person chose, `byEar` if they have listened to it. From then on it counts as `recovered`.
    @discardableResult public func choose(_ answer: Int, for r: Recording, byEar: Bool = true) async -> Undo {
        guard let picks = offered[Self.refs(r)], picks.indices.contains(answer), let sides = try? await sides(r, .userInitiated) else { return Undo() }
        var undo = Undo()
        for (s, c) in zip(sides, picks[answer]) {
            guard let c, let old = s.solution, old.certainty == .check || old.coefficients != c, old.certainty != .exact else { continue }
            if let h = try? await hash(s.ref, .userInitiated) { set(h, Choice(pair: c, pick: byEar ? .byEar : .unheard), &undo) }
        }
        offered[Self.refs(r)] = nil
        await save()
        return undo
    }
    /// Keeps the best guess for every unsure side of these recordings. `byEar` if the person has listened.
    public func accept(_ rows: [Recording], byEar: Bool) async -> Undo {
        waiting += 1; defer { waiting -= 1 }
        var undo = Undo()
        for r in rows {
            guard let sides = try? await sides(r, .userInitiated) else { continue }
            for s in sides {
                guard let x = s.solution, x.certainty == .check, let h = try? await hash(s.ref, .userInitiated) else { continue }
                set(h, Choice(pair: x.coefficients, pick: byEar ? .byEar : .unheard), &undo)
            }
            offered[Self.refs(r)] = nil
        }
        await save()
        return undo
    }
    public func undo(_ u: Undo) async {
        // What is on offer stays: the person may be choosing for another recording right now.
        for (h, c) in u.choices { memory.choices[h] = c; memory.unsaved[h] = c }
        await save()
    }
    private func set(_ h: String, _ c: Choice, _ undo: inout Undo) {
        if undo.choices[h] == nil { undo.choices[h] = .some(memory.choices[h]) }
        memory.choices[h] = c; memory.unsaved[h] = c
    }
    public func standing(_ rows: [Recording]) async -> [SampleRef: Standing] {
        var out: [SampleRef: Standing] = [:]
        for r in rows { for s in (try? await sides(r, .userInitiated)) ?? [] { out[s.ref] = s.standing } }
        return out
    }
    private static func refs(_ r: Recording) -> [SampleRef] { [r.left] + (r.right.map { [$0] } ?? []) }

    /// These recordings come next in `prepare`, in this order.
    public func prefer(_ rows: [SampleRef]) { wanted = rows.reversed() }

    /// Decodes in the background at low priority. Requests from `clip` go first. `progress` hears a few times a second how far it is
    /// and everything found so far. Ends early with an error when cancelled or when the disk is gone; what was found stays.
    /// A recording that can't be read is passed over.
    public func prepare(_ rows: [Recording], progress: @escaping @Sendable (Progress) -> Void) async throws {
        let work = rows.filter { r in Self.refs(r).contains { library[$0].encoding == .compressed8 } }
        // Even the shortest one has to be read and searched.
        let sizes = work.map { r in Self.refs(r).reduce(0.0) { $0 + 10_000 + Double(library[$1].frames) } }, all = max(1, sizes.reduce(0, +))
        let places = Dictionary(work.indices.map { (work[$0].left, $0) }) { a, _ in a }
        // A search needs about 20 bytes for every frame, so only so many frames are in hand at once, or one recording that is longer.
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        var frames = 0.0, running = 0
        var now = Progress(done: rows.count - work.count), told = ContinuousClock.now, next = 0, size = 0.0, taken = [Bool](repeating: false, count: work.count)
        do {
            try await withThrowingTaskGroup(of: (Int, [Side]).self) { group in
                /// False when nothing is left, or when what comes next has to wait for room.
                func add() -> Bool {
                    while let w = wanted.last, places[w].map({ taken[$0] }) ?? true { wanted.removeLast() }
                    while next < work.count, taken[next] { next += 1 }
                    guard running < width, let i = wanted.last.map({ places[$0]! }) ?? (next < work.count ? next : nil), running == 0 || frames + sizes[i] <= Self.mostAtOnce else { return false }
                    taken[i] = true; running += 1; frames += sizes[i]
                    let r = work[i]
                    group.addTask(priority: .utility) {
                        while await self.waiting > 0 { try await Task.sleep(for: .milliseconds(20)) }
                        do { return (i, try await self.sides(r, .utility)) } catch let e as BankError {
                            if case .unavailable = e { throw e }
                            return (i, [])
                        }
                    }
                    return true
                }
                while add() {}
                while let (i, sides) = try await group.next() {
                    running -= 1; frames -= sizes[i]
                    now.done += 1; size += sizes[i]; now.share = size / all
                    for s in sides { if let c = s.standing { now.found[s.ref] = c } }
                    if told.duration(to: .now) > .milliseconds(150) { progress(now); told = .now; saveSoon() }
                    try Task.checkCancellation()
                    while add() {}
                }
            }
        } catch {
            await save()
            throw Task.isCancelled ? CancellationError() : error
        }
        now.share = 1
        progress(now)
        await save()
    }

    /// Frames, in both sides together.
    private static let mostAtOnce = 8e6

    // MARK: Finding the numbers

    /// One side of a recording. Without a solution it is silent, or was never compressed.
    private struct Side: Sendable {
        var ref: SampleRef, isCompressed = true, solution: Solution? = nil, codes: [UInt8]? = nil, pick: Pick? = nil
        var standing: Standing? { isCompressed ? Standing(solution?.certainty ?? .proved, doubt: solution?.doubt ?? 0, pick: pick) : nil }
    }
    private static func standing(_ sides: [Side]) -> Standing? { let all = sides.compactMap(\.standing); return all.dropFirst().reduce(all.first) { $0! & $1 } }

    private func sides(_ r: Recording, _ hurry: DispatchQoS.QoSClass) async throws -> [Side] {
        guard let right = r.right else { return [try await side(r.left, hurry)] }
        async let a = side(r.left, hurry), b = side(right, hurry)
        var both = try await [a, b]
        // The side that is sure helps the other one.
        for i in 0..<2 where both[i].solution?.certainty == .check {
            let sure = both[1 - i], pair: Coefficients
            if sure.isCompressed {
                guard let o = sure.solution, o.certainty > .check, sure.pick != .unheard else { continue }
                pair = o.coefficients
            } else {
                if measured[sure.ref] == nil {
                    let sound = try await store.audio(library[sure.ref], in: library.banks[sure.ref.bank]).channels[0]
                    measured[sure.ref] = try await Self.compute(hurry) { _ in KorgCompression.numbers(of: sound) }
                }
                pair = measured[sure.ref]!
            }
            if let s = KorgSides.settle(both[i].solution!, by: pair) { both[i].solution = s }
        }
        return both
    }

    private func side(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> Side {
        let s = library[ref]
        guard s.encoding == .compressed8 else { return Side(ref: ref, isCompressed: false) }
        defer { if hurry == .utility { inHand[ref] = nil } }
        let named = numbers[name(ref)] ?? [], trial = named.isEmpty ? .wrong : try await tryKeyMap()
        if trial == .right, named.count == 1, try await isAlone(ref, hurry) { return Side(ref: ref, solution: Solution(named[0], .exact)) }

        let h = try await hash(ref, hurry)
        var side = Side(ref: ref, solution: memory.solution(h), codes: hurry == .utility ? nil : held.first { $0.ref == ref }?.codes)
        if side.solution?.certainty ?? .check == .check || memory.choice(h)?.pick == .unheard, !memory.saved.silent.contains(h), let c = try await copied(ref, hurry) {
            side.solution = Solution(c, .proved)
            memory.saved.solutions[h] = side.solution; memory.changed = true
        }
        if side.solution == nil, !memory.saved.silent.contains(h) {
            let codes = try await codes(ref, hurry), guests = hurry == .utility ? guests : nil
            if hurry != .utility { side.codes = codes }
            let found = try await Self.compute(hurry) { flag in
                let s = codes.withUnsafeBufferPointer { KorgCompression.recover($0) { guests?.wait(flag); return flag.isOn } }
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
            let codes = try await codes(ref, hurry), all = [s.coefficients] + (s.certainty == .check || memory.choice(h)?.pick == .unheard ? s.alternatives : [])
            let fit = try await Self.compute(hurry) { _ in all.map { own in named.map { (pair: $0, likeness: Self.likeness(codes, own, $0)) }.max { $0.likeness < $1.likeness }! } }
            if fit[0].likeness >= Self.fits { side.solution = Solution(fit[0].pair, .exact) } else if let i = fit.indices.max(by: { fit[$0].likeness < fit[$1].likeness }), fit[i].likeness >= Self.fits {
                // Only a second choice fits them. That makes it the best guess, no more.
                side.solution = Solution(fit[i].pair, .check, alternatives: all.indices.filter { $0 != i }.map { all[$0] })
            }
        }
        if side.solution?.certainty == .recovered { side.pick = memory.choice(h)?.pick }
        return side
    }
    /// The numbers from an uncompressed copy in the folder, if there is one and it holds the same sound.
    private func copied(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> Coefficients? {
        let s = library[ref], all = strangers.contains(ref) ? [] : (plain[Title(s)] ?? []).filter { abs(library[$0].frames - s.frames) <= 4 }
        guard !all.isEmpty else { return nil }
        let codes = try await codes(ref, hurry)
        for c in all.prefix(8) {
            let sound: [Float]
            // The recording itself can still be searched if the copy can't be read.
            do { sound = try await store.audio(library[c], in: library.banks[c.bank]).channels[0] } catch is BankError { continue }
            if let n = try await Self.compute(hurry, { _ in codes.withUnsafeBufferPointer { KorgCompression.numbers($0, from: sound) } }) { return n }
        }
        strangers.insert(ref)
        return nil
    }

    /// Whether no other recording in the folder has the same id and rate. Copies of it do not count.
    private func isAlone(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> Bool {
        let others = (users[name(ref)] ?? []).filter { $0 != ref }
        if others.isEmpty { return true }
        let h = try await hash(ref, hurry)
        for o in others {
            // It may have no line of its own in the list, and then nobody else lets go of what was read here.
            defer { if hurry == .utility { inHand[o] = nil } }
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
                                do { codes = try await self.read(ref, .userInitiated) } catch let e as BankError { if case .unavailable = e { throw e }; return nil }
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

    /// The codes of a recording as the bank has them. The last few stay in memory, because listening needs them several times. Those
    /// read for the background stay only until it is done with that side.
    private func codes(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> [UInt8] {
        if let i = held.firstIndex(where: { $0.ref == ref }) { let h = held.remove(at: i); held.append(h); return h.codes }
        if let c = inHand[ref] { return c }
        let codes = try await read(ref, hurry)
        if hurry == .utility { inHand[ref] = codes; return codes }
        guard !held.contains(where: { $0.ref == ref }) else { return codes }
        held.append((ref, codes))
        var room = 16 << 20
        if let last = held.lastIndex(where: { room -= $0.codes.count; return room < 0 }) { held.removeFirst(min(last + 1, held.count - 1)) }
        return codes
    }
    private func read(_ ref: SampleRef, _ hurry: DispatchQoS.QoSClass) async throws -> [UInt8] {
        let s = library[ref], bank = library.banks[ref.bank], source = BankIndex(url: bank.url, stamp: bank.stamp, samples: [], missing: [])
        return try await (hurry == .utility ? later : asked).run { try source.codes(s, $0) }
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

    private func clip(_ r: Recording, _ sides: [Side], _ pairs: [Coefficients?], _ standing: Standing?) async throws -> Clip {
        let s = library[r.left]
        var channels: [[Float]]
        // Also for recordings that hold both sides themselves.
        if sides.count == 1, !sides[0].isCompressed { channels = try await store.audio(s, in: library.banks[r.left.bank]).channels } else { channels = try await decoded(sides, pairs.map { [$0] }).map { $0[0] } }
        let n = channels.map(\.count).max() ?? 0
        for i in channels.indices where channels[i].count < n { channels[i] += [Float](repeating: 0, count: n - channels[i].count) }
        var z = Zone(name: r.name, sampleRate: s.rate, channels: channels)
        // One loop serves both sides. Its end is judged by the sound itself.
        if let l = Self.refs(r).map({ library[$0] }).first(where: { $0.loopStart > 0 }) { z.setStoredLoop(LoopEnd.best(start: l.loopStart, storedEnd: l.loopEnd, channels: channels)) }
        return Clip(zone: z, standing)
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
            static let current = 4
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
        /// What the person chose, by the same hash, and what of it is not on the disk yet. Nil there for a choice taken back.
        var choices: [String: Choice] = [:], unsaved: [String: Choice?] = [:]

        init(_ url: URL?) {
            self.url = url
            guard let url else { return }
            LibraryAudio.files.withLock {
                saved = Saved(url) ?? Saved()
                choices = (try? Choices.read(Choices.url(beside: url))) ?? [:]
            }
        }
        func knows(_ h: String) -> Bool { saved.solutions[h] != nil || saved.silent.contains(h) }
        /// What the person chose, if it counts. Something sure goes before a guess that nobody has listened to.
        func choice(_ h: String) -> Choice? { choices[h].flatMap { $0.pick == .byEar || saved.solutions[h]?.certainty ?? .check == .check ? $0 : nil } }
        /// What was found, with the person's choice in front.
        func solution(_ h: String) -> Solution? {
            guard let s = saved.solutions[h] else { return nil }
            guard let c = choice(h) else { return s }
            return Solution(c.pair, .recovered, alternatives: Array(([s.coefficients] + s.alternatives).filter { $0 != c.pair }.prefix(3)))
        }
    }
    fileprivate struct Choice: Equatable, Sendable { var pair: Coefficients, pick: Pick }
    /// The choices can't be worked out again, so they have a small file of their own.
    private struct Choices: Codable {
        var choices: [String: Coefficients]
        /// Those that nobody listened to. Not in older files.
        var unheard: Set<String>?
        static func url(beside cache: URL) -> URL { cache.deletingPathExtension().appendingPathExtension("choices.plist") }
        /// Empty when there is no file. An error when there is one that can't be read now.
        static func read(_ url: URL) throws -> [String: Choice] {
            let d: Data
            do { d = try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return [:] }
            let f = try PropertyListDecoder().decode(Self.self, from: d)
            return Dictionary(uniqueKeysWithValues: f.choices.map { ($0, Choice(pair: $1, pick: f.unheard?.contains($0) == true ? .unheard : .byEar)) })
        }
        /// Adds to what is there, and takes out what was taken back. A file that makes no sense is put aside, not replaced.
        static func add(_ new: [String: Choice?], to url: URL) throws -> [String: Choice] {
            var all: [String: Choice] = [:]
            do { all = try read(url) } catch is DecodingError {
                try FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString.prefix(8)).plist"))
            }
            for (h, c) in new { all[h] = c }
            try LibraryAudio.write(Self(choices: all.mapValues(\.pair), unheard: Set(all.filter { $1.pick == .unheard }.keys)), url)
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
            let (all, ok) = await Task.detached { () -> ([String: Choice]?, Bool) in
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
            if let all {
                memory.unsaved = memory.unsaved.filter { new[$0.key] != $0.value }
                // One taken back while this was being written must not return.
                memory.choices.merge(all.filter { memory.unsaved[$0.key] == nil }) { a, _ in a }
            }
            if !ok { memory.changed = true }
        }
        saving = work
        await work.value
        if saving == work { saving = nil }
    }
}

/// Lets the work in the background see that the person is waiting for something.
private final class Guests: Sendable {
    private let since = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
    func set(_ n: Int) { since.withLock { $0 = n == 0 ? nil : $0 ?? .now } }
    /// Comes back when nobody waits any more, or after a moment: a long row of requests, as for the waveforms on screen, must not stop everything.
    func wait(_ flag: CancelFlag) { while let s = since.withLock({ $0 }), s.duration(to: .now) < .milliseconds(150), !flag.isOn { usleep(3000) } }
}

private extension CancelFlag { var isOn: Bool { (try? check()) == nil } }
