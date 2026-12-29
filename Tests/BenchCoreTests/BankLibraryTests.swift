import XCTest
@testable import BenchCore

/// Everything here is made up on the spot. No keyboard data is needed.
final class BankLibraryTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("banks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private struct S { var name = "Hit", lanes = 1, bits = 16, frames = 500, loop = (0, 499), rate = 44100 }
    private static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    private static func be32(_ v: Int) -> [UInt8] { be16(v >> 16 & 0xFFFF) + be16(v & 0xFFFF) }
    private static func chunk(_ t: Int, _ b: [UInt8]) -> [UInt8] { be32(t) + be32(b.count) + b }

    private func bank(_ s: [S], old: Bool = false, seed: Int = 0) -> Data {
        var toc: [UInt8] = [], body: [UInt8] = []
        for (i, x) in s.enumerated() {
            let name = Array((Array(x.name.utf8) + [UInt8](repeating: 0, count: 28)).prefix(28))
            let r = Self.be16(3) + Self.be16(2) + Self.be16(28) + name + Self.be16(0) + Self.be16(3) + [6, 0, UInt8(i)] + Self.be16(4) + Self.be16(8) + Self.be32(seed) + Self.be32(i + 1)
            toc += Self.be16(r.count) + r
            let head = [UInt8](repeating: 0, count: 8) + [UInt8(x.lanes), UInt8(x.bits)] + Self.be32(x.rate) + Self.be32(x.frames) + [UInt8](repeating: 0, count: 32)
                + Self.be32(x.loop.0) + Self.be32(x.loop.1) + [UInt8](repeating: 0, count: 8)
            let audio = (0..<x.frames * x.lanes * (x.bits == 16 ? 2 : 1)).map { UInt8(truncatingIfNeeded: ($0 + seed) &* 37 >> 2 ^ i) }
            body += old ? Self.chunk(0x1200_0018, head + audio) : Self.chunk(0x1202_0010, Self.chunk(8, head) + Self.chunk(0x0100_0008, audio))
        }
        let inner = Self.chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + Self.chunk(0x0501_0018, toc) + body + Self.chunk(0xFE00_0018, [0, 0, 0, 0])
        return Data(Self.chunk(0x0100_0114, inner))
    }
    private func write(_ d: Data, _ name: String = "RAM01.PCM") throws -> URL { let u = dir.appendingPathComponent(name); try d.write(to: u); return u }

    func testGivesTheSameAsReadingTheWholeBank() async throws {
        for old in [false, true] {
            // One recording is far larger than the block read at the front, so later headers need reads of their own.
            let d = bank([S(), S(name: "Long", frames: 90_000), S(name: "Loop", loop: (20, 300)), S(name: "Full", loop: (20, 500)), S(name: "")], old: old)
            let u = try write(d), index = try BankIndex.read(u), whole = try KorgPCM.read(d), store = SampleStore()
            XCTAssertEqual(index.samples.count, 5); XCTAssertEqual(index.missing, [])
            XCTAssertEqual(try BankIndex.names(u), ["Hit", "Long", "Loop", "Full", "Sample 5"])
            for (s, z) in zip(index.samples, whole.zones) {
                let n = try await store.zone(s, in: index)
                XCTAssertEqual(n.channels, z.channels); XCTAssertEqual(n.name, z.name); XCTAssertEqual(n.loop, z.loop); XCTAssertEqual(n.sampleRate, z.sampleRate)
            }
            XCTAssertEqual(index.samples[2].id, 3)
        }
    }

    func testListsWhatItCannotDecode() async throws {
        let index = try BankIndex.read(try write(bank([S(name: "Small", bits: 0x80), S(name: "Three", lanes: 3)]))), store = SampleStore()
        XCTAssertEqual(index.samples.map(\.encoding), [.compressed8, .unknown])
        for s in index.samples { do { _ = try await store.audio(s, in: index); XCTFail() } catch { XCTAssertEqual(error as? BankError, .unsupported(s.name)) } }
        let a = try await store.audio(index.samples[0], in: index, coefficients: (0, 0)), b = try await store.audio(index.samples[0], in: index, coefficients: (0.5, 0))
        XCTAssertEqual(a.channels[0].count, 500); XCTAssertNotEqual(a.channels, b.channels)
        // Impossible numbers must not end in infinity.
        let wild = try await store.audio(index.samples[0], in: index, coefficients: (3, 3))
        XCTAssertTrue(wild.channels[0].allSatisfy(\.isFinite))
    }

    func testReadsOnlyHeaders() throws {
        let u = try write(bank((0..<20).map { S(name: "S\($0)", frames: 200_000) })), f = try RangedFile(u)
        XCTAssertEqual(try BankIndex.read(f, u, nil).samples.count, 20)
        XCTAssertGreaterThan(f.stamp.size, 8_000_000); XCTAssertLessThan(f.bytesRead, 40_000); XCTAssertLessThanOrEqual(f.reads, 21)
    }

    func testCutAndSpoiledFiles() throws {
        let good = bank([S(name: "A"), S(name: "B"), S(name: "C")])
        let cut = try BankIndex.read(try write(good.dropLast(700)))
        XCTAssertEqual(cut.samples.map(\.name), ["A", "B"]); XCTAssertEqual(cut.missing, ["C"])
        for n in stride(from: 0, to: 200, by: 7) { XCTAssertThrowsError(try BankIndex.read(try write(good.prefix(n)))) }
        XCTAssertThrowsError(try BankIndex.read(try write(Data("RIFF, but raw".utf8)))); XCTAssertThrowsError(try BankIndex.read(dir))
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for _ in 0..<1500 {
            var d = good
            for _ in 0...random(3) { d[random(d.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)] }
            let u = try write(d)
            guard let x = try? BankIndex.read(u) else { continue }
            for s in x.samples { _ = try? x.decode(s, coefficients: (1.5, -0.6), nil) }
        }
    }

    /// To the nanosecond, which FileManager's dates are not.
    private func date(_ u: URL) -> timespec { var s = stat(); stat(u.path, &s); return s.st_mtimespec }
    private func setDate(_ t: timespec, _ u: URL) { XCTAssertEqual(utimensat(AT_FDCWD, u.path, [t, t], 0), 0) }

    func testAChangedFileIsNoticed() async throws {
        let u = try write(bank([S()])), index = try BankIndex.read(u), store = SampleStore(), old = date(u)
        try bank([S(name: "Hit", loop: (3, 400))]).write(to: u)
        do { _ = try await store.audio(index.samples[0], in: index); XCTFail() } catch { XCTAssertEqual(error as? BankError, .changed("RAM01.PCM")) }
        // Same size and same date, as FAT's coarse clock allows.
        setDate(old, u)
        XCTAssertEqual(try RangedFile(u).stamp, index.stamp, "only the sample's header can tell now")
        do { _ = try await store.audio(index.samples[0], in: index); XCTFail() } catch { XCTAssertEqual(error as? BankError, .changed("RAM01.PCM")) }
    }

    func testMissingStickAndRecovery() async throws {
        let sub = dir.appendingPathComponent("PCM"), away = dir.appendingPathComponent("away")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let u = try write(bank([S(), S(name: "Other")]), "PCM/RAM01.PCM"), lib = try await BankLibrary.index([u]), store = SampleStore(), b = lib.banks[0]
        _ = try await store.audio(b.samples[0], in: b)
        try FileManager.default.moveItem(at: sub, to: away)
        do { _ = try await BankLibrary.index([u]); XCTFail() } catch { XCTAssertEqual(error as? BankError, .unavailable("PCM")) }
        // What was already heard still plays; the rest says why it does not.
        _ = try await store.audio(b.samples[0], in: b)
        do { _ = try await store.audio(b.samples[1], in: b); XCTFail() } catch { XCTAssertEqual(error as? BankError, .unavailable("RAM01.PCM")) }
        try FileManager.default.moveItem(at: away, to: sub)
        _ = try await store.audio(b.samples[1], in: b)
    }

    func testLibraryKeepsOrderReportsFailuresAndReusesWhatItKnows() async throws {
        let urls = try (1...12).map { try write(bank([S(name: "N\($0)")], seed: $0), "RAM\($0).PCM") } + [try write(Data("no".utf8), "BAD.PCM")]
        var heard = Set<Int>()
        let lib = try await BankLibrary.index(urls, width: 3) { i, _ in heard.insert(i) }
        XCTAssertEqual(lib.banks.map { $0.samples[0].name }, (1...12).map { "N\($0)" })
        XCTAssertEqual(lib.failures.map(\.url), [urls[12]]); XCTAssertEqual(heard, Set(0..<12)); XCTAssertEqual(lib.count, 12)
        var marked = lib.banks; marked[0].samples[0].name = "Known"; marked[1].samples[0].name = "Old"
        try bank([S(name: "New", frames: 600)]).write(to: urls[1])
        let again = try await BankLibrary.index(urls, known: marked)
        XCTAssertEqual(again.banks.prefix(2).map { $0.samples[0].name }, ["Known", "New"])
        let names = try await BankLibrary.names(urls)
        XCTAssertEqual(names[2], ["N3"]); XCTAssertNil(names[12])
    }

    func testCacheStaysWithinItsLimit() async throws {
        let index = try BankIndex.read(try write(bank((0..<10).map { S(name: "S\($0)", frames: 1000) }))), store = SampleStore(limit: 3 * 4000 + 100)
        for s in index.samples { _ = try await store.audio(s, in: index); let used = await store.usedBytes; XCTAssertLessThanOrEqual(used, 12_100) }
        var loads = await store.loads; XCTAssertEqual(loads, 10)
        _ = try await store.audio(index.samples[7], in: index)          // kept, and now the newest
        _ = try await store.audio(index.samples[0], in: index)          // pushes out 8
        _ = try await store.audio(index.samples[7], in: index)
        loads = await store.loads; XCTAssertEqual(loads, 11)
        _ = try await store.audio(index.samples[8], in: index)
        loads = await store.loads; XCTAssertEqual(loads, 12)
    }

    func testManyAskersShareOneRead() async throws {
        let index = try BankIndex.read(try write(bank([S(frames: 400_000)]))), store = SampleStore()
        try await withThrowingTaskGroup(of: Int.self) { g in
            for _ in 0..<50 { g.addTask { try await store.audio(index.samples[0], in: index).channels[0].count } }
            for try await n in g { XCTAssertEqual(n, 400_000) }
        }
        let loads = await store.loads; XCTAssertEqual(loads, 1)
    }

    func testCancelling() async throws {
        let index = try BankIndex.read(try write(bank([S(frames: 400_000)]))), store = SampleStore()
        // One of two askers gives up; the other still gets the audio.
        for _ in 0..<200 {
            await store.removeAll()
            let a = Task { try await store.audio(index.samples[0], in: index) }, b = Task { try await store.audio(index.samples[0], in: index) }
            a.cancel()
            let got = try await b.value; XCTAssertEqual(got.channels[0].count, 400_000)
            _ = try? await a.value
        }
        // A disk that has stopped answering must not hold up the person.
        let disk = DiskQueue(width: 1), gate = DispatchSemaphore(value: 0)
        let stuck = Task { try await disk.run { _ in gate.wait() } }
        try await Task.sleep(for: .milliseconds(50))
        let t = ContinuousClock.now
        stuck.cancel()
        do { try await stuck.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(1))
        gate.signal()
    }

    func testPeaksAreExact() {
        var seed: UInt64 = 3
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for n in [0, 1, 63, 64, 65, 5000, 70_001] {
            let x = (0..<n).map { _ in Float(random(2001) - 1000) / 1000 }, p = WaveformPeaks(x)
            for _ in 0..<400 where n > 0 {
                let a = random(n), b = a + 1 + random(n - a), r = p.range(a..<b, of: x)
                XCTAssertEqual(r.low, x[a..<b].min()); XCTAssertEqual(r.high, x[a..<b].max())
            }
            XCTAssertEqual(p.range(0..<0, of: x).high, 0)
        }
    }
}
