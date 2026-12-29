import Foundation

/// A second way to find the decoder's numbers, built on other assumptions than `KorgRecovery`: rounding noise that follows this
/// recording's own codes, numbers cut to 1/16384, and a weight for every answer instead of a yes or no. It confirms or doubts the first.
///
/// No numbers from real recordings are in here. Before a recording is heard, all filters count as equally likely.
struct KorgSecondOpinion {
    typealias Pair = KorgKeyMap.Coefficients
    typealias Lanes = SIMD8<Double>
    typealias Cancelled = KorgRecovery.Cancelled

    enum Kind { case plain, complexPoles, realPoles }
    struct Answer {
        var pair: Pair, kind: Kind
        /// How likely this answer is, compared with the others.
        var weight = 0.0
        /// How far the method misses numbers that are known, found by trying it on a copy.
        var bias = (0.0, 0.0)
        /// Uncertainty of the measured numbers: the variances and what they share.
        var spread = (0.0, 0.0, 0.0)
        var peak = 0.0
        /// How many frames carry the sound: all of them for a steady one, a few hundred for a long note that dies away at once.
        var body = 0.0
        /// The likely range: with 1 in 50 the right numbers lie outside.
        var ends: [Pair] = []
    }

    /// The numbers are cut to 1/16384, so the middle of that step is the best guess.
    private static let cut = 0.5 / 16384
    private static let steps = (0..<256).map { KorgRecovery.curve(Double($0 > 127 ? $0 - 256 : $0)) }

    private let codes: UnsafeBufferPointer<UInt8>, isCancelled: () -> Bool
    private let value: [Double], variance: [Double], noise: Double, measured: KorgSums

    init(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool = { false }) {
        self.codes = codes; self.isCancelled = isCancelled
        (value, variance) = Self.tables(codes)
        var sum = 0.0
        for c in codes { sum += variance[Int(c)] }
        noise = sum
        measured = KorgSums(codes, fed: Self.steps, out: value)
    }

    /// What most likely stood where each code is now, and how uncertain that is. Codes that are common next to rare ones pull the guess.
    private static func tables(_ codes: UnsafeBufferPointer<UInt8>) -> ([Double], [Double]) {
        var count = [Double](repeating: 0, count: 256), value = count, variance = count
        for c in codes { count[Int(c ^ 128)] += 1 }
        let k = KorgRecovery.logBase / 128
        for s in -128..<128 {
            var up = 0.5, down = 0.5
            let reach = s < -20 || s > 20 ? 4 : 2
            for j in 1...reach { if s + j < 128 { up += count[s + j + 128] }; if s - j >= -128 { down += count[s - j + 128] } }
            let slope = min(max(log(up / down) / Double(reach + 1), -0.6), 0.6), z = KorgRecovery.curve(Double(s) - 0.5), step = (abs(z) + 32768 / 255) * k
            value[s & 255] = z + step * (slope / 6 + (s > 0 ? k : -k) / 12); variance[s & 255] = step * step / 6
        }
        return (value, variance)
    }

    // MARK: The keyboard's rule, in the form this search needs

    private static func pulled(_ r: Double) -> Double { r > 0.9 ? 0.45 + 0.5 * r : r }
    private static func radius(_ a: Double, _ b: Double) -> (r: Double, complex: Bool) {
        let d = a * a + 4 * b
        return d < 0 ? (sqrt(-b), true) : ((abs(a) + sqrt(d)) / 2, false)
    }
    private static func filter(_ r0: Double, _ r1: Double, _ r2: Double) -> (Double, Double) {
        var d = r0 * r0 - r1 * r1
        if d <= 0 { d = 1e-9 * r0 * r0 + 1e-30 }
        return (r1 * (r0 - r2) / d, (r0 * r2 - r1 * r1) / d)
    }
    private static func limited(_ l: (Double, Double), _ kind: Kind) -> (Double, Double) {
        let p = radius(l.0, l.1)
        if kind == .realPoles { let r = pulled(p.r); return (l.0 < 0 ? -2 * r : 2 * r, -r * r) }
        guard p.complex, p.r > 0.9 else { return l }
        let g = pulled(p.r) / p.r
        return (l.0 * g, l.1 * g * g)
    }
    private static func inside(_ a: Double, _ b: Double) -> Bool { b > -0.905 && b < 0.95 && abs(a) < 0.9513 * (1 - b / 0.905) }
    /// Nil for a pair the keyboard's rule can not give, apart from the double poles.
    private static func kind(_ a: Double, _ b: Double) -> Kind? {
        let p = radius(a, b)
        if p.r > (p.complex ? 0.9507 : 0.9005) { return nil }
        return p.complex && p.r > 0.9 ? .complexPoles : .plain
    }

    // MARK: Measuring

    private func sums(_ a: Lanes, _ b: Lanes) throws -> (Lanes, Lanes, Lanes) {
        if isCancelled() { throw Cancelled() }
        return measured(a, b)
    }
    /// How far each pair is from the one that is measured with it.
    private func miss(_ a: Lanes, _ b: Lanes) throws -> (Lanes, Lanes) {
        let r = try sums(a, b)
        var f = Lanes.zero, g = Lanes.zero
        for k in 0..<8 {
            let l = Self.limited(Self.filter(r.0[k] + noise, r.1[k], r.2[k]), .plain)
            f[k] = l.0 - Self.cut - a[k]; g[k] = l.1 - Self.cut - b[k]
        }
        return (f, g)
    }
    /// The same for a double pole at `r`, which has one unknown only.
    private func poleMiss(_ r: Lanes) throws -> (Lanes, [Bool]) {
        let s = try sums(2 * r - Self.cut, -(r * r) - Self.cut)
        var h = Lanes.zero, complex = [Bool](repeating: false, count: 8)
        for k in 0..<8 {
            let l = Self.filter(s.0[k] + noise, s.1[k], s.2[k]), p = Self.radius(l.0, l.1)
            complex[k] = p.complex
            h[k] = ((l.0 < 0) != (r[k] < 0) ? 0 : p.r) - (2 * abs(r[k]) - 0.9)
        }
        return (h, complex)
    }

    /// The peak of one answer, and how far the noise can have moved its numbers.
    private func examine(_ s: inout Answer) throws {
        if isCancelled() { throw Cancelled() }
        let (a, b) = (s.pair.c0, s.pair.c1)
        var y1 = 0.0, y2 = 0.0, z1 = 0.0, z2 = 0.0, z3 = 0.0, z4 = 0.0, v1 = 0.0, v2 = 0.0, peak = 0.0, fourth = 0.0, r = (0.0, 0.0, 0.0)
        var c00 = 0.0, c01 = 0.0, c02 = 0.0, c11 = 0.0, c12 = 0.0, c22 = 0.0
        Self.steps.withUnsafeBufferPointer { t in value.withUnsafeBufferPointer { value in variance.withUnsafeBufferPointer { variance in
            for q in codes {
                let p = a * y1 + b * y2, z = p + value[Int(q)]
                peak = max(peak, abs(z))
                r.0 += z * z; r.1 += z * z1; r.2 += z * z2; fourth += z * z * z * z
                let w0 = 2 * z2, w1 = z1 + z3, w2 = z + z4, x0 = v2 * w0, x1 = v2 * w1
                c00 += x0 * w0; c01 += x0 * w1; c02 += x0 * w2; c11 += x1 * w1; c12 += x1 * w2; c22 += v2 * w2 * w2
                v2 = v1; v1 = variance[Int(q)]; z4 = z3; z3 = z2; z2 = z1; z1 = z; y2 = y1; y1 = p + t[Int(q)]
            }
        } } }
        s.peak = peak; s.body = r.0 * r.0 / (fourth + 1e-9)
        r.0 += noise
        let h = 1e-7 * r.0, m = Self.limited(Self.filter(r.0, r.1, r.2), s.kind)
        let moved = [Self.filter(r.0 + h, r.1, r.2), Self.filter(r.0, r.1 + h, r.2), Self.filter(r.0, r.1, r.2 + h)].map { Self.limited($0, s.kind) }
        let j0 = moved.map { ($0.0 - m.0) / h }, j1 = moved.map { ($0.1 - m.1) / h }, c = [[c00, c01, c02], [c01, c11, c12], [c02, c12, c22]]
        func spread(_ x: [Double], _ y: [Double]) -> Double { (0..<3).reduce(0) { t, k in t + (0..<3).reduce(0) { $0 + x[k] * c[k][$1] * y[$1] } } }
        s.spread = (spread(j0, j0) + Self.cut * Self.cut / 3, spread(j0, j1), spread(j1, j1) + Self.cut * Self.cut / 3)
    }

    /// Encodes the decoded recording again, with numbers that are known this time, and measures how far off the method is.
    private func calibrate(_ s: inout Answer, _ runs: Int) throws {
        let all = try sums(Lanes(repeating: s.pair.c0), Lanes(repeating: s.pair.c1)), r = (all.0[0], all.1[0], all.2[0]), e = Self.limited(Self.filter(r.0, r.1, r.2), s.kind)
        var off = (0.0, 0.0)
        for run in 0..<runs {
            if isCancelled() { throw Cancelled() }
            let d = again(s.pair, e, run), l = Self.limited(Self.filter(r.0 + d.0, r.1 + d.1, r.2 + d.2), s.kind)
            off.0 += (l.0 - e.0) / Double(runs); off.1 += (l.1 - e.1) / Double(runs)
        }
        let share = s.kind == .plain ? 1.6 : s.kind == .complexPoles ? 1.1 : 1
        if abs(off.0) < 0.02, abs(off.1) < 0.02 { s.bias = (off.0 * share, off.1 * share) }
    }
    /// What encoding again with `e` adds to the three sums. Eight parts of the recording go side by side, because every code has to
    /// wait for the one before it. Each has a run-up, after which nothing is left of a wrong start.
    private func again(_ c: Pair, _ e: (Double, Double), _ run: Int) -> (Double, Double, Double) {
        typealias Bits = SIMD8<UInt64>
        let part = codes.count / 8, lead = 800
        func every(_ v: Double) -> Lanes { Lanes(repeating: v) }
        let a = every(e.0), b = every(e.1), c0 = every(c.c0), c1 = every(c.c1), one = every(1), half = every(0.5)
        // y is what the encoder feeds back, z what comes out; u and x are the same for the recording it is given.
        var y1 = Lanes.zero, y2 = y1, z1 = y1, z2 = y1, u1 = y1, u2 = y1, x1 = y1, x2 = y1, r0 = y1, r1 = y1, r2 = y1, seed = Bits.zero
        for k in 0..<8 { seed[k] = 88_172_645_463_325_252 &* UInt64(2 * (8 * run + k) + 1) }
        // One more place, for what is before the start.
        (Self.steps + [0]).withUnsafeBufferPointer { t in (value + [0]).withUnsafeBufferPointer { value in variance.withUnsafeBufferPointer { variance in
            for i in -lead..<part {
                var fed = Lanes.zero, out = Lanes.zero, wide = Lanes.zero
                for j in 0..<8 { let at = j * part + i, k = at < 0 ? 256 : Int(codes[at]); fed[j] = t[k]; out[j] = value[k] }
                let q = c1 * u2 + c0 * u1, x = q + out, p = b * y2 + a * y1, d = x - p
                u2 = u1; u1 = q + fed
                seed ^= seed &<< 13; seed ^= seed &>> 7; seed ^= seed &<< 17
                let code = (KorgRecovery.place(d) + half + unsafeBitCast(seed &>> 12 | 0x3FF0_0000_0000_0000, to: Lanes.self) - one).rounded(.down)
                // As a whole number, which can only be too large in a sound that is far too loud.
                let whole = unsafeBitCast(code + 6_755_399_441_055_744, to: SIMD8<Int64>.self) &- unsafeBitCast(6_755_399_441_055_744.0, to: Int64.self)
                for j in 0..<8 { let k = Int(min(max(whole[j], -128), 127)) & 255; fed[j] = t[k]; out[j] = value[k]; wide[j] = variance[k] }
                let z = p + out
                if i >= 0 { r0 += z * z + wide - x * x; r1 += z * z1 - x * x1; r2 += z * z2 - x * x2 }
                z2 = z1; z1 = z; x2 = x1; x1 = x; y2 = y1; y1 = p + fed
            }
        } } }
        return (r0.sum(), r1.sum(), r2.sum())
    }

    // MARK: Finding every answer

    /// Newton's method, trying several step lengths in every pass. Returns how far it still misses.
    private func newton(_ p: Pair, _ known: [Answer]) throws -> (miss: Double, pair: Pair) {
        let lengths: Lanes = [1, 1, 1, 0.6, 0.3, 0.12, 0.04, 0.01], h = 1e-6
        guard Self.inside(p.c0, p.c1) else { return (1e9, p) }
        var a = p.c0, b = p.c1, da = 0.0, db = 0.0, last = 1e9, best = (miss: 1e9, pair: p)
        for turn in 0..<25 {
            var x = a + lengths * da, y = b + lengths * db
            x[1] += h; y[2] += h
            for k in 0..<8 where !Self.inside(x[k], y[k]) { x[k] = k == 1 ? a + h : a; y[k] = k == 2 ? b + h : b }
            let (f, g) = try miss(x, y), m = hypot(f[0], g[0])
            if m < best.miss { best = (m, Pair(c0: x[0], c1: y[0])) }
            if turn > 0, !(m < last * 0.9) {
                // The whole step was too long. Take the best of the shorter ones, or stop.
                var least = last * 0.999, take = -1
                for k in [0, 3, 4, 5, 6, 7] { let z = hypot(f[k], g[k]); if z < least { least = z; take = k } }
                guard take >= 0 else { break }
                a = x[take]; b = y[take]; last = 1e9; da = 0; db = 0
                if least < best.miss { best = (least, Pair(c0: a, c1: b)) }
                continue
            }
            a = x[0]; b = y[0]; last = m
            if m < 1e-8 { break }
            // On its way to an answer that is already known.
            if m < 1e-3, known.contains(where: { hypot($0.pair.c0 - a, $0.pair.c1 - b) < m * 3 }) { return (1e9, p) }
            let p = (f[1] - f[0]) / h, r = (f[2] - f[0]) / h, u = (g[1] - g[0]) / h, v = (g[2] - g[0]) / h, d = p * v - r * u
            guard abs(d) >= 1e-14 else { break }
            da = -(v * f[0] - r * g[0]) / d; db = -(p * g[0] - u * f[0]) / d
            let far = hypot(da, db)
            if far > 0.3 { da *= 0.3 / far; db *= 0.3 / far }
        }
        return best
    }

    /// Double poles of one sign between 0.9 and 0.95, and the closest miss if there is one.
    private func doublePoles(_ sign: Double) throws -> (found: [Double], near: (at: Double, miss: Double)?) {
        let m = 24
        var r = [Double](repeating: 0, count: m), h = r, complex = [Bool](repeating: false, count: m), found: [Double] = [], near: (at: Double, miss: Double)?
        for from in stride(from: 0, to: m, by: 8) {
            var t = Lanes.zero
            for k in 0..<8 { r[from + k] = 0.9 + 0.05 * Double(from + k) / Double(m - 1); t[k] = sign * r[from + k] }
            let e = try poleMiss(t)
            for k in 0..<8 { h[from + k] = e.0[k]; complex[from + k] = e.1[k] }
        }
        for i in 0..<m where !complex[i] && abs(h[i]) < near?.miss ?? 1e9 {
            let crossing = (i > 0 && h[i - 1] * h[i] <= 0) || (i + 1 < m && h[i] * h[i + 1] <= 0)
            if crossing || (i > 0 && abs(h[i - 1]) < abs(h[i])) || (i + 1 < m && abs(h[i + 1]) < abs(h[i])) { continue }
            near = (r[i], abs(h[i]))
        }
        for i in 0..<(m - 1) where h[i] * h[i + 1] <= 0 && !(complex[i] && complex[i + 1]) && abs(h[i] - h[i + 1]) < 0.5 {
            var low = r[i], high = r[i + 1], hl = h[i], hh = h[i + 1], turn = 0
            while turn < 7, high - low > 1e-9 {
                var u = Lanes.zero
                if turn < 2 { for k in 0..<8 { u[k] = low + (high - low) * Double(k + 1) / 9 } } else {
                    let z = low - hl * (high - low) / (hh - hl), w = (high - low) * 0.05
                    for k in 0..<8 { u[k] = min(max(z + (Double(k) - 3.5) / 3.5 * w, low), high) }
                }
                let e = try poleMiss(sign * u).0
                var l = low, t = high, a = hl, b = hh
                for k in 0..<8 {
                    if e[k] * hl > 0 { if u[k] > l, u[k] < t { l = u[k]; a = e[k] } } else if u[k] < t, u[k] > l { t = u[k]; b = e[k]; break }
                }
                (low, high, hl, hh) = (l, t, a, b); turn += 1
            }
            if abs(hl) < 1e-3, found.count < 8 { found.append(hh != hl ? low - hl * (high - low) / (hh - hl) : low) }
        }
        return (found, near)
    }

    private static let walkRows = (0..<64).map { i -> Double in let x = Double(i) / 63; return -0.9035 + 1.3 * x * (0.35 + 0.65 * x) }

    /// The sum of the two numbers is well known, their difference is not. This follows the line on which the sum is right, over all
    /// values of the second number, and notes where the difference comes right too.
    private func walk(_ from: Pair) throws -> (line: [Double?], hits: [Pair]) {
        let rows = Self.walkRows, n = rows.count
        var line = [Double?](repeating: nil, count: n), rest = [Double](repeating: 9, count: n), start = 0
        for i in 0..<n where abs(rows[i] - from.c1) < abs(rows[start] - from.c1) { start = i }
        start = max(start, 1)
        for way in [-1, 1] {
            var a1 = from.c0, b1 = from.c1, slope = -0.8, at = way > 0 ? start : start - 1
            while at >= 0, at < n {
                let index = (0..<8).map { k -> Int? in let i = at + way * k; return i < 0 || i >= n ? nil : i }
                var b = Lanes.zero, z = Lanes.zero, a = Lanes.zero, before = Lanes.zero, sumBefore = Lanes.zero
                for k in 0..<8 { b[k] = index[k].map { rows[$0] } ?? b1; z[k] = a1 + slope * (b[k] - b1) }
                for turn in 0..<5 {
                    for k in 0..<8 { let m = 0.951 * (1 - b[k] / 0.9045); z[k] = min(max(z[k], -m), m) }
                    a = z
                    let (f, g) = try miss(a, b)
                    for k in 0..<8 {
                        let sum = f[k] + g[k]
                        var s = -1.0
                        if turn > 0, abs(z[k] - before[k]) > 1e-12 { s = (sum - sumBefore[k]) / (z[k] - before[k]) }
                        if abs(s) < 0.05 { s = s < 0 ? -0.05 : 0.05 }
                        if let i = index[k] { line[i] = abs(sum) < 1e-3 ? a[k] : nil; rest[i] = g[k] - f[k] }
                        before[k] = z[k]; sumBefore[k] = sum
                        z[k] += min(max(-sum / s, -0.1), 0.1)
                    }
                }
                func good(_ k: Int) -> Bool { index[k].map { line[$0] != nil } ?? false }
                var l = 7
                while l > 0, !good(l) { l -= 1 }
                guard good(l) else {
                    // The line ends here.
                    for i in stride(from: at, through: way > 0 ? n - 1 : 0, by: way) { line[i] = nil }
                    break
                }
                if l > 0, abs(b[l] - b[0]) > 1e-9 { slope = (a[l] - a[0]) / (b[l] - b[0]) }
                a1 = a[l]; b1 = b[l]; at += way * 8
            }
        }
        var hits: [Pair] = []
        for i in 0..<n where hits.count < 12 {
            guard let a = line[i] else { continue }
            if i + 1 < n, let next = line[i + 1], rest[i] * rest[i + 1] <= 0 {
                let x = rest[i] / (rest[i] - rest[i + 1] + 1e-300)
                hits.append(Pair(c0: a + x * (next - a), c1: rows[i] + x * (rows[i + 1] - rows[i])))
            } else if i > 0, i + 1 < n, line[i - 1] != nil, line[i + 1] != nil, abs(rest[i]) <= abs(rest[i - 1]), abs(rest[i]) <= abs(rest[i + 1]), rest[i] * rest[i - 1] > 0, abs(rest[i]) < 0.03 {
                hits.append(Pair(c0: a, c1: rows[i]))
            }
        }
        return (line, hits)
    }

    private func starts() throws -> [Pair] {
        // A grid over all stable filters. Inside each triangle of it the misses are taken as straight planes.
        let m = 16
        var a = [Double](repeating: 0, count: m * m), b = a, f = a, g = a, out: [Pair] = []
        for j in 0..<m {
            let k2 = -cos(.pi * (Double(j) + 0.5) / Double(m))
            for i in 0..<m { a[j * m + i] = 0.95 * -cos(.pi * (Double(i) + 0.5) / Double(m)) * (1 - k2); b[j * m + i] = k2 * 0.9025 }
            for i in stride(from: 0, to: m, by: 8) {
                let at = j * m + i, e = try miss(Lanes(a[at..<(at + 8)]), Lanes(b[at..<(at + 8)]))
                for k in 0..<8 { f[at + k] = e.0[k]; g[at + k] = e.1[k] }
            }
        }
        for j in 0..<(m - 1) { for i in 0..<(m - 1) { for half in 0..<2 {
            let p = j * m + i, q = half == 1 ? p + m : p + 1, r = p + m + 1
            let d = (f[q] - f[p]) * (g[r] - g[p]) - (f[r] - f[p]) * (g[q] - g[p])
            guard abs(d) >= 1e-300 else { continue }
            let u = (-f[p] * (g[r] - g[p]) + (f[r] - f[p]) * g[p]) / d, v = (-(f[q] - f[p]) * g[p] + f[p] * (g[q] - g[p])) / d
            if u > -0.15, v > -0.15, u + v < 1.15, out.count < 300 { out.append(Pair(c0: a[p] + u * (a[q] - a[p]) + v * (a[r] - a[p]), c1: b[p] + u * (b[q] - b[p]) + v * (b[r] - b[p]))) }
        } } }
        for j in 0..<m { for i in 0..<m {
            let here = hypot(f[j * m + i], g[j * m + i])
            let lowest = (max(j - 1, 0)...min(j + 1, m - 1)).allSatisfy { y in (max(i - 1, 0)...min(i + 1, m - 1)).allSatisfy { x in !(hypot(f[y * m + x], g[y * m + x]) < here) } }
            if lowest, out.count < 400 { out.append(Pair(c0: a[j * m + i], c1: b[j * m + i])) }
        } }
        // Lines to follow start on a few rows, sampled finely where the sound is all bass.
        let count = 40, rows = Self.walkRows
        var lines: [[Double?]] = []
        for b in [-0.89, -0.87, -0.83, -0.76, -0.6, -0.35] {
            let least = 1 - 0.9509 * (1 - b / 0.9042) - b
            var a = [Double](repeating: 0, count: count), s = a
            for i in 0..<count { a[i] = 1 - b - least * pow(1 / least, Double(i) / Double(count - 1)) }
            for i in stride(from: 0, to: count, by: 8) { let e = try miss(Lanes(a[i..<(i + 8)]), Lanes(repeating: b)); for k in 0..<8 { s[i + k] = e.0[k] + e.1[k] } }
            for i in 0..<(count - 1) where !(s[i] * s[i + 1] > 0) && lines.count < 10 {
                let x = a[i] + (a[i + 1] - a[i]) * s[i] / (s[i] - s[i + 1])
                let known = lines.contains { line in
                    (0..<(rows.count - 1)).contains { k in
                        guard rows[k] <= b, rows[k + 1] > b, let l = line[k], let r = line[k + 1] else { return false }
                        return abs(l + (b - rows[k]) / (rows[k + 1] - rows[k]) * (r - l) - x) < 0.004
                    }
                }
                if known { continue }
                let w = try walk(Pair(c0: x, c1: b))
                lines.append(w.line); out += w.hits.prefix(400 - out.count)
            }
        }
        return out
    }

    private func solve(_ also: [Pair]) throws -> [Answer] {
        let most = 24
        var out: [Answer] = [], near: [(pair: Pair, miss: Double)] = []
        func add(_ p: Pair, _ kind: Kind) {
            guard out.count < most, !out.contains(where: { abs($0.pair.c0 - p.c0) + abs($0.pair.c1 - p.c1) < 2e-5 }) else { return }
            out.append(Answer(pair: p, kind: kind))
        }
        for s in try starts() {
            let r = try newton(s, out)
            guard r.miss < 3e-3, let kind = Self.kind(r.pair.c0, r.pair.c1) else { continue }
            if r.miss < 1e-6 { add(r.pair, kind); continue }
            // Cutting the numbers short can remove an answer, so a close miss counts too.
            if near.contains(where: { hypot($0.pair.c0 - r.pair.c0, $0.pair.c1 - r.pair.c1) < 0.01 }) {
                for i in near.indices where hypot(near[i].pair.c0 - r.pair.c0, near[i].pair.c1 - r.pair.c1) < 0.01 && r.miss < near[i].miss { near[i] = (r.pair, r.miss) }
            } else if near.count < 8 { near.append((r.pair, r.miss)) }
        }
        for n in near where !out.contains(where: { hypot($0.pair.c0 - n.pair.c0, $0.pair.c1 - n.pair.c1) < 0.01 }) { add(n.pair, Self.kind(n.pair.c0, n.pair.c1) ?? .plain) }
        for sign in [-1.0, 1] {
            func double(_ r: Double) -> Pair { Pair(c0: sign * 2 * r - Self.cut, c1: -r * r - Self.cut) }
            let r = try doublePoles(sign)
            for x in r.found { add(double(x), .realPoles) }
            if let n = r.near, n.miss < 3e-3 { add(double(n.at), .realPoles) }
        }
        // What the first method found and this one did not. Noise can hide an answer from either.
        for p in also where !out.contains(where: { hypot($0.pair.c0 - p.c0, $0.pair.c1 - p.c1) < 0.01 }) {
            if p.c0 * p.c0 / 4 + p.c1 > -1e-9, p.c1 < -0.81 { add(p, .realPoles); continue }
            let r = try newton(p, []), at = r.miss < 3e-3 && hypot(r.pair.c0 - p.c0, r.pair.c1 - p.c1) < 0.1 ? r.pair : p
            if !out.contains(where: { hypot($0.pair.c0 - at.c0, $0.pair.c1 - at.c1) < 0.01 }) { add(at, Self.kind(at.c0, at.c1) ?? .plain) }
        }
        for i in out.indices { try examine(&out[i]) }
        return out
    }

    // MARK: Weighing the answers

    /// The smallest peak the original can have had: every value lies within one step of the guess.
    private func peaks(_ a: Lanes, _ b: Lanes) throws -> Lanes {
        if isCancelled() { throw Cancelled() }
        let room = (0..<256).map { k -> Double in 1.03 * (abs(KorgRecovery.curve(Double(k > 127 ? k - 256 : k) - 0.5)) + 32768 / 255) * KorgRecovery.logBase / 128 }
        var y1 = Lanes.zero, y2 = Lanes.zero, high = Lanes.zero, low = Lanes.zero
        Self.steps.withUnsafeBufferPointer { t in value.withUnsafeBufferPointer { value in room.withUnsafeBufferPointer { room in
            for c in codes {
                let k = Int(c), p = a * y1 + b * y2, x = p + value[k]
                let up = x - room[k], down = x + room[k]
                high.replace(with: up, where: up .> high); low.replace(with: down, where: down .< low)
                y2 = y1; y1 = p + t[k]
            }
        } } }
        return high.replacing(with: -low, where: -low .> high)
    }

    /// Walks through the badly known direction, weighs every place by how well it explains what was measured, and takes the middle.
    private func weigh(_ s: inout Answer, _ width: Double) throws {
        let n = 32, c = s.pair
        var a = [Double](repeating: 0, count: n), b = a, r = a, peak = a, ok = [Bool](repeating: false, count: n), strong = 1.0, doubt: Double
        let half = Double(n - 1) / 2, t = (0..<n).map { i -> Double in width * sinh(4.5 * (Double(i) - half) / half) / sinh(4.5) }
        s.weight = 0
        if s.kind == .realPoles {
            let sign: Double = c.c0 < 0 ? -1 : 1, r0 = sqrt(-c.c1 - Self.cut)
            for i in stride(from: 0, to: n, by: 8) {
                var u = Lanes.zero
                for k in 0..<8 {
                    let z = r0 + t[i + k] / 2, x = min(max(z, 0.89), 0.955)
                    ok[i + k] = z >= 0.8999 && z <= 0.9501
                    u[k] = sign * x; a[i + k] = 2 * sign * x - Self.cut; b[i + k] = -x * x - Self.cut
                }
                let e = try poleMiss(u)
                for k in 0..<8 { r[i + k] = e.0[k] - sign * s.bias.0; if e.1[k] { ok[i + k] = false } }
            }
            doubt = s.spread.0 + 0.09 * s.bias.0 * s.bias.0
        } else {
            let e = 1e-5
            var x = Lanes(repeating: c.c0), y = Lanes(repeating: c.c1)
            x[1] += e; x[2] -= e; y[3] += e; y[4] -= e
            let (f, g) = try miss(x, y), j00 = (f[1] - f[2]) / 2 / e, j01 = (f[3] - f[4]) / 2 / e, j10 = (g[1] - g[2]) / 2 / e, j11 = (g[3] - g[4]) / 2 / e
            // The direction the misses react to most, and the one across it.
            let angle = 0.5 * atan2(2 * (j00 * j01 + j10 * j11), j00 * j00 + j10 * j10 - j01 * j01 - j11 * j11), sx = cos(angle), sy = sin(angle)
            let l = hypot(j00 * sx + j01 * sy, j10 * sx + j11 * sy)
            guard l >= 1e-9 else { return }
            strong = l
            let ux = (j00 * sx + j01 * sy) / l, uy = (j10 * sx + j11 * sy) / l, wx = -sy, wy = sx, vx = -uy, vy = ux
            for way in [-1, 1] {
                var off = 0.0
                for block in 0..<(n / 16) {
                    let index = (0..<8).map { way > 0 ? n / 2 + block * 8 + $0 : n / 2 - 1 - block * 8 - $0 }
                    var z = Lanes(repeating: off), before = Lanes.zero, missBefore = Lanes.zero
                    for turn in 0..<5 {
                        for k in 0..<8 {
                            x[k] = c.c0 + wx * t[index[k]] + sx * z[k]; y[k] = c.c1 + wy * t[index[k]] + sy * z[k]
                            if !(y[k] > -0.93 && y[k] < 0.97 && abs(x[k]) < 0.965 * (1 - y[k] / 0.93)) { x[k] = c.c0; y[k] = c.c1 }
                        }
                        let (f, g) = try miss(x, y)
                        for k in 0..<8 {
                            let m = (f[k] - s.bias.0) * ux + (g[k] - s.bias.1) * uy, i = index[k]
                            var slope = l
                            if turn > 0, abs(z[k] - before[k]) > 1e-12 { slope = (m - missBefore[k]) / (z[k] - before[k]); if !(slope / l > 0.2 && slope / l < 5) { slope = l } }
                            a[i] = x[k]; b[i] = y[k]; r[i] = (f[k] - s.bias.0) * vx + (g[k] - s.bias.1) * vy
                            ok[i] = abs(m) < 3e-5 && Self.kind(x[k], y[k]) != nil
                            before[k] = z[k]; missBefore[k] = m
                            z[k] += min(max(-m / slope, -0.02), 0.02)
                        }
                    }
                    off = before[7]
                }
            }
            doubt = vx * vx * s.spread.0 + 2 * vx * vy * s.spread.1 + vy * vy * s.spread.2 + 0.09 * pow(vx * s.bias.0 + vy * s.bias.1, 2)
        }
        // Eight places say whether the limit of 16 bits plays a part at all. If not, the others need no pass of their own.
        let few = (0..<8).map { $0 * (n - 1) / 7 }, some = try peaks(Lanes(few.map { a[$0] }), Lanes(few.map { b[$0] }))
        if some.max() < 24_000 || some.min() > 40_000 { for i in 0..<n { let j = min(few.lastIndex { $0 <= i }!, 6), x = Double(i - few[j]) / Double(few[j + 1] - few[j]); peak[i] = some[j] + x * (some[j + 1] - some[j]) } } else {
            for i in stride(from: 0, to: n, by: 8) { let p = try peaks(Lanes(a[i..<(i + 8)]), Lanes(b[i..<(i + 8)])); for k in 0..<8 { peak[i + k] = p[k] } }
        }
        for i in 0..<n where !(peak[i] < 1e9 && abs(r[i]) < 10) { ok[i] = false; peak[i] = 1e9; r[i] = 10 }

        // How well the best place explains the measurement. If none does fully, allow for that much more doubt.
        var least = 1e9
        for i in 0..<n where ok[i] && peak[i] < 33600 { least = min(least, i + 1 < n && ok[i + 1] && r[i] * r[i + 1] <= 0 ? 0 : abs(r[i])) }
        if least > 1e8 { least = 0 }
        let first = sqrt(doubt) + 1e-6
        var sd = first
        if least > 0 { doubt += least * least; sd = sqrt(doubt) }
        let fine = 40, cells = (n - 1) * fine
        var density = [Double](repeating: 0, count: cells), upTo = [Double](repeating: 0, count: cells + 1)
        for i in 0..<(n - 1) { for j in 0..<fine {
            let x = (Double(j) + 0.5) / Double(fine), z = r[i] + (r[i + 1] - r[i]) * x, p = peak[i] + (peak[i + 1] - peak[i]) * x, over = p > 32768 ? (p - 32768) / 400 : 0
            let w = ok[i] && ok[i + 1] ? exp(-0.5 * z * z / doubt - 0.5 * over * over) : 0, c = i * fine + j
            density[c] = w; upTo[c + 1] = upTo[c] + w * (t[i + 1] - t[i]) / Double(fine)
        } }
        guard upTo[cells] > 1e-12 * sd else { return }
        // Separate pieces have an answer of their own. This one is about the piece it started in.
        let floor = density.max()! * 1e-3, middle = cells / 2
        var piece = (from: 0, mass: -1.0, score: -1.0), i = 0
        while i < cells {
            if density[i] < floor { i += 1; continue }
            let from = i
            while i < cells, density[i] >= floor { i += 1 }
            let mass = upTo[i] - upTo[from], gap = from > middle ? from - middle : i - 1 < middle ? middle - i + 1 : 0, score = mass * (gap == 0 ? 1e6 : gap < fine * 3 ? 1e2 : 1)
            if score > piece.score { piece = (from, mass, score) }
        }
        func place(_ share: Double) -> Pair {
            let want = upTo[piece.from] + share * piece.mass
            var m = 0
            while m < cells - 1, upTo[m + 1] < want { m += 1 }
            let at = m / fine, x = (Double(m % fine) + 0.5) / Double(fine)
            return Pair(c0: a[at] + (a[at + 1] - a[at]) * x, c1: b[at] + (b[at + 1] - b[at]) * x)
        }
        s.pair = place(0.5); s.ends = [place(0.01), place(0.99)]
        if s.kind != .realPoles, let k = Self.kind(s.pair.c0, s.pair.c1) { s.kind = k }

        // Every filter is equally likely at first, on the scale the ear uses for its bass. The volume of what fits does the rest.
        // How loud the answer is does not count: quiet recordings are real, and the false answer is often the loud one.
        let mass = piece.mass / sd * exp(-0.5 * least * least / (first * first + 1e-7))
        let share: Double
        if s.kind == .realPoles { share = s.pair.c0 < 0 ? 0.01 : 2 } else {
            let k1 = min(max(s.pair.c0 / (1 - s.pair.c1), -0.9999), 0.9999)
            share = 0.1 / ((1 - s.pair.c1) * (1 - k1 * k1)) / max(strong, 1e-3)
        }
        s.weight = share * mass
    }

    /// How close the recordings decoded with two pairs are, in dB.
    static func likeness(_ codes: UnsafeBufferPointer<UInt8>, _ a: Pair, _ b: Pair) -> Double {
        var y1 = 0.0, y2 = 0.0, x1 = 0.0, x2 = 0.0, power = 0.0, error = 0.0
        steps.withUnsafeBufferPointer { t in
            for c in codes {
                let s = t[Int(c)], y = a.c0 * y1 + a.c1 * y2 + s, x = b.c0 * x1 + b.c1 * x2 + s
                power += y * y; error += (x - y) * (x - y)
                y2 = y1; y1 = y; x2 = x1; x1 = x
            }
        }
        return 10 * log10(power / (error + 1e-9 * power + 1e-9))
    }

    /// Every answer, the most likely one first. `also` are answers found in another way, to be weighed with the rest.
    func answers(_ also: [Pair] = []) throws -> [Answer] {
        let n = codes.count, runs = n < 20_000 ? 8 : n < 100_000 ? 4 : 2
        var all = try solve(also).filter { $0.peak < 200_000 }, out: [Answer] = []
        for i in all.indices { try calibrate(&all[i], runs); try weigh(&all[i], 0.06) }
        // A second look from the better place, for those that can still matter.
        let most = all.map(\.weight).max() ?? 0
        for var s in all where s.weight > most * 1e-7 {
            try examine(&s); try calibrate(&s, runs); try weigh(&s, 0.03)
            guard s.weight > 0 else { continue }
            if let i = out.lastIndex(where: { abs($0.pair.c0 - s.pair.c0) + abs($0.pair.c1 - s.pair.c1) <= 0.1 && Self.likeness(codes, s.pair, $0.pair) > 25 }) {
                if s.weight > out[i].weight { out[i] = s }
            } else { out.append(s) }
        }
        return out.sorted { $0.weight > $1.weight }
    }
}
