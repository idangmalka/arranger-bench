import Foundation

/// Korg's 8-bit compression: y[n] = c0·y[n-1] + c1·y[n-2] + curve(code). The two numbers are in the set's RAM.KMP, not in the bank.
public enum KorgCompression {
    public typealias Coefficients = KorgKeyMap.Coefficients

    /// How far to trust a decode. Only `exact` and `proved` may be shown without a mark.
    public enum Certainty: Int, Codable, Comparable, Sendable {
        /// Several answers fit, or none fits well. The person has to listen.
        case check
        /// Two methods find the same answer and hardly any other, and the recording holds on to it. That is no proof. With `proved`, none of
        /// 822 real recordings was wrong that could be compared with an uncompressed copy, and about 1 in 500 made-up ones was.
        case recovered
        /// Digital silence in the recording confirms the numbers, or an uncompressed copy of it does.
        case proved
        /// The numbers come from RAM.KMP.
        case exact
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public struct Solution: Codable, Equatable, Sendable {
        public var coefficients: Coefficients, certainty: Certainty
        /// The other answers that fit, best first, at most three. For choosing by ear.
        public var alternatives: [Coefficients]
        /// How doubtful the first answer is, 0 to 1. For the order of the list to check: a wrong one stands above a right one there about 3 times in 4.
        public var doubt = 0.0
        /// Everything that fits, with its share, for a comparison with the other side.
        var rated: [Rated] = []
        public init(_ c: Coefficients, _ certainty: Certainty, alternatives: [Coefficients] = []) { coefficients = c; self.certainty = certainty; self.alternatives = alternatives }
    }
    struct Rated: Codable, Equatable, Sendable { var pair: Coefficients, share: Double }

    /// Finds the numbers from the codes alone. Nil for silence, which has none and needs none, and when cancelled.
    public static func recover(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: () -> Bool = { false }) -> Solution? {
        guard !isSilent(codes) else { return nil }
        return try? withoutActuallyEscaping(isCancelled) { try solve(codes, isCancelled: $0) }
    }

    /// The numbers of a sound that is there uncompressed, by the encoder's own rule.
    static func numbers(of sound: [Float]) -> Coefficients {
        var r = (0.0, 0.0, 0.0), a = 0.0, b = 0.0
        for v in sound { let x = Double(v) * 32768; r.0 += x * x; r.1 += x * a; r.2 += x * b; b = a; a = x }
        return KorgRecovery.limited(KorgRecovery.filter(r.0, r.1, r.2)).pair
    }
    /// The numbers of a recording that may also be there uncompressed. Nil if the two do not sound the same, whatever their names say.
    static func numbers(_ codes: UnsafeBufferPointer<UInt8>, from copy: [Float]) -> Coefficients? {
        let c = numbers(of: copy), sound = decode(codes, c)
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in 0..<min(copy.count, sound.count) { let x = Double(copy[i]), y = Double(sound[i]); xy += x * y; xx += x * x; yy += y * y }
        // A copy at another level is still one, but not one upside down.
        return xy > 0 && xx * yy > 0 && -10 * log10(max(1 - xy * xy / (xx * yy), 1e-12)) >= sameSound ? c : nil
    }

    /// From this likeness on, in dB, two answers count as the same sound. The first is for calling an answer confirmed, the second for
    /// not offering it twice, the third for leaving a small difference alone: nobody has to choose there.
    static let sameAnswer = 30.0, sameSound = 25.0, closeEnough = 22.0

    /// Shorter sounds say too little: about 1 in 30 answers on which both methods agreed was wrong. A silent tail does not count.
    static let enoughSound = 2000

    private static func solve(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool) throws -> Solution {
        let search = KorgRecovery(codes, isCancelled: isCancelled), first = try search.search()
        if first.confidence == .proved { return Solution(first.pair, .proved) }
        func likeness(_ a: Coefficients, _ b: Coefficients) -> Double { KorgSecondOpinion.likeness(codes, a, b) }
        let found = [first.pair] + first.others, floor = KorgNoiseFloor(codes)
        var answers = try KorgSecondOpinion(codes, isCancelled: isCancelled).answers(found)
        let sum = answers.reduce(0) { $0 + $1.weight }, some = answers.filter { $0.weight >= sum * 1e-4 }
        if isCancelled() { throw KorgRecovery.Cancelled() }
        // One answer left by itself needs no test, unless it stands against another of the first method.
        let good = some.filter { floor.depth($0.pair) < KorgNoiseFloor.limit }, fits = found.filter { floor.depth($0) < KorgNoiseFloor.limit }
        if !good.isEmpty { answers = good }
        guard let top = answers.first else { 
            var s = Solution(first.pair, .check, alternatives: Array(first.others.prefix(3)))
            s.doubt = 1
            return s
        }

        let all = answers.reduce(0) { $0 + $1.weight }, sound = (codes.lastIndex { abs(Int(Int8(bitPattern: $0))) > 6 } ?? -1) + 1
        let near = fits.map { likeness(top.pair, $0) }
        let rated = answers.map { Rated(pair: $0.pair, share: $0.weight / all) }
        // Both methods have to know it, and the sounds at the two ends of its range have to be much alike.
        let isFirm = near.contains { $0 >= sameAnswer } && !top.ends.isEmpty && top.ends.allSatisfy { likeness(top.pair, $0) >= 20 }
        let share = zip(answers, rated).reduce(0) { $0 + ($1.0.pair == top.pair || likeness(top.pair, $1.0.pair) >= closeEnough ? $1.1.share : 0) }
        // Poles near the edge are those of a bass note, where a place some way off fits about as well. So there less may be left for
        // the others, and the hold has to be stronger.
        let isBass = top.kind == .complexPoles
        // A near miss of the first method is no witness.
        if sound >= enoughSound, isFirm, share >= (isBass ? 0.97 : 0.95), first.confidence != .nearest, near.allSatisfy({ $0 >= sameSound }) {
            // The hold has to be strong for the noise in this recording. In a plucked string hardly anything but the start counts, and
            // half the frames of a sound that dies away say nothing.
            let hold = try search.hold(top.pair), noise = sqrt(top.spread.0) + sqrt(top.spread.2)
            if hold >= (isBass ? 0.04 : 0.01), hold > noise * (top.body > 500 ? 15 : 40) { return Solution(top.pair, .recovered) }
        }
        // Where the first method had to choose, or to make do with a near miss, a clear second one is right more often.
        let isOpen = first.confidence == .nearest || first.confidence == .several, best = fits.contains(first.pair) && !(isOpen && share >= 0.9) ? first.pair : top.pair
        var s = Solution(best, .check)
        for c in [top.pair] + [first.pair] + fits + answers.dropFirst().map(\.pair) where s.alternatives.count < 3 {
            if ([best] + s.alternatives).allSatisfy({ likeness($0, c) < sameSound }) { s.alternatives.append(c) }
        }
        s.rated = rated
        // What tells wrong answers from right ones best: that the first method had to choose, and how many others fit.
        let mine = zip(answers, rated).reduce(0) { $0 + (likeness(best, $1.0.pair) >= sameSound ? $1.1.share : 0) }
        s.doubt = ((isOpen ? 1 : 0) + 0.3 * Double(s.alternatives.count) + 0.5 * (1 - mine) + (likeness(best, top.pair) < sameSound ? 0.3 : 0)) / 2.7
        return s
    }

    /// Whether these are the codes of digital silence from end to end: without any sound, only the encoder's own rounding is left.
    static func isSilent(_ codes: UnsafeBufferPointer<UInt8>) -> Bool {
        var sum = 0.0, low = 0.0, high = 0.0, zero = true
        for c in codes {
            let s = Double(Int8(bitPattern: c))
            if s != 0 { zero = false }
            sum += 0.5 - s; low = min(low, sum); high = max(high, sum)
            if !zero, high - low > 1.0002 { return false }
        }
        return true
    }

    /// Any value the encoder saw is half a code below its code on average, so that is what comes out. What is fed back stays as the
    /// keyboard has it. Only the output is held to 16 bits: with the right numbers, the inside of the decoder can go past them.
    public static func decode(_ p: UnsafeBufferPointer<UInt8>, _ c: Coefficients) -> [Float] {
        KorgRecovery.steps.withUnsafeBufferPointer { t in KorgRecovery.middle.value.withUnsafeBufferPointer { z in
            [Float](unsafeUninitializedCapacity: p.count) { out, done in
                var a = 0.0, b = 0.0
                for i in 0..<p.count {
                    let k = Int(p[i]), sum = c.c0 * a + c.c1 * b
                    out[i] = Float(min(max((sum + z[k]) / 32768, -1), 1))
                    // Wrong numbers can make this grow without end. The limit is far above anything real.
                    b = a; a = min(max(sum + t[k], -1e9), 1e9)
                }
                done = p.count
            }
        } }
    }
}
