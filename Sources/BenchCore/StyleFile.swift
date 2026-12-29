import Foundation

/// What the Korg file behind a style allows, so that an edit can say what it can't do before anyone reaches export.
struct StyleFile {
    /// The strumming of one Guitar Mode track in one chord variation.
    struct Strum {
        /// Each command that is there, as its key, its velocity and whether it is a noise.
        var commands = Set<[Int]>()
        /// The last bytes of its patterns, which name a chord. Always empty for a .STG file.
        var chords = Set<[UInt8]>()
    }
    var isStage = false
    /// The kind of pattern on each track: 0 drum, 1 bass, 2 accompaniment, 3 guitar. No style seen mixes kinds on one track.
    var kinds: [StyleTrack: Int] = [:]
    var strums: [PartID: [StyleTrack: Strum]] = [:]
    /// By section: which chord variation, from 1, plays each of `KorgSet.chordTypes`. Older banks stop before the last two.
    var tables: [PartID: [Int]] = [:]
    /// The chord variations there is room for. Nil means all of them.
    var room: Set<PartID>?
    /// Whether a chord variation that no chord plays can be left out of the file.
    var canDelete = true
    /// Sections whose time signature can't be changed.
    var meters: [PartID: ChordVariation] = [:]
    /// Sections with a known place for the NTT.
    var ntt = Set<PartID>()
}

extension Style {
    /// Nil for a style that did not come from a Korg file. It reads the whole file, so ask once and keep the answer.
    var file: StyleFile? { korg.flatMap { try? $0.facts() } ?? stage.flatMap { try? $0.facts() } }
}

extension KorgStyleSource {
    func facts() throws -> StyleFile {
        guard let e = try KorgBank(bank).entries.first(where: { $0.kind == 2 }) else { throw KorgBank.unknown }
        return StyleFile(try KorgStyleTree(e.tag & 0x20 == 0 ? e.body : KorgSet.unpack(e.body, limit: KorgSet.maxUnpackedChunk)))
    }
}

extension StyleFile {
    init(_ tree: KorgStyleTree) {
        var budget = KorgSet.Budget(unpacked: 0, events: KorgSet.maxEvents), read: [Int: KorgSet.Phrase] = [:], places = Set<PartID>()
        canDelete = tree.version == 5
        for (n, e) in tree.elements.enumerated() {
            let id = PartID(e.id.element, e.id.number)
            tables[id] = tree.table(n).map { $0 + 1 }
            if tree.nttPlace(n, 0) != nil { ntt.insert(id) }
            for (number, a) in zip(e.numbers, e.variations) {
                let part = PartID(id.element, id.number, number)
                places.insert(part)
                for s in a.slots {
                    let t = KorgSet.tracks[s.track]
                    if kinds[t] == nil || s.kind == 3 { kinds[t] = s.kind }
                    guard s.kind == 3 else { continue }
                    if read[s.phrase] == nil { read[s.phrase] = try? KorgSet.Phrase(tree.phrases[s.phrase], &budget) }
                    strums[part, default: [:]][t, default: Strum()].chords.insert(Array(tree.phrases[s.phrase].body.suffix(2)))
                    strums[part]![t]!.commands.formUnion(read[s.phrase]?.notes.map { [$0.key, $0.velocity, $0.noise ? 1 : 0] } ?? [])
                }
            }
        }
        room = places
    }
}

extension KorgStyleTree {
    /// Where the time signature of a section is in its set-up block. The Chord Table follows it: its length, then its entries.
    func meterPlace(_ e: Int) -> Int { elements[e].blocks[0].tag >> 16 & 255 == 0 ? 2 : 1 }
    /// The Chord Table of a section, from 0.
    func table(_ e: Int) -> [Int] {
        let b = elements[e].blocks[0].body, at = meterPlace(e) + 1
        return b.dropFirst(at + 1).prefix(Int(b.dropFirst(at).first ?? 0)).map(Int.init)
    }
    /// Where the NTT of a track is in the section's block of sounds. The oldest kind of that block has none.
    func nttPlace(_ e: Int, _ track: Int) -> Int? {
        let b = elements[e].blocks[1], at = 48 + 8 * 3 + track
        return [0x0200_0208, 0x0200_0308, 0x0200_0408].contains(b.tag) && b.body.count >= 48 + 8 * 4 ? at : nil
    }
}

extension KorgStageSource {
    func facts() throws -> StyleFile {
        let r = try KorgTree(file).read()
        var f = StyleFile()
        f.isStage = true
        for (id, s) in r.sections {
            f.meters[id] = s.empty; f.ntt.insert(id)
            if !s.table.isEmpty { f.tables[id] = s.table }
            for (i, t) in s.tracks { for (k, d) in t.patterns.enumerated() where !d.notes.isEmpty {
                let track = StyleTrack(rawValue: i)!
                f.kinds[track] = d.isGuitar ? 3 : f.kinds[track] ?? (d.isDrumPattern || track.isDrums ? 0 : track == .bass ? 1 : 2)
                if d.isGuitar { f.strums[PartID(id.element, id.number, k + 1), default: [:]][track] = .init(commands: Set(d.notes.map { [$0.key, $0.velocity, $0.isNoise ? 1 : 0] })) }
            } }
        }
        return f
    }
}

// MARK: - Chord Table

public extension Style {
    /// The names a Chord Table lists, in Korg's order.
    static var tableChords: [String] { KorgSet.chordTypes }

    /// Which chord variation, from 1, plays each of `tableChords`. An older Korg file has no entry for the last two. Nil where the
    /// style names chords that Korg's table does not have, as Yamaha styles can.
    func chordTable(_ section: PartID) -> [Int]? {
        let id = PartID(section.element, section.number)
        return chordTables?[id] ?? shownTable(id, file)
    }
    internal func shownTable(_ id: PartID, _ file: StyleFile?) -> [Int]? {
        if let t = chordTables?[id] { return t }
        if let t = file?.tables[id], !t.isEmpty { return t }
        let cvs = (1...id.element.chordVariations).compactMap { n in parts[PartID(id.element, id.number, n)].map { (n: n, cv: $0) } }
        guard cvs.allSatisfy({ $0.cv.chords.allSatisfy(KorgSet.chordTypes.contains) }) else { return nil }
        let first = (cvs.first { !$0.cv.isEmpty && $0.cv.neverChosen != true } ?? cvs.first)?.n ?? 1
        return KorgSet.chordTypes.map { c in cvs.first { $0.cv.chords.contains(c) }?.n ?? first }
    }

    /// Decides which chord variation plays each chord. The Korg formats can hold this, a MIDI file can't.
    mutating func setChordTable(_ table: [Int], for section: PartID) {
        let id = PartID(section.element, section.number)
        chordTables = (chordTables ?? [:]).merging([id: table.map { clamp($0, 1, id.element.chordVariations) }]) { $1 }
        syncChordTables()
    }

    /// Makes the chords shown for each chord variation those of the tables that were set by hand, as after opening a file.
    mutating func syncChordTables() {
        for (id, table) in chordTables ?? [:] { show(table, id) }
    }
    internal mutating func show(_ table: [Int], _ id: PartID) {
        let all = (1...id.element.chordVariations).map { PartID(id.element, id.number, $0) }, played = all.filter { parts[$0]?.isEmpty == false }, used = Set(table)
        for p in all where parts[p] != nil {
            let isOne = played.count > 1 && played.contains(p), on = used.contains(p.cv)
            let never: Bool? = isOne && !on ? true : nil, chords = isOne && on && used.count > 1 ? table.indices.prefix(KorgSet.chordTypes.count).filter { table[$0] == p.cv }.map { KorgSet.chordTypes[$0] } : []
            if parts[p]!.neverChosen != never { parts[p]!.neverChosen = never }
            if parts[p]!.chords != chords { parts[p]!.chords = chords }
        }
    }
}

// MARK: - NTT and key range

public extension TrackData {
    /// The NTT numbers that the public banks use on a bass and on an accompaniment track. The writer takes no others.
    /// In a .STG file fewer were seen.
    static func nttChoices(_ t: StyleTrack, isStage: Bool = false) -> [Int] { t.isDrums ? [] : t == .bass ? isStage ? [0, 1, 3] : [0, 1, 2, 3] : isStage ? [0, 1, 2, 3, 32] : [0, 1, 2, 3, 32, 35] }
    internal static func farKeys(_ t: StyleTrack, _ id: PartID) -> String { "The key range of \(t.title) in \(id.title) goes beyond those seen in Korg styles. Choose a lowest key up to \(noteName(lowKeys.upperBound)) and a highest key from \(noteName(highKeys.lowerBound))." }
    /// From the lowest to the highest limit seen in the public banks, on any track. Not every key between them was seen.
    static let lowKeys = 0...83, highKeys = 33...127
    static func nttName(_ n: Int) -> String { var d = TrackData(); d.ntt = n; return d.nttName! }
}

public extension Style {
    /// Why the NTT and the key range of a track can't be saved in the file it came from. Nil if they can, or if there is no such file.
    func settingsLimit(_ part: PartID, _ t: StyleTrack) -> String? {
        if t.isDrums { return "Drum and percussion tracks do not follow the chords, so they have no NTT or key range." }
        guard let d = parts[part]?.tracks[t.rawValue], !d.notes.isEmpty else { return "This track has no notes here." }
        if d.isGuitar { return "This is a Guitar Mode track. What its settings mean is not known, so they stay as they are." }
        if d.isDrumPattern { return "This track plays a drum pattern, which does not follow the chords." }
        if stage != nil, d.ntt == nil || d.lowKey == nil { return "This file does not hold the NTT and the key range of this track in the way this app knows. They stay as they are. Set them on the keyboard." }
        return nil
    }
    /// The same for the NTT alone, where the key range can be saved.
    func nttLimit(_ part: PartID) -> String? {
        korg == nil || file?.ntt.contains(PartID(part.element, part.number)) == true ? nil : "This bank is of an older kind that has no known place for the NTT. Set it on the keyboard."
    }
    /// Sets both for all chord variations of the section, because a Korg bank has one value for them.
    mutating func setTranspose(_ section: PartID, _ t: StyleTrack, ntt: Int?, low: Int?, high: Int?) {
        for n in 1...section.element.chordVariations {
            let p = PartID(section.element, section.number, n)
            guard let d = parts[p]?.tracks[t.rawValue], !d.notes.isEmpty, !d.isGuitar, !d.isDrumPattern else { continue }
            parts[p]!.tracks[t.rawValue].ntt = ntt; parts[p]!.tracks[t.rawValue].lowKey = low; parts[p]!.tracks[t.rawValue].highKey = high
        }
    }
}
