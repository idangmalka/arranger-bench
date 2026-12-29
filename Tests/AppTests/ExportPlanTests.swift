@testable import ArrangerBench
@testable import BenchCore
import XCTest

final class ExportPlanTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func hits(_ name: String, _ n: Int, key: Int = 36) -> [Zone] {
        (0..<n).map { i in
            var z = smallZone(name, frames: 300); z.low = key; z.high = key; z.root = key
            z.velLow = i * 127 / n + 1; z.velHigh = (i + 1) * 127 / n
            return z
        }
    }

    func testDrumKitSaysWhichVelocityEachFileIsFor() throws {
        let ranges = ["001-042", "043-084", "085-127"], said = ["1–42", "43–84", "85–127"]
        for m in KeyboardModel.allCases {
            let p = try SamplePlan.make([Multisample(name: "Kit", zones: hits("Kick", 3).reversed())], .kit, m, name: "Kit")
            XCTAssertEqual(p.files.map(\.path), ranges.map { "Kit/\(m == .pa5x ? "B_" : "")036 C2 v\($0) Kick.wav" }, m.rawValue)
            XCTAssertEqual(p.items.count, 3); for (i, s) in zip(p.items, said) { XCTAssertTrue(i.hasPrefix("C2, velocity \(s): "), i) }
            XCTAssertEqual(p.notes, [], m.rawValue)
            XCTAssertTrue(p.sheet("Kit", m).contains("velocity 43–84"))
        }
    }
    func testDrumFamiliesInFileNames() throws {
        let names = ["Snare 1", "Hi-Hat", "Floor Tom", "Crash", "Conga", "Darbuka", "Whoosh", "S_Maple"]
        let kit = Multisample(name: "Kit", zones: names.enumerated().flatMap { hits($1, 1, key: 36 + $0) })
        let p = try SamplePlan.make([kit], .kit, .pa5x, name: "Kit")
        XCTAssertEqual(p.files.map { String($0.path.dropFirst(4).prefix(2)) }, ["S_", "H_", "T_", "C_", "L_", "E_", "X_", "S_"])
        XCTAssertTrue(p.files[7].path.hasSuffix(" Maple.wav"), "the prefix is not written twice: \(p.files[7].path)")
        XCTAssertTrue(p.info.contains { $0.hasPrefix("1 name does not say") }, "\(p.info)")
        XCTAssertTrue(try SamplePlan.make([kit], .kit, .pa700, name: "Kit").files.allSatisfy { $0.path.hasPrefix("Kit/0") })
    }
    func testSeveralKitsStayApart() throws {
        let kits = ["Rock", "Jazz", "Rock"].map { Multisample(name: $0, zones: hits("Kick", 4)) }, folders = ["Rock", "Jazz", "Rock 2"]
        for m in [KeyboardModel.pa5x, .pa700] {
            let p = try SamplePlan.make(kits, .kit, m, name: "Bank")
            XCTAssertEqual(p.notes, [], "4 layers in each of three kits are not 12 on one key")
            XCTAssertEqual(p.files.map { String($0.path.split(separator: "/")[1]) }, folders.flatMap { Array(repeating: $0, count: 4) })
            XCTAssertEqual(Set(p.files.map { $0.path.split(separator: "/").last! }).count, 4, "no number is added where the folder tells them apart")
            for (i, f) in zip(p.items, folders.flatMap { Array(repeating: $0, count: 4) }) { XCTAssertTrue(i.hasPrefix("Folder “\(f)”, C2, velocity "), i) }
            XCTAssertEqual(Set(p.items).count, 12); XCTAssertTrue(p.steps[0].contains("one folder for each kit"))
        }
        let one = try SamplePlan.make([kits[0]], .kit, .pa700, name: "Rock")
        XCTAssertTrue(one.files[0].path.hasPrefix("Rock/036 C2 ")); XCTAssertFalse(one.steps.contains { $0.contains("one folder for each kit") })
        let full = try SamplePlan.make([kits[0], Multisample(name: "Big", zones: hits("Kick", 7))], .kit, .pa700, name: "Bank")
        XCTAssertEqual(full.notes.count, 1); XCTAssertTrue(full.notes[0].hasPrefix("In “Big”, C2 has more than 6"), "\(full.notes)")
    }
    func testWideDrumSamplesNameBothKeys() throws {
        var z = smallZone("Kick"); z.low = 30; z.high = 40
        for m in KeyboardModel.allCases {
            let p = try SamplePlan.make([Multisample(name: "K", zones: [z] + hits("Snare", 1, key: 41))], .kit, m, name: "K"), mark = m == .pa5x ? ["B_", "S_"] : ["", ""]
            XCTAssertEqual(p.files.map(\.path), ["K/\(mark[0])030-040 F#1-E2 v001-127 Kick.wav", "K/\(mark[1])041 F2 v001-127 Snare.wav"])
            XCTAssertEqual(p.steps.filter { $0.contains("every key between") }.count, 1, m.rawValue)
            XCTAssertFalse(try SamplePlan.make([Multisample(name: "K", zones: hits("Snare", 1))], .kit, m, name: "K").steps.contains { $0.contains("every key between") })
        }
    }
    /// File > Export This Chord Variation: the file must hold what its steps promise.
    func testChordVariationFileKeepsItsPromise() throws {
        var s = Style.template(), cv = ChordVariation()
        cv.tracks[1].volume = 77; cv.tracks[1].notes = [StyleNote(tick: 0, length: 90, key: 40, velocity: 90)]
        let part = PartID(.variation, 1); s.parts[part] = cv
        for m in KeyboardModel.allCases where m.isPa {
            let x = try s.partExport(part, for: m)
            let volumes = try MIDIFile(x.data).events.compactMap { e -> Int? in if case let .channel(st, 7, v) = e.kind, st & 0xF0 == 0xB0 { return Int(v) }; return nil }
            XCTAssertEqual(volumes, m == .pa5x ? [77] : [], m.rawValue)
            XCTAssertEqual(x.steps.contains { $0.contains("brings the track volumes") }, !volumes.isEmpty, m.rawValue)
        }
    }
    func testTooManyDrumLayers() throws {
        for (m, most) in [(KeyboardModel.pa5x, 16), (.pa4x, 6), (.pa700, 6)] {
            XCTAssertEqual(try SamplePlan.make([Multisample(name: "K", zones: hits("Kick", most))], .kit, m, name: "K").notes, [])
            XCTAssertTrue(try SamplePlan.make([Multisample(name: "K", zones: hits("Kick", most + 1))], .kit, m, name: "K").notes.contains { $0.contains("more than \(most)") })
        }
    }
    func testSoundFontListsLayersWithTheirRanges() throws {
        let zones = (0..<11).map { i in var z = smallZone("a", frames: 300); z.velLow = i * 11 + 1; z.velHigh = i == 10 ? 127 : i * 11 + 11; return z }
        let p = try SamplePlan.make([Multisample(name: "A very long piano name", zones: zones)], .soundFont, .pa5x, name: "P")
        XCTAssertEqual(p.notes, []); XCTAssertEqual(p.items.count, 11); XCTAssertTrue(p.items[1].hasSuffix("(“A very long piano name”, velocity 12–22)"), p.items[1])
        let names = try SoundFont.read(p.files[0].data).map(\.name)
        XCTAssertEqual(Set(names).count, 11, "names stay apart after being cut: \(names)")
        XCTAssertTrue(zip(p.items, names).allSatisfy { $0.hasPrefix($1) })
        XCTAssertTrue(p.steps.contains { $0.contains("Complete Bank") }); XCTAssertTrue(p.steps.last!.contains("Save the Sound"))
        var over = [smallZone("a"), smallZone("b")]; over[0].high = 60; over[1].low = 55
        XCTAssertTrue(try SamplePlan.make([Multisample(name: "O", zones: over)], .soundFont, .pa5x, name: "O").notes.contains { $0.contains("share keys") })
        over[1].low = 61
        XCTAssertEqual(try SamplePlan.make([Multisample(name: "O", zones: over)], .soundFont, .pa5x, name: "O").notes, [])
    }
    /// The keyboard lists instruments by name, so two that start alike must not end up the same.
    func testSoundFontNamesStayApartAcrossMultisamples() throws {
        let long = ["Grand Piano Concert Soft", "Grand Piano Concert Hard"]
        for layers in [1, 3] {
            for m in [KeyboardModel.pa5x, .pa700, .workstation] {
                let p = try SamplePlan.make(long.map { Multisample(name: $0, zones: hits("a", layers, key: 60)) }, .soundFont, m, name: "P")
                let names = try SoundFont.read(p.files[0].data).map(\.name)
                XCTAssertEqual(names.count, m.isPa ? 2 * layers : 2); XCTAssertEqual(Set(names).count, names.count, "\(names)")
                XCTAssertEqual(p.items.count, names.count); XCTAssertEqual(Set(p.items).count, names.count)
                for (i, n) in zip(p.items, names) { XCTAssertTrue(i.hasPrefix(n + "  ("), i) }
                for (k, i) in p.items.enumerated() { XCTAssertTrue(i.contains(long[k * 2 / names.count]), i) }
            }
        }
        XCTAssertEqual(try SamplePlan.make([Multisample(name: "Pad", zones: [smallZone("a")])], .soundFont, .pa5x, name: "P").items, ["Pad"])
    }
    func testSoundFontNamesVelocityGaps() throws {
        var z = [smallZone("a"), smallZone("b")]; z[0].velHigh = 50; z[1].velLow = 90
        XCTAssertTrue(try SamplePlan.make([Multisample(name: "M", zones: z)], .soundFont, .pa5x, name: "M").notes.contains { $0.contains("velocity 51–89") })
    }
    func testStereoSoundFontIsNoProblemOnPa5X() throws {
        var z = smallZone("a"); z.channels.append(z.channels[0])
        XCTAssertEqual(try SamplePlan.make([Multisample(name: "S", zones: [z])], .soundFont, .pa5x, name: "S").notes, [])
        XCTAssertEqual(try SamplePlan.make([Multisample(name: "S", zones: [z])], .soundFont, .pa700, name: "S").notes.count, 1)
    }
    func testOnlyThePa5XIsOfferedASound() {
        for m in KeyboardModel.allCases { XCTAssertEqual(SampleFormat.offered(for: m).contains(.sound), m == .pa5x); XCTAssertEqual(SampleFormat.offered(for: m).count, m == .pa5x ? 5 : 4) }
    }
    /// Exporting twice renames the folder, and the program must still find its samples.
    func testSoundsStillFindTheirSamplesWhenRenamed() throws {
        for list in [[Multisample(name: "PNO", zones: [smallZone("a")])], [Multisample(name: "PNO", zones: [smallZone("a")]), Multisample(name: "PNO", zones: [smallZone("b")])]] {
            let p = try SamplePlan.make(list, .sound, .pa5x, name: "My Bank")
            for _ in 0..<2 {
                let top = try Exporter.write(p.files, sheet: p.sheet("My Bank", .pa5x), into: dir)
                let programs = try FileManager.default.subpathsOfDirectory(atPath: top.path).filter { $0.hasSuffix(".txprog") }
                XCTAssertEqual(programs.count, list.count)
                for f in programs {
                    let u = top.appendingPathComponent(f), xml = try String(contentsOf: u, encoding: .utf8)
                    let paths = xml.components(separatedBy: "tx:path=\"").dropFirst().map { $0.components(separatedBy: "\"")[0] }
                    XCTAssertEqual(paths.count, 1)
                    for s in paths { XCTAssertTrue(FileManager.default.fileExists(atPath: u.deletingLastPathComponent().appendingPathComponent(s).path), s) }
                }
            }
        }
    }
    func testSheetPutsProblemsFirst() throws {
        var z = smallZone("Pip"); z.loop = SampleLoop(start: 10, end: 20)
        for f in [SampleFormat.korg, .soundFont, .kit, .sound] {
            let p = try SamplePlan.make([Multisample(name: "M", zones: [z])], f, .pa5x, name: "M"), text = p.sheet("M", .pa5x)
            XCTAssertEqual(p.notes.filter { $0.contains("shorter than 16") }.count, 1, f.rawValue)
            XCTAssertLessThan(text.range(of: "CHECK FIRST")!.lowerBound, text.range(of: "IMPORT")!.lowerBound)
        }
        XCTAssertThrowsError(try SamplePlan.make([Multisample(name: "M")], .kit, .pa5x, name: "M"))
        XCTAssertEqual(try SamplePlan.make([Multisample(name: "M", zones: [smallZone("a")])], .korg, .pa5x, name: "M").summary(1).components(separatedBy: ", ").last, "1 multisample")
    }
    func testSectionsAreNamedInWords() {
        var s = Style.template()
        for p in [PartID(.variation, 1), PartID(.variation, 1, 2), PartID(.variation, 2), PartID(.breakdown, 1)] {
            var cv = ChordVariation(); cv.tracks[0].notes = [StyleNote(tick: 0, length: 9, key: 40, velocity: 9)]; s.parts[p] = cv
        }
        XCTAssertEqual(s.exportedSections, ["Variation 1 (2 chord variations)", "Variation 2", "Break"])
    }
}
