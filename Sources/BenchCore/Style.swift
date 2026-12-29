import Foundation

public enum StyleTrack: Int, CaseIterable, Identifiable, Sendable {
    case bass, drum, perc, acc1, acc2, acc3, acc4, acc5
    public var id: Int { rawValue }
    /// Zero-based MIDI channel: Bass is channel 9, Drum 10, up to Accompaniment 5 on 16.
    public var channel: Int { rawValue + 8 }
    public var isDrums: Bool { self == .drum || self == .perc }
    public var title: String { ["Bass", "Drum", "Perc", "Acc 1", "Acc 2", "Acc 3", "Acc 4", "Acc 5"][rawValue] }
}

public struct PartID: Hashable, Comparable, Sendable, Codable {
    public enum Element: String, CaseIterable, Sendable, Codable {
        case variation = "v", intro = "i", fill = "f", breakdown = "b", ending = "e"
        public var title: String { ["v": "Variation", "i": "Intro", "f": "Fill", "b": "Break", "e": "Ending"][rawValue]! }
        /// Every Pa model has 4 variations, 3 intros, 4 fills, a break and 3 endings.
        public var count: Int { switch self { case .variation, .fill: 4; case .intro, .ending: 3; case .breakdown: 1 } }
        public var chordVariations: Int { self == .variation ? 6 : 2 }
        var order: Int { Self.allCases.firstIndex(of: self)! }
    }
    public var element: Element
    public var number: Int
    public var cv: Int
    public init(_ element: Element, _ number: Int, _ cv: Int = 1) { self.element = element; self.number = number; self.cv = cv }

    /// Parses Korg's marker naming, such as `v1cv3`. Capitals are accepted here, but never written.
    public init?(marker: String) {
        let text = marker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // The Break has no number. Korg's text gives "br" and its example files "brcv1" and "brcv2".
        if let i = ["br", "brcv1", "brcv2"].firstIndex(of: text) { self.init(.breakdown, 1, max(1, i)); return }
        let c = Array(text)
        guard c.count == 5, c[2] == "c", c[3] == "v", let e = Element(rawValue: String(c[0])),
              let n = c[1].wholeNumberValue, let v = c[4].wholeNumberValue,
              (1...e.count).contains(n), (1...e.chordVariations).contains(v) else { return nil }
        self.init(e, n, v)
    }
    public var marker: String { element == .breakdown ? "brcv\(cv)" : "\(element.rawValue)\(number)cv\(cv)" }
    public var title: String { element == .breakdown ? "Break" : "\(element.title) \(number)" }
    /// The whole name in words. The marker is for files only.
    public var name: String { "\(title), chord variation \(cv)" }
    /// Several in words: "Variation 1 (chord variations 1, 2), Break (chord variation 1)".
    public static func list(_ ids: some Sequence<PartID>) -> String {
        Dictionary(grouping: ids) { PartID($0.element, $0.number) }.sorted { $0.key < $1.key }
            .map { "\($0.key.title) (chord variation\($0.value.count == 1 ? "" : "s") \($0.value.map(\.cv).sorted().map(String.init).joined(separator: ", ")))" }.joined(separator: ", ")
    }
    /// Looks like a section name, whether or not a Korg style has room for it.
    static func isSectionShaped(_ s: String) -> Bool {
        s.range(of: "^([a-z][0-9]|br)(cv[0-9])?$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    public static func < (a: Self, b: Self) -> Bool { (a.element.order, a.number, a.cv) < (b.element.order, b.number, b.cv) }
}

public struct StyleNote: Identifiable, Equatable, Sendable, Codable {
    public var id = UUID()
    public var tick: Int, length: Int, key: Int, velocity: Int
    /// Optional so that projects saved before this existed still open.
    private var noise: Bool?
    /// One of Korg's RX noises, such as a string squeak. The keyboard plays it as a noise of the sound; on any other
    /// instrument it would be a wrong note, so the preview leaves it out.
    public var isNoise: Bool { get { noise ?? false } set { noise = newValue ? true : nil } }
    public init(tick: Int, length: Int, key: Int, velocity: Int, isNoise: Bool = false) {
        self.tick = tick; self.length = length; self.key = key; self.velocity = velocity; self.isNoise = isNoise
    }
    /// Another note like this one. A copy of a noise is a noise.
    public func copy(tick: Int, length: Int) -> StyleNote { StyleNote(tick: tick, length: length, key: key, velocity: velocity, isNoise: isNoise) }
}

/// The key and chord a track was recorded in. The keyboard transposes from here.
public struct SourceChord: Equatable, Hashable, Sendable, Codable {
    public var root: Int
    public var type: String
    public init(root: Int, type: String) { self.root = root; self.type = type }
    public var name: String { ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"][((root % 12) + 12) % 12] + (type == "Maj" ? "" : type.hasPrefix("m") ? type : " " + type) }
}

public struct TrackData: Equatable, Sendable, Codable {
    public var bankMSB: Int?
    public var bankLSB: Int?
    public var program: Int?
    /// A sound of the person's own, which plays here in place of the one the numbers name. The numbers are what a Korg file gets.
    public var own: OwnSound?
    public var expression: Int?
    /// Mixer volume. Korg drops it from MIDI imports, so it is listed in the keyboard notes and used for listening.
    public var volume: Int?
    public var notes: [StyleNote] = []
    /// Pitch bend, modulation and other controllers, carried through untouched.
    public var controls: [MIDIEvent] = []
    public var source: SourceChord?
    // What a Korg file says about the track and a MIDI file cannot carry. All optional, so that older projects still open.
    /// The number of the Note Transposition Table, see `nttName`.
    public var ntt: Int?
    public var lowKey: Int?, highKey: Int?
    /// The Track Type, where it is not the usual one for the track.
    private var type: String?
    /// The notes are commands of Korg's Guitar Mode, see `GuitarMode`.
    public var isGuitar: Bool { get { type == "guitar" } set { type = newValue ? "guitar" : isGuitar ? nil : type } }
    /// An accompaniment track that plays a drum pattern, which must not follow the chords.
    public var isDrumPattern: Bool { get { type == "drum" } set { type = newValue ? "drum" : isDrumPattern ? nil : type } }
    /// The file holds settings of this track that nobody has identified.
    public var unknownSettings: Bool?
    public init() {}
}

public extension TrackData {
    static let usualNTT = 1
    var nttName: String? { ntt.map { [0: "Parallel/Root", 1: "Parallel/Fifth", 2: "Parallel/i-Series", 3: "Parallel/No Transpose", 32: "Fixed/Chord", 35: "Fixed/No Transpose"][$0] ?? "Unknown (\($0))" } }
    /// Only where the file narrows it. The usual range is that of a piano.
    var keyRange: String? { lowKey.flatMap { l in highKey.map { l > 21 || $0 < 108 ? "\(noteName(l)) to \(noteName($0))" : nil } } ?? nil }
    var trackType: String? { isGuitar ? "Guitar" : isDrumPattern ? "Drum" : nil }
    /// Banks 120 and 121 with 64 or more after them hold the sounds a user loaded: USER01.PCG, USER02.PCG, USERDK.PCG.
    var usesUserSound: Bool { KorgSetIndex.Address(msb: bankMSB ?? 0, lsb: bankLSB ?? 0, program: 0).isUser }
}

/// First in, first out, without shifting the whole list on every pop.
struct NoteQueue {
    private var items: [Int] = [], head = 0
    mutating func push(_ i: Int) { items.append(i) }
    mutating func pop() -> Int? { guard head < items.count else { return nil }; head += 1; return items[head - 1] }
}

public struct ChordVariation: Equatable, Sendable, Codable {
    public var bars: Int
    public var beats: Int
    public var beatUnit: Int
    public var tracks: [TrackData]
    /// Chords this variation was written for, when the source file said so.
    public var chords: [String] = []
    /// The original Chord Table gives no chord to this variation.
    public var neverChosen: Bool?
    /// The original changes its tempo inside, which is left out here.
    public var changesTempo: Bool?
    public var isEmpty: Bool { tracks.allSatisfy { $0.notes.isEmpty } }
    public init(bars: Int = 1, beats: Int = 4, beatUnit: Int = 4) {
        self.bars = bars; self.beats = beats; self.beatUnit = beatUnit
        tracks = StyleTrack.allCases.map { _ in TrackData() }
    }
    public func barTicks(_ ppq: Int) -> Int { max(1, ppq * 4 * beats / beatUnit) }
    public func length(_ ppq: Int) -> Int { bars * barTicks(ppq) }

    /// Drops or shortens anything past the last bar. A pedal or bend whose release is cut off is released at the end.
    public mutating func clip(_ ppq: Int) {
        let end = length(ppq)
        for t in tracks.indices {
            tracks[t].notes.removeAll { $0.tick >= end }
            for n in tracks[t].notes.indices { tracks[t].notes[n].length = min(tracks[t].notes[n].length, end - tracks[t].notes[n].tick) }
            tracks[t].controls = Self.clip(tracks[t].controls, end)
        }
    }

    /// By time. Events of one tick keep their order.
    static func inOrder(_ controls: [MIDIEvent]) -> [MIDIEvent] { controls.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element) }

    static func clip(_ controls: [MIDIEvent], _ end: Int) -> [MIDIEvent] {
        var pedal = false, bent = false, release: [MIDIEvent] = [], sawPedal = false, sawBend = false
        // An event that was added or moved in the list can stand anywhere in it.
        for e in inOrder(controls) {
            guard case let .channel(st, a, b) = e.kind else { continue }
            if st & 0xF0 == 0xB0, a == 64 {
                if e.tick < end { pedal = b >= 64 } else if pedal, !sawPedal { sawPedal = true; release.append(MIDIEvent(max(0, end - 1), .channel(status: st, d1: 64, d2: 0))) }
            } else if st & 0xF0 == 0xE0 {
                if e.tick < end { bent = !(a == 0 && b == 64) } else if bent, !sawBend { sawBend = true; release.append(MIDIEvent(max(0, end - 1), .channel(status: st, d1: 0, d2: 64))) }
            }
        }
        return controls.filter { $0.tick < end } + release
    }
}

public struct Style: Equatable, Sendable, Codable {
    public var name: String
    public var ppq = 480
    public var bpm = 120.0
    /// True while the opened file named no tempo and nobody has set one.
    public var tempoUnknown: Bool?
    /// What the opened file held that a MIDI file cannot carry. Kept, so that it is there again at export.
    public var fileNotes: [String]?
    /// What the set the style came from calls its user sounds, by "bank.LSB.program".
    public var soundNames: [String: String]?
    /// The original bytes of a style opened from a .STY bank, so that it can be saved in that format again.
    public var korg: KorgStyleSource?
    /// The same for a style opened from a .STG file.
    public var stage: KorgStageSource?
    public func soundName(_ a: KorgSetIndex.Address) -> String? { soundNames?["\(a.msb).\(a.lsb).\(a.program)"] }
    /// Keeps the names of the sounds this style plays.
    public mutating func nameSounds(from set: KorgSetIndex) {
        var out: [String: String] = [:]
        for t in parts.values.flatMap(\.tracks) {
            guard let m = t.bankMSB, let l = t.bankLSB, let p = t.program, let n = set.name(.init(msb: m, lsb: l, program: p)), !n.isEmpty else { continue }
            out["\(m).\(l).\(p)"] = n
        }
        soundNames = out.isEmpty ? nil : out
    }
    public static let noTempoNote = "The file's tempo could not be read, so 120 BPM is used here. Type the real tempo to hear it at the right speed."
    public var parts: [PartID: ChordVariation] = [:]
    /// Chord Tables that were set here, by section, see `setChordTable`. All others stay as the file has them.
    public var chordTables: [PartID: [Int]]?
    public init(name: String) { self.name = name }

    /// A new style: every element present, empty, with General MIDI sounds chosen.
    public static func template(name: String = "New Style") -> Style {
        var s = Style(name: name)
        for e in PartID.Element.allCases {
            for n in 1...e.count {
                var cv = ChordVariation(bars: e == .variation ? 2 : 1)
                cv.setDefaultSounds()
                s.parts[PartID(e, n)] = cv
            }
        }
        return s
    }
}

extension ChordVariation {
    public mutating func setDefaultSounds() {
        for t in StyleTrack.allCases {
            tracks[t.rawValue].bankMSB = t.isDrums ? 120 : 121
            tracks[t.rawValue].bankLSB = 0
            tracks[t.rawValue].program = [33, 0, 0, 0, 25, 48, 4, 61][t.rawValue]
            tracks[t.rawValue].expression = 127
        }
    }
}

// MARK: - Import

public struct StyleImport {
    public var style: Style
    public var notes: [String]
}

public extension Style {
    static func read(_ data: Data, name: String) throws -> StyleImport {
        let f = try MIDIFile(data)
        let marks = f.events.compactMap { e -> (tick: Int, text: String)? in
            guard case let .meta(6, d) = e.kind else { return nil }
            return (e.tick, (String(bytes: d, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if marks.contains(where: { PartID(marker: $0.text) != nil }) { return try build(f, name, marks, .korg) }
        if marks.contains(where: { $0.text.hasPrefix("SFF") || yamahaParts[$0.text] != nil }) {
            return try build(f, name, marks, .yamaha(Casm(f.trailer)))
        }
        return try build(f, name, [], .plain)
    }

    private enum Source { case korg, plain, yamaha(Casm) }

    private static let yamahaParts: [String: PartID] = [
        "Main A": PartID(.variation, 1), "Main B": PartID(.variation, 2), "Main C": PartID(.variation, 3), "Main D": PartID(.variation, 4),
        "Intro A": PartID(.intro, 1), "Intro B": PartID(.intro, 2), "Intro C": PartID(.intro, 3),
        "Fill In AA": PartID(.fill, 1), "Fill In BB": PartID(.fill, 2), "Fill In CC": PartID(.fill, 3), "Fill In DD": PartID(.fill, 4),
        "Fill In BA": PartID(.breakdown, 1),
        "Ending A": PartID(.ending, 1), "Ending B": PartID(.ending, 2), "Ending C": PartID(.ending, 3),
    ]
    private static let yamahaExtras: Set<String> = ["Intro D", "Fill In AB", "Ending D"]

    private struct RawNote { var tick: Int, end: Int, ch: Int, key: Int, vel: Int }
    /// Which MIDI channels feed which tracks for one chord variation.
    private struct Layout {
        var part: PartID
        var feeds: [(channel: Int, track: Int, leads: Bool)]
        var sources: [Int: SourceChord] = [:]
        var chords: [String] = []
    }

    private static func build(_ f: MIDIFile, _ name: String, _ marks: [(tick: Int, text: String)], _ origin: Source) throws -> StyleImport {
        var style = Style(name: name), notes: [String] = []
        style.ppq = f.ppq
        var casm: Casm?, isPlain = false
        switch origin { case .yamaha(let c): casm = c; case .plain: isPlain = true; case .korg: break }
        let isYamaha = casm != nil

        let tempos = f.events.compactMap { e -> Double? in
            guard case let .meta(0x51, d) = e.kind, d.count == 3 else { return nil }
            let us = d.reduce(0) { $0 << 8 | Int($1) }
            return us > 0 ? 60_000_000 / Double(us) : nil
        }
        if tempos.isEmpty {
            style.tempoUnknown = true
        }
        if let t = tempos.first { style.bpm = clamp((t * 100).rounded() / 100, 30, 300) }
        if Set(tempos).count > 1 { notes.append("Only the first tempo, \(Int(style.bpm.rounded())) BPM, was kept. A style has one tempo.") }

        // Pair notes across the whole file first, so a note-off landing on the next marker is not lost.
        var raw: [RawNote] = [], open: [Int: NoteQueue] = [:]
        for e in f.events {
            guard case let .channel(st, a, b) = e.kind else { continue }
            let ch = Int(st & 15), id = ch << 8 | Int(a)
            if st & 0xF0 == 0x90, b > 0 {
                open[id, default: NoteQueue()].push(raw.count)
                raw.append(RawNote(tick: e.tick, end: -1, ch: ch, key: Int(a), vel: Int(b)))
            } else if st & 0xF0 == 0x80 || st & 0xF0 == 0x90, let i = open[id]?.pop() {
                raw[i].end = e.tick
            }
        }
        let fileEnd = max(f.endTick, raw.map { max($0.end, $0.tick + 1) }.max() ?? 0)
        for i in raw.indices where raw[i].end < 0 { raw[i].end = fileEnd }

        // Split the file into sections. Only markers that name a section end the one before.
        struct Section { var name: String, part: PartID?, from: Int, to: Int }
        var planNotes: [String: [String]] = [:]
        var sections: [Section] = [], otherText: [String] = [], unusable: [String] = []
        if isPlain { sections = [Section(name: "", part: PartID(.variation, 1), from: 0, to: fileEnd)] }
        for m in marks {
            let part = isYamaha ? yamahaParts[m.text] : PartID(marker: m.text)
            let isSection = part != nil || (isYamaha ? yamahaExtras.contains(m.text) : PartID.isSectionShaped(m.text))
            guard isSection else {
                if !isYamaha, !m.text.isEmpty { otherText.append(m.text) }
                continue
            }
            if part == nil { unusable.append(m.text) }
            if !sections.isEmpty { sections[sections.count - 1].to = min(sections[sections.count - 1].to, m.tick) }
            sections.append(Section(name: m.text, part: part, from: m.tick, to: fileEnd))
        }
        // Yamaha sets every sound once, before the first section.
        let setupEnd = isYamaha ? (sections.first?.from ?? 0) : 0

        // Sounds that were in force before each section starts, by channel.
        struct Setup { var msb: Int?, lsb: Int?, prog: Int?, expr: Int?, vol: Int? }
        func setup(_ ch: Int, before tick: Int) -> Setup {
            var s = Setup()
            for e in f.events {
                if e.tick >= tick { break }
                guard case let .channel(st, a, b) = e.kind, Int(st & 15) == ch else { continue }
                if st & 0xF0 == 0xC0 { s.prog = Int(a) }
                if st & 0xF0 == 0xB0 { if a == 0 { s.msb = Int(b) } else if a == 32 { s.lsb = Int(b) } else if a == 11 { s.expr = Int(b) } else if a == 7 { s.vol = Int(b) } }
            }
            return s
        }
        var ignored = Set<Int>(), noises = Set<String>(), guitars = Set<String>(), meterChange: [String] = [], long: [String] = []
        let megaVoice = isYamaha ? Set((0..<16).filter { setup($0, before: setupEnd + 1).msb == 8 }) : []

        for sec in sections {
            guard let first = sec.part else { continue }
            guard sec.to > sec.from else { continue }
            if style.parts[first] != nil { notes.append("\(first.title) appeared more than once; the first was kept."); continue }
            let inside = raw.filter { $0.tick >= sec.from && $0.tick < sec.to }
            let counts = Dictionary(grouping: inside, by: \.ch).mapValues(\.count)

            var layouts: [Layout]
            if let casm {
                let plan = casm.plan(for: sec.name, noteCounts: counts, limit: first.element.chordVariations)
                for n in plan.notes { planNotes[n, default: []].append(first.title) }
                layouts = plan.variations.enumerated().map { i, v in
                    Layout(part: PartID(first.element, first.number, i + 1), feeds: v.feeds, sources: v.sources, chords: v.chords)
                }
                for v in plan.variations { for g in v.guitar { guitars.insert(StyleTrack(rawValue: g)!.title) } }
            } else {
                layouts = [Layout(part: first, feeds: (8...15).map { ($0, $0 - 8, true) })]
            }
            let used = Set(layouts.flatMap { $0.feeds.map(\.channel) })
            if !isYamaha { ignored.formUnion(counts.keys.filter { !used.contains($0) }.map { $0 + 1 }) }

            var shape = ChordVariation()
            for e in f.events {
                guard case let .meta(0x58, d) = e.kind, d.count >= 2, d[0] > 0, d[1] <= 5 else { continue }
                if e.tick <= sec.from { shape.beats = Int(d[0]); shape.beatUnit = 1 << Int(d[1]) } else if e.tick < sec.to {
                    if (Int(d[0]), 1 << Int(d[1])) != (shape.beats, shape.beatUnit) { meterChange.append(first.title) }
                }
            }
            guard (f.ppq * 4 * shape.beats) % shape.beatUnit == 0 else {
                throw FormatError("The file's timing resolution is too coarse for a \(shape.beats)/\(shape.beatUnit) bar.")
            }
            let bar = shape.barTicks(f.ppq)
            shape.bars = max(1, (sec.to - sec.from + bar - 1) / bar)
            // A last note or an end marker a few ticks late must not add a silent bar.
            let over = sec.to - sec.from - (shape.bars - 1) * bar
            if shape.bars > 1, over <= f.ppq / 8, !inside.contains(where: { $0.tick - sec.from >= (shape.bars - 1) * bar }) { shape.bars -= 1 }
            guard shape.bars <= 999 else { throw FormatError("\(first.title) would be \(shape.bars) bars long. The file is damaged, or is not a style.") }
            if shape.bars > 32 { long.append(first.title) }

            for layout in layouts {
                var cv = shape
                cv.chords = layout.chords
                for feed in layout.feeds {
                    let t = feed.track, ch = feed.channel, drums = StyleTrack(rawValue: t)!.isDrums
                    for n in inside where n.ch == ch {
                        // On Mega Voice parts the top keys are strum and fret noises, not pitches.
                        if megaVoice.contains(ch), !drums, n.key >= 96 { noises.insert(StyleTrack(rawValue: t)!.title); continue }
                        cv.tracks[t].notes.append(StyleNote(tick: n.tick - sec.from, length: max(1, min(n.end, sec.to) - n.tick), key: n.key, velocity: n.vel))
                    }
                    guard feed.leads else { continue }
                    cv.tracks[t].source = drums ? nil : layout.sources[t]
                    // Yamaha sections stand alone, so one section's fade must not leak into the next.
                    let s = isPlain ? Setup() : setup(ch, before: isYamaha ? setupEnd : sec.from)
                    cv.tracks[t].bankMSB = s.msb; cv.tracks[t].bankLSB = s.lsb; cv.tracks[t].program = s.prog; cv.tracks[t].expression = s.expr; cv.tracks[t].volume = s.vol
                    // Sounds are often chosen a few ticks in. Anything before the first note is still the starting sound.
                    let firstNote = inside.first { $0.ch == ch }?.tick ?? sec.to
                    var pedal = false, bent = false
                    for e in f.events where e.tick >= sec.from && e.tick <= sec.to {
                        guard case let .channel(st, a, b) = e.kind, Int(st & 15) == ch, st & 0xF0 != 0x90, st & 0xF0 != 0x80 else { continue }
                        let kind = st & 0xF0, isBend = kind == 0xE0, isPedal = kind == 0xB0 && a == 64
                        if e.tick == sec.to {
                            // A release written exactly on the boundary belongs to the section that needs it.
                            if (isPedal && pedal && b < 64) || (isBend && bent && a == 0 && b == 64) {
                                cv.tracks[t].controls.append(MIDIEvent(max(0, cv.length(f.ppq) - 1), .channel(status: kind | UInt8(t + 8), d1: a, d2: b)))
                            }
                            continue
                        }
                        let tick = e.tick - sec.from, isStart = tick == 0
                        if isStart, (isPedal && b < 64) || (isBend && a == 0 && b == 64) { continue }
                        if isPedal { pedal = b >= 64 }
                        if isBend { bent = !(a == 0 && b == 64) }
                        if kind == 0xC0, isStart || e.tick <= firstNote { cv.tracks[t].program = Int(a); continue }
                        if kind == 0xB0, isStart && [0, 11, 32].contains(a) || (a == 0 || a == 32) && e.tick <= firstNote {
                            if a == 0 { cv.tracks[t].bankMSB = Int(b) } else if a == 32 { cv.tracks[t].bankLSB = Int(b) } else { cv.tracks[t].expression = Int(b) }
                            continue
                        }
                        if kind == 0xB0, a == 7 { if isStart || e.tick <= firstNote || cv.tracks[t].volume == nil { cv.tracks[t].volume = Int(b) }; continue }
                        // Yamaha bank numbers mean nothing on a Korg.
                        if isYamaha, (kind == 0xB0 && (a == 0 || a == 32)) || (kind == 0xC0 && drums) { continue }
                        cv.tracks[t].controls.append(MIDIEvent(tick, .channel(status: kind | UInt8(t + 8), d1: a, d2: b)))
                    }
                    if isYamaha {
                        cv.tracks[t].bankMSB = drums ? 120 : 121
                        cv.tracks[t].bankLSB = 0
                        cv.tracks[t].program = drums ? 0 : cv.tracks[t].program ?? 0
                        cv.tracks[t].expression = cv.tracks[t].expression ?? 127
                    }
                }
                for t in cv.tracks.indices { cv.tracks[t].notes.sort { ($0.tick, $0.key) < ($1.tick, $1.key) } }
                style.parts[layout.part] = cv
            }
        }
        guard !style.parts.isEmpty else { throw FormatError("No style sections with any length were found.") }

        func list(_ x: some Sequence<String>) -> String { var seen = Set<String>(); return x.filter { seen.insert($0).inserted }.joined(separator: ", ") }
        if isPlain { notes.insert(oneSectionNote, at: 0) }
        // One line per problem, however many sections share it.
        for (n, parts) in planNotes.sorted(by: { ($0.value[0], $0.key) < ($1.value[0], $1.key) }) { notes.append("\(parts.joined(separator: ", ")): \(n)") }
        if !unusable.isEmpty { notes.append("Left out, because Korg styles have no such section: \(list(unusable)).") }
        // Music that belongs to no section would otherwise go without a word.
        if let from = sections.first?.from, case let n = raw.filter({ $0.tick < from }).count, n > 0 {
            notes.append("\(n.formatted()) note\(n == 1 ? "" : "s") before the first section marker \(n == 1 ? "was" : "were") left out." + (isYamaha ? "" : " To keep \(n == 1 ? "it, give it a section marker of its own" : "them, give them a section marker of their own"), such as i1cv1 for Intro 1."))
        }
        if !otherText.isEmpty { notes.append("Ignored other markers: \(list(otherText)).") }
        if !ignored.isEmpty { notes.append("Ignored MIDI channels \(ignored.sorted().map(String.init).joined(separator: ", ")): styles use channels 9–16 only.") }
        if !meterChange.isEmpty { notes.append("The time signature changes inside \(list(meterChange)). Only the first was kept, so bar lines may be off.") }
        if !long.isEmpty { notes.append("\(list(long)) is longer than 32 bars, the most a Pa5X accepts. Reduce the bar count before exporting.") }
        if isYamaha {
            notes.append("Yamaha sounds were replaced by the nearest General MIDI ones. Choose Korg sounds for each track.")
            if casm!.sections.isEmpty { notes.append("The style has no channel table (CASM), so the standard Yamaha channel order was used.") }
            if !noises.isEmpty { notes.append("Removed Mega Voice string noises from \(list(noises.sorted())). Check the velocities there: Mega Voices use them to pick playing techniques.") }
            if !guitars.isEmpty { notes.append("\(list(guitars.sorted())) uses Yamaha's guitar mode, where notes stand for strings. Expect wrong notes; re-record or mute it.") }
        }
        return StyleImport(style: style, notes: notes)
    }
}

/// Yamaha's CASM section: which source channel feeds which style part, for which chords.
/// Layout from the public CASM description at jososoft.dk, cross-checked with the MIT-licensed JZZ-midi-STY.
struct Casm {
    struct Record {
        var source = 0, dest = 0, name = "", chords: UInt64 = 0, root = 0, type = 0, ntr = 0, ntt = 0
    }
    struct Section { var names: [String]; var records: [Record] }
    struct Variation {
        var feeds: [(channel: Int, track: Int, leads: Bool)] = []
        var sources: [Int: SourceChord] = [:]
        var chords: [String] = []
        var guitar: [Int] = []
    }
    var sections: [Section] = []

    static let chordNames = ["Maj", "Maj6", "Maj7", "Maj7#11", "add9", "Maj7(9)", "6(9)", "aug", "m", "m6", "m7", "m7b5", "m(9)", "m7(9)",
                             "m7(11)", "mM7", "mM7(9)", "dim", "dim7", "7", "7sus4", "7b5", "7(9)", "7#11", "7(13)", "7(b9)", "7(b13)", "7(#9)",
                             "Maj7aug", "7aug", "1+8", "1+5", "sus4", "1+2+5"]
    /// Yamaha part channel (zero-based) to Korg track: 8 sub rhythm, 9 rhythm, 10 bass, 11-12 chords, 13 pad, 14-15 phrases.
    static let korgTrack = [8: 2, 9: 1, 10: 0, 11: 3, 12: 4, 13: 5, 14: 6, 15: 7]

    init(_ bytes: [UInt8]) {
        var r = ByteReader(bytes)
        while r.remaining >= 8, let id = try? r.tag(), let n = try? r.be32(), let body = try? r.take(min(n, r.remaining)) {
            guard id == "CASM" else { continue }
            var c = ByteReader(Array(body))
            while c.remaining >= 8, let tag = try? c.tag(), let m = try? c.be32(), let seg = try? c.take(min(m, c.remaining)) {
                guard tag == "CSEG" else { continue }
                var s = ByteReader(Array(seg)), out = Section(names: [], records: []), refined: [Int: Int] = [:]
                while s.remaining >= 8, let k = try? s.tag(), let l = try? s.be32(), let d = try? Array(s.take(min(l, s.remaining))) {
                    if k == "Sdec" {
                        out.names = (String(bytes: d, encoding: .isoLatin1) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    } else if k == "Cntt", d.count >= 2 { refined[Int(d[0])] = Int(d[1] & 0x7F) } else if k == "Ctab" || k == "Ctb2", d.count >= 20 {
                        var x = Record()
                        x.source = Int(d[0]); x.dest = Int(d[9])
                        x.name = (String(bytes: d[1..<9], encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces)
                        x.chords = d[13..<18].reduce(0) { $0 << 8 | UInt64($1) }
                        x.root = Int(d[18]) % 12; x.type = Int(d[19])
                        // Ctb2 describes three key zones; the middle one carries the music.
                        let at = k == "Ctab" ? 20 : 28
                        if d.count > at + 1 { x.ntr = Int(d[at]); x.ntt = Int(d[at + 1] & 0x7F) }
                        out.records.append(x)
                    }
                }
                for i in out.records.indices { if let v = refined[out.records[i].source] { out.records[i].ntt = v } }
                sections.append(out)
            }
        }
    }

    /// Groups chords by the set of channels that play for them. Each group becomes one Korg chord variation.
    func plan(for section: String, noteCounts: [Int: Int], limit: Int) -> (variations: [Variation], notes: [String]) {
        let all = sections.filter { $0.names.contains(section) }.flatMap(\.records).filter { Self.korgTrack[$0.dest] != nil }
        guard !all.isEmpty else {
            return ([Variation(feeds: Self.korgTrack.sorted { $0.key < $1.key }.map { ($0.key, $0.value, true) })], [])
        }
        // Silent channels should not create extra chord variations.
        let live = all.filter { noteCounts[$0.source, default: 0] > 0 }
        var groups: [(records: [Int], chords: [Int])] = []
        for chord in 0..<34 {
            let on = live.indices.filter { live[$0].chords >> UInt64(chord) & 1 == 1 }
            guard !on.isEmpty else { continue }
            if let g = groups.firstIndex(where: { $0.records == on }) { groups[g].chords.append(chord) } else { groups.append((on, [chord])) }
        }
        guard !groups.isEmpty else { return ([Variation()], live.isEmpty ? [] : ["no part of this section plays on ordinary chords."]) }
        func rank(_ g: (records: [Int], chords: [Int])) -> Int {
            for (n, c) in [0, 8, 10, 19, 2].enumerated() where g.chords.contains(c) { return n }
            return 100 - g.chords.count
        }
        groups.sort { rank($0) < rank($1) }
        var notes: [String] = []
        if groups.count > limit {
            let extra = groups[limit...].flatMap(\.chords).map { Self.chordNames[$0] }
            notes.append("separate patterns for \(extra.prefix(5).joined(separator: ", "))\(extra.count > 5 ? " and \(extra.count - 5) more chord types" : "") were left out, because Korg allows \(limit) chord variations here.")
            groups = Array(groups[..<limit])
        }
        var lost: [String] = []
        let out = groups.map { g -> Variation in
            var v = Variation(chords: groups.count > 1 ? g.chords.map { Self.chordNames[$0] } : [])
            let byTrack = Dictionary(grouping: g.records.map { live[$0] }, by: { Self.korgTrack[$0.dest]! })
            var free = [3, 4, 5, 6, 7].filter { byTrack[$0] == nil }
            for (track, recs) in byTrack.sorted(by: { $0.key < $1.key }) {
                var seen = Set<Int>()
                let ranked = recs.filter { seen.insert($0.source).inserted }.sorted { noteCounts[$0.source, default: 0] > noteCounts[$1.source, default: 0] }
                let main = ranked[0]
                func put(_ r: Record, _ t: Int, _ leads: Bool) {
                    v.feeds.append((r.source, t, leads))
                    if leads { v.sources[t] = SourceChord(root: r.root, type: r.type < 34 ? Self.chordNames[r.type] : "Maj7") }
                    if r.ntr == 2, t > 2 { v.guitar.append(t) }
                }
                put(main, track, true)
                for r in ranked.dropFirst() {
                    if track == 1 || track == 2 || (r.root, r.type, r.ntr, r.ntt) == (main.root, main.type, main.ntr, main.ntt) {
                        put(r, track, false)
                    } else if track != 0, let f = free.popLast() { put(r, f, true) } else { lost.append(r.name) }
                }
            }
            return v
        }
        if !lost.isEmpty { notes.append("no free track for the extra layer \(Set(lost).sorted().joined(separator: ", ")).") }
        return (out, notes)
    }
}

// MARK: - Export

public extension Style {
    /// Format 0 MIDI file separated by markers, as Korg's whole-style import expects. Empty sections are left out,
    /// so importing into an existing style does not overwrite good sections with silence.
    /// Pass `only` for a single chord variation without a marker, and `model` to drop controllers it would ignore.
    /// With `volumes`, a single chord variation starts with the mixer volume of each track that plays (100 where none is set,
    /// as in the preview). A whole style never holds volumes, because the keyboard drops them.
    func midi(only: PartID? = nil, muted: Set<Int> = [], for model: KeyboardModel? = nil, volumes: Bool = false) -> MIDIFile {
        let volumes = volumes && only != nil
        var out: [(tick: Int, order: Int, kind: MIDIEvent.Kind)] = []
        var base = 0
        func meta(_ tick: Int, _ order: Int, _ type: UInt8, _ d: [UInt8]) { out.append((tick, order, .meta(type: type, data: d))) }
        let us = Int((60_000_000 / clamp(bpm, 20, 400)).rounded())
        meta(0, 3, 0x51, [UInt8(us >> 16 & 255), UInt8(us >> 8 & 255), UInt8(us & 255)])

        for id in only.map({ [$0] }) ?? exportedParts {
            guard var cv = parts[id] else { continue }
            cv.clip(ppq)
            // Note-offs of the previous part share this tick and must come first (order 0).
            if only == nil { meta(base, 1, 6, Array(id.marker.utf8)) }
            meta(base, 2, 0x58, [UInt8(clamp(cv.beats, 1, 255)), UInt8(cv.beatUnit.trailingZeroBitCount), 24, 8])
            for t in StyleTrack.allCases where !muted.contains(t.rawValue) {
                let d = cv.tracks[t.rawValue], ch = UInt8(t.channel)
                func add(_ tick: Int, _ order: Int, _ s: UInt8, _ a: Int, _ b: Int) {
                    out.append((base + tick, order, .channel(status: s | ch, d1: UInt8(clamp(a, 0, 127)), d2: UInt8(clamp(b, 0, 127)))))
                }
                if let v = d.bankMSB { add(0, 4, 0xB0, 0, v) }
                if let v = d.bankLSB { add(0, 5, 0xB0, 32, v) }
                if let v = d.program { add(0, 6, 0xC0, v, 0) }
                if volumes, !d.notes.isEmpty { add(0, 7, 0xB0, 7, d.volume ?? 100) }
                if let v = d.expression { add(0, 7, 0xB0, 11, v) }
                for e in d.controls where model.map({ e.isKept(by: $0) }) ?? true {
                    if volumes, case let .channel(st, 7, _) = e.kind, st & 0xF0 == 0xB0 { continue }
                    out.append((base + e.tick, 8, e.kind))
                }
                for n in Self.separated(d.notes) {
                    add(n.tick, 9, 0x90, n.key, max(1, n.velocity))
                    add(n.tick + max(1, n.length), 0, 0x80, n.key, 0)
                }
            }
            base += cv.length(ppq)
        }
        var f = MIDIFile()
        f.ppq = ppq
        f.endTick = base
        f.events = out.enumerated()
            .sorted { ($0.element.tick, $0.element.order, $0.offset) < ($1.element.tick, $1.element.order, $1.offset) }
            .map { MIDIEvent($0.element.tick, $0.element.kind) }
        return f
    }

    /// One chord variation as a file for a keyboard. Importing it replaces all eight tracks there, so a file that would only
    /// bring silence is refused.
    func midi(only part: PartID, for model: KeyboardModel, volumes: Bool = false) throws -> MIDIFile {
        let name = part.title + (part.cv > 1 ? ", chord variation \(part.cv)," : "")
        guard let cv = parts[part], !cv.isEmpty else { throw FormatError("\(name) has no notes, so there is nothing to export.") }
        guard heard(cv) else { throw FormatError("All notes of \(name) lie after its last bar, so the file would be silent. Add bars to the section, then export again.") }
        return midi(only: Optional(part), for: Optional(model), volumes: volumes)
    }

    var exportedParts: [PartID] { parts.keys.sorted().filter { heard(parts[$0]!) } }
    /// Anything written at all, heard or not. Ask this, not `exportedParts`, before replacing a style.
    var hasNotes: Bool { parts.values.contains { !$0.isEmpty } }
    /// Notes past the last bar are kept while editing, but a section with nothing else would export as silence.
    private func heard(_ cv: ChordVariation) -> Bool { let end = cv.length(ppq); return cv.tracks.contains { $0.notes.contains { $0.tick < end } } }

    /// The notes as a MIDI file can hold them. It cannot tell two sounding notes of one key apart, so each ends where a later one
    /// begins. Notes that begin together all stay, because Korg's own styles are full of them and play them all. The shortest
    /// comes first: whoever reads the file ends the note that began first, and so finds every length again.
    internal static func separated(_ notes: [StyleNote]) -> [StyleNote] {
        var out = notes.sorted { ($0.tick, $0.length) < ($1.tick, $1.length) }, last: [Int: [Int]] = [:]
        for i in out.indices {
            let k = out[i].key, before = last[k] ?? []
            if let j = before.first, out[j].tick == out[i].tick { last[k]!.append(i); continue }
            for j in before { out[j].length = min(out[j].length, out[i].tick - out[j].tick) }
            last[k] = [i]
        }
        return out
    }

    /// One note at a time on each key. Of notes that begin together, one stays.
    private static func withoutOverlaps(_ notes: [StyleNote]) -> [StyleNote] {
        var out: [StyleNote] = [], last: [Int: Int] = [:]
        for n in notes.sorted(by: { ($0.tick, -$0.length) < ($1.tick, -$1.length) }) {
            if let i = last[n.key] {
                // Doubled hits are louder together, so the one that stays takes the higher velocity.
                if out[i].tick == n.tick { out[i].velocity = max(out[i].velocity, n.velocity); out[i].isNoise = out[i].isNoise && n.isNoise; continue }
                out[i].length = min(out[i].length, n.tick - out[i].tick)
            }
            last[n.key] = out.count
            out.append(n)
        }
        return out
    }

    /// How far these notes can move together. Stopping the whole group at an edge keeps its rhythm and its chords.
    /// Notes past the end are hidden and stay where they are.
    static func move(_ notes: [StyleNote], ticks: Int, keys: Int, within length: Int) -> (ticks: Int, keys: Int) {
        let notes = notes.filter { $0.tick < length }
        guard let first = notes.map(\.tick).min(), let last = notes.map(\.tick).max(), let low = notes.map(\.key).min(), let high = notes.map(\.key).max() else { return (0, 0) }
        return (clamp(ticks, -first, length - 1 - last), clamp(keys, -low, 127 - high))
    }

    /// The same notes with overlaps on one key removed.
    static func tidied(_ notes: [StyleNote]) -> [StyleNote] { withoutOverlaps(notes) }

    /// Everything the chosen keyboard will treat differently from what is on screen.
    func exportNotes(for model: KeyboardModel) -> [String] {
        guard model.isPa else { return ["\(model.rawValue) has no arranger styles. Choose a Pa model."] }
        let used = exportedParts
        guard !used.isEmpty else { return ["Every section is empty, so there is nothing to export."] }
        var out: [String] = []
        if !name.allSatisfy(\.isASCII) { out.append("“\(name)” has letters outside plain English. Nobody has tried how the keyboard shows them in a file name. To be sure, rename the style in plain letters.") }
        let long = used.filter { parts[$0]!.bars > 32 }
        if !long.isEmpty { out.append("Longer than the 32 bars allowed: \(PartID.list(long)).") }
        var dropped = Set<String>()
        for p in used { for t in parts[p]!.tracks { for e in t.controls where !e.isKept(by: model) { dropped.insert(e.label) } } }
        if !dropped.isEmpty { out.append("Left out, because the \(model.rawValue) ignores them in styles: \(dropped.sorted().joined(separator: ", ")).") }
        if model == .pa5x {
            if Set(used.map { "\(parts[$0]!.beats)/\(parts[$0]!.beatUnit)" }).count > 1 {
                out.append("Sections have different time signatures. The Pa5X uses the first one for the whole style.")
            }
            if used.contains(where: { parts[$0]!.tracks.contains { !$0.isGuitar && $0.notes.contains { $0.key < 12 } } }) {
                out.append("Some notes lie below C0. The Pa5X may read them as chord changes instead of music.")
            }
        } else if used.contains(where: { ($0.element == .intro || $0.element == .ending || $0.element == .fill) && $0.number > 2 || $0.element == .breakdown }) {
            out.append("Korg's manual is unclear on whether this model imports Intro 3, Fill 3–4, Break and Ending 3 from one file. If any are missing, use File > Export This Chord Variation and import them one at a time.")
        }
        let cut = parts.keys.sorted().filter { p in let end = parts[p]!.length(ppq); return parts[p]!.tracks.contains { $0.notes.contains { $0.tick >= end } } }
        if !cut.isEmpty { out.append("Notes past the last bar are left out of \(PartID.list(cut)). Add bars there to keep them.") }
        if let g = guitarNote(used) { out.append(g) }
        out += ownSoundNotes()
        let silent = used.flatMap { p in StyleTrack.allCases.filter { !parts[p]!.tracks[$0.rawValue].notes.isEmpty && parts[p]!.tracks[$0.rawValue].program == nil && parts[p]!.tracks[$0.rawValue].own == nil }.map(\.title) }
        if !silent.isEmpty { out.append("No sound is chosen for \(Set(silent).sorted().joined(separator: ", ")) in at least one section.") }
        return out
    }

    /// What becomes of strumming commands in a MIDI file, if these parts have any.
    func guitarNote(_ ids: [PartID]) -> String? {
        let t = tracks(of: ids, where: \.isGuitar).map(\.title)
        return t.isEmpty ? nil : "\(t.joined(separator: ", ")): Set the Track Type to Guitar on the keyboard, or the Guitar Mode commands play as low, wrong notes. They are exported as the notes that record them. Nobody has tried this import on a keyboard yet."
    }
    /// The tracks that play in these parts and pass the test.
    func tracks(of ids: some Sequence<PartID>, where test: (TrackData) -> Bool) -> [StyleTrack] {
        let cvs = ids.compactMap { parts[$0] }
        return StyleTrack.allCases.filter { t in cvs.contains { !$0.tracks[t.rawValue].notes.isEmpty && test($0.tracks[t.rawValue]) } }
    }
    /// Notes that begin together on one key, beyond the first.
    var doubledNotes: Int {
        parts.values.reduce(0) { n, cv in n + cv.tracks.reduce(0) { $0 + $1.notes.count - Set($1.notes.map { $0.tick << 7 | $0.key }).count } }
    }

    /// For a file without markers. `KeyboardModel.openingNotes` adds how to export the whole style from the chosen keyboard.
    static let oneSectionNote = "No style markers were found, so the whole file was placed in Variation 1. If it came from a Korg, it holds one section, not the whole style. Use Copy This To to move it to the section it belongs to, or export the whole style from the keyboard."

    /// The steps for this style on this keyboard, with only the settings it really needs.
    func importSteps(for model: KeyboardModel) -> [String] {
        let ids = exportedParts, used = ids.map { parts[$0]! }
        // A section with one chord variation needs no table, unless the style says which chords it is for.
        let several = Set(ids.filter { $0.cv > 1 }.map { PartID($0.element, $0.number) })
        let choosing = ids.filter { several.contains(PartID($0.element, $0.number)) || !parts[$0]!.chords.isEmpty }
        return model.styleSteps(setChords: used.contains { $0.tracks.contains { $0.source != nil && !$0.notes.isEmpty } }, chordTable: !choosing.isEmpty, chordsKnown: choosing.allSatisfy { !parts[$0]!.chords.isEmpty }, volumes: used.contains { $0.tracks.contains { $0.volume != nil && !$0.notes.isEmpty } },
                                trackTypes: !tracks(of: ids) { $0.trackType != nil }.isEmpty)
    }

    /// What a MIDI file cannot carry, written out to follow at the keyboard.
    func sheet(for model: KeyboardModel) -> String {
        var s = ["\(name): keyboard notes for \(model.rawValue)", "Written by Arranger Bench", "", "IMPORT"]
        s += importSteps(for: model).enumerated().map { "\($0 + 1). \($1)" }
        s += ["", "SET BY HAND", tempoUnknown == true ? "Tempo: the file named none. Keep the original style's tempo." : "Tempo: \(bpm.formatted(.number.precision(.fractionLength(0...2)))) BPM"]
        for id in exportedParts {
            let cv = parts[id]!
            s += ["", "\(id.title.uppercased()), CHORD VARIATION \(id.cv)  (\(cv.bars) bar\(cv.bars == 1 ? "" : "s"), \(cv.beats)/\(cv.beatUnit), marker \(id.marker))"]
            if !cv.chords.isEmpty { s.append("  Use for chords: \(cv.chords.joined(separator: ", "))") }
            for t in StyleTrack.allCases {
                let d = cv.tracks[t.rawValue]
                guard !d.notes.isEmpty else { continue }
                var line = "  " + t.title.padding(toLength: 7, withPad: " ", startingAt: 0)
                line += d.program.map { "sound \(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\($0)" } ?? "no sound chosen"
                let sound = soundLabel(t, d, on: model)
                if let o = d.own { line += " until you type another number, in place of your own sound “\(o.name)”" } else if sound.origin != .none { line += " (\(sound.title)\(sound.origin == .general ? ", General MIDI" : ""))" }
                if let v = d.volume { line += ", volume \(v)" }
                if let k = d.source { line += ", Key/Chord \(k.name)" }
                if let k = d.trackType { line += ", Track Type \(k)" }
                if let n = d.nttName { line += ", NTT \(n)" }
                if let r = d.keyRange { line += ", key range \(r)" }
                s.append(line)
            }
        }
        let list = checks
        if !list.isEmpty { s += ["", "CHECKLIST"] + list.map { c in "- \(c.title). \(c.advice)" + c.lines(of: c.kind.isInTheTrackList ? [] : c.places).map { "\n    " + $0 }.joined() } }
        if doubledNotes > 0 { s += ["", "Some keys are hit twice at the same moment, and all hits are in the file. To thin them out, use Delete > Duplicate Notes in the keyboard's style editor."] }
        if let fileNotes, !fileNotes.isEmpty { s += ["", "FROM THE ORIGINAL FILE"] + fileNotes.map { "- " + $0 } }
        s += ["", "Any other section already in the style on the keyboard stays as it is. Delete it there if you do not want it."]
        let left = exportNotes(for: model)
        if !left.isEmpty { s += ["", "CHECK"] + left.map { "- " + $0 } }
        return s.joined(separator: "\n") + "\n"
    }
}

extension MIDIEvent {
    func isKept(by m: KeyboardModel) -> Bool {
        guard case let .channel(st, a, _) = kind else { return false }
        switch st & 0xF0 {
        case 0xB0: return m.styleControllers.contains(Int(a))
        case 0xE0, 0xD0: return true
        default: return false
        }
    }
    var label: String {
        guard case let .channel(st, a, _) = kind else { return "text" }
        return st & 0xF0 == 0xB0 ? "CC \(a)" : st & 0xF0 == 0xC0 ? "sound changes inside a section" : "key pressure"
    }
}

// MARK: - Listening on a chord

public extension Style {
    static let previewChords = ["As written", "Maj", "m", "7", "m7", "Maj7", "dim", "sus4"]

    /// Roughly how a track sounds on another chord. The keyboard's own chord tables will voice it differently.
    static func follow(_ key: Int, from source: SourceChord?, root: Int, type: String) -> Int {
        let from = source ?? SourceChord(root: 0, type: "Maj7")
        let shift = ((root - from.root + 17) % 12) - 5     // nearest direction: down 5 to up 6
        let minorBefore = from.type.hasPrefix("m") || from.type.hasPrefix("dim")
        let minorAfter = type.hasPrefix("m") || type == "dim"
        var k = key + shift
        // First bring altered chords back to a plain major or minor chord, then shape that to the new one.
        let degree = ((k - root) % 12 + 12) % 12, minorTarget = type.hasPrefix("m") || type == "dim"
        if degree == 6, ["dim", "dim7", "m7b5"].contains(from.type), type != "dim" { k += 1 } else if degree == 8, from.type.hasSuffix("aug") { k -= 1 } else if degree == 5, from.type.hasSuffix("sus4"), type != "sus4" { return clamp(k - (minorTarget ? 2 : 1), 0, 127) }
        switch ((k - root) % 12 + 12) % 12 {
        case 3 where minorBefore && !minorAfter: k += type == "sus4" ? 2 : 1
        case 4 where !minorBefore && minorAfter: k -= 1
        case 4 where type == "sus4": k += 1
        case 7 where type == "dim": k -= 1
        case 10 where type == "Maj" || type == "Maj7": k += 1
        case 11 where type == "sus4": k -= 1
        case 11 where type == "7" || type == "m7" || type == "m": k -= 1
        case 11 where type == "dim": k -= 2
        default: break
        }
        return clamp(k, 0, 127)
    }

    func following(root: Int, type: String, part: PartID) -> Style {
        var s = self
        guard type != Self.previewChords[0], s.parts[part] != nil else { return s }
        for t in StyleTrack.allCases where !t.isDrums {
            let src = s.parts[part]!.tracks[t.rawValue].source
            // A noise or a guitar command is picked by its key, so moving it would pick another one.
            let track = s.parts[part]!.tracks[t.rawValue]
            if track.isDrumPattern || track.own?.isKit == true { continue }
            for i in track.notes.indices where track.isHeard(track.notes[i]) {
                s.parts[part]!.tracks[t.rawValue].notes[i].key = Self.follow(s.parts[part]!.tracks[t.rawValue].notes[i].key, from: src, root: root, type: type)
            }
        }
        return s
    }
}
