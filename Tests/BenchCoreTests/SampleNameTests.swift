@testable import BenchCore
import XCTest

/// Drums go to the keys of a General MIDI kit, and soft and loud recordings of one note become layers.
final class SampleNameTests: XCTestCase {
    private func zone(_ name: String, _ root: Int? = nil) -> Zone {
        var z = Zone(name: name, sampleRate: 44100, channels: [[0, 0.5, -0.5, 0]])
        if let root { z.root = root; z.rootFromFile = true }
        return z
    }
    private func keys(_ m: Multisample) -> [String: Int] { Dictionary(uniqueKeysWithValues: m.zones.map { ($0.name, $0.low) }) }

    func testDrumsAreReadFromTheirNames() {
        for (n, k) in [("Kick 01", 36), ("BD_hard", 36), ("bass drum", 36), ("SnareRim", 37), ("Snare-2", 38), ("SD", 38), ("Clap", 39), ("HiHat_Closed", 42), ("HH open 3", 46), ("Hi-Hat Pedal", 44), ("Hat", 42), ("Tom Low", 41), ("FloorTom", 41), ("Tom Hi", 50), ("Crash", 49), ("Ride", 51), ("Ride Bell", 53), ("Cowbell", 56), ("Conga Low", 64), ("Shiraz 4", -1), ("Piano C4", -1), ("Something", -1), ("Rider", -1)] {
            XCTAssertEqual(SampleNames.drumKeys(n).first ?? -1, k, n)
        }
    }
    func testHowHardANoteWasPlayed() {
        XCTAssertEqual(SampleNames.words("HiHat_Open02"), ["hi", "hat", "open", "02"])
        for (a, b) in [("Piano C4 soft", "Piano C4 loud"), ("Oud 60 pp", "Oud 60 ff"), ("Oud_C3_v1", "Oud_C3_v2"), ("Bass Vel 40", "Bass Vel 127"), ("Gtr mp A2", "Gtr mf A2"), ("Oud C4 p", "Oud C4 f")] {
            let x = SampleNames.dynamic(a), y = SampleNames.dynamic(b)
            XCTAssertNotNil(x, a); XCTAssertNotNil(y, b); XCTAssertEqual(x?.rest, y?.rest); XCTAssertLessThan(x?.rank ?? 9999, y?.rank ?? 0, "\(a), \(b)")
        }
        for n in ["Piano F 4", "Piano F", "Piano C4", "P Bass", "Soft"] { XCTAssertNil(SampleNames.dynamic(n), n) }
    }
    func testAKitIsLaidOutByName() {
        var m = Multisample(name: "k")
        XCTAssertTrue(m.add([zone("Clap"), zone("Zap"), zone("Hat Closed"), zone("Kick"), zone("Kick 2"), zone("Snare"), zone("Kick 3")]).isEmpty)
        let k = keys(m)
        XCTAssertEqual([k["Clap"], k["Hat Closed"], k["Kick"], k["Kick 2"], k["Snare"]], [39, 42, 36, 35, 38]); XCTAssertEqual(Set(k.values).count, 7)
        XCTAssertTrue(m.zones.allSatisfy { $0.low == $0.high && $0.root == $0.low })
        let once = m.zones; m.mapDrums(); XCTAssertEqual(m.zones, once, "mapping again changes nothing")
        // Pitches found in drums do not make notes of them, but notes without drum names stay notes.
        var p = Multisample(name: "p"); _ = p.add([zone("Kick", 30), zone("Snare", 50), zone("Tom Low", 44)]); XCTAssertEqual(keys(p), ["Kick": 36, "Snare": 38, "Tom Low": 41])
        var a = m; _ = a.add([zone("Crash")]); XCTAssertEqual(keys(a)["Crash"], 49)
        // Without names it is as before, and slices keep their order.
        var x = Multisample(name: "x", zones: (0..<130).map { zone("n\($0)") }); XCTAssertEqual(x.mapDrums().map(\.name), ["n128", "n129"]); XCTAssertEqual(x.zones.map(\.low), Array(36...127) + (0..<36).reversed())
        var s = Multisample(name: "s", zones: ["Kick", "Snare", "Kick"].map { zone($0) }); s.mapDrums(byName: false); XCTAssertEqual(s.zones.map(\.low), [36, 37, 38])
    }
    func testSoftAndLoudHitsShareTheKeyOfTheirDrum() {
        var m = Multisample(name: "k"); _ = m.add([zone("Snare loud"), zone("Kick"), zone("Snare soft"), zone("Hat")])
        let s = m.zones.filter { $0.name.hasPrefix("Snare") }.sorted { $0.velLow < $1.velLow }
        XCTAssertEqual(s.map(\.name), ["Snare soft", "Snare loud"]); XCTAssertEqual(s.map(\.low), [38, 38]); XCTAssertEqual(s.map { [$0.velLow, $0.velHigh] }, [[1, 63], [64, 127]])
        let once = m.zones; m.mapDrums(); XCTAssertEqual(m.zones, once)
    }
    func testNamedTakesBecomeLayersOnTheirOwnKeys() {
        for some in [[48, 60, 72], [60]] {
            var m = Multisample(name: "m")
            _ = m.add([48, 60, 72].flatMap { r in some.contains(r) ? [zone("Oud \(r) loud", r), zone("Oud \(r) soft", r)] : [zone("Oud \(r)", r)] })
            XCTAssertTrue(m.crowdedRoots.isEmpty); XCTAssertTrue(m.isAutoMapped)
            // On every key and at every velocity the nearest root plays, and only one recording of it.
            for k in 0...127 { for v in [1, 63, 64, 127] {
                let hit = m.zones.filter { $0.low...$0.high ~= k && $0.velLow...$0.velHigh ~= v }; XCTAssertEqual(hit.count, 1, "key \(k), velocity \(v)")
                XCTAssertEqual(hit[0].root, k <= 54 ? 48 : k <= 66 ? 60 : 72); if some.contains(hit[0].root) { XCTAssertTrue(hit[0].name.hasSuffix(v < 64 ? "soft" : "loud")) }
            } }
        }
    }
    func testTakesWithoutTellingNamesAreReported() throws {
        var m = Multisample(name: "m"); _ = m.add([zone("a", 48), zone("b", 60), zone("c", 60), zone("d", 60), zone("e", 72)])
        XCTAssertEqual(m.crowdedRoots, [60])
        try m.layerByLoudness(); XCTAssertTrue(m.crowdedRoots.isEmpty)
        var kit = Multisample(name: "k"); _ = kit.add([zone("Kick"), zone("Kick"), zone("Snare")]); XCTAssertTrue(kit.crowdedRoots.isEmpty)
    }
    func testJoinedAndMusicalNames() {
        for (n, k) in [("HHClosed", 42), ("hihatopen", 46), ("closedhat 2", 42), ("kickdrum", 36), ("lowtom", 41), ("rimshot", 37), ("handclap", 39), ("ridebell", 53), ("tomorrow", -1), ("shotgun", -1)] { XCTAssertEqual(SampleNames.drumKeys(n).first ?? -1, k, n) }
        for (n, yes) in [("Piano C4", true), ("Oud F#2", true), ("Gtr_eb3", true), ("Kick 2", false), ("BD808", false), ("Snare b", false)] { XCTAssertEqual(SampleNames.hasNote(n), yes, n) }
        // Instruments that share a word with a drum stay notes.
        for name in ["Triangle", "SD Piano", "Kick Bass", "Clave"] {
            var m = Multisample(name: "m"); _ = m.add([zone("\(name) C3", 48), zone("\(name) C4", 60), zone("\(name) C5", 72)])
            XCTAssertEqual(m.zones.map(\.root), [48, 60, 72], name); XCTAssertTrue(m.isAutoMapped)
        }
        // Numbers alone tell no takes apart.
        XCTAssertNil(SampleNames.dynamic("v1")); var m = Multisample(name: "m"); _ = m.add([zone("v1"), zone("v2"), zone("v3")]); XCTAssertEqual(m.zones.map(\.low), [36, 37, 38])
    }
    func testNoisesAmongNotesPlayAtEveryVelocityAndKeepTheirKeys() throws {
        let notes = [zone("a", 48), zone("b", 60), zone("c", 60), zone("d", 72), zone("e", 84)]
        var m = Multisample(name: "m"); _ = m.add(notes + [zone("Shaker soft"), zone("Shaker hard")])
        let noises = m.zones.filter { !$0.hasPitch }; XCTAssertEqual(noises.map { [$0.low, $0.high, $0.velLow, $0.velHigh] }, [[126, 126, 1, 127], [127, 127, 1, 127]])
        try m.layerByLoudness()
        XCTAssertEqual(m.zones.filter { !$0.hasPitch }, noises); XCTAssertTrue(m.crowdedRoots.isEmpty); XCTAssertEqual(m.zones.filter(\.hasPitch).map(\.high).max(), 125)
    }
    func testAHiddenRecordingIsReported() {
        // The layers of one note give all samples of another one the same keys.
        var m = Multisample(name: "m"); _ = m.add([zone("Oud soft", 48), zone("Oud loud", 48), zone("b", 60), zone("c", 60), zone("d", 72)])
        XCTAssertEqual(m.crowdedRoots, [60])
        var p = Multisample(name: "p"); _ = p.add([zone("Oud p x", 60)]); _ = p.add([zone("other", 60)]); XCTAssertEqual(p.crowdedRoots, [60])
    }
    func testDrumsAddedToAKit() {
        var m = Multisample(name: "k"); _ = m.add([zone("Kick"), zone("Snare"), zone("Hat")])
        XCTAssertTrue(m.add([zone("Tom Low", 44), zone("Crash hard", 38), zone("Crash soft", 38), zone("Zap")]).isEmpty)
        let k = keys(m); XCTAssertEqual([k["Tom Low"], k["Crash soft"], k["Crash hard"], k["Zap"]], [41, 49, 49, 37])
        XCTAssertEqual(["Crash soft", "Crash hard"].map { n in let z = m.zones.first { $0.name == n }!; return [z.low, z.high, z.root, z.velLow, z.velHigh] }, [[49, 49, 49, 1, 63], [49, 49, 49, 64, 127]])
    }
    func testSlicesAddedToAKitKeepTheirOrder() {
        var m = Multisample(name: "k"); _ = m.add([zone("Kick"), zone("Snare"), zone("Hat")])
        XCTAssertTrue(m.add((0..<4).map { zone("Ride Loop(0\($0))") }, byName: false).isEmpty)
        XCTAssertEqual(m.zones.dropFirst(3).map(\.low), [37, 39, 40, 41])
        var n = Multisample(name: "n"); _ = n.add((0..<4).map { zone("Ride Loop(0\($0))") }, byName: false); XCTAssertEqual(n.zones.map(\.low), [36, 37, 38, 39])
    }
}
