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
    func tree(_ u: URL) -> [String] { (FileManager.default.enumerator(atPath: u.path)?.allObjects as? [String] ?? []).filter { !$0.contains("fsevents") }.sorted() }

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
