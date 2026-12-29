import AVFoundation
import XCTest
@testable import BenchCore

/// The preview's level, the rate converter and the trims, all without a sound device.
final class PreviewSoundTests: XCTestCase {
    /// The app's own player, heard in memory. While a key is being pressed the sound keeps running, as it does with a real device.
    private final class Ear {
        let player = SamplePlayer(), format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, buf: AVAudioPCMBuffer
        init() throws {
            try player.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        }
        deinit { player.engine.stop(); player.cleanUp() }
        func press(_ key: Int, velocity: Int = 127, in ms: Multisample) -> Error? {
            let ready = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var failed: Error?
            player.on(key, velocity: velocity, in: ms) { failed = $0; ready.signal() }
            while ready.wait(timeout: .now() + 0.0005) == .timedOut { if player.engine.isRunning { _ = try? player.engine.renderOffline(512, to: buf) } }
            return failed
        }
        /// Waits until the player has done it: sound made here is not tied to the clock, and could all be made before.
        func release(_ key: Int) {
            let done = DispatchSemaphore(value: 0)
            player.off(key); player.on(0, in: Multisample(name: "", zones: [])) { _ in done.signal() }; done.wait()
        }
        /// Waits until the player has done what it was asked before.
        func settle() { let done = DispatchSemaphore(value: 0); player.on(0, in: Multisample(name: "", zones: [])) { _ in done.signal() }; done.wait() }
        func hear(_ frames: Int) throws -> [[Float]] {
            var out: [[Float]] = [[], []]
            for _ in 0..<frames / 512 {
                XCTAssertEqual(try player.engine.renderOffline(512, to: buf), .success)
                for c in 0..<2 { out[c] += UnsafeBufferPointer(start: buf.floatChannelData![c], count: 512) }
            }
            return out
        }
    }
    /// All channels, with a new player.
    private func play(_ ms: Multisample, _ keys: [Int], velocity: Int = 127, frames: Int = 24_000) throws -> [[Float]] {
        let ear = try Ear()
        for k in keys { let e = ear.press(k, velocity: velocity, in: ms); XCTAssertNil(e, "key \(k): \(e?.localizedDescription ?? "")") }
        return try ear.hear(frames)
    }
    private func tone(_ hz: Double, _ level: Double, rate: Int = 48_000, frames: Int = 48_000) -> [Float] { (0..<frames).map { Float(level * sin(2 * .pi * hz * Double($0) / Double(rate))) } }
    private func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }
    private func db(_ x: Double) -> Double { 20 * log10(x) }
    /// Level of one frequency.
    private func level(_ x: ArraySlice<Float>, _ hz: Double, _ rate: Double = 48_000) -> Double {
        var s = 0.0, c = 0.0
        for (i, v) in x.enumerated() { let p = 2 * Double.pi * hz * Double(i) / rate; s += Double(v) * sin(p); c += Double(v) * cos(p) }
        return 2 * (s * s + c * c).squareRoot() / Double(x.count)
    }

    /// Musical Typing's two wheels, and that a sound loaded later starts with them where they are.
    func testWheelsBendAndWaver() throws {
        var z = Zone(name: "A", sampleRate: 48_000, channels: [tone(440, 0.5, frames: 96_000)])
        z.root = 69; z.loop = SampleLoop(start: 0, end: 96_000)
        let ms = Multisample(name: "A", zones: [z]), up = 440 * pow(2, 2.0 / 12), down = 440 * pow(2, -2.0 / 12)
        for before in [false, true] {
            let ear = try Ear()
            if before { ear.player.wheels(bend: 1, modulation: 0) }
            XCTAssertNil(ear.press(69, in: ms))
            if !before { XCTAssertGreaterThan(level(try ear.hear(24_000)[0][12_000...], 440), 0.1); ear.player.wheels(bend: 1, modulation: 0); ear.settle() }
            let x = try ear.hear(24_000)[0][12_000...]
            XCTAssertGreaterThan(level(x, up), 10 * level(x, 440), "bent before the sound was loaded: \(before)")
            ear.player.wheels(bend: -1, modulation: 0); ear.settle()
            let y = try ear.hear(24_000)[0][12_000...]
            XCTAssertGreaterThan(level(y, down), 10 * level(y, 440))
            ear.player.wheels(bend: 0, modulation: 0); ear.settle()
            let even = level(try ear.hear(48_000)[0][12_000...], 440)
            ear.player.wheels(bend: 0, modulation: 127); ear.settle()
            let wavers = level(try ear.hear(48_000)[0][12_000...], 440)
            print("440 Hz without modulation \(even), with \(wavers)")
            XCTAssertLessThan(wavers, 0.9 * even, "modulation spreads the tone over other pitches")
        }
    }

    func testLoudChordsStayWithinFullScale() throws {
        for stereo in [false, true] {
            let square = (0..<96_000).map { Float($0 / 109 % 2 == 0 ? 1 : -1) }
            var z = Zone(name: "Q", sampleRate: 48_000, channels: stereo ? [square, square] : [square])
            z.root = 60; z.loop = SampleLoop(start: 218, end: 218 * 400)
            let x = try play(Multisample(name: "Q", zones: [z]), [48, 60, 67], frames: 48_000)
            let peak = x.flatMap { $0 }.map(abs).max()!
            print("three full-scale squares, \(stereo ? "stereo" : "mono"): peak \(peak)")
            XCTAssertLessThanOrEqual(peak, 1)
            XCTAssertGreaterThan(rms(x[0][12_000...]), 0.3)
        }
    }

    func testOneNoteKeepsItsLevel() throws {
        for stereo in [false, true] {
            func heard(_ v: Double) throws -> Double {
                var z = Zone(name: "T", sampleRate: 48_000, channels: Array(repeating: tone(440, v), count: stereo ? 2 : 1))
                z.root = 60
                return try level(play(Multisample(name: "T", zones: [z]), [60])[0][4800..<19_200], 440)
            }
            let quiet = try heard(0.05), full = try heard(1)
            print("one note, \(stereo ? "stereo" : "mono"): full scale is \(db(full / quiet / 20)) dB off; heard at \(db(full)) dB")
            XCTAssertEqual(db(full / quiet), db(20), accuracy: 0.1)
        }
    }

    func testManyFixedPitchZonesPlay() throws {
        func many(_ n: Int, _ sides: Int, _ layers: Bool) -> Multisample {
            Multisample(name: "F", zones: (0..<n).map { i in
                var z = Zone(name: "F\(i)", sampleRate: 48_000, channels: Array(repeating: tone(440, 0.4, frames: 4800), count: sides))
                z.fixedPitch = true
                if layers { z.velLow = i + 1; z.velHigh = i + 1 }
                return z
            })
        }
        for (n, sides, layers) in [(100, 1, false), (30, 2, false), (100, 1, true), (127, 2, true)] {
            let ms = many(n, sides, layers)
            for key in [30, 60, 90] { XCTAssertGreaterThan(level(try play(ms, [key], velocity: 50, frames: 4096)[0][1024..<4096], 440), layers ? 0.01 : 0.02, "\(n) x \(sides), key \(key)") }
        }
    }

    /// Fixed-pitch zones over all keys, one per velocity range. Each has a tone of its own.
    private func layers(_ n: Int, _ sides: Int) -> Multisample {
        Multisample(name: "L", zones: (0..<n).map { i in
            var z = Zone(name: "L\(i)", sampleRate: 48_000, channels: Array(repeating: tone(hz(i), 0.4, frames: 24_000), count: sides))
            z.fixedPitch = true; z.loop = SampleLoop(start: 0, end: 24_000); z.velLow = i * 127 / n + 1; z.velHigh = (i + 1) * 127 / n; return z
        })
    }
    private func hz(_ layer: Int) -> Double { 400 + 100 * Double(layer) }
    func testTheHighestKeysAreInTune() throws {
        var z = Zone(name: "H", sampleRate: 48_000, channels: [tone(440, 0.4)]); z.root = 115; z.low = 100; z.high = 127
        for fixed in [false, true] {
            z.fixedPitch = fixed
            for key in [100, 115, 119, 120, 121, 124, 127] {
                let x = try play(Multisample(name: "H", zones: [z]), [key], frames: 9600)[0][1024...]
                XCTAssertGreaterThan(level(x, fixed ? 440 : 440 * pow(2, Double(key - 115) / 12)), 0.1, "key \(key), \(fixed ? "fixed" : "normal") pitch")
            }
        }
    }
    func testEveryLayerSoundsOnEveryKey() throws {
        for (n, sides) in (1...40).map({ ($0, 1) }) + [1, 2, 3, 4, 8, 16, 24, 40, 127].map({ ($0, 2) }) {
            let ms = layers(n, sides), ear = try Ear()
            for i in Set([0, n / 2, n - 1]) {
                for key in [0, 60, 127] {
                    XCTAssertNil(ear.press(key, velocity: ms.zones[i].velHigh, in: ms))
                    let x = try ear.hear(4096)
                    for side in 0..<2 { XCTAssertGreaterThan(level(x[side][1024...], hz(i)), 0.05 * pow(Double(ms.zones[i].velHigh) / 127, 2), "\(n) layers, \(sides) sides, layer \(i), key \(key)") }
                    ear.release(key); _ = try ear.hear(9600)
                }
            }
        }
    }
    func testTheLastOfManyZonesSounds() throws {
        // Two layers of one-key zones, and a third with a few more.
        for n in [255, 256, 257, 300, 384] {
            for stereo in [false, true] {
                let ms = Multisample(name: "M", zones: (0..<n).map { i in
                    var z = Zone(name: "M\(i)", sampleRate: 48_000, channels: Array(repeating: tone(440, 0.4, frames: 4800), count: stereo && i % 2 == 0 ? 2 : 1))
                    z.low = i % 128; z.high = z.low; z.root = z.low; z.velLow = i / 128 * 40 + 1; z.velHigh = z.velLow + 39; return z
                })
                for i in [0, 128, 254, n - 1] { XCTAssertGreaterThan(level(try play(ms, [ms.zones[i].low], velocity: ms.zones[i].velHigh, frames: 4096)[0][1024...], 440), 0.005, "zone \(i) of \(n)") }
            }
        }
    }
    func testEveryPressIsHeardAndChordsHold() throws {
        for n in [1, 30] {
            let ms = layers(n, 2), ear = try Ear()
            for key in [60, 64, 67, 60, 20, 100, 60] {
                XCTAssertNil(ear.press(key, velocity: 100, in: ms))
                XCTAssertGreaterThan(rms(try ear.hear(4096)[0][1024...]), 0.02, "\(n) layers, key \(key)")
                ear.release(key); XCTAssertLessThan(rms(try ear.hear(19_200)[0][16_000...]), 0.0001, "\(n) layers, key \(key) stops")
            }
            // Different velocities, so that each key can be told from the others.
            let chord = [(48, 100), (60, 60), (72, 30)]
            for (key, v) in chord { XCTAssertNil(ear.press(key, velocity: v, in: ms)) }
            let x = try ear.hear(4096)[0][1024...]
            for (_, v) in chord { let i = try XCTUnwrap(ms.zones.firstIndex { $0.velLow <= v && v <= $0.velHigh }); XCTAssertGreaterThan(level(x, hz(i)), 0.004, "\(n) layers, velocity \(v)") }
        }
    }
    func testAPressRightAfterAnEditIsHeard() throws {
        var z = Zone(name: "E", sampleRate: 48_000, channels: [tone(440, 0.4)]); z.root = 60
        let ear = try Ear()
        for (tune, name) in [(0, "E"), (50, "E"), (-20, "E"), (-20, "F")] {
            z.tune = tune; z.name = name
            XCTAssertNil(ear.press(60, in: Multisample(name: name, zones: [z])))
            XCTAssertGreaterThan(rms(try ear.hear(4096)[0][1024...]), 0.02, "tune \(tune)")
            ear.release(60); _ = try ear.hear(9600)
        }
        // From a big map to a small one and back.
        for n in [127, 1, 40, 2] { XCTAssertNil(ear.press(60, velocity: 100, in: layers(n, 1))); XCTAssertGreaterThan(rms(try ear.hear(4096)[0][1024...]), 0.02, "\(n) layers"); ear.release(60) }
    }
    func testTooManyLayersOnOneKeyIsAnErrorAndNotSilence() throws {
        var zones: [Zone] = []
        for a in 1...20 { for b in 100..<115 { var z = Zone(name: "V", sampleRate: 48_000, channels: [tone(440, 0.1, frames: 480)]); z.low = 60; z.high = 60; z.velLow = a; z.velHigh = b; zones.append(z) } }
        var other = Zone(name: "O", sampleRate: 48_000, channels: [tone(440, 0.4, frames: 24_000)]); other.low = 61; other.high = 80
        let ms = Multisample(name: "V", zones: zones + [other]), ear = try Ear()
        XCTAssertNotNil(ear.press(60, in: ms)); XCTAssertNil(ear.press(65, in: ms)); XCTAssertNil(ear.press(10, in: ms))
        XCTAssertGreaterThan(rms(try ear.hear(4096)[0][1024...]), 0.02)
    }

    func testPreviewPlaysOneZonePerKeyLikeAKorg() throws {
        func zone(_ hz: Double, _ low: Int, _ high: Int) -> Zone { var z = Zone(name: "\(hz)", sampleRate: 48_000, channels: [tone(hz, 0.4)]); z.fixedPitch = true; z.low = low; z.high = high; return z }
        let ms = Multisample(name: "O", zones: [zone(400, 36, 96), zone(1000, 50, 52), zone(3000, 90, 100)])
        for (key, hz) in [(40, 400.0), (51, 1000), (53, 400), (95, 3000), (100, 3000)] {
            let x = try play(ms, [key])[0][4800..<19_200]
            for f in [400.0, 1000, 3000] { if f == hz { XCTAssertGreaterThan(level(x, f), 0.1, "key \(key)") } else { XCTAssertLessThan(level(x, f), 0.0005, "key \(key), \(f) Hz") } }
        }
        // A zone cut in two by a narrower one is stored once.
        XCTAssertEqual(try SoundFont.read(try SoundFont.preview(ms))[0].zones.count, 61 - 3 - 7 + 3 + 11)
        XCTAssertLessThan(try SoundFont.preview(ms).count, 3 * 48_000 * 2 + 60_000)
        // The exported file still holds every zone as it was mapped.
        XCTAssertEqual(try SoundFont.read(try SoundFont.write(ms))[0].zones.map { [$0.low, $0.high] }, [[36, 96], [50, 52], [90, 100]])
    }
    func testOwnersAgreeWithTheKorgExport() throws {
        var state: UInt64 = 7
        func random(_ n: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int(state >> 33) % n }
        var compared = 0
        for _ in 0..<60 {
            var ms = Multisample(name: "R", zones: (0..<4).map { i in
                var z = Zone(name: "Z\(i)", sampleRate: 44_100, channels: [[Float](repeating: Float(i + 1) / 10, count: 100 + i)])
                z.low = random(100); z.high = z.low + random(28); z.root = z.low; return z
            })
            ms.zones.sort { $0.low < $1.low }
            guard let x = try? Korg.export([ms], named: "R", for: .pa5x) else { continue }   // one zone was hidden completely
            compared += 1
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            for f in x.files { let u = dir.appendingPathComponent(f.path); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try f.data.write(to: u) }
            let kmp = try XCTUnwrap(x.files.first { $0.path.hasSuffix(".KMP") }), back = try Korg.readKMP(dir.appendingPathComponent(kmp.path)).multisample
            let owner = ms.keyOwners(Array(ms.zones.indices))
            for k in 0...127 {
                let there = back.zones.first { $0.low <= k && k <= $0.high && $0.peak > 0 }.map { Int(($0.peak * 10).rounded()) - 1 }
                XCTAssertEqual(there, owner[k].map { Int((ms.zones[$0].peak * 10).rounded()) - 1 }, "key \(k)")
            }
        }
        XCTAssertGreaterThan(compared, 20)
    }

    // MARK: Rate conversion

    func testConversionIsFastAndTheSeamIsClean() throws {
        // The loop has an odd length, so the converter has to adjust its speed a little.
        let n = 2_000_000, length = 1_900_001, hz = 59_377.0 * 96_000 / Double(length)
        let side = tone(hz, 0.5, rate: 96_000, frames: n)
        var z = Zone(name: "T", sampleRate: 96_000, channels: [side, side])
        z.loop = SampleLoop(start: 32_000, end: 32_000 + length)
        var best = 9.0
        for _ in 0..<3 { let t = Date(); _ = try z.resampled(to: 48_000); best = min(best, Date().timeIntervalSince(t)) }
        print("2,000,000 stereo frames, 96 to 48 kHz, looped: \(best) s")
        // A debug build on a busy Mac is given more room; the figure to meet is 0.3 s in a release build.
        XCTAssertLessThan(best, 1.2)
        let r = try z.resampled(to: 48_000), l = try XCTUnwrap(r.validLoop), x = r.channels[1]
        let joined = Array(x[(l.end - 1000)..<l.end] + x[l.start..<l.start + 1000])
        // What is left when the best fitting tone is taken away.
        let tuned = 59_377.0 * 48_000 / Double(l.length)
        var ss = 0.0, cc = 0.0, sc = 0.0, ys = 0.0, yc = 0.0
        for (i, v) in joined.enumerated() { let p = 2 * Double.pi * tuned * Double(i) / 48_000, a = sin(p), b = cos(p); ss += a * a; cc += b * b; sc += a * b; ys += Double(v) * a; yc += Double(v) * b }
        let det = ss * cc - sc * sc, a = (ys * cc - yc * sc) / det, b = (yc * ss - ys * sc) / det
        let left = rms(joined.enumerated().map { let p = 2 * Double.pi * tuned * Double($0) / 48_000; return $1 - Float(a * sin(p) + b * cos(p)) }[...])
        print("seam: \(db(left / 0.354)) dB")
        XCTAssertLessThan(db(left / 0.354), -80)
    }

    func testShortSamplesShareOneFilter() throws {
        // Two hundred drum hits. Working out the filter for each took most of the time.
        let z = Zone(name: "D", sampleRate: 48_000, channels: [tone(440, 0.5, frames: 4800)])
        let first = try z.resampled(to: 44_100)
        var t = Date(); for _ in 0..<200 { XCTAssertEqual(try z.resampled(to: 44_100), first) }; let shared = Date().timeIntervalSince(t)
        t = Date(); for _ in 0..<20 { _ = Resampler(ratio: 44_100.0 / 48_000) }; let own = Date().timeIntervalSince(t) * 10
        print("200 short conversions: \(shared) s; their filters alone would take \(own) s")
        XCTAssertLessThan(shared, own)
    }

    func testNoStepAfterAConvertedLoopEnd() throws {
        func bend(_ x: [Float], _ r: Range<Int>) -> Float { r.map { abs(x[$0 - 1] - 2 * x[$0] + x[$0 + 1]) }.max()! }
        for (from, to) in [(96_000, 48_000), (88_200, 44_100), (22_050, 44_100), (96_000, 44_100)] {
            for tail in ["goes on", "goes silent", "blended"] {
                var x = tone(500, 0.5, rate: from, frames: 40_000)
                var z = Zone(name: "T", sampleRate: from, channels: [x])
                // A whole number of cycles, except in the last case, where the join is hidden by a blend as Find Loop does it.
                let length = Int((Double(from) / 500 * 100).rounded()) + (tail == "blended" ? 13 : 0)
                z.loop = SampleLoop(start: 9000, end: 9000 + length)
                if tail == "goes silent" { for i in z.loop!.end..<x.count { x[i] = 0 }; z.channels = [x] }
                if tail == "blended" { XCTAssertTrue(z.crossfadeLoop(ms: 30)) }
                let r = try z.resampled(to: to), l = try XCTUnwrap(r.validLoop), y = r.channels[0]
                let normal = bend(y, 2000..<3000), after = bend(y, l.end - 2..<l.end + 600)
                print("\(from) to \(to), sound \(tail): bend after the loop end \(after), elsewhere \(normal), in the original \(bend(z.channels[0], z.loop!.end - 2..<z.loop!.end + 600))")
                // Up to twice the normal bend is what a soft change looks like. Without the blend it was up to 170 times.
                XCTAssertLessThan(after, normal * 2)
            }
        }
    }

    func testConverterKeepsTrebleAndDropsAliases() throws {
        for (from, to, hz, gain) in [(88_200, 44_100, 20_000.0, 0.0), (192_000, 48_000, 20_000, 0), (44_100, 48_000, 19_900, 0), (22_050, 44_100, 9_900, 0), (96_000, 48_000, 1000, 0), (11_025, 48_000, 440, 0)] {
            let y = try Zone(name: "T", sampleRate: from, channels: [tone(hz, 0.5, rate: from, frames: from)]).resampled(to: to).channels[0]
            XCTAssertEqual(y.count, to)
            XCTAssertEqual(db(level(y[to / 4..<to * 3 / 4], hz, Double(to)) / 0.5), gain, accuracy: 0.02, "\(hz) Hz, \(from) to \(to)")
        }
        for (from, to, hz) in [(192_000, 48_000, 25_000.0), (96_000, 44_100, 23_000), (96_000, 48_000, 40_000)] {
            let y = try Zone(name: "T", sampleRate: from, channels: [tone(hz, 0.5, rate: from, frames: from)]).resampled(to: to).channels[0]
            let left = db(rms(y[to / 4..<to * 3 / 4]) / 0.354)
            print("alias of \(hz) Hz, \(from) to \(to): \(left) dB")
            XCTAssertLessThan(left, -110)
        }
        // Everything stays in time, and noise other than the tone stays out.
        let y = try Zone(name: "T", sampleRate: 44_100, channels: [tone(997, 0.5, rate: 44_100, frames: 44_100)]).resampled(to: 48_000).channels[0], want = tone(997, 0.5)
        XCTAssertLessThan(db(rms((4800..<43_200).map { y[$0] - want[$0] }[...]) / 0.354), -110)
    }

    func testLoopOnTheLastFrameSurvivesEveryRate() throws {
        for from in [11_025, 22_050, 32_000, 44_032, 47_872, 48_000, 96_000] {
            for to in [22_050, 44_100, 48_000] where to != from {
                for frames in [999, 1000, 1001, 5003] {
                    var z = Zone(name: "T", sampleRate: from, channels: [tone(500, 0.5, rate: from, frames: frames)])
                    z.loop = SampleLoop(start: 401, end: frames)
                    let r = try z.resampled(to: to), l = try XCTUnwrap(r.validLoop)
                    let turns = (Double(l.length) / Double(to) / (Double(frames - 401) / Double(from))).rounded()
                    XCTAssertLessThan(abs(1200 * log2(Double(l.length) / Double(to) / turns / (Double(frames - 401) / Double(from)))), 1.01, "\(from) to \(to), \(frames)")
                    XCTAssertEqual(l.end, r.frames, accuracy: 1)
                }
            }
        }
    }

    // MARK: Drums and waveform

    func testRemapMovesEverySectionAtOnce() {
        var s = Style.template()
        let a = PartID(.variation, 1), b = PartID(.fill, 2)
        s.parts[a]!.tracks[1].notes = [36, 38, 36].enumerated().map { StyleNote(tick: $0 * 100, length: 50, key: $1, velocity: 90) }
        s.parts[a]!.tracks[2].notes = [StyleNote(tick: 0, length: 50, key: 36, velocity: 90)]
        s.parts[b]!.tracks[1].notes = [StyleNote(tick: 90_000, length: 50, key: 38, velocity: 90)]   // past the end, but kept
        XCTAssertEqual(s.keysUsed(by: .drum).map { [$0.key, $0.count] }, [[36, 2], [38, 2]])
        let before = s
        s.remapKeys(of: .drum, [36: 38, 38: 36, 50: 51])
        XCTAssertEqual(s.parts[a]!.tracks[1].notes.map(\.key), [38, 36, 38]); XCTAssertEqual(s.parts[b]!.tracks[1].notes[0].key, 36)
        XCTAssertEqual(s.parts[a]!.tracks[2], before.parts[a]!.tracks[2], "the other drum track stays")
        s.remapKeys(of: .drum, [36: 38, 38: 36]); XCTAssertEqual(s, before)
        s.remapKeys(of: .drum, [36: 200]); XCTAssertEqual(s, before)
    }

    func testRemapNamesTheDrumsThatWouldMeet() {
        var s = Style.template()
        s.parts[PartID(.variation, 1)]!.tracks[1].notes = [36, 38, 42].map { StyleNote(tick: 0, length: 50, key: $0, velocity: 90) }
        XCTAssertEqual(s.keysMerged(on: .drum, [:]), [:]); XCTAssertEqual(s.keysMerged(on: .drum, [36: 38, 38: 36]), [:], "trading places loses nothing")
        XCTAssertEqual(s.keysMerged(on: .drum, [36: 38]), [36: [38], 38: [36]]); XCTAssertEqual(s.keysMerged(on: .drum, [36: 50, 38: 50, 42: 50])[38], [36, 42])
    }

    // MARK: Trims and fades

    func testTrimFadesOnlyWhereItCutsAndNeverInTheLoop() {
        let x = [Float](repeating: 0.5, count: 44_100)
        var z = Zone(name: "T", sampleRate: 44_100, channels: [x, x])
        z.trim(to: 1000..<30_000)
        for c in z.channels { XCTAssertEqual(c[0], 0); XCTAssertEqual(c[c.count - 1], 0); XCTAssertEqual(c[100], 0.5); XCTAssertEqual(c[c.count - 101], 0.5); XCTAssertEqual(c.count, 29_000) }
        z = Zone(name: "T", sampleRate: 44_100, channels: [x]); z.trim(to: 0..<30_000)
        XCTAssertEqual(z.channels[0][0], 0.5, "the start was not cut")
        z = Zone(name: "T", sampleRate: 44_100, channels: [x]); z.trim(to: 1000..<44_100)
        XCTAssertEqual(z.channels[0].last, 0.5, "the end was not cut")
        z = Zone(name: "T", sampleRate: 44_100, channels: [x]); z.loop = SampleLoop(start: 1010, end: 29_990); z.trim(to: 1000..<30_000)
        XCTAssertEqual(z.validLoop, SampleLoop(start: 10, end: 28_990))
        XCTAssertTrue(z.channels[0][10..<28_990].allSatisfy { $0 == 0.5 }); XCTAssertEqual(z.channels[0][0], 0); XCTAssertEqual(z.channels[0].last, 0)
        z = Zone(name: "T", sampleRate: 44_100, channels: [x]); z.loop = SampleLoop(start: 1000, end: 30_000); z.trim(to: 1000..<30_000)
        XCTAssertTrue(z.channels[0].allSatisfy { $0 == 0.5 }, "a cut at the loop points needs no fade")
        z = Zone(name: "T", sampleRate: 44_100, channels: [x]); z.trim(to: 5..<9); XCTAssertEqual(z.frames, 4)
        z.trim(to: 90..<99); XCTAssertEqual(z.frames, 4)
    }
    func testFadeOutLeavesALoopAlone() {
        var z = Zone(name: "T", sampleRate: 44_100, channels: [[Float](repeating: 0.5, count: 44_100)])
        z.loop = SampleLoop(start: 1000, end: 43_000)
        let before = z
        XCTAssertFalse(z.fadeOut(ms: 50)); XCTAssertEqual(z, before)
        XCTAssertTrue(z.fadeOut(ms: 20)); XCTAssertEqual(z.channels[0].last, 0); XCTAssertEqual(z.channels[0][42_999], 0.5)
        z.loop = nil
        XCTAssertTrue(z.fadeOut(ms: 50))
    }
}
