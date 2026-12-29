@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import XCTest

/// What is right in each part alone and can still go wrong between two of them.
@MainActor final class TogetherTests: XCTestCase {
    private var dir: URL!, m: AppModel!
    private let v = PartID(.variation, 1), acc = StyleTrack.acc1.rawValue
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("together-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        m = AppModel(); m.library.playOnSelect = false; m.endWelcome(); m.choose(.pa5x); m.ask = { XCTFail("unexpected question: \($0.title)"); return 1 }
    }
    override func tearDown() async throws { m.stop(); m.library.close(); UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain); try? FileManager.default.removeItem(at: dir) }

    /// A style from a bank, with a strummed track beside the bass.
    private func guitar() throws -> Style {
        var s = try KorgSet.readStyles(StyleBankTests.bank())[0].style; s.korg = try KorgStyleSource(bank: StyleBankTests.bank(), file: "USER01.STY", index: 0)
        s.parts[v]!.tracks[acc].isGuitar = true
        s.parts[v]!.tracks[acc].notes = [StyleNote(tick: 0, length: 400, key: 24, velocity: 90), StyleNote(tick: 480, length: 400, key: 26, velocity: 90)]
        return s
    }

    /// The strum, the chosen chord and the set's sounds are for listening. Every way out of the app must give the same with any of them.
    func testNothingThatIsOnlyHeardLeavesTheApp() throws {
        let s = try guitar(); m.show(s, notes: []); m.select(v)
        func out() throws -> [Data] {
            let b = try KorgStyleWriter.write(m.style), p = dir.appendingPathComponent("\(UUID().uuidString).abench")
            try Project(banks: [], style: m.style, model: .pa5x).save(to: p)
            let words = m.style.exportNotes(for: .pa5x) + m.style.importSteps(for: .pa5x) + b.changed + b.notes + b.problems + [KorgStyleWriter.sheet(b, for: m.style, .pa5x)] + m.checks.map(\.advice)
            // The sections stand in the project file in any order, so what is read back counts.
            let back = try Project.open(p).project.style
            return [m.style.midi(for: .pa5x).data(), b.bank, back.midi(for: .pa5x).data(), try KorgStyleWriter.write(back).bank, Data(words.joined(separator: "\n").utf8)]
        }
        m.strums = false; m.playsSet = false; XCTAssertEqual(m.heardStyle, s)
        let plain = try out(); var heard: [Style] = []
        for strums in [true, false] { for sounds in [true, false] { for chord in Style.previewChords.prefix(3) {
            m.strums = strums; m.playsSet = sounds; m.chordType = chord; m.chordRoot = 5
            heard.append(m.heardStyle)
            XCTAssertEqual(m.style, s); XCTAssertEqual(try out(), plain, "strum \(strums), set \(sounds), chord \(chord)")
        } } }
        XCTAssertNotEqual(heard[0], s, "the strum is heard"); XCTAssertNotEqual(heard[0], heard[1], "the chord is heard")
        m.strums = true; m.playsSet = true
    }

    /// The export warns about the guitar track whether or not it is heard here, and the first message says which it is.
    func testTheGuitarWarningsAgree() throws {
        for strums in [true, false] {
            m.strums = strums; m.notice = nil; m.show(try guitar(), notes: []); m.select(v); m.track = .acc1
            XCTAssertTrue(try XCTUnwrap(m.notice?.summary).contains(strums ? "strummed only roughly here" : "silent here"))
            XCTAssertTrue(m.style.exportNotes(for: .pa5x).contains { $0.contains("Set the Track Type to Guitar") })
            XCTAssertTrue(m.hasStrumming)
        }
        // Without its notes the track is still a guitar track in the bank, but there is nothing to strum.
        m.strums = true; m.editPart("t") { $0.tracks[self.acc].notes = [] }
        XCTAssertFalse(m.hasStrumming); XCTAssertEqual(m.heardStyle.parts[v]!.tracks.map(\.notes), m.style.parts[v]!.tracks.map(\.notes)); XCTAssertEqual(MixerView.settings(m.cv!.tracks[acc]), ["Guitar track, empty"])
    }

    /// Music that was left out is named once when the file opens and again before the export.
    func testWhatWasLeftOutIsSaidTwice() async throws {
        func hit(_ t: Int) -> [MIDIEvent] { [MIDIEvent(t, .channel(status: 0x99, d1: 36, d2: 90)), MIDIEvent(t + 60, .channel(status: 0x89, d1: 36, d2: 0))] }
        var f = MIDIFile(); f.endTick = 9600; f.events = hit(0) + hit(480) + [MIDIEvent(7680, .meta(type: 6, data: Array("v1cv1".utf8)))] + hit(7680)
        let u = dir.appendingPathComponent("Song.mid"); try f.data().write(to: u)
        m.open([u]); await settled { !self.m.busy && self.m.notice != nil }
        let n = try XCTUnwrap(m.notice), told = n.lines.filter { $0.contains("2 notes before the first section marker") }
        XCTAssertEqual(told.count, 1, "\(n.lines)"); XCTAssertEqual(n.warning, true)
        XCTAssertEqual(m.style.fileNotes?.filter { $0.contains("2 notes before the first section marker") }.count, 1)
        let sheet = try wordsOn(ExportSheet(kind: .style).environmentObject(m), NSSize(width: 600, height: 700))
        XCTAssertTrue(sheet.contains("2 notes before the first section marker"), sheet)
    }

    /// The explanation of the list and the details of a message are both long, and the smallest window must hold both.
    func testTheLibraryFitsUnderAnOpenMessage() async throws {
        let pcm = dir.appendingPathComponent("S.SET/PCM"); try FileManager.default.createDirectory(at: pcm, withIntermediateDirectories: true)
        try MadeUp.bank((0..<14).map { .init(name: "S\($0)", codes: true, frames: 300 + $0 * 40, seed: $0) }).write(to: pcm.appendingPathComponent("RAM01.PCM"))
        m.open([pcm]); let l = m.library
        await settled(60) { l.state == .ready && l.side.work == nil && !self.m.busy }
        l.side.places = [.check]; l.explainsChecks = true; XCTAssertGreaterThan(l.shownCount, 0)
        m.announce("Opened 1 of 26 files", (0..<26).map { "Reason \(Character(UnicodeScalar(65 + $0)!))." }); m.showsDetails = true
        let seen = try wordsOn(ContentView().environmentObject(m), NSSize(width: 1000, height: 628))
        for t in ["Reason B.", "with a sound that is not certain", "Search recordings", "New Multisample"] { XCTAssertTrue(seen.contains(t), "\(t) is not in: \(seen)") }
    }

    /// An unknown tempo, the chords of a variation and the checklist want the same row.
    func testTheTempoStaysReadableBesideTheChecklist() throws {
        var s = try guitar(); s.tempoUnknown = true; s.parts[v]!.chords = ["Maj", "6", "Maj7", "Sus4", "min", "m7"]
        m.show(s, notes: []); m.select(v); m.notice = nil
        UserDefaults.standard.setVolatileDomain(["showChecklist": true, "showMixer": true], forName: UserDefaults.argumentDomain)
        let seen = try wordsOn(StylesView().environmentObject(m), NSSize(width: 1000, height: 628))
        // The M and the P may be read as Cyrillic.
        for t in [" ? |", "1 bar", "4/4"] { XCTAssertTrue(seen.contains(t), "\(t) is not in: \(seen)") }
    }
}
