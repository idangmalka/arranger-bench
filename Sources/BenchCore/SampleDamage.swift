import Foundation

/// Finds single bits that were flipped in 16-bit audio long after it was recorded. They sound like crackle.
public enum SampleDamage {
    /// With this many suspicious frames a recording is worth a warning. Clean ones nearly always stay below it, but a click
    /// or a cut-off top that happens to be one bit in size cannot be told from damage. So a warning must say “may be”.
    public static let limit = 15

    /// Counts the frames that stick out of their surroundings and fit in again with one bit turned back.
    /// Damage hides in loud noise, and a flipped low bit is too small to see, so this is less than the true number.
    public static func suspiciousFrames(_ x: [Float]) -> Int {
        guard x.count > 40 else { return 0 }
        var now = x.map { Int16(clamp(($0.isFinite ? $0 * 32768 : 0).rounded(), -32768, 32767)) }, spikes: [Int: Spike] = [:]
        // A second and third look, because one bad frame can hide the one beside it.
        for _ in 0..<3 {
            let more = now.withUnsafeMutableBufferPointer { out in Array(out).withUnsafeBufferPointer { mend(out, $0) } }
            spikes.merge(more) { $1.oneBit ? $1 : $0 }
            if !more.contains(where: \.value.oneBit) { break }
        }
        return spikes.values.filter(\.oneBit).count - repeats(spikes)
    }

    /// A frame that sticks out, how far, and whether one bit turned back would mend it.
    private struct Spike { var size: Double, oneBit: Bool }

    /// How many of the frames one bit would mend have a like one at the same distance before and after them. Those are
    /// pulses in the sound itself, because damage falls anywhere.
    private static func repeats(_ spikes: [Int: Spike]) -> Int {
        let at = spikes.keys.sorted()
        return at.indices.filter { k in
            let me = spikes[at[k]]!
            func like(_ i: Int) -> Bool { spikes[i].map { (0.5...2).contains($0.size / me.size) } ?? false }
            // A sound can have several pulses in each period.
            return me.oneBit && (1...4).contains { m in
                guard k + m < at.count, like(at[k + m]) else { return false }
                let d = at[k + m] - at[k], slack = 1 + d / 100
                return ((at[k] - d - slack)...(at[k] - d + slack)).contains(where: like)
            }
        }.count
    }

    private static func mend(_ out: UnsafeMutableBufferPointer<Int16>, _ x: UnsafeBufferPointer<Int16>) -> [Int: Spike] {
        /// How far frame `i`, plus `more`, lies from a smooth curve through its three neighbours on each side.
        func off(_ i: Int, _ more: Double = 0) -> Double { abs(bend(i) + more) }
        func bend(_ i: Int) -> Double {
            let a = Int(x[i - 1]) + Int(x[i + 1]), b = Int(x[i - 2]) + Int(x[i + 2]), c = Int(x[i - 3]) + Int(x[i + 3])
            return Double(Int(x[i]) * 20 - 15 * a + 6 * b - c) / 20
        }
        /// How far frame `i` lies from where the three frames on one side lead.
        func offSide(_ i: Int, _ d: Int) -> Double { abs(Double(Int(x[i]) - 3 * Int(x[i + d]) + 3 * Int(x[i + 2 * d]) - Int(x[i + 3 * d]))) }
        /// Whether the next two frames on one side are a flat top.
        func cutOff(_ i: Int, _ d: Int, _ r: Double) -> Bool {
            let a = Int(x[i + d]), b = Int(x[i + 2 * d]), before = a - Int(x[i]), after = b - Int(x[i + 3 * d])
            return Double(abs(a - b)) < r / 8 && before.signum() == after.signum() && Double(min(abs(before), abs(after))) > r / 4
        }
        var found: [Int: Spike] = [:]
        for i in 20..<(x.count - 20) {
            let r = off(i)
            // 12 times the least that counts as normal below.
            guard r >= 48, off(i - 1) <= r, off(i + 1) <= r else { continue }
            // At a corner in the sound, such as where a clipped wave turns flat, the frame still follows one of its sides.
            // On a short flat top it lies in line with its neighbours.
            guard offSide(i, -1) > r / 2, offSide(i, 1) > r / 2, abs(Double(2 * Int(x[i]) - Int(x[i - 1]) - Int(x[i + 1]))) > r else { continue }
            // A top that is too low, but still the top, was cut off by clipping.
            func above(_ j: Int) -> Double { Double(Int(x[j]) - Int(x[i])) * (bend(i) < 0 ? 1 : -1) }
            guard above(i - 2) > r / 4 || above(i + 2) > r / 4 else { continue }
            // Nor is it the frame's fault if the two beside it were cut off.
            guard !cutOff(i, -1, r), !cutOff(i, 1, r) else { continue }
            // Three quarters of the frames around must lie at least 12 times closer. Most sounds fail this at once.
            var rough = 0
            for j in 3...16 {
                if off(i - j) > r / 12 - 4 { rough += 1 }
                if off(i + j) > r / 12 - 4 { rough += 1 }
                if rough > 6 { break }
            }
            guard rough <= 6 else { continue }
            let normal = (3...16).flatMap { [off(i - $0), off(i + $0)] }.sorted()[21] + 4
            // The step each bit makes when it is turned back, and the one that fits best.
            let step = (0..<16).map { Double(Int(x[i] ^ Int16(bitPattern: 1 << UInt16($0))) - Int(x[i])) }.min { off(i, $0) < off(i, $1) }!
            // The neighbours must fit in again as well. At a steep edge in the sound itself they do not.
            guard off(i, step) < 3 * normal, off(i - 1, -0.75 * step) < 6 * normal, off(i + 1, -0.75 * step) < 6 * normal else { found[i] = Spike(size: bend(i), oneBit: false); continue }
            out[i] = Int16(Int(x[i]) + Int(step)); found[i] = Spike(size: bend(i), oneBit: true)
        }
        return found
    }
}
