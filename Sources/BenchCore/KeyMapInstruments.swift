import Foundation

/// The instruments of a set as its RAM.KMP states them, tied to the recordings in the banks.
enum KeyMapInstruments {
    /// One stretch of keys, and the samples the key map names for it. If `whole`, it names one sample only and the entire recording that holds it is meant.
    struct Key: Hashable, Sendable {
        var left: SampleRef?, right: SampleRef?
        var whole: Bool, low: Int, high: Int, root: Int, tune: Int, level: Int
    }
    /// `rows` are the positions of the recordings behind `keys`, in the same order.
    struct Instrument { var id: String, name: String, keys: [Key], rows: [Int], lost: Int }

    /// For each sample of the key map, its place in `entries`. An id alone is not enough: two recordings can share one.
    /// The key map holds no length, so if rate, name and compression still leave two of different length, neither is taken.
    static func locate(_ map: KorgKeyMap, in entries: [Entry]) -> [Int?] {
        var byID: [UInt64: [Int]] = [:]
        for (i, e) in entries.enumerated() where e.s.id != 0 { byID[e.s.id, default: []].append(i) }
        return map.samples.map { m in
            guard m.id != 0, var c = byID[m.id] else { return nil }
            // Some banks hold 44,032 for 44,100 Hz, so a difference no one can hear is allowed.
            c = c.filter { abs(entries[$0].s.rate - m.rate) * 100 <= m.rate }
            func narrow(_ ok: (BankSample) -> Bool) { let k = c.filter { ok(entries[$0].s) }; if !k.isEmpty { c = k } }
            if c.count > 1 { narrow { $0.rate == m.rate }; narrow { $0.name == m.name } }
            if c.count > 1, let packed = m.compressed { narrow { ($0.encoding == .compressed8) == packed } }
            guard let f = c.first, c.allSatisfy({ entries[$0].s.frames == entries[f].s.frames }) else { return nil }
            return f
        }
    }

    /// Multisamples in order, with the right side beside the left where the set stores a stereo one as “name L” and “name R”.
    static func sides(_ map: KorgKeyMap) -> [(left: Int, right: Int?)] {
        struct Shape: Hashable { var stem: String, keys: [Int] }
        let names = map.multisamples.map { RecordingName.split($0.name) }
        func shape(_ i: Int) -> Shape { Shape(stem: names[i]!.stem, keys: map.multisamples[i].zones.flatMap { [$0.low, $0.high, $0.sample == nil ? -1 : $0.root] }) }
        var right: [Shape: [Int]] = [:], partner: [Int: Int] = [:]
        for i in names.indices where names[i]?.side == .right { right[shape(i), default: []].append(i) }
        for i in names.indices where names[i]?.side == .left { let k = shape(i); if let r = right[k]?.first { right[k]!.removeFirst(); partner[i] = r } }
        let taken = Set(partner.values)
        return names.indices.filter { !taken.contains($0) }.map { ($0, partner[$0]) }
    }

    static func build(_ map: KorgKeyMap, entries: [Entry], recordings: [Recording]) -> [Instrument] {
        let found = locate(map, in: entries)
        // Where each sample ended up. A copy leads to the side that stands for it.
        struct Place { var row: Int, ref: SampleRef }
        var places: [SampleRef: Place] = [:]
        for (i, r) in recordings.enumerated() {
            places[r.left] = Place(row: i, ref: r.left)
            if let x = r.right { places[x] = Place(row: i, ref: x) }
            for (n, c) in r.copies.enumerated() { places[c] = Place(row: i, ref: n < r.copies.count - r.rightCopies ? r.left : r.right!) }
        }
        let at = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.ref, $0) })
        func alike(_ a: SampleRef, _ b: SampleRef) -> Bool { let x = at[a]!, y = at[b]!; return entries[x].original ?? x == entries[y].original ?? y }
        /// Both sides of one stretch of keys. Of several with the same audio, those that share a recording are taken.
        func both(_ l: Int?, _ r: Int?) -> (l: Place?, r: Place?) {
            guard let a = l.flatMap({ places[entries[$0].ref] }), let b = r.flatMap({ places[entries[$0].ref] }) else { return (l.flatMap { places[entries[$0].ref] }, r.flatMap { places[entries[$0].ref] }) }
            if a.row != b.row {
                let x = recordings[a.row], y = recordings[b.row]
                if y.right == b.ref, alike(y.left, a.ref) { return (Place(row: b.row, ref: y.left), b) }
                if x.left == a.ref, let right = x.right, alike(right, b.ref) { return (a, Place(row: a.row, ref: right)) }
            }
            return (a, b)
        }
        /// Two samples can only be played as one if they have one rate, and one loop has to serve both.
        func fit(_ a: Place, _ b: Place) -> Bool {
            let x = entries[at[a.ref]!].s, y = entries[at[b.ref]!].s
            return a.row == b.row || x.encoding != .stereo16 && y.encoding != .stereo16 && x.rate == y.rate && (abs(x.frames - y.frames) <= 2 || x.loopStart == 0 && y.loopStart == 0)
        }
        func instrument(_ n: Int, _ name: String, _ left: [KorgKeyMap.Zone?], _ right: [KorgKeyMap.Zone?], whole: Bool = false) -> Instrument? {
            var keys: [Key] = [], rows: [Int] = [], lost = Set<Int>()
            for (l, r) in zip(left, right) {
                // A zone without a sample is silent on purpose.
                for s in [l?.sample, r?.sample] { if let s, found[s] == nil { lost.insert(s) } }
                let p = both(l?.sample.flatMap { found[$0] }, r?.sample.flatMap { found[$0] })
                guard let z = l ?? r, p.l != nil || p.r != nil else { continue }
                keys.append(Key(left: p.l?.ref, right: p.r?.ref, whole: whole, low: z.low, high: z.high, root: z.root, tune: z.tune ?? 0, level: z.level ?? 0))
                rows += [p.l, p.r].compactMap { $0?.row }
            }
            let m = map.multisamples[n]
            return keys.isEmpty ? nil : Instrument(id: "map|\(n)|\(String(m.id, radix: 16))", name: name.isEmpty ? "Multisample \(n + 1)" : name, keys: keys, rows: rows, lost: lost.count)
        }
        return sides(map).flatMap { l, r -> [Instrument] in
            let a = map.multisamples[l], none = [KorgKeyMap.Zone?](repeating: nil, count: a.zones.count)
            guard let r else { return [instrument(l, a.name, a.zones, none, whole: true)].compactMap { $0 } }
            let b = map.multisamples[r]
            let fits = zip(a.zones, b.zones).allSatisfy { x, y in
                let p = both(x.sample.flatMap { found[$0] }, y.sample.flatMap { found[$0] })
                return p.l.flatMap { l in p.r.map { fit(l, $0) } } ?? true
            }
            // What cannot be one stereo instrument stays two, each with its own side only.
            return (fits ? [instrument(l, RecordingName.display(RecordingName.split(a.name)!.stem), a.zones, b.zones)] : [instrument(l, a.name, a.zones, none), instrument(r, b.name, none, b.zones)]).compactMap { $0 }
        }
    }
}

public extension Catalog {
    /// How many samples of a key map's instrument, on either side, are in none of the banks or cannot be told apart.
    func missingSamples(in group: RecordingGroup) -> Int { lost[group.id] ?? 0 }

    /// The keys a group covers: from its key map, or as the names of its recordings claim. Nil if neither says, or if only some of the names do.
    func keyRange(of group: RecordingGroup) -> ClosedRange<Int>? {
        if let k = keys[group.id], let low = k.map(\.low).min(), let high = k.map(\.high).max(), low <= high { return low...high }
        let all = group.members.filter(recordings.indices.contains), n = all.compactMap { recordings[$0].note }
        return n.count < all.count ? nil : n.min().map { $0...n.max()! }
    }

    /// The group as multisamples, ready for the editor. `clips` holds the audio by `Recording.id`; members without a clip are left out.
    /// A key map gives the keys as they are. An instrument gets its notes from the names and its octave from the sound.
    /// Anything else becomes one key per recording, with a second multisample after 128.
    func zones(for group: RecordingGroup, clips: [SampleRef: Zone]) -> [Multisample] {
        let rows = group.members.filter(recordings.indices.contains).map { recordings[$0] }
        var seen = Set<UUID>(), out: [Zone] = []
        func clip(_ id: SampleRef) -> Zone? {
            guard var z = clips[id] else { return nil }
            // One recording can lie on several stretches of keys.
            if !seen.insert(z.id).inserted { z.id = UUID() }
            return z
        }
        switch group.kind {
        case .keyMap:
            var line: [SampleRef: Recording] = [:]
            for r in rows { line[r.left] = r; if let x = r.right { line[x] = r } }
            /// Only the channel that holds this sample.
            func one(_ s: SampleRef, _ z: Zone) -> [Float]? { z.isStereo && line[s]?.right == s ? z.channels[1] : z.channels.first }
            for k in keys[group.id] ?? [] {
                let l = k.left.flatMap { line[$0]?.id }, r = k.right.flatMap { line[$0]?.id }
                guard var z = l.flatMap(clip) ?? r.flatMap(clip) else { continue }
                // The key map can join sides that lie in two recordings, or use one side of a stereo one.
                if !k.whole, l != r, (k.left ?? k.right).flatMap({ line[$0]?.pairing }) != .twoChannel {
                    let a = k.left.flatMap { s in l.flatMap { clips[$0] }.flatMap { one(s, $0) } }, b = k.right.flatMap { s in r.flatMap { clips[$0] }.flatMap { one(s, $0) } }
                    let n = max(a?.count ?? 0, b?.count ?? 0)
                    let made = [a, b].compactMap { $0 }.map { $0 + [Float](repeating: 0, count: n - $0.count) }
                    if made != z.channels { z.channels = made; z.id = UUID(); z.detected = nil }
                }
                (z.low, z.high, z.root, z.tune, z.korgLevel, z.velLow, z.velHigh, z.rootFromFile) = (k.low, k.high, k.root, k.tune, k.level, 1, 127, true)
                out.append(z)
            }
            return out.isEmpty ? [] : [Multisample(name: group.name, zones: out)]
        case .instrument:
            var heard: [(note: Int, z: Zone, velocity: Int?)] = [], off: [Double] = []
            for r in rows {
                guard let n = r.note, var z = clip(r.id) else { continue }
                if z.detected == nil { z.detected = PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate) }
                if let d = z.detected, !d.isUncertain { off.append(69 + 12 * log2(d.frequency / 440) - Double(n)) }
                heard.append((n, z, r.velocity))
            }
            let shift = Self.octave(off)
            let velocities = Dictionary(grouping: heard, by: \.note).mapValues { Set($0.map { $0.velocity ?? 127 }).sorted() }
            for (n, z, v) in heard {
                var z = z, root = n + shift
                while root > 127 { root -= 12 }
                while root < 0 { root += 12 }
                let all = velocities[n]!, at = all.firstIndex(of: v ?? 127)!
                // Each layer reaches up to its own velocity, the loudest to the top.
                z.velLow = at == 0 ? 1 : all[at - 1] + 1; z.velHigh = at == all.count - 1 ? 127 : all[at]
                z.root = root; z.tune = 0; z.rootFromFile = true
                out.append(z)
            }
            guard !out.isEmpty else { return [] }
            var m = Multisample(name: group.name, zones: out)
            m.autoMap()
            return [m]
        case .slices, .folder, .unnamed:
            var left = rows.compactMap { clip($0.id) }, made: [Multisample] = []
            while !left.isEmpty {
                var m = Multisample(name: made.isEmpty ? group.name : "\(group.name) \(made.count + 1)", zones: left)
                // The slices of a loop follow each other, whatever they are called.
                left = m.mapDrums(byName: group.kind != .slices); made.append(m)
            }
            return made
        }
    }

    /// Whole octaves between the names and the sound: the middle distance, because detectors slip and names err.
    internal static func octave(_ distances: [Double]) -> Int {
        guard !distances.isEmpty else { return 0 }
        let d = distances.sorted(), n = d.count
        return Int(((d[(n - 1) / 2] + d[n / 2]) / 2 / 12).rounded()) * 12
    }
}
