import Foundation

/// Korg banks write a loop's end in three ways: as the first frame after the loop, as its last frame, or as the length of a
/// recording that repeats the first two frames of the loop at its end. Nothing in the file says which, so the sound decides.
public enum LoopEnd {
    /// The loop whose seam fits best, or nil if none is stored or it cannot be used. Give both sides of a stereo recording at
    /// once, so that they share one loop. `start` 0 means that no loop is stored.
    public static func best(start: Int, storedEnd: Int, channels: [[Float]]) -> SampleLoop? {
        let frames = channels.map(\.count).min() ?? 0
        guard start > 0, storedEnd > start, storedEnd <= frames + 2 else { return nil }
        // The usual reading comes first, so it wins when there is nothing to choose by, as in silence.
        let usual = storedEnd < frames ? storedEnd + 1 : frames
        // With next to nothing before the loop there is no seam to judge.
        guard start >= 8, usual - start >= 8 else { return usual - start > 1 ? SampleLoop(start: start, end: usual) : nil }
        guard var out = best(start: start, ends: [usual, min(storedEnd, frames)], channels: channels) else { return nil }
        // The third form is rare. A loop that never fitted well must not lose two frames, and with them its pitch, by chance.
        // So the seam there has to be clearly better, and better than one frame to either side.
        let third = frames - 2
        if storedEnd >= frames, third - 1 - start >= 8 {
            let s = seam(start, third, channels)
            if s < 0.5 * seam(start, out.end, channels), s < seam(start, third - 1, channels), s < seam(start, third + 1, channels) { out.end = third }
        }
        return out
    }

    /// The end with the smallest seam, the first of them if several are equal.
    static func best(start: Int, ends: [Int], channels: [[Float]]) -> SampleLoop? {
        let frames = channels.map(\.count).min() ?? 0
        return ends.filter { start > 0 && $0 <= frames && $0 - start > 1 }.map { (end: $0, seam: seam(start, $0, channels)) }
            .min { $0.seam < $1.seam }.map { SampleLoop(start: start, end: $0.end) }
    }

    /// How much the sound before the loop's end differs from the sound before its start. Zero when the jump back cannot be heard.
    /// The nearest frames count most, because a crossfade makes the two sides alike only step by step.
    private static func seam(_ start: Int, _ end: Int, _ channels: [[Float]]) -> Double {
        var sum = 0.0, all = 0.0, weight = 1.0
        for i in 1...min(256, start, end - start) {
            for c in channels { let d = Double(c[end - i] - c[start - i]); sum += weight * d * d }
            all += weight; weight *= 0.7
        }
        return sum / all
    }
}
