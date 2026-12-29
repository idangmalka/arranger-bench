import Accelerate
import Foundation

/// Says how likely each answer for a recording is the right one, from everything that is known about it at once.
///
/// One sign alone decides little: how both methods weigh an answer, how well it holds, whether it lies under the noise floor, how
/// loud it is, and how its sound is spread over the pitches. Wrong numbers bend that balance, and mostly show it below hearing or as
/// a peak that no recording would have. What the signs are worth together was learned from sounds whose numbers are known: the uncompressed recordings of one
/// large set, put through the encoder, and made-up ones. Of the set, only half the banks were used. The others tested it.
struct KorgJudge {
    typealias Pair = KorgKeyMap.Coefficients
    struct Verdict {
        var pair: Pair, score: Double
        /// Both methods find this answer and hardly any other, and the recording holds on to it.
        var isAgreed = false
        var chance: Double { 1 / (1 + exp(-score)) }
        var isSure: Bool { score >= KorgJudge.sure || isAgreed && score >= KorgJudge.sureIfAgreed }
    }

    /// From this score on an answer counts as found. Learned on four fifths of the learning half and tried on the last one, by turns, this is the
    /// lowest step of a quarter at which none was wrong: of 5,600 re-encoded recordings, 340 real ones and 3,500 made-up sounds.
    /// Where the two methods agree by a strict rule of their own, less is enough: 2 of 3,443, 0 of 338 and 1 of 2,528.
    /// Neither is to be lowered to make the list to check shorter.
    static let sure = 5.25, sureIfAgreed = 4.0

    private let codes: UnsafeBufferPointer<UInt8>, search: KorgRecovery, first: KorgRecovery.Outcome, isCancelled: () -> Bool
    init(_ codes: UnsafeBufferPointer<UInt8>, _ search: KorgRecovery, _ first: KorgRecovery.Outcome, isCancelled: @escaping () -> Bool) { self.codes = codes; self.search = search; self.first = first; self.isCancelled = isCancelled }

    /// What is known about one answer by itself.
    private struct Sign { var pair: Pair, answer: KorgSecondOpinion.Answer?, weight: Double, hold: Double, ends: Double, own: [Double], more: [Double], peak: Double, depth: Double, near: [Double], spectrum: [Double] }
    private static func ln(_ x: Double, _ least: Double = 1e-9) -> Double { log(max(x, least)) }

    /// Every answer of both methods, the most likely one first.
    func verdicts() throws -> [Verdict] {
        try evidence().map { Verdict(pair: $0.pair, score: Table.shared.score($0.signs), isAgreed: $0.isAgreed) }.sorted { $0.score > $1.score }
    }

    /// Every answer with its signs, in the order the trees know them by.
    func evidence() throws -> [(pair: Pair, signs: [Double], isAgreed: Bool)] {
        let found = [first.pair] + first.others, floor = KorgNoiseFloor(codes), answers = try KorgSecondOpinion(codes, isCancelled: isCancelled).answers(found), all = answers.reduce(0) { $0 + $1.weight }
        func likeness(_ a: Pair, _ b: Pair) -> Double { KorgSecondOpinion.likeness(codes, a, b) }
        func sign(_ c: Pair, _ a: KorgSecondOpinion.Answer?) throws -> Sign {
            if isCancelled() { throw KorgRecovery.Cancelled() }
            let l = search.level(c), depth = floor.depth(c), hold = try search.hold(c), near = found.map { likeness(c, $0) }, share = a.map { $0.weight / all } ?? 1e-7
            let noise = a.map { sqrt($0.spread.0) + sqrt($0.spread.2) + 1e-9 }, kind = a.map { $0.kind == .plain ? 0.0 : $0.kind == .complexPoles ? 1 : 2 } ?? 3
            let ends = a?.ends.map { likeness(c, $0) }.min() ?? 0
            return Sign(pair: c, answer: a, weight: a == nil ? 0 : share, hold: hold, ends: ends, own: [Self.ln(share, 1e-7), 1 - min(share, 1), Self.ln(l.peak / 32768), Self.ln(l.offset, 1e-5), depth],
                        more: [hold, noise.map { hold / $0 } ?? 0, Self.ln(a?.body ?? 1), ends, kind, near.max()!, Double(near.count { $0 >= KorgCompression.sameSound })],
                        peak: l.peak, depth: depth, near: near, spectrum: Self.spectrum(KorgCompression.decode(codes, c)))
        }
        var signs: [Sign] = []
        for a in answers where a.weight > all * 1e-6 && signs.count < 10 { signs.append(try sign(a.pair, a)) }
        for c in found where signs.count < 14 && signs.allSatisfy({ likeness($0.pair, c) < KorgCompression.sameSound }) { signs.append(try sign(c, nil)) }

        let sound = Double((codes.lastIndex { abs(Int(Int8(bitPattern: $0))) > 6 } ?? -1) + 1)
        let agreed = agreed(signs, sound, floor)
        return signs.indices.map { i in
            let me = signs[i], far = signs.map { KorgSides.distance(me.pair, $0.pair) }
            // Those that sound different, the strongest first, and of them the ones that nothing rules out.
            let rivals = signs.indices.filter { $0 != i && far[$0] > 0.7 }.sorted { (-signs[$0].weight, $0) < (-signs[$1].weight, $1) }
            let mass = signs.indices.filter { !rivals.contains($0) }.reduce(0) { $0 + signs[$1].weight }, able = rivals.filter { signs[$0].depth < KorgNoiseFloor.limit && signs[$0].peak < 33300 }
            var x = me.own + me.more + [Self.ln(mass < 1 ? 1 - mass : 0, 1e-6), Double(rivals.count), Double(first.confidence.rawValue), Self.ln(sound + 1), me.near[0] >= KorgCompression.sameSound ? 1 : 0, me.near[0], Double(able.count)]
            if let j = able.first ?? rivals.first {
                let it = signs[j]
                x += it.own + [far[j], Self.ln(me.peak / it.peak), me.own[3] - it.own[3]] + zip(me.spectrum, it.spectrum).map { $0 - $1 }
            } else { x += [Double](repeating: -99, count: 20) }
            return (me.pair, x + me.spectrum, i == agreed)
        }
    }

    /// The answer on which both methods agree by a strict rule, if there is one.
    private func agreed(_ signs: [Sign], _ sound: Double, _ floor: KorgNoiseFloor) -> Int? {
        // Shorter sounds say too little, and a near miss of the first method is no witness.
        guard sound >= 2000, first.confidence != .nearest else { return nil }
        let some = signs.indices.filter { signs[$0].weight >= 1e-4 }, good = some.filter { signs[$0].depth < KorgNoiseFloor.limit }, left = good.isEmpty ? some : good
        guard let i = left.first, let a = signs[i].answer, signs[i].ends >= 20 else { return nil }
        // What the noise floor rules out does not count, on either side.
        let near = zip([first.pair] + first.others, signs[i].near).filter { floor.depth($0.0) < KorgNoiseFloor.limit }.map(\.1)
        guard near.contains(where: { $0 >= 30 }), near.allSatisfy({ $0 >= KorgCompression.sameSound }) else { return nil }
        // Poles near the edge are those of a bass note, where a place some way off fits about as well. So there less may be left for
        // the others, and the hold has to be stronger.
        let isBass = a.kind == .complexPoles, all = left.reduce(0) { $0 + signs[$1].weight }
        let alike = left.filter { $0 == i || KorgSecondOpinion.likeness(codes, a.pair, signs[$0].pair) >= 22 }.reduce(0) { $0 + signs[$1].weight }
        // The hold has to be strong for the noise in this recording. In a plucked string hardly anything but the start counts, and
        // half the frames of a sound that dies away say nothing.
        let hold = signs[i].hold, noise = sqrt(a.spread.0) + sqrt(a.spread.2)
        return alike >= all * (isBass ? 0.97 : 0.95) && hold >= (isBass ? 0.04 : 0.01) && hold > noise * (a.body > 500 ? 15 : 40) ? i : nil
    }

    /// How the power of a sound is spread, in dB of the whole: below 20 Hz, then mostly by octaves.
    private static func spectrum(_ y: [Float]) -> [Double] {
        let half = window.count / 2, hop = max(1024, y.count / 200)
        var power = [Double](repeating: 0, count: half), re = power, im = power, at = 0
        re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
            var z = DSPDoubleSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
            func value(_ i: Int) -> Double { at + i < y.count ? Double(y[at + i]) * window[i] : 0 }
            repeat {
                for i in 0..<half { re[i] = value(2 * i); im[i] = value(2 * i + 1) }
                vDSP_fft_zripD(setup, &z, 1, 11, FFTDirection(FFT_FORWARD))
                power[0] += re[0] * re[0]
                for f in 1..<half { power[f] += re[f] * re[f] + im[f] * im[f] }
                at += hop
            } while at < y.count - half
        } }
        let all = power.reduce(1e-12, +)
        return zip(edges, edges.dropFirst()).map { 10 * log10(power[$0..<$1].reduce(0, +) / all + 1e-9) }
    }
    private static let setup = vDSP_create_fftsetupD(11, FFTRadix(kFFTRadix2))!, window = (0..<2048).map { 0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / 2048) }
    private static let edges = [0, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 768, 1024]

    /// Many small decision trees, each five questions deep. Their answers are added up.
    struct Table {
        static let shared = Table(trees), signs = 51, depth = 5
        /// For every sign the places where it is cut, then for every tree its questions (sign, place) and its answers.
        private var cuts: [[Float]] = [], questions: [(sign: Int, cut: Float)] = [], answers: [Double] = []
        init(_ text: String) {
            let b = [UInt8](Data(base64Encoded: text, options: .ignoreUnknownCharacters)!)
            var at = 0
            func two() -> UInt16 { defer { at += 2 }; return UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
            for _ in 0..<Self.signs { let n = Int(b[at]); at += 1; cuts.append((0..<n).map { _ in let low = UInt32(two()); return Float(bitPattern: low | UInt32(two()) << 16) }) }
            while at < b.count {
                // A place that is not there ends the tree early: both ways lead to the same answer.
                for _ in 0..<(1 << Self.depth - 1) { let s = Int(b[at]), c = Int(b[at + 1]); at += 2; questions.append((s, c < cuts[s].count ? cuts[s][c] : .infinity)) }
                for _ in 0..<(1 << Self.depth) { answers.append(Double(Int16(bitPattern: two())) / 32767) }
            }
        }
        var count: Int { answers.count >> Self.depth }
        func score(_ x: [Double]) -> Double {
            precondition(x.count == Self.signs)
            let inner = 1 << Self.depth - 1
            return (0..<count).reduce(0) { sum, t in
                var k = 0
                while k < inner { let q = questions[t * inner + k]; k = 2 * k + (Float(x[q.sign]) <= q.cut ? 1 : 2) }
                return sum + answers[t << Self.depth + k - inner]
            }
        }
    }
}
