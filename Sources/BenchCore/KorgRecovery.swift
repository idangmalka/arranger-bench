import Foundation

/// Finds the decoder's two numbers from the codes alone.
///
/// The keyboard takes them from the sound itself: the order-2 prediction filter of the whole recording, with its poles pulled in
/// when they lie beyond 0.9. So the right pair is one that comes out again when the recording decoded with it is measured.
/// Several pairs can do that. Digital silence in the recording settles it: there the codes follow from the numbers alone.
struct KorgRecovery {
    typealias Pair = KorgKeyMap.Coefficients
    typealias Lanes = SIMD8<Double>
    struct Cancelled: Error {}

    // MARK: The curve

    static let logBase = log(256.0)
    /// The curve that turns a code into a step, in 16-bit units.
    static func curve(_ s: Double) -> Double { let v = (pow(256, abs(s) / 128) - 1) / 255 * 32768; return s < 0 ? -v : v }
    static func inverse(_ r: Double) -> Double { let s = 128 * log1p(abs(r) * 255 / 32768) / logBase; return r < 0 ? -s : s }
    /// The same for eight at once, 128 · log256(1 + 255·|r|/32768). The logarithm comes from the bits of the number and a short series.
    @inline(__always) static func place(_ r: Lanes) -> Lanes {
        typealias Bits = SIMD8<UInt64>
        let bits = unsafeBitCast(1 + unsafeBitCast(unsafeBitCast(r, to: Bits.self) & 0x7FFF_FFFF_FFFF_FFFF, to: Lanes.self) * (255.0 / 32768), to: Bits.self)
        // Between 0.71 and 1.41, so that small values keep all their digits.
        let shift = (bits &+ 0x0009_5F61_9980_C433) &>> 52, m = unsafeBitCast(bits &- (shift &<< 52) &+ 0x3FF0_0000_0000_0000, to: Lanes.self)
        let power = unsafeBitCast(shift | 0x4330_0000_0000_0000, to: Lanes.self) - (4_503_599_627_370_496 + 1023), w = (m - 1) / (m + 1), v = w * w
        // 2/ln 2 · (w + w³/3 + w⁵/5 + …)
        let series = w * (2.885390081777927 + v * (0.9617966939259757 + v * (0.5770780163555854 + v * (0.4121985831111324 + v * (0.3205988979753252 + v * 0.26230818925253883)))))
        return unsafeBitCast(unsafeBitCast(16 * (power + series), to: Bits.self) | unsafeBitCast(r, to: Bits.self) & 0x8000_0000_0000_0000, to: Lanes.self)
    }
    private static func signed(_ k: Int) -> Double { Double(k > 127 ? k - 256 : k) }

    /// What the keyboard adds for each code. Whole numbers.
    static let steps: [Double] = (0..<256).map { rint(curve(signed($0))) }
    /// What was there on average before the encoder rounded, and the size of a step. The encoder shapes its rounding noise, so a
    /// code stands half a step too high, with a triangular spread of one step to each side.
    static let middle: (value: [Double], width: [Double]) = {
        var value: [Double] = [], width: [Double] = []
        for k in 0..<256 {
            var m = 0.0, v = 0.0, all = 0.0
            for i in -99..<100 {
                let w = 1 - Double(abs(i)) / 100, x = curve(signed(k) - 0.5 + Double(i) / 100)
                all += w; m += w * x; v += w * x * x
            }
            m /= all
            value.append(m); width.append(sqrt(6 * (v / all - m * m)))
        }
        return (value, width)
    }()

    // MARK: The keyboard's rule

    enum Kind: Int { case plain, realPoles, complexPoles }
    /// From the measured filter to the numbers the keyboard uses. Real poles beyond 0.9 both become one double pole.
    static func limited(_ l: Pair) -> (pair: Pair, kind: Kind) {
        let d = l.c0 * l.c0 / 4 + l.c1, radius: Double, direction: Double
        if d >= 0 {
            let s = sqrt(d), p = l.c0 / 2 + (l.c0 >= 0 ? s : -s)
            radius = abs(p); direction = p < 0 ? -1 : 1
        } else { radius = sqrt(-l.c1); direction = l.c0 / 2 / radius }
        if radius <= 0.9 { return (l, .plain) }
        let r = (radius + 0.9) / 2
        return (Pair(c0: 2 * r * direction, c1: -r * r), d >= 0 ? .realPoles : .complexPoles)
    }
    static func filter(_ r0: Double, _ r1: Double, _ r2: Double) -> Pair {
        let d = r0 * r0 - r1 * r1 + 1e-9
        return Pair(c0: r1 * (r0 - r2) / d, c1: (r0 * r2 - r1 * r1) / d)
    }

    // MARK: Measuring

    let codes: UnsafeBufferPointer<UInt8>, isCancelled: () -> Bool
    /// What the rounding noise adds to the sums. It depends on the codes only.
    private let noise0: Double, noise1: Double, sums: KorgSums
    /// The shortest stretch that can count as silence, and whether there is any with codes small enough.
    private static let window = 96
    private let hasQuiet: Bool

    init(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool = { false }) {
        self.codes = codes; self.isCancelled = isCancelled
        var a = 0.0, b = 0.0, before = 0.0
        Self.middle.width.withUnsafeBufferPointer { w in for c in codes { let q = w[Int(c)]; a += q * q; b += q * before; before = q } }
        noise0 = a / 6; noise1 = b / 12
        var run = 0, longest = 0
        for c in codes { run = c <= 6 || c >= 250 ? run + 1 : 0; longest = max(longest, run) }
        hasQuiet = longest >= Self.window
        sums = KorgSums(codes, fed: Self.steps, out: Self.middle.value)
    }

    /// The filter that is measured in the recording decoded with each pair.
    func measure(_ pairs: [Pair]) throws -> [Pair] {
        var out: [Pair] = []
        out.reserveCapacity(pairs.count)
        for from in stride(from: 0, to: pairs.count, by: 8) {
            if isCancelled() { throw Cancelled() }
            var a = Lanes.zero, b = Lanes.zero
            let n = min(8, pairs.count - from)
            for k in 0..<n { a[k] = pairs[from + k].c0; b[k] = pairs[from + k].c1 }
            let r = sums(a, b)
            for k in 0..<n { out.append(Self.filter(r.0[k] - noise0, r.1[k] + noise1, r.2[k])) }
        }
        return out
    }

    /// How strongly the recording holds on to a pair. Near 0, a pair that is slightly off comes out just as well as it went in, so
    /// the rounding noise decides where the answer lies, or whether the right one shows up at all.
    func hold(_ c: Pair) throws -> Double {
        let h = 1e-4, m = try measure([c, Pair(c0: c.c0 + h, c1: c.c1), Pair(c0: c.c0, c1: c.c1 + h)])
        return abs(((m[1].c0 - m[0].c0) / h - 1) * ((m[2].c1 - m[0].c1) / h - 1) - (m[2].c0 - m[0].c0) / h * (m[1].c1 - m[0].c1) / h)
    }

    /// The largest value anywhere in the decoder, and how far the sound sits off centre.
    func level(_ c: Pair) -> (peak: Double, offset: Double) {
        var y1 = 0.0, y2 = 0.0, peak = 0.0, sum = 0.0, power = 0.0
        let t = Self.steps, z = Self.middle.value
        t.withUnsafeBufferPointer { t in z.withUnsafeBufferPointer { z in
            for k in codes {
                let p = c.c0 * y1 + c.c1 * y2, x = p + z[Int(k)]
                peak = max(peak, max(abs(x), abs(p))); sum += x; power += x * x
                y2 = y1; y1 = p + t[Int(k)]
            }
        } }
        let n = Double(max(codes.count, 1))
        return (peak, abs(sum / n) / sqrt(power / n + 1e-9))
    }

    // MARK: Every pair that comes out again

    struct Fit { var pair: Pair, kind: Kind, peak = 0.0, offset = 0.0 }

    func fits() throws -> [Fit] {
        var found: [Fit] = []
        func add(_ p: Pair, _ kind: Kind) {
            guard found.count < 64, !found.contains(where: { hypot($0.pair.c0 - p.c0, $0.pair.c1 - p.c1) < 2e-5 }) else { return }
            let l = level(p)
            found.append(Fit(pair: p, kind: kind, peak: l.peak, offset: l.offset))
        }
        for p in try doublePoles() { add(p, .realPoles) }
        for f in try newton() { add(f.pair, f.kind) }
        return found
    }

    /// Real poles leave one unknown, a double pole between 0.9 and 0.95.
    private func doublePoles() throws -> [Pair] {
        func double(_ a: Double) -> Pair { Pair(c0: 2 * a, c1: -a * a) }
        func miss(_ a: Double, _ m: Pair) -> Double {
            let d = m.c0 * m.c0 / 4 + m.c1
            return (d >= 0 ? m.c0 / 2 + sqrt(d) : sqrt(abs(m.c1))) - (2 * a - 0.9)
        }
        func misses(_ a: [Double]) throws -> [Double] { zip(a, try measure(a.map(double))).map(miss) }
        let grid = (0...20).map { 0.9 + 0.05 * Double($0) / 20 }, f = try misses(grid)
        var out: [Pair] = []
        for j in 1...20 where (f[j] < 0) != (f[j - 1] < 0) {
            // Halving, three steps with every pass over the codes.
            var low = grid[j - 1], high = grid[j], rounds = 0
            while rounds < 30, high - low > 1e-8 {
                let at = (0...8).map { low + (high - low) * Double($0) / 8 }, g = try misses(Array(at[1..<8]))
                var a = 0, b = 8
                while b - a > 1, rounds < 30, at[b] - at[a] > 1e-8 {
                    let m = (a + b) / 2
                    if (g[m - 1] < 0) == (f[j - 1] < 0) { a = m } else { b = m }
                    rounds += 1
                }
                (low, high) = (at[a], at[b])
            }
            let m = (low + high) / 2, e = try measure([double(m)])[0]
            if abs(miss(m, e)) < 1e-4, e.c0 * e.c0 / 4 + e.c1 >= 0 { out.append(double(m)) }
        }
        return out
    }

    /// Newton's method from many starts, all of them side by side.
    private func newton() throws -> [(pair: Pair, kind: Kind)] {
        struct Walk { var at: Pair, limited: Bool, running = true, arrived = false }
        var walks: [Walk] = []
        for k2 in [-0.75, -0.45, -0.15, 0.3] { for r1 in [-0.6, 0, 0.3, 0.6, 0.8, 0.92, 0.97] { walks.append(Walk(at: Pair(c0: r1 * (1 - k2), c1: k2), limited: false)) } }
        for angle in [0.02, 0.05, 0.1, 0.2, 0.5, 1.2] { walks.append(Walk(at: Pair(c0: 2 * 0.95 * cos(angle), c1: -0.95 * 0.95), limited: true)) }
        func allowed(_ a: Double, _ b: Double, _ limited: Bool) -> Bool {
            let d = a * a / 4 + b, r = d >= 0 ? abs(a / 2) + sqrt(d) : sqrt(-b)
            return limited ? d < 0 && r > 0.89 && r < 0.99999 : r < 0.93
        }
        let h = 1e-6
        for _ in 0..<30 {
            let on = walks.indices.filter { walks[$0].running }
            if on.isEmpty { break }
            let m = try measure(on.flatMap { i -> [Pair] in
                let w = walks[i], all = [w.at, Pair(c0: w.at.c0 + h, c1: w.at.c1), Pair(c0: w.at.c0, c1: w.at.c1 + h)]
                return w.limited ? all.map { Self.limited($0).pair } : all
            })
            for (j, i) in on.enumerated() {
                let (a, b) = (walks[i].at.c0, walks[i].at.c1), e = m[3 * j], u = m[3 * j + 1], v = m[3 * j + 2]
                let f0 = e.c0 - a, f1 = e.c1 - b
                walks[i].running = false
                if hypot(f0, f1) < 1e-9 { walks[i].arrived = true; continue }
                let p = (u.c0 - a - h - f0) / h, q = (v.c0 - a - f0) / h, r = (u.c1 - b - f1) / h, s = (v.c1 - b - h - f1) / h, det = p * s - q * r
                // Also ends a walk that has left the range of numbers.
                guard abs(det) >= 1e-14 else { continue }
                let da = -(s * f0 - q * f1) / det, db = -(p * f1 - r * f0) / det, far = hypot(da, db)
                var step = far > 0.3 ? 0.3 / far : 1
                while step > 1e-3, !allowed(a + step * da, b + step * db, walks[i].limited) { step /= 2 }
                guard step > 1e-3 else { continue }
                walks[i].at = Pair(c0: a + step * da, c1: b + step * db); walks[i].running = true
            }
        }
        return walks.compactMap { w in
            guard w.arrived else { return nil }
            let l = Self.limited(w.at)
            if w.limited { return l.kind == .complexPoles ? (l.pair, l.kind) : nil }
            return l.kind == .plain || hypot(l.pair.c0 - w.at.c0, l.pair.c1 - w.at.c1) < 1e-3 ? (w.at, l.kind) : nil
        }
    }

    // MARK: The proof by silence

    /// While the source is exactly zero, what the encoder carries over from one code to the next stays inside one unit. This is the
    /// range it would need with a given pair. The samples before the window settle the filter.
    private func range(_ at: Int, _ length: Int, _ a: Lanes, _ b: Lanes) -> Lanes {
        var y1 = Lanes.zero, y2 = y1, sum = y1, low = y1, high = y1
        Self.steps.withUnsafeBufferPointer { t in
            for i in max(0, at - 800)..<at { let y = b * y2 + t[Int(codes[i])] + a * y1; y2 = y1; y1 = y }
            for i in at..<(at + length) {
                let p = b * y2 + a * y1
                sum += 0.5 - Double(Int8(bitPattern: codes[i])) - Self.place(p)
                low.replace(with: sum, where: sum .< low); high.replace(with: sum, where: sum .> high)
                y2 = y1; y1 = p + t[Int(codes[i])]
            }
        }
        return high - low
    }
    private func range(_ at: Int, _ length: Int, _ a: Double, _ b: Double) -> Double { range(at, length, Lanes(repeating: a), Lanes(repeating: b))[0] }

    private static func golden(_ centre: Double, _ reach: Double, _ f: (Double) throws -> Double) rethrows -> (at: Double, value: Double) {
        let g = 0.6180339887
        var low = centre - reach, high = centre + reach, x = high - g * (high - low), y = low + g * (high - low), fx = try f(x), fy = try f(y)
        for _ in 0..<22 {
            if fx < fy { high = y; y = x; fy = fx; x = high - g * (high - low); fx = try f(x) } else { low = x; x = y; fx = fy; y = low + g * (high - low); fy = try f(y) }
        }
        return fx < fy ? (x, fx) : (y, fy)
    }
    /// The same with eight places in every pass.
    private static func narrow(_ centre: Double, _ reach: Double, _ f: (Lanes) -> Lanes) -> (at: Double, value: Double) {
        var low = centre - reach, high = centre + reach, best = (at: centre, value: Double.infinity)
        for _ in 0..<9 {
            let step = (high - low) / 9, x = low + step * Lanes(1, 2, 3, 4, 5, 6, 7, 8), y = f(x)
            var k = 0
            for i in 1..<8 where y[i] < y[k] { k = i }
            if y[k] < best.value { best = (x[k], y[k]) }
            low = x[k] - step; high = x[k] + step
        }
        return best
    }

    /// Looks for a stretch of digital silence that only fits near `c`. Returns its length, 0 for none, and the pair made exact by it.
    /// A short stretch fixes the sum of the two numbers, but hardly each of them. `isFixed` tells whether it does both.
    func prove(_ c: Pair) throws -> (length: Int, pair: Pair, isFixed: Bool) {
        let n = codes.count, window = Self.window
        guard hasQuiet else { return (0, c, false) }
        var sums = [Double](repeating: 0, count: n + 1), y1 = 0.0, y2 = 0.0
        for i in 0..<n { let p = c.c0 * y1 + c.c1 * y2; sums[i + 1] = p; y2 = y1; y1 = p + Self.steps[Int(codes[i])] }
        for i in stride(from: 1, through: n, by: 8) {
            var p = Lanes.zero
            for k in 0..<min(8, n + 1 - i) { p[k] = sums[i + k] }
            p = 0.5 - Self.place(p)
            for k in 0..<min(8, n + 1 - i) { sums[i + k] = p[k] }
        }
        for i in 0..<n { sums[i + 1] += sums[i] - Double(Int8(bitPattern: codes[i])) }
        var best = 1e9, at = -1, run = 0
        for s in 0..<n {
            run = abs(Int(Int8(bitPattern: codes[s]))) <= 6 ? run + 1 : 0
            guard run >= window, s % 8 == 0 else { continue }
            let from = s - window + 1
            var low = sums[from], high = low, busy = 0
            for j in from...(s + 1) { low = min(low, sums[j]); high = max(high, sums[j]); if j <= s, codes[j] != 0 { busy += 1 } }
            if busy >= 8, high - low < best { best = high - low; at = from }
        }
        guard at >= 0, best <= 1.4 else { return (0, c, false) }

        // Of all pairs that fit the stretch, the one nearest to `c`. The sum of the two numbers is known far better than each of them.
        let total = c.c0 + c.c1
        var pair = c, proved = 0, length = window, isFixed = false
        while true {
            let start = at, count = length
            func cost(_ a: Double, _ s: Lanes) -> Lanes {
                let r = range(start, count, Lanes(repeating: a), s - a) - (1 + 2e-5), u = (a - c.c0) / 0.01, v = (s - total) / 0.002
                return r.replacing(with: 0, where: r .< 0) * 1e3 + 1e-3 * (u * u + v * v)
            }
            let middle = pair.c0 + pair.c1
            func inner(_ a: Double) throws -> (at: Double, value: Double) {
                if isCancelled() { throw Cancelled() }
                return Self.narrow(middle, 0.004) { cost(a, $0) }
            }
            let a = try Self.golden(pair.c0, 0.012) { try inner($0).value }.at, s = try inner(a).at
            guard range(at, length, a, s - a) <= 1.0002 else { break }
            pair = Pair(c0: a, c1: s - a); proved = length
            // The first window is the best of thousands, so it can fit by chance, and even twice its length was seen to.
            isFixed = length >= 4 * window && [-0.01, 0.01].allSatisfy { range(at, length, a + $0, s - a - $0) > 1.0002 }
            if length >= 6144 { break }
            // Grow to the right, or to the left at the end of the recording.
            if at + 2 * length > n { at -= 2 * length - (n - at); if at < 0 { break } }
            length *= 2
        }
        return (proved, pair, isFixed)
    }

    // MARK: The whole search

    enum Confidence: Int {
        case nearest, several, single
        /// Digital silence fits, but not long enough to rule out chance, or every other pair with the same sum.
        case silence
        case proved
    }
    struct Outcome { var pair: Pair, confidence: Confidence, others: [Pair] }

    func search() throws -> Outcome {
        let all = try fits()
        var good = all.filter { f in
            if f.peak > 33300 { return false }
            return f.kind == .complexPoles ? f.pair.c0 >= 2 * sqrt(-f.pair.c1) * cos(0.35) : f.pair.c0 >= -0.9
        }
        var proof = (length: 0, pair: Pair(c0: 0, c1: 0), isFixed: false)
        for f in good { let p = try prove(f.pair); if p.length > 0, (p.isFixed ? 1 : 0, p.length) > (proof.isFixed ? 1 : 0, proof.length) { proof = p } }
        if proof.isFixed { return Outcome(pair: proof.pair, confidence: .proved, others: []) }
        if proof.length > 0 { return Outcome(pair: proof.pair, confidence: .silence, others: good.map(\.pair)) }
        if !good.isEmpty {
            // A wrong pair often puts the sound off centre. Among those that do not, the loudest is right most often.
            let least = good.map(\.offset).min()!, limit = least + 0.0025 + least * 0.5
            good.sort { ($0.offset < limit ? 0 : 1, -$0.peak) < ($1.offset < limit ? 0 : 1, -$1.peak) }
            return Outcome(pair: good[0].pair, confidence: good.count == 1 ? .single : .several, others: good.dropFirst().map(\.pair))
        }
        return Outcome(pair: try nearest(), confidence: .nearest, others: all.filter { $0.peak < 40000 }.sorted { $0.peak < $1.peak }.map(\.pair))
    }

    /// In short clips, noise can push an answer just out of existence. This takes the point that misses by least.
    private func nearest() throws -> Pair {
        var best = 1e9, at = Pair(c0: 0, c1: 0)
        /// Moves to the best of the points, or to the first that is better and says which it was.
        func improve(_ points: [Pair], first: Bool) throws -> Int? {
            let used = points.map { Self.limited($0).pair }, m = try measure(used)
            for (i, p) in points.enumerated() {
                let d = p.c0 * p.c0 / 4 + p.c1
                if first, (d >= 0 ? abs(p.c0 / 2) + sqrt(d) : sqrt(-p.c1)) > 0.995 { continue }
                let x = m[i].c0 - p.c0, y = m[i].c1 - p.c1, s = x + y
                var miss = x * x + y * y + 25 * s * s
                // The peak can only add to it, so it is not always needed.
                guard miss < best else { continue }
                let peak = level(used[i]).peak
                if peak > 33300 { miss += 1e-3 * pow(peak / 33300 - 1, 2) + 1e-5 }
                if miss < best { best = miss; at = p; if first { return i } }
            }
            return nil
        }
        var grid: [Pair] = [], k2 = -0.75
        while k2 < 0.35 {
            var r1 = -0.3
            while r1 < 0.98 { grid.append(Pair(c0: r1 * (1 - k2), c1: k2)); r1 += 0.08 }
            k2 += 0.1
        }
        _ = try improve(grid, first: false)
        let directions = [(1.0, -1.0), (-1, 1), (1, 0), (-1, 0), (0, 1), (0, -1)]
        var step = 0.05
        while step > 1e-5 {
            for _ in 0..<3 {
                var k = 0
                while k < 6, let i = try improve(directions[k...].map { Pair(c0: at.c0 + step * $0.0, c1: at.c1 + step * $0.1) }, first: true) { k += i + 1 }
            }
            step *= 0.6
        }
        return Self.limited(at).pair
    }
}
