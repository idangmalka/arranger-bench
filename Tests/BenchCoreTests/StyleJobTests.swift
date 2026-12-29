import XCTest
@testable import BenchCore

private let v1 = PartID(.variation, 1), v3 = PartID(.variation, 1, 3), v2 = PartID(.variation, 2), brk = PartID(.breakdown, 1), fill = PartID(.fill, 1)
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ state >> 29 }
}
private func bank(_ body: [UInt8] = Bank.modern()) -> Data { Bank.file([.init(name: "Waltz", kind: 2, slot: 4, body: body), .init(name: "Waltz", kind: 7, slot: 4, body: Bank.settings(2, bpm: 97))]) }
private func open(_ d: Data = bank()) throws -> Style {
    var s = try KorgSet.readStyles(d)[0].style
    s.korg = try KorgStyleSource(bank: d, file: "BANK18.STY", index: 0)
    return s
}
private func saved(_ s: Style, file: StaticString = #filePath, line: UInt = #line) throws -> (out: KorgStyleWriter.Output, style: Style, tree: KorgStyleTree) {
    let o = try KorgStyleWriter.write(s)
    XCTAssertEqual(o.problems, [], file: file, line: line)
    let e = try XCTUnwrap(try KorgBank(o.bank).entries.first { $0.kind == 2 })
    return (o, try open(o.bank), try KorgStyleTree(KorgSet.unpack(e.body, limit: 1 << 21)))
}
private func plain(_ s: Style, _ p: PartID, _ t: StyleTrack) -> [[Int]] { (s.parts[p]?.tracks[t.rawValue].notes ?? []).map { [$0.tick, $0.length, $0.key, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) } }
private func note(_ t: Int, _ l: Int, _ k: Int, _ v: Int = 90) -> StyleNote { StyleNote(tick: t, length: l, key: k, velocity: v) }
private func cc(_ t: Int, _ n: UInt8, _ v: UInt8) -> MIDIEvent { MIDIEvent(t, .channel(status: 0xB0, d1: n, d2: v)) }
private func bend(_ t: Int, _ v: UInt8) -> MIDIEvent { MIDIEvent(t, .channel(status: 0xE0, d1: 0, d2: v)) }

final class StyleBarTests: XCTestCase {
    private func cv(_ bars: Int, _ notes: [StyleNote], _ controls: [MIDIEvent] = []) -> ChordVariation { var c = ChordVariation(bars: bars); c.tracks[0].notes = notes; c.tracks[0].controls = controls; return c }
    private func after(_ c: ChordVariation, _ j: BarJob, _ r: Range<Int>) -> (bars: Int, notes: [[Int]], controls: [MIDIEvent]) {
        var c = c; c.apply(j, r, ppq: 96)
        return (c.bars, c.tracks[0].notes.map { [$0.tick, $0.length, $0.key] }.sorted { $0.lexicographicallyPrecedes($1) }, c.tracks[0].controls)
    }

    func testInsertedBarsAreSilent() {
        // The pedal is down across the place. It is let go for the empty bar and taken again after it.
        let c = cv(2, [note(0, 500, 60), note(384, 10, 62)], [cc(100, 64, 127), cc(500, 64, 0)]), x = after(c, .insert, 1..<2)
        XCTAssertEqual(x.bars, 3); XCTAssertEqual(x.notes, [[0, 500, 60], [768, 10, 62]])
        XCTAssertEqual(x.controls, [cc(100, 64, 127), cc(384, 64, 0), cc(768, 64, 127), cc(884, 64, 0)])
        XCTAssertEqual(after(c, .insert, 2..<4).notes, [[0, 500, 60], [384, 10, 62]], "at the end only the length changes"); XCTAssertEqual(after(c, .insert, 2..<4).bars, 4)
    }

    func testCutBarsTakeTheirNotesWithThem() {
        let c = cv(4, [note(0, 500, 60), note(10, 1200, 61), note(400, 20, 62), note(768, 30, 63), note(900, 5, 64)], [bend(50, 70), bend(450, 64), cc(460, 1, 40), cc(1200, 1, 0)]), x = after(c, .cut, 1..<2)
        XCTAssertEqual(x.bars, 3); XCTAssertEqual(x.notes, [[0, 384, 60], [10, 816, 61], [384, 30, 63], [516, 5, 64]])
        XCTAssertEqual(x.controls, [bend(50, 70), cc(384, 1, 40), bend(384, 64), cc(816, 1, 0)], "what the bar left behind holds after it too")
        // The last bars take the release of a pedal along, so it is let go at the new end.
        let last = after(cv(2, [note(0, 10, 60)], [cc(300, 64, 127), cc(500, 64, 0)]), .cut, 1..<2)
        XCTAssertEqual(last.controls, [cc(300, 64, 127), cc(383, 64, 0)])
    }

    func testDuplicatedBarsPlayTwice() {
        let c = cv(2, [note(0, 1000, 50), note(400, 400, 60), note(420, 10, 61)], [cc(0, 1, 9), cc(500, 1, 80)]), x = after(c, .duplicate, 1..<2)
        XCTAssertEqual(x.bars, 3)
        // The long note is held through both, and the one that rings past the bar ends where it begins again.
        XCTAssertEqual(x.notes, [[0, 1384, 50], [400, 384, 60], [420, 10, 61], [784, 400, 60], [804, 10, 61]])
        XCTAssertEqual(x.controls, [cc(0, 1, 9), cc(500, 1, 80), cc(768, 1, 9), cc(884, 1, 80)])
    }

    func testWhatCanNotBeDoneIsSaidAndChangesNothing() {
        let c = cv(4, [note(0, 10, 60)])
        for (j, r) in [(BarJob.cut, 0..<4), (.cut, 3..<5), (.insert, 5..<6), (.insert, 0..<29), (.duplicate, 2..<2), (.duplicate, -1..<1)] as [(BarJob, Range<Int>)] {
            var x = c; x.apply(j, r, ppq: 96)
            XCTAssertNotNil(c.refusal(j, r), "\(j) \(r)"); XCTAssertEqual(x, c)
        }
        for (j, r) in [(BarJob.cut, 0..<3), (.insert, 4..<5), (.insert, 0..<28), (.duplicate, 0..<4)] as [(BarJob, Range<Int>)] { XCTAssertNil(c.refusal(j, r), "\(j) \(r)") }
        var s = Style(name: "A"); s.ppq = 96; s.parts[v1] = c; s.parts[v3] = cv(1, [note(0, 10, 60)])
        XCTAssertEqual(s.apply(.cut, 2..<4, to: [v1, v3, v2]), [v3]); XCTAssertEqual(s.parts[v1]!.bars, 2); XCTAssertEqual(s.parts[v3]!.bars, 1)
    }

    /// Whatever is inserted, cut or repeated, each note that is left is played with the controllers it had before.
    func testEveryNoteKeepsItsControllers() {
        var dice = Dice(state: 77), checked = 0
        for _ in 0..<4000 {
            let bars = Int.random(in: 2...5, using: &dice), end = bars * 384
            let notes = (0..<12).map { i in note(Int.random(in: 0..<end, using: &dice), Int.random(in: 1...600, using: &dice), 40 + i) }
            let controls = (0..<8).map { _ -> MIDIEvent in
                let t = Int.random(in: 0..<end, using: &dice), v = UInt8.random(in: 0...127, using: &dice)
                return [cc(t, 1, v), cc(t, 64, v), bend(t, v), cc(t, 11, v)].randomElement(using: &dice)!
            }.sorted { $0.tick < $1.tick }
            let was = cv(bars, notes, controls), job = BarJob.allCases.randomElement(using: &dice)!, a = Int.random(in: 0..<bars, using: &dice), r = a..<Int.random(in: (a + 1)...bars, using: &dice)
            guard was.refusal(job, r) == nil else { continue }
            var now = was; now.apply(job, r, ppq: 96)
            func state(_ c: ChordVariation, _ t: Int) -> [Int] {
                var x = [0, 0, 64, 127]
                for e in c.tracks[0].controls where e.tick <= t { if case let .channel(s, a, b) = e.kind { x[s == 0xE0 ? 2 : a == 1 ? 0 : a == 64 ? 1 : 3] = Int(b) } }
                return x
            }
            let from = r.lowerBound * 384, to = r.upperBound * 384, w = to - from
            var want: [[Int]] = []
            // At the very end of a shorter section a pedal or bend is let go.
            let last = job == .cut && r.upperBound == bars ? from - 1 : -1
            for n in notes where n.tick != last {
                let s = state(was, n.tick)
                switch job {
                case .insert: want.append([n.tick < from ? n.tick : n.tick + w, n.key] + s)
                case .cut: if n.tick < from || n.tick >= to { want.append([n.tick < from ? n.tick : n.tick - w, n.key] + s) }
                case .duplicate:
                    want.append([n.tick < to ? n.tick : n.tick + w, n.key] + s)
                    if n.tick >= from, n.tick < to { want.append([n.tick + w, n.key] + s) }
                }
            }
            let sorted = { (x: [[Int]]) in x.sorted { $0.lexicographicallyPrecedes($1) } }
            XCTAssertEqual(sorted(now.tracks[0].notes.filter { $0.tick != last }.map { [$0.tick, $0.key] + state(now, $0.tick) }), sorted(want), "\(job) \(r) of \(bars)")
            XCTAssertEqual(now.tracks[0].controls.map(\.tick), now.tracks[0].controls.map(\.tick).sorted()); XCTAssertTrue(now.tracks[0].notes.allSatisfy { $0.length > 0 })
            checked += 1
            // Taking the empty bars out again gives the same notes.
            if job == .insert { var back = now; back.apply(.cut, r, ppq: 96); XCTAssertEqual(back.tracks[0].notes.map(\.tick), was.tracks[0].notes.map(\.tick)) }
        }
        XCTAssertGreaterThan(checked, 3000)
    }

    /// In a bank all tracks change, the guitar's too, and nothing else does.
    func testBarsInABank() throws {
        for (job, r, bars) in [(BarJob.insert, 1..<2, 3), (.cut, 0..<1, 1), (.duplicate, 1..<2, 3)] as [(BarJob, Range<Int>, Int)] {
            var s = try open(); XCTAssertEqual(s.apply(job, r, to: [v1, v3]), [])
            let x = try saved(s)
            XCTAssertEqual(x.style.parts[v1]!.bars, bars); XCTAssertEqual(x.style.parts[v3]!.bars, bars)
            for t in StyleTrack.allCases where t != .acc1 { XCTAssertEqual(plain(x.style, v1, t).map { [$0[0], $0[2], $0[3]] }, plain(s, v1, t).map { [$0[0], $0[2], $0[3]] }, "\(job) \(t)") }
            XCTAssertEqual(plain(x.style, v1, .acc2).count, job == .duplicate ? 2 : 1); XCTAssertTrue(x.out.notes.contains { $0.contains("strumming was moved, cut or repeated") })
            XCTAssertEqual(x.style.parts[brk]!.tracks[1].notes.count, s.parts[brk]!.tracks[1].notes.count)
        }
        // More bars than any guitar pattern seen. The reason is the length, not the commands.
        var s = try open(); _ = s.apply(.insert, 1..<21, to: [v1])
        let why = try KorgStyleWriter.write(s).problems
        XCTAssertEqual(why.count, 1); XCTAssertTrue(why.first?.contains("as long as 20 bars") ?? false, "\(why)")
    }
}

final class StyleCopyTests: XCTestCase {
    /// The event list adds at the end of the list, so a pedal can stand there after its release.
    func testControllersOutOfOrderAreLetGoAtTheEnd() {
        XCTAssertEqual(ChordVariation.clip([cc(500, 64, 0), cc(50, 64, 127)], 384), [cc(50, 64, 127), cc(383, 64, 0)])
        XCTAssertEqual(ChordVariation.clip([cc(200, 64, 0), cc(500, 64, 0), cc(50, 64, 127)], 384), [cc(200, 64, 0), cc(50, 64, 127)])
    }
    /// An NTT that the other file can't hold does not vanish without a word.
    func testAnNTTThatStaysBehindIsSaid() throws {
        let clip = Stage.clip("Acc1", [Stage.setup([121, 3, 40], tempo: 500_000), Stage.notes([[96, 192, 60, 100]], length: 1536)], Stage.clipText("Accompaniment", loops: true, sources: [(1, "C", "Maj")], table: { _ in 1 }))
        let s = try KorgTree(Stage.style(Array("G".utf8), [Stage.scene("Var1", [clip])])).style().style
        var o = other(); o.parts[PartID(.fill, 2, 2)] = nil; o.parts[PartID(.fill, 2)]!.tracks[1].notes = []
        for (ntt, low, high, said) in [(35, 21, 108, "The NTT stays"), (3, 90, 108, "The key range stays"), (3, 36, 96, "")] {
            o.parts[PartID(.fill, 2)]!.tracks[3].ntt = ntt; o.parts[PartID(.fill, 2)]!.tracks[3].lowKey = low; o.parts[PartID(.fill, 2)]!.tracks[3].highKey = high
            let r = try s.copying(StyleCopy(.section, from: PartID(.fill, 2), to: v1), from: o), d = r.style.parts[v1]!.tracks[3], was = s.parts[v1]!.tracks[3]
            XCTAssertEqual(r.notes.filter { $0.contains("stays as it is on Variation 1, chord variation 1, Acc 1") }.map { $0.hasPrefix(said) }, said.isEmpty ? [] : [true], "\(r.notes)")
            XCTAssertEqual(d.ntt, ntt == 35 ? was.ntt : ntt); XCTAssertEqual(d.lowKey, low == 90 ? was.lowKey : low); XCTAssertEqual(try KorgStageWriter.write(r.style).problems, [])
        }
    }
    /// Within one style a missing key and chord is nothing new, and an empty track shows the sound its section has now.
    func testACopyWithinAStyleIsQuiet() throws {
        var s = Style.template(); s.parts[v1]!.tracks[3].notes = [note(0, 100, 60)]
        XCTAssertEqual(try s.copying(StyleCopy(.variation, from: v1, to: v2)).notes, [])
        let r = try open().copying(StyleCopy(.section, from: PartID(.fill, 2), to: v1), from: { var o = self.other(); o.parts[PartID(.fill, 2, 2)]!.tracks[3].notes = []; return o }()).style
        XCTAssertNotNil(r.parts[v3]); XCTAssertEqual(r.parts[v3].map { [$0.tracks[3].program, $0.tracks[3].expression] }, r.parts[v1].map { [$0.tracks[3].program, $0.tracks[3].expression] })
    }

    /// Another style, in the steps of a MIDI file.
    private func other() -> Style {
        var s = Style(name: "Other"); s.bpm = 140; s.ppq = 480
        for (n, key) in [(1, 60), (2, 63)] {
            var c = ChordVariation(bars: 2)
            c.setDefaultSounds()
            c.tracks[1].notes = [note(0, 120, 36), note(1921, 120, 38)]
            c.tracks[3].notes = [note(0, 480, key), StyleNote(tick: 100, length: 5, key: 99, velocity: 50, isNoise: true)]; c.tracks[3].source = SourceChord(root: 2, type: n == 1 ? "Maj" : "m")
            c.tracks[3].controls = [cc(480, 1, 50), cc(960, 5, 3)]
            c.chords = n == 1 ? KorgSet.chordTypes.filter { !$0.hasPrefix("m") } : KorgSet.chordTypes.filter { $0.hasPrefix("m") }
            s.parts[PartID(.fill, 2, n)] = c
        }
        return s
    }

    func testASectionBringsItsChordTableAndItsTime() throws {
        let r = try open().copying(StyleCopy(.section, from: PartID(.fill, 2), to: v2), from: other()), x = try saved(r.style)
        let a = PartID(.variation, 2, 1), b = PartID(.variation, 2, 2)
        XCTAssertEqual(plain(x.style, a, .drum), [[0, 96, 36, 90], [1537, 96, 38, 90]]); XCTAssertEqual(plain(x.style, b, .acc1).last, [80, 4, 99, 50])
        XCTAssertEqual(x.style.parts[b]!.chords, KorgSet.chordTypes.filter { $0.hasPrefix("m") }); XCTAssertEqual(x.style.parts[b]!.tracks[3].source?.name, "Dm")
        XCTAssertEqual(x.style.parts[a]!.tracks[3].program, 0); XCTAssertEqual(x.style.parts[a]!.tracks[3].controls.count, 1)
        XCTAssertTrue(x.out.changed.contains("Chord Table of Variation 2"))
        for w in ["tempo of the open style, 97 BPM. The source has 140", "Controllers that Korg styles do not use are left out on Fill 2, chord variation 1, Acc 1", "rounded on Fill 2, chord variation 1, Drum", "Effects"] { XCTAssertTrue(r.notes.contains { $0.contains(w) }, "\(w): \(r.notes)") }
        XCTAssertFalse(x.out.notes.contains { $0.contains("Chord Table") })
        // Everything else is as it was.
        XCTAssertEqual(plain(x.style, v1, .bass), plain(try open(), v1, .bass))
    }

    func testStrummingAndSharedSoundsStay() throws {
        let s = try open(), r = try s.copying(StyleCopy(.variation, from: v1, to: PartID(.variation, 2, 1)))
        XCTAssertTrue(r.notes.contains { $0.hasPrefix("Strumming stays behind on Variation 1, chord variation 1, Acc 2") })
        XCTAssertEqual(plain(try saved(r.style).style, PartID(.variation, 2, 1), .bass), plain(s, v1, .bass))
        // The same track in the same place has the commands already.
        var twice = s; twice.parts[v1]!.tracks[4].notes = []
        XCTAssertTrue(try twice.copying(StyleCopy(.variation, from: v3, to: v1)).notes.allSatisfy { !$0.contains("Strumming") })
        // Acc 3 plays a drum pattern in chord variation 3, which keeps its kit.
        let o = other(), d = try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: v1, track: .drum, onto: .acc3), from: o)
        XCTAssertTrue(d.notes.contains { $0.hasPrefix("The section keeps its own sound") }, "\(d.notes)"); XCTAssertEqual(d.style.parts[v1]!.tracks[5].program, s.parts[v3]!.tracks[5].program)
        XCTAssertEqual(plain(try saved(d.style).style, v1, .acc3), [[0, 96, 36, 90], [1537, 96, 38, 90]])
        // Notes on a guitar track would strum, and drums can't follow chords.
        for (t, why) in [(StyleTrack.acc2, "Guitar Mode track in the open style"), (.drum, "can't trade places")] {
            XCTAssertThrowsError(try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: v1, track: .acc1, onto: t), from: o)) { XCTAssertTrue($0.localizedDescription.contains(why), $0.localizedDescription) }
        }
    }

    /// Where nothing can come along, nothing is cleared either. Where one chord variation comes empty, no chord is given to it.
    func testWhatStaysBehindPlaysNoChord() throws {
        let s = try open()
        var o = other(); o.parts[PartID(.fill, 2, 1)]!.tracks[1].notes = []; o.parts[PartID(.fill, 2, 1)]!.tracks[3].notes = []
        o.parts[PartID(.fill, 2, 1)]!.tracks[4].notes = [note(0, 100, 60)]
        let guitar = StyleTrack.acc2, only = try s.copying(StyleCopy(.section, from: PartID(.fill, 2), to: v1), from: o)
        XCTAssertTrue(only.notes.contains { $0.hasPrefix("Left out on") && $0.contains(guitar.title) }, "\(only.notes)")
        let heard = Set(only.style.exportedParts.filter { $0.element == .variation && $0.number == 1 }.map(\.cv))
        XCTAssertEqual(heard.count, 1); XCTAssertEqual(Set(only.style.chordTable(v1)!), heard); XCTAssertEqual(try saved(only.style).out.problems, [])
        o.parts[PartID(.fill, 2, 2)] = nil
        XCTAssertThrowsError(try s.copying(StyleCopy(.section, from: PartID(.fill, 2), to: v1), from: o)) { XCTAssertTrue($0.localizedDescription.hasPrefix("Nothing here can be copied."), $0.localizedDescription) }
    }

    func testATrackIsRepeatedOrCutToFit() throws {
        var s = Style(name: "A"); s.ppq = 480; s.parts[v1] = ChordVariation(bars: 5); s.parts[v2] = ChordVariation(bars: 1); s.parts[fill] = ChordVariation(bars: 1, beats: 3)
        var r = try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: v1, track: .drum, onto: .perc), from: other())
        XCTAssertEqual(plain(r.style, v1, .perc).map { $0[0] }, [0, 1921, 3840, 5761, 7680]); XCTAssertTrue(r.notes.contains { $0.contains("repeated to fill it: 2 bars in 5") })
        r = try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: v2, track: .drum), from: other())
        XCTAssertEqual(plain(r.style, v2, .drum).map { $0[0] }, [0]); XCTAssertTrue(r.notes.contains { $0.contains("1 of 2") })
        XCTAssertThrowsError(try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: fill, track: .drum), from: other())) { XCTAssertTrue($0.localizedDescription.contains("4/4") && $0.localizedDescription.contains("3/4")) }
        XCTAssertThrowsError(try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: PartID(.ending, 1), track: .drum), from: other()))
        // Half a bar of music, twice in each bar.
        var short = other(); short.parts[PartID(.fill, 2)]!.bars = 1; short.parts[PartID(.fill, 2)]!.beats = 2
        let half = try s.copying(StyleCopy(.track, from: PartID(.fill, 2), to: v2, track: .drum), from: short)
        XCTAssertEqual(plain(half.style, v2, .drum).map { $0[0] }, [0, 960]); XCTAssertEqual(half.style.parts[v2]!.beats, 4); XCTAssertTrue(half.notes.contains { $0.contains("counted in other bars") })
        XCTAssertThrowsError(try s.copying(StyleCopy(.variation, from: v2, to: v1))) { XCTAssertTrue($0.localizedDescription.contains("no notes")) }
        // Every note is a new one, so an edit of the copy does not reach the original.
        XCTAssertTrue(Set(r.style.parts[v2]!.tracks[1].notes.map(\.id)).isDisjoint(with: other().parts[PartID(.fill, 2)]!.tracks[1].notes.map(\.id)))
    }

    /// A bank has one time signature for a section, so the bars are counted anew where they fit, and refused where they don't.
    func testAnotherTimeSignatureIsCountedAnew() throws {
        let s = try open()
        XCTAssertThrowsError(try s.copying(StyleCopy(.variation, from: brk, to: v3))) { XCTAssertTrue($0.localizedDescription.contains("does not fill whole bars of 4/4"), $0.localizedDescription) }
        var four = s; four.parts[brk]!.bars = 4
        let r = try four.copying(StyleCopy(.variation, from: brk, to: v3)), x = try saved(r.style)
        XCTAssertEqual([x.style.parts[v3]!.bars, x.style.parts[v3]!.beats], [3, 4]); XCTAssertEqual(plain(x.style, v3, .drum), plain(s, brk, .drum)); XCTAssertTrue(r.notes.contains { $0.contains("counted in 3 bars") })
        // Alone in its section it brings its own.
        XCTAssertEqual(try saved(try s.copying(StyleCopy(.section, from: brk, to: v1)).style).style.parts[v1]!.beats, 3)
    }

    /// What is copied into a Pa5X style can be saved there.
    func testIntoAStageStyle() throws {
        let t = try KorgTree(Stage.style(Array("G".utf8), [Stage.scene("Var1", ["Drum", "Acc1"].map { n in Stage.clip(n, [Stage.setup([121, 3, 40], tempo: 500_000), Stage.notes([[96, 192, 60, 100]], length: 1536)], Stage.clipText(n == "Drum" ? "Drum" : "Accompaniment", loops: true, sources: n == "Drum" ? [] : [(1, "D", "Maj")], table: { _ in 1 })) })]))
        let s = try t.style().style, r = try s.copying(StyleCopy(.section, from: PartID(.fill, 2), to: v1), from: other()), o = try KorgStageWriter.write(r.style)
        XCTAssertEqual(o.problems, []); XCTAssertTrue(r.notes.contains { $0.hasPrefix("RX noises are left out") })
        let back = try KorgTree(o.bank).style().style, second = PartID(.variation, 1, 2)
        XCTAssertEqual(plain(back, second, .acc1), [[0, 384, 63, 90]]); XCTAssertEqual(back.parts[second]!.chords, KorgSet.chordTypes.filter { $0.hasPrefix("m") }); XCTAssertEqual(plain(back, v1, .drum), [[0, 96, 36, 90], [1537, 96, 38, 90]])
    }
}

final class ChordTableTests: XCTestCase {
    func testATableIsWrittenAndNothingElse() throws {
        var s = try open(); let was = try XCTUnwrap(s.chordTable(v1)); XCTAssertEqual(was.count, 24)
        XCTAssertEqual(try saved(s).out.changed, [])
        s.setChordTable(was, for: v1); XCTAssertEqual(try saved(s).out.changed, [], "the same table is no change")
        var t = [Int](repeating: 1, count: 24); t[7] = 3; t[23] = 3
        s.setChordTable(t, for: v3)
        XCTAssertEqual(s.parts[v3]!.chords, ["m", "dim7"]); XCTAssertEqual(s.chordTable(v1), t)
        let x = try saved(s)
        XCTAssertEqual(x.out.changed, ["Chord Table of Variation 1"]); XCTAssertEqual(x.out.notes, []); XCTAssertEqual(x.style.parts[v3]!.chords, ["m", "dim7"]); XCTAssertEqual(x.tree.table(0), t.map { $0 - 1 })
        let old = try KorgStyleTree(Bank.modern())
        XCTAssertEqual(zip(x.tree.elements, old.elements).filter { $0.blocks.map(\.body) != $1.blocks.map(\.body) }.count, 1); XCTAssertEqual(x.tree.phrases.map(\.body), old.phrases.map(\.body))
        // It travels with the project.
        XCTAssertEqual(try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(s)), s)
        // A chord without notes behind it would be silent.
        t[2] = 2; s.setChordTable(t, for: v1)
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["The Chord Table of Variation 1 gives chords to chord variation 2, which has no notes. Choose another one for them."])
    }

    /// Once no chord plays it, a chord variation can go.
    func testATableMakesRoomForADeletion() throws {
        var s = try open(); s.parts[v1] = nil
        XCTAssertFalse(try KorgStyleWriter.write(s).isReady)
        s.setChordTable([Int](repeating: 3, count: 24), for: v1)
        let x = try saved(s)
        XCTAssertNil(x.style.parts[v1]); XCTAssertNotNil(x.style.parts[v3]); XCTAssertEqual(Set(x.tree.table(0)), [2])
    }

    func testAnOlderTableIsShorter() throws {
        let ph = Bank.phrase(2, 1536, Bank.note(0, 100, 60, 90)), cv = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 2, 3])
        var s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1, 1], phrases: [ph], elements: [Bank.element(3, 0x22, old: true, [cv, cv])])))
        XCTAssertEqual(s.chordTable(v1)?.count, 22)
        var t = [Int](repeating: 1, count: 24); t[23] = 2; t[7] = 2
        s.setChordTable(t, for: v1)
        let x = try saved(s)
        XCTAssertEqual(x.tree.table(0).count, 22); XCTAssertEqual(x.tree.table(0)[7], 1); XCTAssertTrue(x.out.notes.contains { $0.contains("no entry for b5 and dim7") })
    }

    func testInAStageFileAllTracksFollow() throws {
        func track(_ n: String, _ keys: [Int], _ table: @escaping (Int) -> Int) -> Stage.Node { Stage.clip(n, [Stage.setup([121, 3, 40], tempo: 500_000)] + keys.map { Stage.notes([[96, 192, $0, 100]], length: 1536) }, Stage.clipText(n == "Drum" ? "Drum" : "Accompaniment", loops: true, table: table)) }
        var s = try KorgTree(Stage.style(Array("G".utf8), [Stage.scene("Var1", [track("Drum", [36]) { _ in 1 }, track("Acc1", [60, 63]) { (7...11).contains($0) ? 2 : 1 }])])).style().style
        let second = PartID(.variation, 1, 2)
        var t = [Int](repeating: 2, count: 24); t[0] = 1
        s.setChordTable(t, for: v1)
        let o = try KorgStageWriter.write(s); XCTAssertEqual(o.problems, [])
        let back = try KorgTree(o.bank).read()
        XCTAssertEqual(back.sections[v1]?.table, t); XCTAssertEqual(back.sections[v1]?.tracks.values.compactMap(\.table), [t, t]); XCTAssertEqual(back.style.parts[v1]!.chords, ["Maj"])
        XCTAssertEqual(plain(back.style, second, .drum), plain(s, second, .drum), "the drums are heard on every chord as before")
        t[3] = 4; s.setChordTable(t, for: v1)
        XCTAssertTrue(try KorgStageWriter.write(s).problems.contains { $0.contains("gives chords to chord variation 4") })
    }

    func testNTTAndKeyRange() throws {
        var s = try open(); let acc1 = StyleTrack.acc1
        XCTAssertNil(s.settingsLimit(v1, acc1)); XCTAssertNil(s.nttLimit(v1)); XCTAssertNotNil(s.settingsLimit(v1, .drum)); XCTAssertTrue(try XCTUnwrap(s.settingsLimit(v1, .acc2)).contains("Guitar Mode"))
        s.setTranspose(v1, acc1, ntt: 32, low: 36, high: 96)
        let x = try saved(s), d = x.style.parts[v1]!.tracks[acc1.rawValue]
        XCTAssertEqual([d.ntt, d.lowKey, d.highKey], [32, 36, 96]); XCTAssertEqual(x.out.changed, ["Variation 1, Acc 1 NTT", "Variation 1, Acc 1 key range"]); XCTAssertEqual(x.out.notes.filter { $0.contains("NTT") }, [])
        // Two bytes and one, in one block.
        let old = try KorgStyleTree(Bank.modern()).elements[0].blocks[1].body, now = x.tree.elements[0].blocks[1].body
        XCTAssertEqual(old.indices.filter { old[$0] != now[$0] }, [6 * 3 + 4, 6 * 3 + 5, 48 + 24 + 3]); XCTAssertEqual(x.tree.phrases.map(\.body), try KorgStyleTree(Bank.modern()).phrases.map(\.body))
        // A value no Korg bank has is not written, and that is said.
        s = try open(); s.setTranspose(v1, .bass, ntt: 35, low: 21, high: 108)
        let odd = try saved(s); XCTAssertEqual(odd.out.changed, []); XCTAssertTrue(odd.out.notes.contains { $0.hasPrefix("The bank keeps its own Track Type, NTT and key range on Variation 1") })
    }

    /// A .STG file names these settings. The NTT is two numbers there, its type and its table.
    func testNTTAndKeyRangeInAPa5XStyle() throws {
        typealias S = Stage
        let table: (Int) -> Int = { _ in 1 }, acc1 = StyleTrack.acc1
        func clip(_ name: String, _ type: String) -> S.Node { S.clip(name, [S.setup([121, 1, 9], tempo: 500_000), S.notes([[0, 100, 40, 80]], length: 1536)], S.clipText(type, loops: true, sources: [(1, "A", "Min")], table: table)) }
        let file = S.style(Array("Groove".utf8), [S.scene("Var1", [clip("Bass", "Bass"), clip("Drum", "Drum"), clip("Acc1", "Accompaniment")])])
        var s = try KorgTree(file).style().style
        let was = s.parts[v1]!.tracks[acc1.rawValue]; XCTAssertEqual([was.ntt, was.lowKey, was.highKey], [1, 21, 108]); XCTAssertNil(s.parts[v1]!.tracks[1].ntt)
        XCTAssertNil(s.settingsLimit(v1, acc1)); XCTAssertNotNil(s.settingsLimit(v1, .drum)); XCTAssertNil(s.nttLimit(v1))
        s.setTranspose(v1, acc1, ntt: 32, low: 36, high: 96)
        let o = try KorgStageWriter.write(s), d = try KorgTree(o.bank).style().style.parts[v1]!.tracks[acc1.rawValue]
        XCTAssertEqual([d.ntt, d.lowKey, d.highKey], [32, 36, 96]); XCTAssertEqual(o.changed, ["Variation 1, Acc 1 NTT", "Variation 1, Acc 1 key range"]); XCTAssertEqual(o.bank.count, file.count - 1)
        // A number that no such file was seen with is not written, and that is said.
        s.setTranspose(v1, acc1, ntt: 35, low: 21, high: 108)
        let odd = try KorgStageWriter.write(s); XCTAssertEqual(odd.changed, []); XCTAssertTrue(odd.notes.contains { $0.hasPrefix("The file keeps its own NTT and key range on Variation 1") })
        s.setTranspose(v1, acc1, ntt: 1, low: 100, high: 110)
        XCTAssertTrue(try KorgStageWriter.write(s).problems[0].contains("goes beyond"))
    }
}

final class StyleEventTests: XCTestCase {
    func testPositionsAreReadAsTheyAreWritten() {
        for (beats, unit) in [(4, 4), (6, 8), (3, 4), (7, 8)] {
            var c = ChordVariation(bars: 3); c.beats = beats; c.beatUnit = unit
            for t in 0..<c.length(384) { XCTAssertEqual(c.tick(c.position(t, 384), 384), t) }
            for l in 1..<c.length(384) { XCTAssertEqual(c.ticks(c.span(l, 384), 384), l) }
        }
        let c = ChordVariation(bars: 2)
        XCTAssertEqual(c.position(1536 + 384 + 5, 384), "2.2.5"); XCTAssertEqual(c.tick("2", 384), 1536); XCTAssertEqual(c.tick(" 2:2,5 ", 384), 1925); XCTAssertEqual(c.ticks("1.96", 384), 480)
        for bad in ["", "0", "3", "1.5", "1.1.384", "1.0", "a", "1..2", "1.1.1.1", "-1"] { XCTAssertNil(c.tick(bad, 384), bad) }
        for bad in ["", "0", "0.0", "1.384", "x", "1.1.1", "99999999999999999999"] { XCTAssertNil(c.ticks(bad, 384), bad) }
    }

    func testEventsAreListedAndChanged() throws {
        var d = TrackData(); d.notes = [note(10, 5, 60, 80), note(0, 9, 50, 70)]; d.controls = [cc(10, 11, 90), bend(0, 64), MIDIEvent(5, .channel(status: 0xD0, d1: 33, d2: 0))]
        XCTAssertEqual(d.events.map(\.name), ["Pitch bend", "Note", "Pressure", "Expression (CC 11)", "Note"]); XCTAssertEqual(d.events.map(\.value), [0, 70, 33, 90, 80])
        d.update(.note(d.notes[0].id), tick: 40, key: 300, length: 0, value: 0); XCTAssertEqual([d.notes[0].tick, d.notes[0].key, d.notes[0].length, d.notes[0].velocity], [40, 127, 1, 1])
        for v in [-8192, -1, 0, 1, 8191] { d.update(.control(1), value: v); XCTAssertEqual(d.events.first { $0.id == .control(1) }?.value, v) }
        d.update(.control(0), tick: 3, value: 999); XCTAssertEqual(d.controls[0], cc(3, 11, 127)); d.update(.control(9), value: 1); d.update(.control(2), value: 7); XCTAssertEqual(d.controls[2].kind, .channel(status: 0xD0, d1: 7, d2: 0))
        XCTAssertEqual(d.add(.controller(64), value: 127, at: 8, on: .acc1), .control(3)); XCTAssertEqual(d.controls[3], MIDIEvent(8, .channel(status: 0xBB, d1: 64, d2: 127))); XCTAssertNil(d.add(.note, value: 1, at: 0, on: .bass))
        var k = TrackData(); k.controls = [MIDIEvent(5, .channel(status: 0xAB, d1: 60, d2: 33))]; k.update(.control(0), value: 40)
        XCTAssertEqual(k.events.map(\.name), ["Pressure on C4"]); XCTAssertEqual(k.events.map(\.value), [40]); XCTAssertEqual(k.controls[0].kind, .channel(status: 0xAB, d1: 60, d2: 40))
        d.remove([.control(0), .control(2), .note(d.notes[1].id)]); XCTAssertEqual(d.controls.count, 2); XCTAssertEqual(d.notes.map(\.tick), [40])
    }
}
