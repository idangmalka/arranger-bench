import XCTest
@testable import BenchCore

/// Sounds, Keyboard Sets, SongBook, pads and the Pa5X's own files. Everything is built here, so no keyboard data is needed.
final class KorgSetFilesTests: XCTestCase {
    typealias Item = Bank.Item

    // MARK: Pads

    private func pad(_ kind: Int, elements: Int) -> [UInt8] {
        let p = Bank.phrase(kind, 768, Bank.note(0, 96, 60, 100) + Bank.note(384, 96, 64, 90), type: 7, key: 2)
        let empty = Bank.phrase(0, 0, [])
        let on = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, UInt8(kind), 0]), off = Bank.stream(1536, [], tail: [1, 0, 0])
        let all = (0..<elements).map { Bank.element(1, 0x22, old: false, [$0 == 0 ? on : off]) }
        return Bank.style("Inner", version: 5, present: 1, list: [1] + [Int](repeating: 2, count: elements - 1), phrases: [p, empty], elements: all)
    }

    func testPadsBecomeOneSectionOnTheRightTrack() throws {
        let data = Bank.file([Item(name: "Beat", kind: 9, slot: 0, body: pad(0, elements: 15), tag: 0x0C00_0010),
                              Item(name: "Riff", kind: 9, slot: 1, body: pad(2, elements: 1), tag: 0x0C00_0010),
                              Item(name: "Bad", kind: 9, slot: 2, body: [1, 2, 3], tag: 0x0C00_0010)])
        XCTAssertEqual(try KorgSet.padNames(data), ["Beat", "Riff", "Bad"])
        let pads = try KorgSet.readPads(data)
        XCTAssertEqual(pads.map(\.style.name), ["Beat", "Riff", "Bad"])
        XCTAssertEqual(Array(pads[0].style.parts.keys), [PartID(.variation, 1)])
        let beat = try XCTUnwrap(pads[0].style.parts[PartID(.variation, 1)]), riff = try XCTUnwrap(pads[1].style.parts[PartID(.variation, 1)])
        XCTAssertEqual(beat.tracks[StyleTrack.drum.rawValue].notes.map(\.tick), [0, 384, 768, 1152], "a pad's phrase repeats to its end")
        XCTAssertEqual(riff.tracks[StyleTrack.acc1.rawValue].notes.count, 4)
        XCTAssertEqual(riff.tracks[StyleTrack.acc1.rawValue].source, SourceChord(root: 2, type: "m"))
        XCTAssertEqual(riff.tracks[StyleTrack.acc1.rawValue].program, 32, "the sound comes from the first place")
        XCTAssertTrue(riff.tracks[StyleTrack.drum.rawValue].notes.isEmpty)
        XCTAssertTrue(pads[2].style.parts.isEmpty); XCTAssertEqual(pads[2].notes.count, 1)
        XCTAssertThrowsError(try KorgSet.readStyles(data))
    }

    // MARK: Sounds

    /// Version 1.0, two oscillators; and version 5.0, a kit with two layers.
    private func program() -> [UInt8] {
        let ref: (UInt8, UInt8) -> [UInt8] = { id, source in [UInt8](repeating: id, count: 8) + [0, 7, source, 0] }
        func osc(_ low: UInt8, _ high: UInt8) -> [UInt8] {
            let head = ref(9, 1) + ref(0, 0) + [0, 1, low, high]
            return head + [UInt8](repeating: 0, count: 179 - head.count)
        }
        var h = [UInt8](repeating: 0, count: 186); h[161] = 0xC2
        return h + osc(1, 90) + osc(91, 127)
    }
    private func kit(_ size: Int = 198) -> [UInt8] {
        var h = [UInt8](repeating: 0, count: 313); h[2] = 2
        var osc = [UInt8](repeating: 0, count: size); osc[32] = 1; osc[33] = 127
        func layer(_ user: UInt8, _ id: UInt8) -> [UInt8] { [user] + [UInt8](repeating: 0, count: 23) + [UInt8](repeating: id, count: 8) }
        return h + osc + [UInt8](repeating: 0, count: 2561) + [0x80, 2] + layer(1, 5) + layer(0, 6)
    }

    func testSoundsAreNamedAndLinked() throws {
        var x = KorgSetIndex()
        try x.addSounds(Bank.file([Item(name: "Lead", kind: 4, slot: 3, body: program(), tag: 0x1001_0018), Item(name: "Newer", kind: 4, slot: 4, body: [1, 2], tag: 0x10FF_0018)]), file: "user02.PCG")
        try x.addSounds(Bank.file([Item(name: "Kit", kind: 4, slot: 0, body: kit(), tag: 0x1005_0018)]), file: "USERDK.PCG")
        let lead = try XCTUnwrap(x.sounds[.init(msb: 121, lsb: 65, program: 3)])
        XCTAssertTrue(lead.isComplete); XCTAssertFalse(lead.isKit)
        XCTAssertEqual(lead.oscillators, [.init(high: [UInt8](repeating: 9, count: 8), low: nil, velocities: 1...90), .init(high: [UInt8](repeating: 9, count: 8), low: nil, velocities: 91...127)])
        XCTAssertEqual(x.name(.init(msb: 121, lsb: 65, program: 4)), "Newer"); XCTAssertEqual(x.sounds[.init(msb: 121, lsb: 65, program: 4)]?.isComplete, false)
        let k = try XCTUnwrap(x.sounds[.init(msb: 120, lsb: 64, program: 0)])
        XCTAssertTrue(k.isKit && k.isComplete); XCTAssertEqual(k.drumSamples, [[UInt8](repeating: 5, count: 8)])
        XCTAssertNil(KorgSetIndex.bank(file: "FACTORY.PCG")); XCTAssertEqual(KorgSetIndex.bank(file: "USERDK03.PCG")?.lsb, 66)
    }

    /// The two newest versions differ by two bytes for each oscillator.
    func testNewestSoundVersions() throws {
        for (tag, size) in [(0x1005_0018, 198), (0x1006_0018, 200)] {
            var x = KorgSetIndex()
            var two = [UInt8](repeating: 0, count: 313 + 2 * size)
            for i in 0..<2 { let o = 313 + i * size; two.replaceSubrange(o..<o + 8, with: [UInt8](repeating: UInt8(i + 1), count: 8)); two[o + 10] = 1; two[o + 32] = UInt8(1 + 64 * i); two[o + 33] = UInt8(64 + 63 * i) }
            try x.addSounds(Bank.file([Item(name: "Two", kind: 4, slot: 0, body: two, tag: tag)]), file: "USER01.PCG")
            try x.addSounds(Bank.file([Item(name: "Kit", kind: 4, slot: 0, body: kit(size), tag: tag)]), file: "USERDK01.PCG")
            let s = try XCTUnwrap(x.sounds[.init(msb: 121, lsb: 64, program: 0)])
            XCTAssertTrue(s.isComplete); XCTAssertEqual(s.oscillators.map(\.velocities), [1...64, 65...127]); XCTAssertEqual(s.oscillators.map(\.high), [[UInt8](repeating: 1, count: 8), [UInt8](repeating: 2, count: 8)])
            XCTAssertEqual(x.sounds[.init(msb: 120, lsb: 64, program: 0)]?.isComplete, true)
        }
    }

    /// Cutting a sound at any length must give a name without a crash, never wrong links.
    func testDamagedSounds() throws {
        for (raw, tag, file) in [(program(), 0x1001_0018, "USER01.PCG"), (kit(), 0x1005_0018, "USERDK01.PCG")] {
            for n in stride(from: 0, to: raw.count, by: 37) {
                var x = KorgSetIndex()
                try x.addSounds(Bank.file([Item(name: "A", kind: 4, slot: 0, body: Array(raw[..<n]), tag: tag)], packed: false), file: file)
                XCTAssertEqual(x.sounds.values.first?.isComplete, false, "\(n)")
            }
        }
    }

    // MARK: Keyboard Sets and SongBook

    func testKeyboardSets() throws {
        func track(_ i: Int, _ sound: [UInt8]) -> [UInt8] { Bank.chunk(0x0901_0108, Bank.be32(i) + [UInt8](repeating: 0, count: 8) + sound + [0, 0]) }
        let sounds: [[UInt8]] = [[121, 3, 0, 48], [121, 64, 0, 5], [121, 0, 0, 1], [120, 0, 0, 9]]
        let set = Bank.chunk(0x0300_0000, Bank.chunk(0x0A01_0000, sounds.enumerated().flatMap { track($0.offset, $0.element) }))
        let styleTracks = Bank.chunk(0x0200_0000, Bank.chunk(0x0501_0000, track(0, [120, 0, 0, 0])))
        let new = Bank.chunk(0, Bank.chunk(0x0100_0000, styleTracks + set))
        // The oldest layout is one block of fixed size: 12 bytes, the count, then effects and tracks.
        var old = [UInt8](repeating: 0, count: 673); old[12] = 1
        for (i, s) in sounds.enumerated() { old.replaceSubrange((521 + 37 * i + 8)..<(521 + 37 * i + 12), with: s) }
        let data = Bank.file([Item(name: "New", kind: 1, slot: 0, body: new, tag: 0x0902_0110), Item(name: "Old", kind: 1, slot: 1, body: Bank.chunk(8, old), tag: 0x0900_0210),
                              Item(name: "Bad", kind: 1, slot: 2, body: [1], tag: 0x0902_0110)])
        let sets = try KorgSetIndex.keyboardSets(data)
        XCTAssertEqual(sets.map(\.name), ["New", "Old", "Bad"])
        XCTAssertEqual(sets[0].sounds, sounds.map { .init(msb: Int($0[0]), lsb: Int($0[1]), program: Int($0[3])) })
        XCTAssertEqual(sets[1].sounds, sets[0].sounds); XCTAssertEqual(sets[2].sounds, [])
        XCTAssertEqual(sets[0].sounds.map(\.isUser), [false, true, false, false])
    }

    func testSongs() throws {
        let body = Bank.chunk(8, [3] + Array("Ballad\0Someone\0".utf8) + [122, 0, 0x23, 0])
        let data = Bank.file([Item(name: "My Song", kind: 11, slot: 0, body: body, tag: 0x0800_0010)], packed: false, longNames: false)
        XCTAssertEqual(try KorgSetIndex.songs(data), [.init(name: "My Song", genre: "Ballad", artist: "Someone", bpm: 122)])
    }

    // MARK: The Pa5X's own files

    private func node(_ kind: String, _ name: String, _ body: [UInt8]) -> [UInt8] { Array("\(kind)\0\(name)\0".utf8) + Bank.be32(body.count) + body }
    private func smf(_ tracks: [[UInt8]]) -> [UInt8] {
        Array("MThd".utf8) + Bank.be32(6) + Bank.be16(1) + Bank.be16(tracks.count) + Bank.be16(384) + tracks.flatMap { Array("MTrk".utf8) + Bank.be32($0.count) + $0 }
    }
    private func clip(_ name: String, extra: [[UInt8]] = [], xml: String = "<CLIP><PARAMS/></CLIP>") -> [UInt8] {
        // A set-up bar of 1536 ticks, then one 4/4 bar with a note on beat 2.
        let setup: [UInt8] = [0, 0xB0, 0, 121, 0, 0xB0, 32, 64, 0, 0xC0, 5, 0, 0xB0, 7, 99, 0x8C, 0, 0xFF, 0x2F, 0]
        let music: [UInt8] = [0x8F, 0, 0x90, 60, 100, 0x81, 0x40, 0x80, 60, 0, 0x87, 0x40, 0xFF, 0x2F, 0]
        return node("Branch", name, node("Leaf", "Main.mid", smf([setup, music] + extra)) + node("Leaf", "ClipDescription.xml", Array(xml.utf8)))
    }
    private func stage(_ scenes: [UInt8]) -> Data {
        let core = node("Branch", "Main.ssn", node("Branch", "SongStyle1.scn", node("Branch", "Groove.stc", node("Branch", "Main.ssn", scenes))) + node("Branch", "PadSet1.scn", clip("Clap.pdc")))
        let body = core + node("Leaf", "StageDescription.xml", Array("<STAGE><PARAMS><Tempo value=\"600000\"/></PARAMS></STAGE>".utf8))
        return Data(Array("Root\0\u{1}\0".utf8) + Bank.be32(body.count) + body)
    }
    private let meter = Array("<SCENE><PARAMS><TimeSignature numerator=\"4\" denominator=\"2\"/></PARAMS></SCENE>".utf8)

    func testPa5XStyle() throws {
        let scenes = node("Branch", "Var1.scn", clip("Bass.pdc") + node("Leaf", "SceneDescription.xml", meter))
            + node("Branch", "CountIn.scn", clip("Acc1.pdc", xml: "<CLIP><CHORD_TABLE><Maj cv=\"1\"/><Min cv=\"2\"/></CHORD_TABLE></CLIP>") + node("Leaf", "SceneDescription.xml", meter))
        let tree = try KorgTree(stage(scenes)), r = try tree.style()
        XCTAssertEqual(r.style.name, "Groove"); XCTAssertEqual(r.style.bpm, 100); XCTAssertEqual(r.style.ppq, 384)
        let v = try XCTUnwrap(r.style.parts[PartID(.variation, 1)]), bass = v.tracks[StyleTrack.bass.rawValue]
        XCTAssertEqual(v.bars, 1)
        XCTAssertEqual(bass.notes.map { [$0.tick, $0.length, $0.key, $0.velocity] }, [[384, 192, 60, 100]])
        XCTAssertEqual([bass.bankMSB, bass.bankLSB, bass.program, bass.volume], [121, 64, 5, 99])
        XCTAssertEqual(r.style.parts[PartID(.intro, 3)]?.tracks[StyleTrack.acc1.rawValue].notes.count, 1)
        XCTAssertTrue(r.notes[0].contains("experimental"))
        XCTAssertEqual(tree.attachments().pads, ["Clap"])
    }

    func testDamagedPa5XFilesNeverCrash() throws {
        let good = [UInt8](stage(node("Branch", "Var1.scn", clip("Bass.pdc") + node("Leaf", "SceneDescription.xml", meter))))
        XCTAssertNoThrow(try KorgTree(Data(good)).style())
        for n in 0..<good.count { XCTAssertThrowsError(try KorgTree(Data(good[..<n]))) }
        for i in good.indices { var b = good; b[i] ^= 0xFF; _ = try? KorgTree(Data(b)).style() }
    }

    // MARK: Real files, only when a folder is given

    /// KORG_SET=/path/to/some.SET prints what is read. Does nothing otherwise.
    func testRealSet() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_SET"] else { return }
        func files(_ dir: String, _ ext: String) -> [URL] {
            let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path).appendingPathComponent(dir), includingPropertiesForKeys: nil)
            return (e?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension.uppercased() == ext && !$0.hasDirectoryPath }.sorted { $0.path < $1.path }
        }
        var x = KorgSetIndex(), sets = 0, resolved = 0, user = 0, fours = 0, songs = 0, pads = 0, playing = 0, notes = 0
        for f in files("SOUND", "PCG") { try x.addSounds(Data(contentsOf: f), file: f.lastPathComponent) }
        for f in files("KEYBOARDSET", "PRF") + files("PERFORM", "PRF") {
            for k in try KorgSetIndex.keyboardSets(Data(contentsOf: f)) { sets += 1; fours += k.sounds.count == 4 ? 1 : 0; for s in k.sounds where s.isUser { user += 1; resolved += x.name(s) == nil ? 0 : 1 } }
        }
        for f in files("SONGBOOK", "SBD") { songs += try KorgSetIndex.songs(Data(contentsOf: f)).count }
        for f in files("PAD", "PAD") {
            for p in try KorgSet.readPads(Data(contentsOf: f)) { pads += 1; let n = p.style.parts.values.flatMap(\.tracks).map(\.notes.count).reduce(0, +); notes += n; playing += n > 0 ? 1 : 0 }
        }
        let all = x.sounds.values
        print("REAL sounds \(all.count), complete \(all.filter(\.isComplete).count), kits \(all.filter(\.isKit).count), oscillators \(all.map(\.oscillators.count).reduce(0, +)), user drum samples \(all.map(\.drumSamples.count).reduce(0, +)); keyboard sets \(sets), with four sounds \(fours), user sounds named \(resolved)/\(user); songs \(songs); pads \(pads), with notes \(playing), notes \(notes)")
    }
}
