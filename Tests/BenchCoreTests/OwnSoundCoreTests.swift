import AVFoundation
import XCTest
@testable import BenchCore

final class OwnSoundCoreTests: XCTestCase {
    private let v1 = PartID(.variation, 1), v2 = PartID(.variation, 2), f1 = PartID(.fill, 1)
    private var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func zone(_ name: String, _ keys: ClosedRange<Int>, hz: Double = 220, seconds: Double = 0.5) -> Zone {
        var z = Zone(name: name, sampleRate: 44100, channels: [tone(hz, seconds: seconds)])
        z.low = keys.lowerBound; z.high = keys.upperBound; z.root = keys.lowerBound; return z
    }
    private func sound(_ name: String, _ zones: [Zone]) -> Multisample { var m = Multisample(name: name, zones: zones); m.soundID = UUID(); m.soundVersion = UUID(); return m }
    private func kit() -> Multisample { sound("Kit", [zone("Kick", 36...36), zone("Snare", 38...38, hz: 330)]) }
    private func n(_ k: Int, _ at: Int = 0) -> StyleNote { StyleNote(tick: at, length: 240, key: k, velocity: 100) }

    // MARK: Which sections take a sound

    func testAGivenSoundGoesWhereTheTrackIsEmptyOrPlayedTheSame() {
        var s = Style.template(); let t = StyleTrack.acc1.rawValue, m = sound("Lute", [zone("L", 0...127)])
        for (p, program) in [(v1, 1), (v2, 1), (f1, 40)] { s.parts[p]!.tracks[t].notes = [n(60)]; s.parts[p]!.tracks[t].program = program; s.parts[p]!.tracks[t].bankMSB = 121; s.parts[p]!.tracks[t].bankLSB = 0 }
        let r = s.give(m.own!, to: .acc1, at: v1)
        XCTAssertEqual(r.kept, [f1]); XCTAssertEqual(r.guitar, [])
        XCTAssertEqual(s.parts[v2]!.tracks[t].own?.id, m.soundID); XCTAssertNil(s.parts[f1]!.tracks[t].own)
        XCTAssertTrue(s.parts.filter { $0.key != f1 }.allSatisfy { $0.value.tracks[t].own?.id == m.soundID })
        XCTAssertEqual(s.give(m.own!, to: .acc1, at: v1, everywhere: true).kept, []); XCTAssertEqual(s.parts[f1]!.tracks[t].own?.name, "Lute")
        // Strumming commands and a kit do not go together.
        s.parts[f1]!.tracks[t].isGuitar = true; s.parts[f1]!.tracks[t].own = nil
        XCTAssertEqual(s.give(kit().own!, to: .acc1, at: v1, everywhere: true).guitar, [f1]); XCTAssertNil(s.parts[f1]!.tracks[t].own)
    }
    func testAKitDoesNotFollowTheChords() {
        var s = Style.template(); let t = StyleTrack.acc1.rawValue
        s.parts[v1]!.tracks[t].notes = [n(38)]
        s.parts[v1]!.tracks[t].own = sound("Lute", [zone("L", 0...127)]).own
        XCTAssertNotEqual(s.following(root: 2, type: "Maj", part: v1).parts[v1]!.tracks[t].notes[0].key, 38)
        s.parts[v1]!.tracks[t].own = kit().own
        XCTAssertEqual(s.following(root: 2, type: "Maj", part: v1).parts[v1]!.tracks[t].notes[0].key, 38)
    }
    func testAnInstrumentSampledOnEveryKeyIsNoKit() {
        let notes = (48..<60).map { zone("Piano \(noteName($0))", $0...$0) }
        XCTAssertFalse(sound("Piano", notes).isKit); XCTAssertTrue(kit().isKit); XCTAssertTrue(sound("Hits", [zone("A", 36...36), zone("B", 37...37)]).isKit)
    }
    func testRemappingAKitLeavesOtherSoundsAlone() {
        var s = Style.template(); let t = StyleTrack.acc1.rawValue, m = kit()
        s.parts[v1]!.tracks[t].notes = [n(36)]; s.parts[v1]!.tracks[t].own = m.own; s.parts[v2]!.tracks[t].notes = [n(36), n(60)]
        XCTAssertEqual(s.keysUsed(by: .acc1, own: m.soundID).map(\.key), [36]); s.remapKeys(of: .acc1, [36: 38], own: m.soundID)
        XCTAssertEqual(s.parts[v1]!.tracks[t].notes[0].key, 38); XCTAssertEqual(s.parts[v2]!.tracks[t].notes.map(\.key), [36, 60])
    }
    func testTheChecklistNamesSoundsAndSilentNotes() {
        var s = Style.template(); let m = kit(), t = StyleTrack.drum.rawValue
        s.parts[v1]!.tracks[t].notes = [n(36), n(42, 480)]; s.parts[v1]!.tracks[t].own = m.own
        let all = s.checks(ownKeys: [m.soundID!: m.soundingKeys])
        XCTAssertTrue(all.first { $0.kind == .ownSilent }!.places[0].value!.contains("F#2")); XCTAssertTrue(all.first { $0.kind == .own }!.title.contains("Drum"))
        s.parts[v1]!.tracks[t].notes.removeLast()
        XCTAssertFalse(s.checks(ownKeys: [m.soundID!: m.soundingKeys]).contains { $0.kind == .ownSilent })
        XCTAssertEqual(s.exportNotes(for: .pa5x).filter { $0.contains("“Kit”") }.count, 1)
    }

    // MARK: Files

    func testKorgFilesStayTheSameAndSayWhatTheyLack() throws {
        func track(_ n: String, _ keys: [Int]) -> Stage.Node { Stage.clip(n, [Stage.setup([121, 3, 40], tempo: 500_000)] + keys.map { Stage.notes([[96, 192, $0, 100]], length: 1536) }, Stage.clipText(n == "Drum" ? "Drum" : "Accompaniment", loops: true) { _ in 1 }) }
        var s = try KorgTree(Stage.style(Array("G".utf8), [Stage.scene("Var1", [track("Drum", [36]), track("Acc1", [60])])])).style().style
        let plain = try KorgStageWriter.write(s)
        s.parts[v1]!.tracks[StyleTrack.drum.rawValue].own = kit().own
        let mine = try KorgStageWriter.write(s)
        XCTAssertEqual(mine.bank, plain.bank); XCTAssertEqual(mine.changed, plain.changed); XCTAssertEqual(mine.notes.count, plain.notes.count + 1); XCTAssertTrue(mine.notes.last!.contains("“Kit”"))

        let d = Bank.file([.init(name: "Waltz", kind: 2, slot: 4, body: Bank.modern(), room: 28), .init(name: "Waltz", kind: 7, slot: 4, body: Bank.settings(2, bpm: 97), room: 28)], packed: true)
        var y = try KorgSet.readStyles(d)[0].style; y.korg = try KorgStyleSource(bank: d, file: "BANK18.STY", index: 0)
        let was = try KorgStyleWriter.write(y), p = y.exportedParts[0], t = y.parts[p]!.tracks.firstIndex { !$0.notes.isEmpty }!
        y.parts[p]!.tracks[t].own = kit().own
        let now = try KorgStyleWriter.write(y)
        XCTAssertEqual(now.bank, was.bank); XCTAssertEqual(now.changed, was.changed); XCTAssertEqual(now.notes.count, was.notes.count + 1)
        XCTAssertEqual(y.midi(for: .pa5x).data(), { var z = y; z.parts[p]!.tracks[t].own = nil; return z.midi(for: .pa5x).data() }())
    }
    func testAProjectCarriesTheSoundsOfItsStyle() throws {
        let u = dir.appendingPathComponent("a.abench"), m = kit(), open = Multisample(name: "Open", zones: [zone("A", 0...127)])
        var s = Style.template(); s.parts[v1]!.tracks[0].own = m.own; s.parts[v1]!.tracks[0].notes = [n(36)]
        let p = Project(banks: [open], style: s, model: .pa5x, sounds: [m])
        try p.save(to: u)
        let r = try Project.open(u)
        XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.project.banks, [open]); XCTAssertEqual(r.project.sounds?.first?.soundID, m.soundID); XCTAssertEqual(r.project.sounds?.first?.zones.map(\.channels), m.zones.map(\.channels))
        XCTAssertEqual(r.project.style.parts[v1]!.tracks[0].own, m.own)
        func version(_ u: URL) throws -> Int { let j = try JSONSerialization.jsonObject(with: Data(contentsOf: u.appendingPathComponent("project.json"))) as! [String: Any]; return (j["project"] as! [String: Any])["version"] as! Int }
        XCTAssertEqual(try version(u), 4)
        let old = dir.appendingPathComponent("b.abench"); try Project(banks: [open], style: .template(), model: .pa5x).save(to: old); XCTAssertEqual(try version(old), 3, "0.4.0 can still open a project without own sounds")
    }

    // MARK: My Sounds

    func testTheShelfKeepsListsAndProtects() throws {
        let a = SoundShelf(folder: dir.appendingPathComponent("My Sounds")), b = SoundShelf(folder: a.folder)
        XCTAssertTrue(a.list().entries.isEmpty)
        var m = kit()
        let e = try a.write(m, over: nil)
        XCTAssertEqual(e.name, "Kit"); XCTAssertEqual(e.samples, 2); XCTAssertEqual(e.seconds, 1, accuracy: 0.01); XCTAssertTrue(e.isKit); XCTAssertEqual(b.list().entries, [e])
        let back = try b.read(m.soundID!); XCTAssertEqual(back.sound, m); XCTAssertEqual(back.warnings, [])
        // Another copy of the app changes it, and an older one must not undo that.
        m.name = "Kit B"; m.soundVersion = UUID(); let f = try b.write(m, over: e)
        m.name = "Kit A"; m.soundVersion = UUID(); XCTAssertThrowsError(try a.write(m, over: e)) { XCTAssertTrue($0 is Project.ChangedOnDisk) }
        XCTAssertEqual(try a.read(m.soundID!).sound.name, "Kit B")
        // What is not a sound is counted, and stays.
        try Data("x".utf8).write(to: a.folder.appendingPathComponent("\(UUID().uuidString).abench")); XCTAssertEqual(a.list().unread, 1); XCTAssertEqual(a.list().entries, [f])
        try FileManager.default.removeItem(at: a.folder.appendingPathComponent("\(m.soundID!.uuidString).abench"))
        XCTAssertThrowsError(try a.write(m, over: f)) { XCTAssertTrue($0 is SoundShelf.Gone) }; XCTAssertThrowsError(try a.read(m.soundID!)) { XCTAssertTrue($0 is SoundShelf.Gone) }
    }

    // MARK: Sound

    func testABigSoundKeepsTheKeysThatTheStyleNeeds() throws {
        let m = sound("Big", (0..<40).map { zone("Z\($0)", 30 + $0...30 + $0, seconds: 0.2) }), one = 8820 * 2
        let x = try SetSounds.Instrument(own: m, first: [60, 61], rings: true, limit: one * 10)
        XCTAssertEqual(x.missing.count, 30); XCTAssertTrue(x.missing.isDisjoint(with: [60, 61])); XCTAssertTrue(try SetSounds.Instrument(own: m, rings: true).missing.isEmpty)
    }
    /// Renders the player's own engine, so nothing is heard while testing.
    func testAnOwnSoundPlaysInTheLoopAndAlone() async throws {
        let m = kit(), x = try SetSounds.Instrument(own: m, rings: true), p = StylePlayer(), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        try p.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        func render(_ count: Int = 16000) throws -> [Float] {
            var x: [Float] = []
            while x.count < count { _ = try p.engine.renderOffline(512, to: buf); x += Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))) }
            return x
        }
        func play(_ key: Int) async throws -> [Float] {
            var s = Style.template(); s.parts[v1]!.tracks[0].notes = [n(key)]; s.parts[v1]!.tracks[0].own = m.own
            var out: [Float] = []
            for _ in 0..<2 {
                p.stop(); let e = expectation(description: "on"); p.play(s, part: v1, muted: [], sounds: [0: x]) { XCTAssertNil($0); e.fulfill() }; await fulfillment(of: [e], timeout: 10)
                out = try render()
            }
            return out
        }
        for (k, hz) in [(36, 220.0), (38, 330)] { let o = try await play(k); XCTAssertEqual(PitchDetector.detect(Array(o[2000...]), sampleRate: 44100)?.frequency ?? 0, hz, accuracy: 4) }
        p.stop(); _ = try render(60000)
        let none = try await play(40); XCTAssertLessThan(none.map(abs).max()!, 0.001, "a key without a sample is silent and never the Mac's kit")
        // Without a loop a pressed key plays the sound that belongs to the track.
        p.stop(); p.own([StyleTrack.drum.rawValue: x])
        var alone: [Float] = []
        for _ in 0..<2 { _ = try render(60000); p.live(38, velocity: 100, track: .drum, program: 0); try await Task.sleep(for: .milliseconds(500)); alone = try render(); p.live(38, velocity: 0, track: .drum, program: 0); try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(PitchDetector.detect(Array(alone[2000...]), sampleRate: 44100)?.frequency ?? 0, 330, accuracy: 4)
        // A long recording rings on after its key, and Stop ends it although no loop runs.
        let long = try SetSounds.Instrument(own: sound("Loop", [zone("L", 36...36, seconds: 8)]), rings: true); p.own([StyleTrack.drum.rawValue: long])
        var ringing: [Float] = []
        for _ in 0..<2 { p.audition(36, track: .drum, program: 0); try await Task.sleep(for: .milliseconds(800)); ringing = try render(40000) }
        XCTAssertGreaterThan(ringing[30000...].map(abs).max()!, 0.01); p.stop(); try await Task.sleep(for: .milliseconds(100)); XCTAssertLessThan(try render(20000)[10000...].map(abs).max()!, 0.001)
    }
}
