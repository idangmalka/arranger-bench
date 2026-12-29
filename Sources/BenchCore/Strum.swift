import Foundation

/// A rough stand-in for Korg's virtual guitar, for listening on the Mac only. The manuals say what each command does: which way
/// the hand goes, over how many strings, slowly or muted. They do not say how a chord is fingered, which four strings a short strum
/// takes or how fast the hand is. Those are guesses here: plain chords near the nut, the four highest strings, 8 ms from string to string.
/// Nothing made here is ever saved or exported.
enum Strum {
    /// The open strings, 6 (low E) to 1 (high E).
    static let open = [40, 45, 50, 55, 59, 64]
    private static let intervals: [String: [Int]] = [
        "Maj": [0, 4, 7], "Maj6": [0, 4, 7, 9], "Maj7": [0, 4, 7, 11], "Maj7b5": [0, 4, 6, 11], "sus4": [0, 5, 7], "sus2": [0, 2, 7], "Maj7sus4": [0, 5, 7, 11],
        "m": [0, 3, 7], "m6": [0, 3, 7, 9], "m7": [0, 3, 7, 10], "m7b5": [0, 3, 6, 10], "mM7": [0, 3, 7, 11], "7": [0, 4, 7, 10], "7b5": [0, 4, 6, 10], "7sus4": [0, 5, 7, 10],
        "dim": [0, 3, 6], "dimM7": [0, 3, 6, 11], "aug": [0, 4, 8], "7aug": [0, 4, 8, 10], "Maj7aug": [0, 4, 8, 11], "1+5": [0, 7], "1+8": [0], "b5": [0, 4, 6], "dim7": [0, 3, 6, 9]]

    /// A chord in the first four frets.
    struct Grip: Equatable {
        /// The key of each string, 6 to 1. Nil where the chord has no tone within reach.
        var strings: [Int?]
        /// The string with the root. A full strum leaves out those below it.
        var bass: Int
        var root: Int, fifth: Int?
        init?(_ c: SourceChord) {
            guard let tones = Strum.intervals[c.type] else { return nil }
            func degree(_ key: Int) -> Int { ((key - c.root) % 12 + 12) % 12 }
            var s = Strum.open.map { o in (o...o + 4).first { tones.contains(degree($0)) } }
            bass = Strum.open.firstIndex { o in (o...o + 4).contains { degree($0) == 0 } }!
            root = (Strum.open[bass]...).first { degree($0) == 0 }!
            s[bass] = root
            // A tone that is missing takes the place of one that is there twice, or of the fifth, as guitarists do it.
            for t in tones where !s[bass...].contains(where: { $0.map(degree) == t }) {
                for i in (bass + 1..<6).reversed() {
                    guard let k = (Strum.open[i]...Strum.open[i] + 4).first(where: { degree($0) == t }), let old = s[i].map(degree), old == 7 || s[bass...].count(where: { $0.map(degree) == old }) > 1 else { continue }
                    s[i] = k; break
                }
            }
            strings = s
            fifth = tones.first { (6...8).contains($0) }.map { [root] in root + $0 }
        }
    }

    /// The commands of one track as notes, each on a string. `chord` is the one in force where the track names none.
    static func notes(_ commands: [StyleNote], chord: SourceChord, shift: Int?, ticksPerSecond: Double) -> [StyleNote] {
        var out: [StyleNote] = [], ringing: [Int: Int] = [:], grip = Grip(chord)
        func stop(_ string: Int, at tick: Int) { if let i = ringing.removeValue(forKey: string) { out[i].length = min(out[i].length, max(1, tick - out[i].tick)) } }
        func ticks(_ seconds: Double) -> Int { Int((seconds * ticksPerSecond).rounded()) }
        func hit(_ string: Int, _ key: Int?, _ n: StyleNote, after: Double = 0, muted: Bool = false, softer: Double = 1) {
            guard let key else { return }
            let t = n.tick + ticks(after)
            stop(string, at: t)
            ringing[string] = out.count
            let end = muted ? t + min(n.length, ticks(0.04)) : n.tick + n.length
            out.append(StyleNote(tick: t, length: max(end - t, ticks(0.02), 1), key: key, velocity: max(1, Int(Double(n.velocity) * softer * (muted ? 0.7 : 1)))))
        }
        func strum(_ n: StyleNote, _ strings: [Int], muted: Bool = false, slow: Bool = false) {
            guard let grip else { return }
            // Several strings together are louder than one.
            for (i, s) in strings.filter({ grip.strings[$0] != nil }).enumerated() { hit(s, grip.strings[s], n, after: Double(i) * (slow ? 0.03 : 0.008), muted: muted, softer: 0.8) }
        }
        /// At one moment the chord comes first, then silence, then sound.
        func order(_ n: StyleNote) -> Int { n.key < 24 ? 0 : n.key == 42 ? 1 : 2 }
        for n in commands.sorted(by: { ($0.tick, order($0), $0.key) < ($1.tick, order($1), $1.key) }) {
            let all = grip.map { Array($0.bass..<6) } ?? []
            switch n.key {
            case 0..<12:
                // Only where a track has a course of chords of its own.
                if let shift, KorgSet.chordTypes.indices.contains(n.velocity - 1) { grip = Grip(SourceChord(root: (n.key + shift + 12) % 12, type: KorgSet.chordTypes[n.velocity - 1])) }
            case 24: strum(n, all)
            case 25: strum(n, all, muted: true)
            case 26: strum(n, all.reversed())
            case 27: strum(n, all.reversed(), muted: true)
            case 29: strum(n, all, slow: true)
            case 30: strum(n, all, muted: true, slow: true)
            case 31: strum(n, all.reversed(), slow: true)
            case 32: strum(n, [5, 4, 3, 2], muted: true)
            case 33: strum(n, [2, 3, 4, 5])
            case 34: strum(n, [2, 3, 4, 5], muted: true)
            case 35: strum(n, [5, 4, 3, 2])
            case 36, 38, 40, 41, 43, 45: let s = [36: 0, 38: 1, 40: 2, 41: 3, 43: 4, 45: 5][n.key]!; hit(s, grip?.strings[s], n)
            case 37: if let grip { hit(grip.bass, grip.root, n) }
            case 39: if let grip { hit(grip.bass + 1, grip.fifth, n) }
            case 42: for s in 0..<6 { stop(s, at: n.tick) }
            case 44: if let grip { for (i, k) in [grip.root, grip.fifth ?? grip.root + 7, grip.root + 12].enumerated() { hit(grip.bass + i, k, n, after: Double(i) * 0.008, softer: 0.9) } }
            // Chord Shape, Mute Body and the double strums: how they sound is not described well enough, so nothing is played for them.
            default: break
            }
        }
        return out
    }
}

public extension GuitarMode {
    /// Whether the strum on the Mac has something for this command.
    static func isStrummed(_ key: Int) -> Bool { (24..<48).contains(key) && ![28, 42, 46, 47].contains(key) }
}

public extension Style {
    /// Whether a section has strumming that `strumming` turns into notes.
    func hasStrumming(_ part: PartID) -> Bool { parts[part]?.tracks.contains { d in d.isGuitar && d.notes.contains { GuitarMode.isStrummed($0.key) } } ?? false }

    /// For listening only: the section with the commands of its Guitar Mode tracks as roughly strummed notes, on this chord or on the
    /// one it was recorded in. Ordinary notes, noises and all other tracks stay as they are.
    func strumming(_ part: PartID, on heard: SourceChord? = nil) -> Style {
        guard let cv = parts[part] else { return self }
        var s = self
        for t in cv.tracks.indices where cv.tracks[t].isGuitar {
            let d = cv.tracks[t], commands = d.notes.filter { $0.key < 48 && !$0.isNoise }
            // A guitar track may leave its chord open. Then the one of the other tracks holds.
            let written = d.source ?? cv.tracks.compactMap(\.source).first ?? SourceChord(root: 0, type: "Maj")
            let courses = part.number == 1 && (part.element == .intro || part.element == .ending)
            let notes = Strum.notes(commands, chord: heard ?? written, shift: courses ? heard.map { $0.root - written.root } ?? 0 : nil, ticksPerSecond: Double(ppq) * min(max(bpm, 20), 400) / 60)
            var new = d
            new.notes = d.notes.filter { $0.key >= 48 || $0.isNoise } + notes
            new.isGuitar = false
            // The program of a sound of Korg's own says nothing on the Mac, and here it is known to be a guitar.
            if !(24...31).contains(d.program ?? 0) { new.program = 25 }
            // The Mac's own RX keys do not exist.
            for i in new.notes.indices where new.notes[i].key >= 96 { new.notes[i].isNoise = true }
            s.parts[part]!.tracks[t] = new
        }
        return s
    }
}
