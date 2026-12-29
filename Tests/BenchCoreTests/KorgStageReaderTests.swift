import XCTest
@testable import BenchCore

private let v1 = PartID(.variation, 1), v12 = PartID(.variation, 1, 2)
private typealias N = Stage.Node
private let groove = Array("Groove".utf8)
private let sound = Stage.setup([121, 3, 40], tempo: 500_000)
private func bar(_ key: Int, bars: Int = 1) -> [UInt8] { Stage.notes((0..<bars).map { [$0 * 1536 + 96, 192, key, 100] }, length: bars * 1536) }
/// A track whose chord variations play the given keys, with its own Chord Table.
private func track(_ name: String, _ keys: [Int], from sources: [(Int, String, String)] = [], bars: Int = 1, _ table: ((Int) -> Int)?) -> N {
    Stage.clip(name, [sound] + keys.map { bar($0, bars: bars) }, Stage.clipText(["Drum", "Perc"].contains(name) ? "Drum" : "Accompaniment", loops: true, sources: sources, table: table))
}
/// Minor chords, which are 7 to 11, choose the second one.
private func minor(_ c: Int) -> Int { (7...11).contains(c) ? 2 : 1 }
private func read(_ scenes: [N], pads: [N] = []) throws -> (style: Style, notes: [String]) { try KorgTree(Stage.style(groove, scenes, pads: pads)).style() }
private extension Style {
    func keys(_ p: PartID, _ t: StyleTrack) -> [Int]? { parts[p]?.tracks[t.rawValue].notes.map(\.key) }
}

/// What Pa5X files from owners hold and the first reader did not know.
final class KorgStageReaderTests: XCTestCase {
    func testRootsAreLettersInAnyUsualSpelling() throws {
        let all = ["C": 0, "B#": 0, "C#": 1, "Db": 1, "D\u{266F}": 3, "E\u{266D}": 3, "D": 2, "E": 4, "Fb": 4, "F": 5, "E#": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11, "Cb": 11, "0": 0, "11": 11]
        for (s, n) in all { XCTAssertEqual(KorgTree.root(s), n, s) }
        for s in ["", "H", "c", "C##", "Cbb", "bb", "12", "-1", "A ", "Maj"] { XCTAssertNil(KorgTree.root(s), s) }
        XCTAssertNil(KorgTree.root(nil))
        let r = try read([Stage.scene("Var1", [track("Acc1", [60, 61], from: [(1, "A", "Min"), (2, "Bb", "Dom7")], minor), track("Acc2", [62], from: [(1, "H", "Maj")]) { _ in 1 }])])
        XCTAssertEqual(r.style.parts[v1]?.tracks[3].source, SourceChord(root: 9, type: "m")); XCTAssertEqual(r.style.parts[v12]?.tracks[3].source, SourceChord(root: 10, type: "7"))
        XCTAssertNil(r.style.parts[v1]?.tracks[4].source); XCTAssertTrue(r.notes.contains(KorgSet.unknownChordNote), "what is not understood is said")
    }

    func testKeyboardSetsWithTheirFilesAtTheTop() throws {
        let files = ["Lower", "Upper1", "Upper2", "Upper3", "MFX"].enumerated().map { i, n in N.leaf(n + ".mid", Stage.midi([Stage.setup([121, i, 20 + i], tempo: nil)], format: 0)) }
        let flat = try KorgTree(Stage.file(files + [Stage.text("ClipDescription.xml", ["<CLIP/>"])]))
        XCTAssertEqual(flat.keyboardSounds(), (0..<4).map { KorgSetIndex.Address(msb: 121, lsb: $0, program: 20 + $0) })
        // One that is missing or damaged leaves the others alone.
        let half = try KorgTree(Stage.file([files[0], .leaf("Upper1.mid", [1, 2, 3])]))
        XCTAssertEqual(half.keyboardSounds(), [KorgSetIndex.Address(msb: 121, lsb: 0, program: 20), nil, nil, nil])
    }

    /// Drums recorded once are heard on every chord, because their own table says so.
    func testEachTrackHasItsOwnChordTable() throws {
        let r = try read([Stage.scene("Var1", [track("Drum", [36], bars: 2) { _ in 1 }, track("Acc1", [60, 63], minor)])]), s = r.style
        XCTAssertEqual(s.keys(v1, .drum), [36, 36]); XCTAssertEqual(s.keys(v12, .drum), [36, 36], "chord variation 2 is not without drums"); XCTAssertEqual(s.keys(v12, .acc1), [63])
        XCTAssertEqual(s.parts[v12]?.chords, (7...11).map { KorgSet.chordTypes[$0] }); XCTAssertEqual(s.parts[v1]?.chords.count, 19); XCTAssertEqual(s.parts[v12]?.bars, 2)
        XCTAssertTrue(r.notes.contains { $0.contains("It is shown in each of them: Variation 1 (chord variation 2: Drum)") }, "\(r.notes)"); XCTAssertFalse(r.notes.contains { $0.contains("more ways") })
        // Changing one of the two leaves the other as it is.
        var x = s; x.parts[v12]!.tracks[1].notes[0].key = 50; XCTAssertEqual(x.keys(v1, .drum), [36, 36])
    }

    /// Two tracks that split the chords in different ways make more mixes than there are chord variations.
    func testMixesThatCannotBeShownAreNamedAndTheChordsStay() throws {
        let r = try read([Stage.scene("Var1", [track("Bass", [40, 41]) { $0 < 12 ? 1 : 2 }, track("Acc1", [60, 63], minor), track("Acc2", [65, 66], minor)])])
        XCTAssertTrue(r.notes.contains { $0.contains("another mix: Variation 1.") }, "\(r.notes)")
        XCTAssertEqual(r.style.parts[v12]?.chords, (7...11).map { KorgSet.chordTypes[$0] }); XCTAssertEqual(r.style.keys(v12, .acc1), [63]); XCTAssertEqual(r.style.keys(v1, .bass), [40])
        XCTAssertEqual(r.style.parts.values.flatMap(\.chords).count, 24, "every chord has a place")
    }

    func testTheChordsTrackIsReadAndSaid() throws {
        let play = track("Acc1", [60, 61], minor)
        var r = try read([Stage.scene("Intro1", [play, Stage.chords([[(0, "A min"), (768, "Bb 7 / D")], [(0, "B 6 / F#")]])])])
        XCTAssertTrue(r.notes.contains { $0.contains("Intro 1, chord variation 1: Amin, Bb7/D; Intro 1, chord variation 2: B6/F#.") }, "\(r.notes)")
        XCTAssertEqual(r.style.keys(PartID(.intro, 1), .acc1), [60], "its text events are not notes")
        r = try read([Stage.scene("Intro1", [play, .branch("Chords.csc", [.leaf("Main.mid", [1, 2])])])])
        XCTAssertTrue(r.notes.contains { $0.contains("Chords track that could not be read: Intro 1") }); XCTAssertEqual(r.style.keys(PartID(.intro, 1), .acc1), [60])
    }

    func testPadsInsideAStyle() throws {
        let t = try KorgTree(Stage.style(groove, [Stage.scene("Var1", [track("Acc1", [60]) { _ in 1 }])], pads: [Stage.pad("Clap", type: "Drum", key: 39), Stage.pad("Riff", key: 72), .branch("Odd.pdc", [.leaf("Main.mid", [9])])])), p = t.pads()
        XCTAssertEqual(p.map(\.style.name), ["Clap", "Riff", "Odd"], "neither the patterns of the style nor its Keyboard Sets are pads")
        XCTAssertEqual(p[0].style.keys(v1, .drum), [39]); XCTAssertEqual(p[1].style.keys(v1, .acc1), [72])
        XCTAssertEqual(p[1].style.parts[v1].map { [$0.beats, $0.beatUnit, $0.bars] }, [3, 4, 1]); XCTAssertEqual(p[1].style.parts[v1]?.tracks[3].program, 9); XCTAssertNil(p[1].style.stage, "a pad can't be saved as a style")
        XCTAssertTrue(p[0].style.tempoUnknown == true); XCTAssertTrue(p[2].style.parts.isEmpty); XCTAssertTrue(p[2].notes[0].contains("could not be read"))
        XCTAssertEqual(try t.style().style.parts.keys.sorted(), [v1])
    }
}

final class KorgStageWriterTests: XCTestCase {
    private func style(_ scenes: [N], pads: [N] = []) throws -> Style { try read(scenes, pads: pads).style }
    private func leaves(_ d: Data) throws -> [String: [UInt8]] {
        var out: [String: [UInt8]] = [:]
        func walk(_ n: [N], _ p: String) { for (i, x) in n.enumerated() { if let b = x.bytes { out["\(p)/\(x.name) \(x.raw.count) \(i)"] = b } else { walk(x.children, "\(p)/\(x.name)") } } }
        walk(try KorgTree(d).root, ""); return out
    }
    private func plain() -> [N] {
        [Stage.scene("Var1", [track("Bass", [40]) { _ in 1 }, track("Drum", [36], bars: 1) { _ in 1 }, track("Acc1", [60, 63], from: [(1, "C", "Maj"), (2, "A", "Min")], minor)]), Stage.scene("Fill1", [track("Drum", [38]) { _ in 1 }])]
    }

    func testOneNoteChangesOneFile() throws {
        let d = Stage.style(groove, plain()), s = try KorgTree(d).style().style
        XCTAssertEqual(try KorgStageWriter.write(s).bank, d)
        var e = s; e.parts[v1]!.tracks[0].notes[0].key = 43
        let o = try KorgStageWriter.write(e), a = try leaves(d), b = try leaves(o.bank)
        XCTAssertEqual(o.changed, ["Variation 1, chord variation 1, Bass", "Variation 1, chord variation 2, Bass", "Chord Table of Variation 1, Bass"], "the other chord variation keeps the note it shows")
        XCTAssertEqual(a.keys.filter { a[$0] != b[$0] }.sorted().map { $0.components(separatedBy: "/").suffix(2).joined(separator: "/") }, ["Bass.pdc/ClipDescription.xml 19 1", "Bass.pdc/Main.mid 8 0"])
        let back = try KorgTree(o.bank).style().style
        XCTAssertEqual(back.keys(v1, .bass), [43]); XCTAssertEqual(back.keys(v12, .bass), [40]); XCTAssertEqual(back.keys(v12, .acc1), [63])
        // The same change in both keeps one pattern for both.
        e.parts[v12]!.tracks[0].notes[0].key = 43
        XCTAssertEqual(try KorgStageWriter.write(e).changed, ["Variation 1, chord variation 1, Bass"])
    }

    func testOnlyAStyleFromAStageFile() {
        XCTAssertThrowsError(try KorgStageWriter.write(.template())) { XCTAssertTrue($0.localizedDescription.contains("opened from a .STG file")) }
    }

    func testWhatCannotBeWrittenIsRefusedWithTheReason() throws {
        let guitar = Stage.clip("Acc2", [sound, bar(24)], Stage.clipText("Guitar", loops: true, table: { _ in 1 }))
        let odd = Stage.scene("Fill2", [Stage.clip("Bass", [bar(50)], Stage.clipText("Bass", loops: false))])
        let s = try style([Stage.scene("Var1", plain()[0].children.filter(\.isBranch) + [guitar]), odd])
        let cases: [(String, (inout Style) -> Void)] = [
            ("time signature of Variation 1 can't be changed", { for p in [v1, v12] { $0.parts[p]!.beats = 3 } }), ("Guitar Mode track", { $0.parts[v1]!.tracks[4].notes[0].key = 25 }), ("RX noises", { $0.parts[v1]!.tracks[3].notes[0].isNoise = true }),
            ("longer than the 32 bars", { $0.parts[v1]!.bars = 33 }), ("Fill 2 is stored in a way", { $0.parts[PartID(.fill, 2)] = $0.parts[v1] }), ("the same volume in all chord variations", { $0.parts[v1]!.tracks[3].volume = 1; $0.parts[v12]!.tracks[3].volume = 2 }),
            ("how a .STG file spells that key", { $0.parts[v1]!.tracks[3].source = SourceChord(root: 1, type: "Maj") }), ("Set a tempo from 30", { $0.bpm = 280 }), ("Give the style a name", { $0.name = "  " }),
            ("can't get a Acc 5 track", { $0.parts[v1]!.tracks[7].notes = [StyleNote(tick: 0, length: 96, key: 60, velocity: 90)] }),
        ]
        for (why, edit) in cases {
            var e = s; edit(&e)
            let o = try KorgStageWriter.write(e)
            XCTAssertTrue(o.problems.contains { $0.contains(why) }, "\(why): \(o.problems)"); XCTAssertTrue(o.bank.isEmpty, why); XCTAssertFalse(o.isReady, why)
        }
    }

    /// A sharp that the file itself spells somewhere can be used elsewhere in it.
    func testRootsAreSpelledAsInTheFile() throws {
        for name in ["C#", "Db"] {
            var s = try style([Stage.scene("Var1", [track("Acc1", [60], from: [(1, "C", "Maj")]) { _ in 1 }, track("Acc2", [61], from: [(1, name, "Min")]) { _ in 1 }])])
            s.parts[v1]!.tracks[3].source = SourceChord(root: 1, type: "7")
            let o = try KorgStageWriter.write(s)
            XCTAssertEqual(o.problems, []); XCTAssertNotNil(o.bank.range(of: Data("<CV1 root=\"\(name)\" chord=\"Dom7\"/>".utf8)))
        }
    }

    /// A new track without a Chord Table would play on every chord, also on those meant to be silent.
    func testANewTrackFollowsTheChordsOfItsSection() throws {
        let bare = Stage.scene("Fill1", [track("Perc", [50], nil)]), good = Stage.scene("Fill2", [track("Perc", [51]) { _ in 1 }])
        for (scenes, isKnown) in [([plain()[0], bare, good], true), ([plain()[0], bare], false)] {
            var s = try style(scenes)
            s.parts[v12]!.tracks[2].notes = [StyleNote(tick: 0, length: 96, key: 55, velocity: 90)]
            let o = try KorgStageWriter.write(s)
            guard isKnown else { XCTAssertTrue(o.problems.contains { $0.contains("has a Chord Table") }, "\(o.problems)"); continue }
            let perc = try XCTUnwrap(KorgTree(o.bank).read().sections[v1]?.tracks[2])
            XCTAssertEqual(perc.table, (0..<24).map(minor)); XCTAssertEqual(perc.patterns.map { $0.notes.map(\.key) }, [[], [55]])
            XCTAssertTrue(o.notes.contains { $0.contains("Perc is new in Variation 1") })
        }
    }

    /// Found by the random edits: the chord variations on screen were right, and a chord still played something else.
    func testEveryChordPlaysWhatIsShownForIt() throws {
        var s = try style([Stage.scene("Var1", [track("Bass", [40]) { _ in 1 }, track("Drum", [36, 37], minor), track("Acc1", [60]) { _ in 1 }])])
        s.parts[v1]!.tracks[1].notes = []; s.parts[v12]!.tracks[0].notes[0].key = 45
        let o = try KorgStageWriter.write(s), now = try XCTUnwrap(KorgTree(o.bank).read().sections[v1])
        for c in 0..<24 { XCTAssertEqual(now.mix(c).mapValues { $0.music.notes.map(\.key) }, minor(c) == 2 ? [0: [45], 1: [37], 3: [60]] : [0: [40], 3: [60]], "chord \(c)") }
        // The writer's last check looks at the chords too. Here one track sends a single chord elsewhere, and the notes on screen stay the same.
        let was = try KorgTree(XCTUnwrap(s.stage).file).read()
        for (from, isWrong) in [("<Maj cv=\"1\"/>", true), ("<Min cv=\"2\"/>", true), ("<PARAMS>", false)] {
            var t = try KorgTree(o.bank); let at = try XCTUnwrap(t.path("bass.pdc"))
            var bass = t[at]; bass.children[1].bytes = Array(String(decoding: bass.children[1].bytes!, as: UTF8.self).replacingOccurrences(of: from, with: from.replacingOccurrences(of: "1", with: "3").replacingOccurrences(of: "2", with: "1")).utf8)
            t[at] = bass
            XCTAssertEqual(KorgStageWriter.wrongChords(was, try t.read(), s.parts), isWrong ? [v1] : [], from)
        }
        // The same notes with another original key are transposed in another way.
        func twins(_ table: @escaping (Int) -> Int) throws -> KorgTree.Reading { try KorgTree(Stage.style(groove, [Stage.scene("Var1", [track("Bass", [40, 40], from: [(1, "C", "Maj"), (2, "A", "Min")], table), track("Acc1", [60, 61], minor)])])).read() }
        let twin = try twins(minor)
        XCTAssertEqual(KorgStageWriter.wrongChords(twin, twin, twin.style.parts), [])
        XCTAssertEqual(KorgStageWriter.wrongChords(twin, try twins { $0 == 9 ? 1 : minor($0) }, twin.style.parts), [v1])
    }

    func testWhatIsLeftOutIsSaid() throws {
        var s = try style(plain() + [Stage.scene("End1", [track("Acc1", [70]) { _ in 1 }, Stage.chords([[(0, "C")]])])])
        s.parts[v12] = nil
        var o = try KorgStageWriter.write(s)
        XCTAssertTrue(o.changed.contains("Variation 1, chord variation 2 (deleted)")); XCTAssertTrue(o.notes.contains { $0.contains("the keyboard is silent on those chords: Variation 1, chord variation 2 (m, m6, m7, m7b5, mM7)") }, "\(o.notes)")
        s = try style(plain() + [Stage.scene("End1", [track("Acc1", [70]) { _ in 1 }, Stage.chords([[(0, "C")]])])])
        s.bpm = 100.4; s.name = String(repeating: "Långe", count: 8); s.parts[PartID(.ending, 1)]!.tracks[3].notes += [StyleNote(tick: 1500, length: 500, key: 71, velocity: 90), StyleNote(tick: 1536, length: 5, key: 72, velocity: 90)]
        o = try KorgStageWriter.write(s)
        XCTAssertEqual(o.problems, []); XCTAssertEqual(o.name, String(String(repeating: "Lange", count: 8).prefix(32)))
        for x in ["saved as 100 BPM", "is named “Lange", "1 event past the last bar is left out", "1 note rings past the last bar", "Chords track of Ending 1 stays"] { XCTAssertTrue(o.notes.contains { $0.contains(x) }, "\(x): \(o.notes)") }
        XCTAssertEqual(try KorgTree(o.bank).style().style.bpm, 100)
        let sheet = KorgStageWriter.sheet(o, for: s)
        XCTAssertTrue(sheet.contains("Experimental: not yet tried on a keyboard. Make a backup first and save to an empty User location.")); for n in o.notes + o.changed + KorgStageWriter.steps() { XCTAssertTrue(sheet.contains(n), n) }
    }

    /// Each of these warnings has to be there when it is due, and only then.
    func testEveryOtherWarningIsSaid() throws {
        func pattern(_ keys: [Int], from set: [UInt8] = sound) -> N { Stage.clip("Bass", [set] + keys.map { bar($0) }, Stage.clipText("Bass", loops: true, table: { _ in 1 })) }
        let user = Stage.setup([121, 64, 3], tempo: 500_000), other = Stage.setup([121, 3, 40], tempo: 400_000)
        let cases: [(String, N, (inout Style) -> Void)] = [
            ("Controllers that Pa5X styles do not use were left out of Variation 1, chord variation 1, Bass.", pattern([40]), { $0.parts[v1]!.tracks[0].controls.append(MIDIEvent(10, .channel(status: 0xB0, d1: 85, d2: 3))) }),
            ("overlap another note of the same key", pattern([40]), { $0.parts[v1]!.tracks[0].notes += [StyleNote(tick: 700, length: 600, key: 50, velocity: 90), StyleNote(tick: 800, length: 100, key: 50, velocity: 90)] }),
            ("The file keeps its own Track Type on Variation 1, chord variation 1, Bass.", pattern([40]), { $0.parts[v1]!.tracks[0].isDrumPattern = true }),
            ("Some patterns of the original hold a tempo of their own", pattern([40], from: other), { $0.bpm = 90 }),
            ("Effects that the original adds to a track's sound stay", pattern([40]), { $0.parts[v1]!.tracks[0].program = 41 }),
            ("Some tracks play sounds that a user loaded.", pattern([40], from: user), { $0.parts[v1]!.tracks[0].notes[0].key = 41 }),
        ]
        for (i, one) in cases.enumerated() {
            var s = try style([Stage.scene("Var1", [one.1])]); one.2(&s)
            let o = try KorgStageWriter.write(s)
            XCTAssertEqual(o.problems, [], one.0)
            for (k, c) in cases.enumerated() { XCTAssertEqual(o.notes.contains { $0.contains(c.0) }, k == i, "\(c.0) for case \(i): \(o.notes)") }
        }
    }

    private let quiet = Stage.notes([], extra: [(0, [0xB0, 74, 50]), (300, [0xD0, 99]), (700, [0xE0, 0, 70])], length: 1536)
    private func controls(_ d: Data, _ clip: String, _ k: Int) throws -> Int { let t = try KorgTree(d); return try KorgStageClip(XCTUnwrap(t[XCTUnwrap(t.path(clip))].child("Main.mid")?.bytes)).tracks[k].events.count { $0.isChannel && !$0.isOn && !$0.isOff } }

    func testControllersOfAPatternWithoutNotesAreShownAndKept() throws {
        let table = Stage.clipText("Accompaniment", loops: true, table: minor)
        var s = try style([Stage.scene("Var1", [track("Bass", [40, 41], minor), Stage.clip("Acc1", [sound, bar(60), quiet], table)])])
        XCTAssertEqual(s.parts[v12]!.tracks[3].controls.count, 3)
        s.parts[v12]!.tracks[3].notes = [StyleNote(tick: 0, length: 96, key: 60, velocity: 90)]
        var o = try KorgStageWriter.write(s)
        XCTAssertEqual(try controls(o.bank, "acc1.pdc", 2), 3); XCTAssertFalse(o.notes.contains { $0.contains("without notes") })
        s.parts[v12]!.tracks[3].controls = []; o = try KorgStageWriter.write(s)
        XCTAssertEqual(try controls(o.bank, "acc1.pdc", 2), 0, "they can be deleted on purpose")
        // Here the screen shows pattern 1 in both chord variations, so what lies in pattern 2 can't be seen.
        s = try style([Stage.scene("Var1", [track("Acc2", [40, 41], minor), Stage.clip("Acc1", [sound, bar(60), quiet], Stage.clipText("Accompaniment", loops: true, table: { _ in 1 }))])])
        s.parts[v12]!.tracks[3].notes[0].key = 62; o = try KorgStageWriter.write(s)
        XCTAssertTrue(o.notes.contains { $0.contains("3 controllers of the original in patterns without notes") && $0.contains("Variation 1, chord variation 2, Acc 1") }, "\(o.notes)")
    }

    func testChordsThatPlayAnotherPatternThanShownStayOrAreNamed() throws {
        let keys = { (d: Data) in let s = try XCTUnwrap(KorgTree(d).read().sections[v1]); return (0..<24).map { s.mix($0)[0]?.music.notes[0].key } }
        let d = Stage.style(groove, [Stage.scene("Var1", [track("Bass", [40, 41]) { $0 < 12 ? 1 : 2 }, track("Acc1", [60, 63], minor), track("Acc2", [65, 66], minor)])])
        var s = try KorgTree(d).style().style
        s.parts[v1]!.tracks[0].notes[0].velocity = 99
        let o = try KorgStageWriter.write(s)
        XCTAssertEqual(try keys(o.bank), try keys(d)); XCTAssertEqual(o.changed, ["Variation 1, chord variation 1, Bass"])
        // Minor chords play the edited pattern as well, although chord variation 2 shows the other one.
        XCTAssertTrue(o.notes.contains { $0.contains("plays another pattern") && $0.contains("Variation 1, Bass (m, m6, m7, m7b5, mM7).") }, "\(o.notes)")
        s = try KorgTree(d).style().style; s.parts[v1]!.tracks[3].notes[0].key = 59
        XCTAssertFalse(try KorgStageWriter.write(s).notes.contains { $0.contains("plays another pattern") }, "nothing to say where only the screen's own chords change")
    }

    func testATrackWithoutAChordTableIsNamed() throws {
        let scene = Stage.scene("Var1", [track("Bass", [40, 41], nil), track("Acc1", [60, 61], minor)]), said = "have no Chord Table"
        let r = try read([scene])
        XCTAssertTrue(r.notes.contains { $0.contains(said) && $0.contains("Variation 1 (Bass)") }, "\(r.notes)")
        XCTAssertFalse(try read([Stage.scene("Var1", [track("Bass", [40], nil)])]).notes.contains { $0.contains(said) }, "one pattern needs no table")
        XCTAssertTrue(try read([Stage.scene("Var1", [track("Bass", [40], nil), track("Acc1", [60, 61], minor)])]).notes.contains { $0.contains(said) }, "it plays on the minor chords too, and is not shown there")
        // A copy of such a section would play its one bass pattern on the minor chords as well.
        var copy = try style([Stage.scene("Var1", [track("Bass", [40], nil), track("Acc1", [60, 61], minor)])])
        for n in 1...2 { copy.parts[PartID(.variation, 2, n)] = copy.parts[PartID(.variation, 1, n)] }
        XCTAssertTrue(try KorgStageWriter.write(copy).problems.contains { $0.contains("Variation 2 can't get a Bass track") && $0.contains("Chord Table") })
        for (p, isSaid) in [(v12, true), (v1, false)] {
            var s = r.style; s.parts[p]!.tracks[0].notes[0].key = 50
            let o = try KorgStageWriter.write(s)
            XCTAssertEqual(o.notes.contains { $0.contains("never these edits: Variation 1, chord variation 2, Bass.") }, isSaid, "\(o.notes)")
        }
    }
}
