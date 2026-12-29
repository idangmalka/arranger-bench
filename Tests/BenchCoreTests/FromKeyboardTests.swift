import XCTest
@testable import BenchCore

/// Builds the Pa5X's own files (.STG and its relatives) from made-up music.
private enum Tree {
    static func node(_ kind: String, _ name: String, _ body: [UInt8]) -> [UInt8] { Array("\(kind)\0\(name)\0".utf8) + Bank.be32(body.count) + body }
    static func branch(_ name: String, _ body: [UInt8]) -> [UInt8] { node("Branch", name, body) }
    static func leaf(_ name: String, _ text: String) -> [UInt8] { node("Leaf", name, Array(text.utf8)) }
    static func file(_ body: [UInt8]) -> [UInt8] { Array("Root\0\u{1}\0".utf8) + Bank.be32(body.count) + body }

    static func smf(_ tracks: [[UInt8]]) -> [UInt8] {
        Array("MThd".utf8) + Bank.be32(6) + Bank.be16(1) + Bank.be16(tracks.count) + Bank.be16(384) + tracks.flatMap { Array("MTrk".utf8) + Bank.be32($0.count) + $0 }
    }
    static func varlen(_ v: Int) -> [UInt8] { var out = [UInt8(v & 127)], x = v >> 7; while x > 0 { out.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }; return out }
    static func track(_ events: [(Int, [UInt8])], end: Int) -> [UInt8] {
        var out: [UInt8] = [], last = 0
        for (t, b) in events + [(end, [0xFF, 0x2F, 0])] { out += varlen(t - last) + b; last = t }
        return out
    }
    /// The set-up bar, with a Korg SysEx in it as in owners' files.
    static let setup = track([(0, [0xF0, 5, 0x42, 0x7F, 0x78, 2, 0xF7]), (24, [0xB0, 0, 121]), (24, [0xB0, 32, 64]), (24, [0xC0, 5]), (24, [0xB0, 7, 99])], end: 1536)
    /// One note per bar on `key`, or an empty placeholder.
    static func music(_ key: UInt8?, bars: Int = 1, from: Int = 1536) -> [UInt8] {
        guard let key else { return track([], end: from) }
        return track((0..<bars).flatMap { b in [(from + b * 1536 + 96, [0x90, key, 100]), (from + b * 1536 + 288, [0x80, key, 0])] }, end: from + bars * 1536)
    }
    static func table(_ cv: (Int) -> Int) -> String { "<CHORD_TABLE>" + KorgTree.chordNames.enumerated().map { "<\($1) cv=\"\(cv($0))\"/>" }.joined() + "</CHORD_TABLE>" }
    static func clip(_ name: String, _ tracks: [[UInt8]], xml: String = "") -> [UInt8] {
        branch(name + ".pdc", node("Leaf", "Main.mid", smf(tracks)) + leaf("ClipDescription.xml", "<CLIP><PARAMS>\(xml)</PARAMS></CLIP>"))
    }
    static func scene(_ name: String, _ clips: [UInt8], beats: Int = 4) -> [UInt8] {
        branch(name + ".scn", clips + leaf("SceneDescription.xml", "<SCENE><PARAMS><TimeSignature numerator=\"\(beats)\" denominator=\"2\"/></PARAMS></SCENE>"))
    }
    static func style(_ scenes: [UInt8]) -> [UInt8] {
        file(branch("Main.ssn", branch("SongStyle1.scn", branch("Groove.stc", branch("Main.ssn", scenes)))) + leaf("StageDescription.xml", "<STAGE><PARAMS><Tempo value=\"600000\"/></PARAMS></STAGE>"))
    }
    /// Minor chords play the second variation, sevenths the third, and so on to the sixth.
    static let six = "<ORIGINAL_CHORD>" + (1...6).map { "<CV\($0) root=\"\($0)\" chord=\"\($0 == 2 ? "Min7" : "Maj")\"/>" }.joined() + "</ORIGINAL_CHORD>" + table { $0 % 6 + 1 }
    static func good() -> [UInt8] {
        style(scene("Var1", clip("Bass", [setup] + (0..<6).map { music(UInt8(40 + $0), bars: $0 + 1) }, xml: six) + clip("Drum", [setup] + (0..<6).map { music(UInt8(60 + $0), bars: $0 + 1) }, xml: six))
            + scene("Intro1", clip("Acc1", [setup, music(70), music(71)])))
    }
}

final class FromKeyboardTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    @discardableResult private func put(_ path: String, _ bytes: some Sequence<UInt8>) throws -> URL {
        let u = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: u)
        return u
    }
    private func bank(_ kind: Int, tag: Int? = nil, longNames: Bool = true) -> Data {
        Bank.file([.init(name: "A", kind: kind, slot: 0, body: [1, 2, 3, 4], tag: tag ?? (kind == 5 ? 0x1105_0018 : 0x0700_0010))], packed: false, longNames: longNames)
    }

    // MARK: What a folder holds

    func testEveryKindOfEntryIsSorted() throws {
        let known: [Int: KorgFolder.Kind] = [2: .styleBank, 4: .soundBank, 5: .keyMap, 6: .sampleBank, 9: .padBank]
        for long in [true, false] {
            for kind in 0...255 {
                // The name says nothing useful, so only the content can decide.
                XCTAssertEqual(KorgFolder.kind(of: try put("X.BIN", bank(kind, longNames: long))), known[kind] ?? .ignored, "\(kind)")
                XCTAssertEqual(KorgFolder.kind(of: try put("X.STY", bank(kind, longNames: long))), known[kind] ?? .ignored, "\(kind)")
            }
        }
        for tag in 0...255 { XCTAssertEqual(KorgFolder.kind(of: try put("RAM.KMP", bank(5, tag: tag << 24 | 0x05_0018))), tag == 0x11 ? .keyMap : .ignored, "An older layout") }
    }

    /// Every value of every byte that names a container or its version: only the right one is taken, and nothing crashes.
    func testEveryBytePatternOfTheContainerTags() throws {
        let sty = [UInt8](bank(2)), stg = Tree.good()
        XCTAssertEqual(Array(sty[0..<4]), [1, 0, 1, 0x14])
        let toc = 16 + 12 // Outer head, then the KORF block.
        XCTAssertEqual(Array(sty[toc..<toc + 4]), [5, 1, 0, 0x18])
        for (good, places, kind) in [(sty, Array(0..<4), KorgFolder.Kind.styleBank), (stg, Array(0..<7), .pa5xStyle)] {
            for i in places { for v in UInt8.min...255 { var b = good; b[i] = v; XCTAssertEqual(KorgFolder.kind(of: try put("X.BIN", b)), v == good[i] ? kind : .other, "byte \(i) = \(v)") } }
        }
        for i in toc..<toc + 4 {
            for v in UInt8.min...255 {
                var b = sty; b[i] = v
                // 05010118 is a third known kind of contents.
                let known = v == sty[i] || i == toc + 2 && v == 1
                if !(i == toc + 1 && v == 0) { XCTAssertEqual(KorgFolder.kind(of: try put("X.BIN", b)), known ? .styleBank : .other, "byte \(i) = \(v)") }
            }
        }
    }

    func testPa5XFilesAreToldApart() throws {
        let sound = Tree.node("Leaf", "Main.mid", Tree.smf([Tree.setup])), words = Tree.leaf("ClipDescription.xml", "<CLIP/>")
        let set = Tree.file(Tree.branch("Main.ssn", Tree.branch("RTTracks.scn", Tree.branch("Lower.plc", sound))) + words), pad = Tree.file(sound + words)
        XCTAssertEqual(KorgFolder.kind(of: try put("A.STG", Tree.good())), .pa5xStyle); XCTAssertEqual(KorgFolder.kind(of: try put("A.KSC", set)), .ignored)
        XCTAssertEqual(KorgFolder.kind(of: try put("A.PDC", pad)), .pa5xPad); XCTAssertEqual(KorgFolder.kind(of: try put("A.CSC", pad)), .ignored)
        XCTAssertEqual(KorgFolder.kind(of: try put("A.pcm", pad)), .pa5xPad, "The content counts, not the name")
    }

    func testDamagedFilesGoToTheReaderThatCanSayWhy() throws {
        for (name, kind) in [("A.PCM", KorgFolder.Kind.sampleBank), ("A.STY", .styleBank), ("A.PAD", .padBank), ("A.PCG", .soundBank), ("RAM.KMP", .keyMap), ("A.SBD", .ignored), ("A.XYZ", .other)] {
            XCTAssertEqual(KorgFolder.kind(of: try put(name, bank(2).prefix(60))), kind, name)
        }
        XCTAssertEqual(KorgFolder.kind(of: try put("Empty.PCM", [])), .other); XCTAssertEqual(KorgFolder.kind(of: folder.appendingPathComponent("gone.PCM")), .sampleBank)
        XCTAssertEqual(mkfifo(folder.appendingPathComponent("pipe.sty").path, 0o600), 0)
        XCTAssertEqual(KorgFolder.kind(of: folder.appendingPathComponent("pipe.sty")), .styleBank, "A pipe must not hang")
    }

    func testAWholeSet() throws {
        for (path, bytes) in [("My.KST/PCM/RAM10.PCM", bank(6)), ("My.KST/PCM/RAM2.PCM", bank(6)), ("My.KST/PCM/._RAM2.PCM", bank(6)), ("My.KST/MULTISMP/RAM.KMP", bank(5)), ("My.KST/STYLE/USER01/Groove.STG", Data(Tree.good())),
                              ("My.KST/STYLE/OLD.STY", bank(2)), ("My.KST/PAD/USER01.PAD", bank(9)), ("My.KST/SOUND/USER01.PCG", bank(4)), ("My.KST/GLOBAL/GLOBAL.GBL", bank(3)), ("My.KST/KEYBOARDSET/A/One.KSC", Data(Tree.file([]))),
                              ("My.KST/readme.txt", Data("hello".utf8)), ("Another.SET/MULTISMP/RAM.KMP", bank(5)), ("Triton/PIANO.KMP", Data("MSP1".utf8)), ("Triton/PIANO.KSC", Data("#KORG Script Version 1.0".utf8)),
                              ("Mine.abench/inside.PCM", bank(6))] { try put(path, bytes) }
        let one = folder.appendingPathComponent("My.KST/STYLE/OLD.STY")
        let f = KorgFolder.scan([folder, one])
        func names(_ u: [URL]) -> [String] { u.map(\.lastPathComponent) }
        XCTAssertEqual(names(f.banks), ["RAM2.PCM", "RAM10.PCM"]); XCTAssertEqual(f.keyMap?.path.contains("My.KST"), true, "The set with the banks wins"); XCTAssertEqual(f.otherKeyMaps.count, 1)
        XCTAssertEqual(Set(names(f.styles)), ["Groove.STG", "OLD.STY"]); XCTAssertEqual(f.styles.count, 2, "A file given twice counts once")
        XCTAssertEqual(names(f.pads), ["USER01.PAD"]); XCTAssertEqual(names(f.sounds), ["USER01.PCG"]); XCTAssertEqual(Set(names(f.ignored)), ["GLOBAL.GBL", "One.KSC"])
        XCTAssertEqual(Set(names(f.other)), ["readme.txt", "PIANO.KMP", "PIANO.KSC"])
        XCTAssertTrue(KorgFolder.scan([]).banks.isEmpty)
        XCTAssertEqual(names(KorgFolder.scan([one]).styles), ["OLD.STY"])
    }

    func testLinks() throws {
        let fm = FileManager.default, set = folder.appendingPathComponent("real"), links = folder.appendingPathComponent("links"), link = links.appendingPathComponent("My")
        let bank = try put("real/PCM/RAM01.PCM", bank(6))
        try fm.createDirectory(at: links, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: set)
        try fm.createSymbolicLink(at: set.appendingPathComponent("loop"), withDestinationURL: set)
        for given in [[set], [link], [link, set, bank]] {
            let f = KorgFolder.scan(given)
            XCTAssertEqual(f.banks.map(\.lastPathComponent), ["RAM01.PCM"]); XCTAssertTrue(f.other.isEmpty, "A folder is not a file")
        }
        XCTAssertTrue(KorgFolder.scan([links]).other.isEmpty)
        // A link to a file is that file, and counts once.
        try fm.createSymbolicLink(at: links.appendingPathComponent("RAM01.PCM"), withDestinationURL: bank)
        XCTAssertEqual(KorgFolder.scan([links]).banks.count, 1); XCTAssertEqual(KorgFolder.scan([links, set]).banks.count, 1)
    }

    /// What the app itself writes for a Triton must still reach the Triton reader, and open.
    func testTritonFilesStillOpen() throws {
        var m = Multisample(name: "Flute"); m.zones = [Zone(name: "C4", sampleRate: 44100, channels: [(0..<2000).map { sin(Float($0) / 20) * 0.5 }])]
        for f in try Korg.export([m], named: "Flute", for: .workstation).files { try put(f.0, f.1) }
        let f = KorgFolder.scan([folder])
        XCTAssertNil(f.keyMap); XCTAssertTrue(f.ignored.isEmpty && f.banks.isEmpty)
        let ksc = try XCTUnwrap(f.other.first { $0.pathExtension.uppercased() == "KSC" }), kmp = try XCTUnwrap(f.other.first { $0.pathExtension.uppercased() == "KMP" })
        XCTAssertEqual(try Korg.readKSC(ksc).multisamples.first?.zones.count, 1); XCTAssertEqual(try Korg.readKMP(kmp).multisample.zones.count, 1)
    }

    // MARK: Pa5X styles

    func testSixChordVariations() throws {
        let r = try KorgTree(Data(Tree.good())).style(), s = r.style
        XCTAssertEqual(s.parts.keys.sorted(), (1...6).map { PartID(.variation, 1, $0) } + [PartID(.intro, 1), PartID(.intro, 1, 2)])
        for n in 1...6 {
            let cv = try XCTUnwrap(s.parts[PartID(.variation, 1, n)]), bass = cv.tracks[StyleTrack.bass.rawValue], drum = cv.tracks[StyleTrack.drum.rawValue]
            XCTAssertEqual(cv.bars, n)
            XCTAssertEqual(bass.notes.map { [$0.tick, $0.length, $0.key, $0.velocity] }, (0..<n).map { [$0 * 1536 + 96, 192, 39 + n, 100] })
            XCTAssertEqual(drum.notes.map(\.key), [Int](repeating: 59 + n, count: n)); XCTAssertNil(drum.source)
            XCTAssertEqual([bass.bankMSB, bass.bankLSB, bass.program, bass.volume], [121, 64, 5, 99], "All variations share the track's sound")
            XCTAssertEqual(bass.source, SourceChord(root: n, type: n == 2 ? "m7" : "Maj"))
            XCTAssertEqual(cv.chords, KorgSet.chordTypes.indices.filter { $0 % 6 + 1 == n }.map { KorgSet.chordTypes[$0] })
        }
        XCTAssertTrue(r.notes[0].contains("experimental")); XCTAssertTrue(s.checkText.contains("Set the same Chord Table"))
        XCTAssertFalse(r.notes.contains { $0.contains("does not know") })
        XCTAssertEqual(try Style.read(s.midi().data(), name: "x").style.parts.keys.sorted(), s.parts.keys.sorted())
    }

    func testVariationsThatWereNeverRecorded() throws {
        // Only 1 and 6 hold music. The empty tracks between them keep the numbers right.
        let xml = Tree.table { $0 == 7 ? 6 : 1 }, s = Tree.setup, m = Tree.music
        var r = try KorgTree(Data(Tree.style(Tree.scene("Var2", Tree.clip("Acc3", [s, m(50, 1, 1536), m(nil, 1, 1536), m(nil, 1, 1536), m(nil, 1, 1536), m(nil, 1, 1536), m(55, 1, 1536)], xml: xml))))).style()
        XCTAssertEqual(r.style.parts.keys.sorted(), [PartID(.variation, 2), PartID(.variation, 2, 6)]); XCTAssertEqual(r.style.parts[PartID(.variation, 2, 6)]?.chords, ["m"])
        // A Fill has two. More empty tracks are harmless, but music there is not understood.
        r = try KorgTree(Data(Tree.style(Tree.scene("Fill1", Tree.clip("Acc1", [s, m(50, 1, 1536), m(nil, 1, 1536), m(nil, 1, 1536)]))))).style()
        XCTAssertEqual(r.style.parts.keys.sorted(), [PartID(.fill, 1)]); XCTAssertFalse(r.notes.contains { $0.contains("does not know") })
        // Each track has a table of its own. The one that chooses says which chords go where, and the other one is heard on all of them.
        r = try KorgTree(Data(Tree.style(Tree.scene("Var1", Tree.clip("Acc1", [s, m(50, 1, 1536), m(51, 1, 1536)], xml: xml) + Tree.clip("Bass", [s, m(50, 1, 1536), m(51, 2, 1536)], xml: Tree.table { _ in 1 }))))).style()
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.chords, KorgSet.chordTypes.filter { $0 != "m" }); XCTAssertEqual(r.style.parts[PartID(.variation, 1, 2)]?.chords, [])
        let six = try XCTUnwrap(r.style.parts[PartID(.variation, 1, 6)])
        XCTAssertEqual(six.chords, ["m"]); XCTAssertEqual(six.tracks.map { $0.notes.map(\.key) }.filter { !$0.isEmpty }, [[50]]); XCTAssertEqual(six.tracks[0].notes.count, 1, "the bass, which plays its first pattern on every chord")
        XCTAssertTrue(r.notes.contains { $0.contains("shorter than others") })
        r = try KorgTree(Data(Tree.style(Tree.scene("Var1", Tree.clip("Acc1", [s, m(50, 1, 1536), m(51, 1, 1536)], xml: Tree.table { _ in 1 }))))).style()
        XCTAssertTrue(r.style.checkText.contains("never to choose them.\nVariation 1, chord variation 2"), r.style.checkText)
    }

    func testAnUnexpectedShapeGivesAnEmptySectionAndANote() throws {
        let s = Tree.setup, one = Tree.music(50), fine = Tree.scene("Var2", Tree.clip("Bass", [s, one]))
        let bad: [(String, [UInt8])] = [
            ("seven variations", Tree.clip("Bass", [s] + [[UInt8]](repeating: one, count: 7))),
            ("notes in the set-up bar", Tree.clip("Bass", [s, Tree.music(50, from: 0)])),
            ("notes in the set-up track", Tree.clip("Bass", [one])),
            ("no MIDI file", Tree.branch("Bass.pdc", Tree.leaf("ClipDescription.xml", "<CLIP/>"))),
            ("a cut MIDI file", Tree.branch("Bass.pdc", Tree.node("Leaf", "Main.mid", Array(Tree.smf([s, one]).dropLast(9))))),
            ("a track twice", Tree.clip("Bass", [s, one]) + Tree.clip("Bass", [s, one])),
        ]
        for (what, clip) in bad {
            // A sound track beside it is left out too: half a section would pass for a whole one.
            let r = try KorgTree(Data(Tree.style(fine + Tree.scene("Var1", Tree.clip("Drum", [s, one]) + clip)))).style()
            XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.isEmpty, true, what); XCTAssertEqual(r.style.parts[PartID(.variation, 2)]?.isEmpty, false, what)
            XCTAssertTrue(r.notes.contains { $0.contains("does not know") && $0.contains("Variation 1") && !$0.contains("Variation 2") }, what)
        }
        let guitar = try KorgTree(Data(Tree.style(Tree.scene("Var1", Tree.clip("Drum", [s, one]) + Tree.clip("Acc1", [s, one], xml: "<Pattern type=\"Guitar\"/>"))))).style()
        XCTAssertEqual(guitar.style.parts[PartID(.variation, 1)]?.tracks[StyleTrack.acc1.rawValue].notes.count, 1); XCTAssertEqual(guitar.style.parts[PartID(.variation, 1)]?.tracks[StyleTrack.acc1.rawValue].isGuitar, true)
        XCTAssertTrue(guitar.style.checkText.contains("Strumming on Acc 1") && guitar.style.checkText.contains("Variation 1, chord variation 1: Acc 1"))
        XCTAssertThrowsError(try KorgTree(Data(Tree.good().dropLast())))
        XCTAssertThrowsError(try KorgTree(Data(Tree.file(Tree.leaf("A.xml", "<A/>")))).style())
    }

    /// The description says what is strumming and which chord plays what. Without it the notes cannot be trusted.
    func testUnreadableDescriptions() throws {
        let s = Tree.setup, one = Tree.music(24), midi = Tree.node("Leaf", "Main.mid", Tree.smf([s, one])), guitar = "<Pattern type=\"Guitar\"/>", v1 = PartID(.variation, 1)
        let meter = Tree.leaf("SceneDescription.xml", "<SCENE><TimeSignature numerator=\"3\" denominator=\"2\"/></SCENE>"), good = Tree.clip("Acc1", [s, one])
        func acc(_ xml: [UInt8]) -> [UInt8] { Tree.branch("Acc1.pdc", midi + xml) }
        func text(_ x: String) -> [UInt8] { acc(Tree.leaf("ClipDescription.xml", x)) }
        func read(_ body: [UInt8]) throws -> (style: Style, notes: [String]) { try KorgTree(Data(Tree.style(Tree.branch("Var1.scn", body)))).style() }
        let bad: [(String, [UInt8])] = [
            ("malformed", text("<CLIP><A & b/>\(guitar)</CLIP>") + meter), ("malformed at the end", text("<CLIP>\(guitar)</CLIP")  + meter), ("empty", text("") + meter), ("missing", acc([]) + meter),
            ("too large", text("<CLIP>" + String(repeating: " ", count: 1 << 20) + guitar + "</CLIP>") + meter),
            ("malformed scene", good + Tree.leaf("SceneDescription.xml", "<SCENE><TimeSignature")), ("empty scene", good + Tree.leaf("SceneDescription.xml", "")),
            ("no number", good + Tree.leaf("SceneDescription.xml", "<SCENE><TimeSignature numerator=\"x\" denominator=\"2\"/></SCENE>")),
        ]
        for (what, body) in bad {
            let r = try read(body)
            XCTAssertEqual(r.style.parts[v1]?.isEmpty, true, what); XCTAssertTrue(r.notes.contains { $0.contains("does not know") && $0.contains("Variation 1") }, what)
        }
        // A track without notes has nothing to misunderstand.
        var r = try read(good + Tree.branch("Acc2.pdc", Tree.node("Leaf", "Main.mid", Tree.smf([s]))) + meter)
        XCTAssertEqual(r.style.parts[v1]?.tracks[StyleTrack.acc1.rawValue].notes.count, 1); XCTAssertEqual(r.style.parts[v1]?.beats, 3); XCTAssertFalse(r.notes.contains { $0.contains("4/4") })
        r = try read(good)
        XCTAssertEqual(r.style.parts[v1]?.beats, 4); XCTAssertTrue(r.notes.contains { $0.contains("4/4 is assumed: Variation 1") })
        // Nothing but strumming is still a style with patterns.
        r = try read(text("<CLIP>\(guitar)</CLIP>") + meter)
        XCTAssertEqual(r.style.checks.map(\.kind), [.guitar, .sounds]); XCTAssertFalse(r.notes.contains { $0.contains("no patterns") })
    }

    func testChordTablesThatLoseSomething() throws {
        func read(_ xml: String, _ tracks: Int = 2) throws -> (style: Style, notes: [String]) {
            try KorgTree(Data(Tree.style(Tree.scene("Var1", Tree.clip("Bass", [Tree.setup] + (0..<tracks).map { Tree.music(UInt8(40 + $0)) }, xml: xml))))).style()
        }
        func says(_ r: (style: Style, notes: [String]), _ x: String) -> Bool { r.notes.contains { $0.contains(x) } }
        let whole = Tree.table { $0 % 2 + 1 }, lost = "could not be read", silent = "have no notes here"
        var r = try read(whole)
        XCTAssertFalse(says(r, lost) || says(r, silent)); XCTAssertEqual(r.style.parts.values.map(\.chords.count), [12, 12])
        for (what, xml) in [("a name missing", whole.replacingOccurrences(of: "<Dim7 cv=\"2\"/>", with: "")), ("a name spelled differently", whole.replacingOccurrences(of: "Dim7 ", with: "dim7 ")),
                            ("no known name", "<CHORD_TABLE><Major cv=\"1\"/><Minor cv=\"2\"/></CHORD_TABLE>"), ("0", Tree.table { $0 }), ("7", Tree.table { $0 == 3 ? 7 : 1 })] {
            r = try read(xml)
            XCTAssertTrue(says(r, "\(lost), so the chords of their chord variations are not shown: Variation 1."), what); XCTAssertTrue(r.style.parts.values.allSatisfy(\.chords.isEmpty), what); XCTAssertEqual(r.style.parts.count, 2)
            XCTAssertFalse(says(try read(xml, 1), lost), "One variation has nothing to choose between")
        }
        for tracks in [1, 2] {
            r = try read(Tree.table { $0 == 0 ? 5 : $0 == 7 ? 6 : 1 }, tracks)
            XCTAssertTrue(says(r, "\(silent): Variation 1, chord variation 5 (Maj); Variation 1, chord variation 6 (m).")); XCTAssertFalse(says(r, lost))
        }
        XCTAssertFalse(says(try read(""), lost), "No table at all")
    }

    // MARK: RX noises

    func testCopiesOfANoiseAreNoises() {
        let n = StyleNote(tick: 480, length: 60, key: 100, velocity: 90, isNoise: true), c = n.copy(tick: 960, length: 30)
        XCTAssertNotEqual(c.id, n.id); XCTAssertEqual([c.tick, c.length, c.key, c.velocity], [960, 30, 100, 90]); XCTAssertTrue(c.isNoise)
        XCTAssertFalse(StyleNote(tick: 0, length: 1, key: 1, velocity: 1).copy(tick: 0, length: 1).isNoise)
    }

    func testNoisesAreKeptSavedAndExported() throws {
        let noise = StyleNote(tick: 480, length: 60, key: 100, velocity: 90, isNoise: true), note = StyleNote(tick: 0, length: 480, key: 60, velocity: 90)
        var s = Style.template(); let p = PartID(.variation, 1)
        s.parts[p]!.tracks[3].notes = [note, noise]; s.parts[p]!.tracks[3].source = SourceChord(root: 0, type: "Maj")
        let back = try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s); XCTAssertEqual(back.parts[p]!.tracks[3].notes.map(\.isNoise), [false, true])
        // A note saved by an earlier version has no such field, and a plain note still looks the same to that version.
        let plain = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCTAssertFalse(plain.contains("noise")); XCTAssertFalse(try JSONDecoder().decode(StyleNote.self, from: Data(plain.utf8)).isNoise)
        var off = noise; off.isNoise = false; off.id = note.id; XCTAssertEqual(off, { var n = StyleNote(tick: 480, length: 60, key: 100, velocity: 90); n.id = note.id; return n }())
        XCTAssertEqual(try Style.read(s.midi().data(), name: "x").style.parts[p]!.tracks[3].notes.map(\.key), [60, 100])
        // On another chord the music moves and the noise stays, because its key picks the noise.
        XCTAssertEqual(s.following(root: 2, type: "Maj", part: p).parts[p]!.tracks[3].notes.map(\.key), [62, 100])
        XCTAssertEqual(Style.tidied([noise, StyleNote(tick: 480, length: 90, key: 100, velocity: 20)]).map(\.isNoise), [false], "A real note must not be silenced by a noise on its key")
    }

    /// The noises of a Guitar Mode track are kept with its commands, and counted.
    func testNoisesOfGuitarTracksAreNamed() throws {
        for noise in [true, false] {
            let p = Bank.phrase(3, 1536, Bank.note(0, 96, 24, 90) + (noise ? [(400, [0x0D, 100, 0xE0]), (450, [0x0C, 100, 0xC0])] : []))
            let body = Bank.style("G", version: 5, present: 0x7FFF, list: [1], phrases: [p], elements: (0..<15).map { Bank.element(1, 0x22, old: false, [$0 == 0 ? Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 3, 3]) : Bank.stream(1536, [], tail: [0])]) })
            let r = try XCTUnwrap(KorgSet.readStyles(Bank.file([.init(name: "G", kind: 2, slot: 0, body: body)], packed: false)).first)
            XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.tracks[3].notes.map(\.isNoise), noise ? [false, true] : [false]); XCTAssertEqual(r.style.checks.first?.kind, .guitar)
            XCTAssertEqual(r.style.checkText.contains("1 RX noise."), noise)
        }
    }

    // MARK: One chord variation

    func testSingleVariation() throws {
        var s = Style.template(); let p = PartID(.variation, 1), hidden = PartID(.variation, 2, 1), end = s.parts[hidden]!.length(s.ppq)
        s.parts[p]!.tracks[0].notes = [StyleNote(tick: 0, length: 100, key: 40, velocity: 90)]; s.parts[p]!.tracks[0].volume = 77
        s.parts[p]!.tracks[1].notes = [StyleNote(tick: 0, length: 100, key: 36, velocity: 90)]
        s.parts[p]!.tracks[2].notes = [StyleNote(tick: 0, length: 100, key: 80, velocity: 90, isNoise: true)]
        s.parts[p]!.tracks[0].controls = [MIDIEvent(50, .channel(status: 0xB8, d1: 7, d2: 5))]
        s.parts[p]!.tracks[4].volume = 9
        s.parts[hidden]!.tracks[0].notes = [StyleNote(tick: end, length: 100, key: 40, velocity: 90)]
        func volumes(_ f: MIDIFile) -> [[Int]] { f.events.compactMap { if case let .channel(st, 7, v) = $0.kind, st & 0xF0 == 0xB0 { [$0.tick, Int(st & 15) + 1, Int(v)] } else { nil } } }
        for m in KeyboardModel.allCases where m.isPa { XCTAssertEqual(volumes(try s.midi(only: p, for: m, volumes: true)), [[0, 9, 77], [0, 10, 100], [0, 11, 100]]); XCTAssertEqual(volumes(try s.midi(only: p, for: m)), []) }
        XCTAssertEqual(volumes(s.midi(for: .pa5x)), []); XCTAssertEqual(volumes(s.midi(for: .pa5x, volumes: true)), [], "A whole style never holds volumes")
        XCTAssertEqual(try s.midi(only: p, for: .pa5x).data(), s.midi(only: Optional(p), for: Optional(KeyboardModel.pa5x)).data())
        XCTAssertThrowsError(try s.midi(only: hidden, for: .pa5x)) { XCTAssertEqual($0.localizedDescription, "All notes of Variation 2 lie after its last bar, so the file would be silent. Add bars to the section, then export again.") }
        XCTAssertThrowsError(try s.midi(only: PartID(.variation, 3), for: .pa5x)) { XCTAssertTrue($0.localizedDescription.contains("has no notes")) }
        XCTAssertThrowsError(try s.midi(only: PartID(.variation, 1, 5), for: .pa5x)) { XCTAssertTrue($0.localizedDescription.contains("chord variation 5")) }
    }

    // MARK: Real files, only when a folder is given

    /// KORG_STY=/path/to/STYLE counts what is read there. Where a set holds the keyboard's own export of Variation 1
    /// as V1-CV1.MID, its notes must equal ours.
    func testRealStyles() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_STY"] else { return }
        let f = KorgFolder.scan([URL(fileURLWithPath: path)])
        var styles = 0, read = 0, phrases = 0, guitar = 0, parsed = 0, played = 0, exported = 0
        for u in f.styles {
            let data = try Data(contentsOf: u), all = try KorgSet.readStyles(data)
            styles += all.count; read += all.filter { !$0.style.parts.isEmpty }.count
            for s in all {
                for cv in s.style.parts.values { played += cv.tracks.map { $0.notes.filter(\.isNoise).count }.reduce(0, +) }
                for p in s.style.exportedParts { var cv = s.style.parts[p]!; cv.clip(s.style.ppq); exported += cv.tracks.map { Style.separated($0.notes).filter(\.isNoise).count }.reduce(0, +) }
            }
            var budget = KorgSet.Budget(unpacked: 64 << 20, events: 10_000_000)
            for (i, r) in try KorgSet.container(data).filter({ $0.kind == 2 }).enumerated() where !all[i].style.parts.isEmpty {
                for c in try KorgSet.chunks(try KorgSet.chunks(try KorgSet.chunks(try r.unpacked(&budget))[0].body)[1].body).dropFirst() {
                    let p = try KorgSet.Phrase(c, &budget), n = p.notes.filter(\.noise).count
                    phrases += 1; parsed += n; if p.kind == 3 { guitar += n }
                }
            }
        }
        print("REAL files \(f.styles.count), styles \(styles), read \(read), phrases \(phrases), noises in phrases \(parsed), of these in guitar phrases \(guitar); noises placed in sections \(played); of these left in a MIDI export \(exported)")
        for m in f.other where m.lastPathComponent == "V1-CV1.MID" {
            guard let bank = f.styles.first(where: { $0.path.hasPrefix(m.deletingLastPathComponent().path + "/") }), let s = try KorgSet.readStyles(Data(contentsOf: bank)).first?.style else { continue }
            func notes(_ x: MIDIFile) -> [[Int]] { x.events.compactMap { if case let .channel(st, k, v) = $0.kind, st & 0xF0 == 0x90, v > 0 { [$0.tick * 384 / x.ppq, Int(k), Int(v)] } else { nil } }.sorted { $0.lexicographicallyPrecedes($1) } }
            let theirs = notes(try MIDIFile(Data(contentsOf: m))), ours = notes(try s.midi(only: PartID(.variation, 1), for: .pa700))
            print("REAL export of the keyboard: \(theirs.count) notes, ours \(ours.count), equal \(theirs == ours), noises \(s.parts[PartID(.variation, 1)]!.tracks.flatMap(\.notes).filter(\.isNoise).count)")
        }
    }

    /// KMP_FILES and PCM folders are covered elsewhere. BENCH_BANKS=/path/to/banks sorts a whole stick and prints numbers only.
    func testRealBanks() throws {
        guard let path = ProcessInfo.processInfo.environment["BENCH_BANKS"] else { return }
        let start = Date(), f = KorgFolder.scan([URL(fileURLWithPath: path)])
        print("REAL banks \(f.banks.count), key map \(f.keyMap == nil ? 0 : 1), styles \(f.styles.count), ignored \(f.ignored.count), other \(f.other.count)", String(format: "%.3f s", -start.timeIntervalSinceNow))
    }
}

/// Ten thousand damaged copies of each kind of file. Reading one may fail, but must never end the app.
final class DamagedKorgFilesTests: XCTestCase {
    private var seed: UInt64 = 2026
    private func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    private func damage(_ good: [UInt8], _ times: Int = 10_000, _ read: (Data) -> Void) {
        for _ in 0..<times {
            var d = good
            for _ in 0...random(4) {
                switch random(8) {
                case 0: d.removeSubrange(random(d.count)...); if d.isEmpty { d = [0] }
                case 1: let i = random(d.count); d.insert(contentsOf: d[i..<min(d.count, i + random(16))], at: i)
                default: d[random(d.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)]
                }
            }
            read(Data(d))
        }
    }
    private func use(_ s: Style) { _ = s.midi().data(); _ = s.exportNotes(for: .pa5x) }

    func testPa5XStyle() {
        // Shorter than the full example, so that the damage lands in more different places.
        let s = Tree.setup, small = Tree.style(Tree.scene("Var1", Tree.clip("Bass", [s, Tree.music(40), Tree.music(nil), Tree.music(42, bars: 2)], xml: "<CV1 root=\"0\" chord=\"Maj\"/><Maj cv=\"1\"/>")))
        damage(small) { d in if let t = try? KorgTree(d), let r = try? t.style() { self.use(r.style); _ = t.attachments(); _ = t.keyboardSounds() } }
    }
    /// Whole files with Chord Tables, Chords tracks, pads and Keyboard Sets. What still opens goes back as it was, or is refused, and
    /// one that was edited reads back as edited.
    func testPa5XStyleThereAndBack() {
        var opened = 0, saved = 0, refused = 0
        for seed in 1...4 {
            damage([UInt8](Stage.random(seed)), 250) { d in
                guard let t = try? KorgTree(d) else { return }
                _ = t.keyboardSounds(); for p in t.pads() { self.use(p.style) }
                guard var s = try? t.style().style else { return }
                opened += 1; self.use(s)
                if let o = try? KorgStageWriter.write(s), o.isReady { XCTAssertTrue(o.bank == d, "without an edit nothing changes") }
                for p in s.exportedParts.prefix(2) { if let t = s.parts[p]!.tracks.firstIndex(where: { !$0.notes.isEmpty && !$0.isGuitar }) { s.parts[p]!.tracks[t].notes[0].key ^= 1; s.parts[p]!.tracks[t].volume = 9 } }
                s.bpm = 99
                // The writer reads its own file again, so a wrong one ends in an error.
                do { let o = try KorgStageWriter.write(s); if o.isReady { saved += 1; XCTAssertNoThrow(try KorgTree(o.bank).style()) } else { refused += 1 } } catch { refused += 1; XCTAssertFalse(error.localizedDescription.isEmpty) }
            }
        }
        print("STG damaged and opened \(opened), saved \(saved), refused \(refused)")
        XCTAssertGreaterThan(saved, 200)
    }
    func testPa5XKeyboardSet() {
        let flat = Stage.file(["Lower", "Upper1", "Upper2", "Upper3"].map { .leaf($0 + ".mid", Stage.midi([Stage.setup([121, 1, 2], tempo: nil)], format: 0)) })
        damage([UInt8](flat)) { d in _ = (try? KorgTree(d))?.keyboardSounds() }
    }
    func testStyleBank() {
        for packed in [true, false] { damage([UInt8](Bank.file([.init(name: "S", kind: 2, slot: 0, body: Bank.modern()), .init(name: "", kind: 7, slot: 0, body: Bank.settings(1, bpm: 98))], packed: packed))) { d in for r in (try? KorgSet.readStyles(d)) ?? [] { self.use(r.style) } } }
    }
    func testPadBank() {
        let p = Bank.phrase(2, 768, Bank.note(0, 96, 60, 100), type: 7, key: 2), on = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 2, 0])
        let body = Bank.style("P", version: 5, present: 1, list: [1], phrases: [p], elements: [Bank.element(1, 0x22, old: false, [on])])
        damage([UInt8](Bank.file([.init(name: "P", kind: 9, slot: 0, body: body, tag: 0x0C00_0010)], packed: false))) { d in for r in (try? KorgSet.readPads(d)) ?? [] { self.use(r.style) } }
    }
    func testSoundBank() {
        var one = [UInt8](repeating: 0, count: 313 + 198 + 2561 + 2 + 32); one[2] = 2; one[313 + 32] = 1; one[313 + 33] = 127; one[313 + 198 + 2561] = 0x80; one[313 + 198 + 2562] = 1
        damage([UInt8](Bank.file([.init(name: "K", kind: 4, slot: 0, body: one, tag: 0x1005_0018)], packed: false))) { d in var x = KorgSetIndex(); try? x.addSounds(d, file: "USER01.PCG") }
        damage([UInt8](Bank.file([.init(name: "K", kind: 4, slot: 0, body: one, tag: 0x1005_0018)]))) { d in var x = KorgSetIndex(); try? x.addSounds(d, file: "USER01.PCG") }
    }
    func testKeyboardSetsAndSongs() {
        let tracks = (0..<4).flatMap { Bank.chunk(0x0901_0108, Bank.be32($0) + [UInt8](repeating: 0, count: 8) + [121, 0, 0, 1]) }
        damage([UInt8](Bank.file([.init(name: "K", kind: 1, slot: 0, body: Bank.chunk(0, Bank.chunk(0x0300_0000, tracks)), tag: 0x0902_0110)], packed: false))) { d in _ = try? KorgSetIndex.keyboardSets(d) }
        damage([UInt8](Bank.file([.init(name: "B", kind: 11, slot: 0, body: Bank.chunk(8, [3] + Array("Pop\0Me\0".utf8) + [120]), tag: 0x0800_0010)], packed: false))) { d in _ = try? KorgSetIndex.songs(d) }
    }
    func testKeyMap() {
        // One sample, one drum, one zone and one multisample, with no reading beyond them.
        for (version, sizes) in [(1, [94, 40, 20, 166]), (3, [99, 48, 20, 166]), (5, [111, 48, 20, 166]), (8, [122, 126, 16, 176])] {
            let head = Bank.be16(3) + (0..<4).flatMap { _ in version == 8 ? Bank.be32(1) : Bank.be16(1) }
            let body = head + [UInt8](repeating: 0, count: sizes.reduce(0, +))
            damage([UInt8](Bank.file([.init(name: "", kind: 5, slot: 0, body: body, tag: 0x1100_0018 | version << 16)], packed: false))) { d in _ = try? KorgKeyMap.read(d, compressed: [0], loaded: [0, 1]) }
        }
    }
    func testSortingFiles() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("damaged-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: u) }
        for good in [[UInt8](Bank.file([.init(name: "S", kind: 6, slot: 0, body: [1, 2])], packed: false)), Tree.style(Tree.scene("Var1", []))] {
            damage(good) { d in try? d.write(to: u); _ = KorgFolder.kind(of: u) }
        }
    }
}
