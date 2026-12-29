import XCTest
@testable import BenchCore

/// Rendered in memory. Nothing here reaches a sound device.
@MainActor final class AuditionerTests: XCTestCase {
    private func tone(_ hz: Double, _ s: Double = 1, rate: Int = 48000, level: Float = 0.5, stereo: Bool = false) -> Zone {
        let x = (0..<Int(s * Double(rate))).map { Float(sin(Double($0) * 2 * .pi * hz / Double(rate))) * level }
        return Zone(name: "Tone", sampleRate: rate, channels: stereo ? [x, x.map { -$0 }] : [x])
    }
    private func step(_ x: ArraySlice<Float>) -> Float { zip(x, x.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
    private func crossings(_ x: ArraySlice<Float>) -> Int { zip(x, x.dropFirst()).reduce(0) { $0 + ($1.0 < 0 && $1.1 >= 0 ? 1 : 0) } }

    func testPlaysTheRecordingAsItIs() throws {
        let a = Auditioner(silent: true), z = tone(300, 0.2, stereo: true)
        a.play(z)
        let out = try a.output.render(12_000)
        XCTAssertEqual(a.playing, z.id)
        // The mixer may start a little late, but it must not change anything.
        let at = out[0].firstIndex { $0 != 0 }! - 1
        for c in 0..<2 { for i in 0..<9600 { XCTAssertEqual(out[c][at + i], z.channels[c][i], accuracy: 1e-4) } }
        XCTAssertEqual(out[0][(at + 9601)...].map(abs).max()!, 0)
    }
    func testAChangeAndAStopFadeInFiveMilliseconds() throws {
        let a = Auditioner(silent: true), first = tone(200), second = tone(310, 0.3)
        a.play(first); let start = try a.output.render(9_700)
        a.play(second); let both = try a.output.render(4_800)
        a.stop(); let end = try a.output.render(4_800)
        XCTAssertNil(a.playing); XCTAssertNil(a.position)
        let all = (start[0] + both[0] + end[0])[...], slope = Float(2 * Double.pi * (200 + 310) / 48000 * 0.5)
        // A cut would show as a step of up to 0.5.
        XCTAssertLessThan(step(all), slope * 1.3)
        XCTAssertEqual(end[0].suffix(4_000).map(abs).max()!, 0, "silent soon after Stop")
        XCTAssertGreaterThan(end[0].prefix(240).map(abs).max()!, 0.05, "but not at once")
    }
    func testAStartInTheMiddleFadesIn() throws {
        let a = Auditioner(silent: true), z = tone(200)
        a.play(z, from: 48000 / 200 / 4)
        let out = try a.output.render(4_800)
        XCTAssertLessThan(step(out[0][...]), 0.04)
    }
    func testLoopsWithoutASeamAndCanBeSwitchedOff() throws {
        var z = tone(200, 0.5); z.loop = SampleLoop(start: 4_800, end: 14_400)
        let a = Auditioner(silent: true)
        a.play(z, looping: true)
        let out = try a.output.render(96_000)
        XCTAssertLessThan(step(out[0][...]), 0.02); XCTAssertEqual(crossings(out[0][...]), 400, accuracy: 2)
        XCTAssertNotNil(a.position)
        a.setLooping(false)
        XCTAssertEqual(try a.output.render(48_000)[0].suffix(10_000).map(abs).max()!, 0)
        // A loop that is there is not used unless asked for.
        a.play(z); XCTAssertEqual(try a.output.render(48_000)[0].suffix(20_000).map(abs).max()!, 0)
    }
    func testEveryRateKeepsItsPitch() throws {
        let a = Auditioner(silent: true)
        for rate in [44_100, 22_050, 44_032, 96_000, 48_000] {
            a.play(tone(500, 1, rate: rate))
            XCTAssertEqual(crossings(try a.output.render(28_800)[0].suffix(24_000)), 250, accuracy: 1, "\(rate)")
        }
    }
    func testChangingTheRateLeavesTheFadeAlone() throws {
        let a = Auditioner(silent: true)
        for i in 0..<12 {
            a.play(tone(100, 1, rate: i % 2 == 0 ? 44_100 : 32_000))
            XCTAssertLessThan(step(try a.output.render(3_000)[0][...]), 0.03)
        }
    }
    func testOnlyTheLastOfManyIsHeard() throws {
        let a = Auditioner(silent: true)
        for i in 0..<200 { a.play(tone(1000 + Double(i), 0.1)) }
        let last = tone(100); a.play(last)
        let out = try a.output.render(48_000)
        XCTAssertEqual(a.playing, last.id); XCTAssertEqual(crossings(out[0].suffix(24_000)), 50, accuracy: 1)
    }
    /// A fixed time is too short on a Mac that is busy enough.
    private func until(_ ok: () -> Bool) async throws { let end = Date() + 30; while !ok(), Date() < end { try await Task.sleep(for: .milliseconds(10)) }; XCTAssertTrue(ok()) }
    func testLetsTheDeviceRestAfterAWhile() async throws {
        let a = Auditioner(silent: true, rest: 0.1), z = tone(200, 2)
        a.play(z); _ = try a.output.render(960)
        try await Task.sleep(for: .milliseconds(300)); XCTAssertTrue(a.output.engine.isRunning, "not while something plays")
        // A new start within the pause keeps it going.
        a.stop(); a.play(z); _ = try a.output.render(960)
        try await Task.sleep(for: .milliseconds(300)); XCTAssertTrue(a.output.engine.isRunning)
        a.stop(); try await until { !a.output.engine.isRunning }
        a.play(z); XCTAssertGreaterThan(try a.output.render(4_800)[0].map(abs).max()!, 0.4)
        a.play(tone(300, 0.05)); _ = try a.output.render(9_600)
        try await until { a.playing == nil && !a.output.engine.isRunning } // Also after the end.
    }
    func testSaysWhenItHasEnded() async throws {
        let a = Auditioner(silent: true)
        a.play(tone(300, 0.05)); _ = try a.output.render(9_600)
        try await until { a.playing == nil }
        // A recording with wild values stays within full scale.
        a.play(tone(300, 0.2, level: 7))
        XCTAssertLessThanOrEqual(try a.output.render(9_600)[0].map(abs).max()!, 1.001)
        a.play(Zone(name: "Empty", sampleRate: 48000, channels: [[]])); XCTAssertNil(a.playing)
    }
}
