import Accelerate
import XCTest
@testable import BenchCore

/// Made-up sounds, and a stand-in for the keyboard's encoder. Nothing here comes from a recording.
enum FakeKorg {
    typealias Pair = KorgKeyMap.Coefficients
    struct Random {
        var s: UInt64
        init(_ seed: Int) { s = 88_172_645_463_325_252 &+ UInt64(seed) &* 7_919_000_003; for _ in 0..<50 { _ = next() } }
        /// 0..<1
        mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s >> 11) / 9_007_199_254_740_992 }
    }
    enum Signal: CaseIterable { case sine, saw, square, fm, noise }

    static func curve(_ code: Int) -> Double { (code < 0 ? -1 : 1) * ((pow(256, Double(abs(code)) / 128) - 1) / 255 * 32768).rounded() }

    /// The rule the keyboard follows, written out again on its own.
    static func numbers(_ x: [Double]) -> Pair {
        var r = [0.0, 0, 0]
        for i in x.indices { for lag in 0...min(2, i) { r[lag] += x[i] * x[i - lag] } }
        let d = r[0] * r[0] - r[1] * r[1] + 1e-9, a = r[1] * (r[0] - r[2]) / d, b = (r[0] * r[2] - r[1] * r[1]) / d, inside = a * a / 4 + b
        let radius = inside < 0 ? (-b).squareRoot() : abs(a) / 2 + inside.squareRoot()
        guard radius > 0.9 else { return Pair(c0: a, c1: b) }
        let short = (radius + 0.9) / 2
        return Pair(c0: inside < 0 ? a * short / radius : a < 0 ? -2 * short : 2 * short, c1: -short * short)
    }
    static func encode(_ x: [Double], _ c: Pair) -> [UInt8] {
        var y1 = 0.0, y2 = 0.0, carry = 0.0
        return x.map { v in
            let p = c.c0 * y1 + c.c1 * y2, r = v - p, place = 128 * log(1 + 255 * abs(r) / 32768) / log(256), w = (r < 0 ? -place : place) + carry
            let code = min(max(Int(w.rounded(.toNearestOrEven)), -128), 127)
            carry = w - Double(code) + 0.5; y2 = y1; y1 = p + curve(code)
            return UInt8(truncatingIfNeeded: code)
        }
    }
    static func encode(_ x: [Double]) -> [UInt8] { encode(x, numbers(x)) }

    /// A decaying burst of dull noise and a tone. With `silence`, the last tenth is digital zero.
    static func burst(_ g: inout Random, frames: Int? = nil, silence: Bool) -> [Double] {
        let n = frames ?? 6000 + Int(g.next() * 40000), dull = 0.1 + 0.8 * g.next(), f = 0.004 + 0.08 * g.next()
        var low = 0.0
        return level((0..<n).map { i in
            low += dull * (g.next() - 0.5 - low)
            return silence && Double(i) > Double(n) * 0.9 ? 0 : exp(-6 * Double(i) / Double(n)) * (low * 2 + 0.4 * sin(Double(i) * f * 2 * .pi))
        }, 20000)
    }
    static func signal(_ kind: Signal, _ g: inout Random, frames: Int? = nil) -> [Double] {
        let n = frames ?? 4000 + Int(g.next() * 46000), f = 40 * pow(60, g.next()) / 44100, fall = g.next() < 0.5 ? 0 : (1 + 6 * g.next()) / Double(n)
        let dull = pow(10, -2 * g.next()), hiss = pow(10, -1 - 3 * g.next()), loud = 32000 * pow(10, -g.next() * g.next() * 1.2)
        var phase = 0.0, low = 0.0
        return level((0..<n).map { i in
            let e = exp(-fall * Double(i)), w = 2 * g.next() - 1
            phase += f; phase -= phase.rounded(.down)
            let z: Double
            switch kind {
            case .sine: z = sin(2 * .pi * phase)
            case .saw: z = 2 * phase - 1
            case .square: z = phase < 0.5 ? 1 : -1
            case .fm: z = sin(2 * .pi * phase + 3 * e * sin(6 * .pi * Double(i) * f))
            case .noise: z = w
            }
            low += dull * (z * e + hiss * w - low)
            return low
        }, loud)
    }
    /// A dying note with up to twelve overtones and some breath. Bass-heavy, and at any level.
    static func note(_ g: inout Random, frames: Int? = nil, peak: Double) -> [Double] {
        let n = frames ?? 5000 + Int(g.next() * 25000), f = 30 * pow(100, g.next()) / 44100, tones = 1 + Int(g.next() * 12), fall = (2 + 8 * g.next()) / Double(n)
        let breath = pow(10, -3 * g.next()), dark = 0.5 + 2 * g.next(), start = (0..<tones).map { _ in g.next() * 2 * .pi }, dull = 0.02 + 0.9 * g.next()
        var low = 0.0
        return level((0..<n).map { i in
            low += dull * (2 * g.next() - 1 - low)
            var v = breath * low
            for k in 1...tones where f * Double(k) < 0.45 { v += sin(2 * .pi * f * Double(k) * Double(i) + start[k - 1]) / pow(Double(k), dark) }
            return v * exp(-fall * Double(i))
        }, peak)
    }
    /// Sounds of other kinds than the search was made with. The plucked ones are the hardest: hardly anything but their start counts.
    enum Other: CaseIterable { case plucked, filteredHit, bandLimited, fadeIn, bell, clipped, organ, voice }
    static func other(_ kind: Other, _ g: inout Random, frames: Int? = nil) -> [Double] {
        let n = frames ?? Int(2100 * pow(14, g.next())), all = Double(n), f = 40 * pow(50, g.next()) / 44100, loud = 32000 * pow(10, -1.5 * pow(g.next(), 2))
        func hiss() -> Double { g.next() + g.next() + g.next() - 1.5 }
        func turn(_ i: Int, _ times: Double) -> Double { 2 * .pi * f * times * Double(i) }
        /// A filter that lets the lows through, or only what is around `f`.
        func filtered(_ x: [Double], _ f: Double, _ q: Double, around: Bool = false) -> [Double] {
            let w = 2 * .pi * min(f, 0.49), al = sin(w) / (2 * q), a0 = 1 + al, a1 = -2 * cos(w) / a0, a2 = (1 - al) / a0, b0 = around ? al / a0 : (1 - cos(w)) / 2 / a0, b1 = around ? 0 : 2 * b0, b2 = around ? -b0 : b0
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            return x.map { v in let y = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = v; y2 = y1; y1 = y; return y }
        }
        var x: [Double]
        switch kind {
        case .plucked:
            // A string: noise that goes round and loses its highs.
            let damp = 0.97 + 0.029 * g.next()
            var line = (0..<max(4, Int(1 / f))).map { _ in hiss() }, at = 0
            x = (0..<n).map { _ in let v = line[at], next = (at + 1) % line.count; line[at] = damp * 0.5 * (v + line[next]); at = next; return v }
        case .filteredHit:
            let fall = (3 + 12 * g.next()) / all
            x = filtered((0..<n).map { hiss() * exp(-fall * Double($0)) }, 0.01 + 0.4 * g.next() * g.next(), 0.7 + 6 * g.next(), around: g.next() < 0.5)
        case .bandLimited:
            let tones = (0..<2 + Int(g.next() * 20)).map { k in (times: Double(k + 1), start: g.next() * 2 * .pi, loud: 1 / pow(Double(k + 1), 0.4 + 1.6 * g.next())) }, fall = 6 * g.next() / all, top = 0.05 + 0.3 * g.next()
            x = (0..<n).map { i in 1e-3 * hiss() + tones.reduce(0) { $0 + (f * $1.times < 0.45 ? $1.loud * sin(turn(i, $1.times) + $1.start) * exp(-fall * Double(i) * (0.8 + 0.2 * $1.times)) : 0) } }
            x = filtered(filtered(x, top, 0.54), top, 1.3)
        case .fadeIn:
            x = filtered((0..<n).map { hiss() * Double($0) / all }, 2 * f, 3 + 20 * g.next(), around: g.next() < 0.7).map { $0 + 5e-4 * hiss() }
        case .bell:
            let tones = (0..<3 + Int(g.next() * 8)).map { _ in (times: 1 + 9 * g.next(), start: g.next() * 2 * .pi, fall: (1 + 9 * g.next()) / all, loud: g.next()) }
            x = (0..<n).map { i in tones.reduce(0) { $0 + (f * $1.times < 0.45 ? $1.loud * sin(turn(i, $1.times) + $1.start) * exp(-$1.fall * Double(i)) : 0) } }
        case .clipped: x = (0..<n).map { max(-1, min(1, 3 * sin(turn($0, 1)) + 1.5 * sin(turn($0, 1.5)))) + 2e-3 * hiss() }
        case .organ:
            let pipes = [0.5, 1, 1.5, 2, 3, 4, 5, 6, 8].map { (times: $0, loud: pow(g.next(), 2)) }
            x = (0..<n).map { i in 1e-3 * hiss() + pipes.reduce(0) { $0 + (f * $1.times < 0.45 ? $1.loud * sin(turn(i, $1.times)) : 0) } }
        case .voice:
            var phase = 0.0
            let pulses = (0..<n).map { i -> Double in phase += f * (1 + 0.01 * sin(Double(i) * 8e-4)); if phase >= 1 { phase -= 1; return 1 }; return 3e-3 * hiss() }
            x = [Double](repeating: 0, count: n)
            for (hz, q) in [(500.0, 8.0), (1500, 12), (2600, 15)] { for (i, v) in filtered(pulses, hz * (0.7 + 0.6 * g.next()) / 44100, q, around: true).enumerated() { x[i] += v } }
        }
        return level(x, loud)
    }
    static func level(_ x: [Double], _ peak: Double) -> [Double] { let m = x.map(abs).max() ?? 1; return x.map { ($0 / m * peak).rounded() } }
    static func floats(_ x: [Double]) -> [Float] { x.map { Float($0 / 32768) } }

    /// How well a decode matches the source, in dB. A constant change of level does not count.
    static func quality(_ x: [Double], _ y: [Float]) -> Double {
        var xy = 0.0, xx = 0.0, yy = 0.0
        for (a, b) in zip(x, y) { let b = Double(b) * 32768; xy += a * b; xx += a * a; yy += b * b }
        return -10 * log10(1 - xy * xy / (xx * yy + 1e-9) + 1e-12)
    }
}

final class KorgRecoveryTests: XCTestCase {
    private typealias Pair = KorgKeyMap.Coefficients
    private func recover(_ codes: [UInt8]) -> KorgCompression.Solution? { codes.withUnsafeBufferPointer { KorgCompression.recover($0) } }
    private func decode(_ codes: [UInt8], _ c: Pair) -> [Float] { codes.withUnsafeBufferPointer { KorgCompression.decode($0, c) } }

    func testTheTables() {
        XCTAssertEqual(KorgRecovery.steps[0...4], [0, 6, 12, 18, 24]); XCTAssertEqual(KorgRecovery.steps[255], -6)
        XCTAssertEqual(KorgRecovery.steps[64], 1928); XCTAssertEqual(KorgRecovery.steps[127], 31373); XCTAssertEqual(KorgRecovery.steps[128], -32768)
        for s in -128...127 {
            XCTAssertEqual(KorgRecovery.steps[s & 255], FakeKorg.curve(s))
            // Straight pieces: the mean over a triangle two steps wide, by many small slices.
            var mean = 0.0, all = 0.0
            for i in -999...999 {
                let at = Double(s) - 0.5 + Double(i) / 1000, w = 1 - Double(abs(i)) / 1000
                mean += w * (at < 0 ? -1 : 1) * (pow(256, abs(at) / 128) - 1) / 255 * 32768; all += w
            }
            XCTAssertEqual(KorgRecovery.middle.value[s & 255], mean / all, accuracy: 0.05)
        }
        XCTAssertEqual(KorgRecovery.inverse(KorgRecovery.curve(-77.25)), -77.25, accuracy: 1e-9)
    }

    func testPolesArePulledInFromPointNineOn() {
        func pair(_ r: Double, _ angle: Double) -> Pair { Pair(c0: 2 * r * cos(angle), c1: -r * r) }
        func poles(_ p: Double, _ q: Double) -> Pair { Pair(c0: p + q, c1: -p * q) }
        func check(_ l: Pair, _ want: Pair, _ kind: KorgRecovery.Kind, line: UInt = #line) {
            let r = KorgRecovery.limited(l)
            XCTAssertEqual(r.pair.c0, want.c0, accuracy: 1e-9, line: line); XCTAssertEqual(r.pair.c1, want.c1, accuracy: 1e-9, line: line); XCTAssertEqual(r.kind, kind, line: line)
        }
        for angle in [0.3, 2.5] {
            check(pair(0.899, angle), pair(0.899, angle), .plain)
            check(pair(0.902, angle), pair(0.901, angle), .complexPoles)
            check(pair(0.98, angle), pair(0.94, angle), .complexPoles)
        }
        for sign in [1.0, -1] {
            check(poles(sign * 0.899, 0.2), poles(sign * 0.899, 0.2), .plain)
            // Both real poles are replaced, whatever the smaller one was.
            check(poles(sign * 0.902, 0.2), poles(sign * 0.901, sign * 0.901), .realPoles)
            check(poles(sign * 0.98, -0.5), poles(sign * 0.94, sign * 0.94), .realPoles)
        }
    }

    func testDecodesWithTheNumbersItWasEncodedWith() {
        var g = FakeKorg.Random(1)
        for kind in FakeKorg.Signal.allCases {
            let x = FakeKorg.signal(kind, &g, frames: 5000), c = FakeKorg.numbers(x), codes = FakeKorg.encode(x, c), y = decode(codes, c)
            XCTAssertEqual(y.count, 5000)
            // Without the correction of half a code, it is worse.
            var y1 = 0.0, y2 = 0.0
            let plain = codes.map { k -> Float in let v = c.c0 * y1 + c.c1 * y2 + KorgRecovery.steps[Int(k)]; y2 = y1; y1 = v; return Float(v / 32768) }
            func error(_ y: [Float]) -> Double { zip(x, y).reduce(0) { $0 + pow($1.0 - Double($1.1) * 32768, 2) } }
            XCTAssertGreaterThan(FakeKorg.quality(x, y), 25, "\(kind)"); XCTAssertLessThan(error(y), error(plain) * 0.7, "\(kind)")
        }
    }

    func testOnlyTheOutputIsLimited() {
        // A loud push, then an equal one the other way: the inside goes far past 16 bits and has to come back exactly.
        let c = Pair(c0: 1.8, c1: -0.81), codes: [UInt8] = [127, 127, 127, 127] + (0..<200).map { UInt8($0 % 7) }, y = decode(codes, c)
        XCTAssertEqual(y.max(), 1); XCTAssertEqual(y[3], 1)
        var a = 0.0, b = 0.0, inside: [Double] = []
        for k in codes { let v = c.c0 * a + c.c1 * b; inside.append(v + KorgRecovery.middle.value[Int(k)]); b = a; a = v + KorgRecovery.steps[Int(k)] }
        XCTAssertGreaterThan(inside.max()!, 74_102)
        for (v, w) in zip(inside, y) { XCTAssertEqual(Float(min(v / 32768, 1)), w, accuracy: 1e-6) }
        XCTAssertTrue(decode([UInt8](repeating: 100, count: 5000), Pair(c0: 3, c1: 3)).allSatisfy { abs($0) <= 1 })
        XCTAssertEqual(decode([], c), [])
    }

    func testSilenceHasNoNumbers() {
        XCTAssertNil(recover([])); XCTAssertNil(recover([UInt8](repeating: 0, count: 3000)))
        XCTAssertNil(recover(FakeKorg.encode([Double](repeating: 0, count: 3000), Pair(c0: 0, c1: 0))))
        // Something very quiet is not silence.
        let quiet = FakeKorg.encode((0..<3000).map { (20 * sin(Double($0) * 0.4)).rounded() })
        XCTAssertFalse(quiet.withUnsafeBufferPointer(KorgCompression.isSilent))
        for n in 1...5 { XCTAssertNotNil(recover([90, 200, 14, 60, 33].prefix(n) + [])) }
    }

    func testStopsWhenCancelled() {
        var g = FakeKorg.Random(2), asked = 0
        let codes = FakeKorg.encode(FakeKorg.burst(&g, frames: 4000, silence: false))
        XCTAssertNil(codes.withUnsafeBufferPointer { KorgCompression.recover($0) { asked += 1; return asked > 5 } })
        XCTAssertEqual(asked, 6)
    }

    func testSilenceInARecordingProvesTheNumbers() throws {
        var g = FakeKorg.Random(3)
        let x = FakeKorg.burst(&g, frames: 2400, silence: false) + [Double](repeating: 0, count: 1200), c = FakeKorg.numbers(x), codes = FakeKorg.encode(x, c), s = try XCTUnwrap(recover(codes))
        XCTAssertEqual(s.certainty, .proved); XCTAssertEqual(s.alternatives, [])
        // A short silence fixes the sum of the two very well, and each of them less so.
        XCTAssertEqual(s.coefficients.c0 + s.coefficients.c1, c.c0 + c.c1, accuracy: 1e-3); XCTAssertEqual(s.coefficients.c0, c.c0, accuracy: 0.05)
        XCTAssertGreaterThan(FakeKorg.quality(x, decode(codes, s.coefficients)), 25)
    }

    /// How far to trust the answer for a clip, how good it is and how good the true numbers would be.
    private func judge(_ x: [Double]) throws -> (certainty: KorgCompression.Certainty, got: Double, possible: Double, alternatives: Int) {
        let c = FakeKorg.numbers(x), codes = FakeKorg.encode(x, c), s = try XCTUnwrap(recover(codes))
        return (s.certainty, FakeKorg.quality(x, decode(codes, s.coefficients)), FakeKorg.quality(x, decode(codes, c)), s.alternatives.count)
    }

    func testAShortSilenceIsNoProof() throws {
        // Quiet notes. A few codes in a row look like silence, but fit pairs that are far apart.
        for (seed, frames, zeros) in [(461, 2400, 0), (1225, 2000, 400), (648, 2000, 400), (817, 2000, 400), (179, 4000, 0)] {
            var g = FakeKorg.Random(seed)
            let r = try judge(FakeKorg.note(&g, frames: frames, peak: 300) + [Double](repeating: 0, count: zeros))
            XCTAssertGreaterThan(r.possible, 24)
            if r.got < 20 { XCTAssertEqual(r.certainty, .check, "\(seed)"); XCTAssertGreaterThan(r.alternatives, 0, "\(seed)") }
        }
        // With enough silence it still is one.
        var g = FakeKorg.Random(3)
        let r = try judge(FakeKorg.note(&g, frames: 2400, peak: 300) + [Double](repeating: 0, count: 1500))
        XCTAssertEqual(r.certainty, .proved); XCTAssertGreaterThan(r.got, 20)
    }

    func testALoudWrongAnswerIsNotTrusted() throws {
        // Quiet and medium notes for which both methods find the same wrong answer, three times too loud.
        for seed in [1051, 1275, 1310, 26, 666] {
            var g = FakeKorg.Random(seed)
            let r = try judge(FakeKorg.note(&g, frames: 2400, peak: 3000))
            XCTAssertGreaterThan(r.possible, 40); XCTAssertTrue(r.got > 20 || r.certainty == .check, "\(seed): \(r)")
        }
    }

    func testAnAnswerThatNothingHoldsIsNotTrusted() throws {
        // The right answer is nearly lost in the noise here, and both methods once agreed on a wrong one. The last one is too short.
        for (seed, frames) in [(27, 3000), (656, 4000), (1272, 4000), (4, 1000)] {
            var g = FakeKorg.Random(seed)
            let r = try judge(FakeKorg.burst(&g, frames: frames, silence: false))
            XCTAssertGreaterThan(r.possible, 30); XCTAssertTrue(r.got > 20 || r.certainty == .check, "\(seed): \(r)")
        }
    }

    func testAgreementAloneIsNotTrusted() throws {
        // Clips for which both methods agree on a wrong answer: too few loud frames for a hold against the noise, a rival left standing, a near miss
        // of the first method, or a bass note.
        for (kind, seeds) in [(FakeKorg.Other.plucked, [88, 146, 264]), (.filteredHit, [209, 669, 811]), (.fadeIn, [613, 1185]), (.bell, [286, 780, 2389, 5172]), (.organ, [1434, 2016, 2532, 4458]), (.voice, [16, 250, 771]), (.clipped, [1221])] {
            for seed in seeds {
                var g = FakeKorg.Random(seed)
                let r = try judge(FakeKorg.other(kind, &g, frames: 4000))
                XCTAssertGreaterThan(r.possible, 25); XCTAssertTrue(r.got > 20 || r.certainty == .check, "\(kind) \(seed): \(r)")
            }
        }
    }

    /// Clips that both methods settle together. With the first reading of the same evidence they were all on the list to check.
    func testClearAnswersAreNotAskedAbout() throws {
        for (seed, frames, peak) in [(16, 2600, 10000.0), (201, 2600, 10000), (74, 5000, 3000), (131, 5000, 3000), (172, 5000, 3000)] {
            var g = FakeKorg.Random(seed)
            let r = try judge(FakeKorg.note(&g, frames: frames, peak: peak))
            XCTAssertEqual(r.certainty, .recovered, "\(seed)"); XCTAssertGreaterThan(r.got, 20, "\(seed)")
        }
    }

    func testTheTrees() throws {
        let t = KorgJudge.Table.shared, none = [Double](repeating: 0, count: KorgJudge.Table.signs)
        XCTAssertEqual(t.count, 300)
        // Whatever the signs are, the answer is a number, and the same one every time.
        for x in [none, none.map { _ in -99 }, none.map { _ in 1e9 }, none.map { _ in .nan }] { XCTAssertTrue(t.score(x).isFinite); XCTAssertEqual(t.score(x), t.score(x)) }
        // One tree by hand: a question about the first sign, then only answers.
        var b: [UInt8] = [1, 0, 0, 0, 0x3F] + [UInt8](repeating: 0, count: KorgJudge.Table.signs - 1) + [0, 0] + (1..<31).flatMap { _ in [UInt8(0), 255] }
        for i in 0..<32 { b += i < 16 ? [0xFF, 0x7F] : [0x01, 0x80] }
        let one = KorgJudge.Table(Data(b).base64EncodedString())
        XCTAssertEqual(one.count, 1); XCTAssertEqual(one.score(none), 1); XCTAssertEqual(one.score([0.5] + none.dropFirst()), 1); XCTAssertEqual(one.score([0.6] + none.dropFirst()), -1)
    }

    func testTheOrderOfTheListFollowsTheChance() throws {
        // The best guess stands first, its doubt is what is left of its chance, and what is offered beside it sounds different.
        var seen = 0
        for seed in 0..<12 {
            var g = FakeKorg.Random(seed)
            let codes = FakeKorg.encode(FakeKorg.other(.plucked, &g, frames: 4000)), s = try XCTUnwrap(recover(codes))
            guard s.certainty == .check else { continue }
            seen += 1
            let best = try XCTUnwrap(s.rated.max { $0.share < $1.share })
            XCTAssertEqual(best.pair, s.coefficients); XCTAssertEqual(s.doubt, 1 - best.share, accuracy: 1e-12); XCTAssertLessThanOrEqual(s.alternatives.count, 3)
            for a in s.alternatives { XCTAssertLessThan(codes.withUnsafeBufferPointer { KorgSecondOpinion.likeness($0, s.coefficients, a) }, 25) }
        }
        XCTAssertGreaterThan(seen, 3)
    }

    /// BENCH_DECODER=1 BENCH_BANKS=<folder of PCM banks>, release: the folder's own uncompressed recordings, encoded and searched. The numbers are known, so this
    /// is the rate of wrong sounds that are not on the list. Only the second half of the banks: the trees learned from the first.
    /// Many recordings there have their other side, a copy or a namesake in the first half, so those without are counted by themselves. Only they are new to the trees.
    /// With BENCH_SIGNS=<file> it writes what the trees learn from instead, from the first half and from made-up sounds. See scripts/judge. The 532
    /// compressed recordings with an uncompressed copy that they learned from too are not in it.
    func testAFoldersOwnRecordings() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["BENCH_DECODER"] != nil, let path = env["BENCH_BANKS"] else { throw XCTSkip("Set BENCH_DECODER and BENCH_BANKS, in a release build") }
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let library = try await BankLibrary.index(urls), half = library.banks.count / 2, prints = try await library.fingerprints { _ in }, learning = env["BENCH_SIGNS"]
        var seen = Set<UInt64>()
        let all = library.refs.filter { library[$0].encoding == .pcm16Little && seen.insert(prints[$0]!).inserted && ($0.bank < half) == (learning != nil) }, lock = NSLock()
        func right(_ x: [Double], _ codes: [UInt8], _ c: Pair, _ most: Double, _ room: Double) -> Bool { FakeKorg.quality(x, self.decode(codes, c)) >= min(most, FakeKorg.quality(x, self.decode(codes, FakeKorg.numbers(x))) - room) }
        if let learning {
            // One line for every answer: the clip, its fifth, whether it is right with 2 dB to spare, and the signs.
            var lines: [String] = []
            DispatchQueue.concurrentPerform(iterations: all.count + 12_000) { i in autoreleasepool {
                let x: [Double], fifth: Int
                if i < all.count {
                    guard let sound = try? library.banks[all[i].bank].decode(library[all[i]], coefficients: nil, nil)[0] else { return }
                    x = sound.map { Double($0) * 32768 }; fifth = all[i].bank * 5 / half
                } else {
                    var g = FakeKorg.Random(5_000_000 + i)
                    let k = i % 12, j = i / 12, peak = [300.0, 1000, 3000, 10000, 30000][j % 5]
                    x = k < 8 ? FakeKorg.other(FakeKorg.Other.allCases[k], &g) : k < 10 ? FakeKorg.note(&g, peak: peak) : k == 10 ? FakeKorg.burst(&g, silence: false) : FakeKorg.signal(FakeKorg.Signal.allCases[j % 5], &g)
                    fifth = j % 5
                }
                let codes = FakeKorg.encode(x)
                guard let found = codes.withUnsafeBufferPointer({ p -> [(pair: Pair, signs: [Double], isAgreed: Bool)]? in
                    let r = KorgRecovery(p)
                    guard !KorgCompression.isSilent(p), let first = try? r.search(), first.confidence != .proved else { return nil }
                    return try? KorgJudge(p, r, first, isCancelled: { false }).evidence()
                }) else { return }
                let text = found.map { a in "\(i) \(fifth) \(right(x, codes, a.pair, 22, 1.5) ? 1 : 0) 1 " + a.signs.map { String(format: "%.6g", $0) }.joined(separator: " ") }
                lock.withLock { lines += text }
            } }
            return try (["\(lines.count) \(KorgJudge.Table.signs)"] + lines).joined(separator: "\n").appending("\n").write(toFile: learning, atomically: true, encoding: .utf8)
        }
        // Known to the trees: a name from the first half, whichever side it names, or a start that sounds like one there at any level.
        func stem(_ r: SampleRef) -> String { library[r].name.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: #"[\s(._-]*[lr]\)?$"#, with: "", options: .regularExpression) }
        func start(_ r: SampleRef) -> [Float] {
            guard let x = try? library.banks[r.bank].decode(library[r], coefficients: nil, nil)[0], let top = x.map(abs).max(), top > 0, let at = x.firstIndex(where: { abs($0) > top * 0.1 }) else { return [] }
            let d = (at..<at + 1024).map { $0 + 1 < x.count ? x[$0 + 1] - x[$0] : 0 }, all = sqrt(vDSP.sumOfSquares(d))
            return all > 0 ? vDSP.divide(d, all) : []
        }
        let names = Set(library.refs.filter { $0.bank < half }.map(stem)), learned = library.refs.filter { $0.bank < half && library[$0].encoding == .pcm16Little }
        var starts = [[Float]](repeating: [], count: learned.count), prior = Set<UInt64>()
        DispatchQueue.concurrentPerform(iterations: learned.count) { i in autoreleasepool { let s = start(learned[i]); lock.withLock { starts[i] = s } } }
        for r in library.refs where names.contains(stem(r)) { prior.insert(prints[r]!) }
        let known = starts.filter { !$0.isEmpty }, before = prior
        var sure = 0, wrong = 0, listed = 0, guessed = 0, new = 0, newWrong = 0
        DispatchQueue.concurrentPerform(iterations: all.count) { i in autoreleasepool {
            guard let sound = try? library.banks[all[i].bank].decode(library[all[i]], coefficients: nil, nil)[0] else { return }
            let x = sound.map { Double($0) * 32768 }, codes = FakeKorg.encode(x)
            guard let r = self.recover(codes) else { return }
            let ok = right(x, codes, r.coefficients, 20, 3), own = start(all[i])
            let isNew = r.certainty != .check && !before.contains(prints[all[i]]!) && !own.isEmpty && !known.contains { vDSP.dot($0, own) > 0.95 }
            lock.withLock { if r.certainty == .check { listed += 1; if ok { guessed += 1 } } else { sure += 1; if !ok { wrong += 1 }; if isNew { new += 1; if !ok { newWrong += 1 } } } }
        } }
        print("DECODER the folder's own recordings, second half: \(all.count), sure \(sure) of which wrong \(wrong), to check \(listed) of which right \(guessed). Without a side, copy or namesake in the first half: sure \(new) of which wrong \(newWrong)")
        XCTAssertGreaterThan(sure, 0); XCTAssertLessThanOrEqual(Double(wrong), Double(sure) * 0.002); XCTAssertLessThanOrEqual(Double(newWrong), Double(new) * 0.005)
    }

    func testQuickSumsAreTheSlowOnes() {
        for (seed, frames) in [(3, 400), (4, 1000), (5, 3071), (6, 20_000)] {
            var g = FakeKorg.Random(seed)
            let codes = FakeKorg.encode(FakeKorg.burst(&g, frames: frames, silence: false))
            codes.withUnsafeBufferPointer { p in
                let s = KorgSums(p, fed: KorgRecovery.steps, out: KorgRecovery.middle.value)
                // From no filter at all to poles that hardly die away.
                let a = KorgSums.Lanes(0, 0.4, 1.6, 1.85, -0.7, 1.2, 1.9, -1.8), b = KorgSums.Lanes(0, 0.1, -0.7, -0.88, -0.3, -0.9, -0.92, -0.85), x = s(a, b), y = s.direct(a, b)
                for i in 0..<8 { for (x, y) in [(x.0, y.0), (x.1, y.1), (x.2, y.2)] { XCTAssertEqual(x[i], y[i], accuracy: abs(y[i]) * 1e-9 + 1e-3, "\(frames) frames, \(i)") } }
            }
        }
    }

    func testNoSoundIsQuieterThanItsOwnRounding() {
        var g = FakeKorg.Random(22)
        let x = FakeKorg.note(&g, frames: 6000, peak: 20000), c = FakeKorg.numbers(x), codes = FakeKorg.encode(x, c), wrong = Pair(c0: 1.1115, c1: -0.7739)
        XCTAssertLessThan(FakeKorg.quality(x, decode(codes, wrong)), 15)
        codes.withUnsafeBufferPointer { let f = KorgNoiseFloor($0); XCTAssertLessThan(f.depth(c), 3); XCTAssertGreaterThan(f.depth(wrong), KorgNoiseFloor.limit) }
        for seed in 0..<20 {
            var g = FakeKorg.Random(seed)
            let x = FakeKorg.note(&g, frames: 4000, peak: 20000), c = FakeKorg.numbers(x)
            FakeKorg.encode(x, c).withUnsafeBufferPointer { XCTAssertLessThan(KorgNoiseFloor($0).depth(c), KorgNoiseFloor.limit, "\(seed)") }
        }
    }

    func testFindsTheNumbersFromTheSoundAlone() throws {
        // One clip for each form of the rule.
        for (dull, tone, kind) in [(0.5, 0.05, KorgRecovery.Kind.plain), (0.02, 0.0, .realPoles), (0.5, 0.004, .complexPoles)] {
            var g = FakeKorg.Random(4), low = 0.0
            let x = FakeKorg.level((0..<4000).map { i in low += dull * (g.next() - 0.5 - low); return low * (kind == .complexPoles ? 0.05 : 1) + (tone > 0 ? 0.3 : 0) * sin(Double(i) * tone * 2 * .pi) }, 30000)
            let codes = FakeKorg.encode(x), o = try codes.withUnsafeBufferPointer { try KorgRecovery($0).search() }
            XCTAssertNotEqual(o.confidence, .proved)
            let s = try XCTUnwrap(recover(codes))
            let best = ([s.coefficients] + s.alternatives).map { FakeKorg.quality(x, decode(codes, $0)) }
            XCTAssertGreaterThan(best.max()!, 20, "\(kind)")
            if s.certainty == .recovered { XCTAssertGreaterThan(best[0], 20, "\(kind)") }
            XCTAssertLessThanOrEqual(s.alternatives.count, 3)
        }
    }

    /// What the app says above the list to check: a best guess is right about 6 times in 7, nearly always near its end and half the time at its top.
    /// Asked for like the one below. Of 14,000 clips 8,389 came on the list, and 86% of those were right: 99% of the least doubtful two fifths, 49% of the most doubtful fifth.
    func testWhatABestGuessIsWorth() throws {
        guard ProcessInfo.processInfo.environment["BENCH_DECODER"] != nil else { throw XCTSkip("Set BENCH_DECODER=1, in a release build") }
        let kinds = FakeKorg.Signal.allCases, others = FakeKorg.Other.allCases, lock = NSLock()
        var seen: [(doubt: Double, right: Bool)] = []
        DispatchQueue.concurrentPerform(iterations: 14_000) { i in
            var g = FakeKorg.Random(1_700_000 + (i < 6000 ? i : 94_000 + i))
            let x = i >= 6000 ? FakeKorg.other(others[i % 8], &g) : i % 2 == 0 ? FakeKorg.note(&g, peak: [300.0, 1000, 3000, 10000, 30000][i / 2 % 5]) : i % 4 == 1 ? FakeKorg.burst(&g, silence: false) : FakeKorg.signal(kinds[i / 4 % 5], &g)
            let codes = FakeKorg.encode(x)
            guard let r = self.recover(codes), r.certainty == .check else { return }
            let right = FakeKorg.quality(x, self.decode(codes, r.coefficients)) > min(20, FakeKorg.quality(x, self.decode(codes, FakeKorg.numbers(x))) - 3)
            lock.withLock { seen.append((r.doubt, right)) }
        }
        seen.sort { $0.doubt < $1.doubt }
        func share(_ s: ArraySlice<(doubt: Double, right: Bool)>) -> Double { Double(s.filter(\.right).count) / Double(s.count) }
        let n = seen.count, all = share(seen[...]), low = share(seen[..<(n * 2 / 5)]), high = share(seen[(n * 4 / 5)...])
        print("DECODER best guesses to check: \(n), right \(all), least doubtful \(low), most doubtful \(high)")
        XCTAssertEqual(all, 0.86, accuracy: 0.02); XCTAssertGreaterThan(low, 0.97); XCTAssertEqual(high, 0.49, accuracy: 0.04)
    }

    /// Many clips. Too slow without the optimiser, so only on request: BENCH_DECODER=1 swift test -c release -Xswiftc -enable-testing
    func testManyMadeUpClips() throws {
        guard ProcessInfo.processInfo.environment["BENCH_DECODER"] != nil else { throw XCTSkip("Set BENCH_DECODER=1, in a release build") }
        struct Score { var all = 0, right = 0, sure = 0, sureRight = 0, proved = 0, provedRight = 0, inList = 0 }
        func run(_ name: String, _ count: Int, _ make: @escaping (Int) -> [Double]) -> Score {
            var s = Score()
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let x = make(i), codes = FakeKorg.encode(x)
                guard let r = self.recover(codes) else { return }
                // In the quietest clips even the true numbers do not reach 20 dB.
                let enough = min(20, FakeKorg.quality(x, self.decode(codes, FakeKorg.numbers(x))) - 3)
                let q = ([r.coefficients] + r.alternatives).map { FakeKorg.quality(x, self.decode(codes, $0)) > enough }
                lock.withLock {
                    s.all += 1; if q[0] { s.right += 1 }; if q.contains(true) { s.inList += 1 }
                    if r.certainty >= .recovered { s.sure += 1; if q[0] { s.sureRight += 1 } }
                    if r.certainty == .proved { s.proved += 1; if q[0] { s.provedRight += 1 } }
                }
            }
            print("DECODER", name, "clips \(s.all) right \(s.right) right in list \(s.inList) | recovered or better \(s.sure) right \(s.sureRight) | proved \(s.proved) right \(s.provedRight)")
            return s
        }
        let bursts = run("bursts", 1440) { var g = FakeKorg.Random($0); return FakeKorg.burst(&g, silence: false) }
        XCTAssertGreaterThanOrEqual(bursts.right, 1080); XCTAssertGreaterThanOrEqual(Double(bursts.sureRight), Double(bursts.sure) * 0.98)
        let silent = run("bursts with silence", 360) { var g = FakeKorg.Random(1000 + $0); return FakeKorg.burst(&g, silence: true) }
        XCTAssertGreaterThan(silent.proved, 100); XCTAssertEqual(silent.proved, silent.provedRight)
        let kinds = FakeKorg.Signal.allCases
        var sure = 0, right = 0
        for (j, k) in kinds.enumerated() { let s = run("\(k)", 200) { var g = FakeKorg.Random(5000 + 1000 * j + $0); return FakeKorg.signal(k, &g) }; sure += s.sure; right += s.sureRight }
        print("DECODER signals: recovered or better \(sure), wrong \(sure - right)")
        XCTAssertLessThanOrEqual(Double(sure - right), Double(sure) * 0.01)
        // Dying notes at all levels. The quiet ones are the hard ones.
        for (j, peak) in [300.0, 1000, 3000, 10000, 30000].enumerated() {
            let s = run("notes, peak \(Int(peak))", 1000) { var g = FakeKorg.Random(20_000 + 1000 * j + $0); return FakeKorg.note(&g, peak: peak) }
            XCTAssertLessThanOrEqual(Double(s.sure - s.sureRight), Double(s.sure) * 0.01, "\(peak)"); XCTAssertEqual(s.proved, s.provedRight, "\(peak)")
        }
        // The promise of the list to check: of all that is not on it, no more than 1 in 1,000 is wrong. And most right ones stay off it.
        let mixed = run("everything", 6500) { i in
            var g = FakeKorg.Random(700_000 + i)
            return i % 2 == 0 ? FakeKorg.note(&g, peak: [300.0, 1000, 3000, 10000, 30000][i / 2 % 5]) : i % 4 == 1 ? FakeKorg.burst(&g, silence: false) : FakeKorg.signal(kinds[i / 4 % 5], &g)
        }
        XCTAssertLessThanOrEqual(Double(mixed.sure - mixed.sureRight), Double(mixed.sure) * 0.001); XCTAssertGreaterThan(mixed.sure, 3000)
        // And with sounds of other kinds. None of a kind may be wrong much more often than when this was written.
        let before = [FakeKorg.Other.plucked: 3, .filteredHit: 3, .bandLimited: 3, .fadeIn: 0, .bell: 5, .clipped: 2, .organ: 10, .voice: 0]
        var others = Score()
        for (j, k) in FakeKorg.Other.allCases.enumerated() {
            let s = run("\(k)", 5000) { var g = FakeKorg.Random(300_000 + 10_000 * j + $0); return FakeKorg.other(k, &g) }
            XCTAssertLessThanOrEqual(s.sure - s.sureRight, before[k]!, "\(k)"); others.sure += s.sure; others.sureRight += s.sureRight
        }
        print("DECODER other kinds: recovered or better \(others.sure), wrong \(others.sure - others.sureRight)")
        XCTAssertLessThanOrEqual(Double(others.sure - others.sureRight), Double(others.sure) * 0.001); XCTAssertGreaterThan(others.sure, 12_000)
        let tails = run("quiet notes with silence", 1000) { var g = FakeKorg.Random(30_000 + $0); return FakeKorg.note(&g, peak: $0 % 2 == 0 ? 300 : 1000) + [Double](repeating: 0, count: 2000) }
        XCTAssertGreaterThan(tails.proved, 500); XCTAssertEqual(tails.proved, tails.provedRight)
    }
}
