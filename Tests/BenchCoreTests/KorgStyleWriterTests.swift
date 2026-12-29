import XCTest
@testable import BenchCore

final class KorgStyleWriterTests: XCTestCase {
    private let v1 = PartID(.variation, 1), v3 = PartID(.variation, 1, 3), brk = PartID(.breakdown, 1)

    private func bank(_ body: [UInt8] = Bank.modern(), layout: Int = 2, bpm: UInt8 = 97, packed: Bool = true, longNames: Bool = true, room: Int = 28, savedBy: String? = nil) -> Data {
        Bank.file([.init(name: "Other", kind: 2, slot: 3, body: Bank.modern("Other")), .init(name: "Other", kind: 7, slot: 3, body: Bank.settings(1, bpm: 60)),
                   .init(name: "Slow Waltz", kind: 2, slot: 4, body: body, room: room, savedBy: savedBy), .init(name: "Slow Waltz", kind: 7, slot: 4, body: Bank.settings(layout, bpm: bpm), room: room)], packed: packed, longNames: longNames)
    }
    private func open(_ d: Data, _ i: Int = 1, file: String = "BANK18.STY") throws -> Style {
        var s = try KorgSet.readStyles(d)[i].style
        s.korg = try KorgStyleSource(bank: d, file: file, index: i)
        return s
    }
    private func raw(_ d: Data, _ kind: Int) throws -> [UInt8] {
        let e = try XCTUnwrap(try KorgBank(d).entries.last { $0.kind == kind })
        return e.tag & 0x20 == 0 ? e.body : try KorgSet.unpack(e.body, limit: 1 << 21)
    }
    private func written(_ s: Style, file: StaticString = #filePath, line: UInt = #line) throws -> (out: KorgStyleWriter.Output, style: Style) {
        let o = try KorgStyleWriter.write(s)
        XCTAssertEqual(o.problems, [], file: file, line: line)
        return (o, try XCTUnwrap(try KorgSet.readStyles(o.bank).first?.style))
    }
    private func keys(_ s: Style, _ p: PartID, _ t: StyleTrack) -> [[Int]] { (s.parts[p]?.tracks[t.rawValue].notes ?? []).map { [$0.tick, $0.length, $0.key, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) } }

    // MARK: Container

    func testAnUntouchedStyleKeepsEveryByte() throws {
        for packed in [true, false] { for long in [true, false] {
            let d = bank(packed: packed, longNames: long), b = try KorgBank(d)
            XCTAssertEqual(b.data(), d)
            let o = try written(try open(d)).out, one = try KorgBank(o.bank)
            XCTAssertEqual(one.entries.map(\.toc), b.entries[2...].map(\.toc)); XCTAssertEqual(one.entries.map(\.body), b.entries[2...].map(\.body)); XCTAssertEqual(one.entries.map(\.tag), b.entries[2...].map(\.tag))
            XCTAssertEqual(o.changed, []); XCTAssertEqual(o.notes, []); XCTAssertEqual(o.path, "STYLE/BANK18.STY")
        } }
    }

    /// The expected value comes from a separate program, checked against 42,660 entries of real files.
    func testChecksumOfTheTableOfContents() {
        let entry = Bank.be16(51) + Bank.be16(3) + Bank.be16(2) + Bank.be16(28) + Bank.padded("Slow Waltz", 28) + Bank.be16(0) + Bank.be16(3) + [2, 0x11, 4] + Bank.be16(1) + Bank.be16(2) + [0, 0]
        XCTAssertEqual(KorgBank.checksum(entry), [0xCE, 0xAD, 0x75, 0x60])
    }

    func testRefusesABankItWouldChange() throws {
        let d = bank()
        for (at, what) in [(d.count - 5, "index"), (50, "name, so the checksum is wrong")] {
            var bad = d; bad[at] ^= 1
            XCTAssertThrowsError(try KorgBank(bad), what); XCTAssertThrowsError(try KorgStyleSource(bank: bad, file: "USER01.STY", index: 1), what)
        }
        XCTAssertThrowsError(try KorgBank(d + [0]), "bytes after the end would be lost")
        XCTAssertThrowsError(try KorgStyleSource(bank: d, file: "USER01.STY", index: 2))
        XCTAssertThrowsError(try KorgStyleWriter.write(.template()), "a style from elsewhere has no bank to go back to")
        let alone = Bank.file([.init(name: "A", kind: 2, slot: 0, body: Bank.modern())])
        XCTAssertThrowsError(try KorgStyleSource(bank: alone, file: "USER01.STY", index: 0), "no settings")
    }

    func testFileNameOnTheKeyboard() {
        for (name, bank, want) in [("USER01.STY", 17, "USER01.STY"), ("user07.sty", 23, "USER07.STY"), ("FAVORITE04.STY", 23, "FAVORITE04.STY"), ("my styles.sty", 23, "FAVORITE04.STY"),
                                   ("FAVORITE01.STY", 25, "FAVORITE01.STY"), ("USER00.STY", 18, "USER02.STY"), ("USER01 copy.STY", 18, "USER02.STY"), ("x.sty", 0, "BANK01.STY"), ("FAVORITE12.STY", 31, "FAVORITE12.STY")] {
            XCTAssertEqual(KorgBank.fileName(name, bank: bank), want)
        }
    }

    /// Korg's files begin with 4 or more plain bytes, never follow plain bytes with plain bytes, and tie 1 to 3 loose ones to a copy.
    func testPackingUsesOnlyTheStepsKorgUses() throws {
        var seed: UInt64 = 11
        func random(_ n: Int) -> UInt8 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return UInt8(Int(seed >> 33) % n) }
        let noise = (0..<700).map { _ in random(256) }
        var samples: [[UInt8]] = [[], [1], [1, 2, 3], [UInt8](repeating: 9, count: 100_000), Bank.modern(), (0..<30_000).map { _ in random(4) }]
        for gap in [0, 1500, 9000, 17_000, 33_000, 45_000, 60_000] { samples.append(noise + (0..<gap).map { _ in random(256) } + noise) }
        for n in 3...40 { samples.append([1, 2, 3, 4, 5] + noise[0..<n] + (0..<20_000).map { _ in random(256) } + noise[0..<n] + [7, 7]) }
        for s in samples {
            let p = KorgBank.pack(s)
            XCTAssertEqual(try KorgSet.unpack(p, limit: 1 << 20), s)
            var i = 8, plain = false, first = true
            while true {
                let op = Int(p[i]); i += 1
                if op < 16 {
                    var n = op + 2
                    if op == 0 { n = 18 + Int(p[i]); i += 1 } else if op == 1 { n = Int(p[i]) << 8 | Int(p[i + 1]); i += 2 }
                    if n == 0 { break }
                    XCTAssertFalse(plain); XCTAssertTrue(n > 3 || Array(p[(i + n)..<(i + n + 3)]) == [1, 0, 0], "short runs only at the end")
                    i += n; plain = true
                } else {
                    XCTAssertFalse(first, "starts with a copy")
                    if op < 64 { let m = op & (op < 32 ? 7 : 31); i += m == 0 ? 1 : m == 1 ? 2 : 0; i += 1 }
                    i += 1 + Int(p[i] & 3); plain = false
                }
                first = false
            }
            XCTAssertEqual(i, p.count - 1)
        }
        XCTAssertLessThan(KorgBank.pack(samples[3]).count, 40)
    }

    /// The name becomes part of a path, and anyone can write a project file.
    func testAProjectCannotNameAFileElsewhere() throws {
        let json = String(decoding: try JSONEncoder().encode(try open(bank())), as: UTF8.self)
        for bad in ["../../../thesis.txt", "../USER01.STY", "/USER01.STY", "..", "", "USER01.STY/../../x"] {
            let changed = json.replacingOccurrences(of: "BANK18.STY", with: bad)
            XCTAssertNotEqual(changed, json)
            let s = try JSONDecoder().decode(Style.self, from: Data(changed.utf8))
            XCTAssertEqual(s.korg?.file, "USER01.STY", bad); XCTAssertEqual(try KorgStyleWriter.write(s).path, "STYLE/USER01.STY", bad)
        }
    }

    // MARK: Edits

    func testAnEditedTrackChangesNothingElse() throws {
        let d = bank()
        var s = try open(d)
        s.parts[v1]!.tracks[StyleTrack.bass.rawValue].notes[0].key = 40
        s.parts[v1]!.tracks[StyleTrack.bass.rawValue].notes.append(StyleNote(tick: 1536, length: 9999, key: 45, velocity: 77))
        s.parts[v1]!.tracks[StyleTrack.bass.rawValue].notes.append(StyleNote(tick: 3071, length: 1, key: 47, velocity: 78))
        let (o, r) = try written(s)
        XCTAssertEqual(o.changed, ["Variation 1, chord variation 1, Bass"])
        // The last note ends one tick before the pattern does, as in every file seen.
        XCTAssertEqual(keys(r, v1, .bass), [[0, 300, 40, 90], [1536, 1535, 45, 77], [3071, 1, 47, 78]])
        XCTAssertEqual(r.parts[v1]!.tracks[0].controls, s.parts[v1]!.tracks[0].controls); XCTAssertEqual(r.parts[v1]!.tracks[0].source, s.parts[v1]!.tracks[0].source)
        for (p, c) in s.parts { for t in StyleTrack.allCases where p != v1 || t != .bass { XCTAssertEqual(keys(r, p, t), keys(s, p, t)); XCTAssertEqual(r.parts[p]!.tracks[t.rawValue].controls, c.tracks[t.rawValue].controls) } }

        // In the file, one phrase is replaced. Every other block, the guitar's too, is the same.
        XCTAssertEqual(try raw(o.bank, 7), try raw(d, 7))
        let was = try KorgStyleTree(raw(o.bank, 2)), old = try KorgStyleTree(Bank.modern())
        XCTAssertEqual(was.head.body, old.head.body)
        XCTAssertEqual(zip(was.phrases, old.phrases).filter { $0.body != $1.body }.count, 1); XCTAssertEqual(was.phrases.count, old.phrases.count)
        for (a, b) in zip(was.elements, old.elements) { XCTAssertEqual(a.blocks.map(\.body), b.blocks.map(\.body)) }
        XCTAssertEqual(try KorgBank(o.bank).entries.map(\.toc), try KorgBank(d).entries[2...].map(\.toc))
    }

    func testNoisesReleasesAndPointsSurviveAnEdit() throws {
        // A note without length, one with a release of 90, and a noise on the same key.
        let ph = Bank.phrase(2, 768, [(0, [1, 60, 0x80 | 70]), (0, [0, 60, 0x80 | 33]), (0, [0x0D, 61, 0x80 | 50]), (0, [1, 61, 0x80 | 71]), (40, [0x0C, 61, 0x80 | 9]), (300, [0, 61, 0x80 | 90])], type: 0, key: 0)
        let cv = Bank.stream(768, [Bank.start(0, 0)], tail: [1, 2, 3]), e = Bank.element(1, 0x12, old: true, [cv])
        let d = bank(Bank.style("Old", version: 0, present: 1, list: [1], phrases: [ph], elements: [e]))
        var s = try open(d)
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes.append(StyleNote(tick: 400, length: 50, key: 64, velocity: 80))
        let (o, r) = try written(s)
        XCTAssertEqual(r.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes.map(\.isNoise), [false, true, false, false])
        let got = try KorgStyleTree(raw(o.bank, 2)).phrases[0].body
        XCTAssertEqual(got, Array(Bank.phrase(2, 768, [(0, [1, 60, 0x80 | 70]), (0, [0, 60, 0x80 | 33]), (0, [0x0D, 61, 0x80 | 50]), (0, [1, 61, 0x80 | 71]), (40, [0x0C, 61, 0x80 | 9]), (300, [0, 61, 0x80 | 90]),
                                                       (400, [1, 64, 0x80 | 80]), (450, [0, 64, 0x80 | 64])]).dropFirst(8)), "the old events as they were, then the new note")
    }

    /// Korg often stores a controller after the notes of the same tick. An edit moves nothing but itself.
    func testEventsOfOneTickKeepTheirOrder() throws {
        func track(_ lists: [[(Int, [UInt8])]], _ play: [(Int, [UInt8])]) throws -> Style {
            let e = Bank.element(1, 0x12, old: true, [Bank.stream(768, play, tail: [UInt8(lists.count)] + lists.flatMap { _ in [2, 3] as [UInt8] })])
            return try open(bank(Bank.style("Old", version: 0, present: 1, list: Array(1...lists.count), phrases: lists.map { Bank.phrase(2, 768 / lists.count, $0, type: 0, key: 0) }, elements: [e])))
        }
        let on: (UInt8) -> [UInt8] = { [1, $0, 0x80 | 70] }, off: (UInt8) -> [UInt8] = { [0, $0, 0xC0] }, cc: (UInt8, UInt8) -> [UInt8] = { [3, $0, 0x80 | $1] }
        let list = [(0, cc(11, 9)), (0, on(67)), (0, on(60)), (0, cc(71, 5)), (0, cc(74, 6)), (0, on(64)), (0, off(64)), (0, cc(11, 90)), (100, cc(1, 3)), (100, off(67)), (100, on(67)), (100, off(60)), (200, off(67))]
        var s = try track([list], [Bank.start(0, 0)])
        let at = StyleTrack.acc1.rawValue
        func order(_ s: Style) throws -> [[Int]] {
            var budget = KorgSet.Budget(unpacked: 0, events: 1000)
            return try KorgSet.events(KorgStyleTree(raw(written(s).out.bank, 2)).phrases[0].body, &budget).events.map { [$0.tick, $0.kind, $0.a, $0.b] }
        }
        func plain(_ l: [(Int, [UInt8])]) -> [[Int]] { l.map { [$0] + $1.dropLast().map(Int.init) + [Int($1.last! & 127)] } }
        // One note moves to another key. Its place is taken by the rule: after the controllers, and before an end without length.
        s.parts[v1]!.tracks[at].notes[s.parts[v1]!.tracks[at].notes.firstIndex { $0.key == 60 }!].key = 62
        var want = list; want.remove(at: 2); want.insert((0, on(62)), at: 5); want.removeAll { $0.0 == 100 && $0.1[1] == 60 }; want.insert((100, off(62)), at: 8)
        XCTAssertEqual(try order(s), plain(want))
        // Controllers that were put in another order keep the new one.
        s.parts[v1]!.tracks[at].controls.swapAt(0, 3)
        XCTAssertEqual(try order(s).filter { $0[0] == 0 && $0[1] == 3 }.map { $0[3] }, [90, 5, 6, 9])

        // The same holds where a pattern repeats, and where one pattern follows another.
        s = try track([[(0, on(60)), (0, cc(71, 5)), (90, off(60))]], [Bank.start(0, 0)])
        s.parts[v1]!.tracks[at].notes.append(StyleNote(tick: 40, length: 10, key: 50, velocity: 70))
        XCTAssertEqual(try order(s).map { $0[1] }, [1, 3, 1, 0, 0])
        s = try track([[(0, cc(1, 1))], [(0, on(60)), (0, cc(71, 5)), (90, off(60))]], [Bank.start(0, 0), Bank.stop(100, 0), Bank.start(100, 1)])
        s.parts[v1]!.tracks[at].notes.append(StyleNote(tick: 40, length: 10, key: 50, velocity: 70))
        XCTAssertEqual(try order(s).filter { $0[0] == 100 }.map { $0[1] }, [1, 3])
    }

    func testSaysWhenNotesOfOneKeyEndElsewhere() throws {
        var s = try open(bank())
        s.parts[brk]!.tracks[1].notes = [StyleNote(tick: 0, length: 100, key: 60, velocity: 80), StyleNote(tick: 200, length: 100, key: 60, velocity: 80)]
        XCTAssertEqual(try written(s).out.notes, [])
        s.parts[brk]!.tracks[1].notes[0].length = 700
        let (o, r) = try written(s)
        XCTAssertEqual(keys(r, brk, .drum), [[0, 300, 60, 80], [200, 500, 60, 80]])
        XCTAssertEqual(o.notes, ["2 notes overlap another note of the same key, so they end at other times in the bank: Break, chord variation 1, Drum."])
        s.parts[brk]!.tracks[1].notes[1].key = 61
        XCTAssertEqual(try written(s).out.notes, [])
    }

    /// The last check before saving. Nothing should ever get that far, so it is tried on its own.
    func testReadsBackWhatItWrote() throws {
        let s = try open(bank()), d = try written(s).out.bank
        func check(_ name: String = "Slow Waltz", _ bpm: Double = 97, _ change: (inout Style) -> Void = { _ in }) throws { var c = s; change(&c); _ = try KorgStyleWriter.readBack(d, name: name, bpm: bpm, parts: c.parts) }
        XCTAssertNoThrow(try check())
        XCTAssertThrowsError(try check("Other")); XCTAssertThrowsError(try check("Slow Waltz", 98)); XCTAssertThrowsError(try check { $0.parts[v3] = nil }); XCTAssertThrowsError(try check { $0.parts[brk]!.bars = 2 })
        for change: (inout TrackData) -> Void in [{ $0.notes[0].key += 1 }, { $0.notes[0].velocity -= 1 }, { $0.notes[0].length += 1 }, { $0.notes.removeLast() }, { $0.controls.removeLast() }, { $0.source = nil }, { $0.program = 1 }] {
            XCTAssertThrowsError(try check { change(&$0.parts[v1]!.tracks[StyleTrack.bass.rawValue]) })
        }
    }

    /// Strumming can stay or be cleared. It can't be changed, or put where the original has none, and the writer says so.
    func testSaysWhatHappensToGuitarTracks() throws {
        let d = bank(), v2 = PartID(.variation, 2), acc2 = StyleTrack.acc2.rawValue, acc3 = StyleTrack.acc3.rawValue
        func guitar(_ s: Style) throws -> [String] { try written(s).out.notes.filter { $0.lowercased().contains("guitar") } }
        XCTAssertTrue(try open(d).parts[v1]!.tracks[acc2].isGuitar)
        // A copy of a section with a guitar, in a place that was empty, also after an edit of every other track there.
        var s = try open(d); s.parts[v2] = s.parts[v1]
        let lost = ["The guitar is missing on Variation 2, chord variation 1, Acc 2. This app can't put Guitar Mode commands where the original bank has none."]
        XCTAssertEqual(try guitar(s), lost); XCTAssertEqual(try written(s).style.parts[v2]!.tracks[acc2].notes, [])
        for t in s.parts[v2]!.tracks.indices where t != acc2 && !s.parts[v2]!.tracks[t].notes.isEmpty { s.parts[v2]!.tracks[t].notes[0].key += 1 }
        XCTAssertEqual(try guitar(s), lost)
        // The original strumming plays on under new music.
        s = try open(d)
        s.parts[v1]!.tracks[StyleTrack.drum.rawValue].notes = [StyleNote(tick: 0, length: 20, key: 36, velocity: 90)]
        XCTAssertEqual(try guitar(s), ["Guitar Mode tracks keep their original strumming: Variation 1, chord variation 1, Acc 2. The strum heard here is only a rough guess, so check on the keyboard that it fits what you changed around it."])
        XCTAssertEqual(keys(try written(s).style, v1, .acc2), [[1536, 100, 24, 90]])
        // A section that already had music, but no guitar.
        s = try open(d); let sounds = s.parts[v3]!.tracks; s.parts[v3] = s.parts[v1]
        for t in sounds.indices { s.parts[v3]!.tracks[t].program = sounds[t].program }
        XCTAssertEqual(try guitar(s), [lost[0].replacingOccurrences(of: "Variation 2, chord variation 1", with: "Variation 1, chord variation 3")])
        // Changed commands are refused.
        for change: (inout TrackData) -> Void in [{ $0.notes[0].key = 26 }, { $0.notes[0].velocity = 9 }, { $0.controls = [MIDIEvent(0, .channel(status: 0xB0, d1: 11, d2: 5))] }] {
            s = try open(d); change(&s.parts[v1]!.tracks[acc2])
            XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["Variation 1, chord variation 1, Acc 2 is a Guitar Mode track on the keyboard. This app can only save strumming that is made of commands the track had before. Undo the others, or clear the track."])
        }
        // Only the mark was changed: the strumming is what it was, and the bank says what kind of track it is.
        s = try open(d); s.parts[v1]!.tracks[acc2].isGuitar = false
        XCTAssertEqual(keys(try written(s).style, v1, .acc2), [[1536, 100, 24, 90]])
        // Another key and chord is not taken over.
        s = try open(d); s.parts[v1]!.tracks[acc2].source = SourceChord(root: 5, type: "m")
        var (o, r) = try written(s)
        XCTAssertEqual(o.changed, []); XCTAssertEqual(r.parts[v1]!.tracks[acc2].source?.name, "C"); XCTAssertTrue(o.notes[0].hasPrefix("The original key and chord stays on the Guitar Mode track of Variation 1, chord variation 1, Acc 2"))
        // Nothing is said where no guitar is concerned.
        s = try open(d); s.parts[v2] = s.parts[brk]; s.parts[brk]!.tracks[acc3].notes = [StyleNote(tick: 0, length: 20, key: 60, velocity: 90)]; s.parts[brk]!.tracks[acc3].source = SourceChord(root: 0, type: "Maj")
        XCTAssertEqual(try guitar(s), [])

        // A cleared guitar track, also under a copied section, is saved like Korg's own patterns without events.
        for copied in [false, true] {
            s = try open(d)
            if copied { s.parts[v1]!.tracks = s.parts[v3]!.tracks } else { s.parts[v1]!.tracks[acc2].notes = [] }
            (o, r) = try written(s)
            XCTAssertFalse(o.notes.contains { $0.contains("Guitar") }, "nothing strums there any more"); XCTAssertEqual(r.parts[v1]!.tracks[acc2].notes, [])
            let t = try KorgStyleTree(raw(o.bank, 2)), slot = try XCTUnwrap(t.elements[0].variations[0].slots.first { $0.kind == 3 }), p = t.phrases[slot.phrase]
            XCTAssertEqual(slot.track, 4); XCTAssertEqual(p.tag, 0x0501_0008); XCTAssertEqual(p.body, Bank.stream(3072, [], tail: [0, 0]))
        }
    }

    /// Variation 1 with one accompaniment pattern on Acc 1, chord variations that play it, and what the arrangements hold beside it.
    private func small(_ ph: [UInt8], kind: UInt8 = 2, table: [UInt8] = [UInt8](repeating: 0, count: 24), ranges: [Int: UInt8] = [:], long: Int = 1536, _ extra: [[(Int, [UInt8])]] = [[]]) -> Data {
        let cvs = extra.map { Bank.stream(long, [Bank.start(0, 0)] + $0, tail: [1, kind, 3]) }
        return bank(Bank.style("Old", version: 0, present: 1, list: [Int](repeating: 1, count: cvs.count), phrases: [ph], elements: [Bank.element(UInt8(1 << cvs.count - 1), 0x22, old: true, table: table, ranges: ranges, cvs)]))
    }

    /// The mark can be set by hand on a track of ordinary notes. It must not cost any of them.
    func testTheGuitarMarkDropsOnlyStrumming() throws {
        let acc1 = StyleTrack.acc1.rawValue, acc2 = StyleTrack.acc2.rawValue, place = "Variation 1, chord variation 1, Acc 1"
        let d = small(Bank.phrase(2, 1536, Bank.note(0, 100, 40, 90) + Bank.note(400, 100, 60, 90)))
        // Marked, and one velocity changed. The low note could be a command, but it was there before.
        var s = try open(d); s.parts[v1]!.tracks[acc1].isGuitar = true; s.parts[v1]!.tracks[acc1].notes[1].velocity = 50
        var (o, r) = try written(s)
        XCTAssertEqual(keys(r, v1, .acc1), [[0, 100, 40, 90], [400, 100, 60, 50]]); XCTAssertFalse(o.notes.contains { $0.contains("missing") })
        // A new low note could be either, so nothing is saved.
        s.parts[v1]!.tracks[acc1].notes.append(StyleNote(tick: 800, length: 50, key: 24, velocity: 90))
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["\(place) is marked as a Guitar Mode track here, but it plays ordinary notes in the original. 1 of its notes would count as strumming commands, which this app can't save there. Turn off Guitar Mode Track in the Track menu, or clear the track."])
        // Strumming in place of the original part: the part is gone, and that is said.
        s = try open(d); s.parts[v1]!.tracks[acc1].isGuitar = true; s.parts[v1]!.tracks[acc1].notes = [StyleNote(tick: 10, length: 50, key: 24, velocity: 90)]
        (o, r) = try written(s)
        XCTAssertEqual(keys(r, v1, .acc1), []); XCTAssertTrue(o.notes.contains { $0.hasPrefix("The original part is no longer in the bank on \(place)") }); XCTAssertTrue(o.notes[0].contains("turn off Guitar Mode Track"))
        // Melody beside strumming is kept.
        s.parts[v1]!.tracks[acc1].notes.append(StyleNote(tick: 20, length: 50, key: 64, velocity: 90))
        (o, r) = try written(s)
        XCTAssertEqual(keys(r, v1, .acc1), [[20, 50, 64, 90]]); XCTAssertTrue(o.notes[0].hasPrefix("Only the ordinary notes are saved on \(place) (1 left out)."))
        // The same on a track that was empty, with a melody alone.
        s = try open(bank()); s.parts[v3]!.tracks[acc2].isGuitar = true; s.parts[v3]!.tracks[acc2].notes = [StyleNote(tick: 0, length: 50, key: 64, velocity: 90)]; s.parts[v3]!.tracks[acc2].source = SourceChord(root: 0, type: "Maj")
        XCTAssertEqual(keys(try written(s).style, v3, .acc2), [[0, 50, 64, 90]])
    }

    /// Korg's own files hold guitar tracks without notes, some with controllers.
    func testGuitarTracksWithoutNotes() throws {
        let acc1 = StyleTrack.acc1.rawValue, cc: (Int, [UInt8]) = (0, [3, 11, 0x80 | 90]), late: (Int, [UInt8]) = (1000, [3, 11, 0x80 | 20])
        // Clear Track takes the notes and leaves the controllers.
        var s = try open(small(Bank.phrase(3, 1536, [cc] + Bank.note(0, 48, 24, 90) + [late], type: 7, key: 9), kind: 3))
        XCTAssertTrue(s.parts[v1]!.tracks[acc1].isGuitar)
        s.parts[v1]!.tracks[acc1].notes = []
        var (o, r) = try written(s)
        XCTAssertEqual(keys(r, v1, .acc1), []); XCTAssertEqual(r.parts[v1]!.tracks[acc1].controls, s.parts[v1]!.tracks[acc1].controls); XCTAssertEqual(r.parts[v1]!.tracks[acc1].controls.count, 2)
        let p = try KorgStyleTree(raw(o.bank, 2)).phrases[0]
        XCTAssertEqual(p.tag, 0x0501_0008); XCTAssertEqual(p.body, Bank.stream(1536, [cc, late], tail: [7, 9]))

        // One that never had notes is marked, takes a new length and refuses new notes.
        let d = small(Bank.phrase(3, 1536, [cc, late], type: 7, key: 9), kind: 3)
        s = try open(d)
        XCTAssertTrue(s.parts[v1]!.tracks[acc1].isGuitar); XCTAssertEqual(s.korg!.guitarTracks, [v1: [.acc1]]); XCTAssertEqual(s.checks.filter { $0.kind == .guitar }, [])
        XCTAssertEqual(try raw(written(s).out.bank, 2), try raw(d, 2))
        for (bars, events) in [(2, [cc, late]), (1, [cc, late])] {
            s.parts[v1]!.bars = bars
            (o, r) = try written(s)
            XCTAssertEqual(r.parts[v1]!.bars, bars); XCTAssertEqual(try KorgStyleTree(raw(o.bank, 2)).phrases[0].body, Bank.stream(1536 * bars, events, tail: [7, 9]))
        }
        s.parts[v1]!.tracks[acc1].notes = [StyleNote(tick: 0, length: 50, key: 60, velocity: 90)]
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["Variation 1, chord variation 1, Acc 1 is a Guitar Mode track on the keyboard, though it has no notes in the original. New notes there would play as strumming, so this app can't save them. Move them to another track."])
    }

    func testSaysWhereTheChordTableStays() throws {
        let ph = Bank.phrase(2, 1536, Bank.note(0, 100, 60, 90)), cv2 = PartID(.variation, 1, 2), acc1 = StyleTrack.acc1.rawValue
        func said(_ s: Style) throws -> [String] { try written(s).out.notes.filter { $0.contains("Chord Table") } }
        // Every chord plays the first one, so what is copied onto the second may stay silent.
        var s = try open(small(ph, [[], []]))
        XCTAssertEqual(s.parts[cv2]!.neverChosen, true)
        s.parts[cv2]!.tracks[acc1].notes[0].key = 64; XCTAssertEqual(try said(s), [], "an edit in place says nothing new")
        s.parts[cv2] = s.parts[v1]
        XCTAssertEqual(try said(s), ["The bank's Chord Table may never choose Variation 1, chord variation 2, so it may stay silent. Choose the chords that play it in the Chord Table."])
        // A table that knows both.
        s = try open(small(ph, table: [UInt8](repeating: 0, count: 22) .enumerated().map { [7, 9].contains($0.offset) ? 1 : 0 }, [[], []])); s.parts[v1] = s.parts[cv2]
        XCTAssertEqual(try said(s).count, 1); XCTAssertTrue(try said(s)[0].hasPrefix("The bank keeps its own Chord Table, which differs from what is shown here: Variation 1, chord variation 1 plays on Maj, Maj6,"))
    }

    func testSaysWhatBecomesOfTempoChanges() throws {
        let ph = Bank.phrase(2, 1536, Bank.note(0, 100, 60, 90)), cv2 = PartID(.variation, 1, 2), tempo: (Int, [UInt8]) = (800, [9, 0x7E, 0, 2, 2, 80])
        func said(_ s: Style) throws -> [String] { try written(s).out.notes.filter { $0.contains("empo changes") } }
        let d = small(ph, [[tempo], []]), lost = "Tempo changes inside a section are not all saved in ", kept = "The bank keeps the original tempo changes inside "
        var s = try open(d); XCTAssertEqual(s.parts[v1]!.changesTempo, true); XCTAssertEqual(try said(s), [])
        s.parts[v1]!.tracks[StyleTrack.drum.rawValue].notes = [StyleNote(tick: 0, length: 20, key: 36, velocity: 90)]; XCTAssertEqual(try said(s), [], "an added track plays along")
        s = try open(d); s.parts[cv2] = s.parts[v1]
        XCTAssertEqual(try said(s).count, 1); XCTAssertTrue(try said(s)[0].hasPrefix(lost + "Variation 1, chord variation 2,"))
        s = try open(d); s.parts[v1] = s.parts[cv2]
        XCTAssertEqual(try said(s).count, 1); XCTAssertTrue(try said(s)[0].hasPrefix(kept + "Variation 1, chord variation 1,"))
        // Both have some, but not the same ones.
        s = try open(small(ph, [[tempo], [(100, tempo.1)]])); s.parts[cv2]!.tracks[StyleTrack.acc1.rawValue].notes[0].key = 72
        XCTAssertTrue(try said(s)[0].hasPrefix(kept + "Variation 1, chord variation 2,"))
        // A shorter section loses the later ones.
        s = try open(d); s.parts[v1]!.beats = 1; s.parts[cv2]!.beats = 1
        XCTAssertTrue(try said(s)[0].hasPrefix(lost + "Variation 1, chord variation 1,"))
    }

    /// Only where such a sound is heard.
    func testATrackWithoutNotesNeedsNoSoundOfTheSet() throws {
        var s = try open(small(Bank.phrase(2, 1536, Bank.note(0, 100, 60, 90)), ranges: [3 * 6 + 2: 64]))
        XCTAssertEqual(try written(s).out.notes.count, 1); XCTAssertTrue(try written(s).out.notes[0].contains("not in this folder"))
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes = []
        s.parts[v1]!.tracks[StyleTrack.drum.rawValue].notes = [StyleNote(tick: 0, length: 20, key: 36, velocity: 90)]
        XCTAssertEqual(try written(s).out.notes, [])
    }

    /// The bank's name is said whenever it is not the one on screen, also when the cut leaves the old name.
    func testSaysTheNameWheneverItDiffers() throws {
        var s = try open(bank()); s.name = "Slów Waltz"
        var o = try written(s).out
        XCTAssertEqual(o.name, "Slow Waltz"); XCTAssertEqual(o.changed, []); XCTAssertEqual(o.notes, ["The style is named “Slow Waltz” in the bank, which has room for 16 plain letters."])
        s = try open(bank(room: 6)); XCTAssertEqual(s.name, "Slow"); s.name = "Slow Waltz"; o = try written(s).out
        XCTAssertEqual(o.changed, []); XCTAssertEqual(o.notes.count, 1)
    }

    /// Two hits of one key at one moment: the first in the file ends first, so an edit must keep the longer one second.
    func testDoubledHitsKeepTheirLengths() throws {
        let acc1 = StyleTrack.acc1.rawValue
        let ph = Bank.phrase(2, 1536, [(0, [1, 69, 0x80 | 100]), (0, [1, 69, 0x80 | 90]), (0, [3, 11, 0x80 | 90]), (135, [0, 69, 0xC0]), (184, [0, 69, 0xC0]), (400, [1, 50, 0x80 | 90]), (500, [0, 50, 0xC0])])
        let d = small(ph)
        XCTAssertEqual(keys(try open(d), v1, .acc1), [[0, 135, 69, 100], [0, 184, 69, 90], [400, 100, 50, 90]])
        for i in 0..<3 { for v in [1, 70, 127] {
            var s = try open(d); s.parts[v1]!.tracks[acc1].notes[i].velocity = v
            let (o, r) = try written(s)
            XCTAssertEqual(keys(r, v1, .acc1), keys(s, v1, .acc1), "note \(i), velocity \(v)"); XCTAssertEqual(o.notes, [])
        } }
        // A third hit between them, and one without length before them.
        for n in [150, 1] {
            var s = try open(d); s.parts[v1]!.tracks[acc1].notes.append(StyleNote(tick: 0, length: n, key: 69, velocity: 60))
            XCTAssertEqual(keys(try written(s).style, v1, .acc1), keys(s, v1, .acc1))
        }
        // Where the later one ends first, the file has no way to say so.
        var s = try open(d); s.parts[v1]!.tracks[acc1].notes.append(StyleNote(tick: 20, length: 30, key: 69, velocity: 60))
        XCTAssertTrue(try written(s).out.notes[0].contains("overlap another note of the same key"))
    }

    /// The mixer shows settings of a copied track that the bank keeps in its own way.
    func testSaysWhereTheBankKeepsItsOwnTrackSettings() throws {
        let bass = StyleTrack.bass.rawValue
        func said(_ change: (inout TrackData) -> Void) throws -> [String] { var s = try open(bank()); change(&s.parts[v1]!.tracks[bass]); return try written(s).out.notes.filter { $0.contains("keeps its own") } }
        for change: (inout TrackData) -> Void in [{ $0.ntt = 35 }, { $0.isDrumPattern = true }, { $0.isGuitar = true }] {
            XCTAssertEqual(try said(change), ["The bank keeps its own Track Type, NTT and key range on Variation 1, chord variation 1, Bass. They differ from what the mixer shows here. Set them on the keyboard, or give the whole section one NTT and key range here."])
        }
        // Values that the public banks use on a bass are saved, so there is nothing to say.
        for change: (inout TrackData) -> Void in [{ $0.ntt = 3 }, { $0.lowKey = 40 }, { $0.highKey = 80 }] { XCTAssertEqual(try said(change), []) }
        XCTAssertEqual(try said { $0.notes[0].key = 40 }, [])
    }

    /// The start and stop messages name patterns by number, so they follow when two patterns become one or a track is added.
    func testPatternsAreRenumbered() throws {
        let guitar = try KorgStyleTree(Bank.modern()).phrases[3].body
        func first(_ s: Style) throws -> KorgStyleTree.Arrangement { let t = try KorgStyleTree(raw(written(s).out.bank, 2)), a = t.elements[0].variations[0]; XCTAssertEqual(t.phrases[a.slots.last!.phrase].body, guitar); return a }
        func starts(_ a: KorgStyleTree.Arrangement) -> [[Int]] { a.events.filter { $0.meta[0] == 3 }.map { [Int($0.meta[1]), $0.tick] }.sorted { $0[0] < $1[0] } }
        var s = try open(bank())
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes[0].key = 58
        var a = try first(s)
        XCTAssertEqual(a.slots.map(\.track), [0, 2, 3, 4]); XCTAssertEqual(starts(a), [[0, 0], [1, 0], [2, 0], [3, 1536]])
        XCTAssertFalse(a.events.contains { $0.meta[0] == 4 }, "the stop belonged to a pattern that is gone")
        // Tracks stand in the order of the keyboard, also a new one.
        s = try open(bank()); s.parts[v1]!.tracks[StyleTrack.perc.rawValue].notes = [StyleNote(tick: 0, length: 20, key: 54, velocity: 90)]
        a = try first(s)
        XCTAssertEqual(a.slots.map(\.track), [0, 1, 2, 3, 3, 4]); XCTAssertEqual(starts(a), [[0, 0], [1, 0], [2, 0], [3, 0], [4, 1536], [5, 1536]])
        XCTAssertEqual(a.events.filter { $0.meta[0] == 4 }.map { [Int($0.meta[1]), $0.tick] }, [[3, 1536]])
    }

    func testControllersKorgDoesNotUseAreNamed() throws {
        var s = try open(bank())
        let cc: (UInt8, Int) -> MIDIEvent = { MIDIEvent($1, .channel(status: 0xB0 | UInt8(StyleTrack.bass.channel), d1: $0, d2: 99)) }
        s.parts[v1]!.tracks[0].controls += [cc(7, 600), cc(10, 700)]
        let (o, r) = try written(s)
        XCTAssertEqual(r.parts[v1]!.tracks[0].controls, s.parts[v1]!.tracks[0].controls.filter { $0 != cc(7, 600) })
        XCTAssertEqual(o.notes.filter { $0.contains("Controllers") }, ["Controllers that Korg styles do not use were left out of Variation 1, chord variation 1, Bass."])
        // A rare one that the original has stays.
        let ph = Bank.phrase(2, 768, [(0, [1, 60, 0x80 | 70]), (0, [3, 82, 0x80]), (90, [0, 60, 0xC0])]), e = Bank.element(1, 0x12, old: true, [Bank.stream(768, [Bank.start(0, 0)], tail: [1, 2, 3])])
        s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1], phrases: [ph], elements: [e]))); s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes[0].key = 61
        let rare = try written(s)
        XCTAssertEqual(rare.style.parts[v1]!.tracks[StyleTrack.acc1.rawValue].controls, s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].controls); XCTAssertEqual(rare.out.notes, [])
    }

    /// A note without length ends in the same instant it begins, and that end would cut a longer note of the same key short.
    func testANoteAddedOverAPointKeepsItsLength() throws {
        let ph = Bank.phrase(2, 768, [(100, [1, 60, 0x80 | 70]), (100, [0, 60, 0x80 | 33]), (200, [1, 60, 0x80 | 71]), (200, [0, 60, 0x80 | 33])], type: 0, key: 0)
        let e = Bank.element(1, 0x12, old: true, [Bank.stream(768, [Bank.start(0, 0)], tail: [1, 2, 3])])
        var s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1], phrases: [ph], elements: [e])))
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes.append(StyleNote(tick: 0, length: 150, key: 60, velocity: 80))
        XCTAssertEqual(keys(try written(s).style, v1, .acc1), [[0, 101, 60, 80], [100, 50, 60, 70], [200, 1, 60, 71]], "of two notes of one key, the first ends first")
    }

    /// A held note takes the first end, and the others move up. Which of two that began together ends first is not in the file.
    func testNotesOfOneKeyThatBeginTogether() throws {
        var s = try open(bank())
        s.parts[brk]!.tracks[StyleTrack.drum.rawValue].notes = [StyleNote(tick: 0, length: 170, key: 60, velocity: 50), StyleNote(tick: 100, length: 64, key: 60, velocity: 95), StyleNote(tick: 100, length: 64, key: 60, velocity: 91)]
        XCTAssertEqual(keys(try written(s).style, brk, .drum), [[0, 164, 60, 50], [100, 64, 60, 95], [100, 70, 60, 91]])
    }

    func testTempoAndNameChangeOnlyTheirBytes() throws {
        for layout in 0...2 { for long in [true, false] {
            let d = bank(layout: layout, bpm: 97, longNames: long)
            var s = try open(d)
            s.bpm = 104.6; s.name = "Ünder a Very Long Moon"
            let (o, r) = try written(s)
            XCTAssertEqual(r.bpm, 105); XCTAssertEqual(r.name, "Under a Very Lon"); XCTAssertEqual(o.changed, ["Tempo", "Name"]); XCTAssertEqual(o.notes.count, 2)
            XCTAssertEqual(try raw(o.bank, 2), try raw(d, 2))
            XCTAssertEqual(zip(try raw(o.bank, 7), Bank.settings(layout, bpm: 97)).filter { $0 != $1 }.map(\.0), [105])
            let b = try KorgBank(o.bank)
            XCTAssertEqual(b.entries.map { String(decoding: $0.name.prefix(16), as: UTF8.self) }, ["Under a Very Lon", "Under a Very Lon"], "the settings carry the name too")
            if long { for e in b.entries { XCTAssertEqual(Array(e.toc.suffix(4)), KorgBank.checksum(e.toc.dropLast(4))) } }
        } }
        var s = try open(bank()); s.bpm = 300
        XCTAssertFalse(try KorgStyleWriter.write(s).isReady)
    }

    /// The reader takes the older name inside the style where the table has none. There is no place for a new one then.
    func testABankWithoutRoomForAName() throws {
        for room in [0, 1] {
            var s = try open(bank(room: room))
            XCTAssertEqual(s.name, "Test"); XCTAssertEqual(try written(s).out.changed, [])
            s.name = "New"
            XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["This bank has no room for a new name. Call the style “Test” again."])
        }
        var s = try open(bank(room: 6)); s.name = "Autumn"
        let (o, r) = try written(s)
        XCTAssertEqual(r.name, "Autum"); XCTAssertEqual(o.notes, ["The style is named “Autum” in the bank, which has room for 5 plain letters."])
    }

    func testSoundsAreSharedByTheChordVariations() throws {
        var s = try open(bank())
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].program = 88; s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].expression = 64
        let (o, r) = try written(s)
        for p in [v1, v3] { XCTAssertEqual(r.parts[p]!.tracks[StyleTrack.acc1.rawValue].program, 88); XCTAssertEqual(r.parts[p]!.tracks[StyleTrack.acc1.rawValue].expression, 64) }
        XCTAssertEqual(r.parts[brk]!.tracks[StyleTrack.acc1.rawValue].program, 35)
        XCTAssertEqual(o.changed, ["Variation 1, Acc 1 expression", "Variation 1, Acc 1 sound"]); XCTAssertEqual(o.notes.count, 2, "both also go to chord variation 3")
        s.parts[v3]!.tracks[StyleTrack.acc1.rawValue].program = 89
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["Give Acc 1 the same sound in all chord variations of Variation 1, because a Korg bank has one for the whole section."])
        s.parts[v3]!.tracks[StyleTrack.acc1.rawValue].program = 88
        XCTAssertEqual(try written(s).out.notes, ["The new expression of Acc 1 goes to all chord variations of Variation 1, because a Korg bank has one for the whole section."])
        // What the bank can't take is said, never dropped in silence.
        s.parts[v1]!.tracks[0].volume = 90; s.parts[v1]!.tracks[0].bankLSB = nil
        let n = try written(s).out.notes.joined(separator: "\n")
        XCTAssertTrue(n.contains("Mixer volumes are not saved")); XCTAssertTrue(n.contains("original sound or expression stays on Variation 1, Bass"))
    }

    func testKeyAndChordAloneKeepThePattern() throws {
        let d = bank()
        var s = try open(d)
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].source = SourceChord(root: 2, type: "7")
        let (o, r) = try written(s), old = try KorgStyleTree(Bank.modern()).phrases[2].body, new = try KorgStyleTree(raw(o.bank, 2)).phrases[2].body
        XCTAssertEqual(r.parts[v1]!.tracks[StyleTrack.acc1.rawValue].source?.name, "D 7")
        XCTAssertEqual(new, old.dropLast(2) + [12, 2])
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].source = nil
        let kept = try written(s)
        XCTAssertEqual(kept.style.parts[v1]!.tracks[StyleTrack.acc1.rawValue].source?.name, "Am"); XCTAssertEqual(kept.out.notes.count, 1); XCTAssertEqual(kept.out.changed, [])
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].source = SourceChord(root: 0, type: "7(b9)")
        XCTAssertFalse(try KorgStyleWriter.write(s).isReady)
    }

    /// The keyboard transposes each pattern from its own chord, so two of them can't become one.
    func testPatternsInDifferentChordsStayApart() throws {
        let ph = [(60, 0), (62, 5)].map { Bank.phrase(2, 384, [(0, [1, UInt8($0.0), 0x80 | 70]), (100, [0, UInt8($0.0), 0x80 | 64])], type: 0, key: $0.1) }
        let cv = Bank.stream(768, [Bank.start(0, 0), Bank.stop(384, 0), Bank.start(384, 1)], tail: [2, 2, 3, 2, 3]), e = Bank.element(1, 0x12, old: true, [cv])
        let body = Bank.style("Old", version: 0, present: 1, list: [1, 2], phrases: ph, elements: [e]), d = bank(body)
        var s = try open(d)
        XCTAssertEqual(try raw(written(s).out.bank, 2), body)
        s.bpm = 80
        XCTAssertEqual(try raw(written(s).out.bank, 2), body)
        s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes[0].key = 64
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("different chords"))
    }

    /// Some styles keep percussion as a melodic pattern. It has a chord in the file, but none on screen.
    func testPercussionKeptAsAMelodicPattern() throws {
        let ph = Bank.phrase(2, 768, Bank.note(0, 48, 60, 100), type: 11, key: 5), e = Bank.element(1, 0x12, old: true, [Bank.stream(768, [Bank.start(0, 0)], tail: [1, 2, 1])])
        var s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1], phrases: [ph], elements: [e])))
        s.parts[v1]!.tracks[StyleTrack.perc.rawValue].notes[0].key = 61
        let (o, r) = try written(s)
        XCTAssertNil(r.parts[v1]!.tracks[StyleTrack.perc.rawValue].source)
        XCTAssertEqual(try KorgStyleTree(raw(o.bank, 2)).phrases[0].body.suffix(2), [11, 5])
    }

    func testLengthAndTimeSignature() throws {
        var s = try open(bank())
        s.parts[brk]!.bars = 3; s.parts[brk]!.tracks[StyleTrack.drum.rawValue].notes.append(StyleNote(tick: 2400, length: 20, key: 49, velocity: 100))
        var r = try written(s).style
        XCTAssertEqual(r.parts[brk]!.bars, 3); XCTAssertEqual(keys(r, brk, .drum).map { $0[0] }, [0, 384, 2400], "the pattern does not start over in the new bars")
        s.parts[brk]!.beats = 6; s.parts[brk]!.beatUnit = 8; s.parts[brk]!.bars = 1
        let (o, six) = try written(s)
        r = six
        XCTAssertEqual([r.parts[brk]!.bars, r.parts[brk]!.beats, r.parts[brk]!.beatUnit], [1, 6, 8]); XCTAssertEqual(o.notes, ["1 note past the last bar is left out. Add bars to keep it."])
        // Variation 1 holds a guitar pattern. It keeps its commands and the kind of block it was, and that is said.
        s = try open(bank()); s.parts[v1]!.bars = 4
        let (g, long) = try written(s)
        XCTAssertEqual(keys(long, v1, .acc2), [[1536, 100, 24, 90]]); XCTAssertTrue(long.parts[v1]!.tracks[StyleTrack.acc2.rawValue].isGuitar); XCTAssertTrue(g.notes.contains { $0.hasPrefix("The strumming was moved, cut or repeated") })
        XCTAssertEqual(try KorgStyleTree(raw(g.bank, 2)).phrases.filter { $0.tag == 0x0501_0008 }.map { Array($0.body.suffix(2)) }, [[0, 0]])
        s.parts[v1]!.bars = 21
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("Guitar Mode"), "no guitar pattern of that length was ever seen")
        s.parts[v1]!.bars = 4
        // Without its notes only a length is left.
        s.parts[v1]!.tracks[StyleTrack.acc2.rawValue].notes = []
        XCTAssertEqual(try written(s).style.parts[v1]!.bars, 4)
        s = try open(bank()); s.parts[v3]!.beats = 3
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("same time signature"))
        s = try open(bank()); s.parts[brk]!.bars = 33
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("32 bars"))
    }

    func testNewSectionsAndTracks() throws {
        let d = bank(Bank.modern().replacing(present: 0x7FFF, with: 0x0401))
        var s = try open(d)
        var fill = ChordVariation(bars: 2, beats: 3)
        fill.tracks[StyleTrack.bass.rawValue].notes = [StyleNote(tick: 0, length: 200, key: 40, velocity: 99)]
        fill.tracks[StyleTrack.bass.rawValue].program = 5; fill.tracks[StyleTrack.bass.rawValue].bankMSB = 121; fill.tracks[StyleTrack.bass.rawValue].bankLSB = 3
        s.parts[PartID(.fill, 3)] = fill
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("Choose the key and chord"))
        s.parts[PartID(.fill, 3)]!.tracks[0].source = SourceChord(root: 7, type: "m7")
        s.parts[PartID(.intro, 1)] = ChordVariation()
        XCTAssertEqual(try KorgStyleTree(Bank.modern()).elements[13].variations.map(\.length), [1536, 1536])
        XCTAssertEqual(try KorgStyleTree(raw(written(s).out.bank, 2)).elements[13].variations.map(\.length), [2304, 1152], "the empty chord variation takes the new time signature too")
        let (o, r) = try written(s), f = try XCTUnwrap(r.parts[PartID(.fill, 3)])
        XCTAssertEqual([f.bars, f.beats, f.beatUnit], [2, 3, 4]); XCTAssertEqual(keys(r, PartID(.fill, 3), .bass), [[0, 200, 40, 99]]); XCTAssertEqual(f.tracks[0].source?.name, "Gm7"); XCTAssertEqual(f.tracks[0].bankLSB, 3)
        XCTAssertNil(r.parts[PartID(.intro, 1)], "an empty section is not written")
        XCTAssertTrue(o.changed.contains("Fill 3, chord variation 1 (new)"))
        // Fill 3 is the 14th section, in the list of sections with music and in the one of stored sections.
        let head = try KorgStyleTree(raw(o.bank, 2)).head.body
        XCTAssertEqual(Array(head[8...9]), [0x24, 0x01]); XCTAssertEqual(Array(head.suffix(2)), [0x24, 0x01])

        // A track that joins an existing section takes the chord of its neighbours.
        s = try open(d); s.parts[v1]!.tracks[StyleTrack.acc5.rawValue].notes = [StyleNote(tick: 10, length: 20, key: 60, velocity: 60)]
        XCTAssertEqual(try written(s).style.parts[v1]!.tracks[StyleTrack.acc5.rawValue].source?.name, "Am")
        // Ordinary notes can't take the place of strumming commands.
        s = try open(d); s.parts[v1]!.tracks[StyleTrack.acc2.rawValue].notes = [StyleNote(tick: 10, length: 20, key: 60, velocity: 60)]
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("Guitar Mode"))
        // An old style holds only the sections it came with.
        let cv = Bank.stream(768, [Bank.start(0, 0)], tail: [1, 0, 0]), e = Bank.element(1, 0x12, old: true, [cv])
        s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1], phrases: [Bank.phrase(0, 768, Bank.note(0, 48, 36, 127))], elements: [e])))
        s.parts[brk] = s.parts[v1]
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("no room for Break"))
    }

    /// Korg lists a section only if it plays notes. One with an empty pattern is not listed, so it must be when it gets music.
    func testTheListOfSectionsFollowsTheNotes() throws {
        let intro = PartID(.intro, 1), drum = StyleTrack.drum.rawValue
        let none = Bank.stream(1536, [], tail: [0]), one = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 0, 0])
        let body = Bank.style("New", version: 5, present: 0x7FFF, list: [1, 2], phrases: [Bank.phrase(0, 1536, Bank.note(0, 48, 36, 127)), Bank.phrase(0, 1536, [])],
                              elements: (0..<15).map { Bank.element(1, 0x22, old: false, [[0, 4].contains($0) ? one : none]) })
        func file(_ list: Int) -> Data { bank(body.replacing(present: 0x7FFF, with: list, onlyFirst: true)) }
        func lists(_ s: Style) throws -> [Int] {
            let h = try KorgStyleTree(raw(written(s).out.bank, 2)).head.body, n = Int(h[0]) + 4
            return [n, h.count - 2].map { Int(h[$0]) << 8 | Int(h[$0 + 1]) }
        }
        var s = try open(file(1))
        XCTAssertEqual(s.parts[intro]?.tracks[drum].notes, []); XCTAssertEqual(try lists(s), [1, 0x7FFF])
        s.parts[intro]!.tracks[drum].notes = [StyleNote(tick: 0, length: 20, key: 38, velocity: 90)]
        XCTAssertEqual(try lists(s), [0x11, 0x7FFF])
        s = try open(file(1)); s.parts[intro] = s.parts[v1]
        XCTAssertEqual(try lists(s), [0x11, 0x7FFF], "a copy")
        // Controllers alone are not music.
        s = try open(file(1)); s.parts[intro]!.tracks[drum].controls = [MIDIEvent(0, .channel(status: 0xB9, d1: 11, d2: 90))]
        XCTAssertEqual(try lists(s), [1, 0x7FFF])
        // Without its last note a section leaves the list, but it is still stored.
        s = try open(file(1)); s.parts[v1]!.tracks[drum].notes = []
        XCTAssertEqual(try lists(s), [0, 0x7FFF])
        // An odd list stays as it is where nobody touched the section.
        s = try open(file(0x11)); s.parts[v1]!.tracks[drum].notes[0].velocity = 50
        XCTAssertEqual(try lists(s), [0x11, 0x7FFF])
        // The older list says which sections are stored, so a section without notes stays in it.
        s = try open(small(Bank.phrase(2, 1536, Bank.note(0, 100, 60, 90)))); s.parts[v1]!.tracks[StyleTrack.acc1.rawValue].notes = []
        let o = try written(s)
        XCTAssertEqual(try KorgStyleTree(raw(o.out.bank, 2)).head.body.suffix(2), [0, 1]); XCTAssertEqual(o.style.parts.count, 1)
    }

    /// The end of a bend or a pedal can lie past the new end of a section. It would sound on into whatever plays next.
    func testAShorterSectionLetsGoOfBendAndPedal() throws {
        let acc1 = StyleTrack.acc1.rawValue
        func left(_ events: [(Int, [UInt8])]) throws -> [[Int]] {
            let d = small(Bank.phrase(2, 3072, Bank.note(0, 100, 60, 90) + events), long: 3072)
            var s = try open(d); s.parts[v1]!.bars = 1
            return try written(s).style.parts[v1]!.tracks[acc1].controls.map { if case let .channel(st, a, b) = $0.kind { return [$0.tick, Int(st >> 4), Int(a), Int(b)] }; return [] }
        }
        let bend: [(Int, [UInt8])] = [(200, [6, 127, 0xFF]), (2000, [6, 10, 0xD0]), (2100, [6, 0, 0xC0])], pedal: [(Int, [UInt8])] = [(1535, [3, 64, 0xFF]), (1600, [3, 64, 0x80])]
        XCTAssertEqual(try left(bend), [[200, 14, 127, 127], [1535, 14, 0, 64]])
        XCTAssertEqual(try left(pedal), [[1535, 11, 64, 127], [1535, 11, 64, 0]])
        // One that ends in time, and one that the original never ends, stay as they are.
        XCTAssertEqual(try left([(200, [6, 127, 0xFF]), (300, [6, 0, 0xC0]), (2000, [6, 5, 0xC0])]), [[200, 14, 127, 127], [300, 14, 0, 64]])
        XCTAssertEqual(try left([(200, [3, 64, 0xFF])]), [[200, 11, 64, 127]])
    }

    /// The mixer offers a key and chord on every melodic track, but a drum pattern has no place for one.
    func testSaysWhenADrumPatternTakesNoKeyAndChord() throws {
        let acc1 = StyleTrack.acc1.rawValue, d = small(Bank.phrase(0, 1536, Bank.note(0, 100, 36, 90)), kind: 0)
        var s = try open(d); XCTAssertNil(s.parts[v1]!.tracks[acc1].source)
        s.parts[v1]!.tracks[acc1].source = SourceChord(root: 2, type: "Maj7")
        let said = ["The key and chord chosen here is not saved on Variation 1, chord variation 1, Acc 1. The bank has a drum pattern there, which has no key and chord, so the keyboard does not transpose it."]
        XCTAssertEqual(try written(s).out.notes, said); XCTAssertEqual(try written(s).out.changed, [])
        s.parts[v1]!.tracks[acc1].notes[0].velocity = 50
        XCTAssertEqual(try written(s).out.notes, said)
        s.parts[v1]!.tracks[acc1].source = nil
        XCTAssertEqual(try written(s).out.notes, [])
    }

    /// Notes that look alike can still end differently, and an edited note keeps the end it had.
    func testAnEditKeepsHowEveryNoteEnds() throws {
        let acc1 = StyleTrack.acc1.rawValue
        // Two of 40 ticks that are released differently, one without length and one of a single tick, and one that is edited.
        let ph: [(Int, [UInt8])] = [(0, [1, 60, 0x80 | 70]), (40, [0, 60, 0x80 | 11]), (100, [1, 60, 0x80 | 70]), (140, [0, 60, 0x80 | 22]), (200, [1, 61, 0x80 | 70]), (200, [0, 61, 0x80 | 33]),
                                    (300, [1, 61, 0x80 | 70]), (301, [0, 61, 0x80 | 44]), (400, [1, 65, 0x80 | 70]), (440, [0, 65, 0x80 | 55])]
        func ends(_ change: (inout [StyleNote]) -> Void) throws -> [[Int]] {
            var s = try open(small(Bank.phrase(2, 1536, ph))); change(&s.parts[v1]!.tracks[acc1].notes)
            var budget = KorgSet.Budget(unpacked: 0, events: 1000)
            return try KorgSet.events(KorgStyleTree(raw(written(s).out.bank, 2)).phrases[0].body, &budget).events.filter { $0.kind == 0 }.map { [$0.tick, $0.a, $0.b] }
        }
        let rest = [[40, 60, 11], [140, 60, 22], [200, 61, 33], [301, 61, 44]]
        XCTAssertEqual(try ends { $0[4].velocity = 99 }, rest + [[440, 65, 55]])
        XCTAssertEqual(try ends { $0[4].length = 20 }, rest + [[420, 65, 55]])
        XCTAssertEqual(try ends { $0[4].key = 66 }, rest + [[440, 66, 55]])
        XCTAssertEqual(try ends { $0[4].tick = 500 }, rest + [[540, 65, 55]])
        XCTAssertEqual(try ends { $0[2].length = 5 }, [rest[0], rest[1], [205, 61, 33], rest[3], [440, 65, 55]], "no longer without length")
        XCTAssertEqual(try ends { $0.append(StyleNote(tick: 600, length: 30, key: 70, velocity: 70)) }, rest + [[440, 65, 55], [630, 70, 64]])
    }

    func testDeletingASection() throws {
        var s = try open(bank())
        s.parts[v3] = nil
        let (o, r) = try written(s)
        XCTAssertEqual(r.parts.keys.sorted(), [v1, brk]); XCTAssertEqual(o.changed, ["Variation 1, chord variation 3 (deleted)"])
        s = try open(bank()); s.parts[v1] = nil
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("the Chord Table still gives it chords. Undo that, or give those chords to another one"))
        s = try open(bank()); s.parts[brk] = nil
        XCTAssertFalse(try KorgStyleWriter.write(s).isReady)
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["Break, chord variation 1 was deleted here, but it leaves Break without any music, and this app does not know how a keyboard takes that. Undo that, and delete it on the keyboard instead."])
        // The reason given is the one that holds: here no chord plays the second one.
        let cv = Bank.stream(768, [Bank.start(0, 0)], tail: [1, 0, 0]), e = Bank.element(3, 0x12, old: true, [cv, cv])
        s = try open(bank(Bank.style("Old", version: 0, present: 1, list: [1, 1], phrases: [Bank.phrase(0, 768, Bank.note(0, 48, 36, 127))], elements: [e]))); s.parts[PartID(.variation, 1, 2)] = nil
        XCTAssertEqual(try KorgStyleWriter.write(s).problems, ["Variation 1, chord variation 2 was deleted here, but this style is in an older format, where this app has not seen how one is left out. Undo that, and delete it on the keyboard instead."])
        // Taking out all notes leaves a silent track, which Korg's own files have too.
        s = try open(bank()); s.parts[v1]!.tracks[1].notes = []
        XCTAssertEqual(keys(try written(s).style, v1, .drum), [])
        XCTAssertEqual(try KorgStyleTree(raw(try written(s).out.bank, 2)).elements[0].variations[0].slots.count, 5)
    }

    /// A folder with one style leaves the set's own sounds behind.
    func testSaysWhenAStyleNeedsTheSoundsOfItsSet() throws {
        var s = try open(bank())
        XCTAssertEqual(try written(s).out.notes, [])
        for p in [v1, v3] { s.parts[p]!.tracks[StyleTrack.acc5.rawValue].bankLSB = 64 }
        XCTAssertEqual(try written(s).out.notes, [], "a track that never plays needs no sound")
        for p in [v1, v3] { s.parts[p]!.tracks[StyleTrack.bass.rawValue].bankLSB = 64 }
        let n = try written(s).out.notes
        XCTAssertEqual(n.count, 1); XCTAssertTrue(n[0].contains("not in this folder"))
    }

    func testRefusesAStyleLargerThanAnySeen() throws {
        var s = try open(bank())
        s.parts[brk]!.tracks[1].notes = (0..<1151).flatMap { t in [36, 38, 40].map { StyleNote(tick: t, length: 1, key: $0, velocity: 100) } }
        XCTAssertTrue(try KorgStyleWriter.write(s).problems[0].contains("larger than any Korg style"))
    }

    /// Every bank that is opened passes through here, so a damaged one may be refused but must never stop the app.
    func testDamagedBanksAreRefusedNotFatal() throws {
        var rng = Seeded(), saved = 0, tried = 0
        let whole = [bank(packed: false), bank(packed: false, longNames: false), bank()] + (0...3).map { bank(packed: false, room: $0) }
        for i in 0..<600 {
            var d = whole[i % whole.count]
            for _ in 0...Int.random(in: 0..<3, using: &rng) { d[Int.random(in: 0..<d.count, using: &rng)] = Bool.random(using: &rng) ? UInt8.random(in: 0...255, using: &rng) : [0, 1, 127, 128, 255].randomElement(using: &rng)! }
            if i % 11 == 0 { d = d.prefix(Int.random(in: 0..<d.count, using: &rng)) }
            for n in 0..<2 {
                guard let k = try? KorgStyleSource(bank: d, file: "USER01.STY", index: n), let all = try? KorgSet.readStyles(d), all.indices.contains(n) else { continue }
                var s = all[n].style; s.korg = k; tried += 1
                s.bpm = 80; if i % 2 == 0 { s.name = "New" }; if let p = s.parts.keys.min() { s.parts[p]!.tracks[0].notes = [StyleNote(tick: 0, length: 9, key: 40, velocity: 99)]; s.parts[p]!.tracks[0].program = 3 }
                if let o = try? KorgStyleWriter.write(s), o.isReady { saved += 1; XCTAssertNoThrow(try KorgBank(o.bank)) }
            }
        }
        XCTAssertGreaterThan(tried, 100); XCTAssertGreaterThan(saved, 10)
    }

    func testTravelsWithTheProject() throws {
        let s = try open(bank()), back = try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.korg, s.korg); XCTAssertEqual(try KorgStyleWriter.write(back).bank, try KorgStyleWriter.write(s).bank)
        XCTAssertNil(try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(Style.template())).korg)
    }

    // MARK: What it says

    func testSaysWhichModelSavedTheStyle() throws {
        let cases: [(String?, KeyboardModel?, String)] = [
            ("Z110A STD v3.0.0", .pa4x, "The file says that a Pa4X saved this style last."), ("Z112A STD v1.0.0", .pa1000, "The file says that a Pa1000 saved this style last."), ("Z113A ORT v1.3.0", .pa700, "The file says that a Pa700 saved this style last."),
            ("Z110A STD v2.0.0 // Z110A STD v3.0.0", .pa4x, "The file says that a Pa4X saved this style last."), (nil, nil, "The file does not say which model saved this style."),
            ("Z113A ORT v1.3.0 // Z110A STD v3.0.1", nil, "The file names more than one model (Pa700, Pa4X), and this app can't tell which of them saved this style last."),
            ("Z999A STD v1.0.0", nil, "The file names a model that this app does not know."), ("Z999A STD v1.0.0 // Z110A STD v3.0.1", nil, "The file names more than one model, and this app can't tell which of them saved this style last."),
        ]
        for (text, model, line) in cases {
            let k = try XCTUnwrap(try open(bank(savedBy: text)).korg)
            XCTAssertEqual(k.savedBy, model, text ?? "none"); XCTAssertEqual(KeyboardModel.pa1000.styleBankFacts(k)[0], line)
        }
    }

    func testInstructionsForEveryModel() throws {
        let s = try open(bank()), o = try KorgStyleWriter.write(s)
        for m in KeyboardModel.allCases where m.isPa {
            let t = KorgStyleWriter.sheet(o, for: s, m)
            for part in ["Experimental: not yet tried on a keyboard", "Make a backup first", "Do not load the whole", "does not say which model"] { XCTAssertTrue(t.contains(part), "\(m): \(part)") }
        }
        XCTAssertTrue(KeyboardModel.pa5x.styleBankSteps(file: "USER01.STY")[2].contains("Data Conversion"))
        XCTAssertTrue(KeyboardModel.pa5x.styleBankFact(savedBy: .pa700).contains("only convert data created with a Pa4X"))
        XCTAssertTrue(KeyboardModel.pa600.styleBankFact(savedBy: .pa4x).contains("does not name the Pa4X"))
        XCTAssertFalse(KeyboardModel.pa700.styleBankFact(savedBy: .pa4x).contains("does not name"))
    }

    // MARK: Real banks

    /// The same folder: one note of each style changes its key, and nothing else in its pattern may move.
    func testRealBanksKeepTheOrder() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_BANKS"] else { throw XCTSkip("KORG_BANKS names no folder") }
        var compared = 0, events = 0, moved = 0, guitars = 0, rng = Seeded()
        func list(_ b: [UInt8]) throws -> [[Int]] { var budget = KorgSet.Budget(unpacked: 0, events: KorgSet.maxEvents); return try KorgSet.events(b, &budget).events.map { [$0.tick, $0.kind, $0.a, $0.b] } }
        for u in FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }).filter({ $0.pathExtension.lowercased() == "sty" }).sorted(by: { $0.path < $1.path }) {
            let d = try Data(contentsOf: u)
            for (i, x) in try KorgSet.readStyles(d).enumerated() where !x.style.parts.isEmpty {
                var s = x.style
                s.korg = try KorgStyleSource(bank: d, file: u.lastPathComponent, index: i)
                let was = try KorgStyleTree(raw(KorgStyleWriter.write(s).bank, 2))
                // Tracks with one pattern as long as the section, which can be compared event by event.
                var able: [(e: Int, v: Int, slot: Int)] = []
                for (e, el) in was.elements.enumerated() { for (v, a) in el.variations.enumerated() { for (n, slot) in a.slots.enumerated() where slot.kind != 3 && a.slots.filter({ $0.track == slot.track }).count == 1 && was.phrases[slot.phrase].body.prefix(4) == KorgBank.be32(a.length)[...] && a.events.filter({ $0.meta.count > 1 && $0.meta[1] == n }).map(\.tick) == [0] { able.append((e, v, n)) } } }
                able.removeAll { x in let e = was.elements[x.e]; return s.parts[PartID(e.id.element, e.id.number, e.numbers[x.v])]!.tracks[KorgSet.tracks[e.variations[x.v].slots[x.slot].track].rawValue].notes.isEmpty }
                guard let c = able.randomElement(using: &rng) else { continue }
                let el = was.elements[c.e], slot = el.variations[c.v].slots[c.slot], p = PartID(el.id.element, el.id.number, el.numbers[c.v]), t = KorgSet.tracks[slot.track].rawValue
                guard let n = s.parts[p]!.tracks[t].notes.indices.randomElement(using: &rng) else { continue }
                let note = s.parts[p]!.tracks[t].notes[n], key = (0...127).first { k in !s.parts[p]!.tracks[t].notes.contains { $0.key == k } }!
                s.parts[p]!.tracks[t].notes[n].key = key
                let o = try KorgStyleWriter.write(s); guard o.isReady else { continue }
                if o.notes.contains(where: { $0.contains("Guitar Mode") }) { guitars += 1 }
                let now = try KorgStyleTree(raw(o.bank, 2)), v = now.elements[c.e].variations[c.v]
                // The key that changed is left out on both sides. An end at the very end of the pattern comes one tick earlier.
                let k = [note.key, key], last = v.length - 1
                func others(_ b: [UInt8]) throws -> [[Int]] { try list(b).filter { !([0, 1, 12, 13].contains($0[1]) && k.contains($0[2])) }.map { [$0[1] % 12 == 0 ? min($0[0], last) : $0[0], $0[1], $0[2], $0[1] % 12 == 0 ? 0 : $0[3]] } }
                let (a, b) = (try others(was.phrases[slot.phrase].body), try others(now.phrases[v.slots.first { $0.track == slot.track }!.phrase].body))
                compared += 1; events += a.count
                if a != b { moved += 1; if moved < 6 { let at = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? 0; print("MOVED", u.lastPathComponent, i, p.marker, t, a.count, b.count, a[max(0, at - 2)...].prefix(8), b[max(0, at - 2)...].prefix(8)) } }
            }
        }
        print("REAL ORDER compared \(compared) events \(events) moved \(moved) guitar notes \(guitars)")
        XCTAssertGreaterThan(compared, 0); XCTAssertEqual(moved, 0)
    }

    /// One velocity of a doubled hit changes in each style that has one, and every note keeps its length and velocity.
    func testRealBanksKeepDoubledHits() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_BANKS"] else { throw XCTSkip("KORG_BANKS names no folder") }
        var styles = 0, doubled = 0, tried = 0, refused = 0, differ = 0, said = 0, rng = Seeded()
        for u in FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)!.compactMap({ $0 as? URL }).filter({ $0.pathExtension.lowercased() == "sty" }).sorted(by: { $0.path < $1.path }) {
            let d = try Data(contentsOf: u)
            for (i, x) in try KorgSet.readStyles(d).enumerated() where !x.style.parts.isEmpty {
                var s = x.style; styles += 1
                s.korg = try KorgStyleSource(bank: d, file: u.lastPathComponent, index: i)
                var hits: [(p: PartID, t: Int, n: Int)] = [], others: [(p: PartID, t: Int, n: Int)] = []
                for p in s.parts.keys.sorted() { for t in 0..<8 where !s.parts[p]!.tracks[t].isGuitar {
                    let notes = s.parts[p]!.tracks[t].notes, twins = Dictionary(grouping: notes.indices) { [notes[$0].tick, notes[$0].key, notes[$0].isNoise ? 1 : 0] }.values.filter { g in Set(g.map { notes[$0].length }).count > 1 }
                    hits += twins.flatMap { $0 }.sorted().map { (p, t, $0) }
                    others += notes.indices.map { (p, t, $0) }
                } }
                if !hits.isEmpty { doubled += 1 }
                for list in [hits, others] {
                    guard let h = list.randomElement(using: &rng) else { continue }
                    var c = s; c.parts[h.p]!.tracks[h.t].notes[h.n].velocity = c.parts[h.p]!.tracks[h.t].notes[h.n].velocity % 127 + 1
                    let o = try KorgStyleWriter.write(c)
                    guard o.isReady else { refused += 1; continue }
                    tried += 1
                    let r = try KorgSet.readStyles(o.bank)[0].style, t = StyleTrack(rawValue: h.t)!
                    if keys(r, h.p, t) != keys(c, h.p, t) {
                        differ += 1; if o.notes.contains(where: { $0.contains("another note of the same key") }) { said += 1 }
                        if differ < 6 { let a = keys(c, h.p, t), b = keys(r, h.p, t); print("DIFFERS", u.lastPathComponent, i, h.p.marker, t.title, "lost", a.filter { !b.contains($0) }.prefix(4), "gained", b.filter { !a.contains($0) }.prefix(4)) }
                    }
                }
            }
        }
        print("DOUBLED styles \(styles) with doubled hits \(doubled) edits \(tried) refused \(refused) differ \(differ) of which said \(said)")
        XCTAssertGreaterThan(styles, 0); XCTAssertEqual(differ, 0)
    }

    /// `KORG_BANKS=<folder>` runs every style there, untouched and with random edits. No bank is kept with the tests.
    /// `KORG_BANKS_OUT=<folder>` also writes the results, for another program to read.
    func testRealBanks() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_BANKS"] else { throw XCTSkip("KORG_BANKS names no folder") }
        let dest = ProcessInfo.processInfo.environment["KORG_BANKS_OUT"].map { URL(fileURLWithPath: $0) }
        var files = 0, styles = 0, damaged = 0, edits = 0, refused: [String: Int] = [:], smaller = 0, was = 0, rng = Seeded()
        let all = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == "sty" }.sorted { $0.path < $1.path }
        for u in all {
            let d = try Data(contentsOf: u), b = try KorgBank(d)
            XCTAssertEqual(b.data(), d); files += 1
            let own = b.entries.filter { $0.kind == 2 }
            for (i, x) in try KorgSet.readStyles(d).enumerated() {
                var s = x.style
                s.korg = try KorgStyleSource(bank: d, file: u.lastPathComponent, index: i)
                if s.parts.isEmpty { damaged += 1; XCTAssertThrowsError(try KorgStyleWriter.write(s)); continue }
                let label = "\(u.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent) \(u.lastPathComponent) \(i) \(s.name)"
                guard let plain = try? KorgStyleWriter.write(s), let one = try? KorgBank(plain.bank) else { XCTFail("untouched: " + label); continue }
                XCTAssertEqual(plain.changed + plain.notes.filter { !$0.contains("loaded from the original set") } + plain.problems, [], label)
                let e = try XCTUnwrap(one.entries.first { $0.kind == 2 }), set = try XCTUnwrap(b.entries.first { $0.kind == 7 && $0.slot == own[i].slot }), t = try XCTUnwrap(one.entries.first { $0.kind == 7 })
                XCTAssertTrue(e.toc == own[i].toc && e.body == own[i].body && t.toc == set.toc && t.body == set.body, label)
                XCTAssertEqual("STYLE/" + u.lastPathComponent, plain.path)
                // The packed form is our own, so compare what comes out of it.
                let bytes = try raw(plain.bank, 2), packed = KorgBank.pack(bytes)
                XCTAssertEqual(try KorgSet.unpack(packed, limit: 1 << 21), bytes, label)
                smaller += packed.count; was += e.body.count; styles += 1
                for round in 0..<7 {
                    var c = s
                    let parts = c.parts.keys.sorted().filter { !c.parts[$0]!.isEmpty }
                    guard let p = parts.randomElement(using: &rng), let k = c.parts[p]!.tracks.indices.filter({ !c.parts[p]!.tracks[$0].notes.isEmpty }).randomElement(using: &rng) else { continue }
                    let end = c.parts[p]!.length(384)
                    var touched: Set<PartID> = [PartID(p.element, p.number)]
                    if round == 1 { c.bpm = Double(Int.random(in: 30...250, using: &rng)) }
                    if round == 2 { c.parts[p]!.tracks[k].program = Int.random(in: 0...127, using: &rng); c.name = "Edited" }
                    if round == 3 { c.parts[p]!.bars += Bool.random(using: &rng) || c.parts[p]!.bars == 1 ? 1 : -1 }
                    if round == 4 { c.parts[p]!.tracks[k].notes = []; c.parts[p]!.tracks[k].controls = [] }
                    if round == 5, let free = c.parts[p]!.tracks.indices.first(where: { c.parts[p]!.tracks[$0].notes.isEmpty }) { c.parts[p]!.tracks[free].notes = [StyleNote(tick: 0, length: end / 2, key: 60, velocity: 90)] }
                    if round == 6 {
                        // A copy in a place that was empty, with the sounds that place will share.
                        guard let q = KorgSet.elements.flatMap { e in (1...e.element.chordVariations).map { PartID(e.element, e.number, $0) } }.shuffled(using: &rng).first(where: { q in c.parts[q] == nil && !c.parts.keys.contains { $0.element == q.element && $0.number == q.number } }) else { continue }
                        c.parts[q] = c.parts[p]; touched = [PartID(q.element, q.number)]
                    }
                    for _ in 0..<(round < 4 ? 4 : 0) {
                        let n = Int.random(in: 0..<c.parts[p]!.tracks[k].notes.count, using: &rng)
                        c.parts[p]!.tracks[k].notes[n].key = Int.random(in: 0...127, using: &rng)
                        c.parts[p]!.tracks[k].notes.append(StyleNote(tick: Int.random(in: 0..<end, using: &rng), length: Int.random(in: 1...800, using: &rng), key: Int.random(in: 0...127, using: &rng), velocity: Int.random(in: 1...127, using: &rng)))
                    }
                    var o = KorgStyleWriter.Output()
                    do { o = try KorgStyleWriter.write(c) } catch { XCTFail("\(label) \(p.marker) \(k): \(error)"); continue }
                    if !o.isReady { for q in o.problems { refused[q, default: 0] += 1 }; continue }
                    edits += 1
                    // Only the phrase, the list that names it and, for a new sound, one block of the section may differ.
                    let (a, z) = (try KorgStyleTree(bytes), try KorgStyleTree(raw(o.bank, 2)))
                    // The header changes only where a section got its first note or lost its last one.
                    let now = try KorgSet.readStyles(o.bank)[0].style, place = try XCTUnwrap(touched.first), bit = try XCTUnwrap(KorgSet.elements.firstIndex(of: place)), at = Int(a.head.body[0]) + 4 + (bit > 7 ? 0 : 1)
                    func plays(_ s: Style) -> Bool { s.parts.contains { p, v in p.element == place.element && p.number == place.number && v.tracks.contains { !$0.notes.isEmpty } } }
                    var head = a.head.body
                    if a.version == 5, plays(s) != plays(now) { head[at] ^= 1 << UInt8(bit & 7); XCTAssertEqual(head[at] >> UInt8(bit & 7) & 1 == 1, plays(now), label) }
                    XCTAssertEqual(head, z.head.body, label)
                    for (g, h) in zip(a.elements, z.elements) {
                        if round > 2, touched.contains(g.id) { continue }
                        XCTAssertEqual(g.blocks[0].body, h.blocks[0].body, label)
                        if round < 2 || g.id != PartID(p.element, p.number) { XCTAssertEqual(g.blocks[1].body, h.blocks[1].body, label) }
                        for (n, (v, w)) in zip(g.variations, h.variations).enumerated() {
                            XCTAssertEqual(v.length, w.length)
                            let same = g.id == PartID(p.element, p.number) && g.numbers[n] == p.cv, track = KorgSet.tracks.firstIndex { $0.rawValue == k }
                            let (q, r) = (v.slots.filter { !same || $0.track != track }, w.slots.filter { !same || $0.track != track })
                            XCTAssertEqual(q.map { a.phrases[$0.phrase].body }, r.map { z.phrases[$0.phrase].body }, label)
                        }
                    }
                    XCTAssertEqual(zip(try raw(o.bank, 7), try raw(plain.bank, 7)).filter { $0 != $1 }.count, round == 1 && c.bpm != s.bpm ? 1 : 0, label)
                    if let dest {
                        let f = dest.appendingPathComponent("\(u.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent)-\(u.deletingPathExtension().lastPathComponent)-\(i)-\(round).STY")
                        try o.bank.write(to: f)
                        // One line for each note, sorted, to be compared with what the other program finds.
                        let x = try KorgSet.readStyles(o.bank)[0].style
                        let lines = x.parts.keys.sorted().flatMap { p in StyleTrack.allCases.flatMap { t in x.parts[p]!.tracks[t.rawValue].notes.map { "\(p.marker) \(t.title) \($0.tick) \($0.length) \($0.key) \($0.velocity) \($0.isNoise ? 1 : 0)" } } }.sorted()
                        try Data((["\(x.name)|\(Int(x.bpm))"] + lines).joined(separator: "\n").utf8).write(to: f.deletingPathExtension().appendingPathExtension("txt"))
                    }
                }
            }
        }
        print("REAL BANKS files \(files) styles \(styles) damaged \(damaged) edits \(edits) refused \(refused) packed \(smaller) was \(was)")
        XCTAssertGreaterThan(styles, 0)
    }
}

/// Random numbers that are the same on every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64 = 2026
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
        return z ^ z >> 31
    }
}

private extension Array where Element == UInt8 {
    /// Changes the lists of sections with music in the header of `Bank.modern`.
    func replacing(present: Int, with v: Int, onlyFirst: Bool = false) -> [UInt8] {
        var out = self
        for i in 0..<48 where Int(out[i]) << 8 | Int(out[i + 1]) == present { out[i] = UInt8(v >> 8); out[i + 1] = UInt8(v & 255); if onlyFirst { break } }
        return out
    }
}
