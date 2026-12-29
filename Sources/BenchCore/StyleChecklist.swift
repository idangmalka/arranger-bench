import Foundation

/// One thing that will be different here or on the keyboard, with every place it applies to. Worked out from the style as it is
/// now, so a cleared track or a deleted section takes its entries along.
public struct StyleCheck: Identifiable, Equatable, Sendable {
    public enum Group: String, CaseIterable, Sendable { case silent = "Not heard as on the keyboard", byHand = "Set on the keyboard", lost = "Differs from the original" }
    public enum Kind: Int, CaseIterable, Sendable {
        case guitar, noises, ownSilent, own, sounds, keyChord, trackType, chordTable, ntt, keyRange, tempo, neverChosen, unknown
        public var group: Group { switch self { case .guitar, .noises, .ownSilent: .silent; case .tempo, .neverChosen, .unknown: .lost; default: .byHand } }
        /// Something here is silent or missing. The others only need a setting.
        public var needsALook: Bool { self == .guitar || self == .tempo || self == .ownSilent }
        /// The list of sections and tracks in the text file already says these, line by line.
        var isInTheTrackList: Bool { ![.tempo, .neverChosen, .unknown].contains(self) }
    }
    public struct Place: Hashable, Sendable { public var part: PartID, track: StyleTrack?, value: String? }
    public var kind: Kind, title: String, advice: String, places: [Place]
    public var id: Int { kind.rawValue }

    /// The places as a table: one entry for each section, with chord variations that say the same put together.
    public func table() -> [(section: PartID, rows: [(cvs: [Int], text: String)])] {
        Dictionary(grouping: places) { PartID($0.part.element, $0.part.number) }.sorted { $0.key < $1.key }.map { section, here in
            var rows: [(cvs: [Int], text: String)] = []
            for (cv, places) in Dictionary(grouping: here, by: \.part.cv).sorted(by: { $0.key < $1.key }) {
                var values: [(String?, [String])] = []
                for p in places {
                    guard let t = p.track?.title else { values.append((p.value, [])); continue }
                    if let i = values.firstIndex(where: { $0.0 == p.value }) { values[i].1.append(t) } else { values.append((p.value, [t])) }
                }
                let text = values.map { v, t in [t.joined(separator: ", "), v ?? ""].filter { !$0.isEmpty }.joined(separator: ": ") }.filter { !$0.isEmpty }.joined(separator: "; ")
                if let i = rows.firstIndex(where: { $0.text == text }) { rows[i].cvs.append(cv) } else { rows.append(([cv], text)) }
            }
            return (section, rows)
        }
    }
    func lines(of places: [Place]) -> [String] {
        var c = self; c.places = places
        return c.table().flatMap { t in t.rows.map { r in "\(t.section.title), chord variation\(r.cvs.count == 1 ? "" : "s") \(r.cvs.map(String.init).joined(separator: ", "))" + (r.text.isEmpty ? "" : ": \(r.text)") } }
    }
}

public extension Style {
    /// What to know and what to do, the most important first. Empty for a style that says nothing beyond its notes.
    var checks: [StyleCheck] { checks(ownKeys: [:]) }
    /// `ownKeys` tells on which keys the person's own sounds have a sample, as far as they are at hand.
    func checks(ownKeys: [UUID: Set<Int>]) -> [StyleCheck] {
        var at: [StyleCheck.Kind: [StyleCheck.Place]] = [:], noises = 0, chords: [String: Int] = [:]
        for id in parts.keys.sorted() {
            let cv = parts[id]!
            func add(_ k: StyleCheck.Kind, _ t: StyleTrack? = nil, _ v: String? = nil) { at[k, default: []].append(.init(part: id, track: t, value: v)) }
            for t in StyleTrack.allCases {
                let d = cv.tracks[t.rawValue]
                guard !d.notes.isEmpty else { continue }
                let squeaks = d.notes.count(where: \.isNoise)
                if squeaks > 0 { noises += squeaks; add(.noises, t, "\(squeaks)") }
                if d.isGuitar { add(.guitar, t) }
                if let o = d.own {
                    add(.own, t, "“\(o.name)”, " + (d.program.map { "number \(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\($0)" } ?? "no number yet"))
                    if !d.isGuitar, let on = ownKeys[o.id] {
                        let off = Set(d.notes.filter(d.isHeard).map(\.key)).subtracting(on).sorted()
                        if !off.isEmpty { add(.ownSilent, t, off.prefix(6).map { (t.isDrums ? GM.drums[$0].map { "\($0) " } ?? "" : "") + noteName($0) }.joined(separator: ", ") + (off.count > 6 ? " and \(off.count - 6) more" : "")) }
                    }
                } else if d.usesUserSound { add(.sounds, t) }
                if d.isDrumPattern { add(.trackType, t) }
                if let n = d.nttName, d.ntt != TrackData.usualNTT { add(.ntt, t, n) }
                if let r = d.keyRange { add(.keyRange, t, r) }
                if d.unknownSettings == true { add(.unknown, t) }
                if let c = d.source { chords[c.name, default: 0] += 1; add(.keyChord, t, c.name) }
            }
            guard !cv.isEmpty else { continue }
            if !cv.chords.isEmpty { add(.chordTable, nil, cv.chords.joined(separator: ", ")) }
            if cv.neverChosen == true { add(.neverChosen) }
            if cv.changesTempo == true { add(.tempo) }
        }
        func names(_ k: StyleCheck.Kind) -> String { StyleTrack.allCases.filter { t in at[k]!.contains { $0.track == t } }.map(\.title).joined(separator: ", ") }
        return StyleCheck.Kind.allCases.compactMap { k in
            guard let places = at[k] else { return nil }
            let title: String, advice: String
            switch k {
            case .guitar:
                (title, advice) = ("Strumming on \(names(k))", "The piano roll shows the strumming commands by name. Only the keyboard's virtual guitar can play them as they are meant. The strum this app can play is a rough guess. Set the Track Type to Guitar on the keyboard.")
            case .noises:
                (title, advice) = ("\(noises) RX noise\(noises == 1 ? "" : "s")", "Such as string squeaks. Kept and exported, but only the keyboard's own sounds have them.")
            case .ownSilent:
                (title, advice) = ("Notes without a sample: \(names(k))", "Your own sound has nothing on these keys, so the notes are silent. Move the notes, for drums with Track > Remap Drums, or add samples for these keys.")
            case .own:
                let kits = StyleTrack.allCases.filter { t in !t.isDrums && places.contains { $0.track == t && parts[$0.part]!.tracks[t.rawValue].own?.isKit == true } }.map(\.title)
                (title, advice) = ("Your own sounds: \(names(k))", "A style file holds only the number of a sound, not the sound. Put these sounds on the keyboard first. Then type the numbers they have there under Bank and Program Numbers." + (kits.isEmpty ? "" : " With a drum kit, \(kits.joined(separator: ", ")) also \(kits.count == 1 ? "needs" : "need") the Track Type Drum there."))
            case .sounds:
                (title, advice) = ("Sounds from the original set: \(names(k))", "They are not built into the keyboard. Load that set's sounds first, or choose other sounds.")
            case .keyChord:
                let main = chords.min { ($1.value, $0.key) < ($0.value, $1.key) }!.key
                (title, advice) = ("Key/Chord: \(chords.count == 1 ? "" : "mostly ")\(main)", "The key and chord each track was recorded in. The mixer shows them.")
            case .trackType: (title, advice) = ("Track Type Drum: \(names(k))", "These accompaniment tracks play drum patterns, which must not follow the chords.")
            case .chordTable: (title, advice) = ("Chord Table", "Some chords play another chord variation. Set the same Chord Table on the keyboard.")
            case .ntt: (title, advice) = ("Note Transposition Table (NTT)", "Parallel/Fifth, except on some tracks. Select a track in the mixer to see its own.")
            case .keyRange: (title, advice) = ("Key range", "Some tracks stay within a range of keys. Select a track in the mixer to see it.")
            case .tempo: (title, advice) = ("Tempo changes", "The original changes its tempo here. The changes are left out.")
            case .neverChosen: (title, advice) = ("Chord variations that never play", "The original Chord Table seems never to choose them.")
            case .unknown: (title, advice) = ("Track settings this app can't read", "The file holds more settings for some tracks. Compare these tracks with the original.")
            }
            return StyleCheck(kind: k, title: title, advice: advice, places: places)
        }
    }

    /// One line that says what matters most. `strums` if the rough strum is on.
    static func summary(_ checks: [StyleCheck], strums: Bool = false) -> String? {
        guard !checks.isEmpty else { return nil }
        var out: [String] = []
        func tracks(_ k: StyleCheck.Kind) -> Int { Set(checks.first { $0.kind == k }?.places.map(\.track) ?? []).count }
        let guitars = tracks(.guitar), sounds = tracks(.sounds)
        if guitars > 0 { out.append("\(guitars) of 8 tracks \(guitars == 1 ? "is a guitar track" : "are guitar tracks"), \(strums ? "strummed only roughly" : "silent") here.") }
        if sounds > 0 { out.append("\(sounds) of 8 tracks need\(sounds == 1 ? "s" : "") the set's own sounds.") }
        let hand = checks.count { $0.kind.group == .byHand && $0.kind != .sounds && $0.kind != .own }, rest = checks.count { $0.kind.group == .lost }
        if hand > 0 { out.append("\(hand) thing\(hand == 1 ? "" : "s") to set on the keyboard.") }
        if out.isEmpty { out.append(rest > 0 ? "\(rest) thing\(rest == 1 ? " differs" : "s differ") from the original." : "\(checks[0].title): not heard here.") }
        return out.joined(separator: " ")
    }
}
