import AVFoundation
import XCTest
@testable import BenchCore

/// Sound quality, measured without a sound device.
final class AudioTests: XCTestCase {
    private func sine(_ hz: Double, _ rate: Int, _ n: Int, _ level: Double = 0.5) -> [Float] {
        (0..<n).map { Float(level * sin(2 * .pi * hz * Double($0) / Double(rate))) }
    }
    private func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }
    /// Level of one frequency, and the level of everything else.
    private func fit(_ x: ArraySlice<Float>, _ hz: Double, _ rate: Double) -> (level: Double, rest: Double) {
        var ss = 0.0, cc = 0.0, sc = 0.0, ys = 0.0, yc = 0.0, yy = 0.0
        for (i, v) in x.enumerated() {
            let p = 2 * Double.pi * hz * Double(i) / rate, s = sin(p), c = cos(p), y = Double(v)
            ss += s * s; cc += c * c; sc += s * c; ys += y * s; yc += y * c; yy += y * y
        }
        let det = ss * cc - sc * sc, a = (ys * cc - yc * sc) / det, b = (yc * ss - ys * sc) / det
        return ((a * a + b * b).squareRoot(), (max(0, yy - a * ys - b * yc) / Double(x.count)).squareRoot())
    }

    /// Plays through the app's own player into memory. Each step presses or releases keys, then renders `frames`.
    private func play(_ ms: Multisample, _ steps: [(on: [Int], off: [Int], frames: Int)]) throws -> [Float] {
        let p = SamplePlayer(), format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        defer { p.cleanUp() }
        try p.engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 64)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64)!
        var out: [Float] = []
        for s in steps {
            for k in s.off { p.off(k) }
            for k in s.on {
                let ready = expectation(description: "note \(k)")
                p.on(k, velocity: 127, in: ms) { e in XCTAssertNil(e); ready.fulfill() }
                wait(for: [ready], timeout: 20)
            }
            if s.on.isEmpty { Thread.sleep(forTimeInterval: 0.1) }
            for _ in 0..<s.frames / 64 {
                XCTAssertEqual(try p.engine.renderOffline(64, to: buf), .success)
                out += UnsafeBufferPointer(start: buf.floatChannelData![0], count: 64)
            }
        }
        p.engine.stop()
        return out
    }
    private func looped(_ hz: Double, level: Double = 0.5) -> (Zone, Double) {
        let n = 100, length = Int((Double(n) * 44_100 / hz).rounded()), exact = Double(n) * 44_100 / Double(length)
        var z = Zone(name: "T", sampleRate: 44_100, channels: [sine(exact, 44_100, length + 2000, level)])
        z.root = 69; z.loop = SampleLoop(start: 1000, end: 1000 + length)
        return (z, exact)
    }

    func testConvertedLoopsMeetExactly() throws {
        for (from, to) in [(96_000, 48_000), (88_200, 44_100), (192_000, 48_000), (8_000, 22_050)] {
            for tail in [0, 3000] {
                let n = Int((301 * Double(from) / 3000).rounded()), hz = 301 * Double(from) / Double(n)
                var z = Zone(name: "T", sampleRate: from, channels: [sine(hz, from, 5000 + n) + [Float](repeating: 0, count: tail)])
                z.loop = SampleLoop(start: 5000, end: 5000 + n)
                let r = try z.resampled(to: to), l = try XCTUnwrap(r.validLoop), x = r.channels[0]
                let played = Array(x[..<l.end]) + x[l.start..<l.end]
                let cycles = (Double(l.length) * hz / Double(to)).rounded()
                let tuned = cycles * Double(to) / Double(l.length)
                XCTAssertLessThan(abs(1200 * log2(tuned / hz)), 1, "\(from) to \(to): out of tune")
                let seam = fit(played[(l.end - 600)..<(l.end + 600)], tuned, Double(to))
                XCTAssertLessThan(20 * log10(seam.rest / 0.354), -80, "\(from) to \(to), tail \(tail): click at the loop")
            }
        }
    }

    func testBlendingUnrelatedSoundsKeepsTheLevel() {
        var state: UInt64 = 1
        let noise = (0..<200_000).map { _ -> Float in state = state &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: state) >> 40) / 8_388_608 * 0.3 }
        for (name, x) in [("noise", noise), ("tone", sine(441, 44_100, 200_000))] {
            var z = Zone(name: name, sampleRate: 44_100, channels: [x])
            z.loop = SampleLoop(start: 50_000, end: 150_000)
            XCTAssertTrue(z.crossfadeLoop(ms: 100))
            let middle = 146_800..<148_800
            XCTAssertEqual(20 * log10(rms(z.channels[0][middle]) / rms(x[middle])), 0, accuracy: 0.6, name)
        }
        var z = Zone(name: "T", sampleRate: 44_100, channels: [noise])
        z.loop = SampleLoop(start: 0, end: 1000)
        XCTAssertFalse(z.crossfadeLoop())
    }

    func testChordsDoNotClip() throws {
        var (z, _) = looped(440)
        z.normalize(); z.channels.append(z.channels[0])
        let x = try play(Multisample(name: "T", zones: [z]), [([48, 60, 64, 67, 72], [], 48_000)])
        XCTAssertLessThanOrEqual(x.filter { abs($0) > 1.001 }.count, 0)
        XCTAssertGreaterThan(rms(x[24_000...]), 0.2)
    }

    func testFixedPitchIsHeardOnEveryKey() throws {
        var (z, hz) = looped(440)
        z.fixedPitch = true; z.low = 36; z.high = 96
        for key in [40, 69, 90] {
            let x = try play(Multisample(name: "T", zones: [z]), [([key], [], 24_000)])
            XCTAssertGreaterThan(fit(x[8000..<24_000], hz, 48_000).level, 0.15, "key \(key)")
        }
        // The exported file still says it the standard way, with one zone.
        let back = try SoundFont.read(try SoundFont.write(Multisample(name: "T", zones: [z])))[0].zones
        XCTAssertEqual(back.count, 1); XCTAssertTrue(back[0].fixedPitch)
    }

    func testReleasingABassNoteDoesNotClick() throws {
        let (z, hz) = looped(55)
        let x = try play(Multisample(name: "T", zones: [z]), [([69], [], 24_000), ([], [69], 9600)])
        // What is left above 1 kHz in the 20 ms after the release, against the note itself.
        let near = (0..<2400).map { x[23_000 + $0] * Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / 2400)) }, hiss = stride(from: 1000.0, to: 8000, by: 100).map { fit(near[...], $0, 48_000).level }.max()!
        let click = 20 * log10(hiss / fit(x[12_000..<20_000], hz, 48_000).level)
        XCTAssertLessThan(click, -75)
        XCTAssertLessThan(rms(x[31_000...]), 0.0005)
    }

    func testRatesWithOneLostBitAreRepaired() {
        for r in [0x20AC44, 0x2000AC44, 0x2AC44, 0x800AC44, 0x2C44] { XCTAssertEqual(KorgPCM.repairedRate(r), 44_100) }
        for r in [44_100, 48_000, 44_032, 47_872, 44_036, 44_115, 22_050, 32_000, 31_250, 37_500, 23_816, 33_004, 96_000, 192_000, 11_025] { XCTAssertEqual(KorgPCM.repairedRate(r), r) }
    }
}
