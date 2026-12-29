import XCTest
import BenchCore
@testable import ArrangerBench

/// Files with and without a pitch, opened together.
@MainActor final class MixedBatchTests: XCTestCase {
    private var dir: URL!
    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("mixed-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// Without a note about its root key. `claim` is the length its header gives, in bytes.
    private func file(_ path: String, hz: Double?, claim: Int? = nil) throws -> URL {
        let u = dir.appendingPathComponent(path), n = 33_075
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        var d = Data(), seed: UInt64 = 7
        func le(_ v: Int, _ bytes: Int) { for i in 0..<bytes { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        d += Data("RIFF".utf8); le(36 + n * 2, 4); d += Data("WAVEfmt ".utf8); le(16, 4); le(1, 2); le(1, 2); le(44_100, 4); le(88_200, 4); le(2, 2); le(16, 2)
        d += Data("data".utf8); le(claim ?? n * 2, 4)
        for i in 0..<n {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let t = Double(i) * 2 * .pi / 44_100
            le(Int(9000 * (hz.map { sin(t * $0) + 0.5 * sin(2 * t * $0) + 0.25 * sin(3 * t * $0) } ?? Double(seed >> 32) / 2_147_483_648 - 1)), 2)
        }
        try d.write(to: u); return u
    }
    private func open(_ files: [URL]) async throws -> AppModel {
        let m = AppModel(); m.endWelcome(); m.open(files)
        for _ in 0..<400 { try await Task.sleep(for: .milliseconds(20)); if !m.busy, m.hasSamples { break } }
        return m
    }
    private func zone(_ m: AppModel, _ name: String) throws -> Zone { try XCTUnwrap(m.current.zones.first { $0.name == name }, name) }

    func testNotesKeepTheirKeysBesideANoise() async throws {
        let m = try await open([file("low.wav", hz: 130.81), file("mid.wav", hz: 261.63), file("high.wav", hz: 523.25), file("hiss.wav", hz: nil)])
        XCTAssertEqual(try ["low", "mid", "high"].map { try zone(m, $0).root }, [48, 60, 72])
        let hiss = try zone(m, "hiss"); XCTAssertEqual([hiss.low, hiss.high], [127, 127]); XCTAssertEqual(m.current.parked, [hiss.id])
        XCTAssertEqual(try zone(m, "mid").low, 55); XCTAssertEqual(try zone(m, "mid").high, 66)
        let said = try XCTUnwrap(m.notice).lines.joined(); XCTAssertTrue(said.contains("“hiss”") && said.contains("It was put on G9"), said)
    }
    func testAMostlyNoisyBatchSaysThatItBecameAKit() async throws {
        let m = try await open([file("note.wav", hz: 261.63), file("a.wav", hz: nil), file("b.wav", hz: nil), file("c.wav", hz: nil)])
        XCTAssertEqual(m.current.zones.map(\.low), [36, 37, 38, 39]); XCTAssertTrue(m.current.parked.isEmpty)
        let said = try XCTUnwrap(m.notice).lines; XCTAssertEqual(said.count, 1, "\(said)")
        XCTAssertTrue(said[0].contains("drum kit: each at its own pitch on a key of its own") && said[0].contains("“note” has a pitch"), said[0])
    }
    func testSeveralRecordingsOfOneNoteAreSaidAndCanBecomeLayers() async throws {
        let m = try await open([file("a.wav", hz: 130.81), file("b.wav", hz: 261.63), file("c.wav", hz: 261.63), file("d.wav", hz: 523.25)])
        let n = try XCTUnwrap(m.notice); XCTAssertTrue(n.isWarning); XCTAssertTrue(n.lines.contains { $0.hasPrefix("C4 has more than one recording: C4 (2).") }, "\(n.lines)")
        XCTAssertEqual(n.action?.title, "Make Velocity Layers"); n.action?.run()
        XCTAssertTrue(m.current.crowdedRoots.isEmpty); XCTAssertEqual(try zone(m, "b").low, try zone(m, "c").low); XCTAssertNotEqual(try zone(m, "b").velLow, try zone(m, "c").velLow)
        m.undo(); XCTAssertEqual(m.current.crowdedRoots, [60])
        // The button works on what it speaks of, also when something else is on screen by then.
        let at = m.bank; m.addMultisample(copy: false); XCTAssertNotEqual(m.bank, at)
        n.action?.run(); XCTAssertEqual(m.bank, at); XCTAssertTrue(m.current.crowdedRoots.isEmpty)
    }
    func testSlicesNamedAfterADrumKeepTheirOrder() {
        let r = (0..<4).map { Recording(left: SampleRef(bank: 0, sample: $0), name: "Ride Loop(0\($0))", rate: 44100, frames: 400) }
        let clips = Dictionary(uniqueKeysWithValues: r.map { r -> (SampleRef, LibraryProposal.Clip) in let z = Zone(name: r.name, sampleRate: 44100, channels: [[Float](repeating: 0.1, count: 400)]); return (r.id, .init(zone: z, standing: nil, root: RootGuess(z, note: nil))) })
        for kind in [RecordingGroup.Kind.slices, .folder] {
            var c = Catalog(); c.recordings = r
            var p = LibraryProposal(place: .newMultisample, catalog: c, group: RecordingGroup(id: "g", kind: kind, name: "Ride Loop", members: [0, 1, 2, 3]), clips: clips, failures: [], bankNames: ["A"], marked: { _ in false }, order: r)
            for _ in 0..<2 {
                XCTAssertEqual(p.multisamples[0].zones.sorted { $0.name < $1.name }.map(\.low), kind == .slices ? [36, 37, 38, 39] : [51, 59, 36, 37])
                p.makeDrumKit()
            }
        }
    }
    func testDrumsWithAPitchAreAKitByTheirNames() async throws {
        let m = try await open([file("Kick.wav", hz: 65.4), file("Tom Low.wav", hz: 98), file("Snare.wav", hz: nil), file("Tom High.wav", hz: 196)])
        XCTAssertEqual(try ["Kick", "Snare", "Tom Low", "Tom High"].map { try zone(m, $0).low }, [36, 38, 41, 50])
        XCTAssertTrue(try XCTUnwrap(m.notice).lines.contains { $0.hasPrefix("By their names these are drums") })
    }
    /// The checklist once said that there was nothing to check while the export window warned.
    func testTheChecklistHasTheWarningsOfTheExport() {
        let m = AppModel(); m.endWelcome(); XCTAssertEqual(m.exportNotes, [], "an empty style has nothing to export")
        m.editStyle("t") { $0.parts[PartID(.variation, 1)]!.tracks[StyleTrack.bass.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 5, velocity: 100)] }
        XCTAssertTrue(m.exportNotes.contains { $0.hasPrefix("Some notes lie below C0") }, "\(m.exportNotes)"); XCTAssertEqual(m.exportNotes, m.style.exportNotes(for: m.keyboard))
        m.choose(.pa700); XCTAssertFalse(m.exportNotes.contains { $0.contains("Pa5X") }, "they follow the keyboard")
    }
    /// An edit without a selection goes to the rows on screen, so both must be found by the same names.
    func testTheFilterFindsTheNamesOnScreen() {
        let m = AppModel(); var a = Zone(name: "Oud", sampleRate: 44_100, channels: [[0, 0.5]]), b = a; b.id = UUID(); a.root = 60; b.root = 64
        m.banks[m.bank].zones = [a, b]; m.selection = []; m.sampleFilter = "oud e4"
        XCTAssertEqual(SampleTable.rows(m.current.zones, find: m.sampleFilter, order: []).map(\.id), [b.id]); XCTAssertEqual(m.targetIDs, [b.id])
    }
    func testACutFileAndEqualNames() async throws {
        let m = try await open([file("Soft/C4.wav", hz: 261.63), file("Loud/C4.wav", hz: 261.63, claim: 132_300), file("open.wav", hz: 440, claim: 0xFFFF_FFFF)])
        XCTAssertEqual(Set(m.current.zones.map(\.name)), ["C4 (Soft)", "C4 (Loud)", "open"])
        let said = try XCTUnwrap(m.notice).lines; XCTAssertEqual(said.count, 2, "\(said)")
        XCTAssertEqual(said[1], "By their names, one note has soft and loud recordings. They became velocity layers.")
        XCTAssertEqual(try ["C4 (Soft)", "C4 (Loud)"].map { let z = try zone(m, $0); return [z.root, z.low, z.velLow, z.velHigh] }, [[60, 0, 1, 63], [60, 0, 64, 127]])
        XCTAssertTrue(said[0].hasPrefix("“C4 (Loud)” is incomplete. It holds 0.75 of the 1.50 seconds"), said[0])
    }
}
