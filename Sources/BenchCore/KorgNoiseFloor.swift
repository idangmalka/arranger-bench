import Accelerate
import Foundation

/// Rules out numbers with which a recording would hold less noise than its codes must have put there.
///
/// Rounding to a code adds noise, and how much at each pitch follows from the codes alone: the steps are known, and the encoder's
/// carry gives the noise its colour. A decoded recording is the original plus that noise, so nowhere can it lie below it. Wrong
/// numbers bend the sound's balance, and where the original has little of its own they often push it under that floor.
struct KorgNoiseFloor {
    private static let size = 256, half = 128, setup = vDSP_create_fftsetupD(8, FFTRadix(kFFTRadix2))!
    private static let window = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / Double(size)) }
    private static let turn = (0..<half).map { cos(2 * .pi * Double($0) / Double(size)) }
    /// The bands, narrow where little numbers make a big difference.
    private static let edges = [1, 3, 5, 8] + stride(from: 12, through: 16, by: 4) + stride(from: 24, through: 128, by: 8)
    /// The size of the step at each code, in 16-bit units.
    private static let steps = (0..<256).map { k -> Double in (abs(KorgRecovery.curve(Double(k > 127 ? k - 256 : k) - 0.5)) + 32768 / 255) * KorgRecovery.logBase / 128 }
    /// From here on, in standard deviations, a pair is ruled out. The right one came to 2.7 at most in 1,254 real recordings, and past 4 once in 10,000 made-up ones.
    static let limit = 4.0

    private let codes: UnsafeBufferPointer<UInt8>, blocks: [(at: Int, power: Double, next: Double)?]

    init(_ codes: UnsafeBufferPointer<UInt8>) {
        self.codes = codes
        // A few minutes say no more than their first half million frames do.
        let count = min(codes.count, 1 << 19)
        blocks = stride(from: 0, through: count - Self.size, by: Self.half).map { at in
            var power = 0.0, next = 0.0, before = 0.0, top = 0
            for i in 0..<Self.size {
                let c = codes[at + i], s = Self.steps[Int(c)] * Self.window[i]
                power += s * s; next += s * before; before = s; top = max(top, abs(Int(Int8(bitPattern: c))))
            }
            // Next to silence the rounding falls into a pattern, which is no noise.
            return top <= 4 ? nil : (at, power / 6, next / 6)
        }
    }

    /// How far below the floor a pair puts the recording, in standard deviations.
    func depth(_ c: KorgKeyMap.Coefficients) -> Double {
        guard blocks.count > 2 else { return 0 }
        let bands = Self.edges.count - 1, fed = KorgRecovery.steps, out = KorgRecovery.middle.value, end = Self.half * (blocks.count + 1)
        var y = [Double](repeating: 0, count: end), y1 = 0.0, y2 = 0.0, ratio = [Double](repeating: -1, count: blocks.count * bands)
        for i in 0..<end { let k = Int(codes[i]), p = c.c1 * y2 + c.c0 * y1; y[i] = p + out[k]; y2 = y1; y1 = p + fed[k] }
        var re = [Double](repeating: 0, count: Self.half), im = re
        re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
            var z = DSPDoubleSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
            for (n, b) in blocks.enumerated() {
                guard let b else { continue }
                for i in 0..<Self.half { re[i] = y[b.at + 2 * i] * Self.window[2 * i]; im[i] = y[b.at + 2 * i + 1] * Self.window[2 * i + 1] }
                vDSP_fft_zripD(Self.setup, &z, 1, 8, FFTDirection(FFT_FORWARD))
                for j in 0..<bands {
                    var sum = 0.0
                    // The transform doubles everything, so the power is four times too high.
                    for f in Self.edges[j]..<Self.edges[j + 1] { sum += (re[f] * re[f] + im[f] * im[f]) / (4 * (b.power - Self.turn[f] * b.next)) }
                    ratio[n * bands + j] = sum / Double(Self.edges[j + 1] - Self.edges[j])
                }
            }
        } }
        // Blocks are picked by the ones beside them that share no frame with them, so chance does not pick low values.
        var worst = 0.0, sum = 0.0, all = 0.0
        func deep(_ sum: Double, _ n: Double) -> Double { n > 0 ? (1 - sum / n) * sqrt(n / 2) : 0 }
        for j in 0..<bands {
            let width = Double(Self.edges[j + 1] - Self.edges[j])
            var s = 0.0, n = 0.0
            for b in blocks.indices where ratio[b * bands + j] >= 0 {
                let beside = [b - 2, b + 2].filter(blocks.indices.contains).map { ratio[$0 * bands + j] }.filter { $0 >= 0 }
                if !beside.isEmpty, beside.reduce(0, +) < 0.9 * Double(beside.count) { s += ratio[b * bands + j] * width; n += width }
            }
            worst = max(worst, deep(s, n)); sum += s; all += n
        }
        return max(worst, deep(sum, all))
    }
}
