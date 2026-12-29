@testable import BenchCore
import XCTest

/// A file that was not written again keeps its number.
func sizesByInode(_ folder: URL) throws -> [UInt64: Int] {
    try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: folder.path).map {
        var s = stat(); stat(folder.path + "/" + $0, &s); return (s.st_ino, Int(s.st_size))
    })
}

final class RecoveryStoreTests: XCTestCase {
    var base: URL!
    override func setUp() { base = FileManager.default.temporaryDirectory.appendingPathComponent("rec-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: base) }
    func work(_ n: String, frames: Int = 2000) -> Project { Project(banks: [Multisample(name: n, zones: [smallZone(n, frames: frames)])], style: .template(), model: .pa5x) }
    func write(_ s: RecoveryStore, _ p: Project) -> Bool {
        let e = expectation(description: "w"); nonisolated(unsafe) var ok = false
        s.write(p) { ok = $0; e.fulfill() }
        wait(for: [e], timeout: 20); return ok
    }
    /// What a crash leaves: the folder, with nobody holding its lock.
    static func copy(_ s: RecoveryStore, into base: URL) throws -> URL {
        let to = base.appendingPathComponent("Recovery/dead-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: s.url.deletingLastPathComponent(), to: to); return to
    }

    func testRunningCopiesNeverSeeOrTouchEachOther() throws {
        let a = RecoveryStore(base: base), b = RecoveryStore(base: base)
        XCTAssertTrue(write(a, work("A"))); XCTAssertTrue(write(b, work("B")))
        XCTAssertTrue(a.orphans().isEmpty); XCTAssertTrue(b.orphans().isEmpty)
        b.clear(); b.end()
        XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "A")
    }
    func testACrashedCopyIsOfferedOnceAndAdopted() throws {
        let a = RecoveryStore(base: base); XCTAssertTrue(write(a, work("A"))); _ = try Self.copy(a, into: base); a.end()
        let b = RecoveryStore(base: base), c = RecoveryStore(base: base)
        let o = b.orphans(); XCTAssertEqual(o.count, 1)
        XCTAssertTrue(c.orphans().isEmpty, "two copies starting together must not both restore it")
        b.adopt(o[0])
        XCTAssertEqual(try Project.open(b.url).project.banks[0].name, "A", "still safe on disk after restoring")
        XCTAssertTrue(c.orphans().isEmpty)
        XCTAssertTrue(write(b, work("A2"))); XCTAssertEqual(try Project.open(b.url).project.banks[0].name, "A2")
        b.end(); XCTAssertTrue(c.orphans().isEmpty)
    }
    func testAskAgainLaterKeepsIt() throws {
        let a = RecoveryStore(base: base); XCTAssertTrue(write(a, work("A"))); _ = try Self.copy(a, into: base); a.end()
        let b = RecoveryStore(base: base); XCTAssertEqual(b.orphans().count, 1); b.end()
        XCTAssertEqual(RecoveryStore(base: base).orphans().count, 1)
    }
    func testAWriteFinishingAfterSaveLeavesNothing() throws {
        let a = RecoveryStore(base: base), e = expectation(description: "w")
        a.write(work("big", frames: 20_000_000)) { XCTAssertFalse($0); e.fulfill() }
        Thread.sleep(forTimeInterval: 0.02); a.clear()
        wait(for: [e], timeout: 30)
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.path))
    }
    func testTheNewestOfManyWritesWins() throws {
        let a = RecoveryStore(base: base)
        for i in 0..<10 { a.write(work("n\(i)", frames: 200_000)) { _ in } }
        XCTAssertTrue(write(a, work("last"))); XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "last")
    }
    func testAnImportCutShortIsStillOffered() throws {
        // What is left if the app ends between the two renames of an import.
        let hidden = base.appendingPathComponent("Recovery/.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try work("old").save(to: hidden.appendingPathComponent("Recovery.abench"))
        let empty = base.appendingPathComponent("Recovery/.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let a = RecoveryStore(base: base), b = RecoveryStore(base: base), o = a.orphans()
        XCTAssertEqual(o.count, 1); XCTAssertTrue(b.orphans().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: empty.path), "another copy may be making this one right now")
        a.adopt(o[0]); XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "old")
        XCTAssertTrue(write(a, work("new"))); XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "new")
    }
    func testNoPlaceForCopiesIsReportedAndTriedAgain() throws {
        try Data("a file, where the folder should be".utf8).write(to: base)
        let a = RecoveryStore(base: base)
        XCTAssertNotNil(a.failure); XCTAssertFalse(write(a, work("A"))); XCTAssertNotNil(a.failure); XCTAssertTrue(a.orphans().isEmpty)
        a.clear(); a.end(); a.importLegacy()
        try FileManager.default.removeItem(at: base)
        XCTAssertTrue(write(a, work("A"))); XCTAssertNil(a.failure)
        XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "A")
        // The folder goes away while the app runs.
        try FileManager.default.removeItem(at: base)
        try Data().write(to: base)
        XCTAssertFalse(write(a, work("B"))); XCTAssertNotNil(a.failure)
        try FileManager.default.removeItem(at: base)
        XCTAssertTrue(write(a, work("B"))); XCTAssertNil(a.failure); XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "B")
        // Deleted between two writes, the whole folder or only the lock in it.
        try FileManager.default.removeItem(at: base.appendingPathComponent("Recovery"))
        XCTAssertTrue(write(a, work("C"))); XCTAssertEqual(try Project.open(a.url).project.banks[0].name, "C")
        let at = a.url, lock = at.deletingLastPathComponent().appendingPathComponent("lock")
        try FileManager.default.removeItem(at: lock)
        XCTAssertTrue(write(a, work("D"))); XCTAssertEqual(a.url, at); XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
        XCTAssertTrue(RecoveryStore(base: base).orphans().isEmpty, "it must be held again")
    }
    func testOnlyNewAudioIsWritten() throws {
        let a = RecoveryStore(base: base); var p = work("A", frames: 100_000)
        func files() throws -> [UInt64: Int] { try sizesByInode(a.url.appendingPathComponent("Audio")) }
        XCTAssertTrue(write(a, p)); let first = try files()
        p.banks[0].name = "B"; XCTAssertTrue(write(a, p)); XCTAssertEqual(try files(), first)
        p.banks[0].zones.append(smallZone("more", frames: 300)); XCTAssertTrue(write(a, p))
        XCTAssertEqual(try files().count, 2); XCTAssertTrue(try files().keys.contains(first.keys.first!))
        a.clear(); XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.path))
        XCTAssertTrue(write(a, p)); XCTAssertEqual(try Project.open(a.url).project, p)
    }
    func testClearingWhileWritingNeverLeavesACopy() throws {
        let a = RecoveryStore(base: base), p = work("A", frames: 400_000); var q = p
        XCTAssertTrue(write(a, p))
        q.banks[0].zones = (0..<12).map { smallZone("s", frames: 200_000 + $0) }
        for i in 0..<30 {
            let e = expectation(description: "w")
            a.write(i % 2 == 0 ? q : p) { _ in e.fulfill() }
            Thread.sleep(forTimeInterval: Double(i) * 0.002); a.clear()
            wait(for: [e], timeout: 30)
            XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.path)); XCTAssertNil(a.failure)
        }
    }
    func testOldSharedFileIsImportedOnce() throws {
        let a = RecoveryStore(base: base), b = RecoveryStore(base: base)
        try work("old").save(to: base.appendingPathComponent("Recovery.abench"))
        a.importLegacy(); b.importLegacy()
        let o = a.orphans(); XCTAssertEqual(o.count, 1); XCTAssertTrue(b.orphans().isEmpty)
        XCTAssertEqual(try Project.open(o[0].url).project.banks[0].name, "old")
    }
}
