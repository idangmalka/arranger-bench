import Accelerate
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

    /// The file named a root key, or one was heard.
    public var hasPitch: Bool { detected != nil || rootFromFile }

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
    /// Which sound this is, wherever a style or My Sounds holds it. Given with the first samples, and gone with the last.
    public var soundID: UUID?
    /// Another one after every edit.
    public var soundVersion: UUID?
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
        // Nothing audible is there, and the gain it would take does not fit in a number.
        guard p > 1e-7 else { return }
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

    /// Cuts to the range as a person asks for it. A cut in the middle of a sound would click, so it is faded over 2 ms,
    /// but never inside the loop, which would then pulse.
    mutating func trim(to range: Range<Int>) {
        let r = range.clamped(to: 0..<frames)
        guard r.count > 1 else { return }
        let cut = (start: r.lowerBound > 0, end: r.upperBound < frames), n = max(1, sampleRate / 500)
        trim(r)
        let l = validLoop
        if cut.start { fade(frames: min(n, l?.start ?? frames / 2), atStart: true) }
        if cut.end { fade(frames: min(n, frames - (l?.end ?? frames / 2)), atStart: false) }
    }

    /// Removes leading silence. A 1 ms pre-roll keeps the transient intact.
    mutating func trimAttack(thresholdDb: Double = -48) {
        let limit = peak * Float(pow(10, thresholdDb / 20))
        guard limit > 0 else { return }
        let first = (0..<frames).first { i in channels.contains { abs($0[i]) > limit } } ?? 0
        trim(max(0, first - sampleRate / 1000)..<frames)
    }

    mutating func fadeIn(ms: Double) { fade(frames: Int(ms / 1000 * Double(sampleRate)), atStart: true) }
    /// False, changing nothing, if the fade would reach into the loop: the sound would then dip each time round.
    @discardableResult
    mutating func fadeOut(ms: Double) -> Bool {
        let n = min(frames, Int(ms / 1000 * Double(sampleRate)))
        if let l = validLoop, frames - n < l.end { return false }
        fade(frames: n, atStart: false)
        return true
    }
    private mutating func fade(frames n: Int, atStart: Bool) {
        let n = min(frames, n)
        guard n > 0 else { return }
        for c in channels.indices {
            for i in 0..<n { channels[c][atStart ? i : frames - 1 - i] *= Float(i) / Float(n) }
        }
    }

    /// Finds a sustain loop whose two ends match best, and returns the match (1 is perfect), or nil if nothing fits.
    /// The join is crossfaded, so the result does not click.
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
            // Even a very good match can leave a small step, and blending two near-equal sounds costs nothing.
            crossfadeLoop(ms: score < 0.985 ? 30 : 5)
            return score
        }
    }

    /// Blends the audio before the loop start into the loop end, hiding the seam.
    /// False if there is no loop, or no audio before it to blend in.
    @discardableResult
    mutating func crossfadeLoop(ms: Double = 20) -> Bool {
        guard let l = validLoop else { return false }
        let n = min(Int(ms / 1000 * Double(sampleRate)), l.length / 2, l.start)
        guard n > 1 else { return false }
        // Two unrelated sounds lose up to 3 dB halfway through a plain blend, which is heard as a pulse. The less alike they are, the more is given back.
        var xy = 0.0, xx = 0.0, yy = 0.0
        for c in channels { for i in 0..<n { let a = Double(c[l.end - n + i]), b = Double(c[l.start - n + i]); xy += a * b; xx += a * a; yy += b * b } }
        let alike = xx > 0 && yy > 0 ? Float(clamp(xy / (xx * yy).squareRoot(), 0, 1)) : 1
        let limit = max(1, peak)
        for c in channels.indices {
            let src = channels[c]
            for i in 0..<n {
                let t = Float(i + 1) / Float(n)
                let lift = 1 / (t * t + (1 - t) * (1 - t) + 2 * alike * t * (1 - t)).squareRoot()
                channels[c][l.end - n + i] = clamp((src[l.end - n + i] * (1 - t) + src[l.start - n + i] * t) * lift, -limit, limit)
            }
        }
        return true
    }
}

public extension Multisample {
    /// Splits the keyboard halfway between neighbouring root keys.
    /// Layers with separate velocity ranges are each split on their own; otherwise all zones share one split.
    /// Samples without a pitch that lie on a key of their own beyond the others stay there.
    mutating func autoMap() {
        besideParked { $0.mapByRoot() }
        zones.sort { ($0.velLow, $0.low) < ($1.velLow, $1.low) }
    }
    /// Lays out the others and leaves the keys of the parked ones to them.
    private mutating func besideParked(_ map: (inout Multisample) -> Void) {
        let aside = parked
        guard !aside.isEmpty else { return map(&self) }
        let out = zones.filter { aside.contains($0.id) }
        zones.removeAll { aside.contains($0.id) }
        let top = zones.map(\.root).max() ?? 127
        map(&self)
        let low = out.map(\.low).filter { $0 < top }.max(), high = out.map(\.low).filter { $0 > top }.min()
        for i in zones.indices { zones[i].low = max(zones[i].low, (low ?? -1) + 1); zones[i].high = max(zones[i].low, min(zones[i].high, (high ?? 128) - 1)) }
        zones += out
    }

    /// Samples without a pitch that were put on a key of their own, below or above all the others of a pitched instrument.
    var parked: Set<UUID> {
        guard !Self.isMostlyUnpitched(zones) else { return [] }
        func isAlone(_ z: Zone) -> Bool { !z.hasPitch && z.low == z.high && z.root == z.low }
        let others = zones.filter { !isAlone($0) }, roots = others.map(\.root)
        // Where every sample has one key, it is a drum kit, and nothing in it was put aside.
        guard let first = roots.min(), let last = roots.max(), others.contains(where: { $0.low < $0.high }) else { return [] }
        return Set(zones.filter { isAlone($0) && !(first...last ~= $0.root) }.map(\.id))
    }
    /// Such a batch is laid out as a drum kit.
    static func isMostlyUnpitched(_ zones: [Zone]) -> Bool { zones.count { $0.hasPitch } * 2 < zones.count }

    /// Gives samples without a pitch one key each, as far from the pitched ones as possible, and maps the rest by root.
    /// Returns those for which no key was left. The outer notes keep at least half an octave beyond their root.
    mutating func mapPitched() -> [Zone] {
        layerByName()
        let roots = zones.filter(\.hasPitch).map(\.root), noises = zones.filter { !$0.hasPitch }
        guard let first = roots.min(), let last = roots.max(), !noises.isEmpty else { autoMap(); return [] }
        let above = max(0, 127 - last - 6), below = max(0, first - 6), n = noises.count
        let keys = n <= above ? Array((128 - n)...127) : n <= below ? Array(0..<n) : Array((128 - above)..<128) + Array(0..<below)
        zones.removeAll { !$0.hasPitch }
        for (z, k) in zip(noises, keys) { var z = z; z.low = k; z.high = k; z.root = k; z.tune = 0; zones.append(z) }
        autoMap()
        return Array(noises.dropFirst(keys.count))
    }

    private mutating func mapByRoot() {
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

    /// Adds samples without disturbing a map made by hand. Returns those that found no room. The slices of a loop are added without regard
    /// to their names, so that they keep their order.
    mutating func add(_ new: [Zone], byName: Bool = true) -> [Zone] {
        guard !new.isEmpty else { return [] }
        let pitched = new.filter(\.hasPitch)
        if zones.isEmpty {
            zones = new
            return byName && Self.isKit(new) || Self.isMostlyUnpitched(new) ? mapDrums(byName: byName) : mapPitched()
        }
        if pitched.count == new.count, isAutoMapped { zones += new; if byName { layerByName() }; autoMap(); return [] }
        var free = Set(0...127)
        for z in zones { free.subtract(z.low...max(z.low, z.high)) }
        var left: [Zone] = [], keys: [Int: Int] = [:]
        // In a drum kit a new drum goes by its name, whatever pitch was found in it, and soft and hard hits of it share a key.
        let isKit = byName && zones.allSatisfy { $0.low == $0.high }
        func isDrum(_ z: Zone) -> Bool { !z.hasPitch || isKit && Self.isNamedAsDrum(z) }
        var lead = Array(new.indices), given = new
        for g in isKit ? Self.takePlaces(new, drums: true) : [] where g.allSatisfy({ isDrum(new[$0]) && new[$0].velLow == 1 && new[$0].velHigh == 127 }) {
            for (n, i) in g.enumerated() { lead[i] = g[0]; given[i].velLow = n * 127 / g.count + 1; given[i].velHigh = (n + 1) * 127 / g.count }
        }
        for (i, var z) in given.enumerated() {
            let isDrum = isDrum(z)
            if let k = keys[lead[i]] { z.low = k; z.high = k; z.root = k; z.tune = 0; zones.append(z); continue }
            if !isDrum, free.contains(z.root) {
                while z.low < z.root, !Set(z.low...z.root).isSubset(of: free) { z.low += 1 }
                while z.high > z.root, !Set(z.root...z.high).isSubset(of: free) { z.high -= 1 }
            } else if isDrum, let k = (byName ? SampleNames.drumKeys(z.name) : []).first(where: free.contains) ?? (36...127).first(where: free.contains) ?? (0..<36).last(where: free.contains) {
                z.low = k; z.high = k; z.root = k; z.tune = 0; keys[lead[i]] = k
            } else { left.append(new[i]); continue }
            free.subtract(z.low...z.high)
            zones.append(z)
        }
        return left
    }

    /// Drum mode: every sample at its original pitch on a key of its own. One whose name says which drum it is goes to that drum's key in a
    /// General MIDI kit, if that is free. The others follow from C2 up and then down from B1. Soft and loud hits of one drum, by their names, share its key.
    /// Takes out and returns the samples for which no key was left.
    @discardableResult
    mutating func mapDrums(byName: Bool = true) -> [Zone] {
        if byName { layerByName(drums: true) }
        // The zone whose key each one takes: its own, or for a harder hit that of the softest one.
        var lead = Array(zones.indices)
        // Only hits that never sound together can share a key.
        for g in byName ? Self.takePlaces(zones, drums: true) : [] where zip(g, g.dropFirst()).allSatisfy({ zones[$0].velHigh < zones[$1].velLow }) { for i in g { lead[i] = g[0] } }
        var free = Array(36...127) + (0..<36).reversed(), keys = [Int?](repeating: nil, count: zones.count)
        func place(_ i: Int, _ wished: [Int]?) {
            guard keys[lead[i]] == nil, let k = wished == nil ? free.first : wished!.first(where: free.contains) else { return }
            keys[lead[i]] = k; free.removeAll { $0 == k }
        }
        if byName { for i in zones.indices { place(i, SampleNames.drumKeys(zones[i].name)) } }
        for i in zones.indices { place(i, nil) }
        var left: [Zone] = [], kept: [Zone] = []
        for (i, var z) in zones.enumerated() {
            guard let k = keys[lead[i]] else { left.append(z); continue }
            z.low = k; z.high = k; z.root = k; z.tune = 0
            kept.append(z)
        }
        zones = kept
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

    /// Which zone plays on each key of one layer. A Korg multisample has one sample per key. Where zones overlap, the narrower one
    /// is the special case, so it wins.
    func keyOwners(_ layer: [Int]) -> [Int?] {
        var owner = [Int?](repeating: nil, count: 128)
        for i in layer.sorted(by: { (zones[$0].high, zones[$0].low, $0) < (zones[$1].high, zones[$1].low, $1) }) {
            let z = zones[i]
            for k in max(0, z.low)...min(127, max(z.low, z.high)) {
                if let o = owner[k], zones[o].high - zones[o].low <= z.high - z.low { continue }
                owner[k] = i
            }
        }
        return owner
    }

    /// Where a key with samples stays silent at some velocities, or plays two velocity ranges at once.
    /// Samples that share one range are not counted twice; `Korg.owners` settles those.
    func velocityFaults() -> (silent: String?, doubled: String?) {
        /// Neighbouring numbers with the same non-empty text, as one span each.
        func spans(_ all: ClosedRange<Int>, _ text: (Int) -> String) -> [(ClosedRange<Int>, String)] {
            var out: [(ClosedRange<Int>, String)] = []
            for n in all { let t = text(n); if let l = out.last, l.1 == t { out[out.count - 1].0 = l.0.lowerBound...n } else { out.append((n...n, t)) } }
            return out.filter { !$0.1.isEmpty }
        }
        func name(_ r: ClosedRange<Int>, _ f: (Int) -> String) -> String { f(r.lowerBound) + (r.count > 1 ? "–" + f(r.upperBound) : "") }
        let ranges = (0...127).map { k in Set(zones.filter { $0.low...max($0.low, $0.high) ~= k }.map { $0.velLow...max($0.velLow, $0.velHigh) }) }
        func report(_ wrong: (Int) -> Bool) -> String? {
            let keys = spans(0...127) { k in
                ranges[k].isEmpty ? "" : spans(1...127) { v in wrong(ranges[k].filter { $0 ~= v }.count) ? "x" : "" }.map { name($0.0, String.init) }.joined(separator: ", ")
            }
            guard !keys.isEmpty else { return nil }
            return keys.prefix(3).map { "\($1) on \(name($0, noteName))" }.joined(separator: "; ") + (keys.count > 3 ? "; and on other keys" : "")
        }
        return (report { $0 == 0 }.map { "“\(self.name)” plays nothing at velocity \($0). Widen the velocity range of a sample there." },
                report { $0 > 1 }.map { "“\(self.name)” plays more than one velocity layer at once at velocity \($0). Leave it so only if you want them to sound together." })
    }

    /// Turns samples that share a root key into velocity layers, ordered quietest to loudest.
    mutating func layerByLoudness() throws {
        let groups = Dictionary(grouping: zones.indices, by: { zones[$0].root })
        if let big = groups.first(where: { $0.value.count > 127 }) {
            throw FormatError("\(big.value.count) samples share the root key \(noteName(big.key)). At most 127 can be layered; set their root keys first.")
        }
        besideParked { $0.stackByLoudness() }
        zones.sort { ($0.low, $0.velLow) < ($1.low, $1.velLow) }
    }
    private mutating func stackByLoudness() {
        for idx in Dictionary(grouping: zones.indices, by: { zones[$0].root }).values {
            let loud = Dictionary(uniqueKeysWithValues: idx.map { ($0, zones[$0].loudnessDb) })
            for (n, i) in idx.sorted(by: { loud[$0]! < loud[$1]! }).enumerated() {
                zones[i].velLow = n * 127 / idx.count + 1
                zones[i].velHigh = (n + 1) * 127 / idx.count
            }
        }
        splitByRoot()
    }

    /// The names of the samples, told apart where several have the same one or none: by root key, then by velocity, then by number.
    func distinctNames() -> [UUID: String] {
        func plain(_ z: Zone) -> String { z.name.contains { $0.isLetter || $0.isNumber } ? z.name.trimmingCharacters(in: .whitespaces) : "Unnamed" }
        var out = Dictionary(zones.map { ($0.id, plain($0)) }) { a, _ in a }
        for (name, same) in Dictionary(grouping: zones, by: { plain($0).lowercased() }) where same.count > 1 || name == "unnamed" {
            for z in same {
                let peers = same.filter { $0.root == z.root }
                var mark = noteName(z.root)
                if peers.count > 1 {
                    let layer = peers.filter { $0.velLow == z.velLow && $0.velHigh == z.velHigh }
                    if layer.count < peers.count { mark += ", velocity \(z.velLow)–\(z.velHigh)" }
                    if layer.count > 1 { mark += ", \(layer.firstIndex { $0.id == z.id }! + 1)" }
                }
                out[z.id] = "\(plain(z)) (\(mark))"
            }
        }
        return out
    }
    /// Names of at most `limit` plain characters for a file. One that would be there twice ends in its root key, or a number.
    func shortNames(_ limit: Int) -> [UUID: String] {
        func cut(_ s: String, _ n: Int) -> String { String(asciiFold(s).prefix(n)) }
        let many = Dictionary(grouping: zones) { cut($0.name, limit).lowercased() }.mapValues(\.count)
        var used = Set(zones.map { cut($0.name, limit).lowercased() }.filter { many[$0] == 1 }), out: [UUID: String] = [:]
        for z in zones {
            guard many[cut(z.name, limit).lowercased()]! > 1 else { out[z.id] = z.name; continue }
            var mark = " " + noteName(z.root), n = 2, name = ""
            repeat {
                name = cut(z.name, limit - mark.count).trimmingCharacters(in: .whitespaces) + mark
                mark = " \(noteName(z.root)) \(n)"; n += 1
            } while !used.insert(name.lowercased()).inserted
            out[z.id] = name
        }
        return out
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
        let ratio = Double(rate) / Double(sampleRate)
        var out = self, exact = ratio
        // A loop has to be a whole number of frames, or its two ends no longer meet. So the speed is adjusted until it is.
        // A loop of a few cycles is written out several times first, which keeps that adjustment under a cent.
        if let l = validLoop {
            func off(_ n: Int) -> Double { let x = Double(l.length * n) * ratio; return abs(1200 * log2(max(1, x.rounded()) / x)) }
            let n = (1...32).first { off($0) < 1 } ?? (1...32).min { off($0) < off($1) }!
            if n > 1 {
                out.channels = channels.map { x in Array(x[..<l.end]) + (1..<n).flatMap { _ in x[l.start..<l.end] } + x[l.end...] }
                out.loop = SampleLoop(start: l.start, end: l.start + l.length * n)
            }
            let length = Double(l.length * n)
            exact = max(1, (length * ratio).rounded()) / length
        }
        // The speed of a loop is its own, so its filter is not worth keeping.
        let filter = exact == ratio ? Resampler.shared(ratio: ratio) : Resampler(ratio: exact), loop = validLoop == nil ? nil : out.loop
        let start = Int((Double(loop?.start ?? 0) * exact).rounded()), end = start + Int((Double(loop?.length ?? 0) * exact).rounded())
        // Room for the whole loop, even where rounding would leave its last frame out.
        let count = max(Int((Double(out.frames) * exact).rounded()), end)
        out.channels = out.channels.map { x in
            guard let l = loop else { return filter(x, 0..<count) }
            // The filter looks ahead. Before the loop end it must see the loop start, which plays next, not what the file has there.
            // What follows the loop starts out as its next round and turns into the file's own audio, so there is no step.
            let blend = min(256, count - end), ahead = filter.reach + Int((Double(blend) / exact).rounded(.up)) + 1
            var y = filter(Array(x[..<l.end]) + (0..<ahead).map { x[l.start + $0 % l.length] }, 0..<end + blend)
            let rest = filter(x, end..<count)
            for i in 0..<blend { let t = Float(i) / Float(blend); y[end + i] = y[end + i] * (1 - t) + rest[i] * t }
            y += rest[blend...]
            return y
        }
        out.sampleRate = rate
        if loop != nil { out.loop = SampleLoop(start: start, end: end) }
        return out
    }
}
