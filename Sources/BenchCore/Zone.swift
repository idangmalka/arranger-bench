import Accelerate
import AVFoundation
import Foundation

/// Half-open frame range: `end` is the first frame after the loop.
public struct SampleLoop: Equatable, Sendable, Codable {
    public var start: Int
    public var end: Int
    public init(start: Int, end: Int) { self.start = start; self.end = end }
    public var length: Int { end - start }
}

/// One sample placed on the keyboard.
public struct Zone: Identifiable, Equatable, Sendable, Codable {
    public var id = UUID()
    public var name: String
    public var sampleRate: Int
    /// One array (mono) or two of equal length (left, right).
    public var channels: [[Float]] = []
    public var root = 60
    /// Playback correction in cents.
    public var tune = 0
    public var low = 0
    public var high = 127
    public var velLow = 1
    public var velHigh = 127
    /// Korg's own per-zone level offset, -99...99. Kept so KMP files survive a round trip.
    public var korgLevel = 0
    /// Plays at its original pitch on every key it covers.
    public var fixedPitch = false
    public var loop: SampleLoop?
    public var detected: PitchEstimate?
    /// The file itself named a root key, so detection should not override it.
    public var rootFromFile = false

    /// Audio is stored beside the project file, not inside it.
    enum CodingKeys: String, CodingKey {
        case id, name, sampleRate, root, tune, low, high, velLow, velHigh, korgLevel, fixedPitch, loop, detected, rootFromFile
    }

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
    public var peak: Float { channels.map { $0.isEmpty ? 0 : vDSP.maximumMagnitude($0) }.max() ?? 0 }

    /// One channel to measure pitch and loops on. When the two sides cancel each other, the left side stands in for the mix.
    public var forAnalysis: [Float] {
        let m = mono
        guard isStereo, !m.isEmpty, vDSP.maximumMagnitude(m) < 0.25 * peak else { return m }
        return vDSP.maximumMagnitude(channels[0]) >= vDSP.maximumMagnitude(channels[1]) ? channels[0] : channels[1]
    }

    /// The loop if it lies inside the audio, else nil.
    public var validLoop: SampleLoop? {
        guard let l = loop, l.start >= 0, l.end <= frames, l.length > 1 else { return nil }
        return l
    }
}

public struct Multisample: Equatable, Sendable, Codable {
    /// The name of a multisample nobody has named yet.
    public static let unnamed = "New Multisample"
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
        channels = channels.map { vDSP.multiply(g, $0) }
    }

    mutating func normalize(toDb target: Double = -0.3) {
        let p = peak
        guard p > 0 else { return }
        gain(db: target - 20 * log10(Double(p)))
    }

    /// Loudest 50 ms RMS, which tracks perceived power better than the whole-file average.
    var loudnessDb: Double {
        let w = max(1, sampleRate / 20)
        var best = 0.0, i = 0
        while i < frames {
            // Average the power of the sides, not their sum, which can cancel out.
            best = max(best, channels.map { Double(vDSP.meanSquare($0[i..<min(i + w, frames)])) }.reduce(0, +) / Double(channels.count))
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

    /// Finds a sustain loop whose two ends match best, and returns the match (1 is perfect), or nil if nothing fits.
    /// Imperfect joins are crossfaded, so the result does not click.
    @discardableResult
    mutating func autoLoop() -> Double? {
        let x = forAnalysis, w = clamp(sampleRate / 100, 64, 1024), hop = max(1, sampleRate / 100)
        guard x.count > 8 * w else { return nil }
        // The sustain runs from just after the loudest moment to where the sound starts to die away.
        let env = stride(from: 0, to: x.count - hop, by: hop).map { Double(vDSP.rootMeanSquare(x[$0..<$0 + hop])) }
        guard let top = env.max(), top > 1e-5, let peakAt = env.firstIndex(of: top) else { return nil }
        let first = min(max(w, (peakAt + 3) * hop), x.count / 4)
        let tail = env.lastIndex { $0 > top * 0.03 } ?? env.count - 1
        var stop = min((tail + 1) * hop, x.count - w - 1)
        // Step back over a release: the point where the level falls much faster than in the body.
        if tail > 40 {
            let mid = env[(tail / 2 - 5)..<(tail / 2 + 5)].reduce(0, +) / 10
            let early = env[(tail / 4 - 5)..<(tail / 4 + 5)].reduce(0, +) / 10
            let expected = min(1, mid / max(early, 1e-9)) * mid
            if let ok = env[..<(tail + 1)].lastIndex(where: { $0 > expected * 0.7 }) { stop = min(stop, max(first + 4 * w, (ok - 1) * hop)) }
        }
        // A loop that is not a whole number of cycles plays at a different pitch from the attack.
        let pitch = PitchDetector.detect(x, sampleRate: sampleRate)
        let period = pitch.flatMap { $0.isUncertain ? nil : Double(sampleRate) / $0.frequency }
        var shortest = max(2 * w, sampleRate / 20)
        guard stop - first > shortest else { return nil }
        if let period { shortest = max(shortest, min(Int(3 * period), (stop - first) / 2)) }

        return x.withUnsafeBufferPointer { p -> (Int, Int, Double)? in
            let base = p.baseAddress!
            func match(_ s: Int, _ e: Int) -> Float {
                var xy: Float = 0, xx: Float = 0, yy: Float = 0
                vDSP_dotpr(base + s - w, 1, base + e - w, 1, &xy, vDSP_Length(2 * w))
                vDSP_svesq(base + s - w, 1, &xx, vDSP_Length(2 * w))
                vDSP_svesq(base + e - w, 1, &yy, vDSP_Length(2 * w))
                guard xx > 1e-9, yy > 1e-9 else { return 0 }
                // Correlation alone would accept a level jump, so scale by how close the two levels are.
                return xy / (xx * yy).squareRoot() * (min(xx, yy) / max(xx, yy)).squareRoot()
            }
            var best = (s: 0, e: 0, v: -Float.infinity, raw: Float(0))
            for part in [1.0, 0.9, 0.75, 0.6] {
                let e = first + Int(Double(stop - first) * part), hi = e - shortest
                guard hi > first else { continue }
                func consider(_ s: Int) {
                    let m = match(s, e)
                    // Longer loops sound less static, so they win near-ties.
                    let v = m + 0.03 * Float(e - s) / Float(stop - first)
                    if v > best.v { best = (s, e, v, m) }
                }
                if let period {
                    let few = max(1, Int((Double(shortest) / period).rounded(.up))), many = Int(Double(e - first) / period)
                    guard many >= few else { continue }
                    /// How far a loop of `n` cycles may miss before it is about 3 cents out.
                    func slack(_ n: Int) -> Int { max(1, min(Int(period / 8), Int(Double(n) * period * 0.0017))) }
                    var chosen = 0
                    for n in stride(from: few, through: many, by: max(1, (many - few) / 600)) {
                        let at = e - Int((Double(n) * period).rounded()), was = best.v
                        for d in [-1.0, -0.5, 0, 0.5, 1] { let s = at + Int(d * Double(slack(n))); if s >= first, s < hi { consider(s) } }
                        if best.v > was { chosen = n }
                    }
                    if best.e == e, chosen > 0 {
                        let at = e - Int((Double(chosen) * period).rounded()), k = slack(chosen)
                        for s in max(first, at - k)...max(first, min(hi, at + k)) { consider(s) }
                    }
                    continue
                }
                let step = max(1, (hi - first) / 3000)
                for s in stride(from: first, to: hi, by: step) { consider(s) }
                if best.e == e { let c = best.s; for s in max(first, c - step)...min(hi, c + step) { consider(s) } }
            }
            return best.raw > 0.75 ? (best.s, best.e, Double(best.raw)) : nil
        }.map { s, e, score in
            loop = SampleLoop(start: s, end: e)
            if score < 0.985 { crossfadeLoop(ms: 30) }
            return score
        }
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
    /// Splits the keyboard halfway between neighbouring root keys.
    /// Layers with separate velocity ranges are each split on their own; otherwise all zones share one split.
    mutating func autoMap() {
        let ls = layers()
        let separate = zip(ls, ls.dropFirst()).allSatisfy { $0.range.upperBound < $1.range.lowerBound }
        if separate { for l in ls { split(l.indices) } } else { splitByRoot() }
        zones.sort { ($0.velLow, $0.low) < ($1.velLow, $1.low) }
    }

    private mutating func split(_ idx: [Int]) {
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

    /// Gives every zone with the same root the same keys.
    private mutating func splitByRoot() {
        let roots = Set(zones.map(\.root)).sorted()
        var low = 0
        for (n, r) in roots.enumerated() {
            let high = n + 1 < roots.count ? (r + roots[n + 1]) / 2 : 127
            for i in zones.indices where zones[i].root == r { zones[i].low = low; zones[i].high = high }
            low = high + 1
        }
    }

    /// True when the key ranges are exactly what `autoMap` would produce, so mapping again loses nothing.
    var isAutoMapped: Bool { var m = self; m.autoMap(); return Set(m.zones.map { [$0.root, $0.low, $0.high] }) == Set(zones.map { [$0.root, $0.low, $0.high] }) }

    /// Adds samples without disturbing a map made by hand. Returns those that found no room.
    mutating func add(_ new: [Zone]) -> [Zone] {
        guard !new.isEmpty else { return [] }
        let pitched = new.filter { $0.detected != nil || $0.rootFromFile }
        if zones.isEmpty {
            zones = new
            if pitched.count * 2 < new.count { return mapDrums() }
            autoMap()
            return []
        }
        if pitched.count == new.count, isAutoMapped { zones += new; autoMap(); return [] }
        var free = Set(0...127)
        for z in zones { free.subtract(z.low...max(z.low, z.high)) }
        var left: [Zone] = []
        for var z in new {
            let hasPitch = z.detected != nil || z.rootFromFile
            if hasPitch, free.contains(z.root) {
                while z.low < z.root, !Set(z.low...z.root).isSubset(of: free) { z.low += 1 }
                while z.high > z.root, !Set(z.root...z.high).isSubset(of: free) { z.high -= 1 }
            } else if !hasPitch, let k = (36...127).first(where: free.contains) ?? (0..<36).last(where: free.contains) {
                z.low = k; z.high = k; z.root = k
            } else { left.append(z); continue }
            free.subtract(z.low...z.high)
            zones.append(z)
        }
        return left
    }

    /// Drum mode: one sample per key, from C2 up and then down from B1, each at its original pitch.
    /// Takes out and returns the samples for which no key was left.
    @discardableResult
    mutating func mapDrums() -> [Zone] {
        let keys = Array(36...127) + (0..<36).reversed()
        let left = Array(zones.dropFirst(keys.count))
        zones = Array(zones.prefix(keys.count))
        for (i, k) in zip(zones.indices, keys) { zones[i].low = k; zones[i].high = k; zones[i].root = k; zones[i].tune = 0 }
        return left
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
    mutating func layerByLoudness() throws {
        let groups = Dictionary(grouping: zones.indices, by: { zones[$0].root })
        if let big = groups.first(where: { $0.value.count > 127 }) {
            throw FormatError("\(big.value.count) samples share the root key \(noteName(big.key)). At most 127 can be layered; set their root keys first.")
        }
        for idx in groups.values {
            let loud = Dictionary(uniqueKeysWithValues: idx.map { ($0, zones[$0].loudnessDb) })
            for (n, i) in idx.sorted(by: { loud[$0]! < loud[$1]! }).enumerated() {
                zones[i].velLow = n * 127 / idx.count + 1
                zones[i].velHigh = (n + 1) * 127 / idx.count
            }
        }
        splitByRoot()
        zones.sort { ($0.low, $0.velLow) < ($1.low, $1.velLow) }
    }

    /// Bytes of 16-bit audio this will use in the keyboard.
    var sampleBytes: Int { zones.reduce(0) { $0 + $1.frames * $1.channels.count * 2 } }
}

public extension Zone {
    /// Converts to another sample rate, moving the loop with the audio.
    func resampled(to rate: Int) throws -> Zone {
        guard rate != sampleRate, frames > 0 else { return self }
        guard sampleRate > 0, rate > 0, Double(frames) * Double(rate) / Double(sampleRate) < 4e9, frames < 1 << 31 else {
            throw FormatError("“\(name)” has an unusable sample rate of \(sampleRate) Hz.")
        }
        guard let from = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1) else {
            throw FormatError("“\(name)” has an unusable sample rate of \(sampleRate) Hz.")
        }
        let ratio = Double(rate) / Double(sampleRate)
        var out = self
        // A loop of a few cycles goes out of tune when its length is rounded, so it is written out several times first.
        if let l = validLoop {
            func off(_ n: Int) -> Double { let x = Double(l.length * n) * ratio; return abs(1200 * log2(max(1, x.rounded()) / x)) }
            let n = (1...32).first { off($0) < 1 } ?? (1...32).min { off($0) < off($1) }!
            if off(1) > 3, n > 1 {
                out.channels = channels.map { x in Array(x[..<l.end]) + (1..<n).flatMap { _ in x[l.start..<l.end] } + x[l.end...] }
                out.loop = SampleLoop(start: l.start, end: l.start + l.length * n)
            }
        }
        let frames = out.frames, channels = out.channels, loop = out.loop, count = Int((Double(frames) * ratio).rounded())
        out.channels = try channels.map { x in
            guard let c = AVAudioConverter(from: from, to: to),
                  let src = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(x.count)),
                  let dst = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(count + 4096)) else {
                throw FormatError("“\(name)” could not be converted to \(rate) Hz.")
            }
            c.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            src.frameLength = AVAudioFrameCount(x.count)
            x.withUnsafeBufferPointer { src.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
            var fed = false, err: NSError?
            c.convert(to: dst, error: &err) { _, status in
                if fed { status.pointee = .endOfStream; return nil }
                fed = true; status.pointee = .haveData; return src
            }
            if let err { throw err }
            var y = Array(UnsafeBufferPointer(start: dst.floatChannelData![0], count: Int(dst.frameLength)).prefix(count))
            y += [Float](repeating: 0, count: count - y.count)
            return y
        }
        out.sampleRate = rate
        if let l = loop {
            let start = Int((Double(l.start) * ratio).rounded())
            out.loop = SampleLoop(start: start, end: min(count, start + Int((Double(l.length) * ratio).rounded())))
        }
        return out
    }
}
