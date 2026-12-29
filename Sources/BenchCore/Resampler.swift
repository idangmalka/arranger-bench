import Accelerate
import Foundation

/// Changes the sample rate with one windowed-sinc filter. Flat to 0.45 of the lower rate, and 120 dB down from 0.515 of it.
struct Resampler {
    /// Output frames per input frame.
    let ratio: Double
    /// Frames of input used on each side of a point.
    let reach: Int
    /// The filter at `phases` places between two input frames, one row after another.
    private let table: [Float], phases: Int

    /// Working out the filter takes longer than converting a drum hit, so the last few are kept.
    static func shared(ratio: Double) -> Resampler {
        lock.withLock {
            if let r = kept.first(where: { $0.ratio == ratio }) { return r }
            let r = Resampler(ratio: ratio)
            kept = [r] + kept.prefix(7)
            return r
        }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [Resampler] = []

    init(ratio: Double) {
        self.ratio = ratio
        let cut = 0.484 * min(1, ratio), beta = 12.27
        let reach = Int((64 / (2 * cut)).rounded(.up))
        // Between two rows the filter is a straight line, which is 120 dB accurate at this spacing.
        let phases = max(64, Int((1024 * min(1, ratio)).rounded(.up)))
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > sum * 1e-17 { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let top = bessel(beta)
        var table = [Float](repeating: 0, count: (phases + 1) * 2 * reach)
        // The second half mirrors the first.
        for j in 0...phases / 2 {
            let row = (0..<2 * reach).map { k -> Double in
                let t = Double(k - reach + 1) - Double(j) / Double(phases), u = t / Double(reach), a = 2 * Double.pi * cut * t
                return abs(u) >= 1 ? 0 : (a == 0 ? 1 : sin(a) / a) * bessel(beta * (1 - u * u).squareRoot()) / top
            }
            let sum = row.reduce(0, +)
            for (k, v) in row.enumerated() { table[j * 2 * reach + k] = Float(v / sum); table[(phases - j + 1) * 2 * reach - 1 - k] = Float(v / sum) }
        }
        self.reach = reach; self.phases = phases; self.table = table
    }

    /// The output frames `range`, hearing silence before and after `x`.
    func callAsFunction(_ x: [Float], _ range: Range<Int>) -> [Float] {
        guard !range.isEmpty else { return [] }
        let n = 2 * reach, padded = [Float](repeating: 0, count: reach) + x + [Float](repeating: 0, count: 2 * reach + 1)
        let block = 16_384, blocks = (range.count + block - 1) / block
        return [Float](unsafeUninitializedCapacity: range.count) { out, filled in
            out.initialize(repeating: 0)
            let out = UncheckedBuffer(p: out.baseAddress!)
            padded.withUnsafeBufferPointer { p in
                table.withUnsafeBufferPointer { t in
                    let p = UncheckedBuffer(p: UnsafeMutablePointer(mutating: p.baseAddress!)), t = UncheckedBuffer(p: UnsafeMutablePointer(mutating: t.baseAddress!))
                    DispatchQueue.concurrentPerform(iterations: blocks) { b in
                        withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { row in
                            for i in b * block..<min(range.count, (b + 1) * block) {
                                let at = Double(range.lowerBound + i) / ratio, whole = at.rounded(.down), place = (at - whole) * Double(phases)
                                // From here on `x` has ended.
                                guard whole < Double(x.count + reach) else { continue }
                                let j = min(phases - 1, Int(place)), source = p.p + Int(whole) + 1, a = t.p + j * n
                                var mix = Float(place - Double(j))
                                if mix < 1e-6 { vDSP_dotpr(source, 1, a, 1, out.p + i, vDSP_Length(n)); continue }
                                vDSP_vintb(a, 1, a + n, 1, &mix, row.baseAddress!, 1, vDSP_Length(n))
                                vDSP_dotpr(source, 1, row.baseAddress!, 1, out.p + i, vDSP_Length(n))
                            }
                        }
                    }
                }
            }
            filled = range.count
        }
    }
}
/// Blocks write to separate parts, so sharing the pointer is safe.
private struct UncheckedBuffer: @unchecked Sendable { let p: UnsafeMutablePointer<Float> }
