import Foundation

/// Korg's 8-bit compression: y[n] = c0·y[n-1] + c1·y[n-2] + curve(code). The two numbers are in the set's RAM.KMP, not in the bank.
public enum KorgCompression {
    public typealias Coefficients = KorgKeyMap.Coefficients

    /// How far to trust a decode. Only `exact` and `proved` may be shown without a mark.
    public enum Certainty: Int, Codable, Comparable, Sendable {
        /// Several answers fit, or none fits well. The person has to listen.
        case check
        /// Everything speaks for this answer, see `KorgJudge`. That is no proof. With `proved`, none of 971 real recordings was wrong that could
        /// be compared with an uncompressed copy. Of 5,818 encoded for a test, from banks nothing was learned from, 4 were.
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
        /// How doubtful the first answer is, 0 to 1. For the order of the list to check: 1 less the chance that it is right.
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

    /// From this likeness on, in dB, two answers count as the same sound, and only one of them is offered.
    static let sameSound = 25.0

    private static func solve(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool) throws -> Solution {
        let search = KorgRecovery(codes, isCancelled: isCancelled), first = try search.search()
        if first.confidence == .proved { return Solution(first.pair, .proved) }
        // Both methods name their answers, and the judge weighs them together.
        let all = try KorgJudge(codes, search, first, isCancelled: isCancelled).verdicts(), best = all[0]
        if best.isSure { return Solution(best.pair, .recovered) }
        var s = Solution(best.pair, .check)
        for v in all.dropFirst() where s.alternatives.count < 3 {
            if ([best.pair] + s.alternatives).allSatisfy({ KorgSecondOpinion.likeness(codes, $0, v.pair) < sameSound }) { s.alternatives.append(v.pair) }
        }
        s.rated = all.map { Rated(pair: $0.pair, share: $0.chance) }
        s.doubt = 1 - best.chance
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
