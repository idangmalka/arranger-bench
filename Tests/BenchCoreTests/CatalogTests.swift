import CryptoKit
import XCTest
@testable import BenchCore

/// A made-up library. Samples are dealt out to the banks one by one, as a keyboard does it.
struct Shelf {
    struct S { var name: String, id: UInt64, frames = 1000, rate = 44100, loop = 0, encoding = BankSample.Encoding.pcm16Little }
    var banks: [[S?]]
    init(banks n: Int, _ s: [S?]) { banks = Array(repeating: [], count: n); for (i, x) in s.enumerated() { banks[i % n].append(x) } }

    /// Group and clock, with a tail that must never matter.
    static func id(_ group: Int, _ clock: Int, _ tail: Int = 0) -> UInt64 {
        let c = UInt64(clock & 0xFFFF)
        return UInt64(group) << 48 | (c & 0xFF) << 40 | (c >> 8) << 32 | UInt64(truncatingIfNeeded: clock &* 2654435761 &+ tail) & 0xFFFF_FFFF
    }
    func library(without gone: Set<Int> = []) -> BankLibrary {
        BankLibrary(banks: banks.indices.filter { !gone.contains($0) }.map { b in
            BankIndex(url: URL(fileURLWithPath: String(format: "/none/RAM%02d.PCM", b + 1)), stamp: FileStamp(size: 0, modified: 0), samples: banks[b].enumerated().compactMap { slot, s in
                s.map { BankSample(name: $0.name, slot: slot, id: $0.id, encoding: $0.encoding, rate: $0.rate, frames: $0.frames, loopStart: $0.loop, loopEnd: $0.frames - 1, chunk: 0, audio: 90, audioBytes: $0.frames * 2) }
            }, missing: [])
        }, failures: [])
    }
}
private typealias S = Shelf.S
private func id(_ g: Int, _ c: Int, _ t: Int = 0) -> UInt64 { Shelf.id(g, c, t) }

final class CatalogTests: XCTestCase {
    // MARK: Names

    func testSides() {
        func check(_ name: String, _ stem: String?, _ side: RecordingName.Side = .left, shown: String? = nil, line: UInt = #line) {
            let s = RecordingName.split(name) ?? RecordingName.inner(name)
            XCTAssertEqual(s?.stem, stem, line: line)
            if let s { XCTAssertEqual(s.side, side, line: line); XCTAssertEqual(RecordingName.display(s.stem), shown ?? stem, line: line) }
        }
        check("Strings L", "Strings ", shown: "Strings"); check("StringsR", "Strings", .right); check("Pad-L", "Pad-", shown: "Pad"); check("Pad_R", "Pad_", .right, shown: "Pad")
        check("Beat(05L)", "Beat(05)"); check("Beat(05R)", "Beat(05)", .right); check("Lute q-7(L)", "Lute q-7()", shown: "Lute q-7")
        check("7:7L", "7:7"); check("-077          -L", "-077          -", shown: "-077")
        check("Choir -L 3", "Choir -| 3", shown: "Choir 3"); check("Choir -R 3", "Choir -| 3", .right, shown: "Choir 3")
        check("Break xyL(03)", "Break xy|(03)", shown: "Break xy(03)"); check("Long Brass No_Le", "Long Brass No_|", shown: "Long Brass No"); check("Long Brass No_Ri", "Long Brass No_|", .right, shown: "Long Brass No")
        check("כינור L", "כינור ", shown: "כינור")
        for n in ["L", "R", "L)", ")", "", "Strings", "Strings l", "Kick 3", "Vol2", "BELL 3", "Small_Le", "Oud (3)"] { check(n, nil) }
        for n in ["Bell L", "BellR", "Tom_L", "Beat(05L)", "Oud (R)", "7:7L", "כינורL"] { XCTAssertTrue(RecordingName.showsASide(n), n) }
        for n in ["Big BELL", "SNR", "Dist GTR", "Tom FL", "Hit (GTR)", "L", "R)"] { XCTAssertFalse(RecordingName.showsASide(n), n) }
    }

    func testNotesVelocitiesAndSlices() {
        func check(_ name: String, _ kind: RecordingName.Kind, _ title: String, note: Int? = nil, velocity: Int? = nil, number: Int? = nil, line: UInt = #line) {
            let n = RecordingName(name, isCut: name.utf8.count == 16)
            XCTAssertEqual(n.kind, kind, line: line); XCTAssertEqual(n.title, title, line: line)
            XCTAssertEqual(n.note, note, line: line); XCTAssertEqual(n.velocity, velocity, line: line); XCTAssertEqual(n.number, number, line: line)
        }
        check("Oud C4", .note, "Oud", note: 60); check("Oud c#4", .note, "Oud", note: 61); check("Oud Bb3", .note, "Oud", note: 58); check("Oud H3", .note, "Oud", note: 59); check("Oud b3", .note, "Oud", note: 59)
        check("Oud Cb4", .note, "Oud", note: 71); check("Oud-C-1", .note, "Oud", note: 0); check("Oud-C-3", .note, "Oud", note: 48); check("A#-1-40-QWER", .note, "", note: 10, velocity: 40)
        check("Tap_060_c3", .note, "Tap", note: 60); check("Tap_061_c3", .note, "Tap_061", note: 48); check("-060", .note, "", note: 60); check("-060          -", .note, "", note: 60)
        check("Lead-A2-V127-D7K", .note, "Lead", note: 45, velocity: 127); check("Lead-A2-127", .note, "Lead", note: 45, velocity: 127); check("Lead A2 v64", .note, "Lead", note: 45, velocity: 64)
        check("Longer Lead-A2-V", .note, "Longer Lead", note: 45); check("Longer Nm-A2-V12", .note, "Longer Nm", note: 45); check("Longer N-A2-V127", .note, "Longer N", note: 45, velocity: 127)
        check("Bass-D2-ff", .note, "Bass ff", note: 38); check("01 C3", .note, "", note: 48); check("Pad A9", .note, "Pad", note: 117); check("Pad E 4", .note, "Pad", note: 64)
        check("Beat(05)", .slice, "Beat", number: 5); check("Beat (12)", .slice, "Beat", number: 12); check("d5 wobble(00)", .slice, "d5 wobble", number: 0); check("Beat(5)", .other, "Beat", number: 5)
        check("Kick 12", .other, "Kick", number: 12); check("Kick-7Q2X", .other, "Kick"); check("Kick-FULL", .other, "Kick-FULL"); check("7db4", .other, "7db", number: 4); check("Track C12", .other, "Track C", number: 12)
        check("", .other, ""); check("99999999999999999999", .other, "99999999999999999999"); check("Beat(99999999999999999999)", .other, "Beat(99999999999999999999)"); check("נגן C4", .note, "נגן", note: 60)
        // Nothing a damaged name holds may trap.
        var seed: UInt64 = 5
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        let bits = Array("CcHb#-+ _()()LRVv0129.|".utf8) + [0xFF, 0xD7, 0]
        for _ in 0..<20_000 {
            let n = String(decoding: (0..<random(18)).map { _ in bits[random(bits.count)] }, as: UTF8.self)
            for s in [n] + [RecordingName.split(n)?.stem, RecordingName.inner(n)?.stem].compactMap({ $0 }) {
                let r = RecordingName(s, isCut: true); XCTAssertTrue((0...127).contains(r.note ?? 0), s); XCTAssertTrue((1...127).contains(r.velocity ?? 1), s); _ = RecordingName.display(s)
            }
        }
    }

    // MARK: Pairs

    func testPairsAcrossBanks() {
        let c = Catalog.build(Shelf(banks: 3, [S(name: "Oud R", id: id(7, 150)), S(name: "Oud L", id: id(7, 100)), S(name: "Beat(05L)", id: id(7, 300)), S(name: "Hit", id: id(7, 400)), S(name: "Beat(05R)", id: id(7, 350)),
                                               S(name: "Ney L", id: id(7, 500)), S(name: "Oud L", id: id(7, 600), frames: 1001, rate: 48000), S(name: "Big BELL", id: id(7, 700)), S(name: "Duo", id: 0, encoding: .stereo16)]).library())
        func row(_ n: String) -> Recording { c.recordings.first { $0.name == n }! }
        XCTAssertEqual(c.recordings.count, 7)
        XCTAssertEqual(row("Oud").pairing, .pair); XCTAssertEqual(row("Oud").left, SampleRef(bank: 1, sample: 0)); XCTAssertEqual(row("Oud").right, SampleRef(bank: 0, sample: 0)); XCTAssertEqual(row("Oud").id, row("Oud").left)
        XCTAssertEqual(row("Beat(05)").pairing, .pair); XCTAssertEqual(row("Beat(05)").slice, 5)
        XCTAssertEqual(row("Hit").pairing, .mono); XCTAssertEqual(row("Ney L").pairing, .otherSideMissing); XCTAssertEqual(row("Duo").pairing, .twoChannel); XCTAssertTrue(row("Duo").isStereo)
        XCTAssertEqual(row("Big BELL").pairing, .mono, "a word, not a side"); XCTAssertEqual(c.recordings.filter { $0.pairing == .otherSideMissing }.count, 2)
    }

    func testNearlyEqualSides() {
        func one(_ a: S, _ b: S) -> [Recording] { Catalog.build(Shelf(banks: 2, [a, b]).library()).recordings }
        let l = S(name: "Oud L", id: id(7, 1), loop: 20)
        XCTAssertEqual(one(l, S(name: "Oud R", id: id(7, 9), loop: 24)).map(\.pairing), [.pair])
        XCTAssertEqual(one(l, S(name: "Oud R", id: id(7, 9), frames: 1002)).map(\.frames), [1002])
        for other in [S(name: "Oud R", id: id(8, 9), frames: 1002), S(name: "Oud R", id: id(7, 9), frames: 1003), S(name: "Oud R", id: id(7, 9), rate: 48000, loop: 20), S(name: "Oud R", id: id(7, 9), loop: 20, encoding: .compressed8), S(name: "oud R", id: id(7, 9), loop: 20)] {
            XCTAssertEqual(one(l, other).map(\.pairing), [.otherSideMissing, .otherSideMissing])
        }
        XCTAssertEqual(one(S(name: "Pad -L 3", id: id(7, 1)), S(name: "Pad -R 3", id: id(7, 9))).map(\.pairing), [.pair])
    }

    func testCopiesFoldOnlyWithFingerprints() {
        let lib = Shelf(banks: 2, [S(name: "Oud L", id: id(7, 1)), S(name: "Oud R", id: id(7, 9)), S(name: "Oud L", id: id(7, 1, 5)), S(name: "Oud R", id: id(7, 9, 5)), S(name: "Tar", id: id(7, 30)), S(name: "Tar", id: id(7, 40), loop: 5), S(name: "Rik", id: id(7, 41))]).library(), r = lib.refs
        let quick = Catalog.build(lib)
        XCTAssertEqual(quick.recordings.map(\.pairing), [.probablePair, .probablePair, .mono, .mono, .mono])
        var prints: [SampleRef: UInt64] = [:]
        for x in r { prints[x] = ["Oud L": 1, "Oud R": 2][lib[x].name] ?? 3 }
        var full = Catalog.build(lib, fingerprints: prints)
        // A different loop or name keeps its own line even with equal audio.
        XCTAssertEqual(full.recordings.map(\.pairing), [.pair, .mono, .mono, .mono])
        XCTAssertEqual(full.recordings[0].copies, [SampleRef(bank: 0, sample: 1), SampleRef(bank: 1, sample: 1)])
        XCTAssertTrue(Set(full.recordings.map(\.id)).isSubset(of: quick.recordings.map(\.id)))
        full.separate(full.recordings[0].id)
        XCTAssertEqual([full.recordings[0], full.recordings.last!].map(\.copies), [[SampleRef(bank: 0, sample: 1)], [SampleRef(bank: 1, sample: 1)]])
    }

    func testSeveralCandidates() {
        // Three takes. Clocks and order say 1-1, 2-2, 3-3; the sound says otherwise.
        let s = (0..<3).map { S(name: "Hit L", id: id(7, 1000 * $0)) } + (0..<3).map { S(name: "Hit R", id: id(7, 1000 * $0 + 50)) }, lib = Shelf(banks: 6, s).library()
        func partners(_ c: Catalog) -> [Int] { XCTAssertEqual(c.recordings.map(\.pairing), [.probablePair, .probablePair, .probablePair]); return c.recordings.map { $0.right!.bank - 3 } }
        XCTAssertEqual(partners(.build(lib)), [0, 1, 2])
        XCTAssertEqual(partners(.build(lib, likeness: { ($0.bank + 1) % 3 == $1.bank - 3 ? 1.2 : 0.2 })), [1, 2, 0])
        XCTAssertEqual(partners(.build(lib, likeness: { ($0.bank + 1) % 3 == $1.bank - 3 ? 0.25 : 0.2 })), [0, 1, 2], "too close to call")
        XCTAssertEqual(partners(.build(lib, likeness: { a, _ in a.bank == 0 ? nil : 1 })), [0, 1, 2], "unreadable audio")
        // The same with more right sides than left ones.
        let two = Shelf(banks: 3, [S(name: "Hit L", id: id(7, 0)), S(name: "Hit R", id: id(7, 10)), S(name: "Hit R", id: id(7, 900))]).library()
        XCTAssertEqual(Catalog.build(two, likeness: { _, r in r.bank == 2 ? 1.5 : 0.1 }).recordings.map(\.right?.bank), [2, nil])
        XCTAssertEqual(Catalog.build(two).recordings.map(\.right?.bank), [1, nil])
        // Beyond 4,000 ticks the clock is no guide, and the nearest place in the banks is.
        let far = Shelf(banks: 5, [S(name: "Hit L", id: id(7, 0)), S(name: "Hit R", id: id(7, 9000)), S(name: "x", id: id(7, 1)), S(name: "Hit R", id: id(7, 6000)), S(name: "Hit L", id: id(7, 0))]).library()
        XCTAssertEqual(Catalog.build(far).recordings.filter { $0.name == "Hit" }.map(\.right?.bank), [1, 3])
    }

    func testClockWraps() {
        // The first left side was made just before the clock started again.
        let lib = Shelf(banks: 4, [S(name: "Hit L", id: id(7, 65500)), S(name: "Hit L", id: id(7, 3000)), S(name: "Hit R", id: id(7, 3050)), S(name: "Hit R", id: id(7, 40))]).library()
        XCTAssertEqual(Catalog.build(lib).recordings.map(\.right?.bank), [3, 2])
        // Names without room for a side: the earlier one is the left.
        let cut = Catalog.build(Shelf(banks: 2, [S(name: "A Very Long Name", id: id(7, 30)), S(name: "A Very Long Name", id: id(7, 65500))]).library()).recordings
        XCTAssertEqual(cut.count, 1); XCTAssertEqual(cut[0].left.bank, 1); XCTAssertEqual(cut[0].pairing, .probablePair)
        // Too far apart to tell, so the order stands.
        XCTAssertEqual(Catalog.build(Shelf(banks: 2, [S(name: "A Very Long Name", id: id(7, 30000)), S(name: "A Very Long Name", id: id(7, 20000))]).library()).recordings.map(\.left.bank), [0])
        XCTAssertEqual(Catalog.build(Shelf(banks: 3, (0..<3).map { S(name: "Same", id: id(7, $0)) }).library()).recordings.count, 3, "three are takes, not sides")
    }

    func testIdsThatHoldNanoseconds() {
        func at(_ ms: Double) -> UInt64 { 0x1234_5678_0000_0000 + UInt64(ms * 1e6) }
        let lib = Shelf(banks: 4, [S(name: "Hit L", id: at(100)), S(name: "Hit L", id: at(3000)), S(name: "Hit R", id: at(3002)), S(name: "Hit R", id: at(103))]).library()
        XCTAssertEqual(Catalog.build(lib).recordings.map(\.right?.bank), [3, 2])
    }

    func testTwoTakesThatShareOneSide() {
        // The left sides are equal, the right ones are not. Both recordings stay stereo, whichever side is shared.
        for (a, b) in [("L", "R"), ("R", "L")] {
            let lib = Shelf(banks: 4, [S(name: "Hit \(a)", id: id(7, 0)), S(name: "Hit \(b)", id: id(7, 10)), S(name: "Hit \(a)", id: id(7, 2000)), S(name: "Hit \(b)", id: id(7, 2010))]).library()
            let print: [UInt64] = [1, 2, 1, 3], prints = Dictionary(uniqueKeysWithValues: lib.refs.map { ($0, print[$0.bank]) })
            let c = Catalog.build(lib, fingerprints: prints)
            XCTAssertEqual(c.recordings.map(\.pairing), [.probablePair, .probablePair]); XCTAssertEqual(Set(c.recordings.map { Set([$0.left.bank, $0.right!.bank]) }), [[0, 1], [2, 3]]); XCTAssertEqual(c.recordings.flatMap(\.copies), [])
            XCTAssertEqual(c.recordings.map(\.id), Catalog.build(lib).recordings.map(\.id))
        }
        // One copy more than there are partners stays a copy.
        let lib = Shelf(banks: 5, ["L", "R", "L", "R", "L"].enumerated().map { S(name: "Hit \($1)", id: id(7, 1000 * $0)) }).library(), print: [UInt64] = [1, 2, 1, 3, 1]
        let c = Catalog.build(lib, fingerprints: Dictionary(uniqueKeysWithValues: lib.refs.map { ($0, print[$0.bank]) }))
        XCTAssertEqual(c.recordings.count, 2); XCTAssertEqual(c.recordings.flatMap(\.copies).count, 1); XCTAssertTrue(c.recordings.allSatisfy(\.isStereo))
    }

    func testOneClearTakeAmongSeveral() {
        // The sound knows the partner of the first take only. The clock says 1-1, 2-2, 3-3.
        let s = (0..<3).map { S(name: "Hit L", id: id(7, 1000 * $0)) } + (0..<3).map { S(name: "Hit R", id: id(7, 1000 * $0 + 50)) }, lib = Shelf(banks: 6, s).library()
        func partners(_ f: @escaping (Int, Int) -> Double) -> [Int] { Catalog.build(lib, likeness: { f($0.bank, $1.bank - 3) }).recordings.map { $0.right!.bank - 3 } }
        XCTAssertEqual(partners { l, r in l == 0 ? (r == 2 ? 1.9 : 0.1) : 0.5 }, [2, 1, 0])
        XCTAssertEqual(partners { l, r in r == 0 ? (l == 2 ? 1.9 : 0.1) : 0.5 }, [2, 1, 0], "clear from the right side")
        XCTAssertEqual(partners { l, r in l == 0 ? (r == 2 ? 0.7 : 0.5) : 0.5 }, [0, 1, 2])
    }

    func testOneIdUsedTwice() {
        let lib = Shelf(banks: 2, [S(name: "Kick", id: 5), S(name: "Clap", id: 5, frames: 700), S(name: "Tom", id: 6), S(name: "Tom", id: 6, frames: 900)]).library()
        XCTAssertEqual(Set(Catalog.build(lib).recordings.map(\.id)).count, 4)
        var map = KorgKeyMap(layout: .pa4x)
        map.samples = [.init(id: 5, name: "Clap", root: 60, rate: 44100), .init(id: 6, name: "Tom", root: 60, rate: 44100), .init(id: 5, name: "Kick", root: 60, rate: 22050)]
        map.multisamples = [.init(id: 1, name: "Set", zones: (0..<3).map { .init(sample: $0, low: 40 * $0, high: 40 * $0 + 39, root: 60, tune: 0, level: 0) })]
        let c = Catalog.build(lib, keyMap: map), g = c.groups.first { $0.kind == .keyMap }!
        XCTAssertEqual(g.members.map { c.recordings[$0].name }, ["Clap"]); XCTAssertEqual(c.missingSamples(in: g), 2, "two that cannot be told apart, and one of another rate")
    }

    func testMissingBanksAndSlots() {
        let shelf = Shelf(banks: 5, (0..<40).map { S(name: "Oud C\($0 % 8) \($0 % 2 == 0 ? "L" : "R")x\($0)", id: id(7, $0)) })
        XCTAssertEqual(Catalog.build(shelf.library(without: [2])).missingBanks, ["RAM03.PCM"])
        XCTAssertEqual(Catalog.build(shelf.library(without: [0])).missingBanks, ["RAM01.PCM"])
        XCTAssertEqual(Catalog.build(shelf.library()).missingBanks, []); XCTAssertEqual(Catalog.build(shelf.library(without: [0, 1, 2, 3])).missingBanks, [])
        // A bank that is there but cannot be read is not missing.
        var part = shelf.library(without: [2])
        part = BankLibrary(banks: part.banks, failures: [(URL(fileURLWithPath: "/none/RAM03.PCM"), FormatError("no"))])
        XCTAssertEqual(Catalog.build(part).missingBanks, [])
        // Places follow the slot, so damaged entries and lost banks do not shift the others.
        let holes = Shelf(banks: 3, [nil, S(name: "b", id: 1), S(name: "c", id: 2), S(name: "d", id: 3), nil, S(name: "f", id: 4)]).library()
        XCTAssertEqual(Entry.all(holes, [:]).map(\.place), [1, 2, 3, 5])
        XCTAssertEqual(Entry.bankNumbers(["RAM1", "RAM10", "RAM2"].map { URL(fileURLWithPath: "/x/\($0).PCM") }), [1, 10, 2])
        XCTAssertEqual(Entry.bankNumbers(["kick", "RAM10"].map { URL(fileURLWithPath: "/x/\($0).PCM") }), [1, 2])
        XCTAssertEqual(Catalog.build(BankLibrary(banks: [], failures: [])).recordings, [])
    }

    // MARK: Groups

    func testInstrumentsSlicesAndFolders() {
        var s: [S?] = []
        for n in 0..<6 { for side in ["L", "R"] { s.append(S(name: "Oud \(["C", "E", "G"][n % 3])\(3 + n / 3)\(side)", id: id(7, 100 + 40 * n + (side == "R" ? 900 : 0)))) } }
        for n in 0..<8 where n != 5 { s.append(S(name: String(format: "Beat(%02d)", n), id: id(8, 50 * n))) }
        for n in 0..<4 { s.append(S(name: "Kick \(n)", id: id(9, n))) }
        for n in 0..<3 { s.append(S(name: "<New Rec>", id: id(9, 100 + n), frames: 100 + n)) }
        s += [S(name: "Lone C4", id: id(3, 1)), S(name: "Lone D4", id: id(3, 2))]
        let c = Catalog.build(Shelf(banks: 4, s).library())
        XCTAssertEqual(c.groups.map(\.kind), [.instrument, .slices, .folder, .unnamed]); XCTAssertEqual(c.groups.map(\.name), ["Oud", "Beat", "Kick", "Unnamed"])
        XCTAssertEqual(c.groups[0].members.map { c.recordings[$0].note }, [48, 52, 55, 60, 64, 67]); XCTAssertTrue(c.groups[0].members.allSatisfy { c.recordings[$0].pairing == .pair })
        XCTAssertEqual(c.groups[1].members.map { c.recordings[$0].slice }, [0, 1, 2, 3, 4, 6, 7]); XCTAssertEqual(c.groups[1].missing, [5]); XCTAssertFalse(c.canRebuild(c.groups[1]))
        XCTAssertEqual(Set(c.groups.map(\.id)).count, 4)
    }

    func testTwoLoopsWithOneName() {
        // Two loops of the same name, made one after the other across the end of the clock.
        let s = (0..<12).map { S(name: String(format: "A(%02d)", $0 % 6), id: id(8, 65400 + 60 * $0 + ($0 >= 6 ? 5000 : 0)), frames: 1000 + $0) }
        let c = Catalog.build(Shelf(banks: 5, s).library()), g = c.groups.filter { $0.kind == .slices }
        XCTAssertEqual(g.count, 2)
        for x in g { XCTAssertEqual(x.members.map { c.recordings[$0].slice }, Array(0..<6)); XCTAssertEqual(x.missing, []); XCTAssertTrue(c.canRebuild(x)); let p = x.members.map { $0 / 6 }; XCTAssertEqual(Set(p).count, 1) }
    }

    func testKeyMapGroups() {
        let lib = Shelf(banks: 3, [S(name: "Oud C3 L", id: 11), S(name: "Oud C3 R", id: 12), S(name: "Oud C4 L", id: 13), S(name: "Oud C4 R", id: 14), S(name: "Hit A", id: 15), S(name: "Hit B", id: 16), S(name: "Oud D3", id: id(9, 1)), S(name: "Oud E3", id: id(9, 2)), S(name: "Oud F3", id: id(9, 3))]).library()
        var map = KorgKeyMap(layout: .pa4x)
        map.samples = [11, 12, 13, 14, 15, 16, 99].map { .init(id: $0, name: "", root: 60, rate: 44100) }
        func zones(_ a: Int, _ b: Int) -> [KorgKeyMap.Zone] { [.init(sample: a, low: 0, high: 53, root: 47, tune: -5, level: 9), .init(sample: b, low: 54, high: 70, root: 61, tune: 0, level: 0), .init(sample: nil, low: 71, high: 80, root: 60), .init(sample: a, low: 81, high: 127, root: 90, tune: 0, level: 0)] }
        map.multisamples = [.init(id: 1, name: "Oud-L", zones: zones(0, 2)), .init(id: 2, name: "Oud-R", zones: zones(1, 3)), .init(id: 3, name: "Gone", zones: [.init(sample: 6, low: 0, high: 127, root: 60)]), .init(id: 4, name: "Half", zones: [.init(sample: 6, low: 0, high: 9, root: 60), .init(sample: 4, low: 10, high: 127, root: 60)])]
        map.drums = [.init(id: 5, name: "Hit", left: 4, right: 5)]
        var c = Catalog.build(lib, keyMap: map)
        XCTAssertEqual(c.recordings.first { $0.left == SampleRef(bank: 1, sample: 1) }?.right, SampleRef(bank: 2, sample: 1), "the drum says which sides belong together")
        XCTAssertEqual(c.groups.filter { $0.kind == .keyMap }.map(\.name), ["Half", "Oud"]); XCTAssertEqual(c.groups.filter { $0.kind == .instrument }.count, 1, "samples outside the key map are still guessed")
        let g = c.groups[1]
        XCTAssertEqual(g.members.count, 2); XCTAssertEqual(c.missingSamples(in: c.groups[0]), 1); XCTAssertEqual(c.missingSamples(in: g), 0)
        var clips: [SampleRef: Zone] = [:]
        for i in g.members { clips[c.recordings[i].id] = Zone(name: c.recordings[i].name, sampleRate: 44100, channels: [[0, 0], [0, 0]]) }
        for round in 0..<2 {
            let m = c.zones(for: g, clips: clips)
            XCTAssertEqual(m.count, 1); XCTAssertEqual(m[0].zones.map { [$0.low, $0.high, $0.root, $0.tune, $0.korgLevel] }, [[0, 53, 47, -5, 9], [54, 70, 61, 0, 0], [81, 127, 90, 0, 0]])
            XCTAssertEqual(Set(m[0].zones.map(\.id)).count, 3)
            if round == 0 { c.swapSides(c.recordings[g.members[0]].id) }
        }
        XCTAssertEqual(c.zones(for: c.groups[0], clips: [:]), [])
    }

    /// One multisample per name, with a key range for each sample.
    private func keyMap(_ ids: [UInt64], _ m: [(name: String, samples: [Int])]) -> KorgKeyMap {
        var map = KorgKeyMap(layout: .pa4x)
        map.samples = ids.map { .init(id: $0, name: "", root: 60, rate: 44100) }
        map.multisamples = m.enumerated().map { n, x in .init(id: UInt64(n + 1), name: x.name, zones: x.samples.enumerated().map { .init(sample: $1, low: 10 * $0, high: 10 * $0 + 9, root: 60, tune: 0, level: 0) }) }
        return map
    }

    func testKeyMapThatNamesACopy() {
        let lib = Shelf(banks: 3, [S(name: "Tar", id: 11), S(name: "Tar", id: 12), S(name: "Oud", id: 13)]).library(), print: [UInt64] = [1, 1, 2]
        let prints = Dictionary(uniqueKeysWithValues: lib.refs.map { ($0, print[$0.bank]) }), map = keyMap([11, 12, 13], [("One", [0]), ("Two", [1, 2]), ("Three", [1])])
        for c in [Catalog.build(lib, keyMap: map), Catalog.build(lib, keyMap: map, fingerprints: prints)] {
            XCTAssertEqual(c.recordings.count, 2)
            let g = c.groups.filter { $0.kind == .keyMap }
            XCTAssertEqual(g.map(\.name), ["One", "Three", "Two"]); XCTAssertEqual(g.map(\.members.count), [1, 1, 2]); XCTAssertEqual(g.map { c.missingSamples(in: $0) }, [0, 0, 0])
            var clips: [SampleRef: Zone] = [:]
            for r in c.recordings { clips[r.id] = Zone(name: r.name, sampleRate: 44100, channels: [[1]]) }
            XCTAssertEqual(g.map { c.zones(for: $0, clips: clips)[0].zones.count }, [1, 1, 2])
        }
    }

    func testKeyMapThatNamesTheCopiesOfBothSides() {
        // Saved twice. The key map means the second time, in two multisamples and a drum.
        let lib = Shelf(banks: 4, [S(name: "Oud L", id: 11), S(name: "Oud R", id: 12), S(name: "Oud L", id: 13), S(name: "Oud R", id: 14)]).library(), print: [UInt64] = [1, 2, 1, 2]
        var map = keyMap([13, 14, 12], [("A-L", [0]), ("A-R", [1]), ("B-L", [0]), ("B-R", [2])])
        map.drums = [.init(id: 9, name: "Hit", left: 0, right: 1)]
        let c = Catalog.build(lib, keyMap: map, fingerprints: Dictionary(uniqueKeysWithValues: lib.refs.map { ($0, print[$0.bank]) }))
        XCTAssertEqual(c.recordings.map(\.pairing), [.pair]); XCTAssertEqual(c.recordings[0].copies.count, 2); XCTAssertEqual(c.recordings[0].id, SampleRef(bank: 0, sample: 0))
        XCTAssertEqual(c.groups.filter { $0.kind == .keyMap }.map(\.members), [[0], [0]])
        let z = c.zones(for: c.groups[0], clips: [c.recordings[0].id: Zone(name: "x", sampleRate: 44100, channels: [[1], [2]])])
        XCTAssertEqual(z[0].zones.map(\.channels), [[[1], [2]]])
    }

    /// Clips that hold the number of their bank, so that a test sees which sample went where.
    private func numbered(_ c: Catalog, _ lib: BankLibrary) -> [SampleRef: Zone] {
        Dictionary(uniqueKeysWithValues: c.recordings.map { r in (r.id, Zone(name: r.name, sampleRate: r.rate, channels: ([r.left] + (r.right.map { [$0] } ?? [])).map { [Float](repeating: Float($0.bank), count: lib[$0].frames) })) })
    }

    func testKeyMapKeepsBothSides() {
        func sound(_ s: [S], _ map: KorgKeyMap, _ change: (inout Catalog) -> Void = { _ in }) -> [(name: String, sides: [[Float]], lost: Int)] {
            let lib = Shelf(banks: s.count, s).library()
            var c = Catalog.build(lib, keyMap: map)
            change(&c)
            // As the window does it: only the audio of the members is loaded.
            return c.groups.filter { $0.kind == .keyMap }.map { g in
                let clips = numbered(c, lib).filter { k, _ in g.members.contains { c.recordings[$0].id == k } }
                return (g.name, c.zones(for: g, clips: clips).flatMap(\.zones).map { z in z.channels.map { $0[0] } }, c.missingSamples(in: g))
            }
        }
        // The lengths differ too much for a pair by name, but the key map says that they belong together.
        let uneven = sound([S(name: "Oud C3 L", id: 11), S(name: "Oud C3 R", id: 12, frames: 1010)], keyMap([11, 12], [("Oud-L", [0]), ("Oud-R", [1])]))
        XCTAssertEqual(uneven.map(\.name), ["Oud"]); XCTAssertEqual(uneven[0].sides, [[0, 1]]); XCTAssertEqual(uneven[0].lost, 0)
        // One left sample with two right ones, also after the person took the stereo recording apart.
        let three = [S(name: "Oud C3 L", id: 11), S(name: "Oud C3 R", id: 12), S(name: "Oud C3 R", id: 13)], shared = keyMap([11, 12, 13], [("Oud-L", [0, 0]), ("Oud-R", [1, 2])])
        XCTAssertEqual(sound(three, shared)[0].sides, [[0, 1], [0, 2]]); XCTAssertEqual(sound(three, shared)[0].lost, 0)
        XCTAssertEqual(sound(three, shared) { $0.separate($0.recordings[0].id) }[0].sides, [[0, 1], [0, 2]])
        // The right sample is in none of the banks. Another one with a fitting name must not take its place.
        let gone = sound(three, keyMap([11, 99], [("Oud-L", [0]), ("Oud-R", [1])]))
        XCTAssertEqual(gone[0].sides, [[0]]); XCTAssertEqual(gone[0].lost, 1)
        XCTAssertEqual(sound(three, keyMap([99, 12], [("Oud-L", [0]), ("Oud-R", [1])]))[0].sides, [[1]])
        // Two rates, or two loops of different length, cannot play as one.
        for (l, r) in [(S(name: "a", id: 11), S(name: "b", id: 12, rate: 48000)), (S(name: "a", id: 11, loop: 9), S(name: "b", id: 12, frames: 1010, loop: 9))] {
            var map = keyMap([11, 12], [("Oud-L", [0]), ("Oud-R", [1])]); map.samples[1].rate = r.rate
            let two = sound([l, r], map)
            XCTAssertEqual(two.map(\.name), ["Oud-L", "Oud-R"]); XCTAssertEqual(two.map(\.sides), [[[0]], [[1]]])
        }
    }

    func testLoopsStayWholeBesideAKeyMap() {
        let lib = Shelf(banks: 3, (0..<8).map { S(name: String(format: "Beat(%02d)", $0), id: id(8, 50 * $0 + 1)) }).library(), ids = (0..<8).map { id(8, 50 * $0 + 1) }
        let c = Catalog.build(lib, keyMap: keyMap(ids, [("Kit", [0, 1, 3])])), g = c.groups.first { $0.kind == .slices }!
        XCTAssertEqual(c.groups.count, 2); XCTAssertEqual(g.members.map { c.recordings[$0].slice }, Array(0..<8)); XCTAssertEqual(g.missing, []); XCTAssertTrue(c.canRebuild(g))
    }

    func testOnlyACertainLoopCanBeRebuilt() {
        func loops(_ s: [S]) -> (Catalog, [RecordingGroup]) { let c = Catalog.build(Shelf(banks: 5, s).library()); return (c, c.groups.filter { $0.kind == .slices }) }
        let (gaps, a) = loops([1990, 1991, 1995, 1999].enumerated().map { S(name: "Beat(\($1))", id: id(8, 50 * $0)) })
        XCTAssertEqual(a.map(\.missing), [[1992, 1993, 1994, 1996, 1997, 1998]]); XCTAssertFalse(gaps.canRebuild(a[0]))
        // Too far apart to list every number, but still not whole.
        let (wide, w) = loops([0, 1, 90_000_000].enumerated().map { S(name: "Beat(\(String(format: "%02d", $1)))", id: id(8, 50 * $0)) })
        XCTAssertEqual(w.count, 1); XCTAssertFalse(wide.canRebuild(w[0]))
        let (row, b) = loops((1990..<1994).map { S(name: "Beat(\($0))", id: id(8, 50 * $0)) })
        XCTAssertEqual(b.map(\.missing), [[]]); XCTAssertTrue(row.canRebuild(b[0]))
        // Two loops of one name and length: every partner is a guess.
        let (twice, t) = loops((0..<24).map { S(name: String(format: "A(%02d%@)", $0 % 12 / 2, $0 % 2 == 0 ? "L" : "R"), id: id(8, 50 * $0 + ($0 >= 12 ? 5000 : 0))) })
        XCTAssertEqual(t.count, 2); XCTAssertTrue(twice.recordings.allSatisfy { $0.pairing == .probablePair }); for g in t { XCTAssertEqual(g.missing, []); XCTAssertFalse(twice.canRebuild(g)) }
    }

    func testZonesTakeTheOctaveFromTheSound() {
        func tone(_ note: Double) -> Zone { let f = 440 * pow(2, (note - 69) / 12); return Zone(name: "x", sampleRate: 44100, channels: [(0..<22050).map { i in Float(0.5 * sin(2 * .pi * f * Double(i) / 44100) + 0.2 * sin(4 * .pi * f * Double(i) / 44100)) }]) }
        // The names count from C3 = 60, so everything sounds an octave above what they say. One is out of line.
        var s: [S?] = []
        for n in ["C3", "E3", "G3", "C4"] { for v in [60, 127] where n != "C4" || v == 127 { s.append(S(name: "Oud \(n) V\(v)", id: id(7, 10 * s.count))) } }
        let c = Catalog.build(Shelf(banks: 2, s).library()), g = c.groups[0]
        var clips: [SampleRef: Zone] = [:]
        for i in g.members { clips[c.recordings[i].id] = tone(Double(c.recordings[i].note! + (i == 2 ? 24 : 12)) + 0.1) }
        let m = c.zones(for: g, clips: clips)[0]
        XCTAssertEqual(m.zones.count, 7); XCTAssertEqual(Set(m.zones.map(\.root)), [60, 64, 67, 72])
        for k in 0..<128 { for v in [1, 60, 61, 127] { XCTAssertEqual(m.zones.filter { $0.low <= k && $0.high >= k && $0.velLow <= v && $0.velHigh >= v }.count, 1, "key \(k), velocity \(v)") } }
        XCTAssertEqual(Catalog.octave([]), 0); XCTAssertEqual(Catalog.octave([-12.2, -11.9, 0, -12]), -12); XCTAssertEqual(Catalog.octave([5, 5.9, 5.8]), 0)
        // Folders and slices get a key each.
        let many = Catalog.build(Shelf(banks: 2, (0..<130).map { S(name: "Kick \($0)", id: id(7, $0)) }).library()), f = many.groups[0]
        var hits: [SampleRef: Zone] = [:]
        for r in many.recordings { hits[r.id] = Zone(name: r.name, sampleRate: 44100, channels: [[0]]) }
        let kit = many.zones(for: f, clips: hits)
        XCTAssertEqual(kit.map(\.zones.count), [128, 2]); XCTAssertEqual(kit[0].zones[0].root, 36); XCTAssertEqual(kit[0].zones[1].name, "Kick 1"); XCTAssertEqual(kit[1].name, "Kick 2")
    }

    // MARK: Search and corrections

    func testSearch() {
        var c = Catalog.build(Shelf(banks: 2, ["Émile Oud C3", "Kick Big", "big KICK 2", "Oud", "", "line\nbreak"].enumerated().map { S(name: $1, id: id(7, $0)) }).library())
        XCTAssertEqual(c.search("oud"), [0, 3]); XCTAssertEqual(c.search("emile"), [0]); XCTAssertEqual(c.search("  kick  BIG "), [1, 2]); XCTAssertEqual(c.search(""), Array(0..<6)); XCTAssertEqual(c.search("kickbig"), [])
        XCTAssertEqual(c.search("big", in: [3, 2, 1]), [2, 1]); XCTAssertEqual(c.search("", in: [3, 1]), [3, 1]); XCTAssertEqual(c.search("big", in: [99, -1, 1]), [1]); XCTAssertEqual(c.search("line break"), [5])
        // A copy that was changed must not answer from the old names.
        let before = c
        c.recordings[3].name = "Tar"
        XCTAssertEqual(c.search("oud"), [0]); XCTAssertEqual(c.search("tar"), [3]); XCTAssertEqual(before.search("oud"), [0, 3]); XCTAssertEqual(Catalog().search("x"), [])
    }

    func testStoredNamesAreFound() {
        let c = Catalog.build(Shelf(banks: 2, ["SNR", "Dist GTR", "Tom FL", "Strings L", "Strings R", "Ney L"].enumerated().map { S(name: $1, id: id(7, $0)) }).library())
        XCTAssertEqual(c.recordings.map(\.name), ["SNR", "Dist GTR", "Tom FL", "Strings", "Ney L"]); XCTAssertEqual(c.recordings.map(\.pairing), [.mono, .mono, .mono, .pair, .otherSideMissing])
        for (q, n) in [("snr", 0), ("gtr", 1), ("strings l", 3), ("strings r", 3), ("ney l", 4)] { XCTAssertEqual(c.search(q), [Int32(n)], q) }
        // Two words never match across two names.
        XCTAssertEqual(c.search("sstrings"), [])
    }

    func testSeparateGivesEachSideItsOwnValues() {
        var c = Catalog.build(Shelf(banks: 2, [S(name: "Oud L", id: id(7, 1)), S(name: "Oud R", id: id(7, 9), loop: 24), S(name: "Tar L", id: id(7, 50)), S(name: "Tar R", id: id(7, 59), frames: 1002)]).library())
        XCTAssertEqual(c.recordings.map(\.hasLoop), [true, false]); XCTAssertEqual(c.recordings.map(\.frames), [1000, 1002])
        c.swapSides(c.recordings[0].id)
        for r in c.recordings { c.separate(r.id) }
        XCTAssertEqual(c.recordings.map(\.name), ["Oud L", "Tar L", "Oud R", "Tar R"]); XCTAssertEqual(c.recordings.map(\.hasLoop), [false, false, true, false]); XCTAssertEqual(c.recordings.map(\.frames), [1000, 1000, 1000, 1002])
    }

    func testSwapSeparateAndSecondPass() {
        let lib = Shelf(banks: 2, ["Kick 1L", "Kick 1R", "Kick 2", "Kick 2", "Kick 3L", "Kick 3R"].enumerated().map { S(name: $1, id: id(7, 10 * $0)) }).library()
        let first = Catalog.build(lib)
        var c = first
        let a = c.recordings[0], b = c.recordings[1]
        c.swapSides(a.id)
        XCTAssertEqual(c.recordings[0].id, a.id); XCTAssertEqual(c.recordings[0].left, a.right); XCTAssertEqual(c.recordings[0].right, a.left)
        c.separate(b.id)
        XCTAssertEqual(c.recordings.map(\.name), ["Kick 1", "Kick 2", "Kick 3", "Kick 2 (2)"]); XCTAssertEqual(c.recordings[1].id, b.id); XCTAssertEqual(c.recordings[3].id, b.right); XCTAssertEqual(c.recordings[1].pairing, .mono)
        XCTAssertEqual(c.groups[0].members, [0, 1, 3, 2]); XCTAssertEqual(c.search("(2)"), [3])
        c.separate(c.recordings[3].id); c.swapSides(SampleRef(bank: 9, sample: 9)); XCTAssertEqual(c.recordings.count, 4)
        var again = Catalog.build(lib, fingerprints: Dictionary(uniqueKeysWithValues: lib.refs.enumerated().map { ($1, UInt64($0)) }))
        XCTAssertEqual(again.recordings, first.recordings); XCTAssertEqual(again.groups, first.groups)
        again.keepCorrections(of: c)
        XCTAssertEqual(again.recordings, c.recordings); XCTAssertEqual(again.groups, c.groups)
        // Taking apart undoes an exchange first, so the left one keeps its name.
        c.separate(a.id); XCTAssertEqual(c.recordings[0].name, "Kick 1L"); XCTAssertEqual(c.recordings[0].id, a.id); XCTAssertEqual(c.recordings.last?.name, "Kick 1R")
    }

    // MARK: Sound

    func testLikenessHearsTheOtherSide() throws {
        var seed: UInt64 = 11
        func noise(_ n: Int, _ decay: Double) -> [Float] { var a = 0.0; return (0..<n).map { i in seed = seed &* 6364136223846793005 &+ 1442695040888963407; a = 0.9 * a + (Double(seed >> 33) / Double(1 << 31) - 0.5); return Float(a * 4000 * exp(-decay * Double(i) / Double(n))) } }
        let x = noise(20_000, 5), y = noise(20_000, 5), side = zip(x, noise(20_000, 5)).map { $0 * 0.7 + $1 * 0.3 }, w = SoundLikeness.whitened
        XCTAssertGreaterThan(SoundLikeness.score(w(x), w(side)), SoundLikeness.score(w(x), w(y)) + 0.5); XCTAssertEqual(SoundLikeness.score(w(x), w(x)), 2, accuracy: 1e-3)
        XCTAssertEqual(SoundLikeness.score([], []), 0); XCTAssertEqual(SoundLikeness.score([Float](repeating: 0, count: 500), x), 0); XCTAssertEqual(w([1, 2]), [1, 2])
        XCTAssertNil(Shelf(banks: 1, [S(name: "a", id: 1), S(name: "b", id: 2)]).library().likeness()(SampleRef(bank: 0, sample: 0), SampleRef(bank: 0, sample: 1)), "no file")
        // From a file, through the closure the second pass is given.
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("like-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: u) }
        let sounds = [x, side, y].map { $0.flatMap { withUnsafeBytes(of: Int16($0.rounded()).littleEndian, Array.init) } }
        try Data(sounds.flatMap { $0 }).write(to: u)
        let lib = BankLibrary(banks: [BankIndex(url: u, stamp: try RangedFile(u).stamp, samples: sounds.indices.map { BankSample(name: "", id: 0, encoding: .pcm16Little, rate: 44100, frames: 20_000, loopStart: 0, loopEnd: 0, chunk: 0, audio: $0 * 40_000, audioBytes: 40_000) }, missing: [])], failures: [])
        let like = lib.likeness(), a = SampleRef(bank: 0, sample: 0)
        XCTAssertGreaterThan(like(a, SampleRef(bank: 0, sample: 1))!, like(a, SampleRef(bank: 0, sample: 2))! + 0.5)
    }

    func testSlicesJoinWithoutClicks() {
        // A loop cut where it stood comes back bit for bit.
        let whole = (0..<9000).map { Float(0.5 * sin(Double($0) * 0.05)) }
        func cut(_ at: [Int]) -> [Zone] { zip(at, at.dropFirst()).enumerated().map { n, r in Zone(name: "Beat(0\(n))", sampleRate: 44100, channels: [Array(whole[r.0..<r.1])]) } }
        let back = SliceLoop.join(cut([0, 2000, 4100, 9000]))!
        XCTAssertEqual(back.channels[0], whole); XCTAssertEqual(back.name, "Beat Rebuilt"); XCTAssertNil(back.loop)
        // Slices that end elsewhere: no step is left, and the audio away from the seam is untouched.
        var odd = cut([0, 2000, 4100, 9000]); odd[1].channels[0] = [Float](repeating: 0.4, count: 2100)
        let fixed = SliceLoop.join(odd)!.channels[0], raw = odd.flatMap { $0.channels[0] }
        XCTAssertEqual(fixed.count, 9000); XCTAssertGreaterThan(zip(raw, raw.dropFirst()).map { abs($1 - $0) }.max()!, 0.3); XCTAssertLessThan(zip(fixed, fixed.dropFirst()).map { abs($1 - $0) }.max()!, 0.04)
        for i in 0..<9000 where abs(i - 2000) > 90 && abs(i - 4100) > 90 { XCTAssertEqual(fixed[i], raw[i]) }
        XCTAssertNil(SliceLoop.join([])); XCTAssertNil(SliceLoop.join([odd[0]]))
        odd[1].sampleRate = 48000; XCTAssertNil(SliceLoop.join(odd)); odd[1].sampleRate = 44100; odd[1].channels.append(odd[1].channels[0]); XCTAssertNil(SliceLoop.join(odd)); odd[1].channels = [[]]; XCTAssertNil(SliceLoop.join(odd))
        XCTAssertNotNil(SliceLoop.join([Zone(name: "a", sampleRate: 8000, channels: [[1]]), Zone(name: "b", sampleRate: 8000, channels: [[0, 1]])]))
    }

    func testSeamsLeaveHitsAlone() {
        // Two drum hits: every sample stays, because the jump is the hit.
        let hit = (0..<4000).map { Float(0.9 * cos(0.02 * Double($0)) * exp(-Double($0) / 800)) }
        func zone(_ x: [Float]) -> Zone { Zone(name: "Hit(00)", sampleRate: 44100, channels: [x]) }
        XCTAssertEqual(SliceLoop.join([zone(hit), zone(hit)])!.channels[0], hit + hit)
        // A tail that bends up to the next slice must not become louder than the loudest input, and the next slice stays.
        let falls = (0..<2000).map { $0 < 1950 ? Float(0.99) : 0.99 - 0.49 * Float($0 - 1949) / 50 }, flat = [Float](repeating: 0.99, count: 2000), x = SliceLoop.join([zone(falls), zone(flat)])!.channels[0]
        XCTAssertLessThanOrEqual(x.max()!, 0.99); XCTAssertEqual(Array(x[2000...]), flat); XCTAssertLessThan(abs(x[2000] - x[1999]), 0.02)
    }

    func testSpeed() {
        // 40,000 made-up samples. The limits are wide without optimization.
#if DEBUG
        let limits = (build: Duration.seconds(20), search: Duration.milliseconds(200))
#else
        let limits = (build: Duration.milliseconds(500), search: Duration.milliseconds(2))
#endif
        let a = ["Kick", "Snare", "Oud", "Strings", "Ney", "Bass"], b = ["Soft", "Hard", "Room", "Dry"]
        let s = (0..<40_000).map { i -> S in let n = i / 2; return S(name: "\(a[n % 6]) \(b[n / 7 % 4]) \(n % 900)\(i % 2 == 0 ? "L" : "R")", id: id(n / 500, i * 7), frames: 500 + n % 5000) }
        let lib = Shelf(banks: 231, s).library(), clock = ContinuousClock()
        var c = Catalog()
        let build = clock.measure { c = .build(lib) }
        let lines = Catalog.build(Shelf(banks: 231, s.enumerated().map { var x = $1; x.name = "\(x.name.dropLast()) \($0)"; return x }).library())
        XCTAssertEqual(lines.recordings.count, 40_000)
        var worst = Duration.zero
        for q in ["k", "ki", "oud", "oud dry", "s", "a", "zzz", "strings 12", " 1"] { worst = max(worst, (0..<3).map { _ in clock.measure { _ = lines.search(q) } }.min()!) }
        for q in ["k", "oud dry", "s l", "zzz"] { worst = max(worst, (0..<3).map { _ in clock.measure { _ = c.search(q) } }.min()!) }
        print("build \(build), slowest search \(worst) in \(lines.recordings.count) rows")
        XCTAssertEqual(c.recordings.count, 20_000); XCTAssertLessThan(build, limits.build); XCTAssertLessThan(worst, limits.search)
    }
}

/// Runs on real banks when BENCH_BANKS names a folder. Prints numbers only. What a certain folder must give stays out of
/// this file: BENCH_EXPECTED names a JSON file with the lowest and highest value allowed for each figure, as {"rows": [10, 12]}.
final class CatalogOnRealBanksTests: XCTestCase {
    func testCounts() async throws {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_BANKS"] else { throw XCTSkip("BENCH_BANKS is not set") }
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil).filter { $0.pathExtension == "PCM" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let lib = try await BankLibrary.index(urls), clock = ContinuousClock()
        var quick = Catalog()
        var figures: [String: Int] = [:]
        let build = (0..<3).map { _ in clock.measure { quick = .build(lib) } }.min()!
        print("build from headers:", build)
        var prints: [SampleRef: UInt64] = [:]
        await withTaskGroup(of: [(SampleRef, UInt64)].self) { g in
            for b in lib.banks.indices { g.addTask {
                guard let d = try? Data(contentsOf: lib.banks[b].url, options: .alwaysMapped) else { return [] }
                return lib.banks[b].samples.enumerated().map { i, s in (SampleRef(bank: b, sample: i), Insecure.MD5.hash(data: d[s.audio..<(s.audio + s.audioBytes)]).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }) }
            } }
            for await x in g { for (r, h) in x { prints[r] = h } }
        }
        var full = Catalog()
        print("build with fingerprints and likeness:", clock.measure { full = .build(lib, fingerprints: prints, likeness: lib.likeness()) })
        func report(_ c: Catalog, _ title: String) {
            let r = c.recordings
            func n(_ p: Recording.Pairing) -> Int { r.filter { $0.pairing == p }.count }
            print("\(title): entries \(lib.count), rows \(r.count), stereo \(r.filter { $0.right != nil }.count), one-to-one \(n(.pair)), probable \(n(.probablePair)), two-channel \(n(.twoChannel)), mono \(n(.mono)), other side missing \(n(.otherSideMissing)), copies \(r.reduce(0) { $0 + $1.copies.count })")
            for k in [RecordingGroup.Kind.instrument, .slices, .folder, .unnamed] { let g = c.groups.filter { $0.kind == k }; print("  \(k): \(g.count) groups, \(g.reduce(0) { $0 + $1.members.count }) recordings") }
            let s = c.groups.filter { $0.kind == .slices }
            print("  slices complete: \(s.filter { $0.missing.isEmpty }.count) of \(s.count), can rebuild \(s.filter(c.canRebuild).count), missing banks \(c.missingBanks.count), group ids unique \(Set(c.groups.map(\.id)).count == c.groups.count)")
        }
        report(quick, "Headers only"); report(full, "With fingerprints")
        figures["exact pairs"] = full.recordings.filter { r in
            guard r.pairing == .pair, let x = r.right, let a = RecordingName.split(lib[r.left].name), let b = RecordingName.split(lib[x].name) else { return false }
            return a.stem == b.stem && lib[r.left].frames == lib[x].frames && lib[r.left].loopStart == lib[x].loopStart
        }.count
        struct Same: Hashable { var s: BankSample, print: UInt64? }
        func same(_ r: SampleRef) -> Same { var s = lib[r]; (s.slot, s.id, s.loopEnd, s.chunk, s.audio) = (0, 0, 0, 0, 0); return Same(s: s, print: prints[r]) }
        let slices = full.groups.filter { $0.kind == .slices }, copies = full.recordings.reduce(0) { $0 + $1.copies.count }
        figures["samples saved again"] = lib.count - Set(lib.refs.map(same)).count
        figures["copies"] = copies; figures["copies used as a side"] = figures["samples saved again"]! - copies
        figures["stereo"] = full.recordings.filter { $0.right != nil }.count; figures["rows"] = full.recordings.count; figures["slice groups"] = slices.count
        figures["slice groups complete, in thousandths"] = slices.filter { $0.missing.isEmpty }.count * 1000 / max(1, slices.count)
        for (k, v) in figures.sorted(by: { $0.key < $1.key }) { print("\(k): \(v)") }
        if let u = ProcessInfo.processInfo.environment["BENCH_EXPECTED"] {
            for (k, v) in try JSONDecoder().decode([String: [Int]].self, from: Data(contentsOf: URL(fileURLWithPath: u))) { let f = try XCTUnwrap(figures[k], k); XCTAssertTrue((v[0]...v[1]).contains(f), "\(k): \(f)") }
        }
        // Folding copies takes nothing from a key map: here each sample is an instrument.
        var map = KorgKeyMap(layout: .pa5x)
        map.samples = lib.refs.map { .init(id: lib[$0].id, name: lib[$0].name, root: 60, rate: lib[$0].rate, compressed: lib[$0].encoding == .compressed8) }
        map.multisamples = map.samples.indices.map { .init(id: UInt64($0), name: "M", zones: [.init(sample: $0, low: 0, high: 127, root: 60)]) }
        let placed = [[:], prints].map { Catalog.build(lib, keyMap: map, fingerprints: $0).groups.filter { $0.kind == .keyMap }.count }
        print("key map instruments:", placed); XCTAssertEqual(placed[0], placed[1])
        // Every sample is in exactly one row.
        for c in [quick, full] { let all = c.recordings.flatMap { [$0.left] + ($0.right.map { [$0] } ?? []) + $0.copies }; XCTAssertEqual(all.count, lib.count); XCTAssertEqual(Set(all).count, lib.count) }
        let old = Dictionary(uniqueKeysWithValues: quick.recordings.map { ([$0.left, $0.right], $0.id) })
        XCTAssertTrue(full.recordings.allSatisfy { old[[$0.left, $0.right]] ?? $0.id == $0.id })
        XCTAssertEqual(Catalog.build(lib).recordings, quick.recordings); XCTAssertEqual(Catalog.build(lib).groups, quick.groups)
        var worst = Duration.zero, slow = Duration.zero
        for q in ["a", "e", "k", "ki", "kick", "loop", "loop 1", "0", "zzz", "l", "s 1", "c3"] { let t = (0..<5).map { _ in clock.measure { _ = quick.search(q) } }.min()!; worst = max(worst, t); slow = max(slow, clock.measure { _ = quick.search(q, in: Array(0..<Int32(quick.recordings.count))) }) }
        print("slowest search \(worst), within rows \(slow)")
#if !DEBUG
        XCTAssertLessThan(build, .milliseconds(500)); XCTAssertLessThan(worst, .milliseconds(2))
#endif
    }
}
