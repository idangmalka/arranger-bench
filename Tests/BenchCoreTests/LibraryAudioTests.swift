import CryptoKit
import XCTest
@testable import BenchCore

private extension LibraryAudio {
    func prepare(_ rows: [Recording], _ progress: @escaping @Sendable (Int, [SampleRef: KorgCompression.Certainty]) -> Void) async throws { try await prepare(rows, progress: { progress($0.done, $0.found.mapValues(\.certainty)) }) }
}

/// Banks made on the spot from made-up sounds.
final class LibraryAudioTests: XCTestCase {
    private typealias Pair = KorgKeyMap.Coefficients
    private var dir: URL!, folders = 0
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("libaudio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private struct S { var name: String, codes: [UInt8]? = nil, plain: [Double]? = nil, id = 0, rate = 44100, loop = (0, 0) }
    private static func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
    private static func chunk(_ t: Int, _ b: [UInt8]) -> [UInt8] { be(t, 4) + be(b.count, 4) + b }

    private func library(_ banks: [[S]]) async throws -> BankLibrary {
        var urls: [URL] = []
        folders += 1
        let dir = dir.appendingPathComponent("\(folders)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, s) in banks.enumerated() {
            var toc: [UInt8] = [], body: [UInt8] = []
            for (i, x) in s.enumerated() {
                let name = Array((Array(x.name.utf8) + [UInt8](repeating: 0, count: 28)).prefix(28)), id = x.id == 0 ? n * 1000 + i + 1 : x.id
                let r = Self.be(3, 2) + Self.be(2, 2) + Self.be(28, 2) + name + Self.be(0, 2) + Self.be(3, 2) + [6, 0, UInt8(i)] + Self.be(4, 2) + Self.be(8, 2) + Self.be(id, 8)
                toc += Self.be(r.count, 2) + r
                let audio = x.codes ?? x.plain!.flatMap { v -> [UInt8] in let w = UInt16(bitPattern: Int16(max(-32768, min(32767, v)))); return [UInt8(w & 255), UInt8(w >> 8)] }
                let head = [UInt8](repeating: 0, count: 8) + [1, x.codes == nil ? 16 : 0x80] + Self.be(x.rate, 4) + Self.be(x.codes?.count ?? x.plain!.count, 4) + [UInt8](repeating: 0, count: 32)
                    + Self.be(x.loop.0, 4) + Self.be(x.loop.1, 4) + [UInt8](repeating: 0, count: 8)
                body += Self.chunk(0x1202_0010, Self.chunk(8, head) + Self.chunk(0x0100_0008, audio))
            }
            let inner = Self.chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + Self.chunk(0x0501_0018, toc) + body + Self.chunk(0xFE00_0018, [0, 0, 0, 0])
            let u = dir.appendingPathComponent(String(format: "RAM%02d.PCM", n + 1))
            try Data(Self.chunk(0x0100_0114, inner)).write(to: u)
            urls.append(u)
        }
        return try await BankLibrary.index(urls)
    }
    private func recording(_ l: BankLibrary, _ left: Int, _ right: Int? = nil, bank: Int = 0) -> Recording {
        let a = SampleRef(bank: bank, sample: left), s = l[a]
        return Recording(left: a, right: right.map { SampleRef(bank: bank, sample: $0) }, pairing: right == nil ? .mono : .pair, name: s.name, rate: s.rate, frames: s.frames, isCompressed: s.encoding == .compressed8)
    }
    private func audio(_ l: BankLibrary, _ map: KorgKeyMap? = nil, cache: Bool = false) -> LibraryAudio {
        LibraryAudio(library: l, store: SampleStore(), keyMap: map, cache: cache ? dir.appendingPathComponent("cache/numbers.plist") : nil)
    }
    private func decode(_ codes: [UInt8], _ c: Pair) -> [Float] { codes.withUnsafeBufferPointer { KorgCompression.decode($0, c) } }
    /// Seeds were tried until each kind of answer was there.
    private static func burst(_ seed: Int, _ frames: Int = 2400, silence: Bool = false) -> [Double] { var g = FakeKorg.Random(seed); return FakeKorg.burst(&g, frames: frames, silence: false) + [Double](repeating: 0, count: silence ? 1200 : 0) }
    /// The first answer is wrong and the second one right.
    private static let unsure = burst(14)
    private static let sure = burst(36)

    func testDecodesAndRemembers() async throws {
        let x = Self.burst(3, 1500, silence: true), l = try await library([[S(name: "Pad", codes: FakeKorg.encode(x), loop: (100, 2600)), S(name: "Low", plain: Self.sure, loop: (10, 2399))]])
        let one = audio(l, cache: true), a = try await one.clip(recording(l, 0)), b = try await one.clip(recording(l, 1))
        XCTAssertEqual(a.certainty, .proved); XCTAssertEqual(a.zone.name, "Pad"); XCTAssertEqual(a.zone.loop?.start, 100); XCTAssertTrue((2600...2601).contains(a.zone.loop?.end ?? 0)); XCTAssertEqual(a.zone.sampleRate, 44100)
        XCTAssertGreaterThan(FakeKorg.quality(x, a.zone.channels[0]), 25)
        XCTAssertNil(b.certainty); XCTAssertEqual(b.zone.channels, [FakeKorg.floats(Self.sure)])
        let none = try await one.answers(recording(l, 1)), single = try await one.answers(recording(l, 0))
        XCTAssertEqual(none.count, 0); XCTAssertEqual(single.map(\.certainty), [.proved])
        // The next visit has the numbers without a search.
        try await one.prepare([recording(l, 0)]) { _, _ in }
        let start = Date(), again = try await audio(l, cache: true).clip(recording(l, 0))
        XCTAssertLessThan(-start.timeIntervalSinceNow, 0.3); XCTAssertEqual(again.zone.channels, a.zone.channels); XCTAssertEqual(again.certainty, .proved)
        // A damaged file of numbers is only a missing one.
        try Data("not this".utf8).write(to: dir.appendingPathComponent("cache/numbers.plist"))
        let third = try await audio(l, cache: true).clip(recording(l, 0))
        XCTAssertEqual(third.zone.channels, a.zone.channels)
    }

    func testSilencePlaysAsSilence() async throws {
        let l = try await library([[S(name: "Nothing", codes: FakeKorg.encode([Double](repeating: 0, count: 1500), Pair(c0: 0, c1: 0)))]]), all = audio(l)
        let c = try await all.clip(recording(l, 0)), a = try await all.answers(recording(l, 0))
        XCTAssertEqual(c.zone.channels, [[Float](repeating: 0, count: 1500)]); XCTAssertEqual(c.certainty, .proved); XCTAssertEqual(a.count, 1)
    }

    func testTheKeyMapGoesFirst() async throws {
        let x = Self.unsure, c = FakeKorg.numbers(x), codes = FakeKorg.encode(x, c)
        // The second has another rate than the file says, and the last two share an id.
        let l = try await library([[S(name: "A", codes: codes, id: 7), S(name: "B", codes: codes, id: 8, rate: 32000), S(name: "C", codes: codes, id: 9), S(name: "D", codes: FakeKorg.encode(Self.burst(16, 2000)), id: 9)]])
        var map = KorgKeyMap(layout: .pa4x)
        map.samples = [7, 8, 9].map { .init(id: $0, name: "", root: 60, rate: 44100, compressed: true, coefficients: c) }
        let all = audio(l, map)
        var clips: [LibraryAudio.Clip] = []
        for i in 0..<4 { clips.append(try await all.clip(recording(l, i))) }
        XCTAssertEqual(clips[0].certainty, .exact); XCTAssertEqual(clips[0].zone.channels, [decode(codes, c)])
        XCTAssertEqual(clips[1].certainty, .check)
        // Nothing tells which of the two the numbers are for, unless the sound does. These do not fit the last one.
        XCTAssertNotEqual(clips[3].certainty, .exact); XCTAssertGreaterThan(FakeKorg.quality(Self.burst(16, 2000), clips[3].zone.channels[0]), 20)
        let notes = await all.notes
        XCTAssertEqual(notes, [])
    }

    func testTwoRecordingsWithOneNameEachKeepTheirOwnNumbers() async throws {
        // Same id, rate and length. The key map has the numbers of the first only.
        let a = Self.sure, b = Self.burst(42), c = FakeKorg.numbers(a), d = FakeKorg.numbers(b), codes = [a, b].map { FakeKorg.encode($0) }
        XCTAssertLessThan(FakeKorg.quality(b, decode(codes[1], c)), 20)
        func map(_ c: [Pair]) -> KorgKeyMap { var m = KorgKeyMap(layout: .pa4x); m.samples = c.map { .init(id: 9, name: "", root: 60, rate: 44100, compressed: true, coefficients: $0) }; return m }
        let both = try await library([[S(name: "A", codes: codes[0], id: 9), S(name: "B", codes: codes[1], id: 9), S(name: "A again", codes: codes[0], id: 9)]]), one = audio(both, map([c]))
        let first = try await one.clip(recording(both, 0)), second = try await one.clip(recording(both, 1))
        XCTAssertEqual(first.certainty, .exact); XCTAssertEqual(first.zone.channels, [decode(codes[0], c)])
        XCTAssertEqual(second.certainty, .recovered); XCTAssertGreaterThan(FakeKorg.quality(b, second.zone.channels[0]), 20)
        // With both in the key map, each gets its own, also when the folder has only one of them.
        for order in [[c, d], [d, c]] {
            for l in [both, try await library([[S(name: "Other", codes: codes[0], id: 1), S(name: "B", codes: codes[1], id: 9)]])] {
                let clip = try await audio(l, map(order)).clip(recording(l, 1))
                XCTAssertEqual(clip.certainty, .exact); XCTAssertEqual(clip.zone.channels, [decode(codes[1], d)])
            }
        }
        // Copies of one recording are no reason for doubt.
        let copies = try await library([[S(name: "A", codes: codes[0], id: 9)], [S(name: "A", codes: codes[0], id: 9)]]), clip = try await audio(copies, map([c])).clip(recording(copies, 0, bank: 1))
        XCTAssertEqual(clip.certainty, .exact)
    }

    func testAPa5XKeyMapThatCanNotBeCheckedIsNotBelieved() async throws {
        let x = [36, 42, 23, 31].map { Self.burst($0) }, codes = x.map { FakeKorg.encode($0) }
        let l = try await library([codes.enumerated().map { S(name: "S\($0)", codes: $1, id: 70 + $0) }])
        func map(_ c: [Pair]) -> KorgKeyMap { var m = KorgKeyMap(layout: .pa5x); m.samples = c.enumerated().map { .init(id: UInt64(70 + $0), name: "", root: 60, rate: 44100, compressed: true, coefficients: $1) }; return m }
        let none = audio(l, cache: true)
        // All with the same found numbers, which saves time.
        try await none.prepare(x.indices.map { recording(l, $0) }) { _, _ in }
        let bad = audio(l, map(x.map { _ in Pair(c0: 0.4, c1: 0.1) }), cache: true), good = audio(l, map(x.map(FakeKorg.numbers)), cache: true)
        for i in x.indices {
            let b = try await bad.clip(recording(l, i)), g = try await good.clip(recording(l, i)), n = try await none.clip(recording(l, i))
            XCTAssertEqual(b.zone.channels, n.zone.channels); XCTAssertEqual(b.certainty, n.certainty)
            // The right numbers are recognised by the sound, one recording at a time. A doubtful one keeps its mark.
            XCTAssertGreaterThan(FakeKorg.quality(x[i], g.zone.channels[0]), 20)
            if n.certainty == .recovered { XCTAssertEqual(g.certainty, .exact) }
        }
        let notes = await good.notes
        XCTAssertEqual(notes.count, 1); XCTAssertTrue(notes[0].contains("too little to check"))
    }

    func testAPa5XKeyMapHasToAgreeWithRecordingsThatProveThemselves() async throws {
        let x = [104, 105, 108, 109, 110, 114, 118, 124, 125, 126, 127].map { Self.burst($0, 1500, silence: true) }, c = x.map(FakeKorg.numbers)
        let l = try await library([x.enumerated().map { S(name: "S\($0)", codes: FakeKorg.encode($1), id: 50 + $0) }])
        func map(_ c: [Pair]) -> KorgKeyMap { var m = KorgKeyMap(layout: .pa5x); m.samples = c.enumerated().map { .init(id: UInt64(50 + $0), name: "", root: 60, rate: 44100, compressed: true, coefficients: $1) }; return m }
        let good = audio(l, map(c)), a = try await good.clip(recording(l, 0)), goodNotes = await good.notes
        XCTAssertEqual(a.certainty, .exact); XCTAssertEqual(goodNotes, [])
        let bad = audio(l, map(c.map { Pair(c0: $0.c0 * 0.5, c1: 0.1) })), b = try await bad.clip(recording(l, 0)), badNotes = await bad.notes
        XCTAssertEqual(b.certainty, .proved); XCTAssertGreaterThan(FakeKorg.quality(x[0], b.zone.channels[0]), 20)
        XCTAssertEqual(badNotes.count, 1); XCTAssertTrue(badNotes[0].contains("not used"))
    }

    func testTheSureSideSettlesTheOther() async throws {
        let x = Self.unsure, codes = FakeKorg.encode(x)
        // The other side is alike but not equal, and not compressed.
        var g = FakeKorg.Random(9)
        let other = x.map { ($0 * 0.8 + 200 * (g.next() - 0.5)).rounded() }
        let l = try await library([[S(name: "Hit L", codes: codes), S(name: "Hit R", plain: other), S(name: "Strange R", plain: Self.burst(77))]]), all = audio(l)
        let alone = try await all.clip(recording(l, 0)), pair = try await all.clip(recording(l, 0, 1)), swapped = try await all.clip(recording(l, 1, 0)), strange = try await all.clip(recording(l, 0, 2))
        XCTAssertLessThan(FakeKorg.quality(x, alone.zone.channels[0]), 20)
        XCTAssertGreaterThan(FakeKorg.quality(x, pair.zone.channels[0]), 20); XCTAssertEqual(pair.certainty, .check, "It keeps the mark")
        XCTAssertEqual(pair.zone.channels[1], FakeKorg.floats(other)); XCTAssertEqual(swapped.zone.channels, pair.zone.channels.reversed())
        // A side that sounds like none of the answers says nothing.
        XCTAssertEqual(strange.zone.channels[0], alone.zone.channels[0])
        let answers = try await all.answers(recording(l, 0, 1))
        XCTAssertEqual(answers[0].zone.channels, pair.zone.channels); XCTAssertGreaterThan(answers.count, 1)
        XCTAssertTrue(answers.allSatisfy { $0.zone.channels[1] == pair.zone.channels[1] })
    }

    func testOneCompressedSideHelpsTheOther() async throws {
        // Two sides alike, both compressed. Silence at its end proves the right one of the first pair. In the second one it is right but unsure.
        func like(_ seed: Int, _ hiss: Double, _ frames: Int) -> [Double] { var g = FakeKorg.Random(seed); return Self.unsure.prefix(frames).map { ($0 * 0.8 + hiss * (g.next() - 0.5)).rounded() } }
        let x = Self.unsure, too = like(5, 1500, 2200)
        let l = try await library([[S(name: "Hit L", codes: FakeKorg.encode(x)), S(name: "Hit R", codes: FakeKorg.encode(like(23, 1500, 2200) + [Double](repeating: 0, count: 1500))), S(name: "Hit too R", codes: FakeKorg.encode(too))]])
        let all = audio(l), alone = try await all.clip(recording(l, 0)), other = try await all.clip(recording(l, 1)), pair = recording(l, 0, 1), both = try await all.clip(pair)
        XCTAssertEqual(alone.certainty, .check); XCTAssertEqual(other.certainty, .proved); XCTAssertLessThan(FakeKorg.quality(x, alone.zone.channels[0]), 20)
        XCTAssertGreaterThan(FakeKorg.quality(x, both.zone.channels[0]), 20); XCTAssertEqual(both.certainty, .check, "It keeps the mark")
        XCTAssertGreaterThan(alone.standing!.doubt, 0.1); XCTAssertEqual(both.standing!.doubt, alone.standing!.doubt / 2, accuracy: 1e-9)
        XCTAssertEqual(both.zone.channels[1], other.zone.channels[0])
        // A side chosen by ear is sure enough to help. One that was kept without listening is not, and nor is one that nobody has kept.
        let second = recording(l, 0, 2), right = recording(l, 2)
        let before = try await all.clip(right)
        XCTAssertEqual(before.certainty, .check); XCTAssertGreaterThan(FakeKorg.quality(too, before.zone.channels[0]), 20)
        for (keep, helps) in [(nil, false), (false, false), (true, true)] as [(Bool?, Bool)] {
            let all = audio(l)
            if let keep { _ = await all.accept([right], byEar: keep) }
            let c = try await all.clip(second), left = c.zone.channels[0], now = await all.standing([second])[second.left]
            XCTAssertEqual(FakeKorg.quality(x, left) > 20, helps, "\(String(describing: keep))"); XCTAssertEqual(left == alone.zone.channels[0], !helps)
            XCTAssertEqual(now?.certainty, .check); XCTAssertEqual(now!.doubt, alone.standing!.doubt / (helps ? 2 : 1), accuracy: 1e-9)
        }
    }

    func testAKeptGuessGivesWayToProof() async throws {
        let x = Self.unsure, codes = FakeKorg.encode(x), alone = try await library([[S(name: "Hit One", codes: codes)]]), both = try await library([[S(name: "Hit One", codes: codes)], [S(name: "Hit One", plain: x)]])
        let first = audio(alone, cache: true), r = recording(alone, 0), guess = try await first.clip(r)
        _ = await first.accept([r], byEar: false)
        // The copy proves the numbers, from then on also in the folder without it, without a new search.
        for l in [both, alone] {
            let a = audio(l, cache: true), c = try await a.clip(recording(l, 0))
            try await a.prepare([recording(l, 0)]) { _, _ in }
            XCTAssertEqual(c.standing, .init(.proved)); XCTAssertGreaterThan(FakeKorg.quality(x, c.zone.channels[0]), 30)
        }
        // What was chosen by ear stays, whatever the copy says.
        try FileManager.default.removeItem(at: dir.appendingPathComponent("cache"))
        let heard = audio(alone, cache: true); _ = await heard.accept([r], byEar: true)
        let c = try await audio(both, cache: true).clip(recording(both, 0))
        XCTAssertEqual(c.standing, .init(.recovered, pick: .byEar)); XCTAssertEqual(c.zone.channels, guess.zone.channels)
    }

    func testAKeptGuessGivesWayToTheKeyMapAndABetterSearch() async throws {
        let x = Self.unsure, codes = FakeKorg.encode(x), l = try await library([[S(name: "Hit", codes: codes, id: 7)]]), r = recording(l, 0), cache = dir.appendingPathComponent("cache/numbers.plist")
        _ = await audio(l, cache: true).accept([r], byEar: false)
        // A Pa5X key map that is too small to check: what fits one of the other answers makes that the best guess.
        var map = KorgKeyMap(layout: .pa5x)
        map.samples = [.init(id: 7, name: "", root: 60, rate: 44100, compressed: true, coefficients: FakeKorg.numbers(x))]
        let c = try await audio(l, map, cache: true).clip(r)
        XCTAssertGreaterThan(FakeKorg.quality(x, c.zone.channels[0]), 20); XCTAssertEqual(c.certainty, .check); XCTAssertNil(c.standing?.pick)
        // A later version finds the answer by itself.
        var saved = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: cache), format: nil) as? [String: Any]), all = saved["solutions"] as! [String: [String: Any]]
        for h in all.keys { all[h]!["doubt"] = 0.0; all[h]!["certainty"] = KorgCompression.Certainty.recovered.rawValue; all[h]!["coefficients"] = ["c0": FakeKorg.numbers(x).c0, "c1": FakeKorg.numbers(x).c1] }
        saved["solutions"] = all
        try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0).write(to: cache)
        let better = try await audio(l, cache: true).clip(r)
        XCTAssertEqual(better.standing, .init(.recovered)); XCTAssertGreaterThan(FakeKorg.quality(x, better.zone.channels[0]), 20)
    }

    func testAnUndoLeavesWhatIsOnOffer() async throws {
        let l = try await library([[S(name: "Hit", codes: FakeKorg.encode(Self.unsure)), S(name: "Hit 2", codes: FakeKorg.encode(Self.burst(31)))]]), all = audio(l, cache: true), r = recording(l, 0)
        let kept = await all.accept([recording(l, 1)], byEar: false), offered = try await all.answers(r)
        await all.undo(kept); await all.choose(1, for: r)
        let c = try await all.clip(r)
        XCTAssertEqual(c.standing, .init(.recovered, pick: .byEar)); XCTAssertEqual(c.zone.channels, offered[1].zone.channels)
    }

    func testAnUncompressedCopySettlesIt() async throws {
        let x = Self.unsure, codes = FakeKorg.encode(x)
        func folder(_ others: [S]) async throws -> (LibraryAudio, Recording) { let l = try await library([[S(name: "Hit One", codes: codes)], others]); return (audio(l), recording(l, 0)) }
        // Named in another way, at half the level and two frames longer.
        let (all, r) = try await folder([S(name: "hit one ", plain: x.map { ($0 / 2).rounded() } + [0, 0])]), clip = try await all.clip(r)
        XCTAssertEqual(clip.certainty, .proved); XCTAssertGreaterThan(FakeKorg.quality(x, clip.zone.channels[0]), 20)
        // One name for two sounds, one sound at another rate, or upside down, proves nothing.
        for other in [S(name: "Hit One", plain: Self.burst(77)), S(name: "Hit One", plain: x, rate: 48000), S(name: "Hit One", plain: x.map { -$0 })] {
            let (all, r) = try await folder([other]), clip = try await all.clip(r)
            XCTAssertEqual(clip.certainty, .check)
        }
        // It also helps when only the compressed one was there on an earlier visit.
        let alone = try await library([[S(name: "Hit One", codes: codes)]]), both = try await library([[S(name: "Hit One", codes: codes)], [S(name: "Hit One", plain: x)]])
        try await audio(alone, cache: true).prepare([recording(alone, 0)]) { _, _ in }
        let found = try await audio(both, cache: true).clip(recording(both, 0))
        XCTAssertEqual(found.certainty, .proved)
    }

    func testTheBestGuessCanBeKeptAndTakenBack() async throws {
        let s = [23, 31].map { S(name: "H\($0)", codes: FakeKorg.encode(Self.burst($0))) } + [S(name: "Sure", codes: FakeKorg.encode(Self.sure))], l = try await library([s]), all = audio(l, cache: true)
        // Left and right, and one that needs nothing.
        let pair = recording(l, 0, 1), sure = recording(l, 2), before = try await all.clip(pair), other = try await all.clip(sure)
        XCTAssertEqual(before.certainty, .check); XCTAssertGreaterThan(before.standing!.doubt, 0); XCTAssertEqual(other.standing, .init(.recovered))
        func now(_ a: LibraryAudio, _ i: Int) async throws -> LibraryAudio.Standing? { try await a.clip(recording(l, i)).standing }
        let undo = await all.accept([pair, sure], byEar: false)
        for a in [all, audio(l, cache: true)] {
            for i in 0..<2 { let s = try await now(a, i); XCTAssertEqual(s?.certainty, .recovered); XCTAssertEqual(s?.pick, .unheard) }
            let clip = try await a.clip(pair), s = try await now(a, 2)
            XCTAssertEqual(clip.zone.channels, before.zone.channels); XCTAssertNil(s?.pick)
        }
        // By ear on top of that, then back step by step, on the disk too.
        _ = try await all.answers(recording(l, 0)); let second = await all.choose(1, for: recording(l, 0))
        var top = try await now(audio(l, cache: true), 0)
        XCTAssertEqual(top?.pick, .byEar)
        await all.undo(second); top = try await now(audio(l, cache: true), 0); XCTAssertEqual(top?.pick, .unheard)
        await all.undo(undo)
        for a in [all, audio(l, cache: true)] { for i in 0..<2 { let s = try await now(a, i); XCTAssertEqual(s?.certainty, .check); XCTAssertNil(s?.pick) } }
        // Taken back while another one is being saved.
        let first = await all.accept([recording(l, 0)], byEar: true)
        async let next = all.accept([recording(l, 1)], byEar: true)
        await all.undo(first); _ = await next
        for (i, c) in [(0, KorgCompression.Certainty.check), (1, .recovered)] { for a in [all, audio(l, cache: true)] { let s = try await now(a, i); XCTAssertEqual(s?.certainty, c) } }
    }

    func testWhatIsWantedGoesFirst() async throws {
        let n = 500, s = (0..<n).map { S(name: "P\($0)", codes: FakeKorg.encode(Self.burst(400 + $0, 2100))) }, l = try await library([Array(s[..<250]), Array(s[250...])]), all = audio(l), rows = (0..<n).map { recording(l, $0 % 250, bank: $0 / 250) }
        final class Reports: @unchecked Sendable { private let lock = NSLock(); private var all: [LibraryAudio.Progress] = []; func add(_ p: LibraryAudio.Progress) { lock.withLock { all.append(p) } }; var list: [LibraryAudio.Progress] { lock.withLock { all } } }
        let told = Reports(), last = rows.suffix(3).map(\.left)
        await all.prefer(last)
        let job = Task { try await all.prepare(rows, progress: { told.add($0) }) }
        // As many as there are cores run side by side, so not every early one is done first.
        while told.list.allSatisfy({ $0.done < 80 }) { try await Task.sleep(for: .milliseconds(2)) }
        job.cancel(); _ = try? await job.value
        let first = told.list.first { $0.done >= 80 }!
        XCTAssertLessThan(first.done, n - 20); XCTAssertTrue(last.allSatisfy { first.found[$0] != nil }); XCTAssertEqual(first.share, Double(first.done) / Double(n), accuracy: 0.001, "they are all as long")
    }

    func testTheChoiceByEarStays() async throws {
        let x = Self.unsure, l = try await library([[S(name: "Hit", codes: FakeKorg.encode(x)), S(name: "Hit 2", codes: FakeKorg.encode(Self.burst(31)))]]), r = recording(l, 0), all = audio(l, cache: true)
        let before = try await all.answers(r), clip = try await all.clip(r)
        XCTAssertEqual(before[0].zone.channels, clip.zone.channels); XCTAssertTrue((2...4).contains(before.count)); XCTAssertEqual(before[0].certainty, .check)
        let right = try XCTUnwrap(before.firstIndex { FakeKorg.quality(x, $0.zone.channels[0]) > 20 })
        XCTAssertGreaterThan(right, 0)
        await all.choose(right, for: r)
        // An answer that was never offered changes nothing.
        await all.choose(0, for: recording(l, 1)); await all.choose(99, for: r)
        for a in [all, audio(l, cache: true)] {
            let after = try await a.clip(r), list = try await a.answers(r)
            XCTAssertEqual(after.zone.channels, before[right].zone.channels); XCTAssertEqual(after.certainty, .recovered)
            XCTAssertEqual(list.count, before.count, "The others can still be chosen"); XCTAssertEqual(list[0].zone.channels, after.zone.channels)
        }
        // Two unsure sides: the current pair first, no more than four in all, none twice.
        let two = try await audio(l).answers(recording(l, 0, 1))
        XCTAssertEqual(two.count, 4); XCTAssertEqual(Set(two.map { $0.zone.channels }).count, 4)
    }

    func testAChoiceIsForTheSidesItWasMadeWith() async throws {
        let l = try await library([[S(name: "Hit L", codes: FakeKorg.encode(Self.unsure)), S(name: "One R", codes: FakeKorg.encode(Self.burst(31))), S(name: "Two R", codes: FakeKorg.encode(Self.sure))]]), all = audio(l)
        let before = try await all.clip(recording(l, 2)), offered = try await all.answers(recording(l, 0, 1))
        XCTAssertGreaterThan(offered.count, 1)
        await all.choose(1, for: recording(l, 0, 2)); await all.choose(1, for: recording(l, 0))
        let after = try await all.clip(recording(l, 2)), left = try await all.clip(recording(l, 0))
        XCTAssertEqual(after.zone.channels, before.zone.channels); XCTAssertEqual(left.certainty, .check)
    }

    func testChoicesOutliveEverythingElse() async throws {
        let x = Self.unsure, l = try await library([[S(name: "Hit", codes: FakeKorg.encode(x)), S(name: "Other", codes: FakeKorg.encode(Self.sure))]]), r = recording(l, 0)
        let cache = dir.appendingPathComponent("cache/numbers.plist"), file = dir.appendingPathComponent("cache/numbers.choices.plist")
        // An older visit has something to save, and does so after a newer one has saved a choice.
        let old = audio(l, cache: true), new = audio(l, cache: true)
        _ = try await old.clip(recording(l, 1))
        let offered = try await new.answers(r)
        await new.choose(1, for: r)
        try await old.prepare([r]) { _, _ in }
        func kept() async throws -> Bool { let c = try await audio(l, cache: true).clip(r); return c.certainty == .recovered && c.zone.channels == offered[1].zone.channels }
        var ok = try await kept()
        XCTAssertTrue(ok)
        // Another version, with a field we do not know, or without the numbers.
        var fields = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        fields["later"] = 5
        try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0).write(to: file)
        try Data("not this".utf8).write(to: cache)
        ok = try await kept()
        XCTAssertTrue(ok)
        // A file that makes no sense is put aside, and the next choice is saved again.
        try Data("nor this".utf8).write(to: file)
        let next = audio(l, cache: true)
        _ = try await next.answers(r)
        await next.choose(1, for: r)
        ok = try await kept()
        XCTAssertTrue(ok)
        let aside = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).filter { $0.contains("unreadable") }
        XCTAssertEqual(aside.count, 1)
    }

    func testManyChoicesAtOnceAreAllSaved() async throws {
        let s = (0..<7).map { S(name: "H\($0)", codes: FakeKorg.encode(Self.unsure.dropLast($0) + [])) }, l = try await library([s]), all = audio(l, cache: true)
        var open: [Int] = []
        for i in s.indices { if try await all.answers(recording(l, i)).count > 1 { open.append(i) } }
        XCTAssertGreaterThan(open.count, 4)
        await withTaskGroup(of: Void.self) { g in for i in open { g.addTask { await all.choose(1, for: self.recording(l, i)) } } }
        let again = audio(l, cache: true)
        for i in open { let c = try await again.clip(recording(l, i)); XCTAssertEqual(c.certainty, .recovered, "\(i)") }
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var last: (Int, [SampleRef: KorgCompression.Certainty]) = (0, [:]), order: [Int] = []
        func add(_ n: Int, _ c: [SampleRef: KorgCompression.Certainty]) { lock.withLock { last = (n, c); order.append(n) } }
        var state: (done: Int, found: [SampleRef: KorgCompression.Certainty], order: [Int]) { lock.withLock { (last.0, last.1, order) } }
    }

    func testPreparesInTheBackground() async throws {
        var s = [101, 105, 109, 116, 125, 126].map { S(name: "P\($0)", codes: FakeKorg.encode(Self.burst($0, 1000, silence: true))) }
        s += [S(name: "Plain", plain: Self.sure), S(name: "P0 again", codes: s[0].codes)]
        let l = try await library([s, [S(name: "Lost", codes: s[0].codes)]]), all = audio(l, cache: true), log = Log()
        // One bank changes behind our back. The others still count.
        try Data([1, 2, 3]).write(to: l.banks[1].url)
        let rows = (0..<8).map { recording(l, $0) } + [recording(l, 0, bank: 1)]
        try await all.prepare(rows) { log.add($0, $1) }
        XCTAssertEqual(log.state.done, 9); XCTAssertEqual(log.state.order, log.state.order.sorted())
        XCTAssertEqual(Set(log.state.found.keys), Set([0, 1, 2, 3, 4, 5, 7].map { SampleRef(bank: 0, sample: $0) }))
        XCTAssertEqual(log.state.found[SampleRef(bank: 0, sample: 0)], .proved)
        // What the person asks for meanwhile gets the same answer.
        let c = try await all.clip(recording(l, 0))
        XCTAssertEqual(c.certainty, .proved)
        do { _ = try await all.clip(recording(l, 0, bank: 1)); XCTFail("The bank has changed") } catch { XCTAssertEqual(error as? BankError, .changed("RAM02.PCM")) }
    }

    func testTheBackgroundLetsGoOfWhatItRead() async throws {
        // Two recordings and a copy go by one id. The copy has no line of its own.
        let codes = [Self.sure, Self.burst(42)].map { FakeKorg.encode($0) }, l = try await library([[S(name: "A", codes: codes[0], id: 9), S(name: "A again", codes: codes[0], id: 9), S(name: "B", codes: codes[1], id: 9)]])
        var map = KorgKeyMap(layout: .pa4x); map.samples = [.init(id: 9, name: "", root: 60, rate: 44100, compressed: true, coefficients: FakeKorg.numbers(Self.sure))]
        let all = audio(l, map)
        try await all.prepare([recording(l, 0), recording(l, 2)]) { _, _ in }
        let left = await all.inHandCount
        XCTAssertEqual(left, 0)
    }

    func testTheBackgroundGoesOnAfterListening() async throws {
        // Many requests at once, half of them given up, while the search runs. It has to finish, and a choice made meanwhile has to stay.
        let s = [S(name: "Hit", codes: FakeKorg.encode(Self.unsure))] + (0..<80).map { S(name: "P\($0)", codes: FakeKorg.encode(Self.burst(500 + $0, 4000))) }
        let l = try await library([s]), all = audio(l, cache: true), rows = s.indices.map { recording(l, $0) }, done = expectation(description: "done"), log = Log()
        let offered = try await all.answers(rows[0])
        let job = Task { try await all.prepare(rows) { log.add($0, $1) }; done.fulfill() }
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<160 {
                g.addTask {
                    let t = Task { _ = try await all.clip(rows[i % rows.count]) }
                    if i % 2 == 0 { try? await Task.sleep(for: .milliseconds(i % 7)); t.cancel() }
                    _ = try? await t.value
                }
            }
            g.addTask { await all.choose(1, for: rows[0]) }
        }
        await fulfillment(of: [done], timeout: 60)
        try await job.value
        XCTAssertEqual(log.state.done, rows.count)
        let left = await all.inHandCount, kept = try await audio(l, cache: true).clip(rows[0])
        XCTAssertEqual(left, 0); XCTAssertEqual(kept.zone.channels, offered[1].zone.channels); XCTAssertEqual(kept.certainty, .recovered)
    }

    func testAChoiceFromBeforeTheNewSearchStays() async throws {
        // The numbers of the version before are looked for again. What the person chose then still counts, also over an answer that is now sure.
        let l = try await library([[S(name: "Hit", codes: FakeKorg.encode(Self.unsure)), S(name: "Sure", codes: FakeKorg.encode(Self.sure))]]), cache = dir.appendingPathComponent("cache/numbers.plist")
        let first = audio(l, cache: true), offered = try await first.answers(recording(l, 0)), sure = try await first.clip(recording(l, 1))
        XCTAssertEqual(sure.certainty, .recovered)
        await first.choose(1, for: recording(l, 0))
        let file = dir.appendingPathComponent("cache/numbers.choices.plist")
        var chosen = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]), all = try XCTUnwrap(chosen["choices"] as? [String: Any])
        let hash = SHA256.hash(data: FakeKorg.encode(Self.sure)).prefix(16).map { String(format: "%02x", $0) }.joined()
        all[hash] = try XCTUnwrap(all.values.first); chosen["choices"] = all
        try PropertyListSerialization.data(fromPropertyList: chosen, format: .binary, options: 0).write(to: file)
        var old = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: cache), format: nil) as? [String: Any])
        old["version"] = 3
        try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0).write(to: cache)
        let next = audio(l, cache: true)
        try await next.prepare([recording(l, 0), recording(l, 1)]) { _, _ in }
        let hit = try await next.clip(recording(l, 0)), other = try await next.clip(recording(l, 1))
        XCTAssertEqual(hit.zone.channels, offered[1].zone.channels); XCTAssertEqual(hit.certainty, .recovered)
        XCTAssertNotEqual(other.zone.channels, sure.zone.channels, "the person's choice goes before the search")
    }

    func testStopsCleanly() async throws {
        let s = (0..<240).map { S(name: "P\($0)", codes: FakeKorg.encode(Self.burst(300 + $0, 9000))) }
        let l = try await library([s]), all = audio(l, cache: true)
        let begun = expectation(description: "begun"); begun.assertForOverFulfill = false
        let job = Task { try await all.prepare((0..<240).map { recording(l, $0) }) { _, _ in begun.fulfill() } }
        await fulfillment(of: [begun], timeout: 30)
        let start = Date()
        job.cancel()
        do { try await job.value; XCTFail("It was cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(-start.timeIntervalSinceNow, 1)
        // The disk goes away.
        for b in l.banks { try FileManager.default.removeItem(at: b.url) }
        do { try await audio(l).prepare([recording(l, 3)]) { _, _ in }; XCTFail("There is no bank") } catch { XCTAssertEqual(error as? BankError, .unavailable("RAM01.PCM")) }
    }

    /// The folder in BENCH_BANKS, in a release build. Prints numbers only.
    func testRealBanks() async throws {
        guard let path = ProcessInfo.processInfo.environment["BENCH_BANKS"] else { throw XCTSkip("Set BENCH_BANKS to a PCM folder, in a release build") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }.sorted { $0.path < $1.path }
        let l = try await BankLibrary.index(files), rows = Catalog.build(l).recordings, packed = rows.filter(\.isCompressed)
        let all = audio(l, cache: true)
        var g = FakeKorg.Random(1), times: [Double] = []
        for _ in 0..<200 {
            let r = packed[Int(g.next() * Double(packed.count))], t = Date()
            _ = try await all.clip(r); times.append(-t.timeIntervalSinceNow * 1000)
        }
        times.sort()
        print(String(format: "BANKS first sound of 200 compressed recordings: median %.0f ms, 90%% under %.0f ms, slowest %.0f ms", times[100], times[180], times[199]))
        let log = Log(), t = Date(), fresh = audio(l)
        async let work: Void = fresh.prepare(rows) { log.add($0, $1) }
        // Listening while that runs.
        var busy: [Double] = []
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            let r = packed[Int(g.next() * Double(packed.count))], t = Date()
            _ = try await fresh.clip(r); busy.append(-t.timeIntervalSinceNow * 1000)
        }
        try await work
        let count = Dictionary(grouping: log.state.found.values) { $0 }.mapValues(\.count)
        print(String(format: "BANKS all %d rows in %.0f s, first sound meanwhile: median %.0f ms, slowest %.0f ms", log.state.done, -t.timeIntervalSinceNow, busy.sorted()[25], busy.max()!))
        print("BANKS compressed \(packed.count) rows, by sides: proved \(count[.proved] ?? 0) recovered \(count[.recovered] ?? 0) check \(count[.check] ?? 0)")
        XCTAssertEqual(log.state.done, rows.count); XCTAssertEqual(Set(log.state.found.keys), Set(packed.flatMap { [$0.left] + ($0.right.map { [$0] } ?? []) }.filter { l[$0].encoding == .compressed8 }))
    }
}
