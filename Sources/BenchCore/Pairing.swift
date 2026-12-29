import Accelerate
import Foundation

/// One sample as the pairing sees it: its header, and where and when it was stored.
struct Entry {
    var ref: SampleRef, s: BankSample
    /// Korg deals the samples of a set out to the banks one by one. This is the place in that order.
    var place: Int
    /// The front of the id. Both sides of a recording share it.
    var group = 0
    /// The middle of the id counts up as samples are made. Within a group only.
    var ticks = 0.0
    var wraps = true
    var stem = 0, side: RecordingName.Side?
    var print: UInt64?
    /// The first entry with the same audio, name and loop, if this one is a copy.
    var original: Int?
    /// Copies that became no side of a recording of their own.
    var copies: [SampleRef] = []

    static func all(_ library: BankLibrary, _ prints: [SampleRef: UInt64]) -> [Entry] {
        let numbers = bankNumbers(library.banks.map(\.url)), dealt = max(numbers.max() ?? 0, 1)
        var out: [Entry] = []
        out.reserveCapacity(library.count)
        for b in library.banks.indices {
            let samples = library.banks[b].samples
            // An index made before slots were stored has none.
            let slots = samples.contains { $0.slot > 0 }
            for (i, s) in samples.enumerated() {
                let r = SampleRef(bank: b, sample: i)
                out.append(Entry(ref: r, s: s, place: (slots ? s.slot : i) * dealt + numbers[b] - 1, group: Int(s.id >> 48), print: prints.isEmpty ? nil : prints[r]))
            }
        }
        out.sort { ($0.place, $0.ref.bank) < ($1.place, $1.ref.bank) }
        // Bytes 2 and 3 are the clock, low byte first.
        var clock: [Int: (UInt64, Bool)] = [:]
        for e in out { let c = e.s.id >> 32 & 0xFFFF; if let k = clock[e.group] { clock[e.group] = (k.0, k.1 && k.0 == c) } else { clock[e.group] = (c, true) } }
        for i in out.indices where out[i].group != 0 || out[i].s.id != 0 {
            let id = out[i].s.id, c = id >> 32 & 0xFFFF
            // Some programs write nanoseconds instead. Then the clock stands still, and the rest of the id tells the time.
            if clock[out[i].group]!.1 { out[i].ticks = Double(id & 0xFFFF_FFFF) / 1e6; out[i].wraps = false } else { out[i].ticks = Double((c & 0xFF) << 8 | c >> 8) }
        }
        return out
    }

    /// The numbers in RAM01, RAM02... Falls back to the order given if a file has none or two share one.
    static func bankNumbers(_ urls: [URL]) -> [Int] {
        let n = urls.map { numbered($0)?.number ?? 0 }
        return n.allSatisfy { $0 > 0 } && Set(n).count == n.count && Set(urls.map { numbered($0)?.front }).count == 1 ? n : Array(1...max(1, urls.count))
    }
    static func numbered(_ u: URL) -> (front: String, number: Int, digits: Int)? {
        let name = u.deletingPathExtension().lastPathComponent, digits = name.reversed().prefix { $0.isASCII && $0.isNumber }.count
        guard (1...6).contains(digits), let n = Int(name.suffix(digits)) else { return nil }
        return (name.dropLast(digits).uppercased(), n, digits)
    }

    /// Ticks from this one to a later one.
    func ahead(_ b: Entry) -> Double { let d = b.ticks - ticks; return wraps && d < 0 ? d + 65536 : d }
    /// How far apart the two sides were made. The right one normally follows the left. Nil if the ids cannot say.
    func distance(toRight b: Entry) -> Double? {
        guard group == b.group, s.id != 0, b.s.id != 0 else { return nil }
        let d = ahead(b)
        return wraps ? (d < 32768 ? d : 2 * (65536 - d)) : abs(d)
    }
}

/// Finds the two sides of each stereo recording. They are nearly always in different banks.
struct Pairing {
    struct Row { var left: Int, right: Int? = nil, kind: Recording.Pairing, stem: String }
    typealias Likeness = (SampleRef, SampleRef) -> Double?

    private(set) var entries: [Entry]
    private(set) var rows: [Row] = []
    private let likeness: Likeness?
    private var copiesOf: [Int: [Int]] = [:], joined = Set<[Int]>(), guessing = false
    private var used: [Bool], stems: [String] = [], inner: [Int: (stem: Int, side: RecordingName.Side)] = [:]

    /// Below this many ticks the clock picks a partner. Beyond it the order of the banks does it better.
    static let near = 4000.0
    /// Beyond this many ticks the clock no longer tells which side came first.
    static let far = 8192.0

    init(_ library: BankLibrary, keyMap: KorgKeyMap?, prints: [SampleRef: UInt64], likeness: Likeness?) {
        var all = Entry.all(library, prints), ids: [String: Int] = [:], names: [String] = []
        self.likeness = likeness
        func number(_ s: String) -> Int { if let n = ids[s] { return n }; ids[s] = names.count; names.append(s); return names.count - 1 }

        // The same recording saved again: one line, and the first of them stays. A copy keeps its place in `entries`,
        // because a key map may name it, and because two takes can share one side and differ in the other.
        if !prints.isEmpty {
            struct Key: Hashable { var print: UInt64, rate: Int, frames: Int, encoding: BankSample.Encoding, loop: Int, name: String }
            var first: [Key: Int] = [:]
            for i in all.indices {
                guard let p = all[i].print else { continue }
                let s = all[i].s, k = Key(print: p, rate: s.rate, frames: s.frames, encoding: s.encoding, loop: s.loopStart, name: s.name)
                if let f = first[k] { all[i].original = f; copiesOf[f, default: []].append(i) } else { first[k] = i }
            }
        }
        for i in all.indices {
            if let s = RecordingName.split(all[i].s.name) { all[i].stem = number(s.stem); all[i].side = s.side } else {
                all[i].stem = number(all[i].s.name)
                if let s = RecordingName.inner(all[i].s.name) { inner[i] = (number(s.stem), s.side) }
            }
        }
        entries = all; stems = names; used = Array(repeating: false, count: all.count)
        if let keyMap { fromKeyMap(keyMap) }

        let fixed = entries, hints = inner
        struct Key: Hashable { var stem: Int, frames: Int, rate: Int, encoding: BankSample.Encoding, loop = -1, group = -1 }
        func key(_ i: Int) -> Key { Key(stem: fixed[i].stem, frames: fixed[i].s.frames, rate: fixed[i].s.rate, encoding: fixed[i].s.encoding) }
        func stages(_ from: [Int]) {
            let sided = from.filter { fixed[$0].side != nil }
            stage(sided) { i in var k = key(i); k.loop = fixed[i].s.loopStart; return (k, fixed[i].side!) }
            stage(sided) { i in (key(i), fixed[i].side!) }
            offByAFrameOrTwo(sided)
            stage(from.filter { hints[$0] != nil }) { i in var k = key(i); k.stem = hints[i]!.stem; k.group = fixed[i].group; return (k, hints[i]!.side) }
        }
        let whole = fixed.indices.filter { fixed[$0].s.encoding != .stereo16 }, mono = whole.filter { fixed[$0].original == nil }
        stages(mono)
        // Two takes with one left side and two right ones: the second right side gets the copy of the left.
        let copies = whole.filter { fixed[$0].original != nil }
        if !copies.isEmpty {
            func side(_ i: Int) -> RecordingName.Side? { fixed[i].side ?? hints[i]?.side }
            guessing = true
            for s in [RecordingName.Side.left, .right] { stages((mono.filter { !used[$0] && side($0) == s } + copies.filter { side($0) != s && side($0) != nil }).sorted()) }
        }

        // Two different recordings with one name and one length: the name had no room for the side.
        var twins: [Key: [Int]] = [:]
        for i in mono where !used[i] && entries[i].side == nil && !Self.isUnnamed(entries[i].s.name) {
            var k = key(i); k.loop = entries[i].s.loopStart; k.group = entries[i].group
            twins[k, default: []].append(i)
        }
        for v in twins.values where v.count == 2 {
            var (a, b) = (v[0], v[1])
            if let d = entries[a].distance(toRight: entries[b]), let e = entries[b].distance(toRight: entries[a]), min(d, e) <= Self.far, e < d { swap(&a, &b) }
            join(a, b, .probablePair, entries[a].s.name)
        }
        // One entry stands for all with the same audio: one that has a partner, if there is any.
        for i in entries.indices where !used[i] {
            let first = root(i), stands = used[first] ? first : copiesOf[first]?.first { used[$0] } ?? first
            if stands != i { entries[stands].copies.append(entries[i].ref); continue }
            let e = entries[i]
            if e.s.encoding == .stereo16 { rows.append(Row(left: i, kind: .twoChannel, stem: e.s.name)) }
            else if e.side != nil, RecordingName.showsASide(e.s.name) { rows.append(Row(left: i, kind: .otherSideMissing, stem: stems[e.stem])) }
            else { rows.append(Row(left: i, kind: .mono, stem: e.s.name)) }
        }
        rows.sort { $0.left < $1.left }
    }

    static func isUnnamed(_ name: String) -> Bool { name.hasPrefix("<New Rec") }

    /// The same number for all entries with the same audio, name and loop.
    private func root(_ i: Int) -> Int { entries[i].original ?? i }

    private mutating func join(_ a: Int, _ b: Int, _ kind: Recording.Pairing, _ stem: String) {
        rows.append(Row(left: a, right: b, kind: guessing ? .probablePair : kind, stem: stem)); used[a] = true; used[b] = true; joined.insert([root(a), root(b)])
    }

    /// Pairs all unused samples whose keys are equal and whose sides are not.
    private mutating func stage<K: Hashable>(_ from: [Int], _ key: (Int) -> (K, RecordingName.Side)) {
        var open: [K: (l: [Int], r: [Int])] = [:]
        for i in from where !used[i] {
            let (k, side) = key(i)
            if side == .left { open[k, default: ([], [])].l.append(i) } else { open[k, default: ([], [])].r.append(i) }
        }
        for g in open.values where !g.l.isEmpty && !g.r.isEmpty {
            let only = g.l.count == 1 && g.r.count == 1
            for (a, b) in only ? [(g.l[0], g.r[0])] : solve(g.l, g.r) { join(a, b, only ? .pair : .probablePair, inner[a].map { stems[$0.stem] } ?? stems[entries[a].stem]) }
        }
    }

    /// Several takes with one name. The sound decides if it is clear, else the clock, else the order of the banks.
    private func solve(_ l: [Int], _ r: [Int]) -> [(Int, Int)] {
        let few = min(l.count, r.count), many = max(l.count, r.count)
        guard few > 0 else { return [] }
        if let likeness, (0..<few).reduce(1, { min($0, 10_000) * (many - $1) }) <= 720 {
            let a = l.count <= r.count ? l : r, b = l.count <= r.count ? r : l
            let score = a.map { x in b.map { y in l.count <= r.count ? likeness(entries[x].ref, entries[y].ref) : likeness(entries[y].ref, entries[x].ref) } }
            if score.allSatisfy({ $0.allSatisfy { $0 != nil } }) {
                var best = (sum: -Double.infinity, pick: [Int]()), second = -Double.infinity, pick: [Int] = []
                func walk(_ sum: Double) {
                    guard pick.count < a.count else {
                        if sum > best.sum { second = best.sum; best = (sum, pick) } else { second = max(second, sum) }
                        return
                    }
                    for j in b.indices where !pick.contains(j) { let s = score[pick.count][j]!; pick.append(j); walk(sum + s); pick.removeLast() }
                }
                walk(0)
                func sides(_ i: Int, _ j: Int) -> (Int, Int) { l.count <= r.count ? (a[i], b[j]) : (b[j], a[i]) }
                if best.sum - second > 0.3 { return best.pick.enumerated().map { sides($0, $1) } }
                // Two takes that are hard to tell apart must not hide a third that is clear from both its sides.
                var clear: [(Int, Int)] = []
                for i in a.indices { for j in b.indices where a.indices.allSatisfy({ $0 == i || score[i][j]! - score[$0][j]! > 0.3 }) && b.indices.allSatisfy({ $0 == j || score[i][j]! - score[i][$0]! > 0.3 }) { clear.append(sides(i, j)) } }
                if !clear.isEmpty { return clear + solve(l.filter { x in !clear.contains { $0.0 == x } }, r.filter { x in !clear.contains { $0.1 == x } }) }
            }
        }
        var all: [(tier: Int, cost: Double, a: Int, b: Int)] = []
        for a in l { for b in r {
            if let d = entries[a].distance(toRight: entries[b]), d < Self.near { all.append((0, d, a, b)) }
            else { all.append((1, Double(abs(entries[a].place - entries[b].place)), a, b)) }
        } }
        all.sort { ($0.tier, $0.cost, $0.a, $0.b) < ($1.tier, $1.cost, $1.a, $1.b) }
        var out: [(Int, Int)] = [], taken = Set<Int>()
        for p in all where !taken.contains(p.a) && !taken.contains(p.b) { out.append((p.a, p.b)); taken.formUnion([p.a, p.b]) }
        return out
    }

    private mutating func offByAFrameOrTwo(_ sided: [Int]) {
        struct Key: Hashable { var stem: Int, rate: Int, encoding: BankSample.Encoding, group: Int }
        func key(_ e: Entry) -> Key { Key(stem: e.stem, rate: e.s.rate, encoding: e.s.encoding, group: e.group) }
        var right: [Key: [Int]] = [:], found: [(off: Int, cost: Double, a: Int, b: Int)] = [], partners: [Int: Int] = [:]
        for i in sided where !used[i] && entries[i].side == .right { right[key(entries[i]), default: []].append(i) }
        for a in sided where !used[a] && entries[a].side == .left {
            for b in right[key(entries[a])] ?? [] where (1...2).contains(abs(entries[a].s.frames - entries[b].s.frames)) {
                found.append((abs(entries[a].s.frames - entries[b].s.frames), entries[a].distance(toRight: entries[b]) ?? 65536, a, b))
                partners[a, default: 0] += 1; partners[b, default: 0] += 1
            }
        }
        found.sort { ($0.off, $0.cost, $0.a, $0.b) < ($1.off, $1.cost, $1.a, $1.b) }
        for p in found where !used[p.a] && !used[p.b] { join(p.a, p.b, partners[p.a] == 1 && partners[p.b] == 1 ? .pair : .probablePair, stems[entries[p.a].stem]) }
    }

    /// What the set itself says about left and right needs no guess.
    private mutating func fromKeyMap(_ map: KorgKeyMap) {
        let found = KeyMapInstruments.locate(map, in: entries)
        /// The entry itself, or another with the same audio if it already has a partner.
        func free(_ i: Int) -> Int? { used[i] ? ([root(i)] + (copiesOf[root(i)] ?? [])).first { !used[$0] } : i }
        func pair(_ l: Int?, _ r: Int?) {
            guard let l, let r, l != r, var a = found[l], var b = found[r], root(a) != root(b), !joined.contains([root(a), root(b)]) else { return }
            // Both saved again: the first two stay.
            if entries[a].original != nil, entries[b].original != nil { (a, b) = (root(a), root(b)) }
            guard let a = free(a), let b = free(b),
                  entries[a].s.rate == entries[b].s.rate, abs(entries[a].s.frames - entries[b].s.frames) <= 2, entries[a].s.encoding != .stereo16, entries[b].s.encoding != .stereo16 else { return }
            let same = entries[a].side == .left && entries[b].side == .right && entries[a].stem == entries[b].stem
            join(a, b, .pair, same ? stems[entries[a].stem] : inner[a].map { stems[$0.stem] } ?? entries[a].s.name)
        }
        for d in map.drums { pair(d.left, d.right) }
        for (l, r) in KeyMapInstruments.sides(map) { if let r { for (x, y) in zip(map.multisamples[l].zones, map.multisamples[r].zones) { pair(x.sample, y.sample) } } }
    }
}

// MARK: - How alike two recordings sound

public extension BankLibrary {
    /// Compares the audio of two samples: 0 is unrelated, 2 is the same. Meant for the second pass of `Catalog.build`.
    /// Reads from the disk while it is asked, so build away from the main thread. Nil if the audio cannot be read.
    func likeness() -> @Sendable (SampleRef, SampleRef) -> Double? {
        let cache = SoundCache()
        return { a, b in
            guard let x = cache.sound(a, in: self), let y = cache.sound(b, in: self) else { return nil }
            return SoundLikeness.score(x, y)
        }
    }
}

/// Keeps what was read last, because a sample is compared with several others in a row.
private final class SoundCache: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [(ref: SampleRef, sound: [Float]?)] = []
    func sound(_ r: SampleRef, in library: BankLibrary) -> [Float]? {
        lock.withLock {
            if let k = kept.first(where: { $0.ref == r }) { return k.sound }
            let x = Self.read(library[r], library.banks[r.bank])
            kept.append((r, x))
            while kept.count > 12 || kept.count > 1 && kept.reduce(0, { $0 + ($1.sound?.count ?? 0) }) > 16 << 20 { kept.removeFirst() }
            return x
        }
    }
    private static func read(_ s: BankSample, _ bank: BankIndex) -> [Float]? {
        guard s.encoding != .unknown, s.encoding != .stereo16, let f = try? RangedFile(bank.url), f.stamp == bank.stamp, let raw = try? f.read(at: s.audio, count: s.audioBytes) else { return nil }
        return raw.withUnsafeBytes { p in
            s.encoding == .compressed8 ? p.map { SoundLikeness.steps[Int($0)] } : SoundLikeness.whitened(BankCodec.pcm16(p, little: s.encoding == .pcm16Little).map { $0 * 32768 })
        }
    }
}

enum SoundLikeness {
    /// Korg's compressed codes are already what is left after prediction, so they can be compared without decoding.
    static let steps: [Float] = (0..<256).map { let s = Double(Int8(bitPattern: UInt8($0))); return Float((s < 0 ? -1 : 1) * (pow(256, abs(s) / 128) - 1) / 255 * 32768) }

    /// Takes out what two earlier values predict. Otherwise the bass decides and any two sounds look related.
    static func whitened(_ y: [Float]) -> [Float] {
        let n = y.count
        guard n > 2 else { return y }
        let (r0, r1, r2) = y.withUnsafeBufferPointer { p -> (Double, Double, Double) in
            func dot(_ lag: Int) -> Double { var r: Float = 0, sum = 0.0, i = lag; while i < n { let k = min(4096, n - i); vDSP_dotpr(p.baseAddress! + i, 1, p.baseAddress! + i - lag, 1, &r, vDSP_Length(k)); sum += Double(r); i += k }; return sum }
            return (dot(0) + 1, dot(1), dot(2))
        }
        let k = r0 * r0 - r1 * r1
        guard k > 0 else { return y }
        let a = Float((r1 * r0 - r1 * r2) / k), b = Float((r0 * r2 - r1 * r1) / k)
        return y.withUnsafeBufferPointer { p in
            [Float](unsafeUninitializedCapacity: n) { o, done in
                o[0] = p[0]; o[1] = p[1] - a * p[0]
                for i in 2..<n { o[i] = p[i] - a * p[i - 1] - b * p[i - 2] }
                done = n
            }
        }
    }

    /// The match of the waveforms at the same moment, plus the match of how loudness moves.
    static func score(_ x: [Float], _ y: [Float]) -> Double {
        let n = min(x.count, y.count), size = n < 8192 ? 64 : 256, blocks = n / size
        guard blocks > 0 else { return 0 }
        var xy = 0.0, xx = 0.0, yy = 0.0, a = [Double](), b = [Double]()
        x.withUnsafeBufferPointer { p in y.withUnsafeBufferPointer { q in
            for j in 0..<blocks {
                var c: Float = 0, d: Float = 0, e: Float = 0
                vDSP_dotpr(p.baseAddress! + j * size, 1, q.baseAddress! + j * size, 1, &c, vDSP_Length(size))
                vDSP_svesq(p.baseAddress! + j * size, 1, &d, vDSP_Length(size)); vDSP_svesq(q.baseAddress! + j * size, 1, &e, vDSP_Length(size))
                xy += Double(c); xx += Double(d); yy += Double(e); a.append(Double(d) / Double(size)); b.append(Double(e) / Double(size))
            }
        } }
        guard xx > 0, yy > 0 else { return 0 }
        let floor = max(a.max()!, b.max()!) * 1e-6 + 1
        a = a.map { log($0 + floor) }; b = b.map { log($0 + floor) }
        let ma = vDSP.mean(a), mb = vDSP.mean(b)
        var va = 0.0, vb = 0.0, cv = 0.0
        for i in a.indices { va += (a[i] - ma) * (a[i] - ma); vb += (b[i] - mb) * (b[i] - mb); cv += (a[i] - ma) * (b[i] - mb) }
        return abs(xy) / (xx * yy).squareRoot() + (va > 1e-9 && vb > 1e-9 ? max(0, cv / (va * vb).squareRoot()) : 0)
    }
}
