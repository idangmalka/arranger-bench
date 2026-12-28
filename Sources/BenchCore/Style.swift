import Foundation

public enum StyleTrack: Int, CaseIterable, Identifiable, Sendable {
    case bass, drum, perc, acc1, acc2, acc3, acc4, acc5
    public var id: Int { rawValue }
    /// Zero-based MIDI channel: Bass is channel 9, Drum 10, up to Accompaniment 5 on 16.
    public var channel: Int { rawValue + 8 }
    public var isDrums: Bool { self == .drum || self == .perc }
    public var title: String { ["Bass", "Drum", "Perc", "Acc 1", "Acc 2", "Acc 3", "Acc 4", "Acc 5"][rawValue] }
}

public struct PartID: Hashable, Comparable, Sendable {
    public enum Element: String, CaseIterable, Sendable {
        case variation = "v", intro = "i", fill = "f", ending = "e"
        public var title: String { ["v": "Variation", "i": "Intro", "f": "Fill", "e": "Ending"][rawValue]! }
        public var count: Int { self == .variation ? 4 : 2 }
        public var chordVariations: Int { self == .variation ? 6 : 2 }
        var order: Int { Self.allCases.firstIndex(of: self)! }
    }
    public var element: Element
    public var number: Int
    public var cv: Int
    public init(_ element: Element, _ number: Int, _ cv: Int = 1) { self.element = element; self.number = number; self.cv = cv }

    /// Parses Korg's marker naming, such as `v1cv3`. Capitals are accepted here, but never written.
    public init?(marker: String) {
        let c = Array(marker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        guard c.count == 5, c[2] == "c", c[3] == "v", let e = Element(rawValue: String(c[0])),
              let n = c[1].wholeNumberValue, let v = c[4].wholeNumberValue,
              (1...e.count).contains(n), (1...e.chordVariations).contains(v) else { return nil }
        self.init(e, n, v)
    }
    public var marker: String { "\(element.rawValue)\(number)cv\(cv)" }
    public var title: String { "\(element.title) \(number)" }
    public static func < (a: Self, b: Self) -> Bool { (a.element.order, a.number, a.cv) < (b.element.order, b.number, b.cv) }
}

public struct StyleNote: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var tick: Int, length: Int, key: Int, velocity: Int
    public init(tick: Int, length: Int, key: Int, velocity: Int) {
        self.tick = tick; self.length = length; self.key = key; self.velocity = velocity
    }
}

public struct TrackData: Equatable, Sendable {
    public var bankMSB: Int?
    public var bankLSB: Int?
    public var program: Int?
    public var expression: Int?
    public var notes: [StyleNote] = []
    /// Pitch bend, modulation and other controllers, carried through untouched.
    public var controls: [MIDIEvent] = []
    public init() {}
}

public struct ChordVariation: Equatable, Sendable {
    public var bars: Int
    public var beats: Int
    public var beatUnit: Int
    public var tracks: [TrackData]
    public init(bars: Int = 1, beats: Int = 4, beatUnit: Int = 4) {
        self.bars = bars; self.beats = beats; self.beatUnit = beatUnit
        tracks = StyleTrack.allCases.map { _ in TrackData() }
    }
    public func barTicks(_ ppq: Int) -> Int { ppq * 4 * beats / beatUnit }
    public func length(_ ppq: Int) -> Int { bars * barTicks(ppq) }

    /// Drops or shortens anything past the last bar.
    public mutating func clip(_ ppq: Int) {
        let end = length(ppq)
        for t in tracks.indices {
            tracks[t].notes.removeAll { $0.tick >= end }
            for n in tracks[t].notes.indices { tracks[t].notes[n].length = min(tracks[t].notes[n].length, end - tracks[t].notes[n].tick) }
            tracks[t].controls.removeAll { $0.tick >= end }
        }
    }
}

public struct Style: Equatable, Sendable {
    public var name: String
    public var ppq = 480
    public var bpm = 120.0
    public var parts: [PartID: ChordVariation] = [:]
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
    mutating func setDefaultSounds() {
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
        let marks = f.events.compactMap { e -> (Int, String)? in
            guard case let .meta(6, d) = e.kind else { return nil }
            return (e.tick, (String(bytes: d, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if marks.contains(where: { PartID(marker: $0.1) != nil }) {
            return build(f, name, marks.map { ($0.0, $0.1, PartID(marker: $0.1)) }, yamaha: nil)
        }
        if marks.contains(where: { $0.1.hasPrefix("SFF") || yamahaParts[$0.1] != nil }) {
            return build(f, name, marks.map { ($0.0, $0.1, yamahaParts[$0.1]) }, yamaha: Casm(f.trailer))
        }
        var r = build(f, name, [(0, "", PartID(.variation, 1))], yamaha: nil)
        r.notes.insert("No style markers were found, so the whole file was placed in Variation 1.", at: 0)
        return r
    }

    private static let yamahaParts: [String: PartID] = [
        "Main A": PartID(.variation, 1), "Main B": PartID(.variation, 2),
        "Main C": PartID(.variation, 3), "Main D": PartID(.variation, 4),
        "Intro A": PartID(.intro, 1), "Intro B": PartID(.intro, 2),
        "Fill In AA": PartID(.fill, 1), "Fill In BB": PartID(.fill, 2),
        "Ending A": PartID(.ending, 1), "Ending B": PartID(.ending, 2),
    ]
    /// Yamaha has more fills, intros and endings than Korg's import accepts; these have no destination.
    private static let yamahaExtras: Set<String> = [
        "Intro C", "Intro D", "Fill In CC", "Fill In DD", "Fill In AB", "Fill In BA", "Ending C", "Ending D",
    ]

    private static func build(_ f: MIDIFile, _ name: String, _ marks: [(tick: Int, text: String, part: PartID?)],
                              yamaha: Casm?) -> StyleImport {
        var style = Style(name: name), notes: [String] = []
        style.ppq = f.ppq
        if case let .meta(_, d)? = f.events.first(where: { if case .meta(0x51, _) = $0.kind { return true }; return false })?.kind, d.count == 3 {
            let us = d.reduce(0) { $0 << 8 | Int($1) }
            if us > 0 { style.bpm = (60_000_000 / Double(us) * 100).rounded() / 100 }
        }

        // Pair notes across the whole file first, so a note-off landing on the next marker is not lost.
        struct Raw { var tick: Int, end: Int, ch: Int, key: Int, vel: Int }
        var raw: [Raw] = [], open: [Int: [Int]] = [:]
        for e in f.events {
            guard case let .channel(st, a, b) = e.kind else { continue }
            let ch = Int(st & 15), id = ch << 8 | Int(a)
            if st & 0xF0 == 0x90, b > 0 {
                open[id, default: []].append(raw.count)
                raw.append(Raw(tick: e.tick, end: -1, ch: ch, key: Int(a), vel: Int(b)))
            } else if st & 0xF0 == 0x80 || st & 0xF0 == 0x90, var q = open[id], !q.isEmpty {
                raw[q.removeFirst()].end = e.tick; open[id] = q
            }
        }
        let fileEnd = max(f.endTick, raw.map { max($0.end, $0.tick + 1) }.max() ?? 0)
        for i in raw.indices where raw[i].end < 0 { raw[i].end = fileEnd }

        var skipped: [String] = [], ignored = Set<Int>()
        for (i, m) in marks.enumerated() {
            guard let part = m.part else {
                if yamaha != nil, yamahaExtras.contains(m.text) { skipped.append(m.text) }
                continue
            }
            if style.parts[part] != nil { notes.append("\(part.marker) appeared more than once; the first was kept."); continue }
            let from = m.tick, to = marks[(i + 1)...].first { $0.tick > m.tick }?.tick ?? fileEnd
            guard to > from else { continue }

            var cv = ChordVariation()
            if let sig = f.events.last(where: { e in
                if case .meta(0x58, let d) = e.kind { return d.count >= 2 && e.tick <= from }; return false
            }), case let .meta(_, d) = sig.kind, d[0] > 0, d[1] <= 5 {
                cv.beats = Int(d[0]); cv.beatUnit = 1 << Int(d[1])
            }
            let bar = max(1, cv.barTicks(f.ppq))
            cv.bars = max(1, (to - from + bar - 1) / bar)

            let route = yamaha?.routes(for: m.text)
            func target(_ ch: Int) -> Int? {
                if yamaha == nil { return (8...15).contains(ch) ? ch - 8 : nil }
                return route?[ch]
            }
            for n in raw where n.tick >= from && n.tick < to {
                guard let t = target(n.ch) else { ignored.insert(n.ch + 1); continue }
                cv.tracks[t].notes.append(StyleNote(tick: n.tick - from, length: max(1, min(n.end, to) - n.tick), key: n.key, velocity: n.vel))
            }
            for e in f.events where e.tick < to {
                guard case let .channel(st, a, b) = e.kind, st & 0xF0 != 0x90, st & 0xF0 != 0x80, let t = target(Int(st & 15)) else { continue }
                let first = e.tick == from
                // Yamaha sets its sounds once, before the first section; Korg repeats them in every one.
                let setup = first || (yamaha != nil && e.tick < from)
                if st & 0xF0 == 0xC0 {
                    if setup { cv.tracks[t].program = Int(a) } else if e.tick > from { cv.tracks[t].controls.append(shift(e, from, t)) }
                } else if st & 0xF0 == 0xB0, [0, 11, 32].contains(a) {
                    if setup {
                        if a == 0 { cv.tracks[t].bankMSB = Int(b) } else if a == 32 { cv.tracks[t].bankLSB = Int(b) } else { cv.tracks[t].expression = Int(b) }
                    } else if e.tick > from { cv.tracks[t].controls.append(shift(e, from, t)) }
                } else if e.tick >= from, !(st & 0xF0 == 0xB0 && a == 7) {
                    cv.tracks[t].controls.append(shift(e, from, t))
                }
            }
            if yamaha != nil {
                for t in StyleTrack.allCases where cv.tracks[t.rawValue].program != nil || !cv.tracks[t.rawValue].notes.isEmpty {
                    // Yamaha bank numbers mean nothing on a Korg; fall back to the GM bank and keep the program.
                    cv.tracks[t.rawValue].bankMSB = t.isDrums ? 120 : 121
                    cv.tracks[t.rawValue].bankLSB = 0
                    if t.isDrums { cv.tracks[t.rawValue].program = 0 }
                }
            }
            style.parts[part] = cv
        }
        if let y = yamaha {
            notes.append("Yamaha sounds were replaced by the nearest General MIDI ones. Check each track's sound.")
            notes.append("Set Key/Chord to C Maj7 for each element on the keyboard, unless the style was recorded in another key.")
            if y.sections.isEmpty { notes.append("The style has no channel table (CASM), so the standard Yamaha channel order was used.") }
            if y.hasAlternates { notes.append("Some tracks had several versions for different chords. Only the first was imported.") }
            if !skipped.isEmpty { notes.append("No Korg equivalent, so left out: \(skipped.joined(separator: ", ")).") }
        } else if !ignored.isEmpty {
            notes.append("Ignored MIDI channels \(ignored.sorted().map(String.init).joined(separator: ", ")): styles use channels 9–16 only.")
        }
        return StyleImport(style: style, notes: notes)
    }

    private static func shift(_ e: MIDIEvent, _ from: Int, _ t: Int) -> MIDIEvent {
        guard case let .channel(s, a, b) = e.kind else { return e }
        return MIDIEvent(e.tick - from, .channel(status: s & 0xF0 | UInt8(t + 8), d1: a, d2: b))
    }
}

/// Yamaha's CASM section: which source channel feeds which style part, per section.
struct Casm {
    struct Section { var names: [String]; var tracks: [(source: Int, dest: Int)] }
    var sections: [Section] = []

    /// Yamaha part channel (zero-based 8...15) to Korg track index.
    /// 9 sub rhythm, 10 rhythm, 11 bass, 12-13 chords, 14 pad, 15-16 phrases.
    static let korgTrack = [8: 2, 9: 1, 10: 0, 11: 3, 12: 4, 13: 5, 14: 6, 15: 7]

    init(_ bytes: [UInt8]) {
        var r = ByteReader(bytes)
        while r.remaining >= 8, let id = try? r.tag(), let n = try? r.be32(), let body = try? r.take(n) {
            guard id == "CASM" else { continue }
            var c = ByteReader(Array(body))
            while c.remaining >= 8, (try? c.tag()) == "CSEG", let m = try? c.be32(), let seg = try? c.take(m) {
                var s = ByteReader(Array(seg)), out = Section(names: [], tracks: [])
                while s.remaining >= 8, let k = try? s.tag(), let l = try? s.be32(), let d = try? Array(s.take(l)) {
                    if k == "Sdec" {
                        out.names = (String(bytes: d, encoding: .isoLatin1) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    } else if k == "Ctab" || k == "Ctb2", d.count > 9 {
                        out.tracks.append((Int(d[0]), Int(d[9])))
                    }
                }
                sections.append(out)
            }
        }
    }

    var hasAlternates: Bool {
        sections.contains { s in Set(s.tracks.map(\.dest)).count < s.tracks.count }
    }

    func routes(for section: String) -> [Int: Int] {
        let tracks = sections.filter { $0.names.contains(section) }.flatMap(\.tracks)
        guard !tracks.isEmpty else { return Self.korgTrack }
        var out: [Int: Int] = [:], used = Set<Int>()
        for t in tracks where used.insert(t.dest).inserted { out[t.source] = Self.korgTrack[t.dest] }
        return out
    }
}

// MARK: - Export

public extension Style {
    /// Format 0 MIDI file separated by markers, ready for Style Record > Import SMF with SHIFT + Execute.
    /// Pass `only` to export a single chord variation without a marker.
    func midi(only: PartID? = nil, muted: Set<Int> = []) -> MIDIFile {
        var out: [(tick: Int, order: Int, kind: MIDIEvent.Kind)] = []
        var base = 0
        func meta(_ tick: Int, _ order: Int, _ type: UInt8, _ d: [UInt8]) { out.append((tick, order, .meta(type: type, data: d))) }
        let us = Int((60_000_000 / clamp(bpm, 20, 400)).rounded())
        meta(0, 3, 0x51, [UInt8(us >> 16 & 255), UInt8(us >> 8 & 255), UInt8(us & 255)])

        for id in parts.keys.sorted() where only == nil || only == id {
            var cv = parts[id]!
            cv.clip(ppq)
            // Note-offs of the previous part share this tick and must come first (order 0).
            if only == nil { meta(base, 1, 6, Array(id.marker.utf8)) }
            meta(base, 2, 0x58, [UInt8(cv.beats), UInt8(cv.beatUnit.trailingZeroBitCount), 24, 8])
            for t in StyleTrack.allCases where !muted.contains(t.rawValue) {
                let d = cv.tracks[t.rawValue], ch = UInt8(t.channel)
                func add(_ tick: Int, _ order: Int, _ s: UInt8, _ a: Int, _ b: Int) {
                    out.append((base + tick, order, .channel(status: s | ch, d1: UInt8(clamp(a, 0, 127)), d2: UInt8(clamp(b, 0, 127)))))
                }
                if let v = d.bankMSB { add(0, 4, 0xB0, 0, v) }
                if let v = d.bankLSB { add(0, 5, 0xB0, 32, v) }
                if let v = d.program { add(0, 6, 0xC0, v, 0) }
                if let v = d.expression { add(0, 7, 0xB0, 11, v) }
                for e in d.controls { out.append((base + e.tick, 8, e.kind)) }
                for n in d.notes {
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
}
