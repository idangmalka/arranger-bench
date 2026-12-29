import AVFoundation
@testable import BenchCore
import XCTest

/// One test for each fault that outside reviewers found and reproduced.
final class SampleReviewTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bench-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func sine(_ hz: Double, _ seconds: Double, _ rate: Int = 44100, decay: Double = 0, partials: [Double] = [1]) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { i in
            let t = Double(i) / Double(rate)
            return Float(partials.enumerated().reduce(0.0) { $0 + $1.element * sin(2 * .pi * hz * Double($1.offset + 1) * t) } * exp(-decay * t) * 0.3)
        }
    }
    private func zone(_ name: String, _ low: Int, _ high: Int, _ level: Float = 0.5) -> Zone {
        var z = Zone(name: name, sampleRate: 44100, channels: [[Float](repeating: level, count: 500)])
        z.low = low; z.high = high; z.root = low
        return z
    }

    func testFloatFilesOpenWhole() throws {
        for n in [13230, 44100, 48000] {
            let u = dir.appendingPathComponent("f\(n).wav"), fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            try autoreleasepool {
                let f = try AVAudioFile(forWriting: u, settings: fmt.settings), b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
                b.frameLength = b.frameCapacity
                for i in 0..<n { b.floatChannelData![0][i] = 0.25 }
                try f.write(from: b)
            }
            XCTAssertEqual(try AudioFiles.read(u).frames, n)
        }
    }
    func testImpossibleSampleRatesAreRefused() throws {
        let u = dir.appendingPathComponent("A.KSF")
        for rate in [0, 8] {
            try Korg.ksf(name: "A", samples: [Float](repeating: 0.1, count: 2000), sampleRate: rate, loop: nil, number: 0).write(to: u)
            XCTAssertThrowsError(try Korg.readKSF(u))
        }
        XCTAssertThrowsError(try Zone(name: "x", sampleRate: 0, channels: [[0, 1]]).resampled(to: 44100))
    }
    func testManyDrumsNeverShareAKey() {
        for n in [92, 93, 128, 300] {
            var left = (0..<n).map { zone("d\($0)", 60, 60) }, total = 0
            while !left.isEmpty {
                var m = Multisample(name: "Kit")
                left = m.add(left)
                XCTAssertEqual(Set(m.zones.map(\.low)).count, m.zones.count); total += m.zones.count
            }
            XCTAssertEqual(total, n)
        }
    }
    func testNarrowZoneInsideWideOneKeepsBothPlaying() throws {
        let e = try Korg.export([Multisample(name: "Pad", zones: [zone("Pad", 0, 127), zone("FX", 60, 64)])], named: "B", for: .pa1000)
        for f in e.files {
            let u = dir.appendingPathComponent(f.path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try f.data.write(to: u)
        }
        let m = try Korg.readKMP(dir.appendingPathComponent(e.items[0].file)).multisample
        XCTAssertEqual(m.zones.map(\.name), ["Pad", "FX", "Pad"]); XCTAssertEqual(m.zones.map(\.high), [59, 64, 127])
        XCTAssertEqual(e.files.filter { $0.path.hasSuffix("KSF") }.count, 2, "the pad is stored once")
        XCTAssertTrue(e.notes.contains { $0.contains("Pad") })
    }
    func testHighBrightNotesKeepTheirOctave() {
        for note in stride(from: 72, through: 98, by: 1) {
            let f = 440 * pow(2, Double(note - 69) / 12)
            let e = PitchDetector.detect(sine(f, 1, partials: [0.6, 1, 0.8, 0.5]), sampleRate: 44100)
            XCTAssertEqual(e?.note, note, noteName(note))
        }
    }
    func testLoopsStayInTune() throws {
        for (note, decay) in [(24, 0.8), (26, 0.8), (28, 1.2), (33, 0.8), (45, 1), (60, 1)] {
            let f = 440 * pow(2, Double(note - 69) / 12)
            var z = Zone(name: "bass", sampleRate: 44100, channels: [sine(f, 4, decay: decay, partials: [1, 0.5, 0.25, 0.1])])
            XCTAssertNotNil(z.autoLoop(), noteName(note))
            let l = try XCTUnwrap(z.validLoop), cycles = Double(l.length) * f / 44100
            XCTAssertLessThan(abs(1200 * log2(cycles / cycles.rounded())), 5, noteName(note))
        }
    }
    func testOppositeSidesDoNotBreakLoudnessOrPitch() {
        let x = sine(261.63, 1), z = Zone(name: "s", sampleRate: 44100, channels: [x, x.map { -$0 }])
        XCTAssertTrue(z.loudnessDb.isFinite)
        XCTAssertEqual(PitchDetector.detect(z.forAnalysis, sampleRate: 44100)?.note, 60)
    }
    func testStereoPairOfUnequalLengthIsJoined() throws {
        var z = zone("P", 0, 127); z.channels = [z.channels[0], [Float](repeating: -0.5, count: 500)]
        var d = try SoundFont.write([Multisample(name: "P", zones: [z])], name: "P")
        // Shorten the second sample header by three frames.
        let at = d.range(of: Data("shdr".utf8))!.lowerBound + 8 + 46 + 24
        let end = (0..<4).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) } - 3
        for i in 0..<4 { d[at + i] = UInt8(end >> (8 * i) & 255) }
        let back = try SoundFont.read(d)
        XCTAssertEqual(back[0].zones.count, 1); XCTAssertEqual(back[0].zones[0].channels.map(\.count), [500, 500])
    }
    func testFolderKeepsBanksThatNoListNames() throws {
        for f in ["A.KMP", "B.KMP", "A.KSF"] { try Data().write(to: dir.appendingPathComponent(f)) }
        let ksc = dir.appendingPathComponent("X.KSC"); try Data("#KORG Script Version 1.0\r\nA.KMP\r\n".utf8).write(to: ksc)
        XCTAssertEqual(Korg.referenced(by: [ksc]).map { ($0 as NSString).lastPathComponent }, ["a.kmp"])
    }
    func testRepeatedReferencesShareMemory() throws {
        try Korg.ksf(name: "A", samples: [Float](repeating: 0.1, count: 2000), sampleRate: 44100, loop: nil, number: 0).write(to: dir.appendingPathComponent("A.KSF"))
        let regions = (0..<100).map { (root: $0, top: $0, tune: 0, level: 0, fixed: false, file: "A.KSF") }
        let u = dir.appendingPathComponent("M.KMP"); try Korg.kmp(name: "M", number: 0, regions: regions).write(to: u)
        let z = try Korg.readKMP(u).multisample.zones
        let bases = Set(z.map { $0.channels[0].withUnsafeBufferPointer { $0.baseAddress! } })
        XCTAssertEqual(z.count, 100); XCTAssertEqual(bases.count, 1); XCTAssertEqual(Set(z.map(\.id)).count, 100)
    }
    /// AVAudioFile opens these, then raises an Objective-C exception that ended the app.
    func testUndecodableWavHeadersAreRefused() throws {
        for (format, bits) in [(3, 16), (1, 40), (1, 64)] {
            var d = Data("RIFF".utf8)
            func le(_ v: Int, _ n: Int) { for i in 0..<n { d.append(UInt8(v >> (8 * i) & 255)) } }
            le(36 + 4000, 4); d += Data("WAVEfmt ".utf8); le(16, 4); le(format, 2); le(1, 2); le(44100, 4); le(44100 * bits / 8, 4); le(bits / 8, 2); le(bits, 2)
            d += Data("data".utf8); le(4000, 4); d += Data(count: 4000)
            let u = dir.appendingPathComponent("bad.wav"); try d.write(to: u)
            XCTAssertThrowsError(try AudioFiles.read(u), "\(format)/\(bits)") { XCTAssertTrue($0 is FormatError) }
        }
    }
    func testFixedPitchKeepsItsTuning() throws {
        for tune in [60, 90, -70, 0] {
            var z = zone("Kick", 36, 36); z.fixedPitch = true; z.tune = tune
            let b = try SoundFont.read(try SoundFont.write([Multisample(name: "K", zones: [z])], name: "K"))[0].zones[0]
            XCTAssertEqual([b.root, b.tune, b.sampleRate], [36, tune, 44100]); XCTAssertTrue(b.fixedPitch)
        }
    }
    func testLongNamesStayApartOnTheKeyboard() throws {
        var st = zone("a", 0, 127); st.channels.append(st.channels[0])
        let e = try Korg.export(["Grand Piano Soft Pedal", "Grand Piano Soft Release"].flatMap { [Multisample(name: $0, zones: [zone("a", 0, 127)]), Multisample(name: $0, zones: [st])] }, named: "B", for: .pa700)
        let names = e.files.filter { $0.path.hasSuffix("KMP") }.map { String(decoding: $0.data[8..<24], as: UTF8.self) }
        XCTAssertEqual(names.count, 6); XCTAssertEqual(Set(names).count, 6, "\(names)")
        XCTAssertTrue(names.contains("Grand Piano So-L") && names.contains("Grand Piano  2-R"), "\(names)")
    }
    func testClashingNamesCountEveryLayerAndSide() throws {
        func layers(_ n: Int) -> [Zone] { (0..<n).map { var z = zone("l", 0, 127); z.velLow = $0 * 40 + 1; z.velHigh = $0 == n - 1 ? 127 : $0 * 40 + 40; return z } }
        var st = zone("a", 0, 127); st.channels.append(st.channels[0])
        func names(_ m: [Multisample]) throws -> [String] {
            try Korg.export(m, named: "B", for: .pa700).files.filter { $0.path.hasSuffix("KMP") }.map { String(decoding: $0.data[8..<24], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: " \0")) }
        }
        XCTAssertEqual(try names([Multisample(name: "Grand Piano Soft Pedal", zones: layers(2)), Multisample(name: "Grand Piano Soft Release", zones: layers(3))]),
                       ["Grand Piano S v1", "Grand Piano S v2", "Grand Piano 2 v1", "Grand Piano 2 v2", "Grand Piano 2 v3"])
        let n = try names([Multisample(name: "Piano-R", zones: [zone("a", 0, 127)]), Multisample(name: "Piano", zones: [st])])
        XCTAssertEqual(Set(n).count, 3, "\(n)")
        XCTAssertTrue(KeyboardModel.pa700.sampleSteps(layered: true).last!.contains("Velocity Zone")); XCTAssertFalse(KeyboardModel.pa700.sampleSteps().last!.contains("Velocity Zone"))
    }
    func testShortLoopsStayInTuneWhenConverted() throws {
        for (rate, n) in [(96000, 101), (96000, 169), (88200, 367), (96000, 200)] {
            var z = Zone(name: "wave", sampleRate: rate, channels: [(0..<5000).map { Float(sin(2 * .pi * Double($0) / Double(n))) * 0.5 }])
            z.loop = SampleLoop(start: 1000, end: 1000 + n)
            let r = try z.resampled(to: rate / 2), l = try XCTUnwrap(r.validLoop), cycles = Double(l.length) / (Double(n) / 2)
            XCTAssertLessThan(abs(1200 * log2(cycles / cycles.rounded())), 1.1, "\(rate) \(n)")
            // The sample after the loop continues it without a jump.
            XCTAssertEqual(r.channels[0][l.end - 1], r.channels[0][l.start - 1], accuracy: 0.02)
        }
    }
    func testDamagedProjectValuesAreRepaired() throws {
        var z = zone("a", 0, 127); z.detected = PitchEstimate(frequency: 440, confidence: 0.9)
        var s = Style.template(); s.parts[PartID(.variation, 1)]!.tracks[0].source = SourceChord(root: 5, type: "m")
        let u = dir.appendingPathComponent("p.abench"), j = u.appendingPathComponent("project.json")
        try Project(banks: [Multisample(name: "m", zones: [z])], style: s, model: .pa1000).save(to: u)
        var text = try String(contentsOf: j, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"frequency\":440", with: "\"frequency\":0").replacingOccurrences(of: "\"root\":5,", with: "\"root\":-9223372036854775808,")
        try Data(text.utf8).write(to: j)
        let p = try Project.open(u).project
        XCTAssertNil(p.banks[0].zones[0].detected)
        XCTAssertTrue((0..<12).contains(p.style.parts[PartID(.variation, 1)]!.tracks[0].source!.root))
    }
}

final class StyleReviewTests: XCTestCase {
    private func on(_ t: Int, _ ch: UInt8, _ k: UInt8, _ v: UInt8 = 90) -> MIDIEvent { MIDIEvent(t, .channel(status: 0x90 | ch, d1: k, d2: v)) }
    private func off(_ t: Int, _ ch: UInt8, _ k: UInt8) -> MIDIEvent { MIDIEvent(t, .channel(status: 0x80 | ch, d1: k, d2: 0)) }
    private func mark(_ t: Int, _ s: String) -> MIDIEvent { MIDIEvent(t, .meta(type: 6, data: Array(s.utf8))) }
    private func read(_ e: [MIDIEvent], end: Int, ppq: Int = 480) throws -> StyleImport {
        var f = MIDIFile(); f.ppq = ppq; f.events = e; f.endTick = end
        return try Style.read(f.data(), name: "t")
    }

    func testShorteningReleasesPedalAndBend() {
        var cv = ChordVariation(bars: 2)
        cv.tracks[3].controls = [MIDIEvent(960, .channel(status: 0xBB, d1: 64, d2: 127)), MIDIEvent(1000, .channel(status: 0xEB, d1: 0, d2: 100)),
                                 MIDIEvent(2500, .channel(status: 0xBB, d1: 64, d2: 0)), MIDIEvent(2600, .channel(status: 0xEB, d1: 0, d2: 64))]
        cv.bars = 1; cv.clip(480)
        XCTAssertEqual(cv.tracks[3].controls.suffix(2).map(\.kind), [.channel(status: 0xBB, d1: 64, d2: 0), .channel(status: 0xEB, d1: 0, d2: 64)])
        XCTAssertTrue(cv.tracks[3].controls.allSatisfy { $0.tick < 1920 })
    }
    func testSoundsVolumeAndSlightlyLateEndings() throws {
        let r = try read([mark(0, "v1cv1"), MIDIEvent(10, .channel(status: 0xB8, d1: 0, d2: 121)), MIDIEvent(12, .channel(status: 0xC8, d1: 34, d2: 0)),
                          MIDIEvent(14, .channel(status: 0xB8, d1: 7, d2: 72)), on(480, 8, 40), off(1925, 8, 40)], end: 1925)
        let v = r.style.parts[PartID(.variation, 1)]!
        XCTAssertEqual([v.tracks[0].bankMSB, v.tracks[0].program, v.tracks[0].volume], [121, 34, 72]); XCTAssertEqual(v.bars, 1)
        XCTAssertTrue(r.style.sheet(for: .pa1000).contains("volume 72"))
        XCTAssertFalse(r.style.sheet(for: .pa1000).contains("Tempo: 120")); XCTAssertEqual(r.style.tempoUnknown, true)
        XCTAssertFalse(r.style.midi(for: .pa1000).events.contains { if case let .channel(s, a, _) = $0.kind { return s & 0xF0 == 0xB0 && a == 7 }; return false })
    }
    func testAGroupStopsTogetherAtTheEdges() {
        let n = [(0, 40), (480, 41), (960, 45), (9000, 20)].map { StyleNote(tick: $0.0, length: 100, key: $0.1, velocity: 90) }
        func move(_ s: ArraySlice<StyleNote>, _ t: Int, _ k: Int) -> [Int] { let m = Style.move(Array(s), ticks: t, keys: k, within: 1920); return [m.ticks, m.keys] }
        XCTAssertEqual(move(n[1...], -960, 0), [-480, 0]); XCTAssertEqual(move(n[...], 5000, 100), [959, 82], "the note past the end does not count")
        XCTAssertEqual(move(n[...], -1, -100), [0, -40]); XCTAssertEqual(move(n[1...1], 100, -1), [100, -1]); XCTAssertEqual(move(n[3...], 5, 5), [0, 0])
    }
    func testExportRepeatsWhatTheOriginalFileSaid() throws {
        var s = Style.template(); let v = PartID(.variation, 1)
        s.parts[v]!.tracks[1].notes = [90, 127, 80].map { StyleNote(tick: 0, length: 100, key: 36, velocity: $0) }
        s.fileNotes = ["Set the Track Type to Drum: Acc 5."]
        XCTAssertTrue(s.sheet(for: .pa700).contains("FROM THE ORIGINAL FILE\n- Set the Track Type"))
        // Korg's styles hold such notes and play them all, so all three stay, and the text file says how to thin them out.
        XCTAssertFalse(s.exportNotes(for: .pa700).contains { $0.contains("doubled") }); XCTAssertTrue(s.sheet(for: .pa700).contains("Duplicate Notes"))
        XCTAssertEqual(try Style.read(s.midi().data(), name: "x").style.parts[v]!.tracks[1].notes.map(\.velocity).sorted(), [80, 90, 127])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).abench"); defer { try? FileManager.default.removeItem(at: url) }
        try Project(banks: [], style: s, model: .pa700).save(to: url)
        XCTAssertEqual(try Project.open(url).project.style.fileNotes, s.fileNotes)
    }
    func testAbsurdLengthsAreRefused() {
        XCTAssertThrowsError(try read([on(0, 9, 36), off(0x0FFF_FFFF, 9, 36)], end: 0x0FFF_FFFF, ppq: 24))
    }
    func testThousandsOfNotesOnOneKeyPairQuickly() throws {
        let n = 100_000, t = Date()
        let r = try read((0..<n).map { on($0 / 1000, 9, 36) } + (0..<n).map { off(200 + $0 / 1000, 9, 36) }, end: 1920)
        XCTAssertEqual(r.style.parts[PartID(.variation, 1)]?.tracks[1].notes.count, n)
        XCTAssertLessThan(Date().timeIntervalSince(t), 8)
    }
    func testDoubledHitsKeepTheLouderVelocity() {
        let n = Style.tidied([StyleNote(tick: 0, length: 100, key: 36, velocity: 50), StyleNote(tick: 0, length: 50, key: 36, velocity: 120)])
        XCTAssertEqual(n.map(\.velocity), [120]); XCTAssertEqual(n.map(\.length), [100])
    }
    func testPreviewChordsHaveNoClashes() {
        func chord(_ keys: [Int], _ from: String, _ to: String) -> [Int] { keys.map { Style.follow($0, from: SourceChord(root: 0, type: from), root: 0, type: to) } }
        XCTAssertEqual(chord([60, 64, 67, 71], "Maj7", "sus4"), [60, 65, 67, 70])
        XCTAssertEqual(chord([60, 63, 66], "dim", "Maj"), [60, 64, 67])
        XCTAssertEqual(chord([60, 65, 67], "sus4", "Maj"), [60, 64, 67]); XCTAssertEqual(chord([60, 65, 67], "sus4", "m"), [60, 63, 67])
        XCTAssertEqual(chord([60, 64, 68], "aug", "Maj"), [60, 64, 67]); XCTAssertEqual(chord([60, 63, 67], "m", "Maj"), [60, 64, 67])
    }
    func testStepsMentionOnlyWhatTheStyleNeeds() {
        for m in KeyboardModel.allCases where m.isPa {
            var s = Style.template(); s.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 9, key: 40, velocity: 9)]
            XCTAssertFalse(s.importSteps(for: m).contains { $0.contains("Key/Chord") || $0.contains("Chord Root") })
            s.parts[PartID(.variation, 1)]!.tracks[0].source = SourceChord(root: 0, type: "m")
            XCTAssertTrue(s.importSteps(for: m).contains { $0.contains("Key/Chord") || $0.contains("Chord Root") }, m.rawValue)
        }
    }
}
