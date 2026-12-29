import Foundation

public extension Style {
    /// Every key a track plays anywhere in the style, lowest first, and how often. Notes past the end count too, because they are kept.
    /// With `own`, only the sections count where the track plays that sound of the person's own.
    func keysUsed(by t: StyleTrack, own: UUID? = nil) -> [(key: Int, count: Int)] {
        var n: [Int: Int] = [:]
        for p in parts.values where own == nil || p.tracks[t.rawValue].own?.id == own { for x in p.tracks[t.rawValue].notes { n[x.key, default: 0] += 1 } }
        return n.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    /// For each used key, the other used keys that `map` would put on the same new key.
    func keysMerged(on t: StyleTrack, _ map: [Int: Int], own: UUID? = nil) -> [Int: [Int]] {
        let rows = Dictionary(grouping: keysUsed(by: t, own: own).map(\.key)) { map[$0] ?? $0 }.values.filter { $0.count > 1 }
        return Dictionary(uniqueKeysWithValues: rows.flatMap { r in r.map { k in (k, r.filter { $0 != k }) } })
    }
    /// Moves keys to other keys on one track in every section and chord variation. All moves happen at once, so two keys can trade places.
    mutating func remapKeys(of t: StyleTrack, _ map: [Int: Int], own: UUID? = nil) {
        for p in parts.keys where own == nil || parts[p]!.tracks[t.rawValue].own?.id == own {
            for i in parts[p]!.tracks[t.rawValue].notes.indices {
                if let k = map[parts[p]!.tracks[t.rawValue].notes[i].key], (0...127).contains(k) { parts[p]!.tracks[t.rawValue].notes[i].key = k }
            }
        }
    }
}
