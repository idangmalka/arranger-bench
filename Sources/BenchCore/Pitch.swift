import Accelerate
import Foundation

public struct PitchEstimate: Equatable, Sendable, Codable {
    public var frequency: Double
    /// 0...1. Below `PitchDetector.threshold` the sound has no clear pitch and no estimate is returned.
    public var confidence: Double
    public init(frequency: Double, confidence: Double) { self.frequency = frequency; self.confidence = confidence }
    private var exact: Double { 69 + 12 * log2(frequency / 440) }
    var isUsable: Bool { frequency.isFinite && frequency > 0.01 && frequency < 1e6 && (0...1).contains(confidence) }
    public var note: Int { clamp(Int(exact.rounded()), 0, 127) }
    /// Worth checking by ear: bells, toms and noisy sounds can fool any detector.
    public var isUncertain: Bool { confidence < 0.9 }
    /// How far the sound is from `note`; positive is sharp.
    public var cents: Int { clamp(Int(((exact - exact.rounded()) * 100).rounded()), -50, 50) }
}

/// Fundamental detection with the YIN difference function, taking the median over several windows.
public enum PitchDetector {
    public static let threshold = 0.75
    static let minHz = 25.0, maxHz = 4500.0

    public static func detect(_ x: [Float], sampleRate: Int) -> PitchEstimate? {
        let sr = Double(sampleRate)
        guard sampleRate > 0, x.count > 256 else { return nil }
        // Skip the attack: hammer and pluck noise has no stable pitch.
        let peakAt = Int(vDSP.indexOfMaximum(vDSP.absolute(x)).0)
        let begin = min(peakAt + Int(sr * 0.03), x.count / 3)
        // Ignore the silence after a short note, or most windows would have nothing to measure.
        let hop = max(1, sampleRate / 100)
        let env = stride(from: 0, to: x.count, by: hop).map { vDSP.rootMeanSquare(x[$0..<min($0 + hop, x.count)]) }
        let floor = (env.max() ?? 0) * 0.01
        let finish = min(x.count, ((env.lastIndex { $0 > floor } ?? env.count - 1) + 1) * hop)
        let body = finish - begin
        let maxTau = min(Int(sr / minHz), body / 3)
        let window = min(max(2 * maxTau, 2048), body - maxTau - 1)
        guard maxTau > 8, window > 64 else { return nil }

        let room = min(body - window - maxTau - 1, Int(sr * 2))
        let count = room > window / 2 ? 9 : 1
        var found: [PitchEstimate] = []
        for k in 0..<count {
            let at = begin + (count > 1 ? room * k / (count - 1) : 0)
            if let e = yin(x, at, window, maxTau, sr) { found.append(e) }
        }
        let good = found.filter { $0.confidence >= threshold }.sorted { $0.frequency < $1.frequency }
        guard !good.isEmpty, good.count * 2 >= count else { return nil }
        let mid = good[good.count / 2]
        // Noise can pass one window by chance; real pitch agrees across most of them.
        let agree = good.filter { abs(1200 * log2($0.frequency / mid.frequency)) < 60 }
        guard agree.count * 2 >= count else { return nil }
        return PitchEstimate(frequency: mid.frequency,
                             confidence: agree.map(\.confidence).reduce(0, +) / Double(agree.count))
    }

    private static func yin(_ x: [Float], _ at: Int, _ w: Int, _ maxTau: Int, _ sr: Double) -> PitchEstimate? {
        var d = [Float](repeating: 0, count: maxTau + 1)
        x.withUnsafeBufferPointer { p in
            let a = p.baseAddress! + at
            for tau in 1...maxTau { vDSP_distancesq(a, 1, a + tau, 1, &d[tau], vDSP_Length(w)) }
        }
        var energy: Float = 0
        x.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + at, 1, &energy, vDSP_Length(w)) }
        guard energy / Float(w) > 1e-9 else { return nil }

        var norm = [Float](repeating: 1, count: maxTau + 1), sum: Float = 0
        for tau in 1...maxTau { sum += d[tau]; norm[tau] = sum > 0 ? d[tau] * Float(tau) / sum : 1 }

        let minTau = max(2, Int(sr / maxHz))
        guard minTau < maxTau - 1 else { return nil }
        var tau = minTau, trust = 1.0
        /// The depth of a dip between samples: a short period rarely falls exactly on one.
        func depth(_ t: Int) -> Float {
            let a = norm[t - 1], b = norm[t], c = norm[t + 1], curve = a - 2 * b + c
            return b <= a && b <= c && curve > 0 ? b - (a - c) * (a - c) / (8 * curve) : b
        }
        while tau < maxTau, depth(tau) >= 0.12 { tau += 1 }
        if tau < maxTau {
            // Take the bottom of the whole dip; noise makes small false bottoms on the way down.
            var end = tau
            while end + 1 < maxTau, norm[end + 1] < 0.15 { end += 1 }
            tau = (tau...end).min { norm[$0] < norm[$1] }!
        } else {
            // No clean dip. Among similar candidates the shortest period is the likeliest: longer ones are its multiples.
            let low = norm[minTau..<maxTau].min()!
            tau = (minTau..<maxTau).first { norm[$0] <= low + 0.1 && norm[$0] <= norm[$0 - 1] && norm[$0] <= norm[$0 + 1] }
                ?? (minTau..<maxTau).min { norm[$0] < norm[$1] }!
            trust = 0.93
        }

        func refine(_ t: Int) -> Double {
            guard t > 1, t < maxTau else { return Double(t) }
            let a = Double(d[t - 1]), b = Double(d[t]), c = Double(d[t + 1]), den = a - 2 * b + c
            return den > 0 ? Double(t) + clamp((a - c) / (2 * den), -0.5, 0.5) : Double(t)
        }
        // A high note spans few samples per period, so measure across several periods for precision.
        var period = refine(tau)
        var mult = 2.0
        while mult <= 8, period * mult < Double(maxTau - 2) {
            let guess = Int((period * mult).rounded())
            let near = (max(2, guess - 1)...min(maxTau - 1, guess + 1)).min { d[$0] < d[$1] }!
            guard norm[near] < norm[tau] + 0.1 else { break }
            period = refine(near) / mult
            mult *= 2
        }
        return PitchEstimate(frequency: sr / period, confidence: trust * Double(clamp(1 - norm[tau], 0, 1)))
    }
}
