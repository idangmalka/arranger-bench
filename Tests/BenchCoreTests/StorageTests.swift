@testable import BenchCore
import XCTest

/// Pa5X sample banks made up on the spot.
enum FakeBank {
    struct Item { var name = "Hit", lanes = 1, bits = 16, audio: [Int16] = (0..<500).map { Int16($0 % 91 * 40) }, loop = (0, 0), rate = 44_100, cut = false }
    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    static func be32(_ v: Int) -> [UInt8] { be16(v >> 16 & 0xFFFF) + be16(v & 0xFFFF) }
    static func chunk(_ t: Int, _ b: [UInt8]) -> [UInt8] { be32(t) + be32(b.count) + b }
    static func data(_ items: [Item]) -> Data {
        var toc: [UInt8] = [], body: [UInt8] = []
        for (i, x) in items.enumerated() {
            let name = Array((Array(x.name.utf8) + [UInt8](repeating: 0, count: 28)).prefix(28))
            let r = be16(3) + be16(2) + be16(28) + name + be16(0) + be16(3) + [6, 0, UInt8(i)] + be16(4) + be16(8) + be32(7) + be32(i + 1)
            toc += be16(r.count) + r
            let head = [UInt8](repeating: 0, count: 8) + [UInt8(x.lanes), UInt8(x.bits)] + be32(x.rate) + be32(x.audio.count / x.lanes) + [UInt8](repeating: 0, count: 32)
                + be32(x.loop.0) + be32(x.loop.1) + be32(0) + be32(x.loop.1)
            var a = x.audio.flatMap { v -> [UInt8] in let u = UInt16(bitPattern: v); return x.bits == 16 ? [UInt8(u & 255), UInt8(u >> 8)] : [UInt8(u & 255)] }
            if x.cut { a.removeLast(2) }
            body += chunk(0x1202_0010, chunk(8, head) + chunk(0x0100_0008, a))
        }
        return Data(chunk(0x0100_0114, chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + chunk(0x0501_0018, toc) + body + chunk(0xFE00_0018, [0, 0, 0, 0])))
    }
}

/// The same numbers at every run.
private struct Dice: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB; return z ^ z >> 31 }
}

final class BankStorageTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private func write(_ items: [FakeBank.Item], _ name: String = "RAM01.PCM") throws -> URL { let u = dir.appendingPathComponent(name); try FakeBank.data(items).write(to: u); return u }
    private func date(_ u: URL) -> timespec { var s = stat(); stat(u.path, &s); return s.st_mtimespec }
    private func setDate(_ t: timespec, _ u: URL) { XCTAssertEqual(utimensat(AT_FDCWD, u.path, [t, t], 0), 0) }

    func testTwoChannelRecordings() async throws {
        let left = (0..<300).map { Int16($0 * 100) }, right = left.map { -$0 / 2 }
        let d = [FakeBank.Item(name: "Both", lanes: 2, audio: zip(left, right).flatMap { [$0, $1] })], u = try write(d), b = try BankIndex.read(u)
        XCTAssertEqual(b.samples[0].encoding, .stereo16); XCTAssertEqual(b.samples[0].frames, 300)
        let z = try await SampleStore().zone(b.samples[0], in: b), want = [left, right].map { $0.map { Float($0) / 32768 } }
        XCTAssertEqual(z.channels, want); XCTAssertEqual(try KorgPCM.read(Data(contentsOf: u)).zones.map(\.channels), [want])
    }

    func testSlotsCountDamagedRecordingsToo() throws {
        let b = try BankIndex.read(try write([.init(name: "A"), .init(name: "Cut", cut: true), .init(name: "C")]))
        XCTAssertEqual(b.samples.map(\.slot), [0, 2]); XCTAssertEqual(b.samples.map(\.id), [7 << 32 | 1, 7 << 32 | 3]); XCTAssertEqual(b.missing, ["Cut"])
    }

    func testMendedRates() throws {
        let rates = [44_100 ^ 1 << 21, 44_100 ^ 1 << 15, 48_000 ^ 1 << 17, 22_050 ^ 1 << 20, 44_032, 47_872, 44_036, 31_250, 37_500, 96_000]
        let want = [44_100, 44_100, 48_000, 22_050, 44_032, 47_872, 44_036, 31_250, 37_500, 96_000]
        let u = try write(rates.enumerated().map { .init(name: "R\($0)", rate: $1) }), b = try BankIndex.read(u), whole = try KorgPCM.read(Data(contentsOf: u))
        XCTAssertEqual(b.samples.map(\.rate), want); XCTAssertEqual(whole.zones.map(\.sampleRate), want)
        XCTAssertEqual(b.samples.map(\.storedRate), rates.enumerated().map { $0 < 4 ? $1 : nil }); XCTAssertEqual(whole.mendedRates, ["R0", "R1", "R2", "R3"])
        for s in b.samples { XCTAssertNoThrow(try b.decode(s, coefficients: nil, nil)) }
        // Usual sampler rates that must never be taken for damage.
        for r in [8363, 10_000, 11_000, 12_500, 15_625, 16_726, 18_900, 20_000, 22_000, 22_254, 22_255, 25_000, 26_040, 27_778, 28_000, 29_400, 30_000, 31_250, 31_500, 32_768, 33_075, 36_000, 37_800, 40_000, 44_056, 47_952, 50_000, 64_000] {
            XCTAssertEqual(KorgPCM.repairedRate(r), r)
        }
    }

    func testCodesAreRaw() async throws {
        let codes = (0..<700).map { Int16($0 * 37 % 256) }, b = try BankIndex.read(try write([.init(name: "Small", bits: 0x80, audio: codes), .init(name: "Plain")])), store = SampleStore()
        let got = try await store.codes(b.samples[0], in: b); XCTAssertEqual(got, codes.map { UInt8($0) })
        do { _ = try await store.codes(b.samples[1], in: b); XCTFail() } catch { XCTAssertEqual(error as? BankError, .unsupported("Plain")) }
    }

    func testFingerprintsTellAudioApart() async throws {
        let a = FakeBank.Item(name: "A"), other = FakeBank.Item(name: "B", audio: [5, 6, 7, 8])
        let lib = try await BankLibrary.index([try write([a, other]), try write([other, .init(name: "Copy", loop: (20, 90))], "RAM02.PCM")])
        let heard = Heard(), f = try await lib.fingerprints { heard.add($0) }
        XCTAssertEqual(f.count, 4); XCTAssertEqual(heard.all.last, 4); XCTAssertEqual(heard.all, heard.all.sorted())
        func at(_ b: Int, _ s: Int) -> UInt64 { f[SampleRef(bank: b, sample: s)]! }
        XCTAssertEqual(at(0, 0), at(1, 1)); XCTAssertEqual(at(0, 1), at(1, 0)); XCTAssertNotEqual(at(0, 0), at(0, 1))
        _ = try write([.init(name: "New")])
        do { _ = try await lib.fingerprints { _ in }; XCTFail() } catch { XCTAssertEqual(error as? BankError, .changed("RAM01.PCM")) }
    }
    private final class Heard: @unchecked Sendable { private let l = NSLock(); private var a: [Int] = []; func add(_ n: Int) { l.withLock { a.append(n) } }; var all: [Int] { l.withLock { a } } }

    func testTheSavedIndexFollowsTheStickAndNothingElse() async throws {
        let cache = dir.appendingPathComponent("cache"), pcm = dir.appendingPathComponent("PCM"), deep = pcm.appendingPathComponent("Más 100% #1")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let urls = [try write([.init(name: "A"), .init(name: "B", rate: 44_100 ^ 1 << 21)], "PCM/RAM01.PCM"), try write([.init(name: "C", loop: (20, 90))], "PCM/Más 100% #1/RAM 2.PCM")]
        let lib = try await BankLibrary.index(urls)
        XCTAssertEqual(BankIndexCache.load(for: pcm, in: cache), [])
        try BankIndexCache.save(lib.banks, for: pcm, in: cache)
        let known = BankIndexCache.load(for: pcm, in: cache)
        XCTAssertEqual(known.map(\.url.path), urls.map(\.path)); XCTAssertEqual(known.map(\.samples), lib.banks.map(\.samples))
        XCTAssertEqual(BankIndexCache.load(for: deep, in: cache), [], "another folder has a list of its own")

        // Same size and same date but other names, as FAT's coarse clock allows.
        let old = date(urls[0])
        _ = try write([.init(name: "X"), .init(name: "B", rate: 44_100 ^ 1 << 21)], "PCM/RAM01.PCM"); setDate(old, urls[0])
        XCTAssertEqual(try RangedFile(urls[0]).stamp, known[0].stamp)
        // To see that the unchanged one really is taken from the list.
        var marked = known; marked[1].samples[0].name = "From the list"
        let again = try await BankLibrary.index(urls, known: marked)
        XCTAssertEqual(again.banks.map { $0.samples[0].name }, ["X", "From the list"])
        // Another date alone is enough, too.
        setDate(timespec(tv_sec: old.tv_sec - 10, tv_nsec: 0), urls[1])
        let third = try await BankLibrary.index(urls, known: marked)
        XCTAssertEqual(third.banks[1].samples[0].name, "C")

        // Another loop is not in the table of contents, so the old entry is still taken. Once a recording was refused for it, it no longer is.
        let when = date(urls[1]), before = try await BankLibrary.index([urls[1]])
        try BankIndexCache.save(before.banks, for: pcm, in: cache)
        _ = try write([.init(name: "C", loop: (30, 200))], "PCM/Más 100% #1/RAM 2.PCM"); setDate(when, urls[1])
        let stale = try await BankLibrary.index([urls[1]], known: BankIndexCache.load(for: pcm, in: cache)).banks[0]
        XCTAssertEqual(stale.samples[0].loopStart, 20)
        do { _ = try await SampleStore().zone(stale.samples[0], in: stale); XCTFail() } catch { XCTAssertEqual(error as? BankError, .changed("RAM 2.PCM")) }
        let fresh = try await BankLibrary.index([urls[1]], known: BankIndexCache.load(for: pcm, in: cache)).banks[0], sound = try await SampleStore().zone(fresh.samples[0], in: fresh)
        XCTAssertEqual(sound.loop?.start, 30)
        try BankIndexCache.save(lib.banks, for: pcm, in: cache)

        // Damaged and foreign files are no trouble.
        let file = BankIndexCache.file(pcm, cache), good = try Data(contentsOf: file)
        for n in [0, 10, good.count / 2, good.count - 1] { try good.prefix(n).write(to: file); XCTAssertEqual(BankIndexCache.load(for: pcm, in: cache), []) }
    }

    /// The owner's folder. Prints numbers only.
    func testRealBanks() async throws {
        guard let folder = ProcessInfo.processInfo.environment["BENCH_BANKS"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("needs BENCH_BANKS") }
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }.sorted { $0.path < $1.path }
        var t = Date()
        func lap(_ what: String) { print("REAL", what, String(format: "%.3f s", Date().timeIntervalSince(t))); t = Date() }
        let lib = try await BankLibrary.index(urls); lap("index")
        let all = lib.refs.map { lib[$0] }, kinds = Dictionary(grouping: all, by: \.encoding).mapValues(\.count)
        print("REAL banks \(lib.banks.count) failed \(lib.failures.count) entries \(lib.count) rejected \(lib.banks.reduce(0) { $0 + $1.missing.count }) mended \(all.filter { $0.storedRate != nil }.count)", kinds)
        t = Date()
        try BankIndexCache.save(lib.banks, for: folder, in: dir); lap("save index")
        let known = BankIndexCache.load(for: folder, in: dir); lap("load index")
        let again = try await BankLibrary.index(urls, known: known); lap("check index")
        XCTAssertEqual(again.banks.map(\.samples), lib.banks.map(\.samples))
        let f = try await lib.fingerprints { _ in }; lap("fingerprints")
        XCTAssertEqual(f.count, lib.count)
        // Audio that is there twice, bit for bit, is very likely clean.
        let plain = lib.refs.filter { lib[$0].encoding == .pcm16Little }, twice = Dictionary(grouping: plain) { f[$0]! }.filter { $1.count > 1 }.keys
        t = Date()
        let flagged = try await withThrowingTaskGroup(of: [SampleRef].self) { g in
            for b in lib.banks.indices { g.addTask { try plain.filter { $0.bank == b }.filter { SampleDamage.suspiciousFrames(try lib.banks[b].decode(lib[$0], coefficients: nil, nil)[0]) >= SampleDamage.limit } } }
            return try await g.reduce(into: []) { $0 += $1 }
        }
        lap("damage"); let clean = Set(twice)
        print("REAL damage flagged \(flagged.count) of \(plain.count), among exact twins \(flagged.filter { clean.contains(f[$0]!) }.count) of \(plain.filter { clean.contains(f[$0]!) }.count)")
    }
}

final class LoopEndTests: XCTestCase {
    /// A sound whose loop, `start..<end`, was made seamless with a crossfade, with something else after it. It has overtones
    /// above 300 Hz: in a pure deep bass one frame more or less makes no difference that could be measured, or heard.
    private func looped(_ start: Int, _ end: Int, _ tail: Int, _ g: inout Dice) -> [Float] {
        let hz = (0..<4).map { Double.random(in: $0 == 0 ? 0.05...0.3 : 0.002...0.3, using: &g) }, noise = Float.random(in: 0...0.05, using: &g)
        var x = (0..<(end + tail)).map { i in hz.reduce(Float(0)) { $0 + Float(sin(Double(i) * $1)) } * 0.2 + Float.random(in: -1...1, using: &g) * noise }
        // Short loops are cut from a steady tone, so each round is the same.
        if end - start < 400 { for i in 0..<start { x[i] = x[end - 1 - (start - 1 - i) % (end - start)] } }
        // The end leads into what comes before the start, as a crossfade leaves it.
        let n = min(start, 400, (end - start) / 2)
        for i in 1...n { let t = Float(i - 1) / Float(n); x[end - i] = x[end - i] * t + x[start - i] * (1 - t) }
        return x.map { ($0 * 32767).rounded() / 32768 }
    }

    func testFindsAllThreeForms() {
        var g = Dice(s: 1), right = [0, 0, 0]
        for round in 0..<1000 {
            let start = Int.random(in: 40...5000, using: &g), end = start + Int.random(in: 60...9000, using: &g)
            for form in 0..<3 {
                // The third form repeats the loop's first two frames and calls the whole length the end.
                var sides = (0..<(round % 2 + 1)).map { _ in looped(start, end, form == 2 ? 0 : [0, 1, 2, 700][round % 4], &g) }
                if form == 2 { sides = sides.map { $0 + $0[start..<(start + 2)] } }
                let l = LoopEnd.best(start: start, storedEnd: [end, end - 1, end + 2][form], channels: sides)
                if l == SampleLoop(start: start, end: end) { right[form] += 1 }
            }
        }
        XCTAssertEqual(right, [1000, 1000, 1000])
    }

    func testOddCases() {
        let quiet = [[Float](repeating: 0, count: 1000)]
        XCTAssertNil(LoopEnd.best(start: 0, storedEnd: 999, channels: quiet)); XCTAssertNil(LoopEnd.best(start: 500, storedEnd: 1003, channels: quiet))
        XCTAssertNil(LoopEnd.best(start: 500, storedEnd: 400, channels: quiet)); XCTAssertNil(LoopEnd.best(start: 5, storedEnd: 9, channels: []))
        // Nothing to judge by: the end is the last frame.
        XCTAssertEqual(LoopEnd.best(start: 500, storedEnd: 900, channels: quiet), SampleLoop(start: 500, end: 901))
        XCTAssertEqual(LoopEnd.best(start: 2, storedEnd: 1000, channels: quiet), SampleLoop(start: 2, end: 1000))
        XCTAssertEqual(LoopEnd.best(start: 500, storedEnd: 1002, channels: quiet), SampleLoop(start: 500, end: 1000))
        for s in -2...12 { for e in -2...14 { if let l = LoopEnd.best(start: s, storedEnd: e, channels: [[Float]](repeating: [1, 0, 1, 0, 1, 0, 1, 0, 1, 1], count: 2)) { XCTAssertTrue(l.start > 0 && l.length > 1 && l.end <= 10) } } }
    }

    func testBothSidesShareOneLoop() throws {
        var g = Dice(s: 5)
        for _ in 0..<40 {
            let left = looped(900, 4000, 1, &g), right = looped(900, 4000, 1, &g).map { $0 * 0.01 }
            func item(_ n: String, _ x: [Float]) -> FakeBank.Item { .init(name: n, audio: x.map { Int16($0 * 32768) }, loop: (900, 4000)) }
            let j = KorgPCM.joinStereo(try KorgPCM.read(FakeBank.data([item("Pad L", left), item("Pad R", right)])).zones)
            XCTAssertEqual(j.count, 1); XCTAssertEqual(j[0].loop, SampleLoop(start: 900, end: 4000))
        }
    }
}

final class SampleDamageTests: XCTestCase {
    /// Plucked, sustained, bright, noisy, stepped, clipped and pulsed sounds, as 16-bit audio.
    private func clean(_ i: Int, _ g: inout Dice) -> [Float] {
        let n = Int.random(in: 20_000...60_000, using: &g), f = Double.random(in: 0.005...0.12, using: &g), level = Double.random(in: 0.05...0.9, using: &g)
        let decay = i % 3 == 0 ? 0 : Double.random(in: 0...0.0002, using: &g), noise = i % 4 == 0 ? 0 : Double.random(in: 0...0.003, using: &g), kind = i % 7
        let drive = Double.random(in: 1.02...3, using: &g), period = Int.random(in: 40...400, using: &g)
        return (0..<n).map { k in
            let t = Double(k) * f, x: Double
            switch kind {
            case 0: x = sin(t)
            case 1: x = sin(t + 2 * sin(t * 1.5))                                             // FM
            case 2: x = (1...6).reduce(0) { $0 + sin(t * Double($1)) / Double($1) } / 2       // saw without its top
            case 3: x = tanh(4 * sin(t))                                                      // soft square
            case 4: x = (sin(t) + sin(t * 1.007) + sin(t * 2.76)) / 3                         // bell
            case 5: x = clamp(drive * (sin(t) + 0.3 * sin(2 * t + 1)) / 1.2, -1, 1)           // clipped
            default: x = 0.3 * sin(t / 4) + (k % period == 0 ? 0.6 : 0)                       // pulses of one frame
            }
            return Float((x * level * exp(-decay * Double(k)) + Double.random(in: -noise...noise, using: &g)) * 32767).rounded() / 32768
        }
    }
    func testFindsFlippedBitsAndLeavesCleanSoundAlone() {
        var g = Dice(s: 11), alarms = 0, found = 0
        let rounds = 700
        for i in 0..<rounds {
            let x = clean(i, &g)
            alarms += SampleDamage.suspiciousFrames(x) >= SampleDamage.limit ? 1 : 0
            var y = x
            for _ in 0..<60 { let k = Int.random(in: 0..<y.count, using: &g); y[k] = Float(Int16(y[k] * 32768) ^ Int16(bitPattern: 1 << UInt16.random(in: 0..<16, using: &g))) / 32768 }
            found += SampleDamage.suspiciousFrames(y) >= SampleDamage.limit ? 1 : 0
        }
        print("DAMAGE clean flagged \(alarms) of \(rounds), 60 flips found \(found) of \(rounds)")
        XCTAssertLessThan(alarms * 100, rounds); XCTAssertGreaterThanOrEqual(found * 100, rounds * 95)
    }
    func testClippedTopsAndPulsesAreNotDamage() {
        func sound(_ f: (Int) -> Double) -> Int { SampleDamage.suspiciousFrames((0..<30_000).map { Float((clamp(f($0), -1, 0.99997) * 32767).rounded()) / 32768 }) }
        for drive in [0.8, 1.02, 1.05, 1.1, 1.5, 3] {
            for i in 0..<30 {
                let w = 40 * pow(2, Double(i) / 4.5) * 2 * .pi / 44_100
                XCTAssertLessThan(sound { drive * sin(Double($0) * w) }, SampleDamage.limit, "gain \(drive), sound \(i)")
                XCTAssertLessThan(sound { drive * (sin(Double($0) * w) + 0.3 * sin(2 * Double($0) * w + 1)) / 1.2 }, SampleDamage.limit, "two tones, gain \(drive), sound \(i)")
                // Clipped first and made quieter or tilted afterwards.
                XCTAssertLessThan(sound { 0.6 * clamp(drive * sin(Double($0) * w), -1, 1) + 0.1 * sin(Double($0) * w / 7) }, SampleDamage.limit, "quieter, gain \(drive), sound \(i)")
            }
        }
        for p in [37, 100, 101, 128, 300] {
            XCTAssertLessThan(sound { $0 % p == 0 ? 0.5 : 0 }, SampleDamage.limit); XCTAssertLessThan(sound { $0 % p == 0 ? 0.5 : $0 % p == p / 3 ? -0.25 : 0 }, SampleDamage.limit)
            XCTAssertLessThan(sound { $0 % p < p / 2 ? 0.5 : -0.5 }, SampleDamage.limit); XCTAssertLessThan(sound { Double($0 % p) / Double(p) - 0.5 }, SampleDamage.limit)
        }
    }
    func testOddInput() {
        for n in [0, 1, 36, 37, 40] { XCTAssertEqual(SampleDamage.suspiciousFrames([Float](repeating: 0.3, count: n)), 0) }
        _ = SampleDamage.suspiciousFrames((0..<500).map { [Float.nan, .infinity, -.infinity, 9, -1][$0 % 5] })
    }
}

final class ProjectStorageTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("project-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private var file: URL { dir.appendingPathComponent("p.abench") }
    private func zone(_ n: String, _ frames: Int = 3000, exact: Bool = true, sides: Int = 1) -> Zone {
        Zone(name: n, sampleRate: 44_100, channels: (0..<sides).map { c in (0..<frames).map { i in let v = Float(sin(Double(i + c) * 0.05)) * 0.4; return exact ? (v * 32768).rounded() / 32768 : v } })
    }
    private func project(_ z: [Zone], _ n: String = "x") -> Project { Project(banks: [Multisample(name: n, zones: z)], style: .template(), model: .pa5x) }
    private func audio(_ u: URL? = nil) throws -> [String: UInt64] {
        let f = (u ?? file).appendingPathComponent("Audio").path
        return try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: f).map { var s = stat(); stat(f + "/" + $0, &s); return ($0, s.st_ino) })
    }

    func testEachContentIsStoredOnceInTheSmallestExactForm() throws {
        let extremes = Zone(name: "e", sampleRate: 48_000, channels: [[-1, 32767 / 32768, 0, 1 / 32768]]), loud = Zone(name: "l", sampleRate: 48_000, channels: [[1, -1.5]])
        let minus = Zone(name: "m", sampleRate: 48_000, channels: [[-0.0, 0.5]]), split = Zone(name: "s", sampleRate: 48_000, channels: [[-1, 32767 / 32768], [0, 1 / 32768]])
        var p = project([zone("a"), zone("copy"), zone("both", sides: 2), zone("fine", exact: false), extremes, loud, minus, split])
        p.banks.append(p.banks[0])
        try p.save(to: file)
        let names = try audio().keys
        XCTAssertEqual(names.filter { $0.hasSuffix(".s16") }.count, 4); XCTAssertEqual(names.filter { $0.hasSuffix(".f32") }.count, 3)
        let r = try Project.open(file)
        XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.project.banks[0], p.banks[0]); XCTAssertEqual(r.project.banks[1].zones.map(\.channels), p.banks[0].zones.map(\.channels))
        XCTAssertEqual(r.project.banks[0].zones[6].channels[0][0].bitPattern, (-0.0 as Float).bitPattern)
        try r.project.save(to: file); XCTAssertEqual(Set(try audio().keys), Set(names))
    }

    func testASaveWritesOnlyWhatIsNewAndRemovesWhatIsNot() throws {
        var p = project([zone("a"), zone("b", 4000)])
        var id = try p.save(to: file); let first = try audio()
        try Data("mine".utf8).write(to: file.appendingPathComponent("Audio/notes.txt"))
        try Data("half".utf8).write(to: file.appendingPathComponent("Audio/\(String(repeating: "a", count: 32)).s16.new"))
        p.banks[0].zones[0].name = "renamed"; id = try p.save(to: file, expecting: .known(id))
        XCTAssertEqual(try audio().filter { $0.key != "notes.txt" }, first)
        p.banks[0].zones[0].channels[0][5] = 0.25; id = try p.save(to: file, expecting: .known(id))
        let now = try audio()
        XCTAssertEqual(now.count, 3); XCTAssertNotNil(now["notes.txt"]); XCTAssertEqual(now.values.filter(Set(first.values).contains).count, 1)
        XCTAssertEqual(try Project.open(file).project, p)
        // A file of the right name but the wrong length is written again.
        let hurt = file.appendingPathComponent("Audio/" + now.keys.first { $0 != "notes.txt" }!)
        try Data([1]).write(to: hurt); try p.save(to: file, expecting: .known(id))
        XCTAssertEqual(try Project.open(file).warnings, []); XCTAssertEqual(try Project.open(file).project, p)
    }

    func testDamagedAudioOfTheRightLengthIsWrittenAgain() throws {
        let p = project([zone("a"), zone("fine", exact: false)]); var id = try p.save(to: file); let names = try audio().keys.sorted()
        struct No: Error {}
        for name in names {
            let u = file.appendingPathComponent("Audio/" + name), good = try Data(contentsOf: u)
            try Data(count: good.count).write(to: u)
            XCTAssertEqual(try Project.open(file).warnings.count, 1)
            // A save that fails must not take the file away.
            XCTAssertThrowsError(try p.save(to: file, expecting: .known(id)) { _ in throw No() })
            XCTAssertEqual(try audio().keys.sorted(), names)
            // Hurt in place this time, and saved from memory: the good audio must win.
            let h = try FileHandle(forUpdating: u); try h.seek(toOffset: 100); try h.write(contentsOf: Data([1, 2, 3])); try h.close()
            id = try p.save(to: file, expecting: .known(id)); XCTAssertEqual(try Data(contentsOf: u), good)
            XCTAssertEqual(try Project.open(file).warnings, []); XCTAssertEqual(try Project.open(file).project, p)
        }
    }

    /// Power loss cannot be tried here, but the order of the steps can.
    func testTheDiskIsFlushedBeforeEachStepThatCounts() throws {
        var p = project([zone("a")]); try p.save(to: file); let old = Set(try audio().keys), json = file.appendingPathComponent("project.json"), was = try Data(contentsOf: json)
        p.banks[0].zones = [zone("b", 5000)]
        var steps: [String] = []; struct No: Error {}
        XCTAssertThrowsError(try p.save(to: file, expecting: .any, flush: { _ in throw No() }) { _ in XCTFail("not before the flush") })
        XCTAssertEqual(Set(try audio().keys), old); XCTAssertEqual(try Data(contentsOf: json), was)
        try p.save(to: file, expecting: .any, flush: { u in
            steps.append(u.lastPathComponent)
            XCTAssertEqual(try self.audio().count, 2); XCTAssertEqual(try Data(contentsOf: json) == was, steps.count == 1)
            // The disk went away after the swap: the save counts, but the old audio must stay.
            if steps.count == 3 { throw No() }
        }) { steps.append("swap"); try $0() }
        XCTAssertEqual(steps, ["project.json.new", "swap", "project.json"])
        XCTAssertEqual(try audio().count, 2); XCTAssertEqual(try Project.open(file).project, p)
        try p.save(to: file); XCTAssertEqual(try audio().count, 1)
    }

    /// Writes a project the way versions before this one did.
    private func writeOld(_ p: Project, _ u: URL, mark: UUID? = nil) throws {
        try? FileManager.default.removeItem(at: u)
        try FileManager.default.createDirectory(at: u.appendingPathComponent("Audio"), withIntermediateDirectories: true)
        var p = p; p.version = 1
        var top: [String: Any] = ["project": try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)), "audio": Dictionary(uniqueKeysWithValues: p.banks[0].zones.map { ($0.id.uuidString, ["channels": $0.channels.count, "frames": $0.frames]) })]
        if let mark { top["saved"] = mark.uuidString }
        for z in p.banks[0].zones { try z.channels.reduce(into: Data()) { d, c in c.withUnsafeBytes { d.append(contentsOf: $0) } }.write(to: u.appendingPathComponent("Audio/\(z.id.uuidString).f32")) }
        try JSONSerialization.data(withJSONObject: top, options: .prettyPrinted).write(to: u.appendingPathComponent("project.json"))
    }
    func testOldProjectsOpenAndMoveOver() throws {
        let p = project([zone("a"), zone("fine", exact: false, sides: 2)]), mark = UUID()
        try writeOld(p, file, mark: mark)
        let r = try Project.open(file)
        XCTAssertEqual(r.project, p); XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.id, mark)
        try r.project.save(to: file, expecting: .known(mark))
        XCTAssertEqual(try Project.open(file).project, p); XCTAssertEqual(Set(try audio().keys.map { $0.count }), [36]); XCTAssertEqual(try audio().count, 2)
        // The mark is found wherever it stands.
        XCTAssertThrowsError(try p.save(to: file, expecting: .known(mark))) { XCTAssertTrue($0 is Project.ChangedOnDisk) }
    }

    func testAProjectWithoutAMarkIsWatchedToo() throws {
        let p = project([zone("a")], "first"), q = project([zone("a")], "second")
        try writeOld(p, file)
        let a = try Project.open(file), b = try Project.open(file)
        XCTAssertNotNil(a.id); XCTAssertEqual(a.id, b.id)
        // Another copy of an old version saved it, without leaving a mark.
        try writeOld(q, file)
        XCTAssertThrowsError(try a.project.save(to: file, expecting: a.id)) { XCTAssertTrue($0 is Project.ChangedOnDisk) }
        XCTAssertNoThrow(try q.save(to: file, expecting: .unmarked))
        XCTAssertThrowsError(try q.save(to: file, expecting: .unmarked), "it carries a mark now") { XCTAssertTrue($0 is Project.ChangedOnDisk) }
        // Two new copies that opened the same old file.
        try writeOld(p, file)
        var c = try Project.open(file); let d = try Project.open(file)
        c.project.banks[0].name = "C"; try c.project.save(to: file, expecting: c.id)
        XCTAssertThrowsError(try d.project.save(to: file, expecting: d.id)); XCTAssertEqual(try Project.open(file).project.banks[0].name, "C")
        // A deleted project can be saved again, and a damaged one is not replaced without asking.
        try Data("{".utf8).write(to: file.appendingPathComponent("project.json")); XCTAssertThrowsError(try p.save(to: file, expecting: c.id))
        try FileManager.default.removeItem(at: file); XCTAssertNoThrow(try p.save(to: file, expecting: c.id))
    }

    func testAFailedSaveChangesNothing() throws {
        var p = project([zone("a")]); try p.save(to: file); let before = try audio()
        p.banks[0].zones.append(zone("b", 5000)); struct No: Error {}
        XCTAssertThrowsError(try p.save(to: file, expecting: .any) { _ in throw No() })
        XCTAssertEqual(try audio(), before); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.path).sorted(), ["Audio", "project.json"])
        // The old audio must still be there at the moment the new project.json takes over, and after a failure.
        p.banks[0].zones = [zone("c", 6000)]
        XCTAssertThrowsError(try p.save(to: file, expecting: .any) { _ in XCTAssertTrue(Set(try self.audio().keys).isSuperset(of: before.keys)); throw No() })
        XCTAssertEqual(try audio(), before); XCTAssertEqual(try Project.open(file).warnings, []); XCTAssertEqual(try Project.open(file).project.banks[0].zones.map(\.name), ["a"])
        let other = dir.appendingPathComponent("q.abench")
        XCTAssertThrowsError(try p.save(to: other, expecting: .any) { _ in throw No() }); XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }

    func testAudioThatChangedOnDiskIsNoticed() throws {
        let p = project([zone("a"), zone("b", 4000)]); try p.save(to: file)
        let u = file.appendingPathComponent("Audio/" + (try audio().keys.sorted()[0])); var d = try Data(contentsOf: u); d[1001] ^= 0x20; try d.write(to: u)
        let r = try Project.open(file); XCTAssertEqual(r.warnings.count, 1); XCTAssertEqual(r.project.banks[0].zones.count, 2)
        try r.project.save(to: file); XCTAssertEqual(try Project.open(file).warnings, []); XCTAssertEqual(try Project.open(file).project, r.project)
    }

    func testNamesCannotLeadOutOfTheFolder() throws {
        let p = project([zone("a")]); try p.save(to: file)
        let name = try audio().keys.first!, j = file.appendingPathComponent("project.json"), t = try String(contentsOf: j, encoding: .utf8)
        try FileManager.default.copyItem(at: file.appendingPathComponent("Audio/" + name), to: dir.appendingPathComponent("out.s16"))
        for bad in ["../../out.s16", "..", "", "/etc/hosts"] {
            try t.replacingOccurrences(of: "\"\(name)\"", with: "\"\(bad.replacingOccurrences(of: "/", with: "\\/"))\"").write(to: j, atomically: true, encoding: .utf8)
            XCTAssertEqual(try Project.open(file).warnings.count, 1, bad)
        }
    }

    func testManySaversAtOnceLeaveAWholeProject() throws {
        try project([zone("a")]).save(to: file)
        let zones = (0..<12).map { zone("z\($0)", 3000 + $0) }, u = file, make = project
        DispatchQueue.concurrentPerform(iterations: 40) { i in
            if i % 4 == 3 { XCTAssertEqual((try? Project.open(u))?.warnings, []) } else { XCTAssertNotNil(try? make(Array(zones[(i % 8)..<(i % 8 + 4)]), "n\(i)").save(to: u)) }
        }
        let r = try Project.open(file); XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.project.banks[0].zones.count, 4); XCTAssertEqual(try audio().count, 4)
    }

    /// Saves for ever, for the test below to kill.
    func testHelperSavesUntilKilled() throws {
        guard let to = ProcessInfo.processInfo.environment["BENCH_KILL_ME"] else { throw XCTSkip("only for testKillingASaveKeepsAProject") }
        let u = URL(fileURLWithPath: to)
        // Two sets of recordings in turn, made beforehand, so that it is busy saving nearly all the time.
        let turns = [20, 0].map { n in (0..<10).map { zone("s\($0)", 60_000 + n + $0) } }
        for i in 1... { try project(turns[i % 2], "save \(i)").save(to: u) }
    }
    func testKillingASaveKeepsAProject() throws {
        try project((0..<10).map { zone("s\($0)", 60_000 + $0) }, "save 0").save(to: file)
        var g = Dice(s: 3), names = Set<String>(), leftovers = 0, json = file.appendingPathComponent("project.json")
        let rounds = Int(ProcessInfo.processInfo.environment["BENCH_KILLS"] ?? "") ?? 12
        var kills = 0
        // Only kills that fall into a save prove anything, so go on until there were a few.
        while kills < rounds || leftovers < 3 && kills < 60 {
            kills += 1
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            // xcrun turns into xctest, so the kill reaches the one that saves.
            p.arguments = ["xctest", "-XCTest", "BenchCoreTests.ProjectStorageTests/testHelperSavesUntilKilled", Bundle(for: Self.self).bundlePath]
            p.environment = ProcessInfo.processInfo.environment.merging(["BENCH_KILL_ME": file.path]) { $1 }
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            let was = try Data(contentsOf: json), start = Date()
            try p.run()
            while (try? Data(contentsOf: json)) == was, Date().timeIntervalSince(start) < 20 { usleep(2000) }
            usleep(UInt32.random(in: 0...60_000, using: &g))
            kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
            let r = try Project.open(file)
            XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.project.banks[0].zones.count, 10); names.insert(r.project.banks[0].name)
            if try audio().count > 10 || FileManager.default.contentsOfDirectory(atPath: file.path).count > 2 { leftovers += 1 }
        }
        print("KILLED \(kills) times, \(leftovers) of them during a save")
        XCTAssertGreaterThanOrEqual(leftovers, 3)
        XCTAssertGreaterThan(names.count, 1)
        try project([zone("a")]).save(to: file)
        XCTAssertEqual(try audio().count, 1); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.path).count, 2)
    }

    /// 1 GB of audio in memory. Slow in a debug build, so only on request.
    func testRenamingInALargeProject() throws {
        guard ProcessInfo.processInfo.environment["BENCH_LARGE"] != nil else { throw XCTSkip("needs BENCH_LARGE") }
        func written() -> UInt64 { var r = rusage_info_v4(); _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }; return r.ri_diskio_byteswritten }
        for (count, exact) in [(8700, true), (1000, true), (1000, false)] {
            let base = zone("s", 268_435_456 / count, exact: exact).channels[0]
            var p = project((0..<count).map { i in var z = Zone(name: "Sample \(i)", sampleRate: 44_100, channels: [base]); z.channels[0][i] = 0.5; return z })
            var t = Date(), id = try p.save(to: file), first = Date().timeIntervalSince(t)
            for i in 0..<3 {
                p.banks[0].zones[i].name = "renamed"
                let w = written(), k = Set(try audio().values); t = Date()
                id = try p.save(to: file, expecting: .known(id))
                let s = Date().timeIntervalSince(t)
                XCTAssertEqual(Set(try audio().values), k)
                print(String(format: "LARGE %d samples, 16-bit %d: first save %.2f s, rename %.3f s, wrote %.2f MB, project.json %.2f MB", count, exact ? 1 : 0, first, s, Double(written() - w) / 1e6,
                             Double(try Data(contentsOf: file.appendingPathComponent("project.json")).count) / 1e6)); first = 0
            }
            t = Date(); XCTAssertEqual(try Project.open(file).project, p); print("LARGE open and compare", Date().timeIntervalSince(t))
            try FileManager.default.removeItem(at: file)
        }
    }
}

final class WaveLoopTests: XCTestCase {
    private func wav(_ x: [Float], loop: (Int, Int), type: Int) throws -> URL {
        var z = Zone(name: "w", sampleRate: 44_100, channels: [x]); z.loop = SampleLoop(start: loop.0, end: loop.1 + 1)
        var d = AudioFiles.wav(z)
        let at = d.range(of: Data("smpl".utf8))!.lowerBound + 8 + 36 + 4
        d[at] = UInt8(type)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("w-\(UUID().uuidString).wav"); try d.write(to: u); return u
    }
    func testAlternatingLoopsAreUnrolled() throws {
        let x = (0..<2000).map { ((Float(sin(Double($0) * 0.013)) + Float($0) / 4000) * 16000).rounded() / 32768 }
        let u = try wav(x, loop: (700, 1500), type: 1), z = try AudioFiles.read(u); try FileManager.default.removeItem(at: u)
        XCTAssertEqual(z.loop, SampleLoop(start: 700, end: 700 + 2 * 800)); XCTAssertEqual(z.frames, 2300)
        // Played for a while, it is the wave going forth and back.
        for i in 0..<9000 {
            let k = i < 700 ? i : 700 + (i - 700) % 1600, phase = max(0, i - 700) % 1600, want = i < 700 ? x[i] : x[700 + (phase <= 800 ? phase : 1600 - phase)]
            XCTAssertEqual(z.channels[0][k], want)
        }
        for (l, type) in [((700, 1500), 0), ((700, 701), 1)] {
            let u = try wav(x, loop: l, type: type), z = try AudioFiles.read(u); try FileManager.default.removeItem(at: u)
            XCTAssertEqual(z.loop, SampleLoop(start: l.0, end: l.1 + 1)); XCTAssertEqual(z.frames, 2000)
        }
    }
    func testAlternatingAIFF() throws {
        var w = ByteWriter()
        w.beChunk("COMM") { $0.be16(1); $0.be32(100); $0.be16(16); $0.data.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]) }
        w.beChunk("MARK") { $0.be16(2); for (n, p) in [(1, 20), (2, 60)] { $0.be16(n); $0.be32(p); $0.u8(1); $0.tag("a   "); $0.data.removeLast(3) } }
        w.beChunk("INST") { $0.data.append(contentsOf: [62, 5, 0, 127, 1, 127]); $0.be16(0); $0.be16(2); $0.be16(1); $0.be16(2); $0.be16(0); $0.be16(0); $0.be16(0) }
        w.beChunk("SSND") { $0.be32(0); $0.be32(0); for i in 0..<100 { $0.be16(i * 100) } }
        var f = ByteWriter(); f.tag("FORM"); f.be32(w.data.count + 4); f.tag("AIFF"); f.data.append(w.data)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("a-\(UUID().uuidString).aiff"); try f.data.write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        let z = try AudioFiles.read(u)
        XCTAssertEqual(z.root, 62); XCTAssertEqual(z.tune, 5); XCTAssertEqual(z.loop, SampleLoop(start: 20, end: 98)); XCTAssertEqual(z.channels[0][60], x(58)); XCTAssertEqual(z.channels[0][97], x(21))
        func x(_ i: Int) -> Float { Float(i * 100) / 32768 }
    }
}
