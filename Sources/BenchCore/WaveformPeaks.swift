import Accelerate

/// The lowest and highest value of every block of a recording, at several block sizes, so that drawing costs the same
/// at every zoom and never skips a peak.
public struct WaveformPeaks: Sendable {
    public static let base = 64
    /// Level k has blocks of `base` * 4^k frames.
    private var low: [[Float]] = [], high: [[Float]] = []
    public let frames: Int

    public init(_ x: [Float]) {
        frames = x.count
        var lo = [Float](), hi = [Float]()
        lo.reserveCapacity(x.count / Self.base + 1); hi.reserveCapacity(x.count / Self.base + 1)
        x.withUnsafeBufferPointer { p in
            for a in stride(from: 0, to: x.count, by: Self.base) {
                let s = UnsafeBufferPointer(rebasing: p[a..<min(a + Self.base, x.count)])
                lo.append(vDSP.minimum(s)); hi.append(vDSP.maximum(s))
            }
        }
        while !lo.isEmpty {
            low.append(lo); high.append(hi)
            if lo.count <= 4 { break }
            lo = stride(from: 0, to: lo.count, by: 4).map { i in lo[i..<min(i + 4, lo.count)].min()! }
            hi = stride(from: 0, to: hi.count, by: 4).map { i in hi[i..<min(i + 4, hi.count)].max()! }
        }
    }

    /// The range of values in the frames, read from `x` itself where blocks do not fit. Exact.
    public func range(_ r: Range<Int>, of x: [Float]) -> (low: Float, high: Float) {
        let r = r.clamped(to: 0..<frames)
        guard !r.isEmpty, x.count == frames else { return (0, 0) }
        var lo = x[r.lowerBound], hi = lo, i = r.lowerBound
        while i < r.upperBound {
            if i % Self.base != 0 || i + Self.base > r.upperBound {
                let end = min(r.upperBound, (i / Self.base + 1) * Self.base)
                while i < end { lo = min(lo, x[i]); hi = max(hi, x[i]); i += 1 }
                continue
            }
            var k = 0, block = Self.base
            while k + 1 < low.count, i % (block * 4) == 0, i + block * 4 <= r.upperBound { k += 1; block *= 4 }
            lo = min(lo, low[k][i / block]); hi = max(hi, high[k][i / block]); i += block
        }
        return (lo, hi)
    }
}
