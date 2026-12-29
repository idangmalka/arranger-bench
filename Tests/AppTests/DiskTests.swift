@testable import ArrangerBench
@testable import BenchCore
import XCTest

/// Run by scripts/disk-tests.sh, which mounts small FAT32/exFAT images and passes their folder in BUG_VOLUME.
final class DiskBugs: XCTestCase {
    var vol: URL!
    override func setUpWithError() throws {
        guard let v = ProcessInfo.processInfo.environment["BUG_VOLUME"] else { throw XCTSkip("needs BUG_VOLUME") }
        vol = URL(fileURLWithPath: v)
    }
    /// Straight from the disk: FileManager's lists leave “._” files out, so a test that asks it can never find one.
    func tree(_ u: URL) -> [String] {
        guard let d = opendir(u.path) else { return [] }
        defer { closedir(d) }
        var out: [String] = []
        while let e = readdir(d) {
            let n = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if n == "." || n == ".." || n.contains("fsevents") { continue }
            out.append(n)
            if e.pointee.d_type == DT_DIR { out += tree(u.appendingPathComponent(n)).map { n + "/" + $0 } }
        }
        return out.sorted()
    }

    func test1ProjectSavesTwiceAndReopens() throws {
        let u = vol.appendingPathComponent("p.abench")
        var p = Project(banks: [Multisample(name: "x", zones: [smallZone("a"), smallZone("b")])], style: .template(), model: .pa5x)
        try p.save(to: u); p.banks[0].name = "second"; try p.save(to: u)
        let r = try Project.open(u)
        XCTAssertEqual(r.project.banks[0].name, "second"); XCTAssertEqual(r.warnings, [])
        // Known by its mark on this disk too, and nobody else's save is replaced.
        XCTAssertNoThrow(try p.save(to: u, expecting: r.id)); XCTAssertThrowsError(try p.save(to: u, expecting: r.id))
        XCTAssertFalse(tree(u).contains { $0.hasSuffix(".new") })
        print("TREE after project:", tree(vol))
        try FileManager.default.removeItem(at: u)
    }
    func test2ExportLeavesNoHiddenCompanions() throws {
        let plan = try SamplePlan.make([Multisample(name: "Piano", zones: [smallZone("a")])], .korg, .pa5x, name: "Piano")
        _ = try Exporter.write(plan.files, sheet: "x", into: vol)
        print("TREE after export:", tree(vol))
        XCTAssertEqual(tree(vol).filter { ($0 as NSString).lastPathComponent.hasPrefix("._") }, [])
        for t in try FileManager.default.contentsOfDirectory(atPath: vol.path) where t.hasPrefix("PIANO") { try FileManager.default.removeItem(at: vol.appendingPathComponent(t)) }
    }
    /// Every way out of the app, on a disk that cannot hold what macOS notes about a file.
    @MainActor func test6NoExportLeavesHiddenFiles() async throws {
        let fm = FileManager.default, top = vol.appendingPathComponent("out"), src = fm.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString)")
        try fm.createDirectory(at: top, withIntermediateDirectories: true); Companion.remove(for: top)
        defer { try? fm.removeItem(at: top); try? fm.removeItem(at: src) }
        var hit = smallZone("Kick", frames: 300); hit.low = 36; hit.high = 36
        for f in SampleFormat.allCases { for n in 1...2 {
            let list = (1...n).map { Multisample(name: "Set \($0)", zones: [hit]) }, p = try SamplePlan.make(list, f, .pa5x, name: "Bank")
            _ = try Exporter.write(p.files, sheet: p.sheet("Bank", .pa5x), into: top)
        } }
        var s = Style.template(); s.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 90, key: 40, velocity: 90)]
        _ = try Exporter.write([("Style.mid", s.midi(for: .pa5x).data())], sheet: s.sheet(for: .pa5x), into: top)
        _ = try Exporter.write([("Waltz.SET/STYLE/USER01.STY", Data([1]))], sheet: "x", into: top)
        let m = AppModel(), one = top.appendingPathComponent("one.mid")
        m.show(s, notes: []); m.pickPartURL = { one }; m.exportPart()
        XCTAssertTrue(fm.fileExists(atPath: one.path))
        _ = try KeyboardTestKit(for: .pa5x).write(into: top)
        // Many at once, as the Library writes them.
        let l = try await BankLibrary.index(try MadeUp.folder(src, (0..<2).map { b in (0..<40).map { .init(name: "B\(b) S\($0)", frames: 600) } }).banks)
        let rows = l.refs.map { let s = l[$0]; return Recording(left: $0, name: s.name, rate: s.rate, frames: s.frames, isCompressed: s.encoding == .compressed8) }
        var o = LibraryExport.Options(); o.folderPerBank = true
        let r = await LibraryExport.run(LibraryExport.plan(rows, in: l, o), audio: LibraryAudio(library: l, store: SampleStore(), keyMap: nil, cache: nil), into: try LibraryExport.newFolder("WAV", in: top))
        XCTAssertEqual(r.written, 80); XCTAssertTrue(r.hasIndex)
        let all = tree(top), hidden = all.filter { ($0 as NSString).lastPathComponent.hasPrefix(".") }
        print("TREE root:", tree(vol).filter { !$0.contains("/") }, "files:", all.count, "hidden:", hidden.count, hidden.prefix(4))
        XCTAssertGreaterThan(all.count, 120); XCTAssertEqual(hidden, [])
    }
    /// The kernel keeps a tag in the second file here. It must survive, and go with nothing else.
    func test7ATagOutlivesAnExport() throws {
        let u = vol.appendingPathComponent("tag.mid"), key = "com.apple.metadata:_kMDItemUserTags"
        defer { try? FileManager.default.removeItem(at: u) }
        try Data([1]).write(to: u); setxattr(u.path, "com.apple.quarantine", "0081;0;x;", 9, 0, 0)
        let own = try XCTUnwrap(Companion.diskKeepsNotes(vol))
        XCTAssertEqual(tree(vol).contains("._tag.mid"), !own)
        Companion.remove(for: u); XCTAssertFalse(tree(vol).contains("._tag.mid"))
        XCTAssertEqual(setxattr(u.path, key, "x", 1, 0, 0), 0); Companion.remove(for: u)
        XCTAssertEqual(getxattr(u.path, key, nil, 0, 0, 0), 1); XCTAssertEqual(tree(vol).contains("._tag.mid"), !own)
    }
    func test3FullDiskLeavesNothingHalfWritten() throws {
        let before = Set(tree(vol))
        let big = (0..<20).map { i -> Zone in var z = smallZone("s\(i)", frames: 1_000_000); z.low = i; z.high = i; z.root = i; return z }
        let plan = try SamplePlan.make([Multisample(name: "Big", zones: big)], .korg, .pa5x, name: "Big")
        XCTAssertThrowsError(try Exporter.write(plan.files, sheet: "x", into: vol)) { print("ERROR:", $0.localizedDescription) }
        let left = Set(tree(vol)).subtracting(before).sorted()
        XCTAssertEqual(left, [], "left behind on the stick")
        try? FileManager.default.removeItem(at: vol.appendingPathComponent("BIG"))
    }
    func test5ARenameWritesNoAudio() throws {
        let u = vol.appendingPathComponent("r.abench")
        var p = Project(banks: [Multisample(name: "old", zones: (0..<8).map { smallZone("s\($0)", frames: 500_000 + $0) })], style: .template(), model: .pa5x)
        try p.save(to: u)
        // 16 MB of audio is there, and a second copy of it would not fit.
        let filler = vol.appendingPathComponent("filler"), free = try vol.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity!
        if free > 3 << 20 { try Data(count: free - 3 << 20).write(to: filler) }
        defer { try? FileManager.default.removeItem(at: filler); try? FileManager.default.removeItem(at: u) }
        p.banks[0].zones[0].name = "renamed"
        let t = Date(); try p.save(to: u); print("TREE rename took", Date().timeIntervalSince(t))
        XCTAssertEqual(try Project.open(u).project, p)
    }
    func test4FullDiskKeepsTheOldProject() throws {
        let u = vol.appendingPathComponent("q.abench")
        var p = Project(banks: [Multisample(name: "old", zones: [smallZone("a")])], style: .template(), model: .pa5x)
        try p.save(to: u)
        p.banks[0].name = "new"; p.banks[0].zones = (0..<10).map { smallZone("s\($0)", frames: 1_000_000 + $0) }
        XCTAssertThrowsError(try p.save(to: u)) { print("ERROR:", $0.localizedDescription) }
        XCTAssertEqual(try Project.open(u).project.banks[0].name, "old")
        print("TREE after failed save:", tree(vol))
        try FileManager.default.removeItem(at: u)
    }
}
