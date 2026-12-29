import Foundation

/// The MULTISMP/RAM.KMP file of a Korg .SET: which recording plays on which keys, the drum samples, and the two numbers
/// that each 8-bit compressed recording needs. The audio itself is in the PCM banks and is found by `Sample.id`, the
/// first 8 bytes of a bank's sample header. This is not the Triton/KRONOS .KMP that `Korg` reads.
///
/// Three layouts are known. The Pa600 and Pa4X/Pa1000 ones were checked on real files. For the Pa5X's own, only the
/// places of names, ids, links and top keys are published, so the rest is worked out from the file or left nil.
/// A Pa5X also keeps an older set's file unchanged, so any of the three can turn up in a Pa5X set.
public struct KorgKeyMap: Sendable {
    public enum Layout: Sendable, Equatable { case pa3x, pa600, pa4x, pa5x }

    /// The decoder's filter: y[n] = c0·y[n-1] + c1·y[n-2] + curve(code). Stored in the file as 1/16384.
    public struct Coefficients: Sendable, Hashable, Codable {
        public var c0: Double, c1: Double
        public init(c0: Double, c1: Double) { self.c0 = c0; self.c1 = c1 }
    }
    public struct Sample: Sendable, Equatable {
        public var id: UInt64, name: String, root: Int, rate: Int
        /// Nil where the file does not say: the Pa5X layout, unless the banks were consulted.
        public var compressed: Bool?
        public var coefficients: Coefficients?
    }
    public struct Zone: Sendable, Equatable {
        /// Position in `samples`. Nil for a silent zone.
        public var sample: Int?
        public var low: Int, high: Int, root: Int
        /// Cents, and Korg's -99...99 level. Nil in the Pa5X layout, where their place is not known.
        public var tune: Int?, level: Int?
    }
    public struct Multisample: Sendable, Equatable { public var id: UInt64, name: String, zones: [Zone] }
    public struct DrumSample: Sendable, Equatable {
        public var id: UInt64, name: String
        /// Positions in `samples`. `right` is nil for a mono drum.
        public var left: Int?, right: Int?
        /// Bass drum, snare, hi-hat, tom, cymbal, latin, ethnic, effects.
        public var family: Int?
    }

    public var layout: Layout
    public var samples: [Sample] = []
    public var multisamples: [Multisample] = []
    public var drums: [DrumSample] = []
    /// What could not be read with certainty, in plain words.
    public var notes: [String] = []

    /// The decoder's numbers by sample id, for the compressed samples only.
    public var coefficients: [UInt64: Coefficients] {
        Dictionary(samples.compactMap { s in s.coefficients.map { (s.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// The largest real file seen holds 34,339 samples, about 8 MB.
    static let maxUnpacked = 64 << 20

    /// `loaded` holds the ids of all samples in the banks at hand, and `compressed` those of the 8-bit ones among them.
    /// Only the Pa5X layout needs them, and a missing bank does no harm: samples outside `loaded` are left out of the search.
    /// Without `loaded`, every bank of the set must have been read.
    public static func read(_ data: Data, compressed: Set<UInt64> = [], loaded: Set<UInt64>? = nil) throws -> KorgKeyMap {
        let all = try KorgSet.container(data)
        guard let part = all.first(where: { $0.tag >> 24 == 0x11 }) else {
            throw FormatError(all.contains { $0.kind == 5 } ? "This multisample file is in an older layout that this app can't read." : "This Korg file contains no multisamples.")
        }
        return try read(part.packed ? KorgSet.unpack(part.body, limit: maxUnpacked) : part.body, version: part.tag >> 16 & 0xFF, compressed: compressed, loaded: loaded)
    }

    // MARK: Layouts

    /// Record sizes and the places inside them. Every field is big-endian.
    struct Shape {
        var layout: Layout, versions: ClosedRange<Int>, wide = false
        var sample: Int, kind: Int?, sampleName: Int, nameLength: Int, coefficients: Int?
        var drum: Int, drumName: Int, drumNameLength: Int, family: Int
        var zone: Int, top: Int
        var multi: Int, multiName: Int, first: Int, map: Int, count: Int
    }
    static let shapes = [
        Shape(layout: .pa3x, versions: 0...1, sample: 94, kind: 4, sampleName: 63, nameLength: 16, coefficients: 59, drum: 40, drumName: 8, drumNameLength: 24, family: 5,
              zone: 20, top: 3, multi: 166, multiName: 2, first: 26, map: 28, count: 156),
        Shape(layout: .pa600, versions: 2...4, sample: 99, kind: 5, sampleName: 68, nameLength: 16, coefficients: 60, drum: 48, drumName: 12, drumNameLength: 24, family: 9,
              zone: 20, top: 3, multi: 166, multiName: 2, first: 26, map: 28, count: 156),
        Shape(layout: .pa4x, versions: 5...7, sample: 111, kind: 5, sampleName: 80, nameLength: 16, coefficients: 60, drum: 48, drumName: 12, drumNameLength: 24, family: 9,
              zone: 20, top: 3, multi: 166, multiName: 2, first: 26, map: 28, count: 156),
        Shape(layout: .pa5x, versions: 8...255, wide: true, sample: 122, kind: nil, sampleName: 75, nameLength: 32, coefficients: nil, drum: 126, drumName: 0, drumNameLength: 32, family: 113,
              zone: 16, top: 10, multi: 176, multiName: 0, first: 32, map: 36, count: 166),
    ]

    static func read(_ b: [UInt8], version: Int, compressed: Set<UInt64>, loaded: Set<UInt64>? = nil) throws -> KorgKeyMap {
        // The version should name the layout. A layout is only used if its records fill the file exactly, so an
        // unexpected version still opens when the contents fit one of them.
        let ordered = shapes.filter { $0.versions.contains(version) } + shapes.filter { !$0.versions.contains(version) }
        var failure: Error = FormatError("This multisample file is damaged, or from a model this app does not know (version \(version)).")
        for shape in ordered {
            guard let counts = counts(b, shape) else { continue }
            do {
                var map = try read(b, shape, counts, compressed, loaded)
                if !shape.versions.contains(version) { map.notes.append("The file has an unknown version (\(version)), but its contents match a known layout.") }
                return map
            } catch { failure = error }
        }
        throw failure
    }

    private static func counts(_ b: [UInt8], _ s: Shape) -> [Int]? {
        let width = s.wide ? 4 : 2, head = 2 + 4 * width
        guard b.count >= head else { return nil }
        let n = (0..<4).map { i in b[(2 + i * width)..<(2 + (i + 1) * width)].reduce(0) { $0 << 8 | Int($1) } }
        return head + n[0] * s.sample + n[1] * s.drum + n[2] * s.zone + n[3] * s.multi == b.count ? n : nil
    }

    private static func read(_ b: [UInt8], _ s: Shape, _ n: [Int], _ compressed: Set<UInt64>, _ loaded: Set<UInt64>?) throws -> KorgKeyMap {
        let damaged = FormatError("The multisample file is damaged.")
        func be(_ at: Int, _ size: Int) -> UInt64 { b[at..<at + size].reduce(0) { $0 << 8 | UInt64($1) } }
        func text(_ at: Int, _ size: Int) -> String {
            (String(bytes: b[at..<at + size].prefix { $0 != 0 }, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces)
        }
        /// All bits set means none.
        func link(_ at: Int) throws -> Int? {
            let v = Int(be(at, s.wide ? 4 : 2))
            if v == (s.wide ? 0xFFFF_FFFF : 0xFFFF) { return nil }
            guard v < n[0] else { throw damaged }
            return v
        }
        let samples = s.wide ? 18 : 10, drums = samples + n[0] * s.sample, zones = drums + n[1] * s.drum, multis = zones + n[2] * s.zone
        var map = KorgKeyMap(layout: s.layout)

        // Every layout ends a sample the same way: name, id (8), two bytes, rate (4), root key.
        let tail = s.sampleName + s.nameLength
        let ids = (0..<n[0]).map { be(samples + $0 * s.sample + tail, 8) }
        var at = s.coefficients
        if s.wide {
            // Of a sample whose bank is not at hand, nobody can say whether it is compressed, so it must not vote.
            let known = ids.indices.filter { loaded?.contains(ids[$0]) ?? true }, packed = known.filter { compressed.contains(ids[$0]) }.count
            let places = learnCoefficients(b, rows: known.map { samples + $0 * s.sample }, compressed: known.map { compressed.contains(ids[$0]) }, before: s.sampleName)
            at = places.count == 1 ? places[0] : nil
            if at == nil, n[0] > 0, !compressed.isEmpty || loaded != nil {
                let why: String? = if loaded?.isEmpty == true { "no sample bank of the set could be read" }
                    else if known.isEmpty { "the sample banks belong to another set" }
                    else if packed == 0 { compressed.isEmpty ? nil : "it lists none of the compressed samples in the banks that were read" }
                    else if packed < fewest { "only \(packed) compressed sample\(packed == 1 ? " is" : "s are") in the banks that were read, and it takes at least \(fewest)" }
                    else if places.isEmpty { "no place in the file fits all \(packed) compressed samples" } else { "\(places.count) places in the file fit equally well" }
                if let why { map.notes.append("The exact numbers for the compressed samples were not found in this Pa5X file: \(why).") }
            }
        }
        for i in 0..<n[0] {
            let p = samples + i * s.sample
            let packed = s.kind.map { b[p + $0] & 15 == 2 } ?? (compressed.contains(ids[i]) ? true : compressed.isEmpty && loaded == nil || loaded?.contains(ids[i]) == false ? nil : false)
            var one = Sample(id: ids[i], name: text(p + s.sampleName, s.nameLength), root: Int(b[p + tail + 14] & 0x7F), rate: Int(be(p + tail + 10, 4)), compressed: packed)
            if packed == true, let at { one.coefficients = pair(b, p + at) }
            map.samples.append(one)
        }
        let lost = s.wide ? 0 : map.samples.filter { $0.compressed == true && $0.coefficients == nil }.count
        if lost > 0 { map.notes.append("\(lost) compressed sample(s) have unusable decoder numbers.") }

        for i in 0..<n[1] {
            let p = drums + i * s.drum, right = s.wide ? s.drumNameLength + 4 : 2
            let family = Int(b[p + s.family])
            map.drums.append(DrumSample(id: be(p + s.drum - 8, 8), name: text(p + s.drumName, s.drumNameLength),
                                        left: try link(s.wide ? p + s.drumNameLength : p), right: try link(p + right), family: family < 8 ? family : nil))
        }

        let links = try (0..<n[2]).map { try link(zones + $0 * s.zone) }
        let rootAt = s.wide ? learnRoot(b, zones: zones, size: s.zone, top: s.top, links: links, roots: map.samples.map(\.root)) : 4
        if s.wide {
            map.notes.append("Tuning and level of the zones are not read from Pa5X files yet." + (rootAt == nil && n[2] > 0 ? " Root keys come from the samples." : ""))
        }
        var mismatched = 0, position = [Int]()
        for i in 0..<n[3] {
            let p = multis + i * s.multi, first = Int(be(p + s.first, s.wide ? 4 : 2)), count = Int(b[p + s.count])
            guard first + count <= n[2] else { throw damaged }
            var one = Multisample(id: be(p + s.multi - 8, 8), name: text(p + s.multiName, s.wide ? 32 : 24), zones: []), low = 0
            position.removeAll()
            for k in first..<first + count {
                let z = zones + k * s.zone, high = Int(b[z + s.top])
                guard high < 128 else { throw damaged }
                guard high >= low else { continue } // No key is left for it.
                let root = rootAt.map { Int(b[z + $0] & 0x7F) } ?? links[k].map { map.samples[$0].root } ?? 60
                one.zones.append(Zone(sample: links[k], low: low, high: high, root: root,
                                      tune: s.wide ? nil : Int(Int16(truncatingIfNeeded: Int(be(z + 6, 2)))), level: s.wide ? nil : Int(Int8(bitPattern: b[z + 8]))))
                position.append(k - first); low = high + 1
            }
            // Each multisample also lists the zone of every key. It must say the same.
            var keys = [UInt8](repeating: 0xFF, count: 128)
            for (k, z) in zip(position, one.zones) { for key in z.low...z.high { keys[key] = UInt8(k) } }
            if !keys.elementsEqual(b[(p + s.map)..<(p + s.map + 128)]) { mismatched += 1 }
            map.multisamples.append(one)
        }
        // On the Pa5X the place of that table is a guess, so a complete mismatch says nothing.
        if mismatched > 0, !s.wide || mismatched < n[3] { map.notes.append("In \(mismatched) multisample(s) the key table disagrees with the zones. The zones were used.") }
        return map
    }

    // MARK: Finding fields

    /// Two signed 16-bit numbers that make a stable filter, or nil.
    private static func pair(_ b: [UInt8], _ at: Int) -> Coefficients? {
        func value(_ i: Int) -> Double { Double(Int16(bitPattern: UInt16(b[i]) << 8 | UInt16(b[i + 1]))) / 16384 }
        let c = Coefficients(c0: value(at), c1: value(at + 2))
        // Korg's own clips of a few frames have wild values, so anything but zero or the extreme is accepted here.
        return c.c0 == 0 && c.c1 == 0 ? nil : c
    }

    /// Fewer compressed samples than this could agree by chance.
    static let fewest = 8
    /// The places that hold a stable filter in every compressed sample and zeros in every other one. One place is an answer, several are not.
    static func learnCoefficients(_ b: [UInt8], rows: [Int], compressed: [Bool], before end: Int) -> [Int] {
        let packed = zip(rows, compressed).filter(\.1).map(\.0), plain = zip(rows, compressed).filter { !$0.1 }.map(\.0)
        guard packed.count >= fewest, end >= 4 else { return [] }
        return (0...(end - 4)).filter { o in
            // One in fifty may break the rule: clips of a few frames do.
            guard plain.filter({ pair(b, $0 + o) != nil }).count * 50 <= plain.count else { return false }
            let all = packed.compactMap { pair(b, $0 + o) }, n = Double(all.count)
            guard all.filter({ $0.c1 != 0 && abs($0.c1) < 1 && abs($0.c0) < 1 - $0.c1 }).count * 50 >= packed.count * 49 else { return false }
            // Recorded sound leans on the previous value and away from the one before. In real files the averages are
            // about 1.6 and -0.7; the neighbouring fields that also pass the test above are nowhere near.
            return all.reduce(0) { $0 + $1.c0 } > 0.5 * n && all.reduce(0) { $0 + $1.c1 } < -0.1 * n
        }
    }

    /// A zone's root is nearly always its sample's own root, which gives its place away.
    static func learnRoot(_ b: [UInt8], zones: Int, size: Int, top: Int, links: [Int?], roots: [Int]) -> Int? {
        let used = links.indices.filter { links[$0] != nil }
        guard used.count >= 8, Set(used.map { roots[links[$0]!] }).count >= 4 else { return nil }
        let score = (4..<size).filter { $0 != top }.map { o in (at: o, hits: used.filter { Int(b[zones + $0 * size + o]) == roots[links[$0]!] }.count) }.sorted { $0.hits > $1.hits }
        guard score[0].hits * 10 >= used.count * 7, score[1].hits * 2 < score[0].hits else { return nil }
        return score[0].at
    }
}
