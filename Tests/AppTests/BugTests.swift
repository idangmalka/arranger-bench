import AVFoundation
@testable import ArrangerBench
@testable import BenchCore
import XCTest

func smallZone(_ name: String, frames: Int = 2000, level: Float = 0.4) -> Zone {
    var z = Zone(name: name, sampleRate: 44100, channels: [(0..<frames).map { Float(sin(Double($0) * 0.05)) * level }])
    z.rootFromFile = true
    return z
}

/// Each test states the behaviour a user is entitled to. They FAIL on abe364a.
final class CoreFaultTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bugs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testSectionWithOnlyHiddenNotesIsNotExported() {
        var s = Style.template()
        let good = PartID(.variation, 1), hidden = PartID(.variation, 2)
        s.parts[good]!.tracks[0].notes = [StyleNote(tick: 0, length: 100, key: 40, velocity: 90)]
        s.parts[hidden]!.tracks[0].notes = [StyleNote(tick: 480 * 4, length: 100, key: 40, velocity: 90)]
        s.parts[hidden]!.bars = 1
        XCTAssertEqual(s.exportedParts, [good])
        let marks = s.midi().events.compactMap { e -> String? in if case let .meta(6, d) = e.kind { return String(decoding: d, as: UTF8.self) }; return nil }
        XCTAssertEqual(marks, ["v1cv1"], "a silent section would replace the good one on the keyboard")
    }
    func testNotesPastTheEndAreReportedAtExport() {
        var s = Style.template()
        s.parts[PartID(.variation, 1)]!.tracks[0].notes = [0, 1920].map { StyleNote(tick: $0, length: 100, key: 40, velocity: 90) }
        s.parts[PartID(.variation, 1)]!.bars = 1
        XCTAssertFalse(s.exportNotes(for: .pa5x).isEmpty)
    }
    func testSlowTempoSurvivesSaving() throws {
        var s = Style(name: "Slow"); s.bpm = 25
        let u = dir.appendingPathComponent("a.abench")
        try Project(banks: [Multisample(name: "x")], style: s, model: .pa5x).save(to: u)
        XCTAssertEqual(try Project.open(u).project.style.bpm, 25)
    }
    func testClippingIsReportedForWav() throws {
        let p = try SamplePlan.make([Multisample(name: "Hot", zones: [smallZone("hot", level: 3)])], .wav, .pa5x, name: "Hot")
        XCTAssertTrue(p.notes.contains { $0.contains("louder than full scale") }, "\(p.notes)")
    }
    func testNotesNameTheFolderThatWasWritten() throws {
        let plan = try SamplePlan.make([Multisample(name: "Piano", zones: [smallZone("a")])], .korg, .pa5x, name: "Piano")
        _ = try Exporter.write(plan.files, sheet: plan.sheet("Piano", .pa5x), into: dir)
        let w = try Exporter.write(plan.files, sheet: plan.sheet("Piano", .pa5x), into: dir)
        let sheet = try String(contentsOf: dir.appendingPathComponent("\(w.lastPathComponent) - keyboard notes.txt"), encoding: .utf8)
        XCTAssertTrue(sheet.contains("\(w.lastPathComponent)/"), "wrote \(w.lastPathComponent), sheet says \(sheet.split(separator: "\n").filter { $0.contains(".KMP") })")
    }
    func testLongNamesFitTheFileSystem() throws {
        for unit in ["👩‍👩‍👧‍👦", "שָּׁ"] {
            let s = String(repeating: unit, count: 80)
            XCTAssertNoThrow(try Exporter.write([("\(SamplePlan.clean(s)).mid", Data([1]))], sheet: "x", into: dir), "\(SamplePlan.clean(s).utf8.count) bytes")
        }
    }
    func testNormalizeOfAlmostSilence() {
        var z = Zone(name: "q", sampleRate: 44100, channels: [[0, 1e-40, 0, -1e-40]])
        z.normalize()
        XCTAssertTrue(z.channels[0].allSatisfy(\.isFinite), "\(z.channels[0])")
    }
    func testDuplicateIdsInAProjectAreRepaired() throws {
        let u = dir.appendingPathComponent("p.abench")
        var p = Project(banks: [Multisample(name: "x", zones: [smallZone("a"), smallZone("b")])], style: .template(), model: .pa5x)
        let n = StyleNote(tick: 0, length: 9, key: 40, velocity: 90); p.style.parts[PartID(.variation, 1)]!.tracks[0].notes = [n, n]
        try p.save(to: u)
        let j = u.appendingPathComponent("project.json")
        let t = try String(contentsOf: j, encoding: .utf8).replacingOccurrences(of: p.banks[0].zones[1].id.uuidString, with: p.banks[0].zones[0].id.uuidString)
        // keep the audio table's keys unique
        try t.write(to: j, atomically: true, encoding: .utf8)
        let q = try Project.open(u).project
        XCTAssertEqual(Set(q.banks[0].zones.map(\.id)).count, q.banks[0].zones.count)
        XCTAssertEqual(Set(q.style.parts[PartID(.variation, 1)]!.tracks[0].notes.map(\.id)).count, 2)
    }
    func testTwoEditorsOfOneProjectNoticeEachOther() throws {
        let u = dir.appendingPathComponent("p.abench")
        try Project(banks: [Multisample(name: "x", zones: [smallZone("a")])], style: .template(), model: .pa5x).save(to: u)
        var a = try Project.open(u), b = try Project.open(u)
        a.project.banks[0].name = "work of A"; b.project.banks[0].name = "work of B"
        try a.project.save(to: u, expecting: a.id)
        XCTAssertThrowsError(try b.project.save(to: u, expecting: b.id), "B replaced A's work without a word")
        XCTAssertEqual(try Project.open(u).project.banks[0].name, "work of A")
    }
    func testPitchAndLoopNeverTrap() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<1500 {
            let rate = [1000, 4000, 8000, 11025, 22050, 44100, 96000, 192000, 768000].randomElement()!
            let n = Int.random(in: 1...30000, using: &g), hz = Double.random(in: 5...9000), d = Double.random(in: 0...30), noise = Float.random(in: 0...0.3)
            var z = Zone(name: "f", sampleRate: rate, channels: [(0..<n).map { i in Float(sin(Double(i) / Double(rate) * hz * 6.283) * exp(-d * Double(i) / Double(rate))) + Float.random(in: -1...1) * noise }])
            z.detected = PitchDetector.detect(z.forAnalysis, sampleRate: rate); z.applyDetectedPitch(); z.autoLoop(); z.crossfadeLoop(); z.trimAttack(); z.fadeOut(ms: 50)
            _ = AudioFiles.wav(z)
            var notes: [String] = []; _ = try? Korg.prepare(z, &notes)
        }
    }
}

@MainActor final class AppFaultTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bugs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("BENCH_SNAPSHOT", dir.path, 1)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func exists(_ m: AppModel) -> Bool { FileManager.default.fileExists(atPath: m.recovery!.url.path) }

    func testASecondCopyQuittingKeepsTheFirstCopysRecovery() async throws {
        let a = AppModel(); a.editSamples("t") { _ = $0.add([smallZone("a")]); $0.name = "Hours of work" }
        a.autosaveNow(); await settled { !a.autosaving }
        XCTAssertTrue(exists(a))
        let b = AppModel(); XCTAssertFalse(b.isDirty)
        b.finish()                                   // what quitting an untouched copy does
        XCTAssertTrue(exists(a), "B deleted A's only safety copy")
        a.autosaveNow(); await settled { !a.autosaving }
        XCTAssertTrue(exists(a), "and A does not write it again, because nothing changed")
    }
    func testASecondCopysAutosaveDoesNotReplaceTheFirst() async throws {
        let a = AppModel(); a.editSamples("t") { _ = $0.add([smallZone("a")]); $0.name = "Work of A" }
        a.autosaveNow(); await settled { !a.autosaving }
        let b = AppModel(); b.editSamples("t") { _ = $0.add([smallZone("b")]); $0.name = "B" }
        b.autosaveNow(); await settled { !b.autosaving }
        XCTAssertEqual(try Project.open(a.recovery!.url).project.banks[0].name, "Work of A")
    }
    func testUnreadableRecoverySurvivesQuitting() async throws {
        let base = dir.appendingPathComponent("s"), dead = RecoveryStore(base: base)
        try Project(banks: [Multisample(name: "x", zones: [smallZone("a")])], style: .template(), model: .pa5x).save(to: dead.url)
        let j = dead.url.appendingPathComponent("project.json")
        try String(contentsOf: j, encoding: .utf8).replacingOccurrences(of: "\"version\":2", with: "\"version\":3").write(to: j, atomically: true, encoding: .utf8)
        let kept = try RecoveryStoreTests.copy(dead, into: base), store = RecoveryStore(base: base), m = AppModel()
        _ = kept
        let o = try XCTUnwrap(store.orphans().first)
        m.restore(o, store); m.finish(); store.end()
        let aside = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("Set Aside").path)
        XCTAssertEqual(aside.count, 1)
        XCTAssertNotNil(m.notice?.reveal)
    }
    func testAnUnreadableSampleIsNotLostBySaving() async throws {
        let u = dir.appendingPathComponent("p.abench")
        let p = Project(banks: [Multisample(name: "x", zones: [smallZone("a"), smallZone("b", frames: 2100)])], style: .template(), model: .pa5x)
        try p.save(to: u)
        let audio = u.appendingPathComponent("Audio")
        let f = try FileManager.default.contentsOfDirectory(at: audio, includingPropertiesForKeys: nil).first { try Data(contentsOf: $0).count == 2100 * 4 }!
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: f.path)   // a passing read error
        let m = AppModel(); m.open([u]); await settled { !m.busy && m.notice != nil }
        XCTAssertEqual(m.current.zones.count, 1)
        XCTAssertNil(m.projectURL, "Save would replace the original and delete the audio it could not read")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.path))
    }
    func testOpeningABankKeepsANamedEmptyMultisample() async throws {
        let m = AppModel(); m.editSamples("t") { $0.name = "My plan" }
        let sf = dir.appendingPathComponent("a.sf2"); try SoundFont.write(Multisample(name: "s", zones: [smallZone("a")])).write(to: sf)
        m.open([sf]); await settled { !m.busy && m.hasSamples }
        XCTAssertTrue(m.banks.contains { $0.name == "My plan" }, "\(m.banks.map(\.name))")
    }
    func testOpeningAMissingProjectSaysWhy() async throws {
        let m = AppModel(); m.open([dir.appendingPathComponent("Unplugged/song.abench")]); await settled { m.notice != nil }
        XCTAssertFalse(m.notice?.lines.first?.contains("is not an Arranger Bench project") ?? true, "\(m.notice?.lines ?? [])")
    }
    func testAFailedProjectStillOpensTheOtherFiles() async throws {
        let m = AppModel(), sf = dir.appendingPathComponent("a.sf2"); try SoundFont.write(Multisample(name: "s", zones: [smallZone("a")])).write(to: sf)
        m.open([dir.appendingPathComponent("none.abench"), sf]); await settled { m.hasSamples }
        XCTAssertTrue(m.hasSamples)
    }
}
