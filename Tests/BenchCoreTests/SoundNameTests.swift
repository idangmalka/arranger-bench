import XCTest
@testable import BenchCore

final class SoundNameTests: XCTestCase {
    private func a(_ m: Int, _ l: Int, _ p: Int) -> KorgSounds.Address { .init(msb: m, lsb: l, program: p) }

    func testEveryListIsWhole() {
        // As many entries as the tables in the manuals have. All numbers fit in a MIDI message, and no name is cut or empty.
        let counts: [KeyboardModel: Int] = [.pa5x: 2413, .pa4x: 2059, .pa1000: 1894, .pa700: 1845, .pa3x: 1280, .pa900: 1279, .pa600: 1113, .pa300: 1114]
        XCTAssertEqual(KorgSounds.all.mapValues(\.count), counts)
        for (_, list) in KorgSounds.all { for (at, name) in list {
            XCTAssertTrue([0, 120, 121, 127].contains(at.msb) && 0...127 ~= at.lsb && !at.isUser, "\(at)"); XCTAssertTrue(0...127 ~= at.program)
            XCTAssertTrue(2...17 ~= name.count && name == name.trimmingCharacters(in: .whitespaces), name)
        } }
    }
    func testNamesAreThoseOfTheChosenKeyboard() {
        XCTAssertEqual(KorgSounds.name(a(121, 3, 0), on: .pa5x), "German Grand Dry")
        XCTAssertEqual(KorgSounds.name(a(121, 3, 0), on: .pa4x), "Grand Piano")
        XCTAssertEqual(KorgSounds.name(a(120, 0, 52), on: .pa1000), "Pop Kit 1 Amb")
        XCTAssertNil(KorgSounds.name(a(121, 62, 5), on: .pa5x))
    }
    func testANumberWithoutANameStaysANumber() {
        var d = TrackData(), s = Style(name: "x"); d.program = 33; d.bankLSB = 24
        // Bank 0 is not certain. The likely sound is only mentioned.
        d.bankMSB = 0
        var l = s.soundLabel(.bass, d, on: .pa5x)
        XCTAssertEqual(l.title, "Korg 0.24.33"); XCTAssertEqual(l.origin, .none); XCTAssertTrue(l.hint!.contains("“Dark E.Bass 2”") && l.hint!.contains("Check it"), l.hint!)
        // Where Korg's list holds the numbers as they are, that is said too.
        d.bankLSB = 0; d.program = 88; l = s.soundLabel(.acc1, d, on: .pa5x)
        XCTAssertEqual(l.title, "Korg 0.0.88"); XCTAssertTrue(l.hint!.contains("these numbers are “New Age Pad XG”") && l.hint!.contains("the sound is “New Age Pad GM”"), l.hint!)
        // On a drum track Korg's bank 0 would name a celesta.
        d.bankLSB = 0; d.program = 8; XCTAssertEqual(s.soundLabel(.drum, d, on: .pa5x).title, "Korg 0.0.8")
        d.bankMSB = 99; l = s.soundLabel(.acc4, d, on: .pa5x); XCTAssertEqual(l.title, "Korg 99.0.8"); XCTAssertTrue(l.hint!.contains("Local"))
        // Known on another model only.
        let old = KorgSounds.all[.pa900]!.keys.first { $0.msb == 121 && KorgSounds.all[.pa300]![$0] == nil }!
        (d.bankMSB, d.bankLSB, d.program) = (old.msb, old.lsb, old.program)
        l = s.soundLabel(.acc1, d, on: .pa300); XCTAssertTrue(l.title.hasPrefix("Korg 121.")); XCTAssertTrue(l.hint!.contains("not in Korg's list for the Pa300. On the "), l.hint!)
        // A General MIDI variation that Korg does not list is not passed off as the plain sound.
        (d.bankMSB, d.bankLSB, d.program) = (121, 62, 5); XCTAssertEqual(s.soundLabel(.acc1, d, on: .pa5x).title, "Korg 121.62.5")
        s.soundNames = ["121.62.5": "Mine"]; XCTAssertEqual(s.soundLabel(.acc1, d, on: .pa5x).title, "Mine")
    }
    func testTheKeyboardNotesNameTheSoundBesideItsNumber() {
        var s = Style.template(name: "S")
        for p in s.parts.keys { s.parts[p]!.tracks[2].bankMSB = 121; s.parts[p]!.tracks[2].bankLSB = 24; s.parts[p]!.tracks[2].program = 33; s.parts[p]!.tracks[2].notes = [StyleNote(tick: 0, length: 10, key: 40, velocity: 100)] }
        XCTAssertTrue(s.sheet(for: .pa5x).contains("sound 121.24.33 (Dark E.Bass 2)"))
    }
}

final class BatchTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("batch-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private func zone(_ name: String, _ root: Int? = nil) -> Zone {
        var z = Zone(name: name, sampleRate: 44100, channels: [[0, 0.5, 0]])
        if let root { z.detected = PitchEstimate(frequency: 440 * pow(2, Double(root - 69) / 12), confidence: 0.99); z.applyDetectedPitch() }
        return z
    }

    func testNoiseTakesNoKeyFromTheNotes() {
        for roots in [[48, 60, 72], [100, 110, 120], [21, 60, 108]] {
            var alone = Multisample(name: "a"), m = Multisample(name: "m")
            XCTAssertTrue(alone.add(roots.map { zone("n\($0)", $0) }).isEmpty); XCTAssertTrue(m.add([zone("hiss")] + roots.map { zone("n\($0)", $0) } + [zone("thud")]).isEmpty)
            XCTAssertEqual(m.parked.count, 2)
            let aside = m.zones.filter { m.parked.contains($0.id) }
            XCTAssertEqual(Set(aside.map(\.name)), ["hiss", "thud"])
            for z in aside { XCTAssertTrue(z.low == z.high && z.root == z.low && !(roots.min()! - 6...roots.max()! + 6 ~= z.low), "\(z.low)") }
            // From the lowest root to the highest every key is as it would be without them, and no key has two samples.
            for k in 0...127 {
                let hit = m.zones.filter { $0.low...$0.high ~= k }; XCTAssertEqual(hit.count, 1, "\(k)")
                if roots.min()! - 6...roots.max()! + 6 ~= k { XCTAssertEqual(hit[0].name, alone.zones.first { $0.low...$0.high ~= k }!.name) }
            }
            XCTAssertTrue(m.isAutoMapped, "mapping again changes nothing")
            // A root key set by hand brings it back among the notes.
            let i = m.zones.firstIndex { $0.name == "hiss" }!; m.zones[i].root = roots[0] + 2; m.autoMap()
            XCTAssertEqual(m.parked.count, 1); XCTAssertTrue(m.zones.first { $0.name == "hiss" }!.low <= roots[0] + 2)
        }
    }
    func testNothingIsPutAsideInADrumKit() {
        var m = Multisample(name: "kit", zones: [zone("tom", 40), zone("kick"), zone("bell", 70), zone("snare", 50), zone("hat")]); m.mapDrums()
        XCTAssertTrue(m.parked.isEmpty)
    }
    func testNoiseWithoutRoomIsHandedBack() {
        var m = Multisample(name: "m")
        let left = m.add(stride(from: 3, through: 123, by: 1).map { zone("n\($0)", $0) } + (0..<4).map { zone("x\($0)") })
        XCTAssertEqual(left.count, 4); XCTAssertEqual(m.zones.count, 121); XCTAssertTrue(m.parked.isEmpty)
    }
    func testRepeatedNamesCanBeToldApart() {
        var m = Multisample(name: "m", zones: [zone("Oud", 60), zone("oud ", 64), zone("Ney", 67), zone("", 70), zone("Oud", 60), zone("Tar", 50), zone("Tar", 50)])
        m.zones[5].velHigh = 60; m.zones[6].velLow = 61
        let n = m.distinctNames(), all = m.zones.map { n[$0.id]! }
        XCTAssertEqual(all, ["Oud (C4, 1)", "oud (E4)", "Ney", "Unnamed (A#4)", "Oud (C4, 2)", "Tar (D3, velocity 1–60)", "Tar (D3, velocity 61–127)"])
        let long = Multisample(name: "l", zones: [zone("A very long name of a string", 60), zone("A very long name of a horn", 62), zone("A very long name of a horn", 62), zone("Short", 1)]), s = long.shortNames(16), cut = long.zones.map { s[$0.id]! }
        XCTAssertEqual(Set(cut).count, 4); XCTAssertTrue(cut.allSatisfy { $0.count <= 16 }, "\(cut)"); XCTAssertEqual(cut[3], "Short")
        let f = ["/a/Soft/C4.wav", "/a/Loud/c4.wav", "/a/Loud/D4.wav", "/a/x/E.wav", "/a/x/E.aif"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(AudioFiles.names(for: f), ["C4 (Soft)", "c4 (Loud)", "D4", "E (wav)", "E (aif)"])
    }

    // MARK: Incomplete files

    private func save(_ d: Data, _ name: String) throws -> URL { let u = dir.appendingPathComponent(name); try d.write(to: u); return u }
    private func wav(claim: Int?, riff: Int? = nil, held: Int = 44100, tag: String = "RIFF", ds64: Int? = nil) -> Data {
        var w = ByteWriter()
        w.tag(tag); w.le32(riff ?? 36 + held * 2); w.tag("WAVE")
        if let ds64 { w.leChunk("ds64") { $0.le32(ds64 + 72); $0.le32(0); $0.le32(ds64); $0.le32(0); $0.le32(ds64 / 2); $0.le32(0); $0.le32(0) } }
        w.leChunk("fmt ") { $0.le16(1); $0.le16(1); $0.le32(44100); $0.le32(88200); $0.le16(2); $0.le16(16) }
        w.tag("data"); w.le32(claim ?? held * 2)
        for i in 0..<held { w.le16(Int(9000 * sin(Double(i) * 0.06))) }
        return w.data
    }
    /// Its length counts packets of 34 bytes, which hold 64 frames each.
    private func packedAIFC(packets: Int, held: Int) -> Data {
        var body = ByteWriter(); body.tag("AIFC")
        body.beChunk("COMM") { $0.be16(1); $0.be32(packets); $0.be16(0); $0.be16(0x400E); $0.be32(0xAC44_0000); $0.be32(0); $0.tag("ima4"); $0.be16(0) }
        body.tag("SSND"); body.be32(8 + packets * 34); body.be32(0); body.be32(0); body.data.append(Data(count: held * 34))
        var w = ByteWriter(); w.tag("FORM"); w.be32(4 + 32 + 16 + packets * 34); w.data.append(body.data)
        return w.data
    }
    private func aiff(frames: Int, chunk: Int, held: Int) -> Data {
        var body = ByteWriter(); body.tag("AIFF")
        body.beChunk("COMM") { $0.be16(1); $0.be32(frames); $0.be16(16); $0.be16(0x400E); $0.be32(0xAC44_0000); $0.be32(0) }
        body.tag("SSND"); body.be32(chunk); body.be32(0); body.be32(0)
        for i in 0..<held { body.be16(Int(9000 * sin(Double(i) * 0.06))) }
        var w = ByteWriter(); w.tag("FORM"); w.be32(4 + 26 + 8 + chunk); w.data.append(body.data)
        return w.data
    }
    func testACutFileOpensAndSaysHowMuchIsThere() throws {
        for (name, d) in [("cut.wav", wav(claim: 176_400)), ("cut64.wav", wav(claim: 0xFFFF_FFFF, riff: 0xFFFF_FFFF, tag: "RF64", ds64: 176_400)), ("cut.aif", aiff(frames: 88_200, chunk: 176_408, held: 44_100)), ("short.aif", aiff(frames: 88_200, chunk: 88_208, held: 44_100))] {
            let u = try save(d, name), s = try XCTUnwrap(AudioFiles.shortfall(u), name)
            XCTAssertEqual(s.held, 1, accuracy: 0.001, name); XCTAssertEqual(s.promised, 2, accuracy: 0.001, name)
            let z = try AudioFiles.read(u); XCTAssertEqual(Double(z.frames), 44_100, accuracy: 1, name)
        }
    }
    func testAPackedFileIsMeasuredInSeconds() throws {
        let s = try XCTUnwrap(AudioFiles.shortfall(try save(packedAIFC(packets: 1378, held: 689), "cut.aifc")))
        XCTAssertEqual(s.held, 1, accuracy: 0.001); XCTAssertEqual(s.promised, 2, accuracy: 0.001)
        XCTAssertNil(AudioFiles.shortfall(try save(packedAIFC(packets: 1378, held: 1378), "whole.aifc")))
    }
    func testAWholeOrStreamedFileIsNotCalledIncomplete() throws {
        let files = [("whole.wav", wav(claim: nil)), ("zero.wav", wav(claim: 0, riff: 0)), ("max.wav", wav(claim: 0xFFFF_FFFF, riff: 0xFFFF_FFFF)), ("near.wav", wav(claim: 0xFFFF_FFFF - 36)), ("signed.wav", wav(claim: 0x7FFF_FFFF)), ("sox.wav", wav(claim: 0x7FFF_F000)),
                     ("sloppy.wav", wav(claim: 88_244)), ("rf64.wav", wav(claim: 0xFFFF_FFFF, riff: 0xFFFF_FFFF, tag: "RF64", ds64: 88_200)), ("rf64open.wav", wav(claim: 0xFFFF_FFFF, riff: 0xFFFF_FFFF, tag: "RF64", ds64: 0)),
                     ("whole.aif", aiff(frames: 44_100, chunk: 88_208, held: 44_100)), ("zero.aif", aiff(frames: 0, chunk: 0, held: 44_100)), ("empty.wav", Data())]
        for (name, d) in files { XCTAssertNil(AudioFiles.shortfall(try save(d, name)), name) }
        XCTAssertNil(AudioFiles.shortfall(try save(AudioFiles.wav(zone("a")), "own.wav")))
    }
}
