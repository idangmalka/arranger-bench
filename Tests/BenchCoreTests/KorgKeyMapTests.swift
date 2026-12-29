import XCTest
@testable import BenchCore

/// Builds RAM.KMP files from made-up data, in all four layouts.
private struct KMP {
    struct S { var name: String, root = 60, rate = 44100, c: (Int, Int)? = nil }
    struct Z { var sample: Int?, high: Int, root = 60, tune = 0, level = 0 }
    struct M { var name: String, first: Int, count: Int }
    struct D { var name: String, left: Int, right: Int? = nil, family = 255 }
    var s: [S] = [], d: [D] = [], z: [Z] = [], m: [M] = []

    static func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
    static func text(_ t: String, _ n: Int) -> [UInt8] { Array((Array(t.utf8) + [UInt8](repeating: 0, count: n)).prefix(n)) }
    static func id(_ i: Int) -> UInt64 { 0x1122_3344_0000_0000 + UInt64(i) }

    /// `at` is where the wide layout hides the two numbers: no public source says, so the reader has to find them.
    func body(_ version: Int, at: Int = 51, rootAt: Int = 11, filler: UInt8 = 0) -> [UInt8] {
        let wide = version == 8, w = wide ? 4 : 2, none = wide ? 0xFFFF_FFFF : 0xFFFF
        var o = Self.be(0x0103, 2) + [s.count, d.count, z.count, m.count].flatMap { Self.be($0, w) }
        func put(_ r: inout [UInt8], _ at: Int, _ v: [UInt8]) { r.replaceSubrange(at..<at + v.count, with: v) }
        for (i, x) in s.enumerated() {
            let size = [1: 94, 3: 99, 5: 111, 8: 122][version]!, name = [1: 63, 3: 68, 5: 80, 8: 75][version]!, long = wide ? 32 : 16
            var r = [UInt8](repeating: filler, count: size)
            if !wide { put(&r, version == 1 ? 3 : 4, Self.be(0x30 | (x.c == nil ? 0 : 2), 2)) }
            put(&r, wide ? at : version == 1 ? 59 : 60, Self.be(x.c?.0 ?? 0, 2) + Self.be(x.c?.1 ?? 0, 2))
            put(&r, name, Self.text(x.name, long) + Self.be(Int(Self.id(i)), 8) + [0, 0] + Self.be(x.rate, 4) + [UInt8(x.root)])
            o += r
        }
        for (i, x) in d.enumerated() {
            var r = [UInt8](repeating: 0, count: wide ? 126 : version == 1 ? 40 : 48)
            put(&r, wide ? 32 : 0, Self.be(x.left, w) + Self.be(x.right ?? none, w))
            put(&r, wide ? 113 : version == 1 ? 5 : 9, [UInt8(x.family)])
            put(&r, wide ? 0 : version == 1 ? 8 : 12, Self.text(x.name, wide ? 32 : 24)); put(&r, r.count - 8, Self.be(Int(Self.id(1000 + i)), 8))
            o += r
        }
        for x in z {
            var r = [UInt8](repeating: 0, count: wide ? 16 : 20)
            put(&r, 0, Self.be(x.sample ?? none, w))
            if wide { r[10] = UInt8(x.high); r[rootAt] = UInt8(x.root) } else {
                put(&r, 3, [UInt8(x.high), UInt8(x.root), 0] + Self.be(x.tune, 2) + [UInt8(truncatingIfNeeded: x.level)])
            }
            o += r
        }
        for (i, x) in m.enumerated() {
            var r = [UInt8](repeating: 0, count: wide ? 176 : 166), keys = [UInt8](repeating: 255, count: 128), low = 0
            for k in 0..<x.count where x.first + k < z.count { let h = z[x.first + k].high; if low <= h { for key in low...h { keys[key] = UInt8(k) } }; low = h + 1 }
            put(&r, wide ? 0 : 2, Self.text(x.name, wide ? 32 : 24)); put(&r, wide ? 32 : 26, Self.be(x.first, w)); put(&r, wide ? 36 : 28, keys)
            r[wide ? 166 : 156] = UInt8(x.count); put(&r, r.count - 8, Self.be(Int(Self.id(2000 + i)), 8))
            o += r
        }
        return o
    }
    func file(_ version: Int, packed: Bool = false, at: Int = 51, rootAt: Int = 11, filler: UInt8 = 0) -> Data {
        Bank.file([.init(name: "", kind: 5, slot: 0, body: body(version, at: at, rootAt: rootAt, filler: filler), tag: 0x1100_0018 | version << 16 | (packed ? 0x20 : 0))], packed: packed)
    }

    static let small = KMP(s: [S(name: "Oud A2", root: 45), S(name: "Oud E3", root: 52, rate: 48000, c: (31066, -14784)), S(name: "Kick L", c: (-8720, 7958)), S(name: "Kick R")],
                           d: [D(name: "Kick", left: 2, right: 3, family: 0), D(name: "Hit", left: 0)],
                           z: [Z(sample: 0, high: 48, root: 45, tune: -97, level: -99), Z(sample: 1, high: 60, root: 53, tune: 12, level: 5), Z(sample: nil, high: 127), Z(sample: 1, high: 127)],
                           m: [M(name: "Oud", first: 0, count: 3), M(name: "Flat", first: 3, count: 1)])
    /// Enough samples to work out the Pa5X's unknown places from.
    static let big: KMP = {
        var k = KMP()
        for i in 0..<40 {
            k.s.append(S(name: "S\(i)", root: 30 + i, c: i % 2 == 0 ? (18000 + i * 131, -9000 - i * 97) : nil))
            k.z.append(Z(sample: i, high: 30 + i, root: 30 + i + (i % 10 == 0 ? 1 : 0)))
        }
        k.m = [M(name: "All", first: 0, count: 40)]
        return k
    }()
    static let bigPacked = Set((0..<40).filter { $0 % 2 == 0 }.map(id))
}

final class KorgKeyMapTests: XCTestCase {
    func testReadsTheKnownLayouts() throws {
        for (version, layout) in [(1, KorgKeyMap.Layout.pa3x), (3, .pa600), (5, .pa4x)] {
            for packed in [false, true] {
                let k = try KorgKeyMap.read(KMP.small.file(version, packed: packed))
                XCTAssertEqual(k.layout, layout); XCTAssertEqual(k.notes, [])
                XCTAssertEqual(k.samples.map(\.name), ["Oud A2", "Oud E3", "Kick L", "Kick R"]); XCTAssertEqual(k.samples.map(\.id), (0..<4).map(KMP.id))
                XCTAssertEqual(k.samples.map(\.root), [45, 52, 60, 60]); XCTAssertEqual(k.samples.map(\.rate), [44100, 48000, 44100, 44100])
                XCTAssertEqual(k.samples.map(\.compressed), [false, true, true, false])
                typealias C = KorgKeyMap.Coefficients
                let one = C(c0: 31066 / 16384, c1: -14784 / 16384), two = C(c0: -8720 / 16384, c1: 7958 / 16384)
                XCTAssertEqual(k.coefficients, [KMP.id(1): one, KMP.id(2): two])
                XCTAssertEqual(k.multisamples.map(\.name), ["Oud", "Flat"])
                typealias Z = KorgKeyMap.Zone
                let first = Z(sample: 0, low: 0, high: 48, root: 45, tune: -97, level: -99), second = Z(sample: 1, low: 49, high: 60, root: 53, tune: 12, level: 5)
                let silent = Z(sample: nil, low: 61, high: 127, root: 60, tune: 0, level: 0)
                XCTAssertEqual(k.multisamples[0].zones, [first, second, silent])
                XCTAssertEqual(k.multisamples[1].zones.map(\.low), [0])
                XCTAssertEqual(k.drums, [.init(id: KMP.id(1000), name: "Kick", left: 2, right: 3, family: 0), .init(id: KMP.id(1001), name: "Hit", left: 0, right: nil, family: nil)])
            }
        }
    }

    func testReadsWhatIsKnownOfThePa5X() throws {
        let k = try KorgKeyMap.read(KMP.small.file(8))
        XCTAssertEqual(k.layout, .pa5x); XCTAssertEqual(k.samples.map(\.root), [45, 52, 60, 60]); XCTAssertEqual(k.samples.map(\.rate), [44100, 48000, 44100, 44100])
        XCTAssertEqual(k.multisamples[0].zones.map(\.high), [48, 60, 127]); XCTAssertEqual(k.multisamples[0].zones.map(\.sample), [0, 1, nil])
        XCTAssertEqual(k.multisamples[0].zones.map(\.root), [45, 52, 60], "Too few zones to find their own roots, so the samples' are used")
        XCTAssertNil(k.multisamples[0].zones[0].tune); XCTAssertNil(k.multisamples[0].zones[0].level)
        XCTAssertEqual(k.coefficients, [:]); XCTAssertEqual(k.samples.map(\.compressed), [nil, nil, nil, nil]); XCTAssertEqual(k.drums[0].right, 3)
    }

    func testFindsThePa5XNumbersWhereverTheyAre() throws {
        for at in [0, 12, 51, 71] {
            for rootAt in [6, 11, 15] {
                let k = try KorgKeyMap.read(KMP.big.file(8, at: at, rootAt: rootAt), compressed: KMP.bigPacked)
                XCTAssertEqual(k.coefficients.count, 20); XCTAssertEqual(k.coefficients[KMP.id(2)], .init(c0: 18262 / 16384, c1: -9194 / 16384))
                XCTAssertEqual(k.multisamples[0].zones.map(\.root), KMP.big.z.map(\.root))
            }
        }
        // Without the banks, or with the wrong ones, it says nothing instead of guessing.
        XCTAssertEqual(try KorgKeyMap.read(KMP.big.file(8)).coefficients, [:])
        let wrong = try KorgKeyMap.read(KMP.big.file(8), compressed: Set((0..<40).filter { $0 % 3 == 0 }.map(KMP.id)))
        XCTAssertEqual(wrong.coefficients, [:]); XCTAssertTrue(wrong.notes.contains { $0.contains("were not found") })
    }

    /// Unread banks must not cost the numbers of the ones that were read.
    func testAMissingBankDoesNotLoseTheNumbers() throws {
        let ids = (0..<40).map(KMP.id)
        for missing in [Set(0..<10), Set(30..<40), Set(stride(from: 0, to: 40, by: 7)), [5]] {
            let here = Set(ids.indices.filter { !missing.contains($0) }.map { ids[$0] })
            let k = try KorgKeyMap.read(KMP.big.file(8), compressed: KMP.bigPacked.intersection(here), loaded: here)
            XCTAssertEqual(Set(k.coefficients.keys), KMP.bigPacked.intersection(here)); XCTAssertFalse(k.notes.contains { $0.contains("not found") })
            for i in missing { XCTAssertNil(k.samples[i].compressed, "Nobody can say without its bank") }
            // This is what used to happen, and still does without `loaded` when enough compressed samples look plain.
            if missing.count == 10 { XCTAssertEqual(try KorgKeyMap.read(KMP.big.file(8), compressed: KMP.bigPacked.intersection(here)).coefficients, [:]) }
        }
    }

    func testSaysWhyNumbersWereNotFound() throws {
        let ids = Set((0..<40).map(KMP.id)), few = Set([0, 2, 4, 1, 3].map(KMP.id))
        func why(_ d: Data, _ compressed: Set<UInt64>, _ loaded: Set<UInt64>) throws -> String? { try KorgKeyMap.read(d, compressed: compressed, loaded: loaded).notes.first { $0.contains("not found") } }
        let big = KMP.big.file(8)
        XCTAssertNil(try why(big, KMP.bigPacked, ids)); XCTAssertNil(try why(big, [], Set([1, 3, 5].map(KMP.id))), "Nothing here is compressed")
        XCTAssertTrue(try XCTUnwrap(why(big, [], [])).contains("no sample bank"))
        XCTAssertTrue(try XCTUnwrap(why(big, [7], [7, 8])).contains("another set"))
        XCTAssertTrue(try XCTUnwrap(why(big, [7], few.union([7]))).contains("none of the compressed"))
        XCTAssertTrue(try XCTUnwrap(why(big, KMP.bigPacked.intersection(few), few)).contains("only 3 compressed samples are"))
        XCTAssertTrue(try XCTUnwrap(why(big, Set((0..<40).filter { $0 % 3 == 0 }.map(KMP.id)), ids)).contains("no place in the file"))
        // The same numbers twice in each record: either place could be the one.
        var k = KMP.big.body(8, at: 12); for i in 0..<40 { let r = 18 + i * 122; k.replaceSubrange(r + 40..<r + 44, with: k[r + 12..<r + 16]) }
        let twice = Bank.file([.init(name: "", kind: 5, slot: 0, body: k, tag: 0x1108_0018)], packed: false)
        XCTAssertTrue(try XCTUnwrap(why(twice, KMP.bigPacked, ids)).contains("2 places"))
        XCTAssertThrowsError(try KorgKeyMap.read(Bank.file([.init(name: "", kind: 5, slot: 0, body: [1, 2], tag: 0x0700_0418)], packed: false))) { XCTAssertTrue(($0 as? FormatError)?.message.contains("older layout") == true) }
    }

    func testAnUnknownVersionOpensOnlyWhenItFits() throws {
        let body = KMP.small.body(5)
        let k = try KorgKeyMap.read(body, version: 9, compressed: [])
        XCTAssertEqual(k.layout, .pa4x); XCTAssertTrue(k.notes.contains { $0.contains("unknown version") })
        XCTAssertThrowsError(try KorgKeyMap.read(body + [0], version: 5, compressed: []))
        XCTAssertThrowsError(try KorgKeyMap.read(Data("KMP, but not this kind".utf8)))
        XCTAssertThrowsError(try KorgKeyMap.read(Bank.file([.init(name: "", kind: 2, slot: 0, body: [1])]))) { XCTAssertTrue(($0 as? FormatError)?.message.contains("no multisamples") == true) }
    }

    func testBadLinksAreRefused() {
        for version in [1, 3, 5, 8] {
            var k = KMP.small; k.z[0].sample = 4; XCTAssertThrowsError(try KorgKeyMap.read(k.file(version)))
            k = .small; k.m[0].count = 9; XCTAssertThrowsError(try KorgKeyMap.read(k.file(version)))
            k = .small; k.d[0].right = 77; XCTAssertThrowsError(try KorgKeyMap.read(k.file(version)))
        }
    }

    func testDamageNeverTraps() {
        var seed: UInt64 = 9
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for version in [1, 3, 5, 8] {
            for packed in [false, true] {
                let good = KMP.small.file(version, packed: packed)
                for n in stride(from: 0, to: good.count, by: 5) { XCTAssertThrowsError(try KorgKeyMap.read(good.prefix(n))) }
                for _ in 0..<1500 { var d = good; for _ in 0...random(3) { d[random(d.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)] }; _ = try? KorgKeyMap.read(d, compressed: [KMP.id(1)]); _ = try? KorgKeyMap.read(d, compressed: [KMP.id(1)], loaded: [KMP.id(1), KMP.id(2)]) }
            }
        }
    }

    /// Reads real files from a folder, when one is given. Nothing from them is kept in the project.
    func testRealFiles() throws {
        guard let list = ProcessInfo.processInfo.environment["KMP_FILES"] else { return } // Paths of RAM.KMP files, separated by colons.
        for path in list.split(separator: ":") {
            let data = try Data(contentsOf: URL(fileURLWithPath: String(path))), start = Date()
            let k = try KorgKeyMap.read(data)
            let packed = k.samples.filter { $0.compressed == true }
            print("KMP", k.layout, "samples", k.samples.count, "drums", k.drums.count, "multisamples", k.multisamples.count, "zones", k.multisamples.map(\.zones.count).reduce(0, +),
                  "compressed", packed.count, "coefficients", k.coefficients.count, "notes", k.notes, String(format: "%.2f s", -start.timeIntervalSinceNow))
            // The search for the Pa5X's unknown places, tried on layouts where the answer is known.
            let part = try KorgSet.container(data).first { $0.tag >> 24 == 0x11 }!, b = part.packed ? try KorgSet.unpack(part.body, limit: 64 << 20) : part.body
            guard let shape = KorgKeyMap.shapes.first(where: { $0.layout == k.layout }), !shape.wide else { continue }
            let rows = k.samples.indices.map { 10 + $0 * shape.sample }, zones = 10 + k.samples.count * shape.sample + k.drums.count * shape.drum, all = k.multisamples.flatMap(\.zones)
            print("KMP search: coefficients at", KorgKeyMap.learnCoefficients(b, rows: rows, compressed: k.samples.map { $0.compressed! }, before: shape.sampleName), "expected", shape.coefficients!,
                  "| root at", KorgKeyMap.learnRoot(b, zones: zones, size: 20, top: 3, links: all.map(\.sample), roots: k.samples.map(\.root)) ?? -1, "expected 4")
            // With some banks missing: samples lost at random, and in runs of 160 as whole banks go.
            guard packed.count > 100 else { continue }
            for share in [98, 75, 50] {
                for run in [1, 160] {
                    var found = [Int: Int](), old = 0
                    for seed in 0..<10 {
                        var g = UInt64(seed * 1000 + share), here = [Int: Bool]()
                        let keep = rows.indices.filter { i in
                            if let h = here[i / run] { return h }
                            g = g &* 6364136223846793005 &+ 1442695040888963407; let h = Int(g >> 33) % 100 < share; here[i / run] = h; return h
                        }
                        let all = KorgKeyMap.learnCoefficients(b, rows: keep.map { rows[$0] }, compressed: keep.map { k.samples[$0].compressed! }, before: shape.sampleName)
                        found[all.count == 1 ? all[0] : -1, default: 0] += 1
                        let set = Set(keep)
                        if KorgKeyMap.learnCoefficients(b, rows: rows, compressed: rows.indices.map { set.contains($0) && k.samples[$0].compressed! }, before: shape.sampleName) == [60] { old += 1 }
                    }
                    print("KMP search with \(share)% loaded, runs of \(run): place found", found, "of 10 tries; without `loaded` \(old) of 10")
                }
            }
        }
    }
}
