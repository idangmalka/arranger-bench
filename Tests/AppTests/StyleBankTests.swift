@testable import ArrangerBench
@testable import BenchCore
import XCTest

/// From a .STY bank on the disk to a new .SET folder, the way the export sheet does it.
@MainActor final class StyleBankTests: XCTestCase {
    private func bank() -> Data { Self.bank() }
    /// A made-up bank with one style: a bar of bass at 97 BPM.
    static func bank() -> Data {
        typealias B = KorgBank
        let bass = B.chunk(0x0300_0008, KorgStyleTree.stream(1536, [(0, [1, 33, 0x80 | 90]), (300, [0, 33, 0xC0])]) + [0, 0])
        let play = KorgStyleTree.stream(1536, [(0, [9, 0x7E, 0, 4, 3, 0, 0, 0])]) + [1, 1, 2]
        let element = B.chunk(0x0100_0008, [1, 1, 0x22, 0]) + B.chunk(0x0200_0308, [UInt8](repeating: 1, count: 88)) + B.chunk(0x0300_0008, play)
        let style = B.chunk(0x0100_0000, B.chunk(0x0100_0308, [1, 65, 0, 0, 0, 0, 1]) + B.chunk(0x0200_0000, B.chunk(0x0100_0008, [0, 1, 0, 1, 0, 1]) + bass) + B.chunk(0x0300_0000, element))
        let settings = B.chunk(0x0001_0008, [UInt8](repeating: 0, count: 17) + [97, 0])
        func entry(_ kind: UInt8) -> [UInt8] { Array("Slow Waltz".utf8) + [UInt8](repeating: 0, count: 8) + [kind, 17, 0, 0, 0, 0] }
        let head = B.chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]), toc = B.chunk(0x0500_0018, entry(2) + entry(7))
        let blocks = [B.chunk(0x0600_0010, style), B.chunk(0x0901_0010, settings)], first = 8 + head.count
        let index = Array("KBEG".utf8) + [first, first + toc.count, first + toc.count + blocks[0].count].flatMap(B.be32) + Array("KEND".utf8) + B.be32(3)
        return Data(B.chunk(0x0100_0114, head + toc + blocks[0] + blocks[1] + B.chunk(0xFE00_0018, index)))
    }

    func testABankComesBackAsANewFolder() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bank-\(UUID().uuidString)"), source = dir.appendingPathComponent("USER01.STY")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try bank().write(to: source)
        let m = AppModel(); m.library.playOnSelect = false; m.ask = { XCTFail("unexpected question: \($0.title)"); return 1 }
        func idle() async { for _ in 0..<3 { try? await Task.sleep(for: .seconds(0.05)); while m.busy { try? await Task.sleep(for: .seconds(0.02)) } } }
        XCTAssertNil(m.style.korg, "a new style has no bank to go back to, so the choice is not offered")
        m.open([source]); await idle()
        if let c = m.styleChoice { m.styleChoice = nil; m.openStyle(c.entries[0]); await idle() }
        XCTAssertEqual(m.style.name, "Slow Waltz")

        // Opening alone changes nothing.
        let plain = try KorgStyleWriter.write(m.style)
        XCTAssertEqual(plain.bank, try bank()); XCTAssertEqual(plain.changed + plain.notes + plain.problems, [])

        m.editStyle("Change Tempo") { $0.bpm = 120 }
        m.editStyle("Edit") { $0.parts[PartID(.variation, 1)]!.tracks[StyleTrack.bass.rawValue].notes[0].key = 40 }
        let o = try KorgStyleWriter.write(m.style)
        XCTAssertEqual(o.changed, ["Variation 1, chord variation 1, Bass", "Tempo"])
        for want in ["Slow Waltz.SET", "Slow Waltz 2.SET"] {
            let top = try Exporter.write(o.files, sheet: KorgStyleWriter.sheet(o, for: m.style, .pa1000), into: dir)
            XCTAssertEqual(top.lastPathComponent, want)
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: top.path).sorted(), ["STYLE", "STYLE/USER01.STY"])
            let back = try KorgSet.readStyles(Data(contentsOf: top.appendingPathComponent("STYLE/USER01.STY")))
            XCTAssertEqual(back.count, 1); XCTAssertEqual(back[0].style.bpm, 120); XCTAssertEqual(back[0].style.parts[PartID(.variation, 1)]?.tracks[StyleTrack.bass.rawValue].notes.map(\.key), [40])
        }
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("Slow Waltz - keyboard notes.txt"), encoding: .utf8).contains(KorgStyleWriter.warning))
        XCTAssertEqual(try Data(contentsOf: source), bank(), "the original is never touched")

        // Undo to the original, and a project keeps the way back.
        let p = dir.appendingPathComponent("a.abench")
        try Project(banks: [], style: m.style, model: .pa1000).save(to: p)
        XCTAssertEqual(try KorgStyleWriter.write(Project.open(p).project.style).bank, o.bank)
        m.undo(); m.undo(); XCTAssertEqual(try KorgStyleWriter.write(m.style).bank, bank())
    }

    /// A project from someone else names a file outside the chosen folder. What is there must stay.
    func testAnExportCannotClimbOutOfItsFolder() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("climb-\(UUID().uuidString)"), into = root.appendingPathComponent("chosen"), near = root.appendingPathComponent("thesis.txt")
        try fm.createDirectory(at: into, withIntermediateDirectories: true); defer { try? fm.removeItem(at: root) }
        try Data("precious".utf8).write(to: near)
        var s = try KorgSet.readStyles(bank())[0].style; s.korg = try KorgStyleSource(bank: bank(), file: "USER01.STY", index: 0)
        let p = root.appendingPathComponent("gift.abench"), json = p.appendingPathComponent("project.json")
        try Project(banks: [], style: s, model: .pa1000).save(to: p)
        let text = try String(contentsOf: json, encoding: .utf8), bad = text.replacingOccurrences(of: "USER01.STY", with: "../../../thesis.txt")
        XCTAssertNotEqual(text, bad); try Data(bad.utf8).write(to: json)
        let o = try KorgStyleWriter.write(Project.open(p).project.style)
        _ = try Exporter.write(o.files, sheet: nil, into: into)
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: into.path).sorted(), ["Slow Waltz.SET", "Slow Waltz.SET/STYLE", "Slow Waltz.SET/STYLE/USER01.STY"])
        // The exporter itself refuses too, before it writes anything.
        for path in ["A.SET/STYLE/../../../thesis.txt", "../thesis.txt", ".."] { XCTAssertThrowsError(try Exporter.write([("B.SET/x", Data()), (path, Data("bank".utf8))], sheet: "x", into: into), path) }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: into.path), ["Slow Waltz.SET"]); XCTAssertEqual(try Data(contentsOf: near), Data("precious".utf8))
    }

    /// A name that is taken by a link to nowhere is somebody's. It stays, and so does everything else that was there.
    func testAnExportLeavesALinkToNowhereAlone() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: dir) }
        func link(_ n: String) throws { try fm.createSymbolicLink(atPath: dir.appendingPathComponent(n).path, withDestinationPath: "/nowhere/at/all") }
        for n in ["Song.SET", "Tune.mid", "Song 2 - keyboard notes.txt"] { try link(n) }
        XCTAssertEqual(try Exporter.write([("Song.SET/STYLE/USER01.STY", Data([1]))], sheet: "x", into: dir).lastPathComponent, "Song 2.SET")
        XCTAssertEqual(try Exporter.write([("Tune.mid", Data([1]))], sheet: nil, into: dir).lastPathComponent, "Tune 2.mid")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path).sorted(), ["Song 2 - keyboard notes 2.txt", "Song 2 - keyboard notes.txt", "Song 2.SET", "Song.SET", "Tune 2.mid", "Tune.mid"])
        for n in ["Song.SET", "Tune.mid", "Song 2 - keyboard notes.txt"] { XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dir.appendingPathComponent(n).path), "/nowhere/at/all") }
        // A failure in the middle takes away only what was made: here a file stands where a folder is needed.
        let before = try fm.subpathsOfDirectory(atPath: dir.path).sorted()
        XCTAssertThrowsError(try Exporter.write([("C.SET/x", Data([1])), ("C.SET/x/y", Data([1]))], sheet: nil, into: dir))
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: dir.path).sorted(), before)
    }

    /// The mark of a guitar track goes with its strumming, except where the bank has such a track.
    func testClearTrackTakesTheGuitarMarkAway() throws {
        let m = AppModel(); m.library.playOnSelect = false; m.track = .acc1; m.select(PartID(.variation, 1))
        let t = StyleTrack.acc1.rawValue, note = StyleNote(tick: 0, length: 100, key: 24, velocity: 90)
        m.editStyle("t") { $0.parts[PartID(.variation, 1)]!.tracks[t].notes = [note]; $0.parts[PartID(.variation, 1)]!.tracks[t].isGuitar = true }
        m.editTrack("Clear Track", everywhere: false) { $0 = [] }
        XCTAssertFalse(m.isGuitarTrack); m.undo(); XCTAssertTrue(m.isGuitarTrack)
        m.editTrack("t", everywhere: false) { $0[0].velocity = 5 }; XCTAssertTrue(m.isGuitarTrack)
        var d = TrackData(); d.isGuitar = true
        XCTAssertEqual(MixerView.settings(d), ["Guitar track, empty"])
    }
}
