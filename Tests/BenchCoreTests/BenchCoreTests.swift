import AVFoundation
import XCTest
@testable import BenchCore

func tone(_ hz: Double, seconds: Double = 1.0, rate: Int = 44100, harmonics: Int = 6, decay: Double = 1) -> [Float] {
    (0..<Int(seconds * Double(rate))).map { i in
        let t = Double(i) / Double(rate)
        var v = 0.0
        for h in 1...harmonics where hz * Double(h) < Double(rate) / 2 { v += sin(2 * .pi * hz * Double(h) * t) / Double(h) }
        return Float(v * 0.35 * exp(-decay * t))
    }
}
func hz(_ note: Double) -> Double { 440 * pow(2, (note - 69) / 12) }

final class PitchTests: XCTestCase {
    func testEveryKeyAcrossThePiano() {
        for n in 24...105 {
            let e = PitchDetector.detect(tone(hz(Double(n))), sampleRate: 44100)
            XCTAssertEqual(e?.note, n, "note \(n)")
            XCTAssertLessThanOrEqual(abs(e?.cents ?? 99), 3, "note \(n)")
        }
    }
    func testDetuneSignAndRates() {
        for rate in [22050, 32000, 48000] {
            let e = PitchDetector.detect(tone(hz(60.30), rate: rate), sampleRate: rate)!
            XCTAssertEqual(e.note, 60); XCTAssertEqual(e.cents, 30, accuracy: 3)
            var z = Zone(name: "x", sampleRate: rate, channels: [[0, 0]]); z.detected = e; z.applyDetectedPitch()
            XCTAssertEqual(z.tune, -30, accuracy: 3)   // sharp sample is tuned down
        }
    }
    func testWeakFundamentalAndMissingFundamental() {
        let f = hz(45), x = (0..<44100).map { i -> Float in
            let t = Double(i) / 44100
            return Float([2.0, 3, 4, 5].reduce(0.0) { $0 + sin(2 * .pi * f * $1 * t) } * 0.2)
        }
        XCTAssertEqual(PitchDetector.detect(x, sampleRate: 44100)?.note, 45)
    }
    func testNoiseAndSilenceHaveNoPitch() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            XCTAssertNil(PitchDetector.detect((0..<44100).map { _ in Float.random(in: -0.5...0.5, using: &g) }, sampleRate: 44100))
        }
        XCTAssertNil(PitchDetector.detect([Float](repeating: 0, count: 44100), sampleRate: 44100))
        XCTAssertNil(PitchDetector.detect([0, 1, 0], sampleRate: 44100))
    }
}

final class FileTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func sample() -> Multisample {
        var m = Multisample(name: "Café Piano")
        for n in [48, 60, 72] {
            var z = Zone(name: "Pno \(noteName(n))", sampleRate: 44100, channels: [tone(hz(Double(n)), seconds: 0.5)])
            z.root = n; z.tune = n == 60 ? -12 : 7; z.loop = SampleLoop(start: 5000, end: 15000); m.zones.append(z)
        }
        m.zones[2].loop = nil
        m.autoMap()
        return m
    }
    func write(_ files: [(path: String, data: Data)], to d: URL) throws {
        for f in files {
            let u = d.appendingPathComponent(f.path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try f.data.write(to: u)
        }
    }
    func assertSame(_ a: Zone, _ b: Zone, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual([a.root, a.tune, a.low, a.high, a.sampleRate, a.frames], [b.root, b.tune, b.low, b.high, b.sampleRate, b.frames], file: file, line: line)
        XCTAssertEqual(a.loop, b.loop, file: file, line: line)
        let worst = zip(a.channels.joined(), b.channels.joined()).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(worst, 1 / 32000, file: file, line: line)
    }

    func testAutoMapCoversKeyboard() {
        XCTAssertEqual(sample().zones.map { [$0.low, $0.high] }, [[0, 54], [55, 66], [67, 127]])
    }
    func testKorgBankRoundTrip() throws {
        let m = sample(), b = try Korg.bank(m, named: "MyBank")
        XCTAssertEqual(Set(b.files.map(\.path)), ["MYBANK.KSC", "MYBANK/CAFEP000.KMP", "MYBANK/CAFEP000/MS000000.KSF",
                                                 "MYBANK/CAFEP000/MS000001.KSF", "MYBANK/CAFEP000/MS000002.KSF"])
        try write(b.files, to: dir)
        let r = try Korg.readKSC(dir.appendingPathComponent("MYBANK.KSC"))
        XCTAssertEqual(r.warnings, [])
        XCTAssertEqual(r.multisamples.map(\.name), ["Cafe Piano"])
        for (x, y) in zip(m.zones, r.multisamples[0].zones) { assertSame(x, y) }
        if let keep = ProcessInfo.processInfo.environment["BENCH_KEEP"] { try write(b.files, to: URL(fileURLWithPath: keep)) }
    }
    func testKorgBytesMatchSpec() {
        let k = [UInt8](Korg.ksf(name: "A", samples: [0, 0.5, -1], sampleRate: 48000, loop: SampleLoop(start: 1, end: 3), number: 7))
        XCTAssertEqual(k.count, 8 + 32 + 8 + 12 + 6 + 8 + 4 + 8 + 24)
        XCTAssertEqual(Array(k[0..<8]), Array("SMP1".utf8) + [0, 0, 0, 32])
        XCTAssertEqual(Array(k[32..<40]), [0, 0, 0, 1, 0, 0, 0, 2])
        XCTAssertEqual(Array(k[40..<66]), Array("SMD1".utf8) + [0, 0, 0, 18, 0, 0, 0xBB, 0x80, 0x20, 0, 1, 16, 0, 0, 0, 3, 0, 0, 0x40, 0, 0x80, 0])
    }
    func testStereoAndLayersBecomeSeparateMultisamples() throws {
        var m = sample()
        m.zones = [m.zones[0], m.zones[0]]
        for i in 0..<2 { m.zones[i].channels.append(m.zones[i].channels[0].map { -$0 }); m.zones[i].low = 0; m.zones[i].high = 127 }
        m.zones[0].velHigh = 63; m.zones[1].velLow = 64
        let b = try Korg.bank(m, named: "S")
        XCTAssertEqual(b.files.filter { $0.path.hasSuffix(".KMP") }.count, 4)
        m.zones[1].velLow = 1; m.zones[1].velHigh = 63
        XCTAssertThrowsError(try Korg.bank(m, named: "S"))
    }
    func testSoundFontRoundTrip() throws {
        var m = sample()
        m.zones[1].channels.append(tone(300, seconds: 0.5)); m.zones[1].velLow = 20; m.zones[1].velHigh = 90
        let d = try SoundFont.write(m), r = try SoundFont.read(d)
        XCTAssertEqual(r.count, 1); XCTAssertEqual(r[0].zones.count, 3)
        for (x, y) in zip(m.zones, r[0].zones) { assertSame(x, y); XCTAssertEqual([x.velLow, x.velHigh], [y.velLow, y.velHigh]); XCTAssertEqual(x.isStereo, y.isStereo) }
        if let keep = ProcessInfo.processInfo.environment["BENCH_KEEP"] { try d.write(to: URL(fileURLWithPath: keep).appendingPathComponent("t.sf2")) }
    }
    /// Apple's sampler is an independent SoundFont reader: play the file and measure what comes out.
    func testAppleSamplerPlaysOurSoundFontInTune() throws {
        let u = dir.appendingPathComponent("a.sf2")
        var m = sample(); for i in m.zones.indices { m.zones[i].tune = 0 }
        try SoundFont.write(m).write(to: u)
        for key in [48, 64, 76] {
            let engine = AVAudioEngine(), s = AVAudioUnitSampler()
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
            engine.attach(s); engine.connect(s, to: engine.mainMixerNode, format: fmt)
            try engine.start()
            try s.loadSoundBankInstrument(at: u, program: 0, bankMSB: 0x79, bankLSB: 0)
            s.startNote(UInt8(key), withVelocity: 100, onChannel: 0)
            var out: [Float] = []
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)!
            while out.count < 30000 {
                _ = try engine.renderOffline(4096, to: buf)
                out += Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
            }
            let e = PitchDetector.detect(out, sampleRate: 44100)
            XCTAssertEqual(e?.note, key); XCTAssertLessThanOrEqual(abs(e?.cents ?? 99), 5)
        }
    }
    func testWavKeepsRootTuneAndLoop() throws {
        for (root, tune) in [(60, 0), (60, -12), (61, 30), (45, 50), (50, -50)] {
            var z = sample().zones[0]; z.root = root; z.tune = tune; z.low = 0; z.high = 127
            let u = dir.appendingPathComponent("w.wav"); try AudioFiles.wav(z).write(to: u)
            let r = try AudioFiles.read(u)
            // 50 cents either way is the same pitch with a neighbouring root.
            XCTAssertEqual(r.root * 100 - r.tune, root * 100 - tune); XCTAssertEqual(r.loop, z.loop); XCTAssertEqual(r.frames, z.frames)
        }
    }
    func testAutoLoopIsSeamless() {
        var z = Zone(name: "t", sampleRate: 44100, channels: [tone(220, decay: 0.2)])
        XCTAssertTrue(z.autoLoop())
        let l = z.validLoop!, x = z.channels[0]
        XCTAssertLessThan(abs(x[l.start] - x[l.end]), 0.05)
        z.crossfadeLoop()
        // After the crossfade the frame before the loop end matches the frame before the loop start.
        XCTAssertEqual(z.channels[0][l.end - 1], z.channels[0][l.start - 1], accuracy: 1e-5)
    }
    func testDamagedFilesThrowInsteadOfCrashing() throws {
        var g = SystemRandomNumberGenerator()
        let sf = [UInt8](try SoundFont.write(sample())), kf = try Korg.bank(sample(), named: "X").files, mid = [UInt8](Style.template().midi().data())
        let ksf = [UInt8](kf[0].data), kmp = [UInt8](kf[3].data), u = dir.appendingPathComponent("f")
        for _ in 0..<150 {
            func hurt(_ b: [UInt8]) -> Data {
                var b = b
                for _ in 0..<8 { b[Int.random(in: 0..<b.count, using: &g)] = UInt8.random(in: 0...255, using: &g) }
                for _ in 0..<4 { b[b.count - 1 - Int.random(in: 0..<min(600, b.count), using: &g)] = UInt8.random(in: 0...255, using: &g) }
                return Data(b.prefix(Bool.random() ? b.count : Int.random(in: 0...b.count, using: &g)))
            }
            _ = try? SoundFont.read(hurt(sf)); _ = try? Style.read(hurt(mid), name: "x")
            try hurt(ksf).write(to: u); _ = try? Korg.readKSF(u)
            try hurt(kmp).write(to: u); _ = try? Korg.readKMP(u)
        }
    }
}

final class StyleTests: XCTestCase {
    func style() -> Style {
        var s = Style.template(name: "T"); s.bpm = 98
        var a = s.parts[PartID(.variation, 1)]!
        a.tracks[1].notes = (0..<8).map { StyleNote(tick: $0 * 480, length: 120, key: $0 % 2 == 0 ? 36 : 38, velocity: 100) }
        a.tracks[0].notes = [StyleNote(tick: 0, length: 3840, key: 36, velocity: 90)]   // ends exactly on the next marker
        a.tracks[3].controls = [MIDIEvent(240, .channel(status: 0xEB, d1: 0, d2: 80))]
        s.parts[PartID(.variation, 1)] = a
        s.parts[PartID(.variation, 1, 2)] = a
        var w = ChordVariation(bars: 3, beats: 6, beatUnit: 8); w.tracks[7].notes = [StyleNote(tick: 10, length: 20, key: 60, velocity: 1)]
        s.parts[PartID(.ending, 2, 2)] = w
        return s
    }
    func same(_ a: Style, _ b: Style) {
        XCTAssertEqual(a.parts.keys.sorted(), b.parts.keys.sorted())
        for (k, x) in a.parts {
            let y = b.parts[k]!
            XCTAssertEqual([x.bars, x.beats, x.beatUnit], [y.bars, y.beats, y.beatUnit], k.marker)
            for (p, q) in zip(x.tracks, y.tracks) {
                XCTAssertEqual([p.bankMSB, p.bankLSB, p.program, p.expression], [q.bankMSB, q.bankLSB, q.program, q.expression])
                XCTAssertEqual(p.notes.map { [$0.tick, $0.length, $0.key, $0.velocity] }, q.notes.map { [$0.tick, $0.length, $0.key, $0.velocity] })
                XCTAssertEqual(p.controls, q.controls)
            }
        }
    }
    func testKorgRoundTripAndHeader() throws {
        let d = style().midi().data()
        XCTAssertEqual([UInt8](d)[8..<12], [0, 0, 0, 1])   // format 0, one track
        let r = try Style.read(d, name: "T")
        XCTAssertEqual(r.notes, []); XCTAssertEqual(r.style.bpm, 98, accuracy: 0.01)
        same(style(), r.style)
    }
    func testMarkersFollowTheManual() {
        for id in style().parts.keys {
            XCTAssertNotNil(id.marker.range(of: "^(v[1-4]cv[1-6]|[ife][12]cv[12])$", options: .regularExpression))
            XCTAssertEqual(PartID(marker: id.marker), id)
        }
        XCTAssertNil(PartID(marker: "v5cv1")); XCTAssertNil(PartID(marker: "i1cv3")); XCTAssertNil(PartID(marker: "v1cv1 chorus"))
    }
    func testSetupEventsSitOnTickZeroOfEachPart() {
        let e = style().midi().events
        for (i, x) in e.enumerated() {
            guard case .meta(6, _) = x.kind else { continue }
            XCTAssertTrue(e[..<i].allSatisfy { $0.tick <= x.tick })
            XCTAssertFalse(e[..<i].contains { if case let .channel(s, _, _) = $0.kind { return s & 0xF0 == 0x90 && $0.tick == x.tick }; return false })
            guard case .meta(0x58, _) = e[i + 1].kind else { return XCTFail("time signature must follow the marker") }
        }
    }
    func testAppleSequencerAcceptsExport() throws {
        let q = AVAudioSequencer(audioEngine: AVAudioEngine())
        try q.load(from: style().midi().data(), options: [])
        XCTAssertFalse(q.tracks.isEmpty)
    }
    func testYamahaImportFollowsCasm() throws {
        var f = MIDIFile(); f.ppq = 480
        func m(_ t: Int, _ s: String) -> MIDIEvent { MIDIEvent(t, .meta(type: 6, data: Array(s.utf8))) }
        func ch(_ t: Int, _ s: UInt8, _ a: UInt8, _ b: UInt8) -> MIDIEvent { MIDIEvent(t, .channel(status: s, d1: a, d2: b)) }
        f.events = [MIDIEvent(0, .meta(type: 0x58, data: [4, 2, 24, 8])), m(0, "SFF1"), m(0, "SInt"), ch(0, 0xC0, 38, 0),
                    m(1920, "Main A"), ch(1920, 0x90, 40, 99), ch(1920, 0x99, 36, 100), ch(2000, 0x99, 36, 0), ch(3840, 0x80, 40, 0),
                    m(3840, "Fill In CC"), ch(3840, 0x99, 38, 90), ch(3900, 0x99, 38, 0)]
        f.endTick = 5760
        var tab = [UInt8](repeating: 0, count: 27); tab[9] = 10   // source channel 1 feeds Bass
        var tab2 = tab; tab2[0] = 9; tab2[9] = 9                    // source channel 10 feeds Rhythm
        var w = ByteWriter()
        w.data = f.data()
        w.beChunk("CASM") { $0.beChunk("CSEG") {
            $0.beChunk("Sdec") { $0.data.append(contentsOf: Array("Main A,Fill In CC".utf8)) }
            $0.beChunk("Ctab") { $0.data.append(contentsOf: tab) }; $0.beChunk("Ctab") { $0.data.append(contentsOf: tab2) } } }
        let r = try Style.read(w.data, name: "Y"), v = r.style.parts[PartID(.variation, 1)]!
        XCTAssertEqual(r.style.parts.count, 1)
        XCTAssertEqual(v.tracks[0].notes.map(\.key), [40]); XCTAssertEqual(v.tracks[0].notes[0].length, 1920)
        XCTAssertEqual(v.tracks[0].program, 38); XCTAssertEqual(v.tracks[1].notes.map(\.key), [36])
        XCTAssertTrue(r.notes.contains { $0.contains("Fill In CC") })
    }
    func testPlainMidiBecomesVariationOne() throws {
        var f = MIDIFile(); f.events = [MIDIEvent(0, .channel(status: 0x99, d1: 36, d2: 90)), MIDIEvent(100, .channel(status: 0x99, d1: 36, d2: 0)),
                                       MIDIEvent(100, .channel(status: 0x90, d1: 60, d2: 90))]; f.endTick = 2000
        let r = try Style.read(f.data(), name: "p")
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.bars, 2)
        XCTAssertEqual(r.notes.count, 2)
    }
}

final class PlayerTests: XCTestCase {
    /// Renders the player's own engine offline, so nothing is heard while testing.
    func testStylePlayerLoopsAndHonoursMutes() throws {
        func render(_ muted: Set<Int>) throws -> (first: Float, later: Float) {
            var s = Style.template(); s.bpm = 240
            var cv = s.parts[PartID(.variation, 1)]!; cv.bars = 1
            cv.tracks[1].notes = [StyleNote(tick: 0, length: 200, key: 38, velocity: 120)]
            cv.tracks[2].notes = [StyleNote(tick: 0, length: 200, key: 38, velocity: 120)]
            s.parts[PartID(.variation, 1)] = cv
            let p = StylePlayer(), fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            try p.engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
            let started = expectation(description: "started")
            p.play(s, part: PartID(.variation, 1), muted: muted) { XCTAssertNil($0); started.fulfill() }
            wait(for: [started], timeout: 10)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512)!
            var x: [Float] = []
            while x.count < 44100 * 3 {
                _ = try p.engine.renderOffline(512, to: buf)
                x += Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
            }
            p.stop()
            func peak(_ r: Range<Int>) -> Float { x[r].map(abs).max()! }
            return (peak(0..<44100), peak(88200..<132300))   // the bar lasts one second
        }
        let heard = try render([]), silent = try render([1, 2])
        XCTAssertGreaterThan(heard.first, 0.01); XCTAssertGreaterThan(heard.later, 0.01, "should still sound on the third pass")
        XCTAssertLessThan(silent.first, 0.001)
    }
    /// The app creates both players at launch, so that must never wait for the sound device.
    func testCreatingPlayersIsInstant() {
        let t = Date()
        let a = SamplePlayer(), b = StylePlayer()
        XCTAssertNil(b.progress); a.off(60); b.stop()
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }
}
