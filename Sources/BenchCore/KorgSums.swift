import Accelerate
import Foundation

/// The sums of x·x, x·x1 and x·x2 of a recording decoded with any pair of numbers, without decoding it again each time.
///
/// The decoder is a filter, and what a filter does to such sums follows from the sums of its input over many distances. Those
/// are taken once. After that a pair costs a few hundred steps, however long the recording is, and the result is the same.
struct KorgSums {
    typealias Lanes = SIMD8<Double>
    /// The farthest distance looked at. Poles up to `most` have died away by then.
    private static let far = 1024, most = 0.965, size = 4096
    private static let setup = vDSP_create_fftsetupD(12, FFTRadix(kFFTRadix2))!

    private let codes: UnsafeBufferPointer<UInt8>, fed: [Double], out: [Double]
    /// Eight columns for every distance: three for what is fed back, three for what comes out, and the end of the recording. Empty for short recordings.
    private var table: [Double] = [], ends = (0.0, 0.0), own = (0.0, 0.0, 0.0)

    /// `fed` is what each code adds to the value that is fed back, `out` what it adds to the one that comes out.
    init(_ codes: UnsafeBufferPointer<UInt8>, fed: [Double], out: [Double]) {
        self.codes = codes; self.fed = fed; self.out = out
        let n = codes.count, far = Self.far, gap = zip(fed, out).map { $0 - $1 }
        guard n >= 1000 else { return }
        // Both kinds of sums over every distance, by blocks and in the frequency domain.
        let size = Self.size, half = size / 2, step = size - far - 2
        var all = [[Double]](repeating: [Double](repeating: 0, count: half), count: 4)
        func transform(_ x: [Double]) -> ([Double], [Double]) {
            var re = [Double](repeating: 0, count: half), im = re
            re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
                for i in 0..<half { re[i] = x[2 * i]; im[i] = x[2 * i + 1] }
                var z = DSPDoubleSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                vDSP_fft_zripD(Self.setup, &z, 1, 12, FFTDirection(FFT_FORWARD))
            } }
            return (re, im)
        }
        /// Adds a · conjugate of b.
        func gather(_ to: Int, _ a: ([Double], [Double]), _ b: ([Double], [Double])) {
            all[to][0] += a.0[0] * b.0[0]; all[to + 1][0] += a.1[0] * b.1[0]
            for i in 1..<half { all[to][i] += a.0[i] * b.0[i] + a.1[i] * b.1[i]; all[to + 1][i] += a.1[i] * b.0[i] - a.0[i] * b.1[i] }
        }
        var long = [Double](repeating: 0, count: size), block = long, off = long
        for from in stride(from: 0, to: n, by: step) {
            // The block and, for the other factor, what lies up to `far` + 2 before it.
            for i in 0..<size {
                let at = from + i - far - 2, k = at >= 0 && at < n ? Int(codes[at]) : -1, inside = i >= far + 2 && k >= 0
                long[i] = k < 0 ? 0 : fed[k]; block[i] = inside ? fed[k] : 0; off[i] = inside ? gap[k] : 0
            }
            let l = transform(long)
            gather(0, transform(block), l); gather(2, transform(off), l)
        }
        func back(_ at: Int) -> [Double] {
            var x = [Double](repeating: 0, count: far + 3), re = all[at], im = all[at + 1]
            re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
                var z = DSPDoubleSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                vDSP_fft_zripD(Self.setup, &z, 1, 12, FFTDirection(FFT_INVERSE))
                for i in x.indices { x[i] = (i % 2 == 0 ? re[i / 2] : im[i / 2]) / Double(4 * size) }
            } }
            return x
        }
        let tt = back(0), gt = back(2)
        func code(_ back: Int) -> Int? { back <= n ? Int(codes[n - back]) : nil }
        /// gap · fed, with fed `d` later.
        func ahead(_ d: Int) -> Double { var s = 0.0; for i in d..<n { s += gap[Int(codes[i - d])] * fed[Int(codes[i])] }; return s }
        let g = [ahead(2), ahead(1)] + gt
        for i in 0..<n { let v = gap[Int(codes[i])]; own.0 += v * v; if i > 0 { own.1 += v * gap[Int(codes[i - 1])] }; if i > 1 { own.2 += v * gap[Int(codes[i - 2])] } }
        ends = (code(1).map { gap[$0] } ?? 0, code(2).map { gap[$0] } ?? 0)
        table.reserveCapacity(8 * far)
        for j in 0..<far {
            // g[j + 2] is the sum at distance j.
            table += [j == 0 ? tt[0] : 2 * tt[j], j == 0 ? tt[1] : tt[j - 1] + tt[j + 1], j == 0 ? tt[2] : tt[abs(j - 2)] + tt[j + 2],
                      2 * g[j + 2], g[j + 1] + g[j + 3], g[j] + g[j + 4], code(j + 1).map { fed[$0] } ?? 0, code(j + 2).map { fed[$0] } ?? 0]
        }
    }

    /// s + a·b, in one instruction where every Mac has it.
    @inline(__always) private static func plus(_ s: Lanes, _ a: Lanes, _ b: Lanes) -> Lanes {
        #if arch(arm64)
        s.addingProduct(a, b)
        #else
        s + a * b
        #endif
    }

    /// For eight pairs at once.
    func callAsFunction(_ a: Lanes, _ b: Lanes) -> (Lanes, Lanes, Lanes) {
        var slowest = 0.0
        for k in 0..<8 { let d = a[k] * a[k] + 4 * b[k]; slowest = max(slowest, d < 0 ? sqrt(-b[k]) : (abs(a[k]) + sqrt(d)) / 2) }
        guard !table.isEmpty, slowest <= Self.most else { return direct(a, b) }
        let count = min(Self.far, Int(-36 / log(max(slowest, 1e-9))) + 4), one = Lanes(repeating: 1)
        // How the filter answers a single push, and how that answer resembles itself.
        var h = one, h1 = Lanes.zero
        var e = (one - b) / ((one + b) * ((one - b) * (one - b) - a * a)), e1 = e * a / (one - b)
        var r0 = Lanes.zero, r1 = Lanes.zero, r2 = Lanes.zero, w0 = Lanes.zero, w1 = Lanes.zero, w2 = Lanes.zero, u = Lanes.zero, v = Lanes.zero
        table.withUnsafeBufferPointer { t in
            var p = t.baseAddress!
            for _ in 0..<count {
                r0 = Self.plus(r0, e, Lanes(repeating: p[0])); r1 = Self.plus(r1, e, Lanes(repeating: p[1])); r2 = Self.plus(r2, e, Lanes(repeating: p[2]))
                w0 = Self.plus(w0, h, Lanes(repeating: p[3])); w1 = Self.plus(w1, h, Lanes(repeating: p[4])); w2 = Self.plus(w2, h, Lanes(repeating: p[5]))
                u = Self.plus(u, h, Lanes(repeating: p[6])); v = Self.plus(v, h, Lanes(repeating: p[7]))
                // `e` stands one step ahead of `h`.
                let next = Self.plus(a * h, b, h1), after = Self.plus(b * e, a, e1)
                h1 = h; h = next; (e, e1) = (e1, after)
                p += 8
            }
        }
        // That counts the ringing after the end too, which follows from the last two values.
        let y = Self.plus(a * u, b, v), z = Self.plus(a * y, b, u), uv = u * v, c = a * u * u + b * uv
        let p0 = (a * (one + b) * c / (one - b) + a * b * uv + b * b * (u * u + v * v)) / (one - b * b - a * a * (one + b) / (one - b)), p1 = (a * p0 + c) / (one - b), p2 = a * (p1 + uv) + b * (p0 + u * u + v * v)
        return (r0 - w0 + own.0 - p0, r1 - w1 + own.1 - p1 + y * ends.0, r2 - w2 + own.2 - p2 + y * ends.1 + z * ends.0)
    }

    /// The same by decoding from end to end.
    func direct(_ a: Lanes, _ b: Lanes) -> (Lanes, Lanes, Lanes) {
        fed.withUnsafeBufferPointer { t in out.withUnsafeBufferPointer { z in
            // Written with the output alone: what is fed back differs from it by a value that only depends on the code. That leaves
            // little to wait for from one code to the next, and all of it fits in the registers.
            var x1 = Lanes.zero, x2 = Lanes.zero, r0 = Lanes.zero, r1 = Lanes.zero, r2 = Lanes.zero, d1 = 0.0, d2 = 0.0
            for c in codes {
                let o = z[Int(c)], x = Self.plus(Self.plus(Self.plus(Self.plus(Lanes(repeating: o), a, Lanes(repeating: d1)), b, Lanes(repeating: d2)), b, x2), a, x1)
                r0 = Self.plus(r0, x, x); r1 = Self.plus(r1, x, x1); r2 = Self.plus(r2, x, x2)
                x2 = x1; x1 = x; d2 = d1; d1 = t[Int(c)] - o
            }
            return (r0, r1, r2)
        } }
    }
}
