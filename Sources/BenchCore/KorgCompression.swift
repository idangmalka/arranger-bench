import Foundation

/// Korg's 8-bit compression: y[n] = c0·y[n-1] + c1·y[n-2] + curve(code). The two numbers are in the set's RAM.KMP, not in the bank.
public enum KorgCompression {
    public typealias Coefficients = KorgKeyMap.Coefficients

    /// How far to trust a decode. Only `exact` and `proved` may be shown without a mark.
    public enum Certainty: Int, Codable, Comparable, Sendable {
        /// Several answers fit, or none fits well. The person has to listen.
        case check
        /// One answer fits, and a second method finds the same and hardly any other, and the recording holds on to it. Fewer than 1 in 300 of these were wrong on real recordings.
        case recovered
        /// Digital silence in the recording confirms the numbers.
        case proved
        /// The numbers come from RAM.KMP.
        case exact
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public struct Solution: Codable, Equatable, Sendable {
        public var coefficients: Coefficients, certainty: Certainty
        /// The other answers that fit, best first, at most three. For choosing by ear.
        public var alternatives: [Coefficients]
        public init(_ c: Coefficients, _ certainty: Certainty, alternatives: [Coefficients] = []) { coefficients = c; self.certainty = certainty; self.alternatives = alternatives }
    }

    /// Finds the numbers from the codes alone. Nil for silence, which has none and needs none, and when cancelled.
    public static func recover(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: () -> Bool = { false }) -> Solution? {
        guard !isSilent(codes) else { return nil }
        return try? withoutActuallyEscaping(isCancelled) { try solve(codes, isCancelled: $0) }
    }

    /// From this likeness on, two answers count as the same sound. The first is for calling an answer confirmed, the second for not offering it twice.
    static let sameAnswer = 30.0, sameSound = 25.0

    /// Shorter sounds say too little: about 1 in 30 answers on which both methods agreed was wrong. A silent tail does not count.
    static let enoughSound = 2000

    private static func solve(_ codes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool) throws -> Solution {
        let search = KorgRecovery(codes, isCancelled: isCancelled), first = try search.search()
        if first.confidence == .proved { return Solution(first.pair, .proved) }
        let answers = try KorgSecondOpinion(codes, isCancelled: isCancelled).answers()
        let all = answers.reduce(0) { $0 + $1.weight }, second = answers.map(\.pair)
        // The weight the second method gives to the answer of the first, and to its own best one.
        let agreed = answers.reduce(0) { $0 + (KorgSecondOpinion.likeness(codes, first.pair, $1.pair) >= sameAnswer ? $1.weight : 0) }
        let clear = answers.first.map { $0.weight >= all * 0.9 } ?? false
        // Where the first method had to choose, or to make do with a near miss, a clear second one is right more often.
        let isOpen = first.confidence == .nearest || first.confidence == .several, best = isOpen && clear ? second[0] : first.pair
        let isAgreed = !isOpen && agreed > 0 && agreed >= all * 0.95, sound = (codes.lastIndex { abs(Int(Int8(bitPattern: $0))) > 6 } ?? -1) + 1
        var others: [Coefficients] = []
        for c in second.prefix(1) + [first.pair] + first.others + second.dropFirst() where others.count < 3 {
            if ([best] + others).allSatisfy({ KorgSecondOpinion.likeness(codes, $0, c) < sameSound }) { others.append(c) }
        }
        return Solution(best, try isAgreed && sound >= enoughSound && search.hold(best) >= 0.02 ? .recovered : .check, alternatives: others)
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
