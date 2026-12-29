import XCTest
@testable import BenchCore

final class StyleCheckTests: XCTestCase {
    private let v = PartID(.variation, 1)
    private func note(_ t: Int, _ l: Int, _ k: Int, _ vel: Int = 90) -> StyleNote { StyleNote(tick: t, length: l, key: k, velocity: vel) }

    // MARK: Notes that begin together

    /// Every order of on and off that a reader may assume must give the lengths back, so the shortest starts first.
    func testDoubledNotesSurviveTheTripThroughMIDI() throws {
        var s = Style.template()
        s.parts[v]!.tracks[1].notes = [note(0, 300, 36, 100), note(0, 60, 36, 40), note(0, 60, 36, 70), note(0, 90, 38), note(480, 100, 36), note(1000, 500, 40), note(1200, 10, 40)]
        let back = try Style.read(s.midi().data(), name: "x").style.parts[v]!.tracks[1].notes
        func shape(_ n: [StyleNote]) -> [[Int]] { n.map { [$0.tick, $0.key, $0.length, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) } }
        XCTAssertEqual(shape(back), [[0, 36, 60, 40], [0, 36, 60, 70], [0, 36, 300, 100], [0, 38, 90, 90], [480, 36, 100, 90], [1000, 40, 200, 90], [1200, 40, 10, 90]])
        // A later hit on the key ends all of them, or the file would be ambiguous.
        XCTAssertEqual(Style.separated([note(0, 900, 36), note(0, 700, 36), note(480, 10, 36)]).map(\.length), [480, 480, 10])
        XCTAssertEqual(s.doubledNotes, 2)
        XCTAssertEqual(Style.tidied(s.parts[v]!.tracks[1].notes).count, 5, "Remove Overlaps still leaves one")
    }

    // MARK: Guitar Mode

    func testGuitarCommandsAreNamedAsInTheManual() {
        XCTAssertEqual([24, 25, 26, 33, 35, 36, 37, 42, 45, 47].map(GuitarMode.name), ["Full Down", "Full Down Mute", "Full Up", "Down 4-Strings", "Up 4-Strings", "String 6 (E)", "Chord Root", "Mute All Strings", "String 1 (E)", "Down/Up 4-Strings"])
        XCTAssertEqual([0, 9, 12, 96, 127].map(GuitarMode.name), ["Chord on C", "Chord on A", "Chord Shape", "RX Noise", "RX Noise"])
        for k in Array(13..<24) + Array(48..<96) { XCTAssertNil(GuitarMode.name(k)) }
        // The manual's example: A minor is the note A-1 with velocity 8, and the G seventh is G-1 with 13.
        XCTAssertEqual(GuitarMode.detail(key: 9, velocity: 8), "Am"); XCTAssertEqual(GuitarMode.detail(key: 7, velocity: 13), "G 7"); XCTAssertEqual(GuitarMode.detail(key: 0, velocity: 24), "C dim7")
        XCTAssertNil(GuitarMode.detail(key: 0, velocity: 25)); XCTAssertNil(GuitarMode.detail(key: 0, velocity: 0)); XCTAssertNil(GuitarMode.detail(key: 24, velocity: 8))
        for (velocity, shape) in [(0, "1 to 6, position 0"), (6, "1 to 6, position 5"), (7, "2 to 6, position 0"), (18, "1 to 5, position 5"), (33, "1 to 4, position 2"), (43, "3 to 5, position 0"), (64, "5 to 6, position 3"), (90, "1 to 2, position 5")] {
            XCTAssertEqual(GuitarMode.detail(key: 12, velocity: velocity), "strings \(shape)")
        }
        XCTAssertNil(GuitarMode.detail(key: 12, velocity: 91))
    }

    func testGuitarCommandsAreExportedButNeverPlayedOrMoved() throws {
        var s = Style.template(); var d = TrackData()
        d.isGuitar = true; d.source = SourceChord(root: 0, type: "Maj"); d.notes = [note(0, 10, 9, 8), note(0, 100, 24), note(480, 100, 45), note(960, 100, 60), note(960, 10, 100)]
        s.parts[v]!.tracks[4] = d
        XCTAssertEqual(d.notes.filter(d.isHeard).map(\.key), [60], "Only the melody range holds notes")
        XCTAssertEqual(s.following(root: 2, type: "Maj", part: v).parts[v]!.tracks[4].notes.map(\.key), [9, 24, 45, 62, 100])
        XCTAssertEqual(try Style.read(s.midi().data(), name: "x").style.parts[v]!.tracks[4].notes.map(\.key), [9, 24, 45, 60, 100])
        let warning = try XCTUnwrap(s.exportNotes(for: .pa5x).first { $0.contains("Guitar") })
        XCTAssertTrue(warning.hasPrefix("Acc 2") && warning.contains("Nobody has tried")); XCTAssertFalse(s.exportNotes(for: .pa5x).contains { $0.contains("below C0") }, "Here low notes are meant as chords")
        for m in [KeyboardModel.pa5x, .pa600] { XCTAssertTrue(s.importSteps(for: m).contains { $0.contains("Type/Trigger/Tension") }) }
        s.parts[v]!.tracks[4].isGuitar = false
        XCTAssertTrue(s.exportNotes(for: .pa5x).contains { $0.contains("below C0") }); XCTAssertFalse(s.importSteps(for: .pa5x).contains { $0.contains("Track Type") })
        // It is kept in the project, and a project from before still opens.
        d.ntt = 32; d.unknownSettings = true
        XCTAssertEqual(try JSONDecoder().decode(TrackData.self, from: JSONEncoder().encode(d)), d)
        XCTAssertFalse(try JSONDecoder().decode(TrackData.self, from: Data(#"{"notes":[],"controls":[]}"#.utf8)).isGuitar)
        d.isDrumPattern = false; XCTAssertTrue(d.isGuitar); d.isDrumPattern = true; XCTAssertFalse(d.isGuitar)
    }

    /// One track in many sections is still one of the 8 tracks.
    func testTheLineCountsTracksNotSections() {
        var s = Style.template()
        for p in [v, PartID(.variation, 1, 2), PartID(.fill, 2)] {
            if s.parts[p] == nil { s.parts[p] = ChordVariation() }
            s.parts[p]!.tracks[3].notes = [note(0, 10, 24)]; s.parts[p]!.tracks[3].isGuitar = true
        }
        XCTAssertEqual(s.checks[0].places.count, 3); XCTAssertEqual(Style.summary(s.checks), "1 of 8 tracks is a guitar track, silent here.")
        s.parts[v]!.tracks[4] = s.parts[v]!.tracks[3]
        XCTAssertEqual(Style.summary(s.checks), "2 of 8 tracks are guitar tracks, silent here.")
    }

    /// One chord variation comes without the keyboard notes, so its steps name the tracks themselves.
    func testAChordVariationOnItsOwnNamesTheTrackTypes() throws {
        var s = Style.template(); let other = PartID(.fill, 2)
        if s.parts[other] == nil { s.parts[other] = ChordVariation() }
        for p in [v, other] { s.parts[p]!.tracks[4].notes = [note(0, 10, 24)] }
        s.parts[v]!.tracks[4].isGuitar = true; s.parts[v]!.tracks[5].notes = [note(0, 10, 36)]; s.parts[v]!.tracks[5].isDrumPattern = true
        for m in KeyboardModel.allCases where m.isPa {
            let x = try s.partExport(v, for: m), step = try XCTUnwrap(x.steps.firstIndex { $0.contains("Track Type") }, m.rawValue)
            XCTAssertTrue(x.steps[step].hasSuffix("> Type/Trigger/Tension and set the Track Type for Variation 1: Acc 2 to Guitar, Acc 3 to Drum."), x.steps[step])
            XCTAssertGreaterThan(step, try XCTUnwrap(x.steps.firstIndex { $0.contains("Touch Execute") }))
            XCTAssertEqual(x.warning, s.exportNotes(for: m).first { $0.contains("Guitar Mode") }); XCTAssertTrue(x.warning?.hasPrefix("Acc 2: Set the Track Type to Guitar") == true, x.warning ?? "")
            // The other section has neither.
            let y = try s.partExport(other, for: m)
            XCTAssertNil(y.warning); XCTAssertFalse(y.steps.contains { $0.contains("Track Type") })
        }
    }

    func testADrumPatternDoesNotFollowTheChord() {
        var s = Style.template()
        s.parts[v]!.tracks[5].notes = [note(0, 10, 36)]; s.parts[v]!.tracks[5].isDrumPattern = true
        XCTAssertEqual(s.following(root: 5, type: "m", part: v).parts[v]!.tracks[5].notes.map(\.key), [36])
    }

    // MARK: The checklist

    func testChecklistFollowsTheStyle() throws {
        var s = Style.template()
        XCTAssertTrue(s.checks.isEmpty); XCTAssertNil(Style.summary([]))
        var d = TrackData(); d.notes = [note(0, 10, 60)]; d.ntt = 32; d.lowKey = 40; d.highKey = 72; d.source = SourceChord(root: 0, type: "m7")
        for (p, bank) in [(PartID(.variation, 1), 0), (PartID(.variation, 1, 2), 0), (PartID(.fill, 2), 64)] {
            if s.parts[p] == nil { s.parts[p] = ChordVariation() }
            d.bankMSB = 121; d.bankLSB = bank; s.parts[p]!.tracks[3] = d; s.parts[p]!.tracks[4] = d
        }
        s.parts[PartID(.variation, 1, 2)]!.tracks[4].ntt = 0
        XCTAssertEqual(s.checks.map(\.kind), [.sounds, .keyChord, .ntt, .keyRange])
        XCTAssertEqual(Style.summary(s.checks), "2 of 8 tracks need the set's own sounds. 3 things to set on the keyboard.")
        let ntt = s.checks[2]
        XCTAssertEqual(ntt.lines(of: ntt.places), ["Variation 1, chord variation 1: Acc 1, Acc 2: Fixed/Chord", "Variation 1, chord variation 2: Acc 1: Fixed/Chord; Acc 2: Parallel/Root", "Fill 2, chord variation 1: Acc 1, Acc 2: Fixed/Chord"])
        XCTAssertEqual(s.checks[3].lines(of: s.checks[3].places).first, "Variation 1, chord variations 1, 2: Acc 1, Acc 2: E2 to C5", "The same twice is said once")
        XCTAssertTrue(s.sheet(for: .pa5x).contains("CHECKLIST\n- Sounds from the original set: Acc 1, Acc 2."))
        // What is gone needs no advice.
        for p in s.parts.keys { for t in [3, 4] { s.parts[p]!.tracks[t].notes = [] } }
        XCTAssertTrue(s.checks.isEmpty); XCTAssertFalse(s.sheet(for: .pa5x).contains("CHECKLIST"))
    }

    func testSectionsHaveNamesNotCodes() {
        XCTAssertEqual(PartID(.variation, 1).name, "Variation 1, chord variation 1"); XCTAssertEqual(PartID(.breakdown, 1, 2).name, "Break, chord variation 2")
        XCTAssertEqual(PartID.list([PartID(.fill, 1), v, PartID(.variation, 1, 3)]), "Variation 1 (chord variations 1, 3), Fill 1 (chord variation 1)")
        var s = Style.template()
        s.parts[v]!.bars = 40; s.parts[v]!.tracks[0].notes = [note(0, 10, 40)]; s.parts[PartID(.fill, 1)]!.tracks[0].notes = [note(0, 10, 40), note(9000, 10, 40)]
        let said = s.exportNotes(for: .pa5x).joined(separator: "\n")
        XCTAssertTrue(said.contains("allowed: Variation 1 (chord variation 1).") && said.contains("left out of Fill 1 (chord variation 1)."), said)
        XCTAssertNil(said.range(of: "[a-z][0-9]cv[0-9]", options: .regularExpression))
    }

    // MARK: Real files, only when a folder is given

    /// KORG_STY=/path/to/STYLE. No note may be lost on the way to a MIDI file and back, doubled or not.
    func testRealStylesKeepEveryNote() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_STY"] else { throw XCTSkip("needs KORG_STY") }
        var styles = 0, notes = 0, doubled = 0, guitar = 0, commands = 0, unnamed = 0, chords = 0, seconds = 0.0, slowest = 0.0, summaries = [String: Int](), marked = 0, sections = 0, shortened = 0
        for u in KorgFolder.scan([URL(fileURLWithPath: path)]).styles {
            for s in try KorgSet.readStyles(Data(contentsOf: u)).map(\.style) where s.hasNotes {
                styles += 1; doubled += s.doubledNotes
                let t = Date(), c = s.checks; let d = -t.timeIntervalSinceNow; seconds += d; slowest = max(slowest, d)
                summaries[c.first.map { "\($0.kind)" } ?? "nothing", default: 0] += 1
                marked += Set(c.filter { $0.kind.needsALook }.flatMap(\.places).map(\.part)).count; sections += s.parts.count
                let back = try Style.read(s.midi().data(), name: "x").style
                for (id, cv) in s.parts where !cv.isEmpty {
                    for t in StyleTrack.allCases {
                        let d = cv.tracks[t.rawValue], mine = d.notes.filter { $0.tick < cv.length(s.ppq) }, theirs = back.parts[id]?.tracks[t.rawValue].notes ?? []
                        notes += mine.count
                        func shape(_ n: [StyleNote]) -> [[Int]] { n.map { [$0.tick, $0.key, $0.velocity, $0.length] }.sorted { $0.lexicographicallyPrecedes($1) } }
                        let cut = Style.separated(mine)
                        shortened += zip(shape(mine).map { $0[3] }.sorted(), shape(cut).map { $0[3] }.sorted()).count { $0 != $1 }
                        XCTAssertEqual(shape(cut).map { $0.prefix(3) }, shape(mine).map { $0.prefix(3) })
                        XCTAssertEqual(shape(cut), shape(theirs), "\(id.name) \(t.title)")
                        guard d.isGuitar else { continue }
                        guitar += 1
                        for n in d.notes where !d.isHeard(n) { commands += 1; if GuitarMode.name(n.key) == nil { unnamed += 1 }; if GuitarMode.detail(key: n.key, velocity: n.velocity) != nil { chords += 1 } }
                    }
                }
            }
        }
        print("REAL styles \(styles), notes \(notes), of these doubled \(doubled), shortened \(shortened); guitar tracks \(guitar), commands \(commands), without a name \(unnamed), chords \(chords); checklist \(seconds / Double(max(1, styles)) * 1000) ms on average, slowest \(slowest * 1000); first entry \(summaries); marked \(marked) of \(sections)")
    }
}
