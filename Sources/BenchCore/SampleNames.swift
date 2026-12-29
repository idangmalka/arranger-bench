import Foundation

/// What the name of a sample says about it: which drum it is, and how hard the note was played.
public enum SampleNames {
    /// The words of a name in small letters: “HiHat_Open02” is hi, hat, open and 02.
    static func words(_ name: String) -> [String] {
        var out: [String] = [], word = "", last: Character?
        func kind(_ c: Character) -> Int { c.isNumber ? 1 : c.isLetter ? 2 : 0 }
        for c in name {
            if kind(c) == 0 || last.map({ kind($0) != kind(c) || $0.isLowercase && c.isUppercase }) == true, !word.isEmpty { out.append(word.lowercased()); word = "" }
            if kind(c) != 0 { word.append(c) }
            last = c
        }
        return word.isEmpty ? out : out + [word.lowercased()]
    }

    /// “closedhat” is closed and hat. A word that is not made of such words alone stays as it is.
    private static func parts(_ word: String) -> [String] {
        let known = ["hihat", "hat", "hh", "open", "closed", "pedal", "kick", "snare", "drum", "tom", "low", "high", "mid", "floor", "crash", "ride", "bell", "cymbal", "rim", "shot", "side", "stick", "clap", "hand", "cow"]
        func split(_ s: Substring) -> [String]? {
            if s.isEmpty { return [] }
            for k in known where s.hasPrefix(k) { if let rest = split(s.dropFirst(k.count)) { return [k] + rest } }
            return nil
        }
        return split(word[...]) ?? [word]
    }
    /// Whether the name holds a note such as C4 or F#2, as those of a musical instrument do.
    static func hasNote(_ name: String) -> Bool { name.range(of: #"(?<![A-Za-z0-9])[A-Ga-g][#b♯♭]?-?[0-9](?![A-Za-z0-9])"#, options: .regularExpression) != nil }

    /// The keys of a General MIDI kit that a drum of this name belongs on, the best one first. Empty if the name says no drum.
    static func drumKeys(_ name: String) -> [Int] {
        let w = words(name).flatMap(parts), all = Set(w)
        func has(_ x: String...) -> Bool { x.contains { t in all.contains(t) || t.contains(" ") && (" " + w.joined(separator: " ") + " ").contains(" \(t) ") } }
        let low = has("low", "lo", "floor", "deep"), high = has("high", "hi"), open = has("open", "opened", "op"), mute = has("mute", "muted", "closed")
        if has("kick", "kik", "bd", "bassdrum", "bass drum") { return [36, 35] }
        if has("rim", "side stick", "xstick", "cross stick") { return [37] }
        if has("snare", "snr", "sd") { return [38, 40] }
        if has("clap", "claps") { return [39] }
        if has("hihat", "hi hat", "hat", "hats", "hh", "hhc", "hho", "ohh", "chh", "phh") { return open || has("ohh", "hho") ? [46] : has("pedal", "foot", "phh") ? [44] : [42] }
        if has("tom", "toms") { return low ? [41, 43, 45] : high ? [50, 48, 47] : has("mid", "middle", "med") ? [47, 45, 48] : [45, 47, 48, 50, 43, 41] }
        if has("ride bell", "bell ride") { return [53] }
        if has("ride") { return [51, 59] }
        if has("crash") { return [49, 57] }
        if has("splash") { return [55] }
        if has("china") { return [52] }
        if has("tambourine", "tamb", "tambo") { return [54] }
        if has("cow bell") { return [56] }
        if has("vibraslap") { return [58] }
        if has("bongo", "bongos") { return low ? [61, 60] : [60, 61] }
        if has("conga", "congas") { return low ? [64] : mute || has("slap") ? [62] : [63, 64] }
        if has("timbale", "timbales") { return low ? [66, 65] : [65, 66] }
        if has("agogo") { return low ? [68, 67] : [67, 68] }
        if has("cabasa") { return [69] }
        if has("maraca", "maracas") { return [70] }
        if has("clave", "claves") { return [75] }
        if has("woodblock", "wood block") { return low ? [77, 76] : [76, 77] }
        if has("triangle") { return mute ? [80] : [81, 80] }
        return []
    }

    /// How hard a note was played, if a word at the end or beside the note says so, and the name without that word.
    /// Loudness words are ordered from softest to loudest.
    static func dynamic(_ name: String) -> (rank: Int, rest: String)? {
        let w = words(name)
        let ranks = ["ppp": 0, "pp": 10, "p": 20, "mp": 30, "mf": 50, "f": 60, "ff": 70, "fff": 80, "softest": 5, "soft": 15, "quiet": 15, "medium": 40, "med": 40, "hard": 65, "loud": 65, "loudest": 75]
        // “v2”, “vel 100” and “layer 3” count up by themselves.
        for i in w.indices.dropLast() where ["v", "vel", "velocity", "layer", "vl"].contains(w[i]) { if w.count > 2, let n = Int(w[i + 1]), (0...127).contains(n) { return (1000 + n, (w[..<i] + w[(i + 2)...]).joined(separator: " ")) } }
        // The F of “Piano F 4” is a note and no fortissimo: single letters count only as the last word, after a number.
        let at = w.indices.filter { i in ranks[w[i]] != nil && i > 0 && (w[i].count > 1 || i == w.count - 1 && Int(w[i - 1]) != nil) }
        guard at.count == 1, let i = at.first else { return nil }
        return (ranks[w[i]]!, (w[..<i] + w[(i + 1)...]).joined(separator: " "))
    }
}

public extension Multisample {
    /// Samples that differ only in how hard they were played, by their names, the softest first. Only groups of two or more.
    /// Notes must share the root key too. Hits of a drum need not, because a pitch found in a drum says little.
    static func takes(_ zones: [Zone], drums: Bool = false) -> [[Zone]] { takePlaces(zones, drums: drums).map { $0.map { zones[$0] } } }
    /// The same groups as places in the list. Without drums, samples without a pitch are left out: each of them gets a key of its own.
    internal static func takePlaces(_ zones: [Zone], drums: Bool) -> [[Int]] {
        let read = zones.indices.filter { drums || zones[$0].hasPitch }.compactMap { i in SampleNames.dynamic(zones[i].name).map { (i, $0.rank, $0.rest) } }
        return Dictionary(grouping: read, by: { "\($0.2)|\(drums ? 0 : zones[$0.0].root)" }).values.filter { g in g.count > 1 && Set(g.map(\.1)).count == g.count && Set(g.map { $0.1 >= 1000 }).count == 1 }
            .map { g in g.sorted { $0.1 < $1.1 }.map(\.0) }.sorted { (zones[$0[0]].root, zones[$0[0]].name) < (zones[$1[0]].root, zones[$1[0]].name) }
    }
    /// Gives such samples a share of the velocities each, unless they have velocities of their own already.
    @discardableResult
    mutating func layerByName(drums: Bool = false) -> Int {
        let groups = Self.takePlaces(zones, drums: drums).filter { $0.allSatisfy { zones[$0].velLow == 1 && zones[$0].velHigh == 127 } }
        for g in groups { for (n, i) in g.enumerated() { zones[i].velLow = n * 127 / g.count + 1; zones[i].velHigh = (n + 1) * 127 / g.count } }
        return groups.count
    }
    /// Root keys that several samples share at the same velocities, so that all but one lie on keys beside their own or are never heard.
    var crowdedRoots: [Int] {
        guard zones.contains(where: { $0.low < $0.high }) else { return [] }
        return Dictionary(grouping: zones.filter(\.hasPitch), by: \.root).filter { _, g in g.count > 1 && g.contains { a in g.contains { b in b.id != a.id && b.velLow <= a.velHigh && a.velLow <= b.velHigh && (!(a.low...max(a.low, a.high) ~= a.root) || b.low <= a.high && a.low <= b.high) } } }.keys.sorted()
    }
    /// Such a batch is laid out as a drum kit: most have no pitch, or most are named after drums.
    static func isKit(_ zones: [Zone]) -> Bool { isMostlyUnpitched(zones) || isNamedAsKit(zones) }
    static func isNamedAsKit(_ zones: [Zone]) -> Bool { zones.count > 2 && zones.count { isNamedAsDrum($0) } * 3 >= zones.count * 2 }
    /// Names with notes in them, such as “Kick Bass C2”, are those of an instrument.
    internal static func isNamedAsDrum(_ z: Zone) -> Bool { !SampleNames.drumKeys(z.name).isEmpty && !SampleNames.hasNote(z.name) }
}
