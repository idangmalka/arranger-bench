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
    func testShortNoteWithSilentTail() {
        for tail in [0.5, 2.0, 5.0] {
            for noise in [Float(0), 1e-5] {
                let x = tone(440, seconds: 0.3) + (0..<Int(44100 * tail)).map { _ in Float.random(in: -1...1) * noise }
                XCTAssertEqual(PitchDetector.detect(x, sampleRate: 44100)?.note, 69, "tail \(tail)")
            }
        }
    }
    func testNoisyBassStaysInTune() {
        let x = tone(hz(28)).map { $0 + Float.random(in: -0.02...0.02) }
        let e = PitchDetector.detect(x, sampleRate: 44100)
        XCTAssertEqual(e?.note, 28); XCTAssertLessThan(abs(e?.cents ?? 99), 12)
    }
    func testInharmonicSoundsAreFlagged() {
        // Church-bell partials: whatever is reported must carry a warning.
        let x = (0..<88200).map { i -> Float in let t = Double(i) / 44100
            return Float([(0.5, 0.6), (1, 0.8), (1.2, 0.7), (1.5, 0.5), (2, 0.9), (2.5, 0.3), (2.67, 0.3), (3, 0.3)].reduce(0.0) { $0 + $1.1 * sin(2 * .pi * 523.25 * $1.0 * t) } * exp(-t) * 0.15) }
        if let e = PitchDetector.detect(x, sampleRate: 44100) { XCTAssertTrue(e.isUncertain || abs(e.frequency - 261.6) < 8 || abs(e.frequency - 523) < 15, "\(e)") }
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
        let m = sample(), b = try Korg.export([m], named: "MyBank", for: .workstation)
        XCTAssertEqual(Set(b.files.map(\.path)), ["MYBANK.KSC", "MYBANK/CAFEPIAN.KMP", "MYBANK/CAFEPIAN/MS000000.KSF",
                                                 "MYBANK/CAFEPIAN/MS000001.KSF", "MYBANK/CAFEPIAN/MS000002.KSF"])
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
        let old = try Korg.export([m], named: "S", for: .pa4x), new = try Korg.export([m], named: "S", for: .pa5x)
        XCTAssertEqual(old.items.map(\.file), ["S/CAFEP1-L.KMP", "S/CAFEP1-R.KMP", "S/CAFEP2-L.KMP", "S/CAFEP2-R.KMP"])
        XCTAssertEqual(new.items.map(\.file), ["S/CAFEP1_L.KMP", "S/CAFEP1_R.KMP", "S/CAFEP2_L.KMP", "S/CAFEP2_R.KMP"])
        XCTAssertFalse(new.files.contains { $0.path.hasSuffix("KSC") })
        XCTAssertTrue(new.items[2].about.contains("velocity 64–127"))
        m.zones[1].velLow = 1; m.zones[1].velHigh = 63
        XCTAssertThrowsError(try Korg.export([m], named: "S", for: .pa4x))
    }
    func testWholeBankWithClashingNamesReopensComplete() throws {
        var a = sample(), b = sample(), c = sample()
        a.name = "Piano Soft"; b.name = "Piano Soft 2"; c.name = "פסנתר"
        for i in a.zones.indices { a.zones[i].channels.append(a.zones[i].channels[0].map { $0 / 2 }) }
        let e = try Korg.export([a, b, c], named: "All", for: .workstation)
        XCTAssertEqual(Set(e.files.map(\.path)).count, e.files.count)
        for f in e.files { XCTAssertLessThanOrEqual((f.path as NSString).lastPathComponent.count, 12, f.path) }
        try write(e.files, to: dir)
        let r = try Korg.readKSC(dir.appendingPathComponent("ALL.KSC"))
        XCTAssertEqual(r.multisamples.count, 3)
        XCTAssertEqual(r.multisamples[0].name, "Piano Soft")
        for (x, y) in zip(a.zones, r.multisamples[0].zones) { assertSame(x, y); XCTAssertTrue(y.isStereo) }
    }
    func testGapsStaySilentAndFixedPitchSurvives() throws {
        var m = Multisample(name: "Kit", zones: (0..<3).map { Zone(name: "D\($0)", sampleRate: 44100, channels: [tone(200, seconds: 0.2)]) })
        m.mapDrums(); m.zones[2].low = 50; m.zones[2].high = 52; m.zones[2].fixedPitch = true
        try write(try Korg.export([m], named: "K", for: .workstation).files, to: dir)
        let z = try Korg.readKSC(dir.appendingPathComponent("K.KSC")).multisamples[0].zones
        XCTAssertEqual(z.map(\.name), ["Silence", "D0", "D1", "Silence", "D2"])
        XCTAssertEqual(z.map { [$0.low, $0.high] }, [[0, 35], [36, 36], [37, 37], [38, 49], [50, 52]])
        XCTAssertTrue(z[4].fixedPitch)
    }
    func testSamplesAreBroughtInsideKorgLimits() throws {
        var hi = Zone(name: "Hi", sampleRate: 96000, channels: [tone(440, seconds: 1, rate: 96000)]); hi.loop = SampleLoop(start: 24000, end: 48000)
        let long = Zone(name: "Long", sampleRate: 48000, channels: [[Float](repeating: 0.1, count: 1_200_000)])
        let e = try Korg.export([Multisample(name: "A", zones: [hi]), Multisample(name: "B", zones: [long])], named: "L", for: .workstation)
        XCTAssertEqual(e.notes.count, 2)
        try write(e.files, to: dir)
        let r = try Korg.readKSC(dir.appendingPathComponent("L.KSC")).multisamples
        XCTAssertEqual([r[0].zones[0].sampleRate, r[0].zones[0].frames], [48000, 48000]); XCTAssertEqual(r[0].zones[0].loop, SampleLoop(start: 12000, end: 24000))
        XCTAssertEqual(PitchDetector.detect(r[0].zones[0].mono, sampleRate: 48000)?.note, 69)
        XCTAssertEqual(r[1].zones[0].frames, 1_048_576)
    }
    func testSharedStereoAttenuationAndSeveralInstruments() throws {
        var m = sample(); m.zones = [m.zones[0]]; m.zones[0].channels.append(m.zones[0].channels[0])
        var d = [UInt8](try SoundFont.write([m, sample()], name: "Two"))
        XCTAssertEqual(try SoundFont.read(Data(d)).map(\.zones.count), [1, 3])
        // Turn both pan generators into 10 dB of attenuation.
        let igen = d.indices.dropLast(8).filter { d[$0] == 17 && d[$0 + 1] == 0 && [12, 244, 1, 254].contains(Int(d[$0 + 2])) && Int(Int16(bitPattern: UInt16(d[$0 + 2]) | UInt16(d[$0 + 3]) << 8)).magnitude == 500 }.suffix(2)
        XCTAssertEqual(igen.count, 2)
        for i in igen { d[i] = 48; d[i + 2] = 100; d[i + 3] = 0 }
        let z = try SoundFont.read(Data(d))[0].zones[0]
        XCTAssertEqual(z.channels[0], z.channels[1]); XCTAssertEqual(z.peak, m.zones[0].peak * 0.3162, accuracy: 0.001)
    }
    func testBrokenFloatsAndOffByOneLoops() throws {
        var z = sample().zones[0]; z.channels[0][10] = .nan; z.channels[0][11] = .infinity
        _ = try SoundFont.write(Multisample(name: "n", zones: [z])); _ = AudioFiles.wav(z)
        z.loop = SampleLoop(start: 100, end: z.frames)
        var w = [UInt8](AudioFiles.wav(z)); let at = w.firstRange(of: Array("smpl".utf8))!.lowerBound + 8 + 36 + 12
        XCTAssertEqual(Int(w[at]) | Int(w[at + 1]) << 8, z.frames - 1); w[at] &+= 1
        let u = dir.appendingPathComponent("o.wav"); try Data(w).write(to: u)
        XCTAssertEqual(try AudioFiles.read(u).loop, z.loop)
    }
    func testAiffRootAndLoop() throws {
        var w = ByteWriter()
        w.beChunk("FORM") {
            $0.tag("AIFF")
            $0.beChunk("COMM") { $0.be16(1); $0.be32(5000); $0.be16(16); $0.data.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]) }
            $0.beChunk("MARK") { $0.be16(2); $0.be16(1); $0.be32(100); $0.u8(3); $0.tag("beg"); $0.be16(2); $0.be32(4900); $0.u8(2); $0.tag("en"); $0.u8(0) }
            $0.beChunk("INST") { $0.u8(45); $0.u8(-7); for v in [0, 127, 1, 127] { $0.u8(v) }; $0.be16(0); $0.be16(1); $0.be16(1); $0.be16(2); $0.be16(0); $0.be16(0); $0.be16(0) }
            $0.beChunk("SSND") { $0.be32(0); $0.be32(0); $0.pcm(Array(tone(110).prefix(5000)), bigEndian: true) }
        }
        let u = dir.appendingPathComponent("a.aiff"); try w.data.write(to: u)
        let z = try AudioFiles.read(u)
        XCTAssertEqual([z.root, z.tune, z.frames], [45, -7, 5000]); XCTAssertEqual(z.loop, SampleLoop(start: 100, end: 4900))
    }
    func testUnequalLayersKeepNotesApart() throws {
        var m = Multisample(name: "L")
        for (root, levels) in [(60, [0.2, 0.9]), (64, [0.5]), (67, [0.1, 0.4, 0.9])] as [(Int, [Float])] {
            for l in levels { var z = Zone(name: "\(root) \(l)", sampleRate: 44100, channels: [tone(300, seconds: 0.2).map { $0 * l }]); z.root = root; m.zones.append(z) }
        }
        try m.layerByLoudness()
        for key in 0...127 { for vel in 1...127 {
            XCTAssertEqual(m.zones.filter { $0.low <= key && key <= $0.high && $0.velLow <= vel && vel <= $0.velHigh }.count, 1, "key \(key) vel \(vel)")
        } }
    }
    func testAddingSamplesNeverDisturbsAMap() {
        func p(_ n: Int) -> Zone { var z = Zone(name: "p\(n)", sampleRate: 44100, channels: [[0, 1]]); z.root = n; z.rootFromFile = true; return z }
        let noise = Zone(name: "noise", sampleRate: 44100, channels: [[0, 1]])
        var m = Multisample(name: "m"); XCTAssertTrue(m.add([p(48), p(60)]).isEmpty)
        let before = m.zones
        XCTAssertEqual(m.add([noise]).map(\.name), ["noise"]); XCTAssertEqual(m.zones, before)
        XCTAssertTrue(m.add([p(72)]).isEmpty); XCTAssertEqual(m.zones.map(\.low), [0, 55, 67])   // untouched automatic map is redone
        m.zones[1].high = 60; let hand = m.zones
        XCTAssertTrue(m.add([p(63)]).isEmpty); XCTAssertEqual(Array(m.zones.prefix(3)), hand); XCTAssertEqual([m.zones[3].low, m.zones[3].high], [61, 66])
        var kit = Multisample(name: "k"); var kick = noise; kick.detected = PitchEstimate(frequency: 49, confidence: 0.9)
        _ = kit.add([kick, noise, noise, noise]); XCTAssertEqual(kit.zones.map(\.low), [36, 37, 38, 39])
    }
    func testProjectRoundTripAndDamage() throws {
        var m = sample(); m.zones[1].channels.append(m.zones[1].channels[0].map { $0 * 1.5 }); m.zones[1].velHigh = 90
        var s = Style.template(name: "Mine"); s.parts[PartID(.breakdown, 1, 2)] = ChordVariation(bars: 3)
        s.parts[PartID(.variation, 1)]!.tracks[3].source = SourceChord(root: 9, type: "m7")
        let p = Project(banks: [m, m], style: s, model: .pa5x), u = dir.appendingPathComponent("a.abench")
        try p.save(to: u); try p.save(to: u)
        let r = try Project.open(u)
        XCTAssertEqual(r.warnings, []); XCTAssertEqual(r.project.style, s); XCTAssertEqual(r.project.model, .pa5x)
        XCTAssertEqual(r.project.banks[0], m); XCTAssertEqual(r.project.banks[1].zones.map(\.channels), m.zones.map(\.channels))
        let audio = try FileManager.default.contentsOfDirectory(at: u.appendingPathComponent("Audio"), includingPropertiesForKeys: nil)
        XCTAssertLessThan(audio.count, 6, "equal audio is stored once")
        // The stereo sample, which both multisamples share.
        try Data([1, 2, 3]).write(to: audio.first { $0.pathExtension == "f32" && (try? Data(contentsOf: $0).count) == m.zones[1].frames * 8 }!)
        let hurt = try Project.open(u)
        XCTAssertEqual(hurt.warnings.count, 2); XCTAssertEqual(hurt.project.banks.map(\.zones.count), [2, 2])
        try Data("{}".utf8).write(to: u.appendingPathComponent("project.json")); XCTAssertThrowsError(try Project.open(u))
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
        XCTAssertGreaterThan(z.autoLoop() ?? 0, 0.9)
        let l = z.validLoop!, x = z.channels[0]
        XCTAssertLessThan(abs(x[l.start] - x[l.end]), 0.05)
        z.crossfadeLoop()
        // After the crossfade the frame before the loop end matches the frame before the loop start.
        XCTAssertEqual(z.channels[0][l.end - 1], z.channels[0][l.start - 1], accuracy: 1e-5)
    }
    func testLoopStaysInSustainAndDecaysAreSmoothed() {
        // Steady sound with a release: the loop must end before the release.
        let steady = tone(220, seconds: 2.4, harmonics: 12, decay: 0), rel = tone(220, seconds: 0.8, harmonics: 12, decay: 6)
        var z = Zone(name: "r", sampleRate: 44100, channels: [steady + rel])
        XCTAssertNotNil(z.autoLoop()); XCTAssertLessThan(z.validLoop?.end ?? .max, steady.count + 4000)
        // Decaying piano-like tones: no step at the seam larger than the sound's own steps nearby.
        for n in [33, 48, 60, 72] {
            var p = Zone(name: "p", sampleRate: 44100, channels: [tone(hz(Double(n)), seconds: 5, harmonics: 8, decay: 1)])
            guard p.autoLoop() != nil, let l = p.validLoop else { XCTFail("no loop for \(n)"); continue }
            let x = p.channels[0], normal = (l.start..<l.start + 2000).map { abs(x[$0 + 1] - x[$0]) }.max()!
            XCTAssertLessThan(abs(x[l.start] - x[l.end - 1]), normal * 1.6, "note \(n)")
        }
        var noise = Zone(name: "n", sampleRate: 44100, channels: [(0..<44100).map { _ in Float.random(in: -1...1) }])
        XCTAssertNil(noise.autoLoop())
    }
    func testDamagedFilesThrowInsteadOfCrashing() throws {
        var g = SystemRandomNumberGenerator()
        let sf = [UInt8](try SoundFont.write(sample())), kf = try Korg.export([sample()], named: "X", for: .pa4x).files, mid = [UInt8](Style.template().midi().data())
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
        for k in s.parts.keys where s.parts[k]!.isEmpty { s.parts[k]!.tracks[2].notes = [StyleNote(tick: 0, length: 60, key: 54, velocity: 80)] }
        return s
    }
    func same(_ a: Style, _ b: Style) {
        XCTAssertEqual(a.parts.keys.sorted(), b.parts.keys.sorted())
        for (k, x) in a.parts {
            let y = b.parts[k]!
            XCTAssertEqual([x.bars, x.beats, x.beatUnit], [y.bars, y.beats, y.beatUnit], k.marker)
            for (p, q) in zip(x.tracks, y.tracks) {
                // A track without a sound of its own keeps the previous section's, as it would when played.
                if p.program != nil { XCTAssertEqual([p.bankMSB, p.bankLSB, p.program, p.expression], [q.bankMSB, q.bankLSB, q.program, q.expression]) }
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
            XCTAssertNotNil(id.marker.range(of: "^(v[1-4]cv[1-6]|[ie][1-3]cv[12]|f[1-4]cv[12]|brcv[12])$", options: .regularExpression))
            XCTAssertEqual(PartID(marker: id.marker), id)
        }
        XCTAssertEqual(PartID(marker: "br"), PartID(.breakdown, 1)); XCTAssertNil(PartID(marker: "v5cv1")); XCTAssertNil(PartID(marker: "i1cv3")); XCTAssertNil(PartID(marker: "v1cv1 chorus"))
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
        var tab = [UInt8](repeating: 0, count: 27); tab[9] = 10; for i in 13..<18 { tab[i] = 0xFF }   // source channel 1 feeds Bass
        var tab2 = tab; tab2[0] = 9; tab2[9] = 9                    // source channel 10 feeds Rhythm
        var w = ByteWriter()
        w.data = f.data()
        w.beChunk("CASM") { $0.beChunk("CSEG") {
            $0.beChunk("Sdec") { $0.data.append(contentsOf: Array("Main A,Fill In CC".utf8)) }
            $0.beChunk("Ctab") { $0.data.append(contentsOf: tab) }; $0.beChunk("Ctab") { $0.data.append(contentsOf: tab2) } } }
        let r = try Style.read(w.data, name: "Y"), v = r.style.parts[PartID(.variation, 1)]!
        XCTAssertEqual(r.style.parts.keys.sorted(), [PartID(.variation, 1), PartID(.fill, 3)])
        XCTAssertEqual(v.tracks[0].notes.map(\.key), [40]); XCTAssertEqual(v.tracks[0].notes[0].length, 1920)
        XCTAssertEqual(v.tracks[0].program, 38); XCTAssertEqual(v.tracks[1].notes.map(\.key), [36])
        XCTAssertEqual(v.tracks[0].source, SourceChord(root: 0, type: "Maj"))
    }
    func testPlainMidiBecomesVariationOne() throws {
        var f = MIDIFile(); f.events = [MIDIEvent(0, .channel(status: 0x99, d1: 36, d2: 90)), MIDIEvent(100, .channel(status: 0x99, d1: 36, d2: 0)),
                                       MIDIEvent(100, .channel(status: 0x90, d1: 60, d2: 90))]; f.endTick = 2000
        let r = try Style.read(f.data(), name: "p")
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.bars, 2)
        XCTAssertEqual(r.notes.count, 2); XCTAssertEqual(r.style.tempoUnknown, true)
    }

    // MARK: Reviewer findings

    func marker(_ t: Int, _ s: String) -> MIDIEvent { MIDIEvent(t, .meta(type: 6, data: Array(s.utf8))) }
    func ev(_ t: Int, _ s: UInt8, _ a: UInt8, _ b: UInt8 = 0) -> MIDIEvent { MIDIEvent(t, .channel(status: s, d1: a, d2: b)) }
    func file(_ e: [MIDIEvent], end: Int) -> MIDIFile { var f = MIDIFile(); f.events = e; f.endTick = end; return f }

    func testForeignMarkersDoNotCutSections() throws {
        let r = try Style.read(file([marker(0, "v1cv1"), ev(0, 0x99, 36, 90), ev(60, 0x89, 36), marker(1920, "Loop"), ev(3840, 0x99, 38, 90), ev(3900, 0x89, 38),
                                     marker(7680, "x9cv1"), marker(9600, "br"), ev(9600, 0x99, 40, 90), ev(9700, 0x89, 40)], end: 11520).data(), name: "f")
        XCTAssertEqual(r.style.parts.keys.sorted().map(\.marker), ["v1cv1", "brcv1"])
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.bars, 4); XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.tracks[1].notes.count, 2)
        XCTAssertTrue(r.notes.contains { $0.contains("Loop") }); XCTAssertTrue(r.notes.contains { $0.contains("x9cv1") })
    }
    func testSoundsCarryForwardInMarkerFiles() throws {
        let r = try Style.read(file([marker(0, "i1cv1"), ev(0, 0xCB, 24), ev(0, 0x9B, 60, 90), ev(60, 0x8B, 60), marker(1920, "v1cv1"), ev(1920, 0x9B, 60, 90), ev(2000, 0x8B, 60)], end: 3840).data(), name: "f")
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.tracks[3].program, 24)
    }
    func testPedalReleasedOnBoundary() throws {
        let r = try Style.read(file([marker(0, "v1cv1"), ev(0, 0xBB, 64, 127), ev(0, 0x9B, 60, 90), ev(60, 0x8B, 60), ev(1920, 0xBB, 64, 0), marker(1920, "v2cv1"), ev(1920, 0x9B, 60, 90), ev(2000, 0x8B, 60)], end: 3840).data(), name: "f")
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.tracks[3].controls, [ev(0, 0xBB, 64, 127), ev(1919, 0xBB, 64, 0)])
        XCTAssertEqual(r.style.parts[PartID(.variation, 2)]?.tracks[3].controls, [])
    }
    func testOverlapsAreUnambiguous() throws {
        var s = Style(name: "o"), cv = ChordVariation()
        cv.tracks[3].notes = [StyleNote(tick: 0, length: 960, key: 60, velocity: 90), StyleNote(tick: 240, length: 240, key: 60, velocity: 80), StyleNote(tick: 240, length: 100, key: 60, velocity: 70)]
        s.parts[PartID(.variation, 1)] = cv
        let n = try Style.read(s.midi().data(), name: "o").style.parts[PartID(.variation, 1)]!.tracks[3].notes
        XCTAssertEqual(n.map { [$0.tick, $0.length, $0.velocity] }, [[0, 240, 90], [240, 100, 70], [240, 240, 80]], "Notes that begin together all stay, with their lengths")
    }
    func testEmptySectionsAreNotExported() {
        XCTAssertTrue(Style.template().exportedParts.isEmpty)
        XCTAssertEqual(Style.template().parts.count, 15)
        XCTAssertFalse(Style.template().exportNotes(for: .pa4x).isEmpty)
    }
    func testIgnoredControllersAreDroppedAndReported() {
        var s = Style(name: "c"), cv = ChordVariation()
        cv.tracks[3].notes = [StyleNote(tick: 0, length: 10, key: 5, velocity: 9)]; cv.tracks[3].program = 1
        cv.tracks[3].controls = [ev(5, 0xBB, 1, 3), ev(5, 0xBB, 91, 3), ev(5, 0xBB, 99, 3), ev(6, 0xEB, 0, 3)]
        s.parts[PartID(.variation, 1)] = cv
        func ccs(_ m: KeyboardModel) -> [UInt8] { s.midi(for: m).events.compactMap { if case let .channel(st, a, _) = $0.kind, st == 0xBB, a != 11 { return a }; return nil } }
        XCTAssertEqual(ccs(.pa4x), [1]); XCTAssertEqual(ccs(.pa5x), [1, 91])
        XCTAssertTrue(s.exportNotes(for: .pa4x).contains { $0.contains("CC 91, CC 99") })
        XCTAssertTrue(s.exportNotes(for: .pa5x).contains { $0.contains("below C0") })
        XCTAssertTrue(s.sheet(for: .pa5x).contains("Set the file type"))
    }
    func testOddChunksAndFormatTwo() throws {
        var w = ByteWriter()
        let one = [UInt8](file([ev(0, 0x99, 36, 90), ev(9, 0x89, 36)], end: 1920).data())
        w.data = Data(one[..<8]); w.be16(1); w.be16(2); w.be16(480); w.data.append(contentsOf: one[14...]); w.beChunk("XFIH") { $0.be32(1) }; w.data.append(contentsOf: one[14...])
        XCTAssertEqual(try Style.read(w.data, name: "x").style.parts.count, 1)
        var two = one; two[9] = 2; XCTAssertThrowsError(try Style.read(Data(two), name: "x"))
        var coarse = one; coarse[12] = 0; coarse[13] = 1
        _ = try? Style.read(Data(coarse), name: "x")
    }

    /// One CASM record: source, destination, chord bits, and the chord it was recorded in.
    func ctab(_ src: UInt8, _ name: String, _ dst: UInt8, _ chords: UInt64, root: UInt8 = 0, type: UInt8 = 2, ntr: UInt8 = 0, ntt: UInt8 = 1) -> [UInt8] {
        [src] + Array(name.padding(toLength: 8, withPad: " ", startingAt: 0).utf8) + [dst, 0, 0x0F, 0xFF] + (0..<5).reversed().map { UInt8(chords >> (8 * UInt64($0)) & 255) } + [root, type, ntr, ntt, 0, 0, 127, 0, 0]
    }
    func yamaha(_ e: [MIDIEvent], end: Int, _ segs: [(String, [[UInt8]])]) throws -> StyleImport {
        var w = ByteWriter(); w.data = file(e, end: end).data()
        w.beChunk("CASM") { c in for s in segs { c.beChunk("CSEG") { g in
            g.beChunk("Sdec") { $0.data.append(contentsOf: Array(s.0.utf8)) }
            for t in s.1 { g.beChunk("Ctab") { $0.data.append(contentsOf: t) } } } } }
        return try Style.read(w.data, name: "y")
    }
    func testYamahaChordMasksBecomeChordVariations() throws {
        let all: UInt64 = 0x3_FFFF_FFFF, minor: UInt64 = 0b11111 << 8, crash: UInt64 = 1 << 34
        let r = try yamaha([marker(0, "SFF1"), marker(0, "SInt"), ev(0, 0xC1, 38), ev(0, 0xC5, 39), marker(1920, "Main A"),
                            ev(1920, 0x98, 49, 99), ev(1930, 0x88, 49), ev(1920, 0x99, 36, 99), ev(1930, 0x89, 36), ev(2400, 0x99, 38, 99), ev(2410, 0x89, 38),
                            ev(1920, 0x91, 39, 80), ev(1990, 0x81, 39), ev(1920, 0x95, 40, 80), ev(1990, 0x85, 40)], end: 3840,
                           [("Main A", [ctab(8, "Crash", 9, crash), ctab(9, "Dr", 9, all), ctab(1, "BsMin", 10, minor, root: 9, type: 10), ctab(5, "BsMaj", 10, all & ~minor)])])
        let a = r.style.parts[PartID(.variation, 1, 1)]!, b = r.style.parts[PartID(.variation, 1, 2)]!
        XCTAssertEqual(r.style.parts.count, 2)
        XCTAssertEqual(a.tracks[1].notes.map(\.key), [36, 38]); XCTAssertEqual(b.tracks[1].notes.map(\.key), [36, 38])
        XCTAssertEqual([a.tracks[0].notes[0].key, b.tracks[0].notes[0].key], [40, 39]); XCTAssertEqual([a.tracks[0].program, b.tracks[0].program], [39, 38])
        XCTAssertEqual(b.tracks[0].source?.name, "Am7"); XCTAssertEqual(b.chords.first, "m"); XCTAssertTrue(a.chords.contains("Maj7"))
    }
    func testYamahaLayersMoveToFreeTracksAndFadesDoNotLeak() throws {
        let all: UInt64 = 0x3_FFFF_FFFF
        let r = try yamaha([marker(0, "SFF1"), ev(0, 0xBC, 11, 100), marker(1920, "Ending A"), ev(1920, 0x9C, 60, 80), ev(1990, 0x8C, 60), ev(2000, 0xBC, 11, 0), ev(2000, 0xCC, 48),
                            marker(3840, "Ending B"), ev(3840, 0x9C, 60, 80), ev(3990, 0x8C, 60), ev(3850, 0x9C, 62, 80), ev(3990, 0x8C, 62), ev(3840, 0x92, 72, 80), ev(3990, 0x82, 72)], end: 5760,
                           [("Ending A,Ending B", [ctab(12, "A", 14, all), ctab(2, "B", 14, all, root: 0, type: 10)])])
        let e = r.style.parts[PartID(.ending, 2)]!
        XCTAssertEqual(e.tracks[6].expression, 100); XCTAssertEqual(e.tracks[6].program, 0); XCTAssertEqual(e.tracks[6].notes.count, 2)
        XCTAssertEqual(e.tracks[7].notes.map(\.key), [72])
    }
    func testChordPreview() {
        func f(_ keys: [Int], _ root: Int, _ type: String) -> [Int] { keys.map { Style.follow($0, from: nil, root: root, type: type) } }
        XCTAssertEqual(f([60, 64, 67, 71], 0, "m7"), [60, 63, 67, 70]); XCTAssertEqual(f([60, 64, 67], 5, "Maj"), [65, 69, 72]); XCTAssertEqual(f([60, 64, 67], 9, "m"), [57, 60, 64])
        XCTAssertEqual([60, 63, 67].map { Style.follow($0, from: SourceChord(root: 0, type: "m7"), root: 0, type: "Maj") }, [60, 64, 67])
    }
    func testMidiPackets() {
        XCTAssertEqual(MIDIInput.notes(in: [0x2093_3C64, 0x10F8_0000, 0x3016_0000, 0, 0x2083_3C40, 0x2093_3E00]).map { [$0.key, $0.velocity] }, [[60, 100], [60, 0], [62, 0]])
        XCTAssertEqual([noteNumber("C4"), noteNumber("f#2"), noteNumber("Bb-1"), noteNumber("61"), noteNumber("H2"), noteNumber("C12")], [60, 42, 10, 61, nil, nil])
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
    /// RX noises and the strumming commands of a guitar track are not heard: not from the start, and not when an edit starts the loop again in the middle.
    /// All in one run, because each engine made in one process adds to the risk of a crash inside CoreAudio.
    func testNoisesAndGuitarCommandsAreNotHeard() throws {
        for silent in [true, false] {
            var s = Style.template(); s.bpm = 240
            var cv = s.parts[PartID(.variation, 1)]!; cv.bars = 2
            cv.tracks[4].program = 19; cv.tracks[4].notes = [StyleNote(tick: 0, length: 3840, key: 36, velocity: 110)]; cv.tracks[4].isGuitar = silent
            let commands = cv
            cv.tracks[3].program = 19; cv.tracks[3].notes = [StyleNote(tick: 0, length: 3840, key: 60, velocity: 110)]
            cv.tracks[1].notes = [StyleNote(tick: 0, length: 200, key: 38, velocity: 120)]
            for t in [1, 3] { cv.tracks[t].notes[0].isNoise = silent }
            let p = StylePlayer(), fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!, buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512)!
            try p.engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
            for pass in ["start", "restart"] {
                // Unmarked, the commands alone can be heard too, so their silence says something.
                s.parts[PartID(.variation, 1)] = !silent && pass == "start" ? commands : cv
                let e = expectation(description: "on"); p.play(s, part: PartID(.variation, 1)) { XCTAssertNil($0); e.fulfill() }; wait(for: [e], timeout: 10)
                var top: Float = 0
                for _ in 0..<40 { _ = try p.engine.renderOffline(512, to: buf); for k in 0..<Int(buf.frameLength) { top = max(top, abs(buf.floatChannelData![0][k])) } }
                if silent { XCTAssertLessThan(top, 0.001, pass) } else { XCTAssertGreaterThan(top, 0.005, pass) }
                Thread.sleep(forTimeInterval: 0.3)
            }
            p.stop()
        }
    }
    func testHeldNotesSurviveStartAndEdits() throws {
        var s = Style.template(); s.bpm = 240
        var cv = s.parts[PartID(.variation, 1)]!; cv.bars = 2
        cv.tracks[3].program = 19; cv.tracks[3].notes = [StyleNote(tick: 0, length: 3840, key: 60, velocity: 110)]
        s.parts[PartID(.variation, 1)] = cv
        let p = StylePlayer(), fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        try p.engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
        func play() { let e = expectation(description: "on"); p.play(s, part: PartID(.variation, 1)) { XCTAssertNil($0); e.fulfill() }; wait(for: [e], timeout: 10) }
        func level() throws -> Float {
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512)!; var top: Float = 0
            for i in 0..<40 { _ = try p.engine.renderOffline(512, to: buf); if i > 20 { for k in 0..<Int(buf.frameLength) { top = max(top, abs(buf.floatChannelData![0][k])) } } }
            return top
        }
        play(); let first = try level()
        XCTAssertGreaterThan(first, 0.005, "the first pass must sound")
        Thread.sleep(forTimeInterval: 0.3); play()
        XCTAssertGreaterThan(try level(), first * 0.3, "an edit must not silence a held note")
        p.stop()
    }
    /// The app creates both players at launch, so that must never wait for the sound device.
    func testCreatingPlayersIsInstant() {
        let t = Date()
        let a = SamplePlayer(), b = StylePlayer()
        XCTAssertNil(b.progress); a.off(60); b.stop()
        XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }
}
