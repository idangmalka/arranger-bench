import Foundation

/// Half-open frame range: `end` is the first frame after the loop.
public struct SampleLoop: Equatable, Sendable {
    public var start: Int
    public var end: Int
    public init(start: Int, end: Int) { self.start = start; self.end = end }
    public var length: Int { end - start }
}

/// One sample placed on the keyboard.
public struct Zone: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var sampleRate: Int
    /// One array (mono) or two of equal length (left, right).
    public var channels: [[Float]]
    public var root = 60
    /// Playback correction in cents.
    public var tune = 0
    public var low = 0
    public var high = 127
    public var velLow = 1
    public var velHigh = 127
    /// Korg's own per-zone level offset, -99...99. Kept so KMP files survive a round trip.
    public var korgLevel = 0
    public var loop: SampleLoop?
    public var detected: PitchEstimate?
    /// The file itself named a root key, so detection should not override it.
    public var rootFromFile = false

    public init(name: String, sampleRate: Int, channels: [[Float]]) {
        self.name = name; self.sampleRate = sampleRate; self.channels = channels
    }
    public var frames: Int { channels.first?.count ?? 0 }
    public var isStereo: Bool { channels.count == 2 }
    public var duration: Double { Double(frames) / Double(max(sampleRate, 1)) }
    public var mono: [Float] {
        guard isStereo else { return channels.first ?? [] }
        return zip(channels[0], channels[1]).map { ($0 + $1) / 2 }
    }
    public var peak: Float { channels.joined().reduce(0) { max($0, abs($1)) } }

    /// The loop if it lies inside the audio, else nil.
    public var validLoop: SampleLoop? {
        guard let l = loop, l.start >= 0, l.end <= frames, l.length > 1 else { return nil }
        return l
    }
}

public struct Multisample: Equatable, Sendable {
    public var name: String
    public var zones: [Zone]
    public init(name: String, zones: [Zone] = []) { self.name = name; self.zones = zones }
}

// MARK: - Editing

public extension Zone {
    /// Uses the detected pitch as the root key and tunes out the remainder.
    mutating func applyDetectedPitch() {
        guard let d = detected else { return }
        root = d.note
        tune = -d.cents
    }

    mutating func gain(db: Double) {
        let g = Float(pow(10, db / 20))
        for c in channels.indices { for i in channels[c].indices { channels[c][i] *= g } }
    }

    mutating func normalize(toDb target: Double = -0.3) {
        let p = peak
        guard p > 0 else { return }
        gain(db: target - 20 * log10(Double(p)))
    }

    /// Loudest 50 ms RMS, which tracks perceived power better than the whole-file average.
    var loudnessDb: Double {
        let x = mono, w = max(1, sampleRate / 20)
        var best = 0.0, i = 0
        while i < x.count {
            let s = x[i..<min(i + w, x.count)]
            best = max(best, s.reduce(0.0) { $0 + Double($1 * $1) } / Double(s.count))
            i += w
        }
        return best > 0 ? 10 * log10(best) : -.infinity
    }

    mutating func trim(_ range: Range<Int>) {
        let r = range.clamped(to: 0..<frames)
        guard r.count > 1 else { return }
        channels = channels.map { Array($0[r]) }
        if let l = loop {
            let moved = SampleLoop(start: l.start - r.lowerBound, end: l.end - r.lowerBound)
            loop = moved.start >= 0 && moved.end <= frames ? moved : nil
        }
    }

    /// Removes leading silence. A 1 ms pre-roll keeps the transient intact.
    mutating func trimAttack(thresholdDb: Double = -48) {
        let limit = peak * Float(pow(10, thresholdDb / 20))
        guard limit > 0 else { return }
        let first = (0..<frames).first { i in channels.contains { abs($0[i]) > limit } } ?? 0
        trim(max(0, first - sampleRate / 1000)..<frames)
    }

    mutating func fadeIn(ms: Double) { fade(ms, atStart: true) }
    mutating func fadeOut(ms: Double) { fade(ms, atStart: false) }
    private mutating func fade(_ ms: Double, atStart: Bool) {
        let n = min(frames, Int(ms / 1000 * Double(sampleRate)))
        guard n > 0 else { return }
        for c in channels.indices {
            for i in 0..<n { channels[c][atStart ? i : frames - 1 - i] *= Float(i) / Float(n) }
        }
    }

    /// Finds a sustain loop whose two ends match best. Returns false if the sound is too short or too unlike itself.
    @discardableResult
    mutating func autoLoop() -> Bool {
        let x = mono
        let w = clamp(sampleRate / 100, 64, 1024)
        let end = Int(Double(x.count) * 0.85)
        let lo = max(w, Int(Double(x.count) * 0.25)), hi = end - max(w, sampleRate / 20)
        guard hi > lo, end + w <= x.count else { return false }

        func score(_ s: Int) -> Float {
            var xy: Float = 0, xx: Float = 1e-9, yy: Float = 1e-9
            for k in -w..<w { let a = x[s + k], b = x[end + k]; xy += a * b; xx += a * a; yy += b * b }
            // Correlation alone would accept a level jump, so scale by how close the two levels are.
            return xy / (xx * yy).squareRoot() * (min(xx, yy) / max(xx, yy)).squareRoot()
        }
        var best = (s: lo, v: -Float.infinity)
        let step = max(1, (hi - lo) / 4000)
        for s in stride(from: lo, to: hi, by: step) { let v = score(s); if v > best.v { best = (s, v) } }
        for s in max(lo, best.s - step)...min(hi, best.s + step) { let v = score(s); if v > best.v { best = (s, v) } }
        guard best.v > 0.8 else { return false }
        loop = SampleLoop(start: best.s, end: end)
        return true
    }

    /// Blends the audio before the loop start into the loop end, hiding the seam.
    mutating func crossfadeLoop(ms: Double = 20) {
        guard let l = validLoop else { return }
        let n = min(Int(ms / 1000 * Double(sampleRate)), l.length / 2, l.start)
        guard n > 1 else { return }
        for c in channels.indices {
            let src = channels[c]
            for i in 0..<n {
                let t = Float(i + 1) / Float(n)
                channels[c][l.end - n + i] = src[l.end - n + i] * (1 - t) + src[l.start - n + i] * t
            }
        }
    }
}

public extension Multisample {
    /// Splits the keyboard halfway between neighbouring root keys, separately for each velocity layer.
    mutating func autoMap() {
        for (_, idx) in layers() {
            let sorted = idx.sorted { zones[$0].root < zones[$1].root }
            var low = 0
            for (n, i) in sorted.enumerated() {
                // Zones sharing a root cannot both be reached; stack them on successive keys.
                let next = n + 1 < sorted.count ? (zones[i].root + zones[sorted[n + 1]].root) / 2 : 127
                zones[i].low = min(low, 127)
                zones[i].high = clamp(next, zones[i].low, 127)
                low = zones[i].high + 1
            }
        }
        zones.sort { ($0.velLow, $0.low) < ($1.velLow, $1.low) }
    }

    /// Drum mode: one sample per key, upwards from `start`, each at its original pitch.
    mutating func mapDrums(from start: Int = 36) {
        for i in zones.indices {
            let k = min(start + i, 127)
            zones[i].low = k; zones[i].high = k; zones[i].root = k; zones[i].tune = 0
        }
    }

    /// Zone indices grouped by velocity range, softest first.
    func layers() -> [(range: ClosedRange<Int>, indices: [Int])] {
        var out: [(ClosedRange<Int>, [Int])] = []
        for i in zones.indices {
            let r = zones[i].velLow...max(zones[i].velLow, zones[i].velHigh)
            if let k = out.firstIndex(where: { $0.0 == r }) { out[k].1.append(i) } else { out.append((r, [i])) }
        }
        return out.sorted { ($0.0.lowerBound, $0.0.upperBound) < ($1.0.lowerBound, $1.0.upperBound) }
            .map { (range: $0.0, indices: $0.1) }
    }

    /// Turns samples that share a root key into velocity layers, ordered quietest to loudest.
    mutating func layerByLoudness() {
        let groups = Dictionary(grouping: zones.indices, by: { zones[$0].root })
        for idx in groups.values {
            let s = idx.sorted { zones[$0].loudnessDb < zones[$1].loudnessDb }
            for (n, i) in s.enumerated() {
                zones[i].velLow = n * 127 / s.count + 1
                zones[i].velHigh = (n + 1) * 127 / s.count
            }
        }
        autoMap()
    }
}
