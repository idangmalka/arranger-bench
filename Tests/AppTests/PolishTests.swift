@testable import ArrangerBench
@testable import BenchCore
import AVFoundation
import PDFKit
import XCTest

/// Opening files: what is selected, what is asked, and what is said.
@MainActor final class OpeningTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("polish-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    private func file(_ name: String, _ d: Data) throws -> URL { let u = dir.appendingPathComponent(name); try d.write(to: u); return u }
    private func idle(_ m: AppModel) async { repeat { try? await Task.sleep(for: .milliseconds(80)) } while m.busy; try? await Task.sleep(for: .milliseconds(80)) }
    private func open(_ m: AppModel, _ u: [URL]) async { m.open(u); await idle(m); await idle(m) }
    private func said(_ m: AppModel) -> String { m.notice.map { ([$0.title] + $0.lines).joined(separator: "\n") } ?? "" }
    /// Silence with a header, written fast. The size of the disk is not touched: the file has a hole.
    private func silence(_ name: String, seconds: Int, channels: Int = 1, rate: Int = 8000) throws -> URL {
        var w = ByteWriter(); let bytes = seconds * rate * channels * 2
        w.tag("RIFF"); w.le32(36 + bytes); w.tag("WAVE"); w.tag("fmt "); w.le32(16)
        w.le16(1); w.le16(channels); w.le32(rate); w.le32(rate * channels * 2); w.le16(channels * 2); w.le16(16); w.tag("data"); w.le32(bytes)
        let u = try file(name, w.data), h = try FileHandle(forWritingTo: u)
        try h.truncate(atOffset: UInt64(w.data.count + bytes)); try h.close()
        return u
    }

    func testOnlyTheFirstNewSampleIsSelected() async throws {
        let m = AppModel(), files = try (0..<4).map { i -> URL in var z = smallZone("s\(i)"); z.root = 48 + i * 5; return try file("s\(i).wav", AudioFiles.wav(z)) }
        await open(m, Array(files[..<1]))
        XCTAssertEqual(m.selection.count, 1); XCTAssertEqual(m.newIDs, [], "one new sample needs no command")
        await open(m, Array(files[1...]))
        XCTAssertEqual(m.selectedZones.map(\.name), ["s1"], "typing would change every selected sample"); XCTAssertEqual(m.newIDs.count, 3)
        m.sampleFilter = "s1"; m.selectNew()
        XCTAssertEqual(Set(m.selectedZones.map(\.name)), ["s1", "s2", "s3"]); XCTAssertEqual(m.sampleFilter, ""); XCTAssertEqual(m.newIDs, [], "they are selected now")
        m.selection = []; XCTAssertEqual(m.newIDs.count, 3); m.undo(); XCTAssertEqual(m.newIDs, [], "undo took them away")
        m.addFromLibrary((0..<3).map { smallZone("L\($0)") }, AddRequest(place: .newMultisample, name: "L")); await idle(m)
        XCTAssertEqual(m.selection.count, 1); XCTAssertEqual(m.newIDs.count, 3)
    }
    func testBadFilesAreNamedWithTheReason() async throws {
        let m = AppModel()
        await open(m, [try file("RAM01.PCM", Data("garbage, not a bank".utf8))])
        XCTAssertTrue(said(m).contains("“RAM01.PCM” can't be read as a Korg sample bank") && said(m).contains("damaged"), said(m)); XCTAssertFalse(said(m).contains("not a supported format"))
        m.notice = nil; await open(m, [try file("empty.mid", Data()), try file("empty.wav", Data()), try file("empty.PCM", Data())])
        for n in ["empty.mid", "empty.wav", "empty.PCM"] { XCTAssertTrue(said(m).contains("“\(n)” is empty"), said(m)) }
        m.notice = nil; await open(m, [try file("bad.mid", Data("nothing musical".utf8)), try file("bad.sty", Data("nothing musical".utf8))])
        XCTAssertTrue(said(m).contains("“bad.mid”: This is not a MIDI file") && said(m).contains("“bad.sty”: This is not a style"), said(m)); XCTAssertFalse(said(m).contains("Korg Pa file"))
        // Cut off in the middle of its header, which the reader notices without knowing the file.
        let ksf = Korg.ksf(name: "k", samples: [0, 0.1, 0], sampleRate: 44100, loop: nil, number: 0)
        m.notice = nil; await open(m, [try file("CUT.KSF", ksf.prefix(20)), try file("ALSO.KSF", Data("SMP1".utf8) + Data([0, 0, 0, 4, 1, 2, 3, 4]))])
        XCTAssertTrue(said(m).contains("“CUT.KSF”: ") && said(m).contains("“ALSO.KSF”: "), said(m))
        XCTAssertEqual(said(m).components(separatedBy: "CUT.KSF").count, 2, "named once")
    }
    func testABankNamesTheBrokenSample() throws {
        let kmp = Korg.kmp(name: "Bank", number: 0, regions: [(60, 127, 0, 0, false, "BAD.KSF")])
        _ = try file("BAD.KSF", Data("SMP1".utf8) + Data([0, 0, 0, 4, 1, 2, 3, 4]))
        let w = try Korg.readKMP(try file("B.KMP", kmp)).warnings
        XCTAssertEqual(w.count, 1); XCTAssertTrue(w[0].hasPrefix("Bank: “BAD.KSF”: "), "\(w)")
    }
    func testMoreThanTwoChannelsAreNotCutSilently() async throws {
        let m = AppModel(), six = try silence("surround.wav", seconds: 1, channels: 6), two = try silence("pair.wav", seconds: 1, channels: 2)
        XCTAssertEqual(AudioFiles.facts(six)?.channels, 6)
        await open(m, [six, two])
        XCTAssertEqual(m.current.zones.map(\.channels.count), [2, 2])
        XCTAssertTrue(m.notice?.lines.contains { $0.contains("“surround.wav” has 6 channels") && $0.contains("first two") } ?? false, said(m)); XCTAssertFalse(said(m).contains("“pair.wav” has"))
    }
    func testVeryLongAudioIsAskedAbout() async throws {
        let m = AppModel(), long = try silence("concert.wav", seconds: 1200), short = try silence("note.wav", seconds: 1)
        var asked: [AppModel.Question] = [], answer = 0
        m.ask = { asked.append($0); return answer }
        await open(m, [short]); XCTAssertEqual(asked.count, 0); XCTAssertEqual(m.current.zones.count, 1)
        await open(m, [long])
        XCTAssertEqual(asked.count, 1); XCTAssertEqual(asked[0].title, "“concert.wav” is 20 minutes long"); XCTAssertEqual(asked[0].buttons, ["Cancel", "Open Anyway"]); XCTAssertTrue(asked[0].text.contains("MB"), asked[0].text)
        XCTAssertEqual(m.current.zones.count, 1, "Cancel opens nothing")
        await open(m, [long, short])
        XCTAssertEqual(asked[1].buttons, ["Leave It Out", "Open All", "Cancel"]); XCTAssertEqual(m.current.zones.count, 2); XCTAssertTrue(said(m).contains("“concert.wav” was left out"), said(m))
        answer = 2; await open(m, [long, short]); XCTAssertEqual(m.current.zones.count, 2)
        answer = 1; await open(m, [long]); XCTAssertEqual(m.current.zones.count, 3)
    }
}

final class ProposalAdviceTests: XCTestCase {
    private func proposal(_ notes: [Int?], doubt: String? = nil, place: AddRequest.Place = .newMultisample) -> LibraryProposal {
        let r = notes.indices.map { Recording(left: SampleRef(bank: 0, sample: $0), name: "S\($0)", rate: 44100, frames: 10) }
        let clips = Dictionary(uniqueKeysWithValues: r.indices.map { i -> (SampleRef, LibraryProposal.Clip) in
            let z = Zone(name: "S", sampleRate: 44100, channels: [[Float](repeating: 0, count: 10)])
            var g = RootGuess(z, note: notes[i]); if notes[i] != nil { g.doubt = doubt }
            return (r[i].id, .init(zone: z, standing: nil, root: g))
        })
        return LibraryProposal(place: place, catalog: Catalog(), group: nil, clips: clips, failures: [], bankNames: ["A"], marked: { _ in false }, order: r)
    }
    func testDrumsAndLoopsAreOfferedAsAKit() {
        var p = proposal([Int?](repeating: nil, count: 8))
        XCTAssertTrue(p.isUnpitched); XCTAssertTrue(p.lines.allSatisfy(\.doubts.isEmpty), "said once, not on every row"); XCTAssertEqual(p.includedCount, 8)
        p.makeDrumKit()
        XCTAssertEqual(p.place, .newDrumKit); XCTAssertFalse(p.isUnpitched); XCTAssertEqual(p.name, "New Drum Kit"); XCTAssertEqual(p.multisamples[0].zones.map(\.low), Array(36..<44))
        XCTAssertFalse(proposal([60, nil, nil]).isUnpitched); XCTAssertEqual(proposal([60, nil, nil]).lines.map(\.doubts.count), [0, 1, 1], "some have a pitch, so the others are still marked")
    }
    /// Two notes at once, as in a loop: there is a pitch, but not one to trust.
    func testAPoorGuessIsNoClearPitch() throws {
        var z = Zone(name: "S", sampleRate: 44100, channels: [[Float](repeating: 0, count: 10)]); z.detected = PitchEstimate(frequency: 147, confidence: 0.8)
        XCTAssertTrue(z.detected!.isUncertain)
        XCTAssertFalse(RootGuess(z, note: nil).isClear); XCTAssertTrue(RootGuess(z, note: 50).isClear)
        z.detected!.confidence = 1; XCTAssertTrue(RootGuess(z, note: nil).isClear)
        let r = (0..<8).map { Recording(left: SampleRef(bank: 0, sample: $0), name: "S\($0)", rate: 44100, frames: 10) }
        z.detected!.confidence = 0.8
        let p = LibraryProposal(place: .newMultisample, catalog: Catalog(), group: nil, clips: Dictionary(uniqueKeysWithValues: r.map { ($0.id, .init(zone: z, standing: nil, root: RootGuess(z, note: nil))) }), failures: [], bankNames: ["A"], marked: { _ in false }, order: r)
        XCTAssertTrue(p.isUnpitched); XCTAssertFalse(p.lines.contains { $0.doubts.contains("Root key hard to hear") })
    }
    func testLeavingOutNeverEmptiesTheList() {
        var p = proposal([48, 60, 72], doubt: "Root key hard to hear")
        XCTAssertTrue(p.lines.allSatisfy { !$0.doubts.isEmpty }); XCTAssertFalse(p.canLeaveOutDoubtful)
        p.includeDoubtful(false); XCTAssertEqual(p.includedCount, 3)
        var q = proposal([60, 60, 60]); XCTAssertTrue(q.canLeaveOutDoubtful); q.includeDoubtful(false); XCTAssertEqual(q.includedCount, 1)
        q.includeDoubtful(true); XCTAssertEqual(q.includedCount, 3)
    }
}

final class CompanionTests: XCTestCase {
    private let fm = FileManager.default
    private var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("companion-\(UUID().uuidString)"); try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? fm.removeItem(at: dir) }
    /// A real second file, packed by macOS from a file that carries these attributes.
    private func pack(_ attributes: [String: [UInt8]], for u: URL) throws -> URL {
        let from = dir.appendingPathComponent("from-\(UUID().uuidString)"), c = Companion.url(of: u)
        try Data([1]).write(to: from); try? fm.removeItem(at: c)
        for (k, v) in attributes { XCTAssertEqual(setxattr(from.path, k, v, v.count, 0, 0), 0, k) }
        XCTAssertEqual(copyfile(from.path, c.path, nil, copyfile_flags_t(COPYFILE_PACK | COPYFILE_XATTR)), 0)
        XCTAssertEqual(try Data(contentsOf: c).prefix(4), Data([0, 5, 0x16, 7]))
        return c
    }
    private let tags = "com.apple.metadata:_kMDItemUserTags", quarantine = ["com.apple.quarantine": Array("0081;0;x;".utf8)]

    func testOnlyWhatMacOSAddedIsRemoved() throws {
        let u = dir.appendingPathComponent("a.wav")
        var c = try pack(quarantine, for: u); XCTAssertEqual(c.lastPathComponent, "._a.wav")
        let whole = [UInt8](try Data(contentsOf: c))
        Companion.removeOrigin(c); XCTAssertFalse(fm.fileExists(atPath: c.path), "it says only where the file came from")
        var colour = [UInt8](repeating: 0, count: 32); colour[9] = 4
        for (what, extra) in [(tags, [1]), ("com.apple.FinderInfo", colour), ("com.apple.ResourceFork", [UInt8](repeating: 7, count: 300))] {
            c = try pack(quarantine.merging([what: extra]) { a, _ in a }, for: u)
            Companion.removeOrigin(c); XCTAssertTrue(fm.fileExists(atPath: c.path), "it holds \(what)")
        }
        for d in [Array("mine".utf8), Array(whole[..<8]), Array(whole.dropLast(whole.count / 2))] {
            try Data(d).write(to: c); Companion.removeOrigin(c); XCTAssertTrue(fm.fileExists(atPath: c.path), "not understood")
        }
        for n in whole.indices { _ = Companion.holdsOnlyOrigin(Array(whole[..<n])) }
    }
    /// macOS adds no second file on a disk that keeps the notes itself. One that is there came from an archive or a plain copy of a stick.
    @MainActor func testAFileFromElsewhereStaysOnADiskThatKeepsTheNotes() throws {
        try XCTSkipUnless(Companion.diskKeepsNotes(dir) == true)
        let one = dir.appendingPathComponent("one.mid"); try Data([1]).write(to: one)
        let c = try pack([tags: [1]], for: one), before = try Data(contentsOf: c)
        var s = Style.template(); s.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 90, key: 40, velocity: 90)]
        let m = AppModel(); m.show(s, notes: []); m.pickPartURL = { one }; m.exportPart()
        XCTAssertGreaterThan(try Data(contentsOf: one).count, 1, "exported"); XCTAssertEqual(try? Data(contentsOf: c), before)
        let two = dir.appendingPathComponent("two.wav"), d = try pack(quarantine, for: two)
        try LibraryExport.place(Data([1]), at: two); XCTAssertTrue(fm.fileExists(atPath: d.path))
    }
}

final class KeyboardTestKitTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("kit-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }
    private static let kits = Dictionary(uniqueKeysWithValues: KeyboardModel.allCases.map { m in (m, Result { try KeyboardTestKit(for: m) }) })
    private func kit(_ m: KeyboardModel) throws -> KeyboardTestKit { try Self.kits[m]!.get() }
    private func files(_ k: KeyboardTestKit, _ end: String) -> [Data] { k.items.flatMap(\.files).filter { $0.path.hasSuffix(end) }.map(\.data) }

    func testEveryModelGetsWhatItCanRead() throws {
        for m in KeyboardModel.allCases {
            let k = try kit(m)
            XCTAssertEqual(k.items.map(\.folder), ["Multisample"] + (m.isPa && m != .pa3x ? ["SoundFont"] : []) + ["Drum Kit"] + (m == .pa5x ? ["TX Sound"] : []) + (m.isPa ? ["Style"] : []), m.rawValue)
            for i in k.items { XCTAssertFalse(i.sheet.contains("CHECK"), "\(m.rawValue) \(i.title): \(i.sheet)"); XCTAssertFalse(i.files.isEmpty) }
        }
    }
    /// Reading a page back moves its spaces and underlines about.
    private func plain(_ s: String) -> String { s.filter { !$0.isWhitespace && $0 != "_" } }
    func testTheChecklistIsOnePageWithEverythingOnIt() throws {
        for m in KeyboardModel.allCases {
            let k = try kit(m), p = try XCTUnwrap(PDFDocument(data: k.checklist()))
            XCTAssertEqual(p.pageCount, 1); let text = plain(p.string ?? "")
            for l in k.lines { XCTAssertTrue(text.contains(plain(l.text)), "\(m.rawValue): \(l.text)") }
            XCTAssertEqual(k.lines.filter { $0.text.contains("Pass") && $0.text.contains("Fail") }.count, k.items.count)
            let said = k.lines.map(\.text); XCTAssertLessThan(said.firstIndex { $0.contains("back up") }!, said.firstIndex { $0.hasPrefix("Do: ") }!)
        }
    }
    /// A Sound, a kit and a style are saved, and each time the steps must lead to an empty place.
    func testNoStepLeadsOverSomethingThatIsThere() throws {
        for m in KeyboardModel.allCases {
            let k = try kit(m)
            for i in k.items where m.isPa {
                XCTAssertTrue(i.sheet.contains("empty User location") || i.sheet.contains("Do not touch a style in that folder"), "\(m.rawValue) \(i.title)")
                for l in i.sheet.split(separator: "\n") where l.contains("to a User location") { XCTAssertTrue(l.contains("Factory"), String(l)) }
            }
            if m == .workstation { XCTAssertTrue(k.items[0].sheet.contains("choose Append")) }
            XCTAssertTrue(m.backupSteps().last!.contains("only if you must go back"))
        }
        XCTAssertTrue(KeyboardModel.pa5x.backupSteps().joined().contains("Leave Replace All unticked"))
    }
    /// A KRONOS forgets loaded samples when it is switched off, and says nothing about it. A Pa keeps them.
    func testThePageSaysWhatSwitchingOffDoes() throws {
        for m in KeyboardModel.allCases {
            let k = try kit(m), said = k.lines.map(\.text), stays = said.contains { $0.contains("test sounds stay") }, before = said.firstIndex { $0.contains("when you switch it off") }
            XCTAssertEqual(stays, m.isPa, m.rawValue); XCTAssertEqual(before == nil, m.isPa, m.rawValue)
            if let before { XCTAssertLessThan(before, said.firstIndex { $0.hasPrefix("Do: ") }!); XCTAssertTrue(said.last!.contains("gone when you switch the keyboard off")) }
            for i in k.items where !m.isPa { XCTAssertTrue(i.sheet.contains("forgets loaded samples when you switch it off"), i.title) }
        }
    }
    /// What Korg's manuals say, or do not say, about each model's backup.
    func testTheBackupIsNotCalledACopyOfEverything() {
        for m in KeyboardModel.allCases where m.isPa && m != .pa5x {
            let s = m.backupSteps().joined(separator: "\n"), recent = [.pa4x, .pa1000, .pa700].contains(m)
            XCTAssertFalse(s.contains("replaces everything")); XCTAssertTrue(s.contains("your own samples"), m.rawValue)
            XCTAssertEqual(s.contains("leaves out the songs on the drives and the Direct banks"), recent, m.rawValue)
            XCTAssertEqual(s.contains("deletes every type of data you tick"), m != .pa3x, "a Pa3X does not ask"); XCTAssertEqual(s.contains("deletes all changed data"), m == .pa3x)
            XCTAssertTrue(s.contains("tick \([.pa1000, .pa700].contains(m) ? "User Sample" : "PCM")."), m.rawValue)
        }
    }
    /// The promises on the page, measured on the files themselves.
    func testTheFilesHoldWhatThePagePromises() throws {
        let k = try kit(.pa5x), top = try k.write(into: dir)
        XCTAssertEqual(try k.write(into: dir).lastPathComponent, "Arranger Bench Test Kit 2", "nothing is replaced")
        let all = try FileManager.default.subpathsOfDirectory(atPath: top.path)
        let kmps = all.filter { $0.hasSuffix(".KMP") }.sorted(); XCTAssertEqual(kmps.count, 2)
        let pair = try kmps.map { try Korg.readKMP(top.appendingPathComponent($0)).multisample }
        XCTAssertEqual(pair.map(\.name), ["Bench Scale_L", "Bench Scale_R"])
        let ksc = Korg.joinStereo(pair); XCTAssertEqual(ksc.count, 1)
        for list in [ksc[0].zones, try SoundFont.read(files(k, ".sf2")[0])[0].zones] {
            XCTAssertEqual(list.map(\.root), [48, 55, 60, 67, 72]); XCTAssertEqual(list.first?.low, 0); XCTAssertEqual(list.last?.high, 127)
            for z in list {
                func loud(_ c: Int, _ from: Double, _ to: Double) -> Float { z.channels[c][Int(from * 44100)..<Int(to * 44100)].map(abs).max()! }
                XCTAssertTrue(z.isStereo); XCTAssertGreaterThan(loud(0, 0.05, 0.25), 0.2); XCTAssertEqual(loud(1, 0.05, 0.25), 0)
                XCTAssertEqual(loud(0, 0.35, 0.55), 0); XCTAssertGreaterThan(loud(1, 0.35, 0.55), 0.2); XCTAssertGreaterThan(min(loud(0, 0.65, 0.8), loud(1, 0.65, 0.8)), 0.2)
                let l = try XCTUnwrap(z.validLoop), x = z.channels[0]
                XCTAssertLessThan(abs(x[l.start] - x[l.end - 1]), 0.12, "no jump at the join")
                let p = try XCTUnwrap(PitchDetector.detect(Array(x[l.start...]), sampleRate: 44100)); XCTAssertEqual(p.note, z.root); XCTAssertEqual(p.cents + z.tune, 0, accuracy: 2, "in tune once it is corrected")
            }
            XCTAssertEqual(list.map(\.tune), [0, -30, 0, 0, 0])
        }
        let kit = all.filter { $0.contains("Drum Kit/") && $0.hasSuffix(".wav") }.map { ($0 as NSString).lastPathComponent }.sorted()
        XCTAssertEqual(kit.map { String($0.prefix(5)) }, ["B_036", "C_049", "H_042", "L_063", "S_038", "S_038", "T_045"])
        XCTAssertTrue(all.contains { $0.hasSuffix("Bench Sound.txprog") })
        let s = try Style.read(files(k, ".mid")[0], name: "x").style
        XCTAssertEqual(s.exportedParts, [PartID(.variation, 1), PartID(.variation, 2), PartID(.intro, 1), PartID(.ending, 1)]); XCTAssertEqual(s.exportedParts, KeyboardTestKit.style().exportedParts)
        XCTAssertEqual(s.parts[PartID(.variation, 1)]!.tracks[0].notes.map(\.key), [36, 40, 43, 48, 36, 40, 43, 48])
        XCTAssertLessThan(all.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: top.appendingPathComponent($1).path)[.size] as? Int) ?? 0) }, 8_000_000)
    }
}
