@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import XCTest

/// The jobs of the style editor as the app does them: each is one step that can be undone.
@MainActor final class StyleJobsTests: XCTestCase {
    private let v1 = PartID(.variation, 1), v2 = PartID(.variation, 2), bass = StyleTrack.bass.rawValue

    private func opened() -> AppModel {
        let m = AppModel(); m.library.playOnSelect = false
        var s = Style.template(name: "Made Up")
        for (p, key) in [(v1, 36), (PartID(.variation, 1, 2), 38), (v2, 40)] {
            var cv = ChordVariation(); cv.bars = 2
            cv.tracks[bass].notes = [StyleNote(tick: 0, length: 240, key: key, velocity: 90), StyleNote(tick: 4 * s.ppq, length: 240, key: key + 7, velocity: 80)]
            cv.tracks[bass].source = SourceChord(root: 0, type: "Maj")
            s.parts[p] = cv
        }
        m.show(s, notes: []); m.select(v1); m.track = .bass
        return m
    }
    /// Does one job, and sees that a single undo brings back everything and a redo repeats it.
    private func once(_ m: AppModel, _ title: String, line: UInt = #line, _ act: () -> Void) {
        let was = m.style
        act()
        let now = m.style
        XCTAssertNotEqual(was, now, title, line: line); XCTAssertTrue(m.undoTitle.contains(title), m.undoTitle, line: line)
        m.undo(); XCTAssertEqual(m.style, was, title, line: line)
        m.redo(); XCTAssertEqual(m.style, now, title, line: line)
    }

    func testEachJobIsOneStep() {
        let m = opened()
        for j in BarJob.allCases { once(m, j.rawValue) { m.editStyle(j.rawValue) { s in _ = s.apply(j, 0..<1, to: [self.v1]) } } }
        once(m, "Copy Section") { XCTAssertTrue(m.take(StyleCopy(.section, from: v1, to: PartID(.variation, 3)), from: nil)) }
        XCTAssertEqual(m.style.parts[PartID(.variation, 3, 2)]?.tracks[bass].notes.first?.key, 38)
        once(m, "Copy Track") { XCTAssertTrue(m.take(StyleCopy(.track, from: v2, to: v1, track: .bass), from: nil)) }
        XCTAssertEqual(m.style.parts[v1]?.tracks[bass].notes.first?.key, 40)
        once(m, "Change Chord Table") { m.editStyle("Change Chord Table") { $0.setChordTable((0..<24).map { $0 < 7 ? 1 : 2 }, for: self.v1) } }
        XCTAssertTrue(m.style.parts[PartID(.variation, 1, 2)]!.chords.contains("m"))
        once(m, "Change NTT") { m.editStyle("Change NTT and Key Range") { $0.setTranspose(self.v1, .bass, ntt: 2, low: 30, high: 60) } }
        XCTAssertEqual(m.style.parts[PartID(.variation, 1, 2)]?.tracks[bass].highKey, 60, "all chord variations have one setting")
    }

    func testEventsAreEditedByTheirNumbers() throws {
        let m = opened(), id = try XCTUnwrap(m.cv?.tracks[bass].events.first?.id)
        once(m, "Change Position") { m.editPart("Change Position") { $0.tracks[self.bass].update(id, tick: 480) } }
        once(m, "Change Velocity") { m.editPart("Change Velocity") { $0.tracks[self.bass].update(id, value: 11) } }
        once(m, "Add Controller") { m.editPart("Add Controller") { $0.tracks[self.bass].add(.controller(11), value: 77, at: 10, on: .bass) } }
        XCTAssertEqual(m.cv?.tracks[bass].events.map(\.tick), [10, 480, 4 * m.style.ppq]); XCTAssertEqual(m.cv?.tracks[bass].events.first?.value, 77)
        once(m, "Delete Events") { m.editPart("Delete Events") { $0.tracks[self.bass].remove([id, .control(0)]) } }
        XCTAssertEqual(m.cv?.tracks[bass].events.count, 1)
    }

    func testACopyThatCannotBeDoneChangesNothing() {
        let m = opened(), was = m.style, steps = m.undoTitle
        XCTAssertFalse(m.take(StyleCopy(.section, from: PartID(.ending, 1), to: v1), from: nil))
        XCTAssertEqual(m.style, was); XCTAssertEqual(m.undoTitle, steps); XCTAssertEqual(m.notice?.title, "This can't be copied")
    }

    /// What export would refuse is said as soon as it is done, in the words of the writer.
    func testWhatABankCannotHoldIsSaidWhileEditing() throws {
        var s = try KorgSet.readStyles(StyleBankTests.bank())[0].style
        XCTAssertEqual(SaveWarning.problems(s), [], "without a bank there is nothing to say")
        s.korg = try KorgStyleSource(bank: StyleBankTests.bank(), file: "USER01.STY", index: 0)
        XCTAssertEqual(SaveWarning.problems(s), [])
        var long = s; long.parts[v1]!.bars = 40
        XCTAssertFalse(SaveWarning.problems(long).isEmpty)
        XCTAssertThrowsError(try long.copying(StyleCopy(.section, from: v2, to: v1)))
        XCTAssertNil(s.settingsLimit(v1, .bass)); XCTAssertNil(s.nttLimit(v1))
        s.setTranspose(v1, .bass, ntt: 2, low: 30, high: 60)
        let back = try KorgSet.readStyles(KorgStyleWriter.write(s).bank)[0].style.parts[v1]!.tracks[bass]
        XCTAssertEqual([back.ntt, back.lowKey, back.highKey], [2, 30, 60])
    }

    func testTheSheetsStandOnTheirOwn() {
        let m = opened()
        for j in [StyleJob.copy, .bars, .table, .track] {
            m.styleJob = j;
            let h = NSHostingView(rootView: StyleJobSheet(job: j).environmentObject(m)); h.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(h.fittingSize.height, 100); XCTAssertLessThanOrEqual(h.fittingSize.height, 640, "\(j) fits the smallest window"); XCTAssertLessThanOrEqual(h.fittingSize.width, 900)
        }
        m.styleJob = nil
    }
}
