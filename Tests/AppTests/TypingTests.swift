import AppKit
@testable import ArrangerBench
@testable import BenchCore
import XCTest

/// Musical Typing: the Mac's keyboard as a piano. Makes no sound; the wheels are heard in `PreviewSoundTests`.
@MainActor final class TypingTests: XCTestCase {
    private static let a: UInt16 = 0, s: UInt16 = 1, k: UInt16 = 40, z: UInt16 = 6, x: UInt16 = 7, c: UInt16 = 8, v: UInt16 = 9, tab: UInt16 = 48
    private func model() -> AppModel {
        let m = AppModel()
        m.workspace = .samples; m.banks = [Multisample(name: "M", zones: [smallZone("one"), smallZone("two")])]
        m.showsTyping = true
        return m
    }
    private func tap(_ m: AppModel, _ code: UInt16) { XCTAssertTrue(m.typing.take(code, down: true)); _ = m.typing.take(code, down: false) }

    func testTheKeysAreTheOnesOfLogic() {
        let row: [(UInt16, Int)] = [(0, 60), (13, 61), (1, 62), (14, 63), (2, 64), (3, 65), (17, 66), (5, 67), (16, 68), (4, 69), (32, 70), (38, 71), (40, 72), (31, 73), (37, 74), (35, 75), (41, 76), (39, 77)]
        let m = model()
        for (code, key) in row { XCTAssertTrue(m.typing.take(code, down: true)); XCTAssertEqual(m.heldKeys, [key]); XCTAssertTrue(m.typing.take(code, down: false)); XCTAssertTrue(m.heldKeys.isEmpty) }
        XCTAssertEqual([18, 19, 20, 21, 23, 22, 26, 28, 6, 7, 8, 9, 48].map(MusicalTyping.command), [.bend(-1), .bend(1), .modulation(0), .modulation(25), .modulation(51), .modulation(76), .modulation(102), .modulation(127), .octave(-1), .octave(1), .velocity(-1), .velocity(1), .sustain])
        // Q has no job, but must not start a search. Space, Return, Esc and the arrows keep theirs.
        XCTAssertTrue(m.typing.take(12, down: true))
        for code: UInt16 in [36, 49, 53, 51, 123, 126] { XCTAssertFalse(m.typing.take(code, down: true)) }
        XCTAssertFalse(KeyCap.name(0).isEmpty)
    }
    func testANoteEndsWhereItBeganAfterTheOctaveChanged() {
        let m = model()
        _ = m.typing.take(Self.a, down: true); tap(m, Self.x)
        XCTAssertEqual(m.heldKeys, [60]); XCTAssertEqual(m.typing.state.base, 72)
        // K was 72 an octave lower; now A is. Letting go of A lets go of the old note.
        _ = m.typing.take(Self.a, down: false); XCTAssertTrue(m.heldKeys.isEmpty)
        tap(m, Self.z); _ = m.typing.take(Self.k, down: true); tap(m, Self.x); _ = m.typing.take(Self.a, down: true)
        XCTAssertEqual(m.heldKeys, [72]); _ = m.typing.take(Self.k, down: false); XCTAssertEqual(m.heldKeys, [72], "A still holds it")
        _ = m.typing.take(Self.a, down: false); XCTAssertTrue(m.heldKeys.isEmpty)
        for _ in 0..<20 { tap(m, Self.x) }; XCTAssertEqual(m.typing.state.base, 108); tap(m, 39); XCTAssertTrue(m.heldKeys.isEmpty)
        for _ in 0..<20 { tap(m, Self.z) }; XCTAssertEqual(m.typing.state.base, 12)
    }
    func testSustainKeepsNotesUntilItIsOff() {
        let m = model()
        tap(m, Self.tab); tap(m, Self.a); tap(m, Self.s); XCTAssertEqual(m.heldKeys, [60, 62])
        tap(m, Self.a); XCTAssertEqual(m.heldKeys, [60, 62])
        _ = m.typing.take(Self.k, down: true); tap(m, Self.tab)
        XCTAssertEqual(m.heldKeys, [72], "a key still down goes on"); _ = m.typing.take(Self.k, down: false); XCTAssertTrue(m.heldKeys.isEmpty)
    }
    func testVelocityStaysInRangeAndRepeatsOnlyThere() {
        let m = model()
        for _ in 0..<30 { _ = m.typing.take(Self.v, down: true, repeated: true) }; XCTAssertEqual(m.typing.state.velocity, 127)
        for _ in 0..<30 { _ = m.typing.take(Self.c, down: true, repeated: true) }; XCTAssertEqual(m.typing.state.velocity, 1)
        XCTAssertTrue(m.typing.take(Self.x, down: true, repeated: true)); XCTAssertEqual(m.typing.state.base, 60)
        XCTAssertTrue(m.typing.take(Self.a, down: true, repeated: true)); XCTAssertTrue(m.heldKeys.isEmpty)
    }
    func testBendGoesBackAndTheLastKeyWins() {
        let m = model(), t = m.typing
        _ = t.take(18, down: true); XCTAssertEqual(t.state.bend, -1); _ = t.take(19, down: true); XCTAssertEqual(t.state.bend, 1)
        _ = t.take(19, down: false); XCTAssertEqual(t.state.bend, -1); _ = t.take(18, down: false); XCTAssertEqual(t.state.bend, 0)
    }
    func testNothingHangs() {
        let m = model()
        _ = m.typing.take(Self.a, down: true); m.workspace = .styles; XCTAssertTrue(m.heldKeys.isEmpty)
        tap(m, Self.tab); tap(m, Self.a); XCTAssertEqual(m.heldKeys, [60]); m.showsTyping = false; XCTAssertTrue(m.heldKeys.isEmpty); XCTAssertFalse(m.typing.state.sustain)
    }
    func testItPlaysWithMIDIKeyboardsSwitchedOff() {
        let m = model(); m.midiOn = false
        tap(m, Self.tab); tap(m, Self.a); XCTAssertEqual(m.heldKeys, [60]); XCTAssertTrue(m.canRecord)
        m.midiNote(70, 100); XCTAssertEqual(m.heldKeys, [60])
        m.workspace = .styles; m.toggleRecord(); XCTAssertTrue(m.recording)
        m.showsTyping = false; XCTAssertTrue(m.canRecord, "recording can still be stopped"); m.toggleRecord(); XCTAssertFalse(m.recording); XCTAssertFalse(m.canRecord); m.stop()
    }
    func testARecordingIsPlayedOnAllKeys() {
        var z = smallZone("r"); z.root = 40; z.low = 40; z.high = 41; z.velLow = 90; z.fixedPitch = true; z.tune = 30
        let ms = z.onAllKeys
        XCTAssertEqual(ms.zones.count, 1); XCTAssertEqual(ms.zones[0].channels, z.channels); XCTAssertEqual(ms.zones[0].loop, z.loop)
        XCTAssertEqual([ms.zones[0].root, ms.zones[0].low, ms.zones[0].high, ms.zones[0].velLow, ms.zones[0].velHigh, ms.zones[0].tune], [60, 0, 127, 1, 127, 0]); XCTAssertFalse(ms.zones[0].fixedPitch)
        let m = model(); m.workspace = .library; tap(m, Self.a); XCTAssertTrue(m.heldKeys.isEmpty, "nothing is chosen")
    }
    func testHiddenSamplesStayOutOfTheMenus() { let m = model(); m.sampleFilter = "two"; XCTAssertEqual(m.shownZones.map(\.name), ["two"]) }
    func testClicksFindTheKeys() {
        XCTAssertEqual(TypingView.blacks.map(\.value), [1, 3, 6, 8, 10, 13, 15]); XCTAssertEqual(TypingView.blacks.map(\.key), [13, 14, 17, 16, 32, 31, 35]); XCTAssertEqual(TypingView.whites.count, 11)
        XCTAssertEqual(TypingView.note(at: CGPoint(x: 5, y: 10)), 0); XCTAssertEqual(TypingView.note(at: CGPoint(x: 46, y: 10)), 1); XCTAssertEqual(TypingView.note(at: CGPoint(x: 44, y: 120)), 0)
        XCTAssertEqual(TypingView.note(at: CGPoint(x: TypingView.width - 1, y: 120)), 17); XCTAssertNil(TypingView.note(at: CGPoint(x: TypingView.width, y: 5))); XCTAssertNil(TypingView.note(at: CGPoint(x: -1, y: 5)))
    }
    func testTheMenuOfAKeyMovesTheChosenSamplesInOneStep() {
        let m = model(); m.selection = Set(m.banks[0].zones.map(\.id))
        m.placeSelection("Set Lowest Key") { $0.low = 90; $0.high = max($0.high, 90) }
        XCTAssertEqual(m.current.zones.map(\.low), [90, 90]); XCTAssertTrue(m.current.zones.allSatisfy { $0.high >= 90 })
        m.undo(); XCTAssertNotEqual(m.current.zones[0].low, 90)
    }
}
