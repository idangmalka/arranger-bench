import AVFoundation
import XCTest
@testable import BenchCore

/// The rough strum for listening to Guitar Mode tracks.
final class StrumTests: XCTestCase {
    private let v = PartID(.variation, 1)
    private func grip(_ root: Int, _ type: String) -> [Int?] { Strum.Grip(SourceChord(root: root, type: type))!.strings }
    private func style(_ notes: [StyleNote], _ part: PartID? = nil, source: SourceChord? = SourceChord(root: 0, type: "Maj")) -> Style {
        var s = Style.template(); s.bpm = 120
        var cv = ChordVariation(), d = TrackData(); cv.bars = 2; d.isGuitar = true; d.source = source; d.notes = notes; d.program = 29
        cv.tracks[3] = d; s.parts[part ?? v] = cv
        return s
    }
    private func n(_ tick: Int, _ key: Int, _ velocity: Int = 100, _ length: Int = 240) -> StyleNote { StyleNote(tick: tick, length: length, key: key, velocity: velocity) }

    /// The plain chords every guitarist starts with come out as in any chord book.
    func testCommonChordsAreFingeredAsUsual() throws {
        XCTAssertEqual(grip(0, "Maj").dropFirst(), [48, 52, 55, 60, 64]); XCTAssertEqual(grip(7, "Maj"), [43, 47, 50, 55, 59, 67])
        XCTAssertEqual(grip(4, "Maj"), [40, 47, 52, 56, 59, 64]); XCTAssertEqual(grip(9, "m").dropFirst(), [45, 52, 57, 60, 64])
        XCTAssertEqual(grip(2, "Maj").suffix(4), [50, 57, 62, 66]); XCTAssertEqual(grip(0, "7").dropFirst(), [48, 52, 58, 60, 64])
        for type in KorgSet.chordTypes { for root in 0..<12 {
            let g = try XCTUnwrap(Strum.Grip(SourceChord(root: root, type: type)), type), heard = Set(g.strings[g.bass...].compactMap { $0.map { ($0 - root + 24) % 12 } })
            XCTAssertEqual(g.root % 12, root); XCTAssertTrue(heard.contains(0))
            for (o, k) in zip(Strum.open, g.strings) { if let k { XCTAssertTrue((0...4).contains(k - o)) } }
            if type == "Maj" { XCTAssertEqual(heard, [0, 4, 7]) }; if type == "m7" { XCTAssertTrue(heard.isSuperset(of: [0, 3, 10])) }
        } }
        XCTAssertNil(Strum.Grip(SourceChord(root: 0, type: "nonsense")))
    }
    func testEachCommandDoesWhatItsNameSays() {
        func made(_ key: Int) -> [StyleNote] { style([n(0, key)]).strumming(v).parts[v]!.tracks[3].notes.sorted { $0.tick < $1.tick } }
        XCTAssertEqual(made(24).map(\.key), [48, 52, 55, 60, 64], "down goes from the low strings to the high ones"); XCTAssertEqual(made(26).map(\.key), [64, 60, 55, 52, 48])
        XCTAssertEqual(made(33).map(\.key), [52, 55, 60, 64]); XCTAssertEqual(made(35).map(\.key), [64, 60, 55, 52])
        XCTAssertEqual([36, 38, 40, 41, 43, 45].map { made($0).map(\.key) }, [[40], [48], [52], [55], [60], [64]]); XCTAssertEqual(made(37).map(\.key), [48]); XCTAssertEqual(made(39).map(\.key), [55]); XCTAssertEqual(made(44).map(\.key), [48, 55, 60])
        XCTAssertGreaterThan(made(29).last!.tick, made(24).last!.tick * 3, "slow")
        XCTAssertLessThan(made(25).map(\.length).max()!, 60, "muted"); XCTAssertGreaterThan(made(24).map(\.length).min()!, 150)
        // What the manual does not describe well enough stays silent, and so do noises.
        for k in Array(12..<24) + [28, 42, 46, 47, 96, 110] { XCTAssertFalse(style([n(0, k)]).strumming(v).parts[v]!.tracks[3].notes.contains { !$0.isNoise }, "\(k)"); XCTAssertFalse(GuitarMode.isStrummed(k)) }
    }
    func testMuteAndTheSameStringEndWhatRings() {
        let s = style([n(0, 45, 100, 900), n(480, 42), n(960, 41, 100, 900), n(1200, 41)]).strumming(v).parts[v]!.tracks[3].notes
        XCTAssertEqual(s.map(\.length), [480, 240, 240])
    }
    func testTheChordIsTheOneToHearElseTheWrittenOne() {
        let am = style([n(0, 24)], source: SourceChord(root: 9, type: "m"))
        XCTAssertEqual(am.strumming(v).parts[v]!.tracks[3].notes.first?.key, 45); XCTAssertEqual(am.strumming(v, on: SourceChord(root: 7, type: "7")).parts[v]!.tracks[3].notes.first?.key, 43)
        var open = style([n(0, 24)], source: nil); open.parts[v]!.tracks[0].source = SourceChord(root: 4, type: "m")
        XCTAssertEqual(open.strumming(v).parts[v]!.tracks[3].notes.map(\.key), [40, 47, 52, 55, 59, 64], "without one of its own, that of the other tracks")
        // Intro 1 and Ending 1 carry their own chords: the manual's C, A minor and G seventh. Elsewhere those keys mean nothing.
        let course = [n(0, 0, 1), n(0, 37), n(480, 9, 8), n(480, 37), n(960, 7, 13), n(960, 37)], i = PartID(.intro, 1)
        XCTAssertEqual(style(course, i).strumming(i).parts[i]!.tracks[3].notes.map { $0.key % 12 }, [0, 9, 7])
        XCTAssertEqual(style(course, i).strumming(i, on: SourceChord(root: 2, type: "m")).parts[i]!.tracks[3].notes.map { $0.key % 12 }, [2, 11, 9], "moved along with the key")
        XCTAssertEqual(style(course).strumming(v).parts[v]!.tracks[3].notes.map { $0.key % 12 }, [0, 0, 0])
    }
    /// The strum is for the ear only: the style itself, its exports and its checks know nothing of it.
    func testNothingOfItReachesTheStyle() throws {
        let s = style([n(0, 24), n(240, 60), n(480, 100)]), before = s, midi = s.midi(for: .pa5x).data()
        let heard = s.strumming(v)
        XCTAssertEqual(s, before); XCTAssertEqual(s.midi(for: .pa5x).data(), midi); XCTAssertNotEqual(heard, s)
        XCTAssertTrue(s.hasStrumming(v)); XCTAssertFalse(style([n(0, 60), n(0, 42)]).hasStrumming(v)); XCTAssertEqual(heard.parts[v]!.tracks[3].notes.contains { $0.key == 60 }, true)
        XCTAssertEqual(try Style.read(midi, name: "x").style.parts[v]!.tracks[3].notes.map(\.key), [24, 60, 100])
    }
    /// Renders the player's own engine, so nothing is heard while testing.
    func testAStrumSoundsAndTheCommandsAloneDoNot() throws {
        let raw = style([n(0, 24, 110, 900)]), p = StylePlayer(), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        try p.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        func peak(_ s: Style) throws -> Float {
            let e = expectation(description: "on"); p.play(s, part: v) { XCTAssertNil($0); e.fulfill() }; wait(for: [e], timeout: 10)
            var top: Float = 0
            for _ in 0..<40 { _ = try p.engine.renderOffline(512, to: buf); for k in 0..<Int(buf.frameLength) { top = max(top, abs(buf.floatChannelData![0][k])) } }
            return top
        }
        XCTAssertLessThan(try peak(raw), 0.001); XCTAssertGreaterThan(try peak(raw.strumming(v)), 0.01)
        p.stop()
    }
    /// KORG_SET=/path/to/some.SET prints how much of its strumming can be heard. Does nothing otherwise.
    func testRealStrumming() throws {
        guard let path = ProcessInfo.processInfo.environment["KORG_SET"] else { throw XCTSkip("needs KORG_SET") }
        var commands = 0, heard = 0, made = 0, longest = 0.0, tracks = 0
        for u in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path).appendingPathComponent("STYLE"), includingPropertiesForKeys: nil) where u.pathExtension.uppercased() == "STY" {
            for s in try KorgSet.readStyles(Data(contentsOf: u)).map(\.style) { for (p, cv) in s.parts where cv.tracks.contains(where: \.isGuitar) {
                let t = Date(), out = s.strumming(p); longest = max(longest, -t.timeIntervalSinceNow)
                for (a, b) in zip(cv.tracks, out.parts[p]!.tracks) where a.isGuitar {
                    let c = a.notes.filter { (24..<48).contains($0.key) && $0.key != 42 }
                    tracks += 1; commands += c.count; heard += c.count { GuitarMode.isStrummed($0.key) }; made += b.notes.count { !$0.isNoise } - a.notes.count { (48..<96).contains($0.key) && !$0.isNoise }
                }
            } }
        }
        print("REAL strumming: \(tracks) tracks, \(heard) of \(commands) commands heard, \(made) notes, slowest section \(Int(longest * 1000)) ms")
    }
}
