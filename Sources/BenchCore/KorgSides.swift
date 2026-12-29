import Foundation

/// Lets the sure side of a stereo recording help the other one.
///
/// Left and right were encoded apart, each with numbers taken from its own sound, and those sounds are much alike. So the right
/// answers of both sides lie close together.
enum KorgSides {
    typealias Pair = KorgKeyMap.Coefficients

    /// Places from the lowest to the highest pitch, as parts of the highest.
    private static let turns = [0.003, 0.01, 0.02, 0.035, 0.06, 0.1, 0.16, 0.25, 0.35, 0.5, 0.65, 0.8, 0.95].map { (cos($0 * .pi), sin($0 * .pi)) }
    /// How differently two pairs shape a sound, in dB. A change of level does not count.
    static func distance(_ a: Pair, _ b: Pair) -> Double {
        func level(_ c: Pair, _ t: (Double, Double)) -> Double {
            let (x, y) = t, re = 1 - c.c0 * x - c.c1 * (x * x - y * y), im = c.c0 * y + 2 * c.c1 * x * y
            return 10 * log10(re * re + im * im + 1e-18)
        }
        let d = turns.map { level(a, $0) - level(b, $0) }, m = d.reduce(0, +) / Double(d.count)
        return sqrt(d.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(d.count))
    }

    /// An unsure side after a look at the other one, whose numbers are known: a better best guess. Nil if that says nothing.
    ///
    /// The mark stays. Of the guesses on which this left no doubt, 1 in 37 was still wrong with made-up sounds. And two unsure
    /// sides say nothing about each other: agreeing on something wrong is as easy.
    static func settle(_ s: KorgCompression.Solution, by other: Pair) -> KorgCompression.Solution? {
        let own = s.rated.map { a -> (pair: Pair, share: Double, distance: Double) in
            let d = distance(a.pair, other), x = d / 0.5
            // Mostly within half a dB. One in ten pairs of sides may differ by anything.
            return (a.pair, max(a.share, 0.02) * (0.9 / pow(1 + x * x, 1.5) + 0.002), d)
        }
        guard s.certainty == .check, let best = own.max(by: { $0.share < $1.share }), best.distance < 1, best.share > 0.7 * own.reduce(0, { $0 + $1.share }) else { return nil }
        var out = KorgCompression.Solution(best.pair, .check, alternatives: Array(([s.coefficients] + s.alternatives).filter { distance($0, best.pair) > 0.2 }.prefix(3)))
        out.doubt = s.doubt / 2; out.rated = s.rated
        return out
    }
}
