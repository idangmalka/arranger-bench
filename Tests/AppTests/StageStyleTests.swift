@testable import ArrangerBench
@testable import BenchCore
import XCTest

/// From a .STG file on the disk to a new one beside it, the way the export sheet does it.
@MainActor final class StageStyleTests: XCTestCase {
    private typealias N = KorgTree.Node
    /// Built with the app's own parts, from a bar of made-up music and two pads.
    private func stage(_ more: [N] = []) -> [UInt8] {
        func midi(_ key: UInt8) -> N {
            let setup: [UInt8] = [0, 0xC0, 5, 0x8C, 0, 0xFF, 0x2F, 0], music: [UInt8] = [0x8F, 0, 0x90, key, 100, 0x81, 0x40, 0x80, key, 0, 0x87, 0x40, 0xFF, 0x2F, 0]
            return .leaf("Main.mid", Array("MThd".utf8) + ShellTests.be32(6) + [0, 1, 0, 2, 1, 0x80] + [setup, music].flatMap { Array("MTrk".utf8) + ShellTests.be32($0.count) + $0 })
        }
        func text(_ name: String, _ x: String) -> N { .leaf(name, Array(x.utf8)) }
        func bytes(_ n: [N]) -> [UInt8] { n.flatMap { x in ShellTests.node(x.isBranch ? "Branch" : "Leaf", x.name, x.bytes ?? bytes(x.children)) } }
        func pad(_ name: String, _ key: UInt8) -> N { .branch(name + ".pdc", [midi(key), text("ClipDescription.xml", "<CLIP><PARAMS><Pattern type=\"Drum\"/></PARAMS></CLIP>")]) }
        let bass = N.branch("Bass.pdc", [midi(60), text("ClipDescription.xml", "<CLIP><PARAMS><Pattern type=\"Bass\"/><ORIGINAL_CHORD/></PARAMS></CLIP>")])
        let one = N.branch("Var1.scn", [bass, text("SceneDescription.xml", "<SCENE><PARAMS><TimeSignature numerator=\"4\" denominator=\"2\"/></PARAMS></SCENE>")])
        return ShellTests.tree(bytes([.branch("Main.ssn", [.branch("SongStyle1.scn", [.branch("Groove.stc", [.branch("Main.ssn", [one])]), pad("Clap", 39), pad("Snap", 40)] + more)]),
                                      text("StageDescription.xml", "<STAGE><PARAMS><Tempo value=\"600000\"/></PARAMS></STAGE>")]))
    }

    func testAStyleGoesBackIntoItsOwnFormatAsANewFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stage-\(UUID().uuidString)"), source = dir.appendingPathComponent("Groove.STG"), original = Data(stage())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        try original.write(to: source)
        let m = AppModel(); m.library.playOnSelect = false; m.ask = { XCTFail("unexpected question: \($0.title)"); return 1 }
        func idle() async { for _ in 0..<3 { try? await Task.sleep(for: .seconds(0.05)); while m.busy { try? await Task.sleep(for: .seconds(0.02)) } } }
        XCTAssertNil(m.style.stage, "a new style has no file to go back to, so the choice is not offered")
        m.open([source]); await idle()

        // The Pads inside are offered beside the style.
        let c = try XCTUnwrap(m.styleChoice)
        XCTAssertEqual(c.entries.map(\.name), ["Groove", "Clap", "Snap"]); XCTAssertEqual(c.entries.map(\.isPad), [false, true, true])
        m.styleChoice = nil; m.openStyle(c.entries[2]); await idle()
        XCTAssertEqual(m.style.name, "Snap"); XCTAssertEqual(m.style.parts[PartID(.variation, 1)]?.tracks[StyleTrack.drum.rawValue].notes.map(\.key), [40]); XCTAssertNil(m.style.stage)
        m.openStyle(c.entries[0]); await idle()
        XCTAssertEqual(m.style.name, "Groove"); XCTAssertEqual(try KorgStageWriter.write(m.style).bank, original)

        m.editStyle("Edit") { $0.parts[PartID(.variation, 1)]!.tracks[StyleTrack.bass.rawValue].notes[0].key = 40 }
        let o = try KorgStageWriter.write(m.style)
        XCTAssertEqual(o.changed, ["Variation 1, chord variation 1, Bass"])
        for want in ["Groove 2.STG", "Groove 3.STG"] {
            let u = try Exporter.write(o.files, sheet: KorgStageWriter.sheet(o, for: m.style), into: dir)
            XCTAssertEqual(u.lastPathComponent, want); XCTAssertEqual(try Data(contentsOf: u), o.bank)
        }
        XCTAssertEqual(try Data(contentsOf: source), original, "the original is never touched")
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("Groove 2 - keyboard notes.txt"), encoding: .utf8).contains(KorgStageWriter.warning))

        // A project keeps the way back.
        let p = dir.appendingPathComponent("a.abench")
        try Project(banks: [], style: m.style, model: .pa5x).save(to: p)
        XCTAssertEqual(try KorgStageWriter.write(Project.open(p).project.style).bank, o.bank)
        m.undo(); XCTAssertEqual(try KorgStageWriter.write(m.style).bank, original)
    }

    func testPadsThatCannotBeOfferedAreNamed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stage-\(UUID().uuidString)"), source = dir.appendingPathComponent("Groove.STG")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let end: [UInt8] = [0, 0xFF, 0x2F, 0], midi = Array("MThd".utf8) + ShellTests.be32(6) + [0, 1, 0, 2, 1, 0x80] + [end, end].flatMap { Array("MTrk".utf8) + ShellTests.be32($0.count) + $0 }
        try Data(stage([.branch("Broken.pdc", [.leaf("Main.mid", [0])]), .branch("Quiet.pdc", [.leaf("Main.mid", midi)])])).write(to: source)
        let m = AppModel(); m.library.playOnSelect = false
        m.open([source])
        for _ in 0..<200 where m.styleChoice == nil { try? await Task.sleep(for: .seconds(0.02)) }
        let c = try XCTUnwrap(m.styleChoice)
        XCTAssertEqual(c.entries.map(\.name), ["Groove", "Clap", "Snap"]); XCTAssertEqual(c.skipped.count, 2)
        XCTAssertTrue(c.skipped.contains { $0.contains("Pad “Broken”: This pad could not be read") }, "\(c.skipped)"); XCTAssertTrue(c.skipped.contains("1 pad has no notes: “Quiet”."), "\(c.skipped)")
    }

    func testAWholeSetListsItsStylesOnly() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stage-\(UUID().uuidString)"), at = dir.appendingPathComponent("Gig.KST/STYLE/USER01")
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["A", "B"] { try Data(stage()).write(to: at.appendingPathComponent(n + ".STG")) }
        let m = AppModel(); m.library.playOnSelect = false
        m.open([dir.appendingPathComponent("Gig.KST")])
        for _ in 0..<200 where m.styleChoice == nil { try? await Task.sleep(for: .seconds(0.02)) }
        XCTAssertEqual(m.styleChoice?.entries.map(\.name), ["A", "B"])
    }
}
