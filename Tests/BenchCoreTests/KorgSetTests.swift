import XCTest
@testable import BenchCore

/// Builds small Korg style banks from scratch, so no keyboard data is needed.
enum Bank {
    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    static func be32(_ v: Int) -> [UInt8] { be16(v >> 16 & 0xFFFF) + be16(v & 0xFFFF) }
    static func chunk(_ tag: Int, _ body: [UInt8]) -> [UInt8] { be32(tag) + be32(body.count) + body }
    static func padded(_ s: String, _ n: Int) -> [UInt8] { Array((Array(s.utf8) + [UInt8](repeating: 0, count: n)).prefix(n)) }

    /// Greedy LZ77 that uses every kind of token the format has.
    static func pack(_ raw: [UInt8], magic: String = "OC31") -> [UInt8] {
        var out = Array(magic.utf8) + be32(raw.count).reversed(), table: [Int: Int] = [:], i = 0, start = 0
        func literals(_ end: Int) {
            while start < end {
                let n = min(end - start, 65535)
                if (4...17).contains(n) { out.append(UInt8(n - 2)) } else if (18...273).contains(n) { out += [0, UInt8(n - 18)] } else { out += [1] + be16(n) }
                out += raw[start..<(start + n)]; start += n
            }
        }
        while i + 3 <= raw.count {
            let key = Int(raw[i]) << 16 | Int(raw[i + 1]) << 8 | Int(raw[i + 2]), from = table[key]
            table[key] = i
            guard let from, i - from <= 49151 else { i += 1; continue }
            var n = 3
            while i + n < raw.count, n < 65535, raw[from + n] == raw[i + n] { n += 1 }
            let d = i - from
            if d <= 2048, n <= 8 {
                literals(i)
                out += [UInt8((n - 1) << 5 | (d - 1) >> 6), UInt8((d - 1) & 63) << 2]
            } else if n >= 4 {
                literals(i)
                let far = d > 16384, x = far ? d - 16385 : d - 1
                let op = far ? 0x10 | (x >> 14) << 3 : 0x20, short = far ? 7 : 31, base = far ? 10 : 34
                if n - 2 <= short { out.append(UInt8(op | (n - 2))) } else if n >= base, n - base < 256 { out += [UInt8(op), UInt8(n - base)] } else { out += [UInt8(op | 1)] + be16(n) }
                out += [UInt8(x >> 6 & 255), UInt8(x & 63) << 2]
            } else { i += 1; continue }
            i += n; start = i
        }
        literals(raw.count)
        return out + [1, 0, 0, raw.reduce(0, ^)]
    }

    struct Item { var name: String, kind: Int, slot: Int, body: [UInt8]; var tag: Int?; var room = 28; var savedBy: String? }

    static func file(_ items: [Item], packed: Bool = true, longNames: Bool = true) -> Data {
        var toc: [UInt8] = [], bodies: [UInt8] = [], places: [Int] = []
        for i in items {
            let id = [UInt8(i.kind), 0x11, UInt8(i.slot)]
            if longNames {
                let r = be16(i.savedBy == nil ? 3 : 4) + be16(2) + be16(i.room) + padded(String(i.name.prefix(max(0, i.room - 1))), i.room) + be16(0) + be16(3) + id + be16(1) + be16(2) + [0, 0]
                    + (i.savedBy.map { be16(6) + be16($0.utf8.count) + Array($0.utf8) } ?? [])
                toc += be16(r.count + 4) + r + KorgBank.checksum(be16(r.count + 4) + r)
            } else { toc += padded(i.name, 18) + id + [0, 0, 0] }
            places.append(bodies.count)
            bodies += chunk((i.tag ?? (i.kind == 2 ? 0x0600_0010 : 0x0901_0010)) | (packed ? 0x20 : 0), packed ? pack(i.body) : i.body)
        }
        // The index at the end gives the place of the table and of every block, counted from the start of the file.
        let first = 36 + toc.count, index = Array("KBEG".utf8) + be32(28) + places.flatMap { be32(first + $0) } + Array("KEND".utf8) + be32(places.count + 1)
        let inner = chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0])
            + chunk(longNames ? 0x0501_0018 : 0x0500_0018, toc) + bodies + chunk(0xFE00_0018, index)
        return Data(chunk(0x0100_0114, inner))
    }

    static func delta(_ v: Int) -> [UInt8] {
        var out: [UInt8] = [], x = v
        while x > 0 { out.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }
        return out
    }
    /// An event stream: (tick, bytes) pairs, closed at `length`.
    static func stream(_ length: Int, _ events: [(Int, [UInt8])], tail: [UInt8]) -> [UInt8] {
        var e: [UInt8] = [], last = 0
        for (t, b) in events + [(length, [9, 0x2F, 0, 0])] { e += delta(t - last) + b; last = t }
        return be32(length) + be32(e.count) + e + tail
    }
    static func note(_ t: Int, _ n: Int, _ key: UInt8, _ vel: UInt8) -> [(Int, [UInt8])] { [(t, [1, key, vel | 128]), (t + n, [0, key, 0xC0])] }

    /// A phrase: kind 0 drum, 1 bass, 2 accompaniment, 3 guitar.
    static func phrase(_ kind: Int, _ length: Int, _ events: [(Int, [UInt8])], type: UInt8 = 0, key: UInt8 = 0) -> [UInt8] {
        chunk((kind == 3 ? 0x0501_0008 : (kind + 2) << 24 | 8), stream(length, events, tail: kind == 0 ? [] : [type, key]))
    }
    static func start(_ t: Int, _ i: Int) -> (Int, [UInt8]) { (t, [9, 0x7E, 0, 4, 3, UInt8(i), 0, 0]) }
    static func stop(_ t: Int, _ i: Int) -> (Int, [UInt8]) { (t, [9, 0x7E, 0, 2, 4, UInt8(i)]) }

    /// The usual per-track settings: four unknown lists around NTT, which is Parallel/Fifth.
    static let usual = [UInt8](repeating: 0, count: 24) + [UInt8](repeating: 1, count: 8) + [UInt8](repeating: 4, count: 8)
    static func element(_ mask: UInt8, _ sig: UInt8, old: Bool, table: [UInt8] = [UInt8](repeating: 0, count: 24), lists: [UInt8] = usual,
                        ranges: [Int: UInt8] = [:], _ cvs: [[UInt8]]) -> [UInt8] {
        var sounds: [UInt8] = []
        for t in 0..<8 { sounds += [UInt8(100 + t), t < 2 ? 120 : 121, UInt8(t), UInt8(32 + t), 0x15, 0x6C] }
        for (at, v) in ranges { sounds[at] = v }
        let setup = old ? chunk(0x0100_0008, [mask, 1, sig, 22] + table.prefix(22))
            : chunk(0x0101_0308, [mask, sig, 24] + table + [UInt8](repeating: 0, count: 17))
        return chunk(0x0300_0000, setup + chunk(0x0200_0308, sounds + lists) + cvs.flatMap { chunk(0x0300_0008, $0) })
    }
    static func style(_ name: String, version: Int, present: Int, list: [Int], phrases: [[UInt8]], elements: [[UInt8]]) -> [UInt8] {
        let head = [UInt8(name.utf8.count)] + Array(name.utf8) + [0xAA, 0xA0, 0xF8] + be16(present)
            + (version < 5 ? [] : [1, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0] + be16(present))
        let pool = chunk(0x0100_0008, be16(phrases.count) + be16(list.count) + list.flatMap(be16)) + phrases.flatMap { $0 }
        return chunk(0x0100_0000 | version << 16, chunk(0x0100_0308, head) + chunk(0x0200_0000, pool) + elements.flatMap { $0 })
    }
    static func settings(_ layout: Int, bpm: UInt8) -> [UInt8] {
        switch layout {
        case 0: return chunk(0x0001_0008, [UInt8](repeating: 0, count: 17) + [bpm] + [UInt8](repeating: 0, count: 20))
        case 1: return chunk(0, chunk(0x0100_0000, chunk(0x0400_0108, [0, 0, 0, 15, 0x11, 0, 1, bpm, 0, 0])))
        default: return chunk(0, chunk(0x0100_0000, chunk(0x0402_0008, [0, 0, 0, 15, 0, 2, 0, 0] + Array("User\0ROOT\0".utf8) + be32(3) + Array("ALL".utf8) + [0, bpm, 0, 0])))
        }
    }

    /// Fifteen elements. Variation 1 has CV1 and CV3 of two 4/4 bars; Break has one 3/4 bar; the rest are empty.
    static func modern(_ name: String = "Test") -> [UInt8] {
        let drum = phrase(0, 1536, note(0, 48, 36, 127) + note(384, 48, 40, 100) + note(1440, 96, 42, 60))
        let bass = phrase(1, 3072, [(0, [0x41, 8, 33, 0x80 | 90]), (300, [0, 33, 0xC0]), (384, [3, 11, 0x80 | 80]), (400, [6, 0, 0xC0]), (500, [5, 0x80 | 33])], type: 7, key: 9)
        let acc = phrase(2, 1536, [(0, [1, 57, 128 | 70]), (400, [0x0D, 57, 0xE0]), (450, [0x0C, 57, 0xC0]), (1536, [0, 57, 0xC0])], type: 7, key: 9)
        let guitar = phrase(3, 3072, note(0, 100, 24, 90))
        let cv1 = stream(3072, [start(0, 0), start(0, 1), start(0, 2), stop(1536, 2), start(1536, 3), start(0 + 1536, 4)], tail: [5, 0, 0, 1, 2, 2, 3, 2, 3, 3, 4])
        let cv3 = stream(3072, [start(0, 0), (0, [9, 0x7E, 0, 4, 2, 90, 0, 0]), stop(2000, 0)], tail: [1, 0, 5])
        let none = stream(1536, [], tail: [0])
        let brk = stream(1152, [start(0, 0)], tail: [1, 0, 0])
        let elements = (0..<15).map { i -> [UInt8] in
            if i == 0 { return element(0b101, 0x22, old: false, [cv1, cv3]) }
            if i == 10 { return element(1, 0x1A, old: false, [brk]) }
            return element(3, 0x22, old: false, [none, none])
        }
        return style(name, version: 5, present: 0x7FFF, list: [1, 2, 3, 3, 4, 1, 1], phrases: [drum, bass, acc, guitar], elements: elements)
    }
}

extension Style {
    /// Everything the checklist says, with every place.
    var checkText: String { checks.map { c in "\(c.title). \(c.advice)\n" + c.lines(of: c.places).joined(separator: "\n") }.joined(separator: "\n") }
}

final class KorgSetTests: XCTestCase {
    func testCompressionRoundTrip() throws {
        var seed: UInt64 = 7
        func random() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        var samples: [[UInt8]] = [[], [1], Array("abcabcabcabcabcabcabc".utf8), [UInt8](repeating: 9, count: 100_000)]
        samples.append((0..<3000).map { _ in UInt8(random() & 255) })
        // Repeats at short, medium and long distances, up to the 48 KB window.
        let block = (0..<700).map { _ in UInt8(random() & 255) }
        for gap in [0, 1500, 9000, 17000, 33000, 45000] { samples.append(block + (0..<gap).map { _ in UInt8(random() & 255) } + block) }
        for n in 3...40 { samples.append(Array(block[0..<n]) + (0..<20000).map { _ in UInt8(random() & 255) } + Array(block[0..<n])) }
        for s in samples {
            XCTAssertEqual(try KorgSet.unpack(Bank.pack(s), limit: 1 << 20), s)
            XCTAssertEqual(try KorgSet.unpack(Bank.pack(s, magic: "OC32"), limit: 1 << 20), s)
        }
    }

    func testCompressionRejectsDamageAndBombs() {
        let raw = Array("the quick brown fox, the quick brown fox".utf8)
        var bad = Bank.pack(raw); bad[bad.count - 1] ^= 1
        XCTAssertThrowsError(try KorgSet.unpack(bad, limit: 1000))
        XCTAssertThrowsError(try KorgSet.unpack(Bank.pack(raw), limit: raw.count - 1))
        // A copy from before the start of the output.
        XCTAssertThrowsError(try KorgSet.unpack(Array("OC31".utf8) + [3, 0, 0, 0, 0x40, 0, 1, 0, 0, 0], limit: 1000))
        // A stated size of 4 GB must be refused before anything is allocated.
        XCTAssertThrowsError(try KorgSet.unpack(Array("OC31".utf8) + [255, 255, 255, 255, 1, 0, 0, 0], limit: KorgSet.maxUnpackedChunk))
    }

    func testReadsAStyle() throws {
        for packed in [true, false] {
            for longNames in [true, false] {
                let d = Bank.file([.init(name: "Slow Waltz", kind: 2, slot: 4, body: Bank.modern()), .init(name: "", kind: 7, slot: 4, body: Bank.settings(2, bpm: 97))],
                                  packed: packed, longNames: longNames)
                XCTAssertEqual(try KorgSet.styleNames(d), ["Slow Waltz"])
                let all = try KorgSet.readStyles(d), s = all[0].style
                XCTAssertEqual(all.count, 1)
                XCTAssertEqual(s.name, "Slow Waltz"); XCTAssertEqual(s.bpm, 97); XCTAssertEqual(s.ppq, 384)
                XCTAssertEqual(s.parts.keys.sorted(), [PartID(.variation, 1), PartID(.variation, 1, 3), PartID(.breakdown, 1)])

                let v = s.parts[PartID(.variation, 1)]!
                XCTAssertEqual([v.bars, v.beats, v.beatUnit], [2, 4, 4])
                let drum = v.tracks[StyleTrack.drum.rawValue], bass = v.tracks[StyleTrack.bass.rawValue], acc = v.tracks[StyleTrack.acc1.rawValue]
                // The one-bar drum phrase repeats to fill two bars.
                XCTAssertEqual(drum.notes.map(\.tick), [0, 384, 1440, 1536, 1920, 2976])
                XCTAssertEqual(drum.notes.map(\.key), [36, 40, 42, 36, 40, 42]); XCTAssertEqual(drum.notes[0].velocity, 127)
                XCTAssertEqual([drum.expression, drum.bankMSB, drum.bankLSB, drum.program], [100, 120, 0, 32])
                XCTAssertEqual([bass.expression, bass.bankMSB, bass.bankLSB, bass.program], [102, 121, 2, 34])
                XCTAssertEqual(bass.notes.map(\.length), [300]); XCTAssertEqual(bass.notes.map(\.velocity), [90])
                XCTAssertEqual(bass.controls, [MIDIEvent(384, .channel(status: 0xB8, d1: 11, d2: 80)), MIDIEvent(400, .channel(status: 0xE8, d1: 0, d2: 64)),
                                               MIDIEvent(500, .channel(status: 0xD8, d1: 33, d2: 0))])
                // The noise lies on the note's own key and ends first, but must not cut the note short.
                XCTAssertEqual(acc.notes.map(\.tick), [0, 400, 1536, 1936]); XCTAssertEqual(acc.notes.map(\.length), [1536, 50, 1536, 50])
                XCTAssertEqual(acc.notes.map(\.isNoise), [false, true, false, true]); XCTAssertEqual(acc.notes.map(\.key), [57, 57, 57, 57])
                // The strumming command is kept as what it is.
                let guitar = v.tracks[StyleTrack.acc2.rawValue]
                XCTAssertEqual(guitar.notes.map(\.key), [24]); XCTAssertEqual(guitar.notes.map(\.tick), [1536]); XCTAssertTrue(guitar.isGuitar); XCTAssertFalse(acc.isGuitar)
                // Every pitched track carries the key and chord it was recorded in. Drums have none.
                XCTAssertEqual(bass.source, SourceChord(root: 9, type: "m")); XCTAssertEqual(acc.source?.name, "Am")
                XCTAssertNil(drum.source); XCTAssertEqual(guitar.source?.name, "C")
                XCTAssertNil(s.parts[PartID(.variation, 1, 3)]!.tracks[StyleTrack.acc3.rawValue].source)

                // CV3 stops its drum phrase early, in the second repeat.
                XCTAssertEqual(s.parts[PartID(.variation, 1, 3)]!.tracks[StyleTrack.acc3.rawValue].notes.map(\.tick), [0, 384, 1440, 1536, 1920])
                XCTAssertEqual(s.parts[PartID(.variation, 1, 3)]!.tracks[StyleTrack.acc3.rawValue].notes.last?.length, 48)
                let b = s.parts[PartID(.breakdown, 1)]!
                XCTAssertEqual([b.bars, b.beats, b.beatUnit], [1, 3, 4]); XCTAssertEqual(b.tracks[StyleTrack.drum.rawValue].notes.map(\.tick), [0, 384])

                XCTAssertEqual(s.checks.first?.kind, .guitar, "The silent tracks matter most"); XCTAssertEqual(all[0].notes, [])
                XCTAssertEqual(Style.summary(s.checks), "1 of 8 tracks is a guitar track, silent here. 2 things to set on the keyboard.")
                let notes = s.checkText
                for part in ["Key/Chord: mostly Am.", "Strumming on Acc 2.", "Variation 1, chord variation 1: Acc 2\n", "Chord variations that never play. The original Chord Table seems never to choose them.\nVariation 1, chord variation 3\n",
                             "Track Type Drum: Acc 3.", "2 RX noises. Such as string squeaks. Kept", "The changes are left out.\nVariation 1, chord variation 3\n", "Bass, Acc 1: Am; Acc 2: C"] {
                    XCTAssertTrue((notes + "\n").contains(part), "\(part) missing from:\n\(notes)")
                }
                XCTAssertNil(notes.range(of: "[vifeb][0-9r]cv[0-9]", options: .regularExpression), "No file codes on screen")
            }
        }
    }

    func testOlderStyleListsItsElements() throws {
        let drum = Bank.phrase(0, 768, Bank.note(0, 48, 36, 127))
        let cv = Bank.stream(768, [Bank.start(0, 0)], tail: [1, 0, 1])
        let e = Bank.element(1, 0x12, old: true, [cv])
        for (layout, bpm) in [(0, 141), (1, 88)] {
            // Bits 0, 6 and 12 are Variation 1, Fill 1 and Ending 3.
            let body = Bank.style("Old", version: 0, present: 1 | 1 << 6 | 1 << 12, list: [1, 1, 1], phrases: [drum], elements: [e, e, e])
            let r = try KorgSet.readStyles(Bank.file([.init(name: "", kind: 2, slot: 0, body: body), .init(name: "", kind: 7, slot: 0, body: Bank.settings(layout, bpm: UInt8(bpm)))]))
            XCTAssertEqual(r[0].style.name, "Old"); XCTAssertEqual(r[0].style.bpm, Double(bpm)); XCTAssertEqual(r[0].notes, [])
            XCTAssertEqual(r[0].style.parts.keys.sorted(), [PartID(.variation, 1), PartID(.fill, 1), PartID(.ending, 3)])
            let v = r[0].style.parts[PartID(.ending, 3)]!
            XCTAssertEqual([v.bars, v.beats, v.beatUnit], [1, 2, 4]); XCTAssertEqual(v.tracks[StyleTrack.perc.rawValue].notes.map(\.key), [36])
        }
    }

    func testOneDamagedStyleDoesNotHideTheOthers() throws {
        let r = try KorgSet.readStyles(Bank.file([.init(name: "Broken", kind: 2, slot: 0, body: Array(Bank.modern().dropLast(9))), .init(name: "Fine", kind: 2, slot: 1, body: Bank.modern()),
                                                  .init(name: "", kind: 7, slot: 0, body: Bank.settings(1, bpm: 98))]))
        XCTAssertEqual(r[0].style.bpm, 98, "The tempo is stored apart, so it survives")
        XCTAssertEqual(r.map(\.style.name), ["Broken", "Fine"])
        XCTAssertTrue(r[0].style.parts.isEmpty); XCTAssertEqual(r[0].notes.count, 1); XCTAssertEqual(r[1].style.parts.count, 3)
        XCTAssertEqual(r[1].style.tempoUnknown, true)
    }

    func testRejectsForeignAndEmptyFiles() {
        for d in [Data(), Data([1, 0, 1]), Data("MThd is not a Korg file".utf8), Bank.file([]), Bank.file([.init(name: "x", kind: 7, slot: 0, body: Bank.settings(1, bpm: 100))])] {
            XCTAssertThrowsError(try KorgSet.readStyles(d)) { XCTAssertTrue($0 is FormatError) }
        }
    }

    /// Repeating a one-tick phrase through the longest allowed part must stop at the limit, not fill the memory.
    func testRepeatsAreLimited() {
        let dense = Bank.phrase(0, 1, (0..<200).flatMap { Bank.note(0, 1, UInt8($0 % 128), 100) }.sorted { $0.0 < $1.0 })
        let cv = Bank.stream(KorgSet.maxLength, [Bank.start(0, 0)], tail: [1, 0, 0])
        let body = Bank.style("Big", version: 0, present: 1, list: [1], phrases: [dense], elements: [Bank.element(1, 0x22, old: true, [cv])])
        XCTAssertThrowsError(try KorgSet.readStyles(Bank.file([.init(name: "Big", kind: 2, slot: 0, body: body)]))) {
            XCTAssertEqual($0 as? FormatError, FormatError("The style is too large."))
        }
    }

    /// The Chord Table, NTT and key ranges. A MIDI file cannot carry them, so they become labels and notes.
    func testSettingsToRepeatOnTheKeyboard() throws {
        func read(_ e: [UInt8], type: UInt8 = 2) throws -> (style: Style, notes: String) {
            let bass = Bank.phrase(1, 1536, Bank.note(0, 48, 41, 100), type: type, key: 5)
            let body = Bank.style("Set", version: 0, present: 1, list: [1, 1], phrases: [bass], elements: [e])
            let r = try KorgSet.readStyles(Bank.file([.init(name: "Set", kind: 2, slot: 0, body: body), .init(name: "", kind: 7, slot: 0, body: Bank.settings(1, bpm: 100))]))[0]
            return (r.style, (r.notes + [r.style.checkText]).joined(separator: "\n"))
        }
        func sounds(_ changes: [Int: UInt8]) -> [UInt8] { var l = Bank.usual; for (i, v) in changes { l[i] = v }; return l }
        let cv = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 1, 2]), one = PartID(.variation, 1), two = PartID(.variation, 1, 2)
        // The usual Korg split: the second variation plays minor and diminished chords.
        let minor: [UInt8] = (0..<24).map { (7...11).contains($0) || [15, 16, 23].contains($0) ? 1 : 0 }

        var r = try read(Bank.element(3, 0x22, old: true, table: minor, [cv, cv]))
        XCTAssertEqual(r.style.parts[two]!.chords, ["m", "m6", "m7", "m7b5", "mM7", "dim", "dimM7"], "An older table has 22 entries, without b5 and dim7")
        XCTAssertEqual(r.style.parts[one]!.chords.count, 15); XCTAssertEqual(r.style.parts[one]!.chords.prefix(3), ["Maj", "Maj6", "Maj7"])
        XCTAssertEqual(r.style.parts[one]!.tracks[StyleTrack.bass.rawValue].source, SourceChord(root: 5, type: "Maj7"))
        XCTAssertTrue(r.notes.contains("Chord Table. Some chords play another")); XCTAssertFalse(r.notes.contains("NTT")); XCTAssertFalse(r.notes.contains("Key range"))

        // A table that always picks the same variation has nothing to show, but the idle variation is named.
        r = try read(Bank.element(3, 0x22, old: true, [cv, cv]), type: 24)
        XCTAssertEqual(r.style.parts[one]!.chords, []); XCTAssertTrue(r.notes.contains("never to choose them.\nVariation 1, chord variation 2"))
        XCTAssertNil(r.style.parts[one]!.tracks[StyleTrack.bass.rawValue].source); XCTAssertTrue(r.notes.contains("chord type this app does not know"))

        // Track 2 is Bass. Only tracks that play are reported, so the odd values on track 3 stay quiet.
        r = try read(Bank.element(3, 0x22, old: true, lists: sounds([24 + 2: 3, 24 + 3: 32]), ranges: [16: 28, 17: 48, 22: 40], [cv, cv]))
        XCTAssertTrue(r.notes.contains("Variation 1, chord variations 1, 2: Bass: Parallel/No Transpose")); XCTAssertFalse(r.notes.contains("Fixed/Chord"))
        XCTAssertTrue(r.notes.contains("Variation 1, chord variations 1, 2: Bass: E1 to C3")); XCTAssertFalse(r.notes.contains("identified"))
        XCTAssertTrue(r.style.sheet(for: .pa4x).contains("Key/Chord F Maj7, NTT Parallel/No Transpose, key range E1 to C3"), r.style.sheet(for: .pa4x))
        r = try read(Bank.element(3, 0x22, old: true, lists: sounds([8 + 2: 254]), [cv, cv]))
        XCTAssertTrue(r.notes.contains("nobody has identified. Compare these tracks with the original.\nVariation 1, chord variations 1, 2: Bass"))
        // The oldest styles have none of these lists.
        XCTAssertNoThrow(try read(Bank.element(3, 0x22, old: true, lists: [], [cv, cv])))
    }

    func testAStyleWithoutPatternsSaysSo() throws {
        let body = Bank.style("Blank", version: 0, present: 1, list: [], phrases: [], elements: [Bank.element(1, 0x22, old: true, [Bank.stream(1536, [], tail: [0])])])
        let r = try KorgSet.readStyles(Bank.file([.init(name: "Blank", kind: 2, slot: 0, body: body), .init(name: "", kind: 7, slot: 0, body: Bank.settings(1, bpm: 100))]))
        XCTAssertTrue(r[0].style.parts.isEmpty); XCTAssertEqual(r[0].notes, ["This style contains no patterns."])
    }

    /// Thousands of overlapping notes on one key once took minutes, because each note end searched and copied the whole list.
    func testOverlappingNotesArePairedQuickly() throws {
        let n = 300_000, length = 2 * n
        let events = (0..<n).map { ($0, [1, 60, 0xC0] as [UInt8]) } + (0..<n).map { (n + $0, [0, 60, 0xC0] as [UInt8]) }
        // Built directly, as the helper that joins events is not meant for this many.
        var bytes: [UInt8] = []
        for (i, e) in events.enumerated() { if i > 0 { bytes.append(0x81) }; bytes += e.1 }
        bytes += [0x81, 9, 0x2F, 0, 0]
        var budget = KorgSet.Budget(unpacked: 0, events: 3 * n)
        let clock = ContinuousClock.now
        let p = try KorgSet.Phrase((0x0200_0008, Bank.be32(length) + Bank.be32(bytes.count) + bytes), &budget)
        XCTAssertLessThan(ContinuousClock.now - clock, .seconds(5))
        XCTAssertEqual(p.notes.count, n); XCTAssertTrue(p.notes.allSatisfy { $0.length == n }, "The first note to start is the first to end")
        XCTAssertEqual(budget.events, n, "Reading counts towards the limit, not only placing")
        XCTAssertThrowsError(try KorgSet.Phrase((0x0200_0008, Bank.be32(length) + Bank.be32(bytes.count) + bytes), &budget)) {
            XCTAssertEqual($0 as? FormatError, FormatError("The style is too large."))
        }
    }

    func testOversizedStylesAreRefused() {
        let huge = [UInt8](repeating: 0, count: KorgSet.maxUnpackedChunk + 1)
        for packed in [true, false] {
            XCTAssertThrowsError(try KorgSet.readStyles(Bank.file([.init(name: "Huge", kind: 2, slot: 0, body: huge)], packed: packed))) {
                XCTAssertTrue(($0 as? FormatError)?.message.contains("too large") == true, "\($0)")
            }
        }
    }

    /// Thousands of styles that share one damaged settings block, or are damaged themselves, once took a minute.
    func testDamagedBlocksCountTowardsTheLimit() throws {
        var bad = Bank.pack([UInt8](repeating: 0, count: 1 << 20)); bad[bad.count - 1] ^= 1
        let r = KorgSet.Resource(name: "", kind: 7, slot: 0, packed: true, body: bad)
        var budget = KorgSet.Budget(unpacked: 3 << 20, events: 10)
        for left in [2, 1, 0] { XCTAssertThrowsError(try r.unpacked(&budget)); XCTAssertEqual(budget.unpacked, left << 20) }
        XCTAssertThrowsError(try r.unpacked(&budget)) { XCTAssertEqual($0 as? FormatError, FormatError("The style is too large.")) }

        // Styles that share one settings block all get its tempo.
        let two = try KorgSet.readStyles(Bank.file([.init(name: "A", kind: 2, slot: 3, body: Bank.modern()), .init(name: "B", kind: 2, slot: 3, body: Bank.modern()),
                                                    .init(name: "", kind: 7, slot: 3, body: Bank.settings(1, bpm: 98))]))
        XCTAssertEqual(two.map(\.style.bpm), [98, 98])
    }

    func testNamesTracksThatNeedTheSetsOwnSounds() throws {
        func note(_ changes: [Int: UInt8]) throws -> String? {
            let drum = Bank.phrase(0, 1536, Bank.note(0, 48, 36, 100)), cv = Bank.stream(1536, [Bank.start(0, 0)], tail: [1, 0, 0])
            let body = Bank.style("S", version: 0, present: 1, list: [1], phrases: [drum], elements: [Bank.element(1, 0x22, old: true, ranges: changes, [cv])])
            return try KorgSet.readStyles(Bank.file([.init(name: "S", kind: 2, slot: 0, body: body)]))[0].style.checks.first { $0.kind == .sounds }?.title
        }
        XCTAssertNil(try note([:]))
        XCTAssertNil(try note([6 + 2: 64]), "Perc plays nothing here, so its sound does not matter")
        XCTAssertTrue(try XCTUnwrap(note([2: 64])).hasSuffix("original set: Drum"))
    }

    /// Any damage must end in a FormatError or a usable style, never in a crash.
    func testDamagedFilesNeverTrap() {
        var seed: UInt64 = 42
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        func check(_ d: Data) {
            do {
                for r in try KorgSet.readStyles(d) { _ = r.style.midi().data() }
                _ = try KorgSet.styleNames(d)
            } catch { XCTAssertTrue(error is FormatError, "\(error)") }
        }
        let items = [Bank.Item(name: "Fuzz", kind: 2, slot: 0, body: Bank.modern()), .init(name: "", kind: 7, slot: 0, body: Bank.settings(2, bpm: 120)),
                     .init(name: "Two", kind: 2, slot: 1, body: Bank.modern("Two")), .init(name: "", kind: 7, slot: 1, body: Bank.settings(0, bpm: 120))]
        for packed in [true, false] {
            let good = Bank.file(items, packed: packed)
            for n in stride(from: 0, to: good.count, by: 7) { check(good.prefix(n)) }
            for _ in 0..<1500 {
                var d = good
                for _ in 0...random(3) { d[random(d.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)] }
                check(d)
            }
        }
    }
}

final class KorgPCMTests: XCTestCase {
    private struct S { var name = "Hit"; var bits = 16; var pcm: [Int16] = [1, -2, 300, -32768, 32767, 5]; var loop = (0, 5); var cut = 0 }
    private func bank(_ s: [S], old: Bool = false) -> Data {
        Bank.file(s.enumerated().map { i, x in
            var h = [UInt8](repeating: 0, count: 8) + [1, UInt8(x.bits)] + Bank.be32(44100) + Bank.be32(x.pcm.count) + [UInt8](repeating: 0, count: 32)
            h += Bank.be32(x.loop.0) + Bank.be32(x.loop.1) + Bank.be32(0) + Bank.be32(x.loop.1)
            let le = x.pcm.flatMap { v -> [UInt8] in let u = UInt16(bitPattern: v); return x.bits == 0x80 ? [UInt8(u & 255)] : old ? [UInt8(u >> 8), UInt8(u & 255)] : [UInt8(u & 255), UInt8(u >> 8)] }
            let audio = Array(le.dropLast(x.cut))
            return Bank.Item(name: x.name, kind: 6, slot: i, body: old ? h + audio : Bank.chunk(8, h) + Bank.chunk(0x0100_0008, audio), tag: old ? 0x1200_0018 : 0x1202_0010)
        }, packed: false)
    }
    func testReadsBothGenerations() throws {
        for old in [true, false] {
            let b = try KorgPCM.read(bank([S(), S(name: "Tone", loop: (2, 4)), S(name: "Tight", loop: (2, 6)), S(name: "Small", bits: 0x80), S(name: "Cut", cut: 2)], old: old))
            XCTAssertEqual(b.zones.map(\.name), ["Hit", "Tone", "Tight"]); XCTAssertEqual(b.compressed, ["Small"]); XCTAssertEqual(b.damaged, ["Cut"])
            XCTAssertEqual(b.zones[0].channels, [[1, -2, 300, -32768, 32767, 5].map { Float($0) / 32768 }]); XCTAssertEqual(b.zones[0].sampleRate, 44100)
            XCTAssertNil(b.zones[0].loop); XCTAssertEqual(b.zones[1].loop, SampleLoop(start: 2, end: 5)); XCTAssertEqual(b.zones[2].loop, SampleLoop(start: 2, end: 6))
        }
    }
    func testJoinsOnlyRealPairs() throws {
        let z = try KorgPCM.read(bank([S(name: "Pad R"), S(name: "Bell"), S(name: "Pad L", pcm: [9, 9, 9, 9, 9, 9]), S(name: "Kick L"), S(name: "Kick R", pcm: [1, 2]), S(name: "Tom(05L)")])).zones
        let j = KorgPCM.joinStereo(z)
        XCTAssertEqual(j.map(\.name), ["Bell", "Pad", "Kick L", "Kick R", "Tom(05L)"]); XCTAssertTrue(j[1].isStereo); XCTAssertEqual(j[1].channels[0][0], 9 / 32768)
    }
    func testDamageNeverTraps() {
        var seed: UInt64 = 5
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for old in [true, false] {
            let good = bank([S(), S(name: "Tone", loop: (2, 4))], old: old)
            for n in 0..<good.count { XCTAssertThrowsError(try KorgPCM.read(good.prefix(n))) }
            for _ in 0..<4000 { var d = good; for _ in 0...random(3) { d[random(d.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)] }; _ = try? KorgPCM.read(d).zones.map(\.validLoop) }
        }
        XCTAssertThrowsError(try KorgPCM.read(Data("RIFF, but raw".utf8)))
    }
}
