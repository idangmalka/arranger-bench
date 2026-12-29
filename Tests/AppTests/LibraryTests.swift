@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import Vision
import XCTest

/// Sample banks made up on the spot.
enum MadeUp {
    struct S { var name: String, codes = false, frames = 4000, rate = 44100, loop = 0, lanes = 1, hz = 220.0, seed = 0, peak = 12000.0 }
    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    static func be32(_ v: Int) -> [UInt8] { be16(v >> 16 & 0xFFFF) + be16(v & 0xFFFF) }
    static func chunk(_ t: Int, _ b: [UInt8]) -> [UInt8] { be32(t) + be32(b.count) + b }
    static func value(_ s: S, _ i: Int, _ lane: Int = 0) -> Int { Int(s.peak * sin(Double(i) * 2 * .pi * s.hz / Double(s.rate) + Double(lane)) * exp(-Double(i) / Double(s.frames) * 2)) }
    static func bank(_ all: [S], seed: Int = 1) -> Data {
        var toc: [UInt8] = [], body: [UInt8] = []
        for (i, x) in all.enumerated() {
            let name = Array((Array(x.name.data(using: .isoLatin1)!) + [UInt8](repeating: 0, count: 28)).prefix(28)), id = be32(seed) + be32(i + 1)
            let r = be16(3) + be16(2) + be16(28) + name + be16(0) + be16(3) + [6, 0, UInt8(i & 255)] + be16(4) + be16(8) + id
            toc += be16(r.count) + r
            let head = id + [UInt8(x.lanes), x.codes ? 0x80 : 16] + be32(x.rate) + be32(x.frames) + [UInt8](repeating: 0, count: 32) + be32(x.loop) + be32(x.frames - 1) + [UInt8](repeating: 0, count: 8)
            let audio = x.codes ? codes(x) : (0..<x.frames).flatMap { f in (0..<x.lanes).flatMap { l -> [UInt8] in let v = UInt16(bitPattern: Int16(value(x, f, l))); return [UInt8(v & 255), UInt8(v >> 8)] } }
            body += chunk(0x1202_0010, chunk(8, head) + chunk(0x0100_0008, audio))
        }
        return Data(chunk(0x0100_0114, chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + chunk(0x0501_0018, toc) + body + chunk(0xFE00_0018, [0, 0, 0, 0])))
    }
    /// What an encoder of Korg's kind would write: the nearest step at every frame.
    static func codes(_ s: S) -> [UInt8] {
        let t = (0..<256).map { let c = Double(Int8(bitPattern: UInt8($0))); return (c < 0 ? -1 : 1) * (pow(256, abs(c) / 128) - 1) / 255 }
        var a = 0.0, b = 0.0, g = Noise(s.seed)
        return (0..<s.frames).map { i in
            let want = Double(value(s, i)) / 32768 + g.next() * 0.02 - (1.5 * a - 0.7 * b)
            let near = Int((128 * log(1 + 255 * min(1, abs(want))) / log(256)).rounded(.down)) * (want < 0 ? -1 : 1)
            let k = (near - 1...near + 1).map { Int(UInt8(bitPattern: Int8(clamping: $0))) }.min { abs(t[$0] - want) < abs(t[$1] - want) }!, y = 1.5 * a - 0.7 * b + t[k]
            b = a; a = y
            return UInt8(k)
        }
    }
    struct Noise { var s: UInt64; init(_ n: Int) { s = UInt64(n) &* 977 &+ 5 }; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) * 2 - 1 } }

    /// A folder of banks, and the recordings in it.
    static func folder(_ dir: URL, _ banks: [[S]]) throws -> KorgFolder {
        var f = KorgFolder()
        let pcm = dir.appendingPathComponent("PCM")
        try FileManager.default.createDirectory(at: pcm, withIntermediateDirectories: true)
        for (i, b) in banks.enumerated() { let u = pcm.appendingPathComponent(String(format: "RAM%02d.PCM", i + 1)); try bank(b, seed: i + 1).write(to: u); f.banks.append(u) }
        return f
    }
    static let sounds = ["Kick", "Snare", "Clap", "Shaker", "Strings", "Piano", "Accordion", "Bass", "Choir", "Brass", "Guitar", "Pad"], kinds = ["Soft", "Hard", "Room", "Dry", "Wide", "Short", "Long"]
    /// A big library that exists only as a list.
    static func rows(_ n: Int, perBank: Int = 174) -> (LibraryRows, BankLibrary) {
        var g = Noise(7), c = Catalog(), banks: [BankIndex] = []
        func pick<T>(_ a: [T]) -> T { a[min(a.count - 1, Int((g.next() + 1) / 2 * Double(a.count)))] }
        for i in 0..<n {
            if i % perBank == 0 { banks.append(BankIndex(url: URL(fileURLWithPath: String(format: "/nowhere/RAM%02d.PCM", i / perBank + 1)), stamp: FileStamp(size: 1, modified: 1), samples: [], missing: [])) }
            let frames = Int(2000 + pow((g.next() + 1) / 2, 5) * 600_000), loop = g.next() > 0.6, stereo = g.next() > 0, packed = g.next() > 0.2, name = "\(pick(sounds)) \(pick(kinds)) \(Int((g.next() + 1) * 500))"
            banks[i / perBank].samples.append(BankSample(name: name, id: UInt64(i), encoding: .pcm16Little, rate: 44100, frames: frames, loopStart: 0, loopEnd: 0, chunk: 0, audio: 0, audioBytes: frames * 2))
            var r = Recording(left: SampleRef(bank: i / perBank, sample: i % perBank), pairing: stereo ? .twoChannel : .mono, name: name, rate: i % 8 == 0 ? 48000 : 44100, frames: frames, hasLoop: loop, isCompressed: packed)
            if i % 97 == 0 { r.pairing = .otherSideMissing }
            c.recordings.append(r)
        }
        for k in 0..<300 { c.groups.append(RecordingGroup(id: "g\(k)", kind: k % 3 == 0 ? .instrument : k % 3 == 1 ? .slices : .folder, name: "\(sounds[k % 12]) \(kinds[k % 7]) \(k)", members: Array(k * 20..<k * 20 + 13).filter { $0 < n })) }
        let l = BankLibrary.holding(banks)
        return (LibraryRows(c, l), l)
    }
}

/// Runs the main loop until it has nothing left to do, then draws.
@MainActor func settle(_ w: NSWindow) {
    var quiet = 0
    while quiet < 3 { if CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource { quiet = 0 } else { quiet += 1 } }
    w.contentView!.layoutSubtreeIfNeeded(); w.displayIfNeeded(); CATransaction.flush()
}
/// Draws like the front window, without taking the keyboard from anyone.
final class FrontWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true } }
@MainActor func offscreen(_ size: NSSize, _ v: some View) -> NSWindow {
    let w = FrontWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: v.environment(\.controlActiveState, .key)); w.orderFrontRegardless()
    return w
}
/// What can be read in a picture of the view: text that is covered or cut off is not in it.
@MainActor func wordsOn(_ v: some View, _ size: NSSize) throws -> String {
    let w = offscreen(size, v); defer { w.close() }
    RunLoop.main.run(until: Date() + 1)
    let c = w.contentView!, r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(c.bounds.width) * 2, pixelsHigh: Int(c.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    r.size = c.bounds.size
    // Black text on nothing would be black on black for the reader.
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSColor.white.setFill(); c.bounds.fill(); NSGraphicsContext.restoreGraphicsState()
    c.cacheDisplay(in: c.bounds, to: r)
    if let to = ProcessInfo.processInfo.environment["BENCH_WORDS"] { try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(to)/\(Int(size.width))x\(Int(size.height))-\(UUID().uuidString.prefix(4)).png")) }
    let q = VNRecognizeTextRequest(); q.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: r.cgImage!).perform([q])
    return (q.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
}
func milliseconds(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
func footprint() -> Int {
    var i = task_vm_info_data_t(), c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c) } }
    return Int(i.phys_footprint)
}

final class Switch: @unchecked Sendable { private let lock = NSLock(); private var on = false; func turnOn() { lock.withLock { on = true } }; var isOn: Bool { lock.withLock { on } } }

@MainActor final class LibraryTests: XCTestCase {
    private var dir: URL!, library: LibraryModel!, heard: [(title: String, lines: [String], reveal: URL?)] = [], added: [(zones: [Zone], request: AddRequest)] = []
    /// Test groups run side by side and share the standard settings.
    private let settings = UserDefaults(suiteName: FileManager.default.temporaryDirectory.appendingPathComponent("library-settings-\(UUID().uuidString)").path)!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for k in ["NSTableView Columns v3 library", "NSTableView Sort Ordering v2 library"] { UserDefaults.standard.removeObject(forKey: k) }
        library = LibraryModel(auditioner: Auditioner(silent: true), defaults: settings); library.cacheFile = nil
        heard = []; added = []
        library.onMessage = { [unowned self] in heard.append(($0, $1, $2)) }
        library.onAdd = { [unowned self] in added.append(($0, $1)) }
    }
    override func tearDown() async throws { library.close(); try? FileManager.default.removeItem(at: dir) }

    /// A text with a free height made the window as high as the screen allows.
    func testTheWindowKeepsItsSize() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        settle(w); let before = w.frame.size
        library.open(try MadeUp.folder(dir, [(0..<60).map { .init(name: "S\($0)", frames: 900) }]), title: "Set")
        await until("open") { library.state == .ready }
        XCTAssertTrue(library.asksForSet)
        try await Task.sleep(for: .milliseconds(300)); settle(w)
        XCTAssertEqual(w.frame.size, before)
    }

    private func until(_ what: String, _ s: Double = 10, line: UInt = #line, _ ok: () -> Bool) async {
        let end = Date().addingTimeInterval(s)
        while !ok() { guard Date() < end else { return XCTFail("still waiting: \(what)", line: line) }; try? await Task.sleep(for: .milliseconds(5)) }
    }
    private func open(_ banks: [[MadeUp.S]]) async throws -> KorgFolder {
        let f = try MadeUp.folder(dir, banks)
        library.open(f, title: "Set")
        await until("reading") { library.state == .ready }
        return f
    }
    private var names: [String] { library.shown.map { library.rows.catalog.recordings[Int($0)].name } }
    private func select(_ rows: IndexSet) { library.list.table.selectRowIndexes(rows, byExtendingSelection: false) }

    func testOpensListsFiltersAndSorts() async throws {
        _ = try await open([[.init(name: "Bass 10"), .init(name: "Bass 2", frames: 60_000, loop: 100), .init(name: "Élan")], [.init(name: "Pad soft bass", rate: 48000)]])
        XCTAssertEqual(names, ["Bass 10", "Bass 2", "Élan", "Pad soft bass"]); XCTAssertEqual(library.countText, "4 recordings")
        XCTAssertEqual(library.side.banks.map(\.name), ["RAM01", "RAM02"]); XCTAssertEqual(library.side.banks.map(\.count), [3, 1])
        XCTAssertTrue(library.asksForSet, "no RAM.KMP in sight"); XCTAssertTrue(heard.isEmpty, "a clean folder needs no message")
        library.search = "BASS"; XCTAssertEqual(names.count, 3); XCTAssertEqual(library.countText, "3 of 4")
        library.search = "bass soft"; XCTAssertEqual(names, ["Pad soft bass"])
        library.search = "elan"; XCTAssertEqual(names, ["Élan"])
        library.search = "zither"; XCTAssertEqual(names, []); library.clearFilters(); XCTAssertEqual(names.count, 4)
        library.sort = (.name, true); XCTAssertEqual(names.prefix(2), ["Bass 2", "Bass 10"], "numbers in order")
        library.sort = (.length, false); XCTAssertEqual(names.first, "Bass 2")
        library.sort = nil
        library.filter.loop = .yes; XCTAssertEqual(names, ["Bass 2"]); library.filter.loop = .no; XCTAssertEqual(names.count, 3)
        library.filter = LibraryFilter(); library.filter.lengths = [.short]; XCTAssertEqual(names, ["Bass 2"]); library.filter = LibraryFilter()
        library.side.places = [.bank(1)]; XCTAssertEqual(names, ["Pad soft bass"])
        library.side.places = [.bank(1), .bank(0)]; XCTAssertEqual(names.count, 4)
        library.stopAsking(); XCTAssertFalse(library.asksForSet)
    }

    func testChoosingPlaysAndTheLastOneWins() async throws {
        _ = try await open([(0..<40).map { .init(name: "S\($0)", frames: 20_000) }])
        library.playOnSelect = true
        select([3]); await until("sound") { library.isPlaying }
        XCTAssertEqual(library.focus?.recording.name, "S3"); XCTAssertEqual(library.chosenCount, 1)
        for i in 4..<30 { select([i]) }
        await until("the last one") { library.isPlaying }
        XCTAssertEqual(library.focus?.recording.name, "S29"); XCTAssertEqual(library.auditioner.playing, library.focus?.zone?.id)
        library.togglePlay(); XCTAssertFalse(library.isPlaying); library.togglePlay(); XCTAssertTrue(library.isPlaying)
        library.list.table.selectAll(nil)
        XCTAssertEqual(library.chosenCount, 40); XCTAssertEqual(library.focus?.recording.name, "S29", "Select All plays nothing new")
        select([]); XCTAssertNil(library.focus); XCTAssertNil(library.auditioner.playing)
        library.playOnSelect = false
        select([5]); await until("the waveform") { library.focus?.peaks.isEmpty == false }
        XCTAssertFalse(library.isPlaying)
    }
    /// Holding an arrow key: not every row is started, the last one always is.
    func testAHeldKeyDoesNotStutter() async throws {
        _ = try await open([(0..<60).map { .init(name: "S\($0)", frames: 20_000) }])
        var starts = Set<UUID>()
        let watch = library.auditioner.$playing.sink { if let p = $0 { starts.insert(p) } }
        for i in 0..<30 { library.listen(to: Int32(i), play: true, repeated: i > 0); try await Task.sleep(for: .milliseconds(20)) }
        await until("the last one") { library.isPlaying }
        XCTAssertEqual(library.focus?.recording.name, "S29"); XCTAssertGreaterThan(starts.count, 3); XCTAssertLessThan(starts.count, 13)
        watch.cancel()
    }

    func testRowsKeepTheirPlaceWhenTheListIsMadeAgain() async throws {
        let (r, l) = MadeUp.rows(3000)
        library.install(r, l)
        let w = offscreen(NSSize(width: 1000, height: 600), LibraryListHost(list: library.list)); defer { w.close() }
        settle(w)
        library.list.table.scroll(NSPoint(x: 0, y: 24 * 1000 + 7)); select([1003, 1005, 1010])
        let chosen = library.chosenRecordings.map(\.id), top = library.list.top
        XCTAssertEqual(top?.offset ?? 0, 7, accuracy: 0.5)
        // The same recordings in another order, with 500 gone and one now on another's copies.
        var c = r.catalog
        let lost = c.recordings[1010].id
        c.recordings.removeFirst(500); c.recordings.removeAll { $0.id == lost }
        c.recordings[0].copies = [lost]; c.recordings.reverse(); c.groups = []
        library.install(LibraryRows(c, l), l); settle(w)
        XCTAssertEqual(Set(library.chosenRecordings.map(\.id)), Set(chosen.prefix(2) + [c.recordings.last!.id]))
        XCTAssertEqual(library.rows.catalog.recordings[Int(library.list.top!.row)].id, r.catalog.recordings[Int(top!.row)].id)
        XCTAssertEqual(library.list.top!.offset, 7, accuracy: 0.5)
    }

    func testWhatCannotBeHeardSaysSo() async throws {
        _ = try await open([[.init(name: "Tiny", codes: true, frames: 40), .init(name: "Plain")]])
        library.listen(to: 0, play: true)
        await until("an answer") { library.focus?.problem != nil || library.focus?.zone != nil }
        if let p = library.focus?.problem { XCTAssertFalse(p.isEmpty); XCTAssertFalse(library.isPlaying) }
    }

    func testDamagedAndMissingBanksAreReportedOnce() async throws {
        let f = try MadeUp.folder(dir, [[.init(name: "A"), .init(name: "B")], [.init(name: "C")], [.init(name: "D")]])
        try Data("nothing".utf8).write(to: f.banks[1])
        let d = try Data(contentsOf: f.banks[0]); try d.dropLast(2000).write(to: f.banks[0])
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        XCTAssertEqual(names, ["A", "D"]); XCTAssertEqual(heard.count, 1); XCTAssertEqual(heard.first?.title, "Opened 2 of 3 banks"); XCTAssertEqual(heard.first?.lines.count, 2)
        XCTAssertEqual(library.side.banks.map { $0.problem != nil }, [true, true, false])
        // The bank that failed still has its number, so the others keep theirs.
        XCTAssertEqual(library.rows.catalog.recordings[1].left, SampleRef(bank: 2, sample: 0))
    }
    func testOpeningAnotherFolderReplacesTheFirst() async throws {
        let a = try MadeUp.folder(dir.appendingPathComponent("a"), (0..<30).map { b in (0..<50).map { .init(name: "A\(b) \($0)", frames: 300) } })
        let b = try MadeUp.folder(dir.appendingPathComponent("b"), [[.init(name: "Only")]])
        library.open(a, title: "a"); library.open(b, title: "b")
        await until("reading") { library.state == .ready }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(names, ["Only"]); XCTAssertEqual(library.title, "b")
        library.open(KorgFolder(), title: "Nothing"); XCTAssertEqual(names, ["Only"]); XCTAssertEqual(heard.last?.title, "No sample banks here")
    }

    func testMakesAMultisampleAfterShowingIt() async throws {
        _ = try await open([[.init(name: "Harp C3", frames: 30_000, hz: 130.8), .init(name: "Harp G3", frames: 30_000, hz: 196), .init(name: "Harp E4", frames: 30_000, hz: 329.6)]])
        select([0, 1, 2]); library.make(.newMultisample)
        await until("the proposal") { library.proposal != nil }
        var p = library.proposal!
        XCTAssertEqual(p.name, "Harp"); XCTAssertTrue(added.isEmpty, "nothing changes before the person agrees")
        XCTAssertEqual(p.lines.compactMap { $0.zones.first?.root }, [48, 55, 64]); XCTAssertEqual(p.multisamples[0].zones.map(\.name), ["Harp C3", "Harp G3", "Harp E4"])
        XCTAssertEqual(p.multisamples[0].zones[0].low, 0); XCTAssertEqual(p.multisamples[0].zones[2].high, 127)
        p.include(p.lines[1].id, false)
        XCTAssertEqual(p.lines[1].zones.count, 0); XCTAssertEqual(p.multisamples[0].zones.map(\.high), [56, 127])
        p.name = "My Harp"; p.finish(); library.add(p)
        XCTAssertEqual(added.count, 1); XCTAssertEqual(added[0].request.name, "My Harp"); XCTAssertEqual(added[0].zones.map(\.root), [48, 64]); XCTAssertNil(library.proposal)
    }
    func testDrumKitTakesOneKeyEach() async throws {
        _ = try await open([(0..<150).map { .init(name: "Hit \($0)", frames: 400) }])
        library.list.table.selectAll(nil); library.make(.newDrumKit)
        await until("the proposal") { library.proposal != nil }
        let p = library.proposal!
        XCTAssertEqual(p.zoneCount, 150); XCTAssertEqual(p.lines[0].zones[0].low, 36); XCTAssertEqual(p.lines[128].zones[0].low, 36, "the next kit starts again")
        XCTAssertTrue(p.lines[0..<128].allSatisfy { $0.zones[0].low == $0.zones[0].high })
    }
    func testDoubtsAreMarkedAndTooMuchIsRefused() async throws {
        _ = try await open([[.init(name: "Bell A3", frames: 30_000, hz: 261.6), .init(name: "Bell C4", frames: 30_000, hz: 261.6)], [.init(name: "Huge")]])
        await until("the second look") { library.side.work == nil }
        var c = library.rows.catalog
        c.recordings[0].note = 57; c.recordings[1].note = 60; c.groups = []
        library.install(LibraryRows(c, library.library!), library.library!)
        select([0, 1]); library.make(.newMultisample); await until("the proposal") { library.proposal != nil }
        XCTAssertEqual(library.proposal!.lines.map { $0.doubts.isEmpty }, [false, true]); XCTAssertEqual(library.proposal!.lines[0].doubts, ["Named A3, but sounds like C4"])
        library.proposal = nil
        let (r, l) = MadeUp.rows(3000); library.install(r, l)
        library.list.table.selectAll(nil); library.make(.newMultisample)
        XCTAssertNil(library.work); XCTAssertEqual(heard.last?.title, "That is too much audio for a multisample")
    }
    func testExportFromTheScreen() async throws {
        _ = try await open([(0..<20).map { .init(name: "Hit \($0)") }])
        library.askExport(); XCTAssertEqual(library.export?.recordings.count, 20, "nothing chosen means all that is shown")
        library.search = "Hit 1"; select([0, 1]); library.askExport(); XCTAssertEqual(library.export?.recordings.map(\.name), ["Hit 1", "Hit 10"])
        library.run(LibraryExport.plan(library.export!.recordings, in: library.library!), into: dir)
        await until("the export") { heard.count == 1 }
        XCTAssertEqual(heard[0].title, "Exported 2 files"); XCTAssertEqual(heard[0].lines, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: heard[0].reveal!.path).sorted(), ["Hit 1.wav", "Hit 10.wav", "index.csv"])
    }

    func testDragsToTheFinder() async throws {
        _ = try await open([(0..<120).map { .init(name: "Same", frames: 500 + $0) }])
        let t = library.list.table
        func providers() -> [NSFilePromiseProvider] { t.selectedRowIndexes.compactMap { library.list.tableView(t, pasteboardWriterForRow: $0) as? NSFilePromiseProvider } }
        func drop(_ p: NSFilePromiseProvider, _ u: URL) async throws {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in library.list.filePromiseProvider(p, writePromiseTo: u) { e in if let e { c.resume(throwing: e) } else { c.resume() } } }
        }
        select(IndexSet(0..<40))
        let some = providers(), files = some.map { library.list.filePromiseProvider($0, fileNameForType: "") }
        XCTAssertEqual(some.count, 40); XCTAssertEqual(Set(files.map { $0.lowercased() }).count, 40, "equal names must not collide")
        for (p, f) in zip(some, files) { try await drop(p, dir.appendingPathComponent(f)) }
        for (i, f) in files.enumerated() { XCTAssertEqual(try AudioFiles.read(dir.appendingPathComponent(f)).frames, 500 + i) }
        t.selectAll(nil)
        let all = providers(); XCTAssertEqual(all.count, 1, "many rows come as one folder")
        let u = dir.appendingPathComponent(library.list.filePromiseProvider(all[0], fileNameForType: ""))
        try await drop(all[0], u)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: u.path).filter { $0.hasSuffix(".wav") }.count, 120)
    }

    func testAPulledStickKeepsItsRows() async throws {
        _ = try await open([(0..<50).map { .init(name: "S\($0)", frames: 3000) }, [.init(name: "Other")]])
        await until("the second look") { library.side.work == nil }
        let pcm = dir.appendingPathComponent("PCM"), away = dir.appendingPathComponent("away")
        try FileManager.default.moveItem(at: pcm, to: away)
        library.listen(to: 50, play: true)
        await until("the message") { library.state == .unavailable("Set") }
        XCTAssertEqual(names.count, 51); XCTAssertNotNil(library.focus?.problem); XCTAssertFalse(library.isPlaying)
        library.search = "S4"; XCTAssertEqual(names.count, 11, "names can still be searched"); library.search = ""
        library.make(.newMultisample); library.askExport(); XCTAssertNil(library.work); XCTAssertNil(library.export)
        library.reconnect(); await until("still gone") { !heard.isEmpty }; XCTAssertEqual(library.state, .unavailable("Set"))
        try FileManager.default.moveItem(at: away, to: pcm)
        library.reconnect(); await until("back") { library.state == .ready }
        library.listen(to: 50, play: true); await until("sound") { library.isPlaying }
    }
    /// The same with a real disk that is torn out, also in the middle of an export. Needs LIBRARY_DISKS=1.
    func testATornOutDiskImage() async throws {
        guard ProcessInfo.processInfo.environment["LIBRARY_DISKS"] != nil else { throw XCTSkip("needs LIBRARY_DISKS") }
        func run(_ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; try p.run(); p.waitUntilExit(); guard p.terminationStatus == 0 else { throw FormatError("hdiutil \(a[0])") } }
        let image = dir.appendingPathComponent("d.dmg"), at = dir.appendingPathComponent("disk")
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        try run(["create", "-quiet", "-size", "90m", "-fs", "ExFAT", "-volname", "TEST", image.path]); try run(["attach", "-quiet", "-nobrowse", "-mountpoint", at.path, image.path])
        let f = try MadeUp.folder(at, (0..<4).map { b in (0..<100).map { .init(name: "S\(b) \($0)", frames: 90_000) } })
        library.playOnSelect = true
        let w = offscreen(NSSize(width: 1240, height: 748), LibraryView(library: library)); defer { w.close() }
        library.open(f, title: "Stick"); await until("open") { library.state == .ready }
        library.askExport(); let e = try XCTUnwrap(library.export); library.export = nil
        let to = try LibraryExport.newFolder("Out", in: dir), plan = LibraryExport.plan(e.recordings, in: library.library!), audio = try XCTUnwrap(library.audio)
        let export = Task { await LibraryExport.run(plan, audio: audio, into: to) }
        try await Task.sleep(for: .milliseconds(30))
        try run(["detach", "-quiet", "-force", at.path])
        let r = await export.value, files = (FileManager.default.enumerator(at: to, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
        print("CANCEL torn out: written \(r.written), errors \(r.failures.count)")
        XCTAssertEqual(r.written + r.failures.count, 400); XCTAssertEqual(files.filter { $0.pathExtension == "wav" }.count, r.written); XCTAssertFalse(files.contains { $0.path.contains(".part") })
        for i in stride(from: 0, to: 400, by: 37) { library.list.table.selectRowIndexes([i], byExtendingSelection: false); settle(w) }
        await until("the message") { !library.isConnected }
        XCTAssertEqual(library.shownCount, 400)
        library.search = "S2"; XCTAssertEqual(library.shownCount, 100)
        try run(["attach", "-quiet", "-nobrowse", "-mountpoint", at.path, image.path])
        library.reconnect(); await until("back") { library.isConnected }
        library.close(); try run(["detach", "-quiet", "-force", at.path])
    }
    func testAFolderThatIsNotThere() async throws {
        let f = try MadeUp.folder(dir, [[.init(name: "A")]])
        try FileManager.default.removeItem(at: f.banks[0].deletingLastPathComponent())
        library.open(f, title: "Set"); await until("the message") { library.state == .unavailable("Set") }
        XCTAssertEqual(library.shownCount, 0)
    }

    func testCorrectingAPair() async throws {
        _ = try await open([[.init(name: "Room", hz: 200)], [.init(name: "Room", hz: 300)]])
        await until("the second look") { library.side.work == nil }
        let l = SampleRef(bank: 0, sample: 0), r = SampleRef(bank: 1, sample: 0)
        var c = library.rows.catalog
        c.recordings = [Recording(left: l, right: r, pairing: .probablePair, name: "Room", rate: 44100, frames: 4000)]; c.groups = []
        library.install(LibraryRows(c, library.library!), library.library!)
        select([0]); await until("focus") { library.focus != nil }
        library.swapSides(); await until("swapped") { library.rows.catalog.recordings[0].left == r }
        XCTAssertEqual(library.focus?.recording.left, r); XCTAssertEqual(library.chosenCount, 1)
        library.separateSides(); await until("separate") { library.rows.count == 2 }
        XCTAssertTrue(library.rows.catalog.recordings.allSatisfy { !$0.isStereo })
    }

    /// A slow stick: one bank has given its names, but not its headers yet.
    func testNamesComeBeforeTheHeaders() async throws {
        let f = try MadeUp.folder(dir, [[.init(name: "First"), .init(name: "Second")], [.init(name: "Late", frames: 5000), .init(name: "Later")]]), go = Switch()
        library.readBanks = { urls, _, onBank in
            let l = try await BankLibrary.index(urls) { i, b in if i == 0 { onBank(i, b) } }
            while !go.isOn { try await Task.sleep(for: .milliseconds(5)) }
            onBank(1, l.banks[1]); return l
        }
        library.open(f, title: "Set")
        await until("the names") { names.count == 4 }
        XCTAssertEqual(names, ["First", "Second", "Late", "Later"]); XCTAssertEqual(library.state, .reading(done: 1, total: 2))
        select([2]); XCTAssertEqual(library.focus?.problem, "The details of this recording are still being read.")
        library.search = "late"; XCTAssertEqual(names, ["Late", "Later"]); library.askExport(); XCTAssertNil(library.export, "nothing to export yet"); library.search = ""
        library.make(.newMultisample); XCTAssertNil(library.work)
        library.separateSides(); library.swapSides(); library.side.places = [.copies]; library.side.places = [.bank(1)]; XCTAssertEqual(names.count, 2); library.side.places = [.all]
        library.sort = (.length, true); library.sort = nil
        select([2]) // Another place in the sidebar dropped it.
        try await Task.sleep(for: .milliseconds(400))
        go.turnOn(); await until("the rest") { library.state == .ready }
        XCTAssertEqual(library.chosenRecordings.map(\.name), ["Late"]); XCTAssertEqual(library.focus?.recording.frames, 5000)
        await until("its sound") { library.focus?.zone != nil }; XCTAssertNil(library.focus?.problem)
    }
    func testAWaitingRowHasNoCopies() {
        let l = BankLibrary.holding([.empty(dir)])
        var c = Catalog.build(l); c.recordings.append(Recording(left: SampleRef(bank: 0, sample: 0), name: "A", rate: 0, frames: 0))
        XCTAssertEqual(LibraryRows(c, l).copyRows, [])
        c.recordings[0].copies = [SampleRef(bank: 0, sample: 1)]; XCTAssertEqual(LibraryRows(c, l).spare.bytes, 0)
    }
    /// One file that can't be read is not a missing disk.
    func testOneMissingBankLeavesTheOthers() async throws {
        let f = try await open((0..<4).map { b in (0..<50).map { .init(name: "B\(b) \($0)", frames: 900) } })
        await until("the second look") { library.side.work == nil }
        try FileManager.default.removeItem(at: f.banks[0])
        // Their order in the list depends on their names.
        func rows(_ b: Int) -> [Int] { library.shown.indices.filter { library.rows.catalog.recordings[Int(library.shown[$0])].left.bank == b } }
        library.listen(to: library.shown[rows(0).last!], play: true); await until("the reason") { library.focus?.problem != nil }
        XCTAssertEqual(library.focus?.problem, LibraryExport.bankUnreadable)
        select([rows(0)[9], rows(1)[9]]); library.make(.newMultisample); await until("the proposal") { library.proposal != nil }
        XCTAssertEqual(library.proposal?.failures.map(\.reason), [LibraryExport.bankUnreadable]); library.proposal = nil
        select([]); library.askExport(); library.run(LibraryExport.plan(library.export!.recordings, in: library.library!), into: dir)
        await until("the export") { !heard.isEmpty }
        XCTAssertEqual(heard[0].title, "Exported 150 of 200 files"); XCTAssertTrue(heard[0].lines[0].hasPrefix("50 recordings left out: \(LibraryExport.bankUnreadable)"), heard[0].lines[0])
        XCTAssertEqual(library.state, .ready)
        // A folder opened with such a file says the same.
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        XCTAssertEqual(heard.last?.title, "Opened 3 of 4 banks"); XCTAssertTrue(heard.last!.lines[0].hasSuffix(LibraryExport.bankUnreadable))
    }
    /// The background check goes on with the other banks, instead of offering Continue Checking for ever.
    func testTheSecondLookPassesOverAMissingBank() async throws {
        let f = try MadeUp.folder(dir, (0..<3).map { b in (0..<4).map { .init(name: "S\(b) \($0)", codes: $0 > 1, frames: 1500, seed: b * 4 + $0) } })
        library.readBanks = { urls, _, onBank in
            let l = try await BankLibrary.index(urls, onBank: onBank)
            try FileManager.default.removeItem(at: urls[1]); return l
        }
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        await until("the second look", 60) { library.side.work == nil }
        XCTAssertFalse(library.side.paused); XCTAssertEqual(library.state, .ready); XCTAssertEqual(Set(library.rows.catalog.recordings.map(\.left.bank)), [0, 1, 2])
        // Nor does one that was never a bank.
        try Data("nothing".utf8).write(to: f.banks[1]); library.readBanks = { try await BankLibrary.index($0, onBank: $2) }
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        await until("the second look", 60) { library.side.work == nil }
        XCTAssertFalse(library.side.paused); XCTAssertEqual(Set(library.rows.catalog.recordings.map(\.left.bank)), [0, 2])
    }
    func testAnExportOutlivesItsFolder() async throws {
        let a = try MadeUp.folder(dir.appendingPathComponent("a"), (0..<4).map { b in (0..<50).map { .init(name: "A\(b) \($0)", frames: 15_000) } }), b = try MadeUp.folder(dir.appendingPathComponent("b"), [[.init(name: "Only")]])
        library.open(a, title: "a"); await until("reading") { library.state == .ready }
        library.askExport(); library.run(LibraryExport.plan(library.export!.recordings, in: library.library!), into: dir)
        await until("the first files") { (library.work?.done ?? 0) > 0 }
        library.open(b, title: "b"); XCTAssertEqual(library.work?.text, "Exporting")
        await until("the export") { !heard.isEmpty }
        XCTAssertEqual(heard.map(\.title), ["Exported 200 files"]); XCTAssertNil(library.work); XCTAssertEqual(names, ["Only"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: heard[0].reveal!.path).count, 201)
    }
    func testStopTwiceStillWaitsForTheExport() async throws {
        _ = try await open((0..<4).map { b in (0..<50).map { .init(name: "S\(b) \($0)", frames: 15_000) } })
        library.askExport(); library.run(LibraryExport.plan(library.export!.recordings, in: library.library!), into: dir)
        await until("the first files") { (library.work?.done ?? 0) > 0 }
        library.stopWork(); library.stopWork()
        XCTAssertEqual(library.work?.isStopping, true); XCTAssertEqual(library.work?.text, "Stopping")
        select([0]); library.make(.newMultisample); XCTAssertEqual(library.work?.kind, .exporting, "one thing at a time")
        await until("the report") { !heard.isEmpty }
        XCTAssertNil(library.work); XCTAssertTrue(heard[0].lines[0].hasPrefix("Stopped before the other"), "\(heard[0])")
        // A stopped read goes away at once, and does not touch what comes after it.
        library.make(.newMultisample); library.stopWork(); XCTAssertNil(library.work)
        library.make(.newDrumKit); await until("the proposal") { library.proposal != nil }; XCTAssertEqual(library.proposal?.place, .newDrumKit)
    }
    func testReconnectingKeepsTheSearch() async throws {
        let f = try MadeUp.folder(dir, [[.init(name: "Ash"), .init(name: "Birch")], [.init(name: "Gone")]])
        try Data("nothing".utf8).write(to: f.banks[1])
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        library.search = "B"; select([0]); XCTAssertEqual(heard.count, 1)
        let pcm = dir.appendingPathComponent("PCM"), away = dir.appendingPathComponent("away")
        await until("the second look") { library.side.work == nil }
        try FileManager.default.moveItem(at: pcm, to: away); library.listen(to: 0, play: false); await until("gone") { !library.isConnected }
        XCTAssertEqual(library.focus?.problem, LibraryExport.sourceGone)
        try FileManager.default.moveItem(at: away, to: pcm); library.reconnect(); await until("back") { library.isConnected }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(library.search, "B"); XCTAssertEqual(library.chosenCount, 1); XCTAssertEqual(heard.count, 1); XCTAssertEqual(library.state, .ready)
    }
    func testTheChoiceByEarHasAFileOfItsOwn() async throws {
        library.cacheFile = LibraryModel.cacheFile(in: dir)
        _ = try await open([(0..<6).map { .init(name: "S\($0)", codes: true, frames: 300 + $0 * 40, seed: $0) }])
        await until("the second look", 60) { library.side.work == nil }
        guard let i = library.rows.catalog.recordings.indices.first(where: { library.needsCheck(library.rows.catalog.recordings[$0]) }) else { return XCTFail("nothing to check") }
        library.listen(to: Int32(i), play: false); await until("the answers") { (library.focus?.answers.count ?? 0) > 1 }
        library.hear(answer: 1); let kept = library.focus?.zone?.channels; library.keepAnswer()
        let saved = library.cacheFile!.deletingPathExtension().appendingPathExtension("choices.plist")
        await until("the choice on disk", 60) { FileManager.default.fileExists(atPath: saved.path) }; library.close()
        let again = LibraryModel(auditioner: Auditioner(silent: true), defaults: settings); again.cacheFile = library.cacheFile
        let f: KorgFolder = { var f = KorgFolder(); f.banks = library.library!.banks.map(\.url); return f }()
        again.open(f, title: "Set"); await until("reading") { again.state == .ready }
        again.listen(to: Int32(i), play: false); await until("its sound") { again.focus?.zone != nil }
        XCTAssertEqual(again.focus?.zone?.channels, kept); XCTAssertEqual(again.focus?.certainty, .recovered); again.close()
    }
    private func checkList() async throws -> [String] {
        _ = try await open([(0..<14).map { .init(name: "S\($0)", codes: true, frames: 300 + $0 * 40, seed: $0) }])
        await until("the second look", 60) { library.side.work == nil }
        library.playOnSelect = false; library.side.places = [.check]
        XCTAssertGreaterThan(names.count, 4)
        return names
    }
    private func key(_ code: UInt16, _ c: String) { library.list.table.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!) }
    private func doubts() -> [Double] { library.shown.map { library.standing(of: library.rows.catalog.recordings[Int($0)])?.doubt ?? -1 } }

    func testTheMostDoubtfulComesFirst() async throws {
        _ = try await checkList()
        XCTAssertEqual(doubts(), doubts().sorted(by: >)); XCTAssertGreaterThan(Set(doubts()).count, 1)
        // A click on a column counts, until the list is opened again.
        library.sort = (.length, false); XCTAssertEqual(library.shown, library.shown.sorted(by: >))
        library.side.places = [.all]; library.side.places = [.check]; XCTAssertEqual(doubts(), doubts().sorted(by: >))
    }
    func testOneKeyKeepsAndGoesOn() async throws {
        let all = try await checkList(), n = library.side.checks
        select([1]); await until("the answers") { library.focus?.answers.isEmpty == false }
        // A number plays an answer and does not start a search.
        if library.focus!.answers.count > 1 { key(19, "2"); XCTAssertEqual(library.focus?.answer, 1); XCTAssertEqual(library.search, "") } else { library.togglePlay() }
        let kept = library.focus!.recording
        key(36, "\r")
        XCTAssertEqual(names, all.filter { $0 != all[1] }); XCTAssertEqual(library.focus?.recording.name, all[2]); XCTAssertEqual(library.chosenRecordings.map(\.name), [all[2]])
        XCTAssertEqual(library.side.checks, n - 1); XCTAssertEqual(library.standing(of: kept)?.pick, .byEar); XCTAssertEqual(library.undoTitle, "Undo Keep Sound")
        // Pressed again before the next one could be heard: that was not by ear.
        key(36, "\r"); XCTAssertEqual(library.focus?.recording.name, all[3]); key(36, "\r")
        XCTAssertEqual(names, [all[0]] + all[4...])
        // The last one below goes to the nearest above.
        select([names.count - 1]); let above = names[names.count - 2]; key(36, "\r"); XCTAssertEqual(library.focus?.recording.name, above)
        for left in [n - 3, n - 2, n - 1, n] { library.undoDecision(); await until("the way back") { library.side.checks == left } }
        XCTAssertEqual(names, all); XCTAssertNil(library.undoTitle); XCTAssertEqual(library.focus?.recording.id, kept.id); XCTAssertEqual(library.focus?.certainty, .check)
        // Anywhere else the key makes a multisample, as before.
        library.side.places = [.all]; select([0]); key(36, "\r"); await until("the proposal") { library.proposal != nil }
        XCTAssertEqual(library.side.checks, n)
    }
    func testLoadingASoundIsNotHearingIt() async throws {
        let all = try await checkList()
        for (i, hear) in [(0, false), (1, true)] {
            select([all.firstIndex(of: all[i])! - i]); await until("the answers") { library.focus?.answers.isEmpty == false }
            let r = library.focus!.recording
            if hear { library.togglePlay(); library.auditioner.stop() }
            XCTAssertEqual(library.focus?.isHeard, hear); key(36, "\r")
            XCTAssertEqual(r.name, all[i]); XCTAssertEqual(library.standing(of: r)?.pick, hear ? .byEar : .unheard)
            await until("it is saved") { library.isSettled }
            let stored = await library.audio!.standing([r])[r.left]
            XCTAssertEqual(stored, .init(.recovered, pick: hear ? .byEar : .unheard))
        }
        // Another answer that could not be played, because the sound device failed.
        for i in 0..<library.side.checks { select([i]); await until("the answers") { library.focus?.answers.isEmpty == false }; if library.focus!.answers.count > 1 { break } }
        let r = library.focus!.recording; library.hear(answer: 1); library.focus!.played = nil; library.keepAnswer(); await until("it is saved") { library.isSettled }
        let stored = await library.audio!.standing([r])[r.left]
        XCTAssertEqual(stored, .init(.recovered, pick: .unheard))
    }
    func testAKeptGuessIsStillDoubtful() async throws {
        let all = try await checkList(); library.side.places = [.all]; library.filter.soundOnly = true
        let sure = library.shownCount; library.filter.soundOnly = false; XCTAssertEqual(library.shownCount, sure + all.count)
        library.list.table.selectAll(nil); library.keepBestGuesses(); XCTAssertEqual(library.side.checks, 0)
        library.filter.soundOnly = true; XCTAssertEqual(library.shownCount, sure)
        await until("it is saved") { library.isSettled }; XCTAssertEqual(library.shownCount, sure)
        // One that was heard is not.
        library.filter.soundOnly = false; library.undoDecision(); await until("the way back") { library.side.checks == all.count }
        select([Int(library.rows.catalog.recordings.firstIndex { library.needsCheck($0) }!)]); await until("the answers") { library.focus?.answers.isEmpty == false }
        library.togglePlay(); library.keepAnswer(); library.filter.soundOnly = true; XCTAssertEqual(library.shownCount, sure + 1)
    }
    func testOneDecisionIsForEveryRowWithThatAudio() async throws {
        // The same sounds in two banks, under different names, so that they are not joined in one row.
        let one = (0..<14).map { MadeUp.S(name: "S\($0)", codes: true, frames: 300 + $0 * 40, seed: $0) }, two = one.map { x in var x = x; x.name = "Z" + x.name; return x }
        _ = try await open([one, two]); await until("the second look", 60) { library.side.work == nil }
        library.playOnSelect = false; library.side.places = [.check]
        let all = names, n = library.side.checks
        XCTAssertEqual(n, library.rows.catalog.recordings.filter(library.needsCheck).count); XCTAssertGreaterThan(n, 8)
        select([0]); await until("the answers") { library.focus?.answers.isEmpty == false }
        library.keepAnswer()
        let twin = all[0].hasPrefix("Z") ? String(all[0].dropFirst()) : "Z" + all[0]
        // Both go at once, so the copy is not shown next.
        XCTAssertEqual(names, all.filter { $0 != all[0] && $0 != twin }); XCTAssertEqual(library.side.checks, n - 2); XCTAssertNotEqual(library.focus?.recording.name, twin)
        await until("it is saved") { library.isSettled }; XCTAssertEqual(library.side.checks, n - 2)
        library.undoDecision(); await until("the way back") { library.isSettled }
        XCTAssertEqual(library.side.checks, n); XCTAssertEqual(names, all)
    }
    func testKeepingWhileAnUndoRuns() async throws {
        _ = try await checkList()
        let n = library.side.checks
        // A row with something to choose from stays out of the big decision.
        var at = 0
        for i in 0..<n { select([i]); await until("the answers") { library.focus?.answers.isEmpty == false }; if library.focus!.answers.count > 1 { at = i; break } }
        let r = library.focus!.recording, count = library.focus!.answers.count, sound = library.focus!.answers[count - 1].zone.channels
        XCTAssertGreaterThan(count, 1)
        select(IndexSet(0..<n).subtracting([at])); library.keepBestGuesses(); await until("the rest") { library.focus?.recording.id == r.id && library.focus!.answers.count == count }
        await until("it is saved") { library.isSettled }
        library.undoDecision(); library.hear(answer: count - 1); library.keepAnswer()
        await until("both are through") { library.isSettled }
        XCTAssertEqual(library.standing(of: r), .init(.recovered, pick: .byEar)); XCTAssertEqual(library.side.checks, n - 1)
        let kept = try await library.audio!.clip(r)
        XCTAssertEqual(kept.standing, .init(.recovered, pick: .byEar)); XCTAssertEqual(kept.zone.channels, sound)
    }
    func testWhatWasNotSavedIsNotShownAsKept() async throws {
        _ = try await checkList()
        select([0]); await until("the answers") { library.focus?.answers.isEmpty == false }
        let r = library.focus!.recording, n = library.side.checks
        // An answer that the search never offered can't be stored.
        library.focus!.answers = Array(repeating: library.focus!.answers[0], count: 9); library.hear(answer: 8); library.keepAnswer()
        XCTAssertEqual(library.side.checks, n - 1); await until("the truth") { library.isSettled }
        XCTAssertEqual(library.side.checks, n); XCTAssertEqual(library.standing(of: r)?.certainty, .check); XCTAssertTrue(names.contains(r.name))
    }
    func testTheBestGuessForAllAtOnce() async throws {
        let all = try await checkList(), n = library.side.checks
        select(IndexSet(0..<n - 1)); XCTAssertEqual(library.chosenDoubts, n - 1)
        library.keepBestGuesses()
        XCTAssertEqual(names, [all[n - 1]]); XCTAssertEqual(library.side.checks, 1); XCTAssertEqual(library.undoTitle, "Undo Keep \(n - 1) Sounds")
        XCTAssertEqual(LibraryPreview.words(.init(.recovered, pick: .unheard)).0, "Best guess kept")
        library.keepBestGuesses(); XCTAssertEqual(names, []); XCTAssertNil(library.focus)
        library.undoDecision(); await until("one back") { library.side.checks == 1 }
        library.undoDecision(); await until("all back") { library.side.checks == n }
        XCTAssertEqual(names, all); XCTAssertEqual(library.chosenCount, n - 1)
    }
    func testAPauseLosesNothing() async throws {
        _ = try await open([(0..<60).map { .init(name: "S\($0)", codes: true, frames: 6000, seed: $0) }])
        var texts: [String] = []
        // Waits for what happens and not for a time, because a busy Mac can take any time. scripts/test.sh ends a test that hangs.
        for await w in library.side.$work.values where w?.text == "Checking compressed recordings" { break }
        library.pauseSecondPass(); XCTAssertTrue(library.side.paused); XCTAssertNil(library.side.work)
        let watch = library.side.$work.sink { if let w = $0 { texts.append(w.text) } }
        // Going on at once, while the old one is still winding up.
        library.resumeSecondPass(); XCTAssertFalse(library.side.paused)
        for await w in library.side.$work.values where w == nil && !texts.isEmpty { break }
        XCTAssertFalse(library.side.paused); XCTAssertEqual(Set(texts), ["Checking compressed recordings"]); XCTAssertTrue(library.rows.catalog.recordings.allSatisfy { library.standing(of: $0) != nil })
        watch.cancel()
    }
    func testTheTimeLeft() {
        var t = TimeLeft()
        XCTAssertNil(t.after(0, at: 100)); XCTAssertNil(t.after(0.1, at: 101), "too early to tell")
        XCTAssertEqual(t.after(0.2, at: 102)!, 8, accuracy: 0.01)
        // What was known already went by quickly. After a while only the speed of now counts.
        for i in 1...40 { _ = t.after(0.2 + Double(i) * 0.001, at: 102 + Double(i)) }
        XCTAssertEqual(t.after(0.241, at: 143)!, 759, accuracy: 20)
        XCTAssertEqual([4.0, 31, 100, 700].map(TimeLeft.text), ["a few seconds left", "about 40 seconds left", "about 2 minutes left", "about 12 minutes left"])
    }
    /// AppKit warns when a table is changed while it asks for its rows, and says it will stop the app for it one day.
    func testTheSidebarNeverUpsetsItsTable() async throws {
        let w = offscreen(NSSize(width: 1000, height: 600), LibraryView(library: library)); defer { w.close() }
        let log = dir.appendingPathComponent("stderr"), old = dup(STDERR_FILENO), file = Darwin.open(log.path, O_WRONLY | O_CREAT, 0o600)
        dup2(file, STDERR_FILENO); defer { dup2(old, STDERR_FILENO); close(old); close(file) }
        _ = try await open([(0..<4).map { .init(name: "S\($0)", codes: true, frames: 500, seed: $0) }]); settle(w)
        await until("the second look", 60) { library.side.work == nil }; settle(w)
        // Banks and groups come in, a few at a time and then all, as from a stick. Some groups are folded out.
        for n in [600, 2000, 5000] {
            let (r, l) = MadeUp.rows(n, perBank: 20); library.install(r, l); settle(w)
            library.side.open = [.instruments, .loops]; library.side.places = [.bank(n / 40)]; try await Task.sleep(for: .milliseconds(200)); settle(w)
        }
        let said = try String(contentsOf: log, encoding: .utf8)
        XCTAssertFalse(said.contains("reentrant"), said)
    }
    func testTheSidebar() async throws {
        let (r, l) = MadeUp.rows(10_000); library.install(r, l)
        let w = offscreen(NSSize(width: LibrarySidebar.width(170), height: 500), LibrarySidebar(side: library.side, library: library)); defer { w.close() }
        settle(w)
        let o = library.sidebar.outline
        func line(_ i: Int) -> SidebarCell { o.view(atColumn: 0, row: i, makeIfNecessary: true) as! SidebarCell }
        func row(_ name: String) -> Int { (0..<o.numberOfRows).first { line($0).textField!.stringValue == name } ?? -1 }
        // Every label fits beside its count, also when the scroller is always there, which takes 15 points.
        for i in 1..<6 { let c = line(i); XCTAssertGreaterThanOrEqual(c.count.frame.minX - 4 - c.textField!.frame.minX - (NSScroller.preferredScrollerStyle == .overlay ? 15 : 0), c.textField!.intrinsicContentSize.width, c.textField!.stringValue) }
        XCTAssertEqual(line(1).textField!.stringValue, "All Recordings"); XCTAssertEqual(line(1).count.stringValue, 10_000.formatted()); XCTAssertEqual(o.selectedRowIndexes, [1])
        // Choosing, folding out, and the lines that can't be chosen.
        o.selectRowIndexes([row("RAM02")], byExtendingSelection: false); await until("the bank") { library.side.places == [.bank(1)] }; XCTAssertEqual(library.shownCount, 174)
        let folded = o.numberOfRows; o.expandItem(o.item(atRow: row("Loops"))); XCTAssertEqual(o.numberOfRows, folded + 100); XCTAssertEqual(library.side.open, [.loops])
        settle(w); XCTAssertEqual(o.selectedRowIndexes, [row("RAM02")]); XCTAssertFalse(library.sidebar.outlineView(o, shouldSelectItem: o.item(atRow: 0)!))
        // A new count changes the line only. New lines leave the place, the choice and what is open.
        o.scroll(NSPoint(x: 0, y: 700)); let at = library.sidebar.scroll.contentView.bounds.minY; XCTAssertGreaterThan(at, 0)
        library.learn(Dictionary(uniqueKeysWithValues: r.catalog.recordings.filter(\.isCompressed).prefix(9).map { ($0.left, .init(.check)) })); settle(w)
        XCTAssertEqual(line(row("Check by Ear")).count.stringValue, "9"); XCTAssertEqual(o.numberOfRows, folded + 101); XCTAssertEqual(o.selectedRowIndexes, [row("RAM02")])
        XCTAssertEqual(library.sidebar.scroll.contentView.bounds.minY, at, accuracy: 1)
        o.deselectAll(nil); await until("everything") { library.side.places == [.all] }; settle(w); XCTAssertEqual(o.selectedRowIndexes, [1])
    }
    func testGroupsOfOneNameCanBeToldApart() async throws {
        var c = Catalog(), banks = (0..<4).map { BankIndex(url: URL(fileURLWithPath: "/nowhere/RAM0\($0 + 1).PCM"), stamp: FileStamp(size: 1, modified: 1), samples: [], missing: []) }
        func group(_ name: String, _ kind: RecordingGroup.Kind, _ bank: Int, _ names: [String], notes: [Int] = []) {
            let first = c.recordings.count
            for (i, n) in names.enumerated() {
                var r = Recording(left: SampleRef(bank: bank, sample: banks[bank].samples.count), name: n, rate: 44100, frames: 44100); r.note = notes.isEmpty ? nil : notes[i]
                banks[bank].samples.append(BankSample(name: n, id: 0, encoding: .pcm16Little, rate: 44100, frames: 44100, loopStart: 0, loopEnd: 0, chunk: 0, audio: 0, audioBytes: 88200)); c.recordings.append(r)
            }
            c.groups.append(RecordingGroup(id: "g\(c.groups.count)", kind: kind, name: name, members: Array(first..<c.recordings.count)))
        }
        group("1", .instrument, 0, ["1 C3", "1 C4", "1 C5"], notes: [48, 60, 72]); group("1", .instrument, 1, ["1 C2", "1 G2", "1 C3"], notes: [36, 43, 48]); group("1", .instrument, 1, ["1 C2", "1 G2", "1 C3"], notes: [36, 43, 48])
        group("Piano", .instrument, 2, ["Piano C3", "Piano C4", "Piano C5"], notes: [48, 60, 72]); group("2", .instrument, 2, ["Kick One", "Kick Two", "Kick Three"])
        group("C2 to G2", .instrument, 2, ["C2", "D2", "G2"], notes: [36, 38, 43])
        for _ in 0..<2 { group("S_000", .slices, 3, ["S_000(00)", "S_000(01)", "S_000(02)"]) }
        // The key map can lay the same recordings out twice under one name.
        c.groups.append(c.groups[6]); c.groups[8].id = "again"
        let l = BankLibrary.holding(banks); library.install(LibraryRows(c, l), l)
        XCTAssertEqual(library.side.instruments.map(\.name), ["Piano", "1", "1", "1", "2", "C2 to G2"], "bare numbers and keys come last")
        XCTAssertEqual(library.side.instruments.map(\.detail), ["C3–C5 · RAM03", "C2–C3 · 1.0 s · RAM02 no. 1", "C2–C3 · 1.0 s · RAM02 no. 4", "C3–C5 · 1.0 s · RAM01", "“Kick One” · 1.0 s · RAM03", "1.0 s · RAM03"])
        XCTAssertEqual(library.side.loops.map(\.detail), ["3.00 s · RAM04 no. 1", "3.00 s · RAM04 no. 1 (2)", "3.00 s · RAM04 no. 4"])
        let w = offscreen(NSSize(width: 240, height: 500), LibrarySidebar(side: library.side, library: library)); defer { w.close() }
        library.side.open = [.instruments]; settle(w)
        let o = library.sidebar.outline, v = try XCTUnwrap(o.view(atColumn: 0, row: 4, makeIfNecessary: true) as? SidebarCell); v.layoutSubtreeIfNeeded()
        XCTAssertEqual(v.textField!.stringValue, "1"); XCTAssertEqual(v.detail.stringValue, "C2–C3 · 1.0 s · RAM02 no. 1"); XCTAssertEqual(v.textField!.accessibilityLabel(), "1, C2 to C3 · 1.0 s · RAM02 no. 1, 3"); XCTAssertEqual(v.toolTip, "1, C2–C3 · 1.0 s · RAM02 no. 1")
        XCTAssertGreaterThan(o.rect(ofRow: 4).height, o.rect(ofRow: 1).height); XCTAssertFalse(v.detail.frame.intersects(v.textField!.frame.insetBy(dx: 0, dy: 1.5)), "\(v.detail.frame) \(v.textField!.frame)"); XCTAssertTrue(v.bounds.contains(v.detail.frame))
    }

    /// The search narrows the instruments too, and a name that only the instrument has finds its recordings.
    func testTheSearchNarrowsTheSidebar() async throws {
        var c = Catalog(); let l = BankLibrary.holding([BankIndex(url: URL(fileURLWithPath: "/nowhere/RAM01.PCM"), stamp: FileStamp(size: 1, modified: 1), samples: [], missing: [])])
        for (i, n) in ["Flute C3", "Flute C4", "GP C3", "GP C4", "Kick"].enumerated() { c.recordings.append(Recording(left: SampleRef(bank: 0, sample: i), name: n, rate: 44100, frames: 44100)) }
        c.groups = [RecordingGroup(id: "f", kind: .instrument, name: "Flute", members: [0, 1]), RecordingGroup(id: "p", kind: .keyMap, name: "Grand Piano", members: [2, 3]), RecordingGroup(id: "k", kind: .slices, name: "Kit", members: [4], missing: [1, 2])]
        library.install(LibraryRows(c, l), l)
        func left() -> [String] { (library.side.shown(library.side.instruments) + library.side.shown(library.side.loops)).map(\.name) }
        XCTAssertEqual(left(), ["Grand Piano", "Flute", "Kit"])
        library.search = "flu"; XCTAssertEqual(left(), ["Flute"]); XCTAssertEqual(names, ["Flute C3", "Flute C4"])
        library.search = "piano"; XCTAssertEqual(left(), ["Grand Piano"]); XCTAssertEqual(names, ["GP C3", "GP C4"], "found by the name of their instrument")
        library.search = "gp c4"; XCTAssertEqual(left(), ["Grand Piano"]); XCTAssertEqual(names, ["GP C4"])
        // The chosen line stays, or nothing would say what the list shows.
        library.side.places = [.group("f")]; XCTAssertEqual(left(), ["Grand Piano", "Flute"]); XCTAssertEqual(names, [])
        library.clearFilters(); XCTAssertEqual(left().count, 3)
        let w = offscreen(NSSize(width: 220, height: 500), LibrarySidebar(side: library.side, library: library)); defer { w.close() }
        library.side.open = [.loops, .instruments]; settle(w)
        let o = library.sidebar.outline, row = try XCTUnwrap((0..<o.numberOfRows).first { (o.item(atRow: $0) as? SidebarNode)?.name == "Kit" }), v = try XCTUnwrap(o.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
        XCTAssertEqual(v.count.stringValue, ""); XCTAssertEqual(v.detail.stringValue, "1 of 3 slices · RAM01", "the mark stands before words, not before the number of recordings"); XCTAssertFalse(v.warning.isHidden)
        v.layoutSubtreeIfNeeded(); XCTAssertEqual(v.warning.frame.minX, v.textField!.frame.minX, accuracy: 3); XCTAssertLessThan(v.warning.frame.maxX, v.detail.frame.minX + 3)
        library.side.places = [.all]; library.search = "piano"; settle(w); XCTAssertFalse((0..<o.numberOfRows).contains { (o.item(atRow: $0) as? SidebarNode)?.name == "Flute" })
    }

    /// One recording named like a note says nothing about the others.
    func testAFolderHasKeysOnlyIfAllItsRecordingsDo() async throws {
        _ = try await open([(1...9).map { .init(name: "Crash Hit \($0)") } + [.init(name: "Crash Hit A1")], [.init(name: "Harp C3"), .init(name: "Harp G3"), .init(name: "Harp E4")]])
        let all = library.side.folders + library.side.instruments
        XCTAssertEqual(all.first { $0.name == "Crash Hit" }?.count, 10); XCTAssertEqual(all.first { $0.name == "Crash Hit" }?.detail, "RAM01")
        XCTAssertEqual(all.first { $0.name == "Harp" }?.detail, "C3–E4 · RAM02")
    }

    // MARK: Waveforms

    /// A waveform that is not there yet once looked like a silent recording.
    func testWaitingDoesNotLookLikeSilence() throws {
        func rows(_ peaks: [Int8]?, isAway: Bool = false) throws -> Set<Int> {
            let v = WaveCell(frame: NSRect(x: 0, y: 0, width: 130, height: 24)); v.isAway = isAway; v.peaks = peaks
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 130, pixelsHigh: 24, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            v.cacheDisplay(in: v.bounds, to: rep)
            return Set((0..<24).filter { y in (0..<130).contains { (rep.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.05 } })
        }
        let silent = try rows([Int8](repeating: 0, count: 96)), waiting = try rows(nil), failed = try rows([]), away = try rows(nil, isAway: true)
        XCTAssertLessThanOrEqual(silent.count, 2, "silence is a line"); XCTAssertGreaterThan(waiting.count, 12); XCTAssertGreaterThan(failed.count, 4); XCTAssertNotEqual(waiting, failed); XCTAssertGreaterThan(away.count, 4); XCTAssertNotEqual(away, waiting)
    }
    /// In the list to check, news from the search comes twice a second. Each time the waveforms on screen were given up and begun again.
    func testNewsDoesNotHoldUpTheWaveforms() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        _ = try await open([(0..<6).map { .init(name: "S\($0)", codes: true, frames: 24_000, seed: $0) }]); library.pauseSecondPass(); settle(w)
        XCTAssertEqual(library.list.visibleRows.count, 6)
        let end = Date().addingTimeInterval(30)
        while library.isDrawing, Date() < end { library.drawVisible(); try await Task.sleep(for: .milliseconds(150)) }
        XCTAssertFalse(library.isDrawing)
    }
    /// What needs no search comes first, whatever stands above it, and the next screen is ready too.
    func testQuickWaveformsComeFirst() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        library.list.table.rowHeight = 24
        _ = try await open([(0..<6).map { .init(name: "Packed \($0)", codes: true, frames: 60_000, seed: $0) } + (0..<60).map { .init(name: "Plain \($0)", frames: 2000) }]); settle(w)
        let here = library.list.visibleRows.map { library.rows.catalog.recordings[Int($0)] }
        XCTAssertTrue(here.contains(where: \.isCompressed)); XCTAssertTrue(here.contains { !$0.isCompressed }); XCTAssertTrue(library.isDrawing)
        await until("the plain ones") { here.allSatisfy { $0.isCompressed || library.outlines[$0.left] != nil } }
        XCTAssertTrue(here.contains { library.outlines[$0.left] == nil }, "none waits for a search")
        await until("the rest", 60) { !library.isDrawing && library.list.rows(ahead: 1).allSatisfy { library.outlines[library.rows.catalog.recordings[Int($0)].left] != nil } }
        XCTAssertGreaterThan(library.list.rows(ahead: 1).count, here.count)
    }
    func testChoosingARowDoesNotLoseWaveforms() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        library.playOnSelect = false
        _ = try await open([(0..<20).map { .init(name: "S\($0)", codes: $0 % 2 == 0, frames: 12_000, seed: $0) }]); settle(w)
        for i in 0..<8 { select([i]); try await Task.sleep(for: .milliseconds(120)) }
        await until("all on screen", 60) { !library.isDrawing }
    }
    private var unread: Int { library.list.visibleRows.filter { library.outlines[library.rows.catalog.recordings[Int($0)].left] == nil }.count }
    /// Choosing a row stops the drawing of the others. It goes on whatever comes of the choice: a bank that can't be read, or nothing chosen after all.
    func testAFailedOrShortChoiceDoesNotLoseWaveforms() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        library.playOnSelect = false
        let f = try await open([(0..<150).map { .init(name: "S\($0)", frames: 20_000) }, [.init(name: "Bad")], (0..<150).map { .init(name: "T\($0)", frames: 20_000) }])
        await until("the second look", 60) { library.side.work == nil }; settle(w)
        try FileManager.default.removeItem(at: f.banks[1])
        library.list.table.scrollRowToVisible(155); select([150]); XCTAssertGreaterThan(unread, 5)
        await until("the reason") { library.focus?.problem != nil }
        await until("the rows around it") { unread == 0 }
        XCTAssertTrue(library.isConnected)
        library.list.table.scrollRowToVisible(280); select([275]); select([]); XCTAssertGreaterThan(unread, 5)
        await until("the rows after a short choice") { unread == 0 }
        // A recording that is not in the list any more, as after a search.
        library.list.table.scrollRowToVisible(60); settle(w); library.search = "T"; library.list.table.scrollRowToVisible(60); settle(w); library.listen(to: 0, play: false)
        await until("the rows below a hidden choice") { unread == 0 }
    }
    /// Nothing is being read while the disk is away, so nothing may ask for patience.
    func testAMissingDiskIsNotStillReading() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        library.playOnSelect = false
        _ = try await open([(0..<60).map { .init(name: "S\($0)", codes: true, frames: 60_000, seed: $0) }]); settle(w)
        let pcm = dir.appendingPathComponent("PCM"), away = dir.appendingPathComponent("away")
        try FileManager.default.moveItem(at: pcm, to: away)
        select([3]); await until("the message") { !library.isConnected }; settle(w)
        /// All that the table holds, also just outside the window.
        func cells() -> [WaveCell] { let t = library.list.table, c = t.column(withIdentifier: .init("wave")); var out: [WaveCell] = []; t.enumerateAvailableRowViews { v, _ in if let x = v.view(atColumn: c) as? WaveCell { out.append(x) } }; return out }
        let open = cells().filter { $0.peaks == nil }
        XCTAssertGreaterThan(open.count, 5); XCTAssertEqual(Set(open.map(\.toolTip)), ["Not read. The disk is not connected."])
        XCTAssertNotNil(library.focus?.problem, "the preview does not wait either")
        try FileManager.default.moveItem(at: away, to: pcm)
        library.reconnect(); await until("back") { library.isConnected }; settle(w)
        XCTAssertFalse(cells().contains { $0.toolTip == "Not read. The disk is not connected." })
    }
    /// The disk can go while the chosen recording is still being read, and another row can be the one to notice.
    func testAPreviewDoesNotWaitForAMissingDisk() async throws {
        _ = try await open([[.init(name: "A")], [.init(name: "B")]]); await until("the second look") { library.side.work == nil }
        library.playOnSelect = false; library.listen(to: 0, play: false)
        XCTAssertNil(library.focus?.zone); library.lost()
        XCTAssertEqual(library.focus?.problem, "“Set” is not connected.")
    }

    // MARK: What the list to check says

    /// Every recording is on the list, so the number of rows does not change and nothing else asks for a new picture.
    func testTheExplanationComesAndGoesWithTheList() async throws {
        library.playOnSelect = false; library.stopAsking()
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        _ = try await open([(0..<14).map { .init(name: "S\($0)", codes: true, frames: 300 + $0 * 40, seed: $0) }]); library.stopAsking()
        await until("the second look", 60) { library.side.work == nil }
        library.learn(Dictionary(uniqueKeysWithValues: library.rows.catalog.recordings.map { ($0.left, .init(.check)) }))
        try await Task.sleep(for: .milliseconds(300)); settle(w)
        XCTAssertEqual(library.side.checks, library.shownCount); let whole = library.list.scroll.frame.height
        library.side.places = [.check]; try await Task.sleep(for: .milliseconds(100)); settle(w)
        XCTAssertLessThan(library.list.scroll.frame.height, whole - 20, "the explanation is there")
        library.side.places = [.all]; try await Task.sleep(for: .milliseconds(100)); settle(w)
        XCTAssertEqual(library.list.scroll.frame.height, whole, "and gone")
    }
    /// The rest of the window goes by the place as well, such as Keep and Next, or what New Multisample is about.
    func testAnotherPlaceAndOrderAreNews() async throws {
        _ = try await checkList()
        var news = 0; let watch = library.objectWillChange.sink { news += 1 }; defer { watch.cancel() }
        XCTAssertTrue(library.isByDoubt); XCTAssertTrue(LibraryCheckIntro.worth(byDoubt: library.isByDoubt).contains("The most doubtful come first."))
        library.sort = (.name, true); XCTAssertGreaterThan(news, 0)
        XCTAssertFalse(library.isByDoubt); XCTAssertFalse(LibraryCheckIntro.worth(byDoubt: library.isByDoubt).contains("come first"))
        for x in [true, false] { XCTAssertFalse(LibraryCheckIntro.worth(byDoubt: x).contains("this list"), "the numbers go by doubt, not by place") }
        // A group with just as many rows.
        var c = library.rows.catalog; c.groups = [RecordingGroup(id: "g", kind: .folder, name: "All", members: Array(c.recordings.indices))]
        library.side.places = [.all]; library.install(LibraryRows(c, library.library!), library.library!)
        news = 0; library.side.places = [.group("g")]; XCTAssertGreaterThan(news, 0)
    }
    func testABrokenKeyMapIsNotAskedForAgain() async throws {
        let f = try MadeUp.folder(dir, [(0..<3).map { .init(name: "S\($0)", codes: true, frames: 400, seed: $0) }]), map = dir.appendingPathComponent("MULTISMP/RAM.KMP")
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }
        XCTAssertEqual(library.keyMapState, .missing); XCTAssertTrue(LibraryCheckIntro.settling(.missing).contains("open the whole set"))
        try FileManager.default.createDirectory(at: map.deletingLastPathComponent(), withIntermediateDirectories: true); try Data([1, 2, 3, 4]).write(to: map)
        library.open(f, title: "Set"); XCTAssertEqual(library.keyMapState, .waiting); await until("reading") { library.state == .ready }
        XCTAssertEqual(library.keyMapState, .broken); XCTAssertFalse(library.asksForSet)
        XCTAssertTrue(LibraryCheckIntro.settling(.broken).contains("could not be read")); XCTAssertFalse(LibraryCheckIntro.settling(.broken).contains("open the whole set"))
        try Data(MadeUp.keyMap([.init(name: "S0", id: 1 << 32 | 1, numbers: (1.5, -0.7))], [])).write(to: map)
        library.open(f, title: "Set"); await until("reading") { library.state == .ready }; XCTAssertEqual(library.keyMapState, .read)
    }
    /// The help on the mark and the line above the list are about the same recordings.
    func testTheWarningsAgree() {
        let help = LibraryPreview.words(.init(.check)).1
        XCTAssertTrue(help.contains("not certain")); XCTAssertTrue(help.contains("it can be wrong")); XCTAssertFalse(help.contains("before you use it"))
        XCTAssertTrue(LibraryCheckIntro.lead(100, more: false).contains("some will be wrong"))
    }

    func testTheListToCheckIsExplained() async throws {
        let w = offscreen(NSSize(width: 1000, height: 648), LibraryView(library: library)); defer { w.close() }
        let size = w.frame.size
        _ = try await checkList(); settle(w)
        let row = library.list.scroll.frame.height
        XCTAssertFalse(library.explainsChecks, "one sentence, the rest on request")
        library.explainsChecks = true; settle(w); XCTAssertEqual(w.frame.size, size); XCTAssertGreaterThanOrEqual(library.list.scroll.frame.height, 200, "the list keeps its room at the smallest size")
        XCTAssertGreaterThan(row, library.list.scroll.frame.height + 40)
        let next = LibraryModel(auditioner: Auditioner(silent: true), defaults: settings); XCTAssertTrue(next.explainsChecks, "it stays as it was left"); next.explainsChecks = false
    }

    func testFoldingUpKeepsThePlace() async throws {
        let (r, l) = MadeUp.rows(10_000); library.install(r, l)
        let w = offscreen(NSSize(width: 240, height: 500), LibrarySidebar(side: library.side, library: library)); defer { w.close() }
        settle(w)
        let o = library.sidebar.outline, group = o.item(atRow: 2)
        o.expandItem(group); settle(w)
        o.selectRowIndexes([3], byExtendingSelection: false); await until("the group") { library.shownCount == 13 }; settle(w)
        let place = library.side.places
        o.collapseItem(group); try await Task.sleep(for: .milliseconds(100)); settle(w)
        XCTAssertEqual(library.side.places, place); XCTAssertEqual(library.shownCount, 13); XCTAssertFalse(library.side.open.contains(.instruments))
        o.expandItem(group); settle(w); XCTAssertEqual(o.selectedRowIndexes, [3], "the mark is back")
        // Another line can still be chosen from there.
        o.collapseItem(group); settle(w); o.selectRowIndexes([1], byExtendingSelection: false); await until("everything") { library.side.places == [.all] }
        XCTAssertEqual(library.shownCount, 10_000)
    }
    func testCopiesDoNotHideHowSureTheSoundIs() {
        XCTAssertEqual(LibraryPreview.sound(.init(.check), copies: ["RAM02"])?.text, "Check by ear · Also in RAM02")
        XCTAssertEqual(LibraryPreview.sound(nil, copies: ["A", "B", "C"])?.text, "Also in A, B and 1 more"); XCTAssertEqual(LibraryPreview.sound(.init(.recovered, pick: .byEar), copies: [])?.text, "Chosen by ear")
        XCTAssertNil(LibraryPreview.sound(nil, copies: []))
    }
    func testRecordingsForOneKeyAreMarked() throws {
        func proposal(_ notes: [Int]) -> LibraryProposal {
            let r = notes.indices.map { Recording(left: SampleRef(bank: 0, sample: $0), name: "S\($0)", rate: 44100, frames: 10) }
            let clips = Dictionary(uniqueKeysWithValues: r.indices.map { i -> (SampleRef, LibraryProposal.Clip) in
                let z = Zone(name: "S", sampleRate: 44100, channels: [[Float](repeating: 0, count: 10)])
                var g = RootGuess(z, note: notes[i]); g.doubt = nil
                return (r[i].id, .init(zone: z, standing: nil, root: g))
            })
            return LibraryProposal(place: .newMultisample, catalog: Catalog(), group: nil, clips: clips, failures: [], bankNames: ["A"], marked: { _ in false }, order: r)
        }
        XCTAssertTrue(proposal([36, 48, 60, 72]).lines.allSatisfy(\.doubts.isEmpty))
        // A hundred on the same key, and one whose keys they take.
        var p = proposal([Int](repeating: 60, count: 100) + [64])
        XCTAssertEqual(p.lines.prefix(100).filter { $0.doubts == ["Same root key as another recording"] }.count, 99); XCTAssertEqual(p.lines[0].doubts, []); XCTAssertEqual(p.lines[100].doubts, ["Far from its root key"])
        p.includeDoubtful(false)
        XCTAssertEqual(p.lines.filter(\.included).map(\.id.sample), [0, 100]); XCTAssertEqual(p.multisamples[0].zones.map(\.high), [62, 127]); XCTAssertTrue(p.lines[100].doubts.isEmpty)
        p.includeDoubtful(true); XCTAssertEqual(p.includedCount, 101)
        // Who stays decides who is marked.
        var q = proposal([60, 60]); q.include(q.lines[0].id, false); XCTAssertEqual(q.lines[1].doubts, [])
    }
    func testAnInstrumentWithoutNotesStillGetsKeys() {
        let r = (0..<3).map { Recording(left: SampleRef(bank: 0, sample: $0), name: "S\($0)", rate: 44100, frames: 10) }
        var c = Catalog(); c.recordings = r
        let g = RecordingGroup(id: "g", kind: .instrument, name: "S", members: [0, 1, 2]), z = Zone(name: "S", sampleRate: 44100, channels: [[Float](repeating: 0, count: 10)])
        let p = LibraryProposal(place: .newMultisample, catalog: c, group: g, clips: Dictionary(uniqueKeysWithValues: r.map { ($0.id, .init(zone: z, standing: nil, root: RootGuess(z, note: nil))) }), failures: [], bankNames: ["A"], marked: { _ in false }, order: r)
        XCTAssertEqual(p.zoneCount, 3); XCTAssertTrue(p.lines.allSatisfy { !$0.zones.isEmpty })
    }
    private func twoPairs() async throws -> [SampleRef] {
        _ = try await open([(0..<2).map { .init(name: "Room \($0)", hz: 200) }, (0..<2).map { .init(name: "Room \($0)", hz: 300) }])
        await until("the second look") { library.side.work == nil }
        var c = library.rows.catalog
        c.recordings = (0..<2).map { Recording(left: SampleRef(bank: 0, sample: $0), right: SampleRef(bank: 1, sample: $0), pairing: .probablePair, name: "Room \($0)", rate: 44100, frames: 4000) }; c.groups = []
        library.install(LibraryRows(c, library.library!), library.library!)
        return c.recordings.map(\.left)
    }
    private var leftBanks: [Int] { library.rows.catalog.recordings.map(\.left.bank) }
    func testQuickCorrectionsAllCount() async throws {
        _ = try await twoPairs()
        select([0]); library.swapSides(); select([1]); library.swapSides()
        await until("both") { leftBanks == [1, 1] }
        // Twice is back where it was.
        library.swapSides(); library.swapSides(); library.swapSides(); await until("once more") { leftBanks == [1, 0] }
        try await Task.sleep(for: .milliseconds(100)); XCTAssertEqual(leftBanks, [1, 0])
    }
    func testACorrectionKeepsAListThatCameMeanwhile() async throws {
        _ = try await twoPairs()
        // The correction is being worked out when the new list comes.
        select([0]); library.swapSides(); await Task.yield()
        var better = library.rows.catalog; better.groups = [RecordingGroup(id: "g", kind: .folder, name: "Rooms", members: [0, 1])]
        library.install(LibraryRows(better, library.library!), library.library!)
        await until("the correction") { leftBanks == [1, 0] }; XCTAssertEqual(library.rows.catalog.groups.count, 1)
    }

    func testCopiesThatAreTheOtherSideAreNotWaste() throws {
        func s(_ n: String) -> BankSample { BankSample(name: n, id: 0, encoding: .pcm16Little, rate: 44100, frames: 100, loopStart: 0, loopEnd: 0, chunk: 0, audio: 0, audioBytes: 200) }
        func ref(_ i: Int) -> SampleRef { SampleRef(bank: 0, sample: i) }
        let l = BankLibrary.holding([BankIndex(url: dir, stamp: FileStamp(size: 0, modified: 0), samples: [s("Pad L"), s("Pad R"), s("Pad L"), s("Hit"), s("Hit"), s("Oh L"), s("Oh R")], missing: [])])
        var c = Catalog(), a = Recording(left: ref(0), right: ref(1), pairing: .pair, name: "Pad", rate: 44100, frames: 100), b = Recording(left: ref(3), name: "Hit", rate: 44100, frames: 100), o = Recording(left: ref(5), pairing: .otherSideMissing, name: "Oh", rate: 44100, frames: 100)
        a.copies = [ref(1), ref(2)]; b.copies = [ref(4)]; o.copies = [ref(6)]
        c.recordings = [a, b, o]
        let r = LibraryRows(c, l)
        XCTAssertEqual(r.spare.count, 2); XCTAssertEqual(r.spare.bytes, 400); XCTAssertEqual(r.copyRows, [0, 1]); XCTAssertEqual(r.rowOf[ref(2)], 0); XCTAssertEqual(r.bankCounts, [3])
    }

    func testSecondaryTextCanBeRead() {
        func light(_ c: NSColor) -> Double {
            func f(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let base = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)!, text = NSColor.quiet.usingColorSpace(.sRGB)!
                for (what, b) in [("list", NSColor.textBackgroundColor), ("stripe", NSColor.alternatingContentBackgroundColors[1]), ("window", .windowBackgroundColor), ("chosen", .unemphasizedSelectedContentBackgroundColor)] {
                    let raw = b.usingColorSpace(.sRGB)!, under = base.blended(withFraction: raw.alphaComponent, of: raw.withAlphaComponent(1))!
                    let over = under.blended(withFraction: text.alphaComponent, of: text.withAlphaComponent(1))!, x = [light(over), light(under)].sorted(), ratio = (x[1] + 0.05) / (x[0] + 0.05)
                    print("CONTRAST \(name.rawValue) \(what): \(String(format: "%.2f", ratio))")
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name.rawValue) \(what)")
                }
            }
        }
    }
}
