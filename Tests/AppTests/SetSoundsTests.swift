@testable import ArrangerBench
import AVFoundation
@testable import BenchCore
import XCTest

/// A made-up set whose sounds are told apart by pitch.
@MainActor final class SetSoundsTests: XCTestCase {
    private var dir: URL!
    private let v = PartID(.variation, 1), lead = KorgSetIndex.Address(msb: 121, lsb: 64, program: 0), kit = KorgSetIndex.Address(msb: 120, lsb: 64, program: 0)
    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("sounds-\(UUID().uuidString)") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// Programs of version 5.0: 0 Lead, an octave down on 440 Hz; 1 Mixed, with a built-in layer; 2 Late, whose built-in layer only sounds when the key is let go.
    private func makeSet(banks: Int = 2) throws -> KorgFolder {
        func put(_ b: Data, _ path: String) throws { let u = dir.appendingPathComponent("S.SET/" + path); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try b.write(to: u) }
        func id(_ v: Int) -> [UInt8] { MadeUp.be32(v >> 32) + MadeUp.be32(v & 0xFFFF_FFFF) }
        func osc(_ multi: Int?, octave: Int = 0, delay: Int = 0) -> [UInt8] {
            var o = [UInt8](repeating: 0, count: 198)
            if let multi { o.replaceSubrange(0..<8, with: id(multi)); o[10] = 1 }
            o[11] = 127; o[30] = UInt8(delay); o[31] = 1; o[32] = 1; o[33] = 127; o[35] = 127; o[67] = UInt8(bitPattern: Int8(octave))
            return o
        }
        func program(_ o: [[UInt8]]) -> [UInt8] { [UInt8](repeating: 0, count: 313) + o.flatMap { $0 } }
        // Key 36 has two layers, 38 a built-in drum, 40 a drum that is in no bank.
        var h = [UInt8](repeating: 0, count: 313), keys = [[UInt8]](repeating: [UInt8](repeating: 0, count: 20), count: 128); h[2] = 2
        keys[36][4] = 2; keys[36][12] = 80; keys[36][13] = 127; keys[38][1] = 2; keys[38][4] = 1; keys[38][12] = 127; keys[40][1] = 3; keys[40][4] = 1; keys[40][12] = 127
        func layer(_ drum: Int?) -> [UInt8] { [drum == nil ? 0 : 1] + [UInt8](repeating: 0, count: 23) + id(drum ?? 9) }
        let drums = h + osc(nil) + [0] + keys.flatMap { $0 } + [0x80, 4] + layer(3000) + layer(3001) + layer(nil) + layer(3002)
        func pcg(_ items: [(String, [UInt8])]) -> Data {
            let toc = items.enumerated().flatMap { i, x -> [UInt8] in let r = MadeUp.be16(2) + MadeUp.be16(2) + MadeUp.be16(8) + Array((Array(x.0.utf8) + [UInt8](repeating: 0, count: 8)).prefix(8)) + MadeUp.be16(0) + MadeUp.be16(3) + [4, 0x11, UInt8(i)]; return MadeUp.be16(r.count) + r }
            return Data(MadeUp.chunk(0x0100_0114, MadeUp.chunk(0x0200_0018, [11, 0, 0, 0, 0, 0, 0] + Array("KORF".utf8) + [0]) + MadeUp.chunk(0x0501_0018, toc) + items.flatMap { MadeUp.chunk(0x1005_0018, $0.1) } + MadeUp.chunk(0xFE00_0018, [0, 0, 0, 0])))
        }
        try put(pcg([("Lead", program([osc(2000, octave: -1)])), ("Mixed", program([osc(2000), osc(nil)])), ("Late", program([osc(2000), osc(nil, delay: 97)]))]), "SOUND/USER01.PCG")
        try put(pcg([("Kit", drums)]), "SOUND/USERDK.PCG")
        try put(MadeUp.bank([.init(name: "Tone", frames: 44100, hz: 440)], seed: 1), "PCM/RAM01.PCM")
        if banks > 1 { try put(MadeUp.bank([.init(name: "Soft", frames: 30000, hz: 330), .init(name: "Hard", frames: 30000, hz: 550)], seed: 2), "PCM/RAM02.PCM") }
        try put(Data(MadeUp.keyMap([.init(name: "Tone", id: 1 << 32 | 1, root: 69), .init(name: "Soft", id: 2 << 32 | 1), .init(name: "Hard", id: 2 << 32 | 2), .init(name: "Gone", id: 9 << 32 | 1)],
                                   [.init(name: "Tone", zones: [(0, 127, 69)])], drums: [("Soft", 1), ("Hard", 2), ("Gone", 3)])), "MULTISMP/RAM.KMP")
        return KorgFolder.scan([dir.appendingPathComponent("S.SET")])
    }
    private func style(_ notes: [StyleNote], program: Int = 0, drums: [StyleNote] = [], named: String? = nil) -> Style {
        var s = Style.template(); s.bpm = 60
        s.parts[v]!.tracks[3].bankMSB = 121; s.parts[v]!.tracks[3].bankLSB = 64; s.parts[v]!.tracks[3].program = program; s.parts[v]!.tracks[3].notes = notes
        s.parts[v]!.tracks[0].bankMSB = 120; s.parts[v]!.tracks[0].bankLSB = 64; s.parts[v]!.tracks[0].program = 0; s.parts[v]!.tracks[0].notes = drums
        s.soundNames = ["121.64.\(program)": named ?? ["Lead", "Mixed", "Late"][program], "120.64.0": "Kit"]
        return s
    }
    private func n(_ key: Int, _ velocity: Int = 100, _ length: Int = 1800) -> StyleNote { StyleNote(tick: 0, length: length, key: key, velocity: velocity) }

    func testOnlyWhatTheSetCanPlayWhollyIsTaken() async throws {
        let set = try XCTUnwrap(SetSounds(try makeSet()))
        func taken(_ s: Style) async throws -> [Int: SetSounds.Instrument] { try await set.instruments(for: s, part: v) }
        let a = try await taken(style([n(69)], drums: [n(36), n(38)]))
        XCTAssertEqual(a.keys.sorted(), [0, 3]); XCTAssertEqual(a[3]?.keys, Set(12...127), "the lowest octave would lie below the keyboard"); XCTAssertEqual(a[0]?.keys, [36], "a built-in drum and a lost one stay with the Mac")
        let again = try await taken(style([n(60)], drums: [n(36, 20)])); XCTAssertEqual(again, a, "made once")
        let mixed = try await taken(style([n(69)], program: 1)); XCTAssertEqual(mixed, [:], "half a sound would be the wrong sound")
        let late = try await taken(style([n(69)], program: 2)); XCTAssertEqual(late.keys.sorted(), [3], "the noise of the key let go is left out")
        let other = try await taken(style([n(69)], named: "Another")); XCTAssertEqual(other, [:], "a style from elsewhere means another sound by this number")
        var guitar = style([n(69)]); guitar.parts[v]!.tracks[3].isGuitar = true
        let g = try await taken(guitar); XCTAssertEqual(g, [:])
        let z = try SoundFont.read(a[0]!.bank)[0].zones; XCTAssertEqual(z.map { [$0.low, $0.high, $0.velLow, $0.velHigh] }.sorted { $0[2] < $1[2] }, [[36, 36, 1, 80], [36, 36, 81, 127]])
    }
    func testWithoutAllPartsThereIsNoSet() async throws {
        var f = try makeSet(banks: 1); let set = try XCTUnwrap(SetSounds(f)), a = try await set.instruments(for: style([n(69)], drums: [n(36)]), part: v)
        XCTAssertEqual(a.keys.sorted(), [3], "the drums are in the bank that is missing")
        let small = try XCTUnwrap(SetSounds(f, limit: 1000)), none = try await small.instruments(for: style([n(69)]), part: v); XCTAssertEqual(none, [:], "too big for the room given")
        f.keyMap = nil; XCTAssertNil(SetSounds(f))
        let map = dir.appendingPathComponent("S.SET/MULTISMP/RAM.KMP"); try Data(contentsOf: map).dropLast(60).write(to: map)
        f = try makeSetFolder(); let bad = try XCTUnwrap(SetSounds(f))
        do { _ = try await bad.instruments(for: style([n(69)]), part: v); XCTFail("a damaged key map says so") } catch {}
    }
    private func makeSetFolder() throws -> KorgFolder { KorgFolder.scan([dir.appendingPathComponent("S.SET")]) }

    /// Renders the player's own engine, so nothing is heard while testing.
    func testTheRecordingsSoundAtTheRightPitch() async throws {
        let set = try XCTUnwrap(SetSounds(try makeSet())), p = StylePlayer(), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        try p.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        func render(_ s: Style, _ sounds: [Int: SetSounds.Instrument], muted: Set<Int> = [], resumed: Bool = false) async throws -> [Float] {
            // Twice, because a sampler is only ready once it has made sound, and here nothing renders while it waits.
            var x: [Float] = []
            for _ in 0..<2 {
                if !resumed { p.stop() }
                let e = expectation(description: "on"); p.play(s, part: v, muted: muted, sounds: sounds) { XCTAssertNil($0); e.fulfill() }; await fulfillment(of: [e], timeout: 10)
                x = []
                while x.count < 30000 { _ = try p.engine.renderOffline(512, to: buf); x += Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))) }
            }
            return x
        }
        func pitch(_ x: [Float]) -> Double { PitchDetector.detect(Array(x[2000...]), sampleRate: 44100)?.frequency ?? 0 }
        let s = style([n(69)]), own = try await set.instruments(for: s, part: v), x = try await render(s, own)
        XCTAssertGreaterThan(x.map(abs).max()!, 0.01); XCTAssertEqual(pitch(x), 220, accuracy: 3, "the sound is an octave below its key")
        let held = try await render(s, own, resumed: true); XCTAssertEqual(pitch(held), 220, accuracy: 3, "a note that is held when an edit starts the loop again")
        let mac = try await render(s, [:]); XCTAssertGreaterThan(mac.map(abs).max()!, 0.005); XCTAssertGreaterThan(pitch(mac), 400, "the Mac's piano knows nothing of that")
        let hush = try await render(s, own, muted: [3]); XCTAssertLessThan(hush[15000...].map(abs).max()!, 0.001, "after the last piano note has died away")
        // A short hit rings out, and the velocity chooses the layer.
        for (velocity, hz) in [(60, 330.0), (110, 550)] {
            let d = style([], drums: [n(36, velocity, 20)]), k = try await render(d, try await set.instruments(for: d, part: v))
            XCTAssertEqual(pitch(k), hz, accuracy: 5); XCTAssertGreaterThan(k[15000..<20000].map(abs).max()!, 0.005, "long after the note has ended")
        }
        p.stop()
    }

    func testTheAppUsesThemOnlyForListening() async throws {
        let m = AppModel(); m.library.playOnSelect = false
        var f = AppModel.Found(); f.korg = try makeSet()
        let s = style([n(69)], drums: [n(36)])
        func until(_ ok: () -> Bool) async { let end = Date() + 60; while !ok(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }; XCTAssertTrue(ok()) }
        m.show(s, notes: [], set: f); XCTAssertNotNil(m.setSounds); XCTAssertTrue(m.setTracks.isEmpty, "nothing is read before Play")
        let before = m.style, midi = m.style.midi(for: .pa5x).data()
        m.togglePlay(); await until { m.setTracks.count == 2 }
        XCTAssertEqual(m.style, before); XCTAssertEqual(m.style.midi(for: .pa5x).data(), midi)
        m.editStyle("Other Sound") { $0.parts[self.v]!.tracks[3].program = 5 }
        XCTAssertEqual(m.setTracks.keys.sorted(), [0], "at once, not when the next one has been read")
        m.playsSet = false; XCTAssertTrue(m.setTracks.isEmpty); m.playsSet = true
        m.stop(); m.show(s, notes: []); XCTAssertNil(m.setSounds, "a style from elsewhere"); XCTAssertTrue(m.setTracks.isEmpty)
        m.library.close()
    }

    /// A set belongs to the style that was opened with it. The same bank and number is another sound elsewhere.
    func testTheSetComesAndGoesWithItsStyle() async throws {
        let m = AppModel(); m.library.playOnSelect = false; m.ask = { _ in 2 }
        var f = AppModel.Found(); f.korg = try makeSet()
        m.show(style([n(69)], named: "Another"), notes: []); m.show(style([n(69)]), notes: [], set: f)
        m.togglePlay(); await settled { m.setTracks.count == 1 }
        m.undo(); XCTAssertEqual(m.style.soundName(lead), "Another"); XCTAssertNil(m.setSounds); XCTAssertTrue(m.setTracks.isEmpty, "at once")
        m.redo(); XCTAssertNotNil(m.setSounds); await settled { m.setTracks.count == 1 }
        // An edit and its undo leave the set as it is, with all that was read.
        let set = try XCTUnwrap(m.setSounds); m.editStyle("Tempo") { $0.bpm = 90 }; m.undo(); XCTAssertTrue(m.setSounds === set); XCTAssertEqual(m.setTracks.count, 1)
        m.editStyle("Name") { $0.soundNames?["121.64.0"] = "Another" }; XCTAssertTrue(m.setTracks.isEmpty, "the name counts too"); m.undo()
        let u = dir.appendingPathComponent("other.abench")
        try Project(banks: [Multisample(name: "x", zones: [smallZone("a")])], style: style([n(69)], named: "Another"), model: .pa700).save(to: u)
        m.open([u]); await settled { m.projectURL != nil && !m.busy }
        XCTAssertNil(m.setSounds, "a project does not keep the set"); XCTAssertTrue(m.setTracks.isEmpty)
        m.togglePlay(); XCTAssertTrue(m.setTracks.isEmpty); m.stop(); m.library.close()
    }
    func testRaisedLevelsAreNotCutOff() async throws {
        let set = try XCTUnwrap(SetSounds(try makeSet())); var p = try await set.parts(); let s = try XCTUnwrap(p.index.sounds[lead])
        // Two zones: the raised one must fit, and the other must stay as much quieter as the set says.
        let z = p.map.multisamples[0].zones[0]; p.map.multisamples[0].zones = [z, z]
        p.map.multisamples[0].zones[0].high = 60; p.map.multisamples[0].zones[1].low = 61
        func peaks(_ level: Int) async throws -> (peaks: [Float], cut: Int) {
            p.map.multisamples[0].zones[0].level = level
            let fresh = try XCTUnwrap(SetSounds(makeSetFolder())), x = try await fresh.instrument(s, [40, 90], p), c = try SoundFont.read(XCTUnwrap(x).bank)[0].zones.sorted { $0.low < $1.low }.map { $0.channels[0] }
            return (c.map { $0.map(abs).max()! }, c[0].filter { abs($0) > 0.9999 }.count)
        }
        let plain = try await peaks(0).peaks; XCTAssertEqual(plain[0], plain[1])
        let loud = try await peaks(99); XCTAssertEqual(loud.peaks[0], min(1, 2 * plain[0]), accuracy: 0.001); XCTAssertEqual(loud.peaks[1] * 2, loud.peaks[0], accuracy: 0.001)
        // The same with a recording that is near full scale by itself.
        let bank = dir.appendingPathComponent("S.SET/PCM/RAM01.PCM"); try Data(MadeUp.bank([.init(name: "Tone", frames: 44100, hz: 440, peak: 26000)], seed: 1)).write(to: bank)
        p.library = try await XCTUnwrap(SetSounds(makeSetFolder())).parts().library
        let hot = try await peaks(99); XCTAssertEqual(hot.peaks[0], 1, accuracy: 0.001); XCTAssertEqual(hot.peaks[1], 0.5, accuracy: 0.001); XCTAssertLessThan(hot.cut, 200, "only the tops of the wave, where 0.5 would have been cut off")
    }
    /// Its sounds are of a version that the app does not know, as those of a Pa5X may be.
    func testSoundsThatCannotBeReadAreSaid() async throws {
        var f = AppModel.Found(); f.korg = try makeSet()
        func patch(_ name: String) throws {
            let u = dir.appendingPathComponent("S.SET/SOUND/" + name); var d = [UInt8](try Data(contentsOf: u))
            for i in 0..<d.count - 3 where Array(d[i..<i + 4]) == [0x10, 5, 0, 0x18] { d[i + 1] = 8 }
            try Data(d).write(to: u)
        }
        try patch("USER01.PCG")
        let m = AppModel(); m.show(style([n(69)], drums: [n(36)]), notes: [], set: f)
        m.togglePlay(); await settled { !m.fromSet.wishes.isEmpty }
        XCTAssertEqual(m.setTracks.keys.sorted(), [0], "the kit is of a known version"); XCTAssertEqual(m.fromSet.unread.tracks, [3]); XCTAssertFalse(m.fromSet.unread.isAll)
        XCTAssertTrue(StylesView.heardWith(m).help.contains("The sound of 1 track is saved in a format that this app cannot read yet"), StylesView.heardWith(m).help)
        try patch("USERDK.PCG"); m.show(style([n(69)], drums: [n(36)]), notes: [], set: f)
        m.togglePlay(); await settled { !m.fromSet.wishes.isEmpty }
        XCTAssertTrue(m.setTracks.isEmpty); XCTAssertTrue(m.fromSet.unread.isAll); XCTAssertEqual(StylesView.heardWith(m).text, "The set's sounds can't be read yet")
        m.stop(); m.library.close()
    }
    func testTheTransportCanBeReadInASmallWindow() async throws {
        let m = AppModel(); m.library.playOnSelect = false; m.endWelcome()
        var f = AppModel.Found(), s = style([n(69)]); f.korg = try makeSet(); s.parts[v]!.tracks[4].isGuitar = true; s.parts[v]!.tracks[4].notes = [n(24)]
        m.show(s, notes: [], set: f); m.togglePlay(); await settled { m.setTracks.count == 1 }; m.chordType = "Maj7"; m.chordRoot = 1; m.notice = nil
        let seen = try wordsOn(StylesView().environmentObject(m), NSSize(width: 1000, height: 640))
        for t in ["Hear on chord", "Strum", "approximate", "1 of 2 tracks from the set, roughly"] { XCTAssertTrue(seen.contains(t), "\(t) is not in: \(seen)") }
        m.stop(); m.library.close()
    }
}
