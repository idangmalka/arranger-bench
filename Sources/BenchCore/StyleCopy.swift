import Foundation

/// Brings music from one place to another, in the same style or from another one. The source can be any style or pad this app opens.
public struct StyleCopy: Equatable, Sendable {
    public enum What: String, CaseIterable, Sendable, Identifiable {
        case section = "Section", variation = "Chord Variation", track = "Track"
        public var id: String { rawValue }
    }
    public var what: What, from: PartID, to: PartID
    /// For a single track only.
    public var fromTrack: StyleTrack, toTrack: StyleTrack
    public init(_ what: What, from: PartID, to: PartID, track: StyleTrack = .bass, onto: StyleTrack? = nil) {
        self.what = what; self.from = from; self.to = to; fromTrack = track; toTrack = onto ?? track
    }
    public struct Result: Sendable {
        public var style: Style
        /// What could not come along or is different now, in plain words.
        public var notes: [String]
    }
}

public extension Style {
    /// Carries out a copy, from `other` or, with nil, from this style. Throws with the reason where it can't be done at all.
    func copying(_ c: StyleCopy, from other: Style? = nil) throws -> StyleCopy.Result {
        var job = StyleCopyJob(into: self, from: other ?? self, isSame: other == nil)
        try job.run(c)
        return .init(style: job.new, notes: job.notes())
    }
}

private struct StyleCopyJob {
    var new: Style
    let old: Style, other: Style, isSame: Bool, file: StyleFile?, theirs: StyleFile?
    private var said: [(order: Int, text: String, places: [String])] = [], plain: [String] = []

    init(into style: Style, from other: Style, isSame: Bool) {
        new = style; old = style; self.other = other; self.isSame = isSame
        file = style.file; theirs = isSame ? file : other.file
    }

    // MARK: What is said

    private enum Loss: Int, CaseIterable {
        case strumming, guitarTrack, kind, melodic, noises, controllers, chord, noChord, sound, ntt, keys, userSound, unknown, tempoChanges, late, cut, repeated, rounded
        func text(_ p: String) -> String {
            switch self {
            case .strumming: "Strumming stays behind on \(p). Guitar Mode commands only work where the open style's file has the same kind of guitar track, with the same commands."
            case .guitarTrack: "Left out on \(p). That is a Guitar Mode track in the open style, so notes there would play as strumming."
            case .kind: "Left out on \(p). Drum parts and parts that follow the chords can't trade places in a Korg file."
            case .melodic: "Left out on \(p). The percussion there is stored like a melody, and how the keyboard moves it with the chords is not known."
            case .noises: "RX noises are left out on \(p), because it is not known how a .STG file marks them."
            case .controllers: "Controllers that Korg styles do not use are left out on \(p)."
            case .chord: "The key and chord is not set on \(p), because Korg does not have the original one. Choose it in the mixer."
            case .noChord: "The source does not say in which key and chord \(p) was recorded. Choose it in the mixer."
            case .sound: "The section keeps its own sound, expression and track settings on \(p), because its other chord variations use them too."
            case .ntt: "The NTT stays as it is on \(p). The open style's file has no known way to hold the one of the source. Set it on the keyboard."
            case .keys: "The key range stays as it is on \(p). The one of the source goes beyond those seen in Korg styles. Set it on the keyboard."
            case .userSound: "The sound on \(p) was loaded by a user. It is not part of the style. Load it on the keyboard too, or choose another."
            case .unknown: "The source has track settings on \(p) that nobody has identified. They stay behind."
            case .tempoChanges: "Tempo changes stay behind in \(p)."
            case .late: "Notes past the last bar stay behind in \(p)."
            case .cut: "Only the first bars fit: \(p)."
            case .repeated: "The part is shorter than the section and is repeated to fill it: \(p)."
            case .rounded: "Some times had to be rounded on \(p), by less than a hundredth of a beat, because the two files count time in different steps."
            }
        }
    }
    private mutating func say(_ l: Loss, _ place: String) {
        if let i = said.firstIndex(where: { $0.order == l.rawValue }) { if !said[i].places.contains(place) { said[i].places.append(place) } } else { said.append((l.rawValue, "", [place])) }
    }
    func notes() -> [String] { plain + said.sorted { $0.order < $1.order }.map { Loss(rawValue: $0.order)!.text($0.places.joined(separator: "; ")) } }

    // MARK: Doing it

    mutating func run(_ c: StyleCopy) throws {
        let section = PartID(c.to.element, c.to.number), room = (1...c.to.element.chordVariations).map { PartID(section.element, section.number, $0) }.filter { file?.room?.contains($0) ?? true }
        switch c.what {
        case .section:
            let theirs = (1...c.from.element.chordVariations).compactMap { n in other.parts[PartID(c.from.element, c.from.number, n)].flatMap { $0.isEmpty ? nil : (n, $0) } }
            guard !theirs.isEmpty else { throw FormatError("\(c.from.title) has no notes.") }
            guard isSame == false || PartID(c.from.element, c.from.number) != section else { throw FormatError("Choose another section.") }
            // Each keeps its number where there is a place for it. The numbers matter to nothing but the Chord Table, which is adjusted.
            var place: [Int: PartID] = [:], free = room
            for (n, _) in theirs { if let i = free.firstIndex(where: { $0.cv == n }) { place[n] = free.remove(at: i) } }
            for (n, _) in theirs where place[n] == nil && !free.isEmpty { place[n] = free.removeFirst() }
            let lost = theirs.map(\.0).filter { place[$0] == nil }
            guard !place.isEmpty else { throw FormatError("The file of the open style has no room for \(section.title).") }
            if !lost.isEmpty { plain.append("\(section.title) holds \(room.count) chord variation\(room.count == 1 ? "" : "s"), so chord variation\(lost.count == 1 ? "" : "s") \(lost.map(String.init).joined(separator: ", ")) of \(c.from.title) stay\(lost.count == 1 ? "s" : "") behind.") }
            // What an older bank can't leave out stays in it, unheard.
            let kept = room.filter { p in !place.values.contains(p) && old.parts[p]?.isEmpty == false && file?.canDelete == false }
            for p in room { if !kept.contains(p) { new.parts[p] = nil } }
            for p in room.isEmpty ? [] : (1...section.element.chordVariations).map({ PartID(section.element, section.number, $0) }) where !room.contains(p) { new.parts[p] = nil }
            let meter = fixedMeter(section, among: kept)
            for (n, cv) in theirs { if let p = place[n] { new.parts[p] = try brought(cv, from: PartID(c.from.element, c.from.number, n), to: p, meter: meter) } }
            try mustPlay(place.values)
            // One whose tracks all stayed behind can't play a chord either.
            place = place.filter { new.parts[$0.value]?.isEmpty == false }
            let first = place.values.map(\.cv).min()!, from = PartID(c.from.element, c.from.number)
            if let t = other.shownTable(from, self.theirs) {
                var missed: [String] = []
                // An entry for a chord variation that stayed behind, or never had notes, goes to the first one.
                var table = t.enumerated().map { i, n in
                    if let p = place[n] { return p.cv }
                    if theirs.contains(where: { $0.0 == n }), i < KorgSet.chordTypes.count { missed.append(KorgSet.chordTypes[i]) }
                    return first
                }
                if table.count < KorgSet.chordTypes.count, file?.tables[section].map({ $0.count > table.count }) ?? true {
                    plain.append("The source's Chord Table has no entry for \(KorgSet.chordTypes[table.count...].joined(separator: " and ")). Chord variation \(first) plays them.")
                    table += [Int](repeating: first, count: KorgSet.chordTypes.count - table.count)
                }
                if !missed.isEmpty { plain.append("Chord variation \(first) plays the chords of those that stayed behind: \(missed.joined(separator: ", ")).") }
                new.chordTables = (new.chordTables ?? [:]).merging([section: table]) { $1 }
            } else {
                new.chordTables = (new.chordTables ?? [:]).merging([section: [Int](repeating: first, count: KorgSet.chordTypes.count)]) { $1 }
                plain.append("The source's Chord Table names chords that Korg does not have, so chord variation \(first) plays every chord. Change it in the Chord Table.")
            }
            if !kept.isEmpty { plain.append("\(PartID.list(kept)) can't be left out of a bank of this older kind. It stays, but no chord plays it.") }
            new.syncChordTables()
        case .variation:
            guard let cv = other.parts[c.from], !cv.isEmpty else { throw FormatError("\(c.from.name) has no notes.") }
            guard !isSame || c.from != c.to else { throw FormatError("Choose another place.") }
            guard room.contains(c.to) else { throw FormatError("The file of the open style has no room for \(c.to.name).") }
            let table = old.shownTable(section, file), others = room.filter { $0 != c.to && old.parts[$0]?.isEmpty == false }
            // One without notes counts too, because the file holds its length.
            var made = try brought(cv, from: c.from, to: c.to, meter: fixedMeter(section, among: others + room.filter { $0 != c.to && old.parts[$0]?.isEmpty == true }))
            // The Chord Table belongs to the place, not to the music.
            made.chords = old.parts[c.to]?.chords ?? []; made.neverChosen = old.parts[c.to]?.neverChosen
            new.parts[c.to] = made
            try mustPlay([c.to])
            if let table {
                new.show(table, section)
                if !others.isEmpty, !table.contains(c.to.cv) { plain.append("No chord plays \(c.to.name) yet. Choose its chords in the Chord Table.") }
            }
        case .track:
            guard let cv = other.parts[c.from], !cv.tracks[c.fromTrack.rawValue].notes.isEmpty else { throw FormatError("\(c.from.name), \(c.fromTrack.title) has no notes.") }
            guard !isSame || c.from != c.to || c.fromTrack != c.toTrack else { throw FormatError("Choose another place.") }
            guard var mine = new.parts[c.to] else { throw FormatError("\(c.to.name) is empty. Create it first, or copy the whole chord variation.") }
            var one = cv
            for t in one.tracks.indices where t != c.fromTrack.rawValue { one.tracks[t] = TrackData() }
            one = scaled(one, c.from)
            let bar = mine.barTicks(new.ppq), long = one.length(new.ppq), end = mine.length(new.ppq)
            guard one.barTicks(new.ppq) == bar || long % bar == 0 || end % long == 0 else { throw FormatError("The part is in \(cv.beats)/\(cv.beatUnit) and \(c.to.name) is in \(mine.beats)/\(mine.beatUnit). It does not fill whole bars there.") }
            let spot = "\(c.to.name), \(c.toTrack.title)"
            guard let d = track(one.tracks[c.fromTrack.rawValue], c.from, c.fromTrack, c.to, c.toTrack) else { throw FormatError(notes().joined(separator: " ")) }
            var full = d
            if (one.beats, one.beatUnit) != (mine.beats, mine.beatUnit) { plain.append("\(c.from.name) is in \(one.beats)/\(one.beatUnit) and \(c.to.name) in \(mine.beats)/\(mine.beatUnit), so the same music is counted in other bars there.") }
            if long < end {
                full.notes = []; full.controls = []
                for from in stride(from: 0, to: end, by: long) {
                    full.notes += d.notes.map { $0.copy(tick: $0.tick + from, length: $0.length) }
                    full.controls += d.controls.map { MIDIEvent($0.tick + from, $0.kind) }
                }
                say(.repeated, "\(one.bars) bar\(one.bars == 1 ? "" : "s")\((one.beats, one.beatUnit) == (mine.beats, mine.beatUnit) ? "" : " of \(one.beats)/\(one.beatUnit)") in \(mine.bars)")
            }
            mine.tracks[c.toTrack.rawValue] = full
            if long > end { say(.cut, "\(mine.bars) of \(long / bar)") }
            // Only this track is cut at the end. Notes that others hold past it stay.
            var cut = mine
            cut.clip(new.ppq)
            mine.tracks[c.toTrack.rawValue] = cut.tracks[c.toTrack.rawValue]
            guard !mine.tracks[c.toTrack.rawValue].notes.isEmpty else { throw FormatError("\(c.from.name), \(c.fromTrack.title) has no notes in its first \(mine.bars) bar\(mine.bars == 1 ? "" : "s"), and more do not fit.") }
            if cv.changesTempo == true { say(.tempoChanges, spot) }
            new.parts[c.to] = mine
        }
        if c.what != .track { shareSounds(section, on: c.what == .section ? room : [c.to]) }
        if !isSame {
            if other.bpm != new.bpm, other.tempoUnknown != true { plain.append("It plays at the tempo of the open style, \(Self.bpm(new.bpm)) BPM. The source has \(Self.bpm(other.bpm)) BPM.") }
            plain.append("Effects, pan and mixer balance are not part of the copy. Compare it by ear.")
            let used = Set(new.parts.values.flatMap(\.tracks).compactMap { d in d.program.map { "\(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\($0)" } })
            let names = (other.soundNames ?? [:]).filter { used.contains($0.key) }
            // Two sets can have different sounds in one place. The open style's name stays.
            if !names.isEmpty { new.soundNames = (new.soundNames ?? [:]).merging(names) { a, _ in a } }
        }
    }
    /// A Korg file has one sound for a track of a section, so where a track of the copy is empty it shows the one that plays in the others.
    /// Chord variations outside the copy stay as they are.
    private mutating func shareSounds(_ section: PartID, on places: [PartID]) {
        guard file != nil else { return }
        let all = (1...section.element.chordVariations).map { PartID(section.element, section.number, $0) }
        for t in StyleTrack.allCases {
            guard let one = all.compactMap({ new.parts[$0]?.tracks[t.rawValue] }).first(where: { !$0.notes.isEmpty }) else { continue }
            for p in places where new.parts[p]?.tracks[t.rawValue].notes.isEmpty == true {
                var d = new.parts[p]!.tracks[t.rawValue]
                (d.bankMSB, d.bankLSB, d.program, d.expression, d.volume) = (one.bankMSB, one.bankLSB, one.program, one.expression, one.volume)
                if d != new.parts[p]!.tracks[t.rawValue] { new.parts[p]!.tracks[t.rawValue] = d }
            }
        }
    }
    private static func bpm(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }

    /// A copy that leaves everything behind is none, and would only clear what is there.
    private func mustPlay(_ places: some Sequence<PartID>) throws {
        guard !places.contains(where: { new.parts[$0]?.isEmpty == false }) else { return }
        throw FormatError("Nothing here can be copied. " + said.sorted { $0.order < $1.order }.map { Loss(rawValue: $0.order)!.text($0.places.joined(separator: "; ")) }.joined(separator: " "))
    }

    /// The time signature this section must have: a .STG file has one that can't be changed, and a bank has one for the whole section.
    private func fixedMeter(_ section: PartID, among others: [PartID]) -> ChordVariation? {
        file?.meters[section] ?? (file == nil ? nil : others.lazy.compactMap { new.parts[$0] }.first)
    }

    private mutating func brought(_ cv: ChordVariation, from: PartID, to: PartID, meter: ChordVariation?) throws -> ChordVariation {
        var out = scaled(cv, from)
        let now = old.parts[to]
        for t in StyleTrack.allCases { out.tracks[t.rawValue] = track(out.tracks[t.rawValue], from, t, to, t) ?? cleared(to, t) }
        out.chords = []; out.neverChosen = nil; out.changesTempo = now?.changesTempo
        if cv.changesTempo == true, !(isSame && from == to) { say(.tempoChanges, from.name) }
        if let m = meter, (m.beats, m.beatUnit) != (out.beats, out.beatUnit) {
            let long = out.length(new.ppq), bar = m.barTicks(new.ppq)
            guard long % bar == 0 else { throw FormatError("\(from.name) is \(out.bars) bar\(out.bars == 1 ? "" : "s") of \(out.beats)/\(out.beatUnit), which does not fill whole bars of \(m.beats)/\(m.beatUnit). \(to.title) has to stay in \(m.beats)/\(m.beatUnit)\(file?.isStage == true ? ", because this app can't change that in a .STG file" : ", because all its chord variations share one time signature").") }
            plain.append("\(from.name) is in \(out.beats)/\(out.beatUnit). \(to.title) has to stay in \(m.beats)/\(m.beatUnit), so the same music is now counted in \(long / bar) bar\(long / bar == 1 ? "" : "s") of that.")
            out.bars = long / bar; out.beats = m.beats; out.beatUnit = m.beatUnit
        }
        guard out.bars <= ChordVariation.mostBars else { throw FormatError("\(from.name) is longer than the \(ChordVariation.mostBars) bars a Korg style can have.") }
        return out
    }

    /// The music in this style's time, without what lies past the last bar.
    private mutating func scaled(_ cv: ChordVariation, _ from: PartID) -> ChordVariation {
        var cv = cv
        if cv.tracks.contains(where: { $0.notes.contains { $0.tick >= cv.length(other.ppq) } }) { say(.late, from.name) }
        cv.clip(other.ppq)
        guard other.ppq != new.ppq else { for t in cv.tracks.indices { cv.tracks[t].notes = cv.tracks[t].notes.map { $0.copy(tick: $0.tick, length: $0.length) } }; return cv }
        func f(_ t: Int) -> Int { (t * new.ppq * 2 + other.ppq) / (other.ppq * 2) }
        for t in StyleTrack.allCases {
            let d = cv.tracks[t.rawValue]
            if d.notes.contains(where: { $0.tick * new.ppq % other.ppq != 0 || ($0.tick + $0.length) * new.ppq % other.ppq != 0 }) { say(.rounded, "\(from.name), \(t.title)") }
            cv.tracks[t.rawValue].notes = d.notes.map { n in n.copy(tick: f(n.tick), length: max(1, f(n.tick + n.length) - f(n.tick))) }
            cv.tracks[t.rawValue].controls = d.controls.map { MIDIEvent(f($0.tick), $0.kind) }
        }
        return cv
    }

    /// The settings that a track of a section has already, in whichever chord variation shows them.
    private func there(_ to: PartID, _ t: StyleTrack) -> TrackData {
        let near = [to] + (1...to.element.chordVariations).map { PartID(to.element, to.number, $0) }
        let all = near.compactMap { old.parts[$0]?.tracks[t.rawValue] }
        return all.first { !$0.notes.isEmpty } ?? all.first { $0.program != nil } ?? TrackData()
    }
    private func cleared(_ to: PartID, _ t: StyleTrack) -> TrackData {
        var d = old.parts[to]?.tracks[t.rawValue] ?? there(to, t)
        d.notes = []; d.controls = []; d.isDrumPattern = false
        d.isGuitar = file?.strums[to]?[t] != nil
        return d
    }

    /// The part as it can stand in its new place, or nil if it can't.
    private mutating func track(_ d: TrackData, _ from: PartID, _ s: StyleTrack, _ to: PartID, _ t: StyleTrack) -> TrackData? {
        let place = "\(from.name), \(s.title)"
        guard !d.notes.isEmpty else { return nil }
        let there = there(to, t), strum = file?.strums[to]?[t]
        if let file {
            if d.isGuitar {
                let mine = theirs?.strums[from]?[s]
                guard isSame, s == t, let strum, let mine, strum.chords == mine.chords, strum.chords.count < 2, Set(d.notes.map { [$0.key, $0.velocity, $0.isNoise ? 1 : 0] }).isSubset(of: strum.commands) else { say(.strumming, place); return nil }
            } else if strum != nil || file.kinds[t] == 3 { say(.guitarTrack, "\(to.name), \(t.title)"); return nil } else {
                let kind = file.kinds[t] ?? (t.isDrums ? 0 : t == .bass ? 1 : 2), isDrums = s.isDrums || d.isDrumPattern
                if isDrums, kind != 0, t.isDrums { if !(isSame && s == t) { say(.melodic, "\(to.name), \(t.title)"); return nil } } else if isDrums != (kind == 0) { say(.kind, place); return nil }
            }
        } else if (s.isDrums || d.isDrumPattern) != t.isDrums, t.isDrums || t == .bass { say(.kind, place); return nil }

        var out = d
        if file?.isStage == true, d.notes.contains(where: \.isNoise) { out.notes.removeAll(where: \.isNoise); say(.noises, place) }
        out.isDrumPattern = !t.isDrums && (s.isDrums || d.isDrumPattern)
        out.controls = d.controls.compactMap { e in if case let .channel(st, a, b) = e.kind { MIDIEvent(e.tick, .channel(status: st & 0xF0 | UInt8(t.channel), d1: a, d2: b)) } else { nil } }
        if !isSame, old.korg != nil || old.stage != nil {
            let kept = out.controls.filter { $0.isKept(by: file?.isStage == true ? .pa5x : .pa4x) }
            if kept.count < out.controls.count { out.controls = kept; say(.controllers, place) }
        }
        if t.isDrums || out.isDrumPattern { out.source = nil } else if !d.isGuitar {
            if let c = d.source, !KorgSet.chordTypes.contains(c.type), file != nil { out.source = nil; say(.chord, "\(to.name), \(t.title)") } else if d.source == nil, !isSame { say(.noChord, "\(to.name), \(t.title)") }
        }
        if d.unknownSettings == true, !isSame { say(.unknown, place) }

        // One sound for the whole section, so the music comes without its own where another chord variation needs what is there.
        let others = (1...to.element.chordVariations).map { PartID(to.element, to.number, $0) }.filter { $0 != to }
        let isShared = file != nil && others.contains { new.parts[$0]?.tracks[t.rawValue].notes.isEmpty == false }
        let holder = isShared ? others.compactMap { new.parts[$0]?.tracks[t.rawValue] }.first { !$0.notes.isEmpty }! : there
        func sound(_ x: TrackData) -> [Int?] { [x.bankMSB, x.bankLSB, x.program, x.expression, x.ntt, x.lowKey, x.highKey] }
        if isShared {
            if sound(d) != sound(holder) { say(.sound, "\(to.name), \(t.title)") }
            (out.bankMSB, out.bankLSB, out.program, out.expression, out.volume) = (holder.bankMSB, holder.bankLSB, holder.program, holder.expression, holder.volume)
        } else {
            if d.program == nil || s.isDrums != t.isDrums { (out.bankMSB, out.bankLSB, out.program) = (there.bankMSB, there.bankLSB, there.program) }
            if file?.isStage == false { out.volume = holder.volume }
            out.expression = d.expression ?? there.expression
            if out.usesUserSound, !isSame { say(.userSound, place) }
        }
        out.unknownSettings = there.unknownSettings
        // What the file can't take stays as it is there.
        let settings = !t.isDrums && !out.isGuitar && !out.isDrumPattern
        if file != nil {
            let hasPlace = file!.isStage || file!.ntt.contains(PartID(to.element, to.number)), choices = TrackData.nttChoices(t, isStage: file!.isStage)
            if isShared || !settings { (out.ntt, out.lowKey, out.highKey) = (holder.ntt, holder.lowKey, holder.highKey) } else {
                let spot = "\(to.name), \(t.title)"
                if !hasPlace || !(d.ntt.map(choices.contains) ?? false) { out.ntt = holder.ntt; if let n = d.ntt, n != holder.ntt { say(.ntt, spot) } }
                if let l = d.lowKey, let h = d.highKey {
                    if !(TrackData.lowKeys.contains(l) && TrackData.highKeys.contains(h) && l <= h), [l, h] != [holder.lowKey, holder.highKey] { (out.lowKey, out.highKey) = (holder.lowKey, holder.highKey); say(.keys, spot) }
                } else { (out.lowKey, out.highKey) = (holder.lowKey, holder.highKey) }
            }
        }
        if !settings { (out.ntt, out.lowKey, out.highKey) = (nil, nil, nil) }
        return out.notes.isEmpty ? nil : out
    }
}
