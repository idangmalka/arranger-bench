@testable import ArrangerBench
@testable import BenchCore
import XCTest

final class LibraryExportTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private func library(_ banks: [[MadeUp.S]]) async throws -> (BankLibrary, LibraryAudio, [Recording]) {
        let l = try await BankLibrary.index(try MadeUp.folder(dir, banks).banks)
        return (l, LibraryAudio(library: l, store: SampleStore(), keyMap: nil, cache: nil), l.refs.map { let s = l[$0]; return Recording(left: $0, name: s.name, rate: s.rate, frames: s.frames, hasLoop: s.loopStart > 0, isCompressed: s.encoding == .compressed8) })
    }
    private func files(_ u: URL) -> [String] { (FileManager.default.enumerator(atPath: u.path)?.allObjects as? [String] ?? []).sorted() }

    func testTwoHundredRowsGiveTwoHundredFiles() async throws {
        let (l, audio, rows) = try await library((0..<4).map { b in (0..<50).map { .init(name: $0 % 10 == 0 ? "Same" : "B\(b) S\($0)", frames: 1000 + $0, loop: $0 % 3 == 0 ? 100 : 0) } })
        for split in [false, true] {
            var o = LibraryExport.Options(); o.folderPerBank = split
            let plan = LibraryExport.plan(rows, in: l, o), to = try LibraryExport.newFolder("Out", in: dir), r = await LibraryExport.run(plan, audio: audio, into: to)
            XCTAssertEqual(r.written, 200); XCTAssertTrue(r.failures.isEmpty); XCTAssertEqual(r.skipped, 0); XCTAssertTrue(r.hasIndex)
            let wavs = files(to).filter { $0.hasSuffix(".wav") }
            XCTAssertEqual(wavs, plan.items.map(\.path).sorted()); XCTAssertEqual(wavs.count, 200); XCTAssertEqual(files(to).filter { $0.contains(".part") }, [])
            for (item, row) in zip(plan.items, rows).prefix(60) {
                let z = try AudioFiles.read(to.appendingPathComponent(item.path)), was = try await audio.clip(row).zone
                XCTAssertEqual(z.channels, was.channels, "bit for bit"); XCTAssertEqual(z.loop, was.loop); XCTAssertEqual(z.sampleRate, 44100)
                let size = try FileManager.default.attributesOfItem(atPath: to.appendingPathComponent(item.path).path)[.size] as! Int
                XCTAssertLessThanOrEqual(size, item.bytes); XCTAssertGreaterThan(size, item.bytes - 80)
            }
            let index = try String(contentsOf: to.appendingPathComponent("index.csv"), encoding: .utf8).components(separatedBy: "\r\n")
            XCTAssertEqual(index.count, 202)
        }
        XCTAssertEqual(Set(files(dir).filter { !$0.contains("/") }), ["Out", "Out 2", "PCM"], "a second export replaces nothing")
    }
    func testAFileWithoutAKnownRootNamesNone() async throws {
        let (_, audio, rows) = try await library([[.init(name: "Tone", hz: 440), .init(name: "Looped", loop: 200, hz: 440), .init(name: "Noise", codes: false, frames: 90)]])
        for (r, n) in zip(rows, [69, 69, nil] as [Int?]) {
            let u = dir.appendingPathComponent(r.name + ".wav")
            try await LibraryExport.write(r, audio: audio, to: u)
            let z = try AudioFiles.read(u)
            XCTAssertEqual(z.rootFromFile, n != nil, r.name); if let n { XCTAssertEqual(z.root, n, r.name) }
        }
        XCTAssertNil(try AudioFiles.read(dir.appendingPathComponent("Tone.wav")).loop); XCTAssertNotNil(try AudioFiles.read(dir.appendingPathComponent("Looped.wav")).loop)
    }
    func testOptions() async throws {
        let (l, audio, rows) = try await library([[.init(name: "Pad L", loop: 100)], [.init(name: "Pad R", loop: 100, hz: 300)]])
        var pair = rows[0]; pair.right = rows[1].left; pair.pairing = .pair; pair.name = "Pad"
        var o = LibraryExport.Options(); o.joinSides = false; o.keepLoops = false
        let plan = LibraryExport.plan([pair], in: l, o), to = try LibraryExport.newFolder("Out", in: dir), r = await LibraryExport.run(plan, audio: audio, into: to)
        XCTAssertEqual(r.written, 2); XCTAssertEqual(files(to), ["Pad L.wav", "Pad R.wav", "index.csv"])
        XCTAssertNil(try AudioFiles.read(to.appendingPathComponent("Pad L.wav")).loop)
        XCTAssertEqual(LibraryExport.plan([pair], in: l).items.count, 1)
    }
    func testNamesFitEveryDisk() {
        for (a, b) in [("<My Take>", "_My Take_"), ("a/b:c", "a_b_c"), ("...", "Recording"), (".x", "_x"), ("Hit. ", "Hit"), ("", "Recording"), ("Tab\tx", "Tab_x"), (String(repeating: "é", count: 200), String(repeating: "é", count: 80))] { XCTAssertEqual(LibraryExport.fileName(a), b) }
        XCTAssertEqual(LibraryExport.fileName("... "), "Recording")
    }
    func testErrorsAndFilesAddUp() async throws {
        let (l, audio, rows) = try await library([(0..<100).map { .init(name: "A\($0)") }, (0..<100).map { .init(name: "B\($0)") }])
        // One bank is replaced by another while the app is open.
        try MadeUp.bank((0..<100).map { .init(name: "New \($0)", frames: 900) }).write(to: l.banks[1].url)
        let to = try LibraryExport.newFolder("Out", in: dir), r = await LibraryExport.run(LibraryExport.plan(rows, in: l), audio: audio, into: to)
        XCTAssertEqual(r.written, 100); XCTAssertEqual(r.failures.count, 100); XCTAssertEqual(r.written, files(to).count - 1)
        XCTAssertEqual(LibraryProposal.grouped(r.failures).count, 1, "one line per cause")
        XCTAssertEqual(try String(contentsOf: to.appendingPathComponent("index.csv"), encoding: .utf8).components(separatedBy: "changed since").count, 101)
    }
    /// A file that can't be opened costs only its own recordings. A folder that is gone ends the export.
    func testOneBadBankDoesNotEndTheExport() async throws {
        let (l, audio, rows) = try await library((0..<4).map { b in (0..<50).map { .init(name: "B\(b) S\($0)", frames: 700) } })
        try FileManager.default.removeItem(at: l.banks[0].url)
        chmod(l.banks[2].url.path, 0)
        let plan = LibraryExport.plan(rows, in: l), r = await LibraryExport.run(plan, audio: audio, into: try LibraryExport.newFolder("Out", in: dir))
        XCTAssertEqual(r.written, 100); XCTAssertEqual(r.failures.count, 100); XCTAssertEqual(Set(r.failures.map(\.reason)), [LibraryExport.bankUnreadable]); XCTAssertFalse(r.sourceGone)
        try FileManager.default.moveItem(at: l.banks[0].url.deletingLastPathComponent(), to: dir.appendingPathComponent("away"))
        let gone = await LibraryExport.run(plan, audio: LibraryAudio(library: l, store: SampleStore(), keyMap: nil, cache: nil), into: try LibraryExport.newFolder("Out", in: dir))
        XCTAssertEqual(gone.written, 0); XCTAssertEqual(gone.failures.count, 200); XCTAssertEqual(Set(gone.failures.map(\.reason)), [LibraryExport.sourceGone]); XCTAssertTrue(gone.sourceGone)
    }
    func testCancelLeavesOnlyWholeFiles() async throws {
        let (l, audio, rows) = try await library((0..<4).map { b in (0..<50).map { .init(name: "B\(b) S\($0)", frames: 60_000) } })
        let to = try LibraryExport.newFolder("Out", in: dir), plan = LibraryExport.plan(rows, in: l), some = expectation(description: "some are written")
        some.assertForOverFulfill = false
        let task = Task { await LibraryExport.run(plan, audio: audio, into: to) { if $0 >= 20 { some.fulfill() } } }
        await fulfillment(of: [some], timeout: 20)
        task.cancel()
        let r = await task.value, wavs = files(to).filter { $0.hasSuffix(".wav") }
        print("CANCEL written \(r.written) skipped \(r.skipped)")
        XCTAssertEqual(r.written + r.skipped + r.failures.count, 200); XCTAssertGreaterThan(r.skipped, 0); XCTAssertEqual(r.failures, [])
        XCTAssertEqual(wavs.count, r.written); XCTAssertEqual(files(to).count, wavs.count + 1)
        for f in wavs { XCTAssertEqual(try AudioFiles.read(to.appendingPathComponent(f)).frames, 60_000) }
    }
    func testNothingIsReplaced() throws {
        let u = dir.appendingPathComponent("a.wav")
        try Data("mine".utf8).write(to: u)
        XCTAssertThrowsError(try LibraryExport.place(Data("other".utf8), at: u)) { XCTAssertEqual(($0 as? POSIXError)?.code, .EEXIST) }
        XCTAssertEqual(try Data(contentsOf: u), Data("mine".utf8)); XCTAssertEqual(files(dir), ["a.wav"])
    }
    func testManyFilesAreSpreadOverFolders() {
        let (r, l) = MadeUp.rows(6000), p = LibraryExport.plan(r.catalog.recordings, in: l)
        XCTAssertTrue(p.options.folderPerBank); XCTAssertEqual(Set(p.items.map { $0.path.lowercased() }).count, 6000)
    }

    /// Mounts small disk images inside the test folder, never in /Volumes. Needs LIBRARY_DISKS=1.
    func testFullAndVanishingDisks() async throws {
        guard ProcessInfo.processInfo.environment["LIBRARY_DISKS"] != nil else { throw XCTSkip("needs LIBRARY_DISKS") }
        func run(_ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; try p.run(); p.waitUntilExit(); guard p.terminationStatus == 0 else { throw FormatError("hdiutil \(a[0])") } }
        let (l, audio, rows) = try await library((0..<4).map { b in (0..<50).map { .init(name: "B\(b) S\($0)", frames: 150_000) } })
        for (fs, size) in [("MS-DOS FAT32", "35m"), ("ExFAT", "20m"), ("APFS", "20m")] {
            let image = dir.appendingPathComponent("d.dmg"), at = dir.appendingPathComponent("disk")
            try? FileManager.default.removeItem(at: image); try? FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
            try run(["create", "-quiet", "-size", size, "-fs", fs, "-volname", "TEST", image.path]); try run(["attach", "-quiet", "-nobrowse", "-mountpoint", at.path, image.path])
            let plan = LibraryExport.plan(rows, in: l), free = LibraryExport.freeBytes(at: at)!
            XCTAssertGreaterThan(plan.bytes(on: at), free, "the sheet warns before it starts")
            let to = try LibraryExport.newFolder("Out", in: at), r = await LibraryExport.run(plan, audio: audio, into: to), left = files(to)
            print("FULL \(fs): written \(r.written), errors \(r.failures.count), index \(r.hasIndex), files \(left.filter { $0.hasSuffix(".wav") }.count), message: \(LibraryModel.summary(r, 200))".prefix(400))
            XCTAssertEqual(r.written + r.failures.count, 200); XCTAssertGreaterThan(r.written, 5); XCTAssertEqual(Set(r.failures.map(\.reason)), [LibraryExport.diskFull])
            XCTAssertEqual(left.filter { $0.hasSuffix(".wav") }.count, r.written); XCTAssertEqual(left.filter { $0.contains(".part") || $0.contains("._") }, [])
            for f in left where f.hasSuffix(".wav") { XCTAssertEqual(try AudioFiles.read(to.appendingPathComponent(f)).frames, 150_000) }
            try run(["detach", "-quiet", "-force", at.path])
        }
    }
}
