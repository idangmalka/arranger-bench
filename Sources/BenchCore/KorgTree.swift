import Foundation

/// The files a Pa5X writes for its own styles (.STG), Keyboard Sets (.KSC) and Pads (.PDC), one item per file.
///
/// EXPERIMENTAL. No real file was available. The container and the names inside come from two independent public
/// descriptions of owners' files that agree with each other. That the tracks of a pattern are its chord variations comes
/// from one of them. See docs/KORG-SET-FILES.md.
/// These are not the KORF banks older models write: a file is a tree of named nodes that ends in MIDI files and XML.
public struct KorgTree {
    public enum Node {
        case branch(String, [Node]), leaf(String, [UInt8])
        public var name: String { switch self { case .branch(let n, _), .leaf(let n, _): n } }
        var children: [Node] { if case .branch(_, let c) = self { c } else { [] } }
        func child(_ n: String) -> Node? { children.first { $0.name == n } }
        var bytes: [UInt8]? { if case .leaf(_, let b) = self { b } else { nil } }
        var isBranch: Bool { if case .branch = self { true } else { false } }
    }
    public var root: [Node]

    public static func isTree(_ data: Data) -> Bool { data.prefix(5).elementsEqual(Array("Root\0".utf8)) }

    public init(_ data: Data) throws {
        var r = ByteReader(data), nodes = 0
        let damaged = FormatError("The Pa5X file is damaged.")
        func string(_ r: inout ByteReader) throws -> String {
            var out: [UInt8] = []
            while true { let b = try r.u8(); if b == 0 { break }; out.append(b); guard out.count <= 1024 else { throw damaged } }
            return String(bytes: out, encoding: .utf8) ?? String(bytes: out, encoding: .isoLatin1) ?? ""
        }
        func read(_ r: inout ByteReader, _ end: Int, _ depth: Int) throws -> [Node] {
            guard depth <= 32 else { throw damaged }
            var out: [Node] = []
            while r.pos < end {
                let kind = try string(&r), name = try string(&r), size = try r.be32()
                nodes += 1
                guard size <= end - r.pos, nodes <= 65536 else { throw damaged }
                switch kind {
                case "Leaf": out.append(.leaf(name, Array(try r.take(size))))
                case "Branch": out.append(.branch(name, try read(&r, r.pos + size, depth + 1)))
                default: throw damaged
                }
            }
            guard r.pos == end else { throw damaged }
            return out
        }
        guard Self.isTree(data) else { throw FormatError("This is not a Pa5X style, Keyboard Set or Pad file.") }
        try r.skip(7)
        guard try r.be32() == r.remaining else { throw damaged }
        root = try read(&r, r.end, 0)
    }

    // MARK: XML

    struct Element { var name: String, attributes: [String: String] }
    private final class Collector: NSObject, XMLParserDelegate {
        var all: [Element] = []
        func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) { all.append(Element(name: n, attributes: a)) }
    }
    /// Every element, in document order, or nil if the text is missing, too large or not whole: half of it could hide what matters.
    /// Foundation's parser does not load external entities unless asked.
    static func xml(_ n: Node?) -> [Element]? {
        guard let b = n?.bytes, b.count < 1 << 20 else { return nil }
        let p = XMLParser(data: Data(b)), c = Collector()
        p.delegate = c
        return p.parse() ? c.all : nil
    }

    // MARK: Clips

    struct Clip { var setup: MIDIFile, music: [MIDIFile], from: Int, length: Int }

    /// Track 1 holds a set-up bar with the sound. The music is in the other tracks and starts where the first one ends.
    static func clip(_ n: Node) throws -> Clip {
        guard let b = n.child("Main.mid")?.bytes else { throw FormatError("A pattern is missing.") }
        var r = ByteReader(b)
        guard try r.tag() == "MThd", try r.be32() == 6 else { throw FormatError("A pattern is damaged.") }
        let format = try r.be16(), count = try r.be16(), division = try r.be16()
        guard format < 2, (1...64).contains(count) else { throw FormatError("A pattern is damaged.") }
        var tracks: [MIDIFile] = []
        for _ in 0..<count {
            guard try r.tag() == "MTrk" else { throw FormatError("A pattern is damaged.") }
            let body = try r.take(try r.be32())
            var w = ByteWriter()
            w.beChunk("MThd") { $0.be16(0); $0.be16(1); $0.be16(division) }
            w.beChunk("MTrk") { $0.data.append(contentsOf: body) }
            tracks.append(try MIDIFile(w.data))
        }
        let from = tracks[0].endTick, end = tracks.dropFirst().map(\.endTick).max() ?? from
        return Clip(setup: tracks[0], music: Array(tracks.dropFirst()), from: from, length: max(0, end - from))
    }

    static func sound(_ f: MIDIFile) -> (msb: Int?, lsb: Int?, program: Int?, volume: Int?, expression: Int?) {
        var s: (msb: Int?, lsb: Int?, program: Int?, volume: Int?, expression: Int?)
        for e in f.events {
            guard case let .channel(st, a, b) = e.kind else { continue }
            if st & 0xF0 == 0xC0 { s.program = s.program ?? Int(a) }
            guard st & 0xF0 == 0xB0 else { continue }
            switch a {
            case 0: s.msb = s.msb ?? Int(b)
            case 32: s.lsb = s.lsb ?? Int(b)
            case 7: s.volume = s.volume ?? Int(b)
            case 11: s.expression = s.expression ?? Int(b)
            default: break
            }
        }
        return s
    }

    // MARK: Styles

    private static let elements: [String: PartID] = [
        "Var1": PartID(.variation, 1), "Var2": PartID(.variation, 2), "Var3": PartID(.variation, 3), "Var4": PartID(.variation, 4),
        "Intro1": PartID(.intro, 1), "Intro2": PartID(.intro, 2), "CountIn": PartID(.intro, 3), "Intro3": PartID(.intro, 3),
        "Fill1": PartID(.fill, 1), "Fill2": PartID(.fill, 2), "Fill3": PartID(.fill, 3), "Fill4": PartID(.fill, 4),
        "Break": PartID(.breakdown, 1), "End1": PartID(.ending, 1), "End2": PartID(.ending, 2), "End3": PartID(.ending, 3),
    ]
    private static let tracks: [String: StyleTrack] = ["Bass": .bass, "Drum": .drum, "Perc": .perc, "Acc1": .acc1, "Acc2": .acc2, "Acc3": .acc3, "Acc4": .acc4, "Acc5": .acc5]

    private func find(_ suffix: String) -> Node? {
        func walk(_ n: [Node], _ depth: Int) -> Node? {
            for c in n where c.isBranch {
                if c.name.lowercased().hasSuffix(suffix) { return c }
                if let x = walk(c.children, depth + 1) { return x }
            }
            return nil
        }
        return walk(root, 0)
    }
    private static func bare(_ s: String) -> String { (s as NSString).deletingPathExtension }

    /// The names of the style's own Keyboard Sets and Pads.
    public func attachments() -> (keyboardSets: [String], pads: [String]) {
        var k: [String] = [], p: [String] = []
        func walk(_ n: [Node]) {
            for c in n where c.isBranch {
                let l = c.name.lowercased()
                if l.hasSuffix(".stc") { continue }
                if l.hasSuffix(".ksc") { k.append(Self.bare(c.name)) } else if l.hasSuffix(".pdc") { p.append(Self.bare(c.name)) } else { walk(c.children) }
            }
        }
        walk(root)
        return (k, p)
    }

    /// The names of the chord types in the XML, in the order of `KorgSet.chordTypes`.
    static let chordNames = ["Maj", "Maj6", "Maj7", "Maj7b5", "Sus4", "Sus2", "Maj7sus4", "Min", "Min6", "Min7", "Min7b5", "Minmaj7", "Dom7", "Dom7b5", "Dom7sus4",
                             "Dim", "Dimmaj7", "Aug", "Aug7", "Augmaj7", "MajNo3", "MajNo3No5", "Majb5", "Dim7"]
    private static func chord(_ n: String?) -> String? { chordNames.firstIndex { $0 == n }.map { KorgSet.chordTypes[$0] } }

    /// Reads a .STG. A section that is not stored as expected comes back empty and is named in the notes, because
    /// half-understood music would be worse than none.
    public func style() throws -> (style: Style, notes: [String]) {
        guard let core = find(".stc"), let session = core.child("Main.ssn") else { throw FormatError("This Pa5X file contains no style.") }
        var out = Style(name: Self.bare(core.name)), log = KorgSet.Log(), ppq: Int?
        var strange: [PartID: ChordVariation] = [:], tables: [PartID] = [], lost: [PartID] = [], silent: [PartID: [String]] = [:], uneven: [PartID] = [], unmetered: [PartID] = []
        let tempo = Self.xml(root.first { $0.name == "StageDescription.xml" })?.first { $0.name == "Tempo" }?.attributes["value"].flatMap(Double.init)
        // Microseconds per quarter note in owners' files.
        if let t = tempo, t > 0 { out.bpm = min(300, max(30, t > 1000 ? 60_000_000 / t : t)); out.bpm = (out.bpm * 100).rounded() / 100 } else { out.tempoUnknown = true }

        for scene in session.children where scene.isBranch {
            guard let id = Self.elements[Self.bare(scene.name)] else { continue }
            var blank = ChordVariation()
            do {
                let about = scene.child("SceneDescription.xml"), text = Self.xml(about)
                if about != nil, text == nil { throw Self.odd }
                let meter = text?.first { $0.name == "TimeSignature" }?.attributes
                guard let beats = meter.map({ $0["numerator"].flatMap(Int.init) }) ?? 4, let power = meter.map({ $0["denominator"].flatMap(Int.init) }) ?? 2, (1...64).contains(beats), (0...5).contains(power) else { throw Self.odd }
                blank = ChordVariation(bars: 1, beats: beats, beatUnit: 1 << power)
                let s = try Self.section(scene, id, blank, ppq: ppq)
                // Two names stand for the third intro. The first with music is kept.
                if out.parts[id].map({ !$0.isEmpty }) ?? false { if !s.played.isEmpty { throw Self.odd } else { continue } }
                ppq = ppq ?? s.ppq
                for (k, cv) in s.played { out.parts[PartID(id.element, id.number, k + 1)] = cv }
                if s.played.isEmpty { out.parts[id] = s.empty }
                if !s.guitar.isEmpty { log.guitar[id] = s.guitar; log.hasMusic = true }
                if meter == nil, !s.played.isEmpty || !s.guitar.isEmpty { unmetered.append(id) }
                if s.unknownChord { log.addChord(nil) }
                if s.lostTable { lost.append(id) } else if s.mixedTables { tables.append(id) }
                for (i, n) in s.table.enumerated() where s.played[n - 1] == nil && !s.played.isEmpty { silent[PartID(id.element, id.number, n), default: []].append(KorgSet.chordTypes[i]) }
                if s.uneven { uneven.append(id) }
                let used = Set(s.table)
                for k in s.played.keys where s.played.count > 1 && !used.isEmpty {
                    let part = PartID(id.element, id.number, k + 1)
                    if !used.contains(k + 1) { log.unused.insert(part) } else if used.count > 1 { log.hasChordTable = true }
                }
                for cv in s.played.values {
                    for t in StyleTrack.allCases where !cv.tracks[t.rawValue].notes.isEmpty {
                        log.hasMusic = true
                        log.addSound(cv.tracks[t.rawValue].bankMSB, cv.tracks[t.rawValue].bankLSB, t)
                        if let c = cv.tracks[t.rawValue].source { log.addChord(c) }
                    }
                }
            } catch { strange[id] = blank }
        }
        for (id, blank) in strange where out.parts[id] == nil { out.parts[id] = blank }
        if let ppq { out.ppq = ppq }

        func names(_ x: some Sequence<PartID>) -> String { x.sorted().map(\.title).joined(separator: ", ") }
        var notes = ["Opening Pa5X styles is experimental. Compare this one with the keyboard before you rely on it."]
        if !strange.isEmpty { notes.append("These sections are stored in a way this app does not know, so they are not complete: \(names(strange.keys)).") }
        if !log.hasMusic, strange.isEmpty { notes.append("This style contains no patterns.") }
        if !uneven.isEmpty { notes.append("In these sections some tracks are shorter than others. The keyboard may repeat them; here they fall silent: \(names(uneven)).") }
        if !tables.isEmpty { notes.append("The tracks of these sections do not agree on which chord variation plays which chord, so the chords are not shown: \(names(tables)).") }
        if !lost.isEmpty { notes.append("The Chord Table of these sections could not be read, so the chords of their chord variations are not shown: \(names(lost)).") }
        if !silent.isEmpty {
            let all = silent.sorted { $0.key < $1.key }.map { "\($0.key.marker) (\($0.value.joined(separator: ", ")))" }
            notes.append("The Chord Table gives some chords to chord variations that have no notes here: \(log.list(all)).")
        }
        if !unmetered.isEmpty { notes.append("These sections do not say their time signature, so 4/4 is assumed: \(names(unmetered)).") }
        return (out, notes + log.notes())
    }

    private static let odd = FormatError("This section is stored in an unknown way.")

    private struct Section {
        var ppq: Int?
        /// By chord variation, from 0. Only those with notes.
        var played: [Int: ChordVariation] = [:], empty: ChordVariation
        var guitar = Set<StyleTrack>(), unknownChord = false, mixedTables = false, lostTable = false, uneven = false
        /// The chord variation, from 1, for each of `KorgSet.chordTypes`.
        var table: [Int] = []
    }

    /// One pattern per track of the style. Track 1 of its MIDI file is the set-up bar, and tracks 2 to 7 are chord
    /// variations 1 to 6. One that was never recorded is there as an empty track if a later one follows.
    private static func section(_ scene: Node, _ id: PartID, _ blank: ChordVariation, ppq: Int?) throws -> Section {
        let limit = id.element.chordVariations
        var out = Section(ppq: ppq, empty: blank), cvs = [ChordVariation](repeating: blank, count: limit), ends = [[Int]](repeating: [], count: limit)
        var tables = Set<[Int]>(), broken = false, seen = Set<StyleTrack>()
        for node in scene.children where node.isBranch {
            guard let t = Self.tracks[bare(node.name)] else { continue }
            let clip = try Self.clip(node), i = t.rawValue, about = xml(node.child("ClipDescription.xml"))
            guard seen.insert(t).inserted, out.ppq ?? clip.setup.ppq == clip.setup.ppq else { throw odd }
            out.ppq = clip.setup.ppq
            func plays(_ m: MIDIFile) -> Bool { m.events.contains { if case let .channel(st, _, v) = $0.kind { st & 0xF0 == 0x90 && v > 0 } else { false } } }
            let s = sound(clip.setup), hasNotes = clip.music.map(plays)
            guard !plays(clip.setup), !hasNotes.dropFirst(limit).contains(true) else { throw odd }
            // Without its description, strumming commands would pass for notes.
            if about == nil, hasNotes.contains(true) { throw odd }
            let text = about ?? []
            func setUp(_ d: inout TrackData) { d.bankMSB = s.msb; d.bankLSB = s.lsb; d.program = s.program; d.volume = s.volume; d.expression = s.expression }
            setUp(&out.empty.tracks[i])
            for k in 0..<limit { setUp(&cvs[k].tracks[i]) }
            if text.first(where: { $0.name == "Pattern" })?.attributes["type"]?.lowercased() == "guitar" {
                if hasNotes.contains(true) { out.guitar.insert(t) }
                continue
            }
            let table = chordNames.compactMap { n in text.first { $0.name == n }?.attributes["cv"].flatMap(Int.init) }
            // Only the entries of a Chord Table have a "cv". A name or a number this app does not know makes the rest doubtful too.
            if hasNotes.contains(true), text.contains(where: { $0.attributes["cv"] != nil }) {
                if table.count == chordNames.count, table.allSatisfy((1...limit).contains) { tables.insert(table) } else { broken = true }
            }

            for (k, music) in clip.music.prefix(limit).enumerated() where hasNotes[k] {
                let length = music.endTick - clip.from
                ends[k].append(length)
                if !t.isDrums, let c = text.first(where: { $0.name == "CV\(k + 1)" })?.attributes {
                    if let root = c["root"].flatMap(Int.init), (0..<12).contains(root), let type = chord(c["chord"]) { cvs[k].tracks[i].source = SourceChord(root: root, type: type) } else { out.unknownChord = true }
                }
                var open: [UInt8: NoteQueue] = [:]
                for e in music.events {
                    guard case let .channel(st, a, b) = e.kind else { continue }
                    let tick = e.tick - clip.from
                    if st & 0xF0 == 0x90, b > 0 {
                        guard tick >= 0 else { throw odd } // Music inside the set-up bar.
                        open[a, default: NoteQueue()].push(cvs[k].tracks[i].notes.count)
                        cvs[k].tracks[i].notes.append(StyleNote(tick: tick, length: max(1, length - tick), key: Int(a), velocity: Int(b)))
                    } else if st & 0xF0 == 0x80 || st & 0xF0 == 0x90 {
                        if let n = open[a]?.pop() { cvs[k].tracks[i].notes[n].length = max(1, tick - cvs[k].tracks[i].notes[n].tick) }
                    } else { cvs[k].tracks[i].controls.append(MIDIEvent(max(0, tick), .channel(status: st & 0xF0 | UInt8(t.channel), d1: a, d2: b))) }
                }
            }
        }
        if tables.count == 1, !broken { out.table = tables.first! }
        for k in 0..<limit where !cvs[k].isEmpty {
            var cv = cvs[k]
            let bar = cv.barTicks(out.ppq ?? 384), length = ends[k].max() ?? 0
            // A track never ends before its last note begins, so this cannot be zero.
            cv.bars = max(1, (length + bar - 1) / bar)
            guard cv.bars <= 999 else { throw odd }
            if Set(ends[k]).count > 1 { out.uneven = true }
            out.played[k] = cv
        }
        // With one chord variation there is nothing to choose between.
        out.mixedTables = tables.count > 1
        out.lostTable = broken && out.played.count > 1
        if out.played.count > 1, Set(out.table).count > 1 {
            for k in out.played.keys { out.played[k]!.chords = out.table.indices.filter { out.table[$0] == k + 1 }.map { KorgSet.chordTypes[$0] } }
        }
        return out
    }

    /// The four sounds of a .KSC: Lower, Upper 1, Upper 2, Upper 3.
    public func keyboardSounds() -> [KorgSetIndex.Address?] {
        let scene = root.first { $0.name == "Main.ssn" }?.child("RTTracks.scn")
        return ["Lower", "Upper1", "Upper2", "Upper3"].map { n in
            guard let c = scene?.child(n + ".plc"), let s = try? Self.clip(c) else { return nil }
            let x = Self.sound(s.setup)
            guard let m = x.msb, let l = x.lsb, let p = x.program else { return nil }
            return KorgSetIndex.Address(msb: m, lsb: l, program: p)
        }
    }
}
