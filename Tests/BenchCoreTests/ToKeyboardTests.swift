import XCTest
@testable import BenchCore

private func quick(_ name: String, _ low: Int = 0, _ high: Int = 127, vel: ClosedRange<Int> = 1...127, frames: Int = 200) -> Zone {
    var z = Zone(name: name, sampleRate: 44_100, channels: [(0..<frames).map { Float(pcm16(Float(sin(Double($0) * 0.07)) * 0.5)) / 32768 }])
    z.low = low; z.high = high; z.root = (low + high) / 2; z.velLow = vel.lowerBound; z.velHigh = vel.upperBound
    return z
}
private func layers(_ n: Int, stereo: Bool = false) -> [Zone] {
    (0..<n).map { i in
        var z = quick("L\(i)", vel: (i * 127 / n + 1)...((i + 1) * 127 / n))
        if stereo { z.channels.append(z.channels[0]) }
        return z
    }
}

final class KeyboardStepsTests: XCTestCase {
    private let all = KeyboardModel.allCases.filter(\.isPa)
    private func has(_ steps: [String], _ words: [String], _ m: KeyboardModel, line: UInt = #line) {
        for w in words { XCTAssertTrue(steps.contains { $0.contains(w) }, "\(m.rawValue): “\(w)” is missing", line: line) }
    }
    private func order(_ steps: [String], _ a: String, _ b: String, line: UInt = #line) {
        guard let i = steps.firstIndex(where: { $0.contains(a) }), let k = steps.firstIndex(where: { $0.contains(b) }) else { return XCTFail("\(a) / \(b)", line: line) }
        XCTAssertLessThanOrEqual(i, k, line: line)
    }

    func testWholeStyleSteps() {
        for m in all {
            has(m.styleSteps(), ["FAT32", "Chord Table"], m)
            XCTAssertFalse(m.styleSteps(chordTable: false).contains { $0.contains("Chord Table") }, m.rawValue)
            if m == .pa5x { has(m.styleSteps(), ["MIDI file of an exported style", "Execute", "Save Style", "Chord Root"], m) } else { has(m.styleSteps(), ["Hold SHIFT", "Initialize", "Key/Chord"], m) }
        }
    }
    /// Through the call the app makes, for a style as it comes back from a MIDI file: chord variations, but no chord names.
    func testChordTableStepNeedsNoChordNames() throws {
        var s = Style(name: "S"), cv = ChordVariation()
        cv.tracks[0].notes = [StyleNote(tick: 0, length: 90, key: 48, velocity: 90)]
        s.parts = [PartID(.variation, 1): cv]
        func table(_ s: Style, _ m: KeyboardModel) -> [String] { s.importSteps(for: m).filter { $0.contains("Chord Table") } }
        for m in all { XCTAssertEqual(table(try Style.read(s.midi().data(), name: "S").style, m), [], "one chord variation needs no table") }
        s.parts[PartID(.variation, 1, 2)] = cv
        let read = try Style.read(s.midi().data(), name: "S").style
        XCTAssertEqual(read.exportedParts.count, 2); XCTAssertTrue(read.parts.values.allSatisfy { $0.chords.isEmpty })
        for m in all {
            XCTAssertEqual(table(read, m).count, 1, m.rawValue); XCTAssertTrue(read.sheet(for: m).contains("Chord Table"))
            XCTAssertFalse(table(read, m)[0].contains("as listed"), "nothing is listed")
        }
        var named = read
        for p in named.parts.keys { named.parts[p]!.chords = ["Maj"] }
        XCTAssertTrue(table(named, .pa5x)[0].contains("as listed in the keyboard notes"))
        named.parts[PartID(.variation, 1, 2)]!.chords = []
        XCTAssertFalse(table(named, .pa5x)[0].contains("as listed"), "only one of two is listed")
    }
    func testOneSectionNoteFollowsTheKeyboard() throws {
        var s = Style(name: "S"), cv = ChordVariation()
        cv.tracks[0].notes = [StyleNote(tick: 0, length: 90, key: 48, velocity: 90)]; s.parts = [PartID(.fill, 1): cv]
        let notes = try Style.read(s.midi(only: PartID(.fill, 1)).data(), name: "S").notes
        XCTAssertEqual(notes.first, Style.oneSectionNote); XCTAssertFalse(notes.joined().contains("SHIFT"))
        for m in all {
            let shown = m.openingNotes(notes)
            XCTAssertEqual(shown.count, notes.count + 1); XCTAssertEqual(shown[1], m.exportFromKorg()); XCTAssertEqual(shown.joined().contains("SHIFT"), m != .pa5x, m.rawValue)
            XCTAssertEqual(m.openingNotes(["Other"]), ["Other"])
        }
        XCTAssertEqual(KeyboardModel.workstation.openingNotes(notes), notes)
    }
    func testSingleVariationSteps() {
        let part = PartID(.fill, 2, 2)
        for m in all {
            let s = m.singleSteps(part)
            has(s, ["FAT32", "Fill 2, chord variation 2", "Chord Table", "by hand"], m)
            if m == .pa5x {
                has(s, ["Generic MIDI file", "Element/CV", "All 8 tracks", "Import track parameter (initialization)", "Chord Root"], m)
                order(s, "Generic MIDI file", "Element/CV"); order(s, "initialization", "Touch Execute"); order(s, "Touch Execute", "Chord Table")
            } else { has(s, ["To E/CV", "without holding SHIFT", "Key/Chord", "Initialize"], m) }
        }
    }
    func testSampleSteps() {
        for m in all {
            for (stereo, layered) in [(false, false), (true, false), (false, true), (true, true)] {
                let s = m.sampleSteps(stereo: stereo, layered: layered)
                has(s, ["FAT32", "KMP", "Oscillators Count", m == .pa5x ? "USR bank" : "RAM bank"], m)
                XCTAssertEqual(s.contains { $0.contains("Velocity Zone") }, layered, m.rawValue)
                XCTAssertEqual(s.contains { $0.contains(m.stereoSuffixes[1]) }, stereo, m.rawValue)
            }
        }
        let s = KeyboardModel.pa5x.sampleSteps(stereo: true, layered: true)
        has(s, ["In the Import menu, choose KORG Multisample (KMP)", "Touch Path", "Execute", "Untick Compression", "Menu > Basic > Oscillator", "already shows it as stereo"], .pa5x)
        order(s, "Untick Compression", "already shows it as stereo"); order(s, "already shows it as stereo", "Oscillators Count")
    }
    func testSoundFontAndDrumKitSteps() {
        for m in all where m.readsSoundFonts {
            has(m.soundFontSteps(layered: true), ["FAT32", "SF2", "Complete Bank", "Oscillators Count", "Velocity Zone", m == .pa5x ? "Save the Sound" : "write the Sound"], m)
        }
        XCTAssertTrue(KeyboardModel.pa3x.soundFontSteps().isEmpty)
        for m in all {
            has(m.drumKitSteps(layered: true), ["FAT32", "Drum Kit", "velocity switches"], m)
            XCTAssertFalse(m.drumKitSteps().contains { $0.contains("velocity switches") })
        }
        has(KeyboardModel.pa5x.drumKitSteps(), ["samples in a folder", "Family from filename prefix", "untick Compression", "USR bank"], .pa5x)
        has(KeyboardModel.pa5x.txSoundSteps(), ["1.3 or later", "TX Sound (.txprog)", "Untick Compression", "Path", "Execute"], .pa5x)
        for m in KeyboardModel.allCases where m != .pa5x { XCTAssertTrue(m.txSoundSteps().isEmpty) }
    }
    func testGettingStylesOffTheKeyboard() {
        for m in all where m != .pa5x { XCTAssertTrue(m.exportFromKorg().contains("SHIFT") && m.exportFromKorg().contains("New SET"), m.rawValue) }
        let t = KeyboardModel.pa5x.exportFromKorg()
        XCTAssertTrue(t.contains("Export SMF") && t.contains(".KST") && t.contains("whole style"))
    }
    /// A Pa5X exports a whole style without SHIFT, and knows neither of the older file types.
    func testPa5XTextNeverNamesOlderHabits() {
        let k = KeyboardModel.pa5x
        var text = [k.exportFromKorg()] + k.styleSteps() + PartID.Element.allCases.flatMap { k.singleSteps(PartID($0, 1)) } + k.txSoundSteps()
        for s in [false, true] { for l in [false, true] { text += k.sampleSteps(stereo: s, layered: l) + k.soundFontSteps(stereo: s, layered: l) + k.drumKitSteps(layered: l, wide: s, several: s) } }
        for t in text { for w in ["SHIFT", ".SET", ".STY", "RAM bank", "Initialize only"] { XCTAssertFalse(t.uppercased().contains(w.uppercased()), t) } }
    }
}

final class SingleVariationTests: XCTestCase {
    private func style() -> Style {
        var s = Style(name: "S"), cv = ChordVariation()
        cv.setDefaultSounds()
        for (t, v) in [(0, 90), (1, 0), (4, nil)] as [(Int, Int?)] {
            cv.tracks[t].volume = v
            cv.tracks[t].notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90), StyleNote(tick: 480, length: 100, key: 50, velocity: 90)]
            cv.tracks[t].controls = [MIDIEvent(0, .channel(status: 0xB0 | UInt8(t + 8), d1: 10, d2: 30)), MIDIEvent(40, .channel(status: 0xB0 | UInt8(t + 8), d1: 7, d2: 9))]
        }
        cv.tracks[6].notes = [StyleNote(tick: 9999, length: 10, key: 50, velocity: 90)]   // past the last bar
        s.parts[PartID(.variation, 1)] = cv; s.parts[PartID(.fill, 1)] = cv
        return s
    }
    private func volumes(_ f: MIDIFile) -> [(at: Int, tick: Int, channel: Int, value: Int)] {
        f.events.enumerated().compactMap { i, e in if case let .channel(st, 7, v) = e.kind, st & 0xF0 == 0xB0 { return (i, e.tick, Int(st & 15), Int(v)) }; return nil }
    }
    func testOneVolumePerPlayingTrackOnPa5X() throws {
        let f = try style().singleMIDI(PartID(.variation, 1), for: .pa5x), v = volumes(f)
        XCTAssertEqual(v.map { [$0.tick, $0.channel, $0.value] }, [[0, 8, 90], [0, 9, 0], [0, 12, 100]])
        let first = try XCTUnwrap(f.events.firstIndex { if case let .channel(st, _, _) = $0.kind { return st & 0xF0 == 0x90 }; return false })
        XCTAssertLessThan(v.last!.at, first, "before the first note")
        // It is still a file this app reads whole, and the volumes come back.
        let back = try Style.read(f.data(), name: "S").style.parts[PartID(.variation, 1)]!
        XCTAssertEqual([0, 1, 4].map { back.tracks[$0].volume }, [90, 0, 100]); XCTAssertEqual(back.tracks[0].notes.count, 2)
        XCTAssertEqual(back.tracks[0].program, 33); XCTAssertEqual(back.tracks[0].expression, 127)
    }
    func testWholeStyleAndOlderKeyboardsGetNone() throws {
        for m in KeyboardModel.allCases where m.isPa {
            XCTAssertTrue(volumes(style().midi(for: m)).isEmpty, m.rawValue)
            if m != .pa5x { XCTAssertTrue(volumes(try style().singleMIDI(PartID(.variation, 1), for: m)).isEmpty, m.rawValue) }
        }
    }
    func testNothingHeardIsRefused() {
        var s = style(); s.parts[PartID(.variation, 1)]!.tracks[0].notes = []; s.parts[PartID(.variation, 1)]!.tracks[1].notes = []; s.parts[PartID(.variation, 1)]!.tracks[4].notes = []
        XCTAssertThrowsError(try s.singleMIDI(PartID(.variation, 1), for: .pa5x)); XCTAssertThrowsError(try s.singleMIDI(PartID(.ending, 1), for: .pa4x))
    }
}

final class KeyboardLimitTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testShortLoops() throws {
        func notes(_ n: Int, _ m: KeyboardModel) throws -> [String] {
            var z = quick("Pip"); z.loop = SampleLoop(start: 100, end: 100 + n)
            return try Korg.export([Multisample(name: "M", zones: [z])], named: "B", for: m).notes
        }
        for m in [KeyboardModel.pa5x, .pa4x, .pa1000, .pa700] {
            XCTAssertEqual(try notes(15, m).filter { $0.contains("Pip") && $0.contains("shorter than 16") }.count, 1, m.rawValue)
            XCTAssertEqual(try notes(16, m), [], m.rawValue)
        }
    }
    func testOscillators() throws {
        func notes(_ n: Int, _ stereo: Bool, _ m: KeyboardModel) throws -> [String] {
            try Korg.export([Multisample(name: "M", zones: layers(n, stereo: stereo))], named: "B", for: m).notes.filter { $0.contains("oscillators") }
        }
        for m in KeyboardModel.allCases where m.isPa {
            XCTAssertEqual(try notes(24, false, m), []); XCTAssertEqual(try notes(25, false, m).count, 1)
            XCTAssertEqual(try notes(12, true, m), []); XCTAssertTrue(try notes(13, true, m)[0].contains("26 oscillators (13 velocity layers, left and right)"))
        }
        XCTAssertEqual(try TXProgram.export(Multisample(name: "M", zones: layers(24, stereo: true))).notes, [])
        XCTAssertEqual(try TXProgram.export(Multisample(name: "M", zones: layers(25))).notes.count, 1)
    }
    func testSampleCountAndMemory() throws {
        // 118 multisamples of 128 samples are 15,104; one fewer is 14,976, and 72 more make the limit.
        func export(_ last: Int, _ m: KeyboardModel) throws -> Korg.Export {
            let bank = (0..<118).map { n in Multisample(name: "M\(n)", zones: (0..<(n == 117 ? last : 128)).map { quick("S", $0, $0, frames: 2) }) }
            return try Korg.export(bank, named: "B", for: m)
        }
        for m in [KeyboardModel.pa1000, .pa700] {
            let e = try export(72, m)
            XCTAssertEqual(e.files.filter { $0.path.hasSuffix("KSF") }.count, 15_048); XCTAssertEqual(e.notes, [])
            XCTAssertTrue(try export(73, m).notes.contains { $0.contains("15,048") || $0.contains("15048") }, m.rawValue)
        }
        XCTAssertEqual(try export(73, .pa5x).notes, [])
        let mb = 1_048_576
        XCTAssertEqual(Korg.limitNotes(samples: 1, bytes: 128 * mb, shortLoops: [], for: .pa700), [])
        XCTAssertTrue(Korg.limitNotes(samples: 1, bytes: 129 * mb, shortLoops: [], for: .pa700)[0].contains("may fit"))
        XCTAssertFalse(Korg.limitNotes(samples: 1, bytes: 257 * mb, shortLoops: [], for: .pa700)[0].contains("may fit"))
        XCTAssertFalse(Korg.limitNotes(samples: 1, bytes: 33 * mb, shortLoops: [], for: .pa300)[0].contains("may fit"))
    }
    func testStereoAndLayersAreNotProblems() throws {
        let e = try Korg.export([Multisample(name: "M", zones: layers(3, stereo: true))], named: "B", for: .pa5x)
        XCTAssertEqual(e.notes, []); XCTAssertEqual(e.info.count, 2)
    }
    func testEveryLevelSurvivesTheRoundTrip() throws {
        var wrong = 0
        for level in -99...99 {
            var z = quick("Z"); z.korgLevel = level
            let e = try Korg.export([Multisample(name: "L", zones: [z])], named: "B\(level + 99)", for: .pa5x)
            for f in e.files {
                let u = dir.appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try f.data.write(to: u)
            }
            if try Korg.readKMP(dir.appendingPathComponent(e.items[0].file)).multisample.zones[0].korgLevel != level { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0)
    }
    func testVelocityGapsAndOverlaps() throws {
        func faults(_ z: [Zone]) -> (String?, String?) { let f = Multisample(name: "M", zones: z).velocityFaults(); return (f.silent, f.doubled) }
        let gap = [quick("a", vel: 1...50), quick("b", vel: 90...127)], over = [quick("a", vel: 1...90), quick("b", vel: 50...127)]
        for (zones, silent, doubled) in [(gap, true, false), (over, false, true), (layers(3), false, false), ([quick("a", 0, 60), quick("b", 61, 127)], false, false),
                                         ([quick("a", 0, 60, vel: 1...127), quick("b", 61, 127, vel: 1...64), quick("c", 61, 127, vel: 65...127)], false, false)] {
            let (s, d) = faults(zones)
            XCTAssertEqual(s != nil, silent); XCTAssertEqual(d != nil, doubled)
            let m = Multisample(name: "M", zones: zones)
            for e in [try TXProgram.export(m), try Korg.export([m], named: "B", for: .pa5x)] {
                XCTAssertEqual(e.notes, s.map { [$0] } ?? []); XCTAssertEqual(e.info.contains { $0.contains("more than one velocity layer") }, doubled)
            }
        }
        XCTAssertTrue(faults(gap).0!.contains("velocity 51–89 on C-1–G9")); XCTAssertTrue(faults(over).1!.contains("velocity 50–90 on C-1–G9"))
        // Only keys that hold samples count, each run of keys on its own.
        XCTAssertTrue(faults([quick("a", 36, 36, vel: 10...127), quick("b", 40, 41, vel: 1...126)]).0!.contains("velocity 1–9 on C2; 127 on E2–F2."))
    }
    func testDrumFamiliesComeFromTheName() {
        let cases: [(String, DrumFamily?)] = [
            ("Kick 1", .bassDrum), ("KickDrum_soft", .bassDrum), ("Bass Drum", .bassDrum), ("BD01", .bassDrum), ("Bass C2", nil), ("Snare", .snare), ("Side Stick", .snare), ("SD_2", .snare),
            ("Hi-Hat open", .hiHat), ("HiHat", .hiHat), ("HH Closed", .hiHat), ("OpenHat 3", .hiHat), ("Floor Tom", .tom), ("TomHigh", .tom), ("Tomorrow", nil), ("Custom", nil),
            ("Crash 16", .cymbal), ("Ride Bell", .cymbal), ("Bride", nil), ("Override", nil), ("Conga slap", .latin), ("Tambourine", .latin), ("Cowbell", .latin), ("Darbuka Dum", .ethnic), ("Table", nil),
            ("Tabla", .ethnic), ("X_Riser", .effect), ("s_maple", .snare), ("Noise", nil), ("", nil), ("קיק", nil),
            ("HHClosed", .hiHat), ("CHHSoft", .hiHat), ("OHHat", .hiHat), ("BDrum", .bassDrum), ("BDSoft", .bassDrum), ("SDrum 2", .snare), ("SDRim", .snare), ("KICK", .bassDrum), ("TOMs", .tom),
            ("Triangle", .latin), ("Triangle Wave", nil), ("TriangleWave", nil), ("triangle_wave kick", .bassDrum),
        ]
        for (name, family) in cases { XCTAssertEqual(DrumFamily.named(in: name), family, name) }
        XCTAssertEqual(DrumFamily.allCases.map(\.rawValue), ["B_", "S_", "H_", "T_", "C_", "L_", "E_", "X_"])
    }
}

final class TXProgramTests: XCTestCase {
    /// Reads the program back with the system's XML parser, into plain attribute lists.
    private final class Reader: NSObject, XMLParserDelegate {
        struct Region { var wave = "", db = 0.0, low = 0, high = 0, velLow = 0, velHigh = 0, coarse = 0, fine = 0 }
        var waves: [String: [String: String]] = [:], loops: [String: [String: String]] = [:], groups: [(name: String, regions: [Region])] = [], program = "", wave = "", inRegion = false, wellFormed = false
        init(_ d: Data) { super.init(); let p = XMLParser(data: d); p.delegate = self; wellFormed = p.parse() }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            func n(_ k: String) -> Int { Int(a["tx:" + k] ?? "") ?? -999 }
            switch e {
            case "tx:program": program = a["tx:name"] ?? ""
            case "tx:wave": wave = a["tx:id"] ?? ""; waves[wave] = a
            case "tx:loop": loops[wave] = a
            case "tx:group": groups.append((a["tx:name"] ?? "", []))
            case "tx:region":
                inRegion = true
                let db = a["tx:attenuation"] ?? ""
                XCTAssertTrue(db.hasSuffix(" dB"))
                groups[groups.count - 1].regions.append(Region(wave: a["tx:wave"] ?? "", db: Double(db.dropLast(3)) ?? .nan))
            case "tx:bounds" where inRegion:
                let g = groups.count - 1, r = groups[g].regions.count - 1
                groups[g].regions[r].low = n("low-key"); groups[g].regions[r].high = n("high-key"); groups[g].regions[r].velLow = n("low-vel"); groups[g].regions[r].velHigh = n("high-vel")
            case "tx:sound-offsets":
                let g = groups.count - 1, r = groups[g].regions.count - 1
                groups[g].regions[r].coarse = n("coarse"); groups[g].regions[r].fine = n("fine")
            default: break
            }
        }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) { if e == "tx:region" { inRegion = false } }
        func root(_ r: Region) -> Int { Int(waves[r.wave]?["tx:root"] ?? "") ?? -999 }
        func path(_ r: Region) -> String { waves[r.wave]?["tx:path"] ?? "" }
        /// Every key once per group, and every wave on disk.
        func check(_ e: Korg.Export, line: UInt = #line) {
            XCTAssertTrue(wellFormed, line: line)
            let top = (e.files[0].path as NSString).deletingLastPathComponent, there = Set(e.files.map(\.path))
            for g in groups { XCTAssertEqual(g.regions.flatMap { Array($0.low...$0.high) }.sorted(), Array(0...127), g.name, line: line) }
            for w in waves.values { XCTAssertTrue(there.contains(top + "/" + (w["tx:path"] ?? "?")), w["tx:path"] ?? "", line: line) }
            XCTAssertEqual(there.count, e.files.count, line: line); XCTAssertEqual(Set(there.map { $0.lowercased() }).count, there.count, line: line)
        }
    }
    private func open(_ zones: [Zone], _ name: String = "M") throws -> (Korg.Export, Reader) {
        let e = try TXProgram.export(Multisample(name: name, zones: zones)), r = Reader(e.files[0].data)
        r.check(e)
        return (e, r)
    }

    func testLevelTuningAndLoopSurvive() throws {
        var z = quick("Low", 0, 60); z.korgLevel = -20; z.tune = -37; z.loop = SampleLoop(start: 40, end: 160)
        var y = quick("High", 61, 127); y.tune = 140; y.root = 90
        let (e, r) = try open([z, y])
        let a = r.groups[0].regions[0], b = r.groups[0].regions[1]
        XCTAssertEqual(a.db, -1.96, accuracy: 0.001); XCTAssertEqual(a.fine, -37); XCTAssertEqual(r.root(a), z.root)
        XCTAssertEqual(b.db, 0); XCTAssertEqual([r.root(b), b.fine, b.coarse], [89, 40, 0], "140 cents up is a root one key lower and 40 cents")
        XCTAssertEqual([r.loops[a.wave]?["tx:mode"], r.loops[a.wave]?["tx:start"], r.loops[a.wave]?["tx:end"]], ["Forward", "40", "160"])
        XCTAssertEqual(r.loops[b.wave]?["tx:mode"], "None")
        XCTAssertEqual(e.notes, []); XCTAssertEqual(e.info, [])
    }
    func testEveryLevelComesBack() {
        for level in -98...99 {
            let db = Double(TXProgram.decibels(level).dropLast(3))!
            XCTAssertEqual(Int(((pow(10, db / 20) - 1) * 99).rounded()), level)
        }
        XCTAssertEqual(TXProgram.decibels(-99), "-96.00 dB"); XCTAssertEqual(TXProgram.decibels(0), "0.00 dB"); XCTAssertEqual(TXProgram.decibels(99), "6.02 dB")
    }
    func testFixedPitchSoundsTheSameOnEveryKey() throws {
        var z = quick("Hit", 36, 40); z.fixedPitch = true; z.root = 38; z.tune = 125
        let (e, r) = try open([z])
        let hits = r.groups[0].regions.filter { r.path($0).contains("Hit") }
        XCTAssertEqual(hits.map { [$0.low, $0.high] }, (36...40).map { [$0, $0] })
        // How far each key plays from the recorded pitch, in cents: always just the tuning.
        XCTAssertEqual(hits.map { ($0.low - r.root($0)) * 100 + $0.fine }, [125, 125, 125, 125, 125])
        XCTAssertEqual(e.files.filter { $0.path.contains("Hit") }.count, 1, "stored once")
    }
    func testOverlapsFollowTheKMPRule() throws {
        let (e, r) = try open([quick("Narrow", 40, 45), quick("Wide", 41, 70)])
        let spans = r.groups[0].regions.map { [$0.low, $0.high] + [r.path($0)] as [AnyHashable] }
        XCTAssertEqual(spans, [[0, 39, "Samples/Silence.wav"], [40, 45, "Samples/Narrow.wav"], [46, 70, "Samples/Wide.wav"], [71, 127, "Samples/Silence.wav"]])
        XCTAssertTrue(e.notes.contains { $0.contains("“Wide” overlaps") && $0.contains("F2 to A2") }, "\(e.notes)")
        XCTAssertTrue(e.info.contains { $0.contains("C-1–D#2") && $0.contains("B4–G9") }, "\(e.info)")
        // A wide sample that returns above a narrow one is stored once.
        let (f, s) = try open([quick("Pad", 0, 127), quick("FX", 60, 64)])
        XCTAssertEqual(s.groups[0].regions.map { s.path($0) }, ["Samples/Pad.wav", "Samples/FX.wav", "Samples/Pad.wav"]); XCTAssertEqual(f.files.count, 3)
        XCTAssertThrowsError(try TXProgram.export(Multisample(name: "M", zones: [quick("a"), quick("b")])))
        XCTAssertThrowsError(try TXProgram.export(Multisample(name: "M")))
    }
    func testNamesAreCleanAndUnique() throws {
        let names = ["A/B\\C", "a/b\\c", "Q&A <\"1\">", "../up", "Très: *?|", "קיק", "", "...", "\u{1}\n"]
        let (e, r) = try open(names.enumerated().map { quick($1, $0 * 10, $0 == names.count - 1 ? 127 : $0 * 10 + 9) }, "Bass/Lead & <Co>")
        XCTAssertEqual(r.program, "Bass-Lead & -Co-")
        for w in r.waves.values {
            // The only slash is the one after the Samples folder.
            let p = (w["tx:path"] ?? "").components(separatedBy: "/")
            XCTAssertEqual(p.count, 2); XCTAssertEqual(p[0], "Samples")
            XCTAssertNil(p[1].rangeOfCharacter(from: CharacterSet(charactersIn: "\\:*?\"<>|").union(.controlCharacters))); XCTAssertFalse(p[1].hasPrefix("."))
        }
        for f in e.files.dropFirst() { XCTAssertEqual(f.path.split(separator: "/").count, 3, f.path) }
        XCTAssertEqual(e.files.count, names.count + 1)
    }
    func testLayersBecomeGroups() throws {
        let (e, r) = try open(layers(3), "A name that is far too long for it")
        XCTAssertEqual(r.groups.map(\.name), (1...3).map { "A name that is far to v\($0)" }.map { String($0) }); XCTAssertTrue(r.groups.allSatisfy { $0.name.count <= 24 })
        XCTAssertEqual(r.groups.map { [$0.regions[0].velLow, $0.regions[0].velHigh] }, [[1, 42], [43, 84], [85, 127]])
        XCTAssertEqual(e.items.count, 3); XCTAssertTrue(e.items[1].about.contains("velocity 43–84"))
    }
    func testStereoAudioIsBitForBit() throws {
        var g = SystemRandomNumberGenerator()
        // Every value 16 bits can hold, in a different order on each side.
        let left = (-32768...32767).map { Int16($0) }, right = left.shuffled(using: &g)
        var z = Zone(name: "Wide", sampleRate: 48_000, channels: [left, right].map { $0.map { Float($0) / 32768 } }); z.tune = 12
        let (e, _) = try open([z])
        let wav = [UInt8](e.files[1].data)
        let at = try XCTUnwrap((12..<200).first { Array(wav[$0..<$0 + 4]) == Array("data".utf8) }) + 8
        XCTAssertEqual(wav.count - at, left.count * 4)
        var wrong = 0
        for i in 0..<left.count {
            func v(_ o: Int) -> Int16 { Int16(bitPattern: UInt16(wav[at + i * 4 + o]) | UInt16(wav[at + i * 4 + o + 1]) << 8) }
            if v(0) != left[i] || v(2) != right[i] { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0)
        // The region tunes it; the file must not do so again.
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav"); defer { try? FileManager.default.removeItem(at: u) }
        try e.files[1].data.write(to: u); XCTAssertEqual(try AudioFiles.read(u).tune, 0)
    }
    func testLimitsAreKept() throws {
        var z = quick("Fast", frames: 4000); z.sampleRate = 96_000
        let (e, r) = try open([z])
        XCTAssertTrue(e.notes.contains { $0.contains("96000") }); XCTAssertEqual(Int(r.waves.values.first!["tx:end"]!)!, 2000, accuracy: 2)
    }
}
