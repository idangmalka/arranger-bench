import Accelerate
import Foundation

/// Puts a loop that was cut into slices back together.
public enum SliceLoop {
    /// The slices one after the other, in the order given. Nil if they do not fit: fewer than two, an empty one, or mixed rates or channels.
    /// Where one slice does not run smoothly into the next, the last 2 ms before the seam bend towards the start of the next slice.
    /// The start itself is never changed, because a drum hit sits there. A seam into a hit is left alone: its jump belongs to the sound.
    public static func join(_ slices: [Zone]) -> Zone? {
        guard slices.count > 1, let f = slices.first, !f.channels.isEmpty,
              slices.allSatisfy({ s in s.frames > 0 && s.sampleRate == f.sampleRate && s.channels.count == f.channels.count && s.channels.allSatisfy { $0.count == s.frames } }) else { return nil }
        let title = RecordingName(RecordingName.split(f.name)?.stem ?? f.name).title
        var out = Zone(name: title.isEmpty ? "Rebuilt" : "\(title) Rebuilt", sampleRate: f.sampleRate, channels: []), seams: [Int] = [], total = 0
        for s in slices { total += s.frames; seams.append(total) }
        let wide = max(1, f.sampleRate / 500)
        for c in f.channels.indices {
            var x: [Float] = []
            x.reserveCapacity(total)
            for s in slices { x += s.channels[c] }
            let top = vDSP.maximumMagnitude(x)
            for (n, at) in seams.dropLast().enumerated() {
                let before = min(wide, slices[n].frames / 2), after = min(wide, slices[n + 1].frames / 2)
                guard before > 1, after > 1 else { continue }
                // Where the sound was heading, against where it goes on.
                let jump = x[at] - x[at - 1]
                var usual: Float = 0
                for i in (at - before + 1)..<at { usual = max(usual, abs(x[i] - x[i - 1])) }
                for i in (at + 1)..<(at + after) { usual = max(usual, abs(x[i] - x[i - 1])) }
                guard abs(jump) > usual else { continue }
                // Twice as loud as what came before is a hit.
                guard vDSP.maximumMagnitude(x[at..<(at + after)]) < 2 * vDSP.maximumMagnitude(x[(at - before)..<at]) else { continue }
                for i in 0..<before { x[at - 1 - i] = min(max(x[at - 1 - i] + jump * (1 - Float(i) / Float(before)), -top), top) }
            }
            out.channels.append(x)
        }
        return out
    }
}

public extension Catalog {
    /// True if every slice is there exactly once, with both sides or none, so that `SliceLoop.join` gives the whole loop.
    /// False too if a partner was only a probable one, because a wrong side would be built into the loop.
    func canRebuild(_ group: RecordingGroup) -> Bool {
        guard group.kind == .slices, group.members.count > 1, group.missing.isEmpty else { return false }
        let r = group.members.map { recordings[$0] }
        let numbers = r.compactMap(\.slice).sorted()
        return numbers.count == r.count && zip(numbers, numbers.dropFirst()).allSatisfy { $1 == $0 + 1 } && Set(r.map(\.rate)).count == 1 && Set(r.map(\.isStereo)).count == 1 && r.allSatisfy { $0.pairing != .otherSideMissing && $0.pairing != .probablePair }
    }
}
