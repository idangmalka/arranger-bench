import Accelerate
import Foundation

/// Plays a style's user sounds with the recordings of the set it came from, for listening on the Mac only.
///
/// A sound names its multisamples, and a kit its drum samples, by the same ids that RAM.KMP lists, and RAM.KMP names the recordings
/// by the ids in the PCM banks. Keys, velocities, tuning and levels are followed. Filters, envelopes, effects, pan and the levels
/// inside kits are not, so it is close and not the same. Nothing made here is ever saved or exported.
public actor SetSounds {
    /// One sound, ready for Apple's sampler.
    public struct Instrument: Sendable, Equatable {
        /// Differs for every build, so a player knows what it has loaded.
        public let id: UUID
        let bank: Data
        /// The keys on which everything the keyboard would play is here.
        public let keys: Set<Int>
        /// A person's own sound, which plays also while no loop runs.
        var isOwn = false
        /// Keys with a sample that had to be left out, because the sound is too big for one sampler.
        public private(set) var missing = Set<Int>()
        init(id: UUID, bank: Data, keys: Set<Int>) { self.id = id; self.bank = bank; self.keys = keys }
        /// Takes a moment for a long one. Every key belongs to the sound: one without a sample is silent, as on the keyboard.
        public init(own m: Multisample, first: Set<Int> = [], rings: Bool, limit: Int = 128 << 20) throws {
            let x = try SoundFont.own(m, first: first, rings: rings, limit: limit)
            self.init(id: UUID(), bank: x.data, keys: Set(0...127))
            isOwn = true; missing = x.missing
        }
        public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    struct Parts { var index: KorgSetIndex, map: KorgKeyMap, library: BankLibrary, found: [Int?], entries: [Entry], multis: [UInt64: Int], drums: [UInt64: Int] }
    struct Hit { var keys: ClosedRange<Int>, velocities: ClosedRange<Int>, left: Int, right: Int?, root: Int, tune: Int, gain: Float, reversed: Bool }

    private let folder: KorgFolder, limit: Int
    let store = SampleStore(limit: 64 << 20)
    private var reading: Task<Parts, any Error>?
    private var made: [KorgSetIndex.Address: (instrument: Instrument?, whole: Bool, asked: Set<Int>)] = [:]

    /// Nil unless the set has everything it takes. `limit` is how many bytes of 16-bit audio one sound may bring.
    public init?(_ folder: KorgFolder, limit: Int = 48 << 20) {
        guard folder.keyMap != nil, !folder.banks.isEmpty, !folder.sounds.isEmpty else { return nil }
        self.folder = folder; self.limit = limit
    }

    /// The tracks of a section that can be played with the set's recordings. The others keep the Mac's sounds: a built-in sound of the
    /// keyboard, one that layers built-in with user samples, a bank that is not there. A kit is taken key by key.
    /// Guitar Mode tracks stay with the strum, which wants a guitar with all its strings.
    public func instruments(for style: Style, part: PartID) async throws -> [Int: Instrument] {
        guard let cv = style.parts[part], cv.tracks.contains(where: { Self.address($0) != nil }) else { return [:] }
        let parts = try await self.parts()
        var out: [Int: Instrument] = [:]
        for (i, t) in cv.tracks.enumerated() {
            // A style from elsewhere can use the same number for another sound. Its name gives that away.
            guard let a = Self.address(t), let s = parts.index.sounds[a], s.isComplete, s.name == style.soundName(a) else { continue }
            let used = Set(t.notes.filter(t.isHeard).map(\.key))
            guard !used.isEmpty, let x = try await instrument(s, used, parts), s.isKit ? !x.keys.isDisjoint(with: used) : x.keys.isSuperset(of: used) else { continue }
            out[i] = x
        }
        // The sounds of other sections stay at hand as long as they are small.
        if made.values.reduce(0, { $0 + ($1.instrument?.bank.count ?? 0) }) > 4 * limit { let now = Set(cv.tracks.compactMap(Self.address)); made = made.filter { now.contains($0.key) } }
        return out
    }
    /// Sounds of the set that this app has no way to play, because they are damaged or of a version it does not know.
    public struct Unread: Sendable, Equatable {
        public var tracks = Set<Int>()
        /// None of the set's sounds can be read.
        public var isAll = false
        public init() {}
    }
    public func unread(for style: Style, part: PartID) async throws -> Unread {
        var out = Unread()
        guard let cv = style.parts[part], cv.tracks.contains(where: { Self.address($0) != nil }) else { return out }
        let sounds = try await parts().index.sounds
        for (i, t) in cv.tracks.enumerated() where !t.notes.isEmpty { if let a = Self.address(t), let s = sounds[a], !s.isComplete, s.name == style.soundName(a) { out.tracks.insert(i) } }
        out.isAll = !sounds.values.contains(where: \.isComplete)
        return out
    }
    /// The user sound a track plays, if it can be asked for here.
    public static func address(_ t: TrackData) -> KorgSetIndex.Address? {
        guard !t.isGuitar, let m = t.bankMSB, let l = t.bankLSB, let p = t.program else { return nil }
        let a = KorgSetIndex.Address(msb: m, lsb: l, program: p)
        return a.isUser ? a : nil
    }

    func parts() async throws -> Parts {
        if let reading { return try await reading.value }
        let t = Task.detached(priority: .userInitiated) { [folder] () throws -> Parts in
            let library = try await BankLibrary.index(folder.banks, known: BankIndexCache.load(for: folder.banks[0].deletingLastPathComponent())), all = library.banks.flatMap(\.samples)
            let map = try KorgKeyMap.read(Data(contentsOf: folder.keyMap!), compressed: Set(all.filter { $0.encoding == .compressed8 }.map(\.id)), loaded: Set(all.map(\.id)))
            let entries = Entry.all(library, [:])
            func places(_ ids: [UInt64]) -> [UInt64: Int] {
                // An id that stands twice names nothing.
                var out: [UInt64: Int] = [:], twice = Set<UInt64>()
                for (i, id) in ids.enumerated() where id != 0 { if out.updateValue(i, forKey: id) != nil { twice.insert(id) } }
                return out.filter { !twice.contains($0.key) }
            }
            return Parts(index: KorgSetIndex(soundBanks: folder.sounds), map: map, library: library, found: KeyMapInstruments.locate(map, in: entries), entries: entries, multis: places(map.multisamples.map(\.id)), drums: places(map.drums.map(\.id)))
        }
        reading = t
        do { return try await t.value } catch { reading = nil; throw error }
    }

    func instrument(_ s: KorgSetIndex.Sound, _ used: Set<Int>, _ parts: Parts) async throws -> Instrument? {
        if let m = made[s.address], m.whole || used.isSubset(of: m.asked) { return m.instrument }
        let (hits, lost) = Self.hits(s, parts)
        // The samples the section needs come first, the rest as long as there is room.
        var zones: [Zone] = [], keys = Set(0...127).subtracting(lost), bytes = 0, whole = true, failed = false, counted = Set<Int>()
        let order = hits.enumerated().sorted { a, b in
            let x = !used.isDisjoint(with: a.element.keys), y = !used.isDisjoint(with: b.element.keys)
            return x == y ? a.offset < b.offset : x
        }.map(\.element)
        // A sample that has no room or cannot be read takes its keys with it, so no sound ever plays without one of its layers.
        for h in order where !keys.isDisjoint(with: h.keys) {
            try Task.checkCancellation()
            let sides = [h.left, h.right].compactMap { $0 }, more = sides.filter { !counted.contains($0) }.reduce(0) { $0 + parts.entries[parts.found[$1]!].s.frames * 2 }
            guard bytes + more <= limit, zones.count < SoundFont.previewLimit / 2 else { keys.subtract(h.keys); whole = false; continue }
            do {
                var clips: [Zone] = []
                for i in sides {
                    let e = parts.entries[parts.found[i]!], c = parts.map.samples[i].coefficients
                    clips.append(try await store.zone(e.s, in: parts.library.banks[e.ref.bank], coefficients: c.map { ($0.c0, $0.c1) }))
                }
                var z = clips[0]
                if clips.count == 2, clips[1].sampleRate == z.sampleRate {
                    let n = max(z.frames, clips[1].frames)
                    z.channels = clips.map { $0.channels[0] + [Float](repeating: 0, count: n - $0.frames) }
                }
                if h.reversed { z.channels = z.channels.map { $0.reversed() }; z.loop = nil }
                // A drum rings out by itself.
                if s.isKit { z.loop = nil }
                if h.gain != 1 { z.channels = z.channels.map { $0.map { $0 * h.gain } } }
                (z.id, z.low, z.high, z.velLow, z.velHigh, z.tune) = (UUID(), h.keys.lowerBound, h.keys.upperBound, max(1, h.velocities.lowerBound), h.velocities.upperBound, h.tune % 100)
                // A root off the keyboard becomes another rate.
                let root = h.root - h.tune / 100, on = clamp(root, 0, 127)
                z.sampleRate = clamp(Int((Double(z.sampleRate) * pow(2, Double(on - root) / 12)).rounded()), 1000, 768_000); z.root = on
                zones.append(z); bytes += more; counted.formUnion(sides)
            } catch is CancellationError { throw CancellationError() } catch { keys.subtract(h.keys); failed = true }
        }
        zones.removeAll { z in !(z.low...z.high).contains(where: keys.contains) }
        keys.formIntersection(zones.flatMap { $0.low...$0.high })
        // Levels above 0 can take a recording past full scale, where it would be cut off. All get quieter then, so that they still fit together.
        let peak = zones.reduce(Float(0)) { $1.channels.reduce($0) { max($0, vDSP.maximumMagnitude($1)) } }
        if peak > 1 { for i in zones.indices { zones[i].channels = zones[i].channels.map { vDSP.divide($0, peak) } } }
        // A kit's notes are not cut off when they end: the fall by 100 dB takes 100 s.
        let x = keys.isEmpty || zones.isEmpty ? nil : Instrument(id: UUID(), bank: try SoundFont.layered(Multisample(name: s.name, zones: zones), release: s.isKit ? 7973 : nil), keys: keys)
        // A stick that was pulled out may be back next time.
        if !failed { made[s.address] = (x, whole, used) }
        return x
    }

    /// What sounds on which keys, and the keys where something would be missing.
    static func hits(_ s: KorgSetIndex.Sound, _ parts: Parts) -> (hits: [Hit], lost: Set<Int>) {
        var out: [Hit] = [], lost = Set<Int>()
        func gain(_ level: Int) -> Float { Float(1 + Double(clamp(level, -99, 99)) / 99) }
        for (k, layers) in s.pads {
            var from = 1
            for p in layers {
                defer { from = p.top + 1 }
                guard p.top >= from else { continue }
                guard let id = p.id, let d = parts.drums[id].map({ parts.map.drums[$0] }), let l = d.left ?? d.right, parts.found[l] != nil, d.right.map({ parts.found[$0] != nil }) ?? true else { lost.insert(k); continue }
                out.append(Hit(keys: k...k, velocities: from...p.top, left: l, right: d.left == nil ? nil : d.right, root: k - p.transpose, tune: p.tune, gain: 1, reversed: p.reversed))
            }
        }
        var random = false
        for v in s.voices {
            // Korg's trigger modes: 0 is Normal, 2 is Not Legato, 9 is Random, of which one plays at a time. Any other needs a certain way
            // of playing, like the sound of a key let go, and so does a delay from 97 up. Those add to a sound and are left out.
            if v.trigger == 9 { if random { continue }; random = true } else if v.trigger != 0, v.trigger != 2 { continue }
            guard v.delay <= 40 else { continue }
            for (source, from, to) in [(v.low, v.velocities.lowerBound, min(v.velocities.upperBound, v.split - 1)), (v.high, max(v.velocities.lowerBound, v.split), v.velocities.upperBound)] where max(1, from) <= to && source.level > 0 {
                guard let id = source.id, let m = parts.multis[id].map({ parts.map.multisamples[$0] }) else { lost.formUnion(v.keys); continue }
                for z in m.zones {
                    // The octave and the transposition move the keys too: a zone is chosen by the note that sounds.
                    let move = 12 * v.octave + v.transpose, low = max(v.keys.lowerBound, z.low - move), high = min(v.keys.upperBound, z.high - move)
                    guard low <= high, let i = z.sample else { continue }
                    guard parts.found[i] != nil else { lost.formUnion(low...high); continue }
                    out.append(Hit(keys: low...high, velocities: max(1, from)...to, left: i, right: nil, root: z.root - move, tune: (z.tune ?? 0) + v.tune, gain: gain(z.level ?? 0) * Float(source.level) / 127, reversed: source.reversed))
                }
            }
        }
        return (out, lost)
    }
}
