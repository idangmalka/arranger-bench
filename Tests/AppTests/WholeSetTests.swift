@testable import ArrangerBench
@testable import BenchCore
import XCTest

extension MadeUp {
    struct K { var name: String, id: Int, root = 60, rate = 44100, numbers: (Double, Double)? = nil }
    struct M { var name: String, zones: [(sample: Int, high: Int, root: Int)] }
    /// A set's RAM.KMP in the Pa600's layout.
    static func keyMap(_ samples: [K], _ multis: [M], drums: [(name: String, sample: Int)] = []) -> [UInt8] {
        func text(_ t: String, _ n: Int) -> [UInt8] { Array((Array(t.utf8) + [UInt8](repeating: 0, count: n)).prefix(n)) }
        func long(_ v: Int) -> [UInt8] { be32(v >> 32 & 0xFFFF_FFFF) + be32(v & 0xFFFF_FFFF) }
        var b = be16(0x0103) + be16(samples.count) + be16(drums.count) + be16(multis.reduce(0) { $0 + $1.zones.count }) + be16(multis.count), first = 0
        for s in samples {
            let c = s.numbers.map { be16(Int(($0.0 * 16384).rounded())) + be16(Int(($0.1 * 16384).rounded())) } ?? [0, 0, 0, 0]
            b += [0, 0, 0, 0] + be16(0x30 | (s.numbers == nil ? 0 : 2)) + [UInt8](repeating: 0, count: 54) + c + [0, 0, 0, 0] + text(s.name, 16) + long(s.id) + [0, 0] + be32(s.rate) + [UInt8(s.root)]
        }
        for (i, d) in drums.enumerated() { b += be16(d.sample) + be16(0xFFFF) + [UInt8](repeating: 0, count: 8) + text(d.name, 24) + [0, 0, 0, 0] + long(3000 + i) }
        for z in multis.flatMap(\.zones) { b += be16(z.sample) + [0, UInt8(z.high), UInt8(z.root)] + [UInt8](repeating: 0, count: 15) }
        for (i, m) in multis.enumerated() {
            var low = 0
            let keys = m.zones.enumerated().flatMap { k, z -> [UInt8] in defer { low = z.high + 1 }; return [UInt8](repeating: UInt8(k), count: z.high - low + 1) }
            b += be16(0) + text(m.name, 24) + be16(first) + keys + [UInt8](repeating: 255, count: 128 - keys.count) + [UInt8(m.zones.count), 0] + long(2000 + i)
            first += m.zones.count
        }
        let r = be16(2) + be16(2) + be16(4) + text("Map", 4) + be16(0) + be16(3) + [5, 0, 0]
        return chunk(0x0100_0114, chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + chunk(0x0501_0018, be16(r.count) + r) + chunk(0x1103_0018, b) + chunk(0xFE00_0018, [0, 0, 0, 0]))
    }
}

/// A whole made-up set, from its folder to samples that can be edited and files on the disk.
@MainActor final class WholeSetTests: XCTestCase {
    private var dir: URL!, m: AppModel!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("set-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        start()
    }
    private func start() { m = AppModel(); m.library.playOnSelect = false; m.ask = { XCTFail("unexpected question: \($0.title)"); return 1 } }
    override func tearDown() async throws { m.library.close(); try? FileManager.default.removeItem(at: dir) }

    private func until(_ what: String, _ s: Double = 180, _ ok: () -> Bool) async {
        let end = Date() + s
        while !ok() { if Date() > end { return XCTFail("\(what) never came") }; try? await Task.sleep(for: .milliseconds(20)) }
    }
    private func put(_ b: [UInt8], _ path: String) throws { let u = dir.appendingPathComponent(path); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(b).write(to: u) }

    /// One instrument on two stretches of keys. The left sides are in one bank and the right ones in the other. The upper one is compressed.
    private func set(_ name: String, map: Bool = true, style: String? = nil) throws -> URL {
        let low = { (s: String, seed: Int) in MadeUp.S(name: "Lute C3\(s)", frames: 6000, loop: 3001, hz: 130.8, seed: seed) }, high = { (s: String, seed: Int) in MadeUp.S(name: "Lute C4\(s)", codes: true, frames: 6000, hz: 261.6, seed: seed) }
        try put([UInt8](MadeUp.bank([low(" L", 1), high(" L", 2)], seed: 1)), "\(name)/PCM/RAM01.PCM")
        try put([UInt8](MadeUp.bank([low(" R", 3), high(" R", 4)], seed: 2)), "\(name)/PCM/RAM02.PCM")
        if map {
            let k = [1, 2].flatMap { b in [MadeUp.K(name: "Lute C3", id: b << 32 | 1, root: 48), .init(name: "Lute C4", id: b << 32 | 2, numbers: (1.5, -0.7))] }
            try put(MadeUp.keyMap(k, [.init(name: "Lute-L", zones: [(0, 54, 48), (1, 127, 60)]), .init(name: "Lute-R", zones: [(2, 54, 48), (3, 127, 60)])]), "\(name)/MULTISMP/RAM.KMP")
        }
        if let style { try put(ShellTests.pa5xStyle(), "\(name)/STYLE/\(style)") }
        return dir.appendingPathComponent(name)
    }

    func testASetBecomesAnInstrument() async throws {
        for name in ["Gig.KST", "Gig.SET"] {
            m.open([try set(name)]); await until("the library") { m.library.state == .ready && m.library.side.work == nil }
            let l = m.library, c = l.rows.catalog
            XCTAssertEqual(m.workspace, .library); XCTAssertNil(m.notice, "\(m.notice?.lines ?? [])"); XCTAssertEqual(l.title, "Gig"); XCTAssertFalse(l.asksForSet)
            XCTAssertEqual(c.recordings.map(\.name).sorted(), ["Lute C3", "Lute C4"]); XCTAssertTrue(c.recordings.allSatisfy { $0.pairing == .pair })
            let g = try XCTUnwrap(c.groups.first); XCTAssertEqual(g.kind, .keyMap); XCTAssertEqual(g.name, "Lute")

            // The compressed one, decoded with the set's own numbers.
            let up = try XCTUnwrap(c.recordings.firstIndex { $0.isCompressed })
            l.listen(to: Int32(up), play: false); await until("its sound") { l.focus?.zone != nil }
            guard l.focus?.zone != nil else { return XCTFail("\(name): \(l.focus?.problem ?? "?") \(l.state)") }
            XCTAssertEqual(l.focus?.certainty, .exact)
            let z = l.focus!.zone!, s = MadeUp.S(name: "", codes: true, frames: 6000, hz: 261.6)
            XCTAssertEqual(z.channels.count, 2)
            for ch in z.channels {
                let off = (0..<6000).map { Double(ch[$0]) - Double(MadeUp.value(s, $0)) / 32768 }, e = sqrt(off.reduce(0) { $0 + $1 * $1 } / 6000)
                XCTAssertLessThan(e, 0.03, "close to what was encoded, noise included")
            }

            l.side.places = [.group(g.id)]; l.make(.newMultisample); await until("the proposal") { l.proposal != nil }
            var p = try XCTUnwrap(l.proposal); XCTAssertEqual(p.lines.flatMap(\.doubts), []); p.finish(); l.add(p); await until("the samples") { m.workspace == .samples }
            XCTAssertEqual(m.current.name, "Lute"); XCTAssertEqual(m.current.zones.map { [$0.low, $0.high, $0.root] }, [[0, 54, 48], [55, 127, 60]])
            XCTAssertTrue(m.current.zones.allSatisfy(\.isStereo)); XCTAssertNotNil(m.current.zones[0].validLoop); XCTAssertNil(m.current.zones[1].validLoop)
            // It is work like any other: one step to undo, and it can be saved and exported.
            XCTAssertTrue(m.isDirty); XCTAssertNoThrow(try Korg.export(m.banks, named: "Lute", for: .pa5x))
            m.undo(); XCTAssertFalse(m.hasSamples)
            m.library.close(); start()
        }
    }

    func testExportedRecordingsAreTheOnesHeard() async throws {
        m.open([try set("Gig.KST")]); await until("the library") { m.library.state == .ready && m.library.side.work == nil }
        let l = m.library, out = dir.appendingPathComponent("Out"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        l.run(LibraryExport.plan(l.rows.catalog.recordings, in: l.library!), into: out); await until("the export") { l.work == nil && m.notice != nil }
        XCTAssertEqual(m.notice?.title, "Exported 2 files"); XCTAssertEqual(m.notice?.isWarning, false)
        let wavs = FileManager.default.enumerator(at: out, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "wav" }
        XCTAssertEqual(wavs.count, 2)
        for r in l.rows.catalog.recordings {
            let clip = try await l.audio!.clip(r), z = try AudioFiles.read(try XCTUnwrap(wavs.first { $0.lastPathComponent.hasPrefix(r.name) }))
            XCTAssertEqual(z.channels.count, 2); XCTAssertEqual(z.validLoop, clip.zone.validLoop)
            for (a, b) in zip(z.channels, clip.zone.channels) { XCTAssertLessThan(zip(a, b).map { abs($0 - min(1, max(-1, $1))) }.max()!, 1.01 / 32768) }
        }
    }

    func testThePCMFolderAloneFindsTheKeyMapBesideIt() async throws {
        m.open([try set("Gig.KST").appendingPathComponent("PCM")]); await until("the library") { m.library.state == .ready }
        XCTAssertNotNil(m.library.keyMap); XCTAssertEqual(m.library.rows.catalog.groups.first?.kind, .keyMap)
    }
    func testWithoutAKeyMapTheSoundIsFoundAndTheAppAsksForTheSet() async throws {
        m.open([try set("Gig.KST", map: false).appendingPathComponent("PCM")]); await until("the library") { m.library.state == .ready && m.library.side.work == nil }
        let l = m.library; XCTAssertTrue(l.asksForSet); XCTAssertEqual(l.rows.count, 2); XCTAssertNil(m.notice)
        let up = try XCTUnwrap(l.rows.catalog.recordings.firstIndex { $0.isCompressed })
        l.listen(to: Int32(up), play: false); await until("its sound") { l.focus?.zone != nil }
        XCTAssertNotEqual(l.focus?.certainty, .exact); XCTAssertNotNil(l.focus?.certainty)
    }
    func testOpeningASetFromTheLibraryShowsItsSamplesAndOffersItsStyles() async throws {
        m.library.onOpen?([try set("Gig.KST", style: "Groove.STG")]); await until("the library") { m.library.state == .ready }
        XCTAssertEqual(m.workspace, .library); XCTAssertNil(m.styleChoice); XCTAssertEqual(m.notice?.action?.title, "Choose a Style…")
        m.act(on: try XCTUnwrap(m.notice)); await until("the style") { m.workspace == .styles && !m.busy }
        XCTAssertEqual(m.style.name, "Groove"); XCTAssertTrue(m.style.fileNotes?.first?.contains("experimental") == true, "\(m.style.fileNotes ?? [])")
    }
    func testQuittingAsksWhileAnExportRuns() async throws {
        m.open([try set("Gig.KST")]); await until("the library") { m.library.state == .ready && m.library.side.work == nil }
        XCTAssertTrue(m.mayEndExport())
        let l = m.library
        l.run(LibraryExport.plan(Array(repeating: l.rows.catalog.recordings, count: 200).flatMap { $0 }, in: l.library!), into: dir)
        var asked = 0; m.ask = { _ in asked += 1; return 1 }
        XCTAssertFalse(m.mayEndExport()); XCTAssertEqual(asked, 1); XCTAssertEqual(l.work?.isStopping, false)
        await until("the export", 60) { l.work == nil }
    }

    /// BENCH_BANKS=<folder of PCM banks>, BENCH_EXPORT=<empty folder with room for all of it>. Prints numbers, never names.
    func testNoRecordingOfARealFolderIsLost() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["BENCH_BANKS"], let out = env["BENCH_EXPORT"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("needs BENCH_BANKS and BENCH_EXPORT") }
        let t = Date(); func passed() -> String { String(format: "%.0f s", -t.timeIntervalSinceNow) }
        m.open([URL(fileURLWithPath: path)]); await until("the library", 60) { m.library.state == .ready }
        XCTAssertEqual(m.workspace, .library); XCTAssertNil(m.notice, "no bar"); XCTAssertNil(m.styleChoice)
        await until("the second look", 900) { m.library.side.work == nil }
        let l = m.library, lib = l.library!, c = l.rows.catalog
        XCTAssertNil(m.notice)
        // Every entry of every bank is a row, a side of one, or a copy listed with one.
        var seen: [SampleRef: Int] = [:]
        for r in c.recordings { for x in [r.left] + (r.right.map { [$0] } ?? []) + r.copies { seen[x, default: 0] += 1 } }
        let entries = lib.refs.count, lost = lib.refs.filter { seen[$0] == nil }.count, missing = lib.banks.reduce(0) { $0 + $1.missing.count }
        print("REAL \(entries) entries, \(lost) in no row, \(missing) damaged, \(lib.failures.count) banks failed, \(c.recordings.count) rows after \(passed())")
        XCTAssertEqual(lost, 0); XCTAssertEqual(missing, 0); XCTAssertEqual(lib.failures.count, 0)

        // One suggested instrument and one kit, up to an export for the keyboard.
        let g = try XCTUnwrap(c.groups.filter { $0.kind == .instrument && (12...60).contains($0.members.count) }.max { $0.members.count < $1.members.count })
        for (place, n) in [(AddRequest.Place.newMultisample, 1), (.newDrumKit, 2)] {
            l.side.places = [.group(g.id)]; l.make(place); await until("the proposal", 60) { l.proposal != nil }
            var p = try XCTUnwrap(l.proposal); p.finish(); l.add(p); await until("the samples") { !m.busy && m.banks.count == n && m.hasSamples }
            print("REAL \(place): \(g.members.count) recordings, \(m.current.zones.count) samples, notice \(m.notice == nil ? 0 : 1)"); m.workspace = .library
        }
        let e = try Korg.export(m.banks, named: "Test", for: .pa5x); print("REAL Korg export: \(e.files.count) files, \(e.notes.count) notes")

        // Everything as WAV.
        let plan = LibraryExport.plan(c.recordings, in: lib); m.notice = nil; l.run(plan, into: out)
        await until("the export", 1500) { l.work == nil && m.notice != nil }
        print("REAL \(m.notice?.title ?? "no notice"), \(m.notice?.lines.map { $0.prefix(while: { $0 != "(" }) } ?? [])")
        let files = FileManager.default.enumerator(at: out, includingPropertiesForKeys: [.fileSizeKey])!.compactMap { $0 as? URL }, wavs = files.filter { $0.pathExtension == "wav" }
        let folder = try XCTUnwrap(m.notice?.reveal), wrong = plan.items.filter { i in (try? folder.appendingPathComponent(i.path).resourceValues(forKeys: [.fileSizeKey]).fileSize).map { abs($0! - i.bytes) > 200 } ?? true }.count
        print("REAL export: \(plan.items.count) planned, \(wavs.count) WAV files, \(wrong) missing or of another size, \(files.count - wavs.count) other entries, notice lines \(m.notice?.lines.count ?? -1), after \(passed())")
        XCTAssertEqual(wavs.count, plan.items.count); XCTAssertEqual(wrong, 0); XCTAssertFalse(files.contains { $0.pathExtension == "part" })
    }
}
