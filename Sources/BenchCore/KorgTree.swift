import Foundation

/// The files a Pa5X writes for its own styles (.STG), Keyboard Sets (.KSC) and Pads (.PDC), one item per file.
///
/// EXPERIMENTAL. Korg does not describe the format. What is known, and from which files, is in docs/KORG-SET-FILES.md.
/// These are not the KORF banks older models write: a file is a tree of named nodes that ends in MIDI files and XML.
public struct KorgTree {
    public struct Node {
        /// The name as it is stored, because it need not be valid text.
        var raw: [UInt8]
        /// Nil for a branch.
        var bytes: [UInt8]?
        var children: [Node] = []
        static func branch(_ name: String, _ children: [Node]) -> Node { Node(raw: Array(name.utf8), children: children) }
        static func leaf(_ name: String, _ bytes: [UInt8]) -> Node { Node(raw: Array(name.utf8), bytes: bytes) }
        public var name: String { String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .isoLatin1) ?? "" }
        func child(_ n: String) -> Node? { children.first { $0.name == n } }
        var isBranch: Bool { bytes == nil }
    }
    public var root: [Node]
    private let head: [UInt8]

    public static func isTree(_ data: Data) -> Bool { data.prefix(5).elementsEqual(Array("Root\0".utf8)) }

    public init(_ data: Data) throws {
        var r = ByteReader(data), nodes = 0
        let damaged = FormatError("The Pa5X file is damaged.")
        func string(_ r: inout ByteReader) throws -> [UInt8] {
            var out: [UInt8] = []
            while true { let b = try r.u8(); if b == 0 { break }; out.append(b); guard out.count <= 1024 else { throw damaged } }
            return out
        }
        func read(_ r: inout ByteReader, _ end: Int, _ depth: Int) throws -> [Node] {
            guard depth <= 32 else { throw damaged }
            var out: [Node] = []
            while r.pos < end {
                let kind = try string(&r), name = try string(&r), size = try r.be32()
                nodes += 1
                guard size <= end - r.pos, nodes <= 65536 else { throw damaged }
                switch kind {
                case Array("Leaf".utf8): out.append(Node(raw: name, bytes: Array(try r.take(size))))
                case Array("Branch".utf8): out.append(Node(raw: name, children: try read(&r, r.pos + size, depth + 1)))
                default: throw damaged
                }
            }
            guard r.pos == end else { throw damaged }
            return out
        }
        guard Self.isTree(data) else { throw FormatError("This is not a Pa5X style, Keyboard Set or Pad file.") }
        head = Array(try r.take(7))
        guard try r.be32() == r.remaining else { throw damaged }
        root = try read(&r, r.end, 0)
    }

    /// The file again. Without changes it is the same to the byte.
    func data() -> Data {
        func write(_ nodes: [Node]) -> [UInt8] {
            var out: [UInt8] = []
            for n in nodes {
                let body = n.bytes ?? write(n.children)
                out += Array((n.isBranch ? "Branch" : "Leaf").utf8)
                out += [0] + n.raw + [0]
                out += KorgBank.be32(body.count)
                out += body
            }
            return out
        }
        let body = write(root)
        return Data(head + KorgBank.be32(body.count) + body)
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

    static let elements: [String: PartID] = [
        "Var1": PartID(.variation, 1), "Var2": PartID(.variation, 2), "Var3": PartID(.variation, 3), "Var4": PartID(.variation, 4),
        "Intro1": PartID(.intro, 1), "Intro2": PartID(.intro, 2), "CountIn": PartID(.intro, 3), "Intro3": PartID(.intro, 3),
        "Fill1": PartID(.fill, 1), "Fill2": PartID(.fill, 2), "Fill3": PartID(.fill, 3), "Fill4": PartID(.fill, 4),
        "Break": PartID(.breakdown, 1), "End1": PartID(.ending, 1), "End2": PartID(.ending, 2), "End3": PartID(.ending, 3),
    ]
    static let tracks: [String: StyleTrack] = ["Bass": .bass, "Drum": .drum, "Perc": .perc, "Acc1": .acc1, "Acc2": .acc2, "Acc3": .acc3, "Acc4": .acc4, "Acc5": .acc5]

    /// The way to the first branch whose name ends like this, as places among the children.
    func path(_ suffix: String) -> [Int]? {
        func walk(_ n: [Node]) -> [Int]? {
            for (i, c) in n.enumerated() where c.isBranch {
                if c.name.lowercased().hasSuffix(suffix) { return [i] }
                if let x = walk(c.children) { return [i] + x }
            }
            return nil
        }
        return walk(root)
    }
    subscript(_ path: [Int]) -> Node {
        get { path.dropFirst().reduce(root[path[0]]) { $0.children[$1] } }
        set {
            func put(_ n: inout [Node], _ p: ArraySlice<Int>) { if p.count == 1 { n[p.first!] = newValue } else { put(&n[p.first!].children, p.dropFirst()) } }
            put(&root, path[...])
        }
    }
    static func bare(_ s: String) -> String { s.lastIndex(of: ".").map { String(s[..<$0]) } ?? s }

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
    /// The root of an original chord. Real files hold a letter. Only A and C were seen in the files at hand, so how a sharp or a flat
    /// is spelled is not proved, and every usual spelling is taken. A number counts from C.
    static func root(_ s: String?) -> Int? {
        guard let s, let first = s.first else { return nil }
        if let n = Int(s) { return (0..<12).contains(n) ? n : nil }
        guard let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][first], let shift = ["": 0, "#": 1, "\u{266F}": 1, "b": -1, "\u{266D}": -1][String(s.dropFirst())] else { return nil }
        return (base + shift + 12) % 12
    }

    /// Reads a .STG. A section that is not stored as expected comes back empty and is named in the notes, because
    /// half-understood music would be worse than none.
    public func style() throws -> (style: Style, notes: [String]) {
        let r = try read()
        var s = r.style
        s.stage = KorgStageSource(file: data())
        return (s, r.notes)
    }

    /// What was found, with what a writer has to know beyond the notes on screen.
    struct Reading {
        var style: Style, notes: [String] = []
        /// By section. The place of its scene among the children of the session, and what was found in it.
        var scenes: [PartID: Int] = [:], sections: [PartID: Section] = [:]
        /// Sections that are stored in an unknown way.
        var strange: Set<PartID> = []
    }

    func read() throws -> Reading {
        guard let at = path(".stc"), case let core = self[at], let session = core.child("Main.ssn") else { throw FormatError("This Pa5X file contains no style.") }
        var all = Reading(style: Style(name: Self.bare(core.name))), out = all.style, ppq: Int?, unknownChord = false
        var strange: [PartID: ChordVariation] = [:], mixed: [PartID] = [], lost: [PartID] = [], silent: [PartID: [String]] = [:], uneven: [PartID] = [], unmetered: [PartID] = []
        var shared: [String] = [], untabled: [String] = [], progressions: [String] = [], unreadProgressions: [PartID] = []
        let tempo = Self.xml(root.first { $0.name == "StageDescription.xml" })?.first { $0.name == "Tempo" }?.attributes["value"].flatMap(Double.init)
        // Microseconds per quarter note in owners' files.
        if let t = tempo, t > 0 { out.bpm = min(300, max(30, t > 1000 ? 60_000_000 / t : t)); out.bpm = (out.bpm * 100).rounded() / 100 } else { out.tempoUnknown = true }

        for (place, scene) in session.children.enumerated() where scene.isBranch {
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
                all.scenes[id] = place; all.sections[id] = s
                for (k, cv) in s.played { out.parts[PartID(id.element, id.number, k + 1)] = cv }
                if s.played.isEmpty { out.parts[id] = s.empty }
                if meter == nil, !s.played.isEmpty { unmetered.append(id) }
                if s.unknownChord { unknownChord = true }
                if !s.untabled.isEmpty { untabled.append("\(id.title) (\(s.untabled.compactMap { StyleTrack(rawValue: $0)?.title }.joined(separator: ", ")))") }
                if s.lostTable { lost.append(id) } else if s.mixedTables { mixed.append(id) }
                for (i, n) in s.table.enumerated() where s.played[n - 1] == nil && !s.played.isEmpty { silent[PartID(id.element, id.number, n), default: []].append(KorgSet.chordTypes[i]) }
                if s.uneven { uneven.append(id) }
                for k in s.played.keys where s.played.count > 1 && !s.used.isEmpty && !s.used.contains(k + 1) { out.parts[PartID(id.element, id.number, k + 1)]!.neverChosen = true }
                if !s.links.isEmpty {
                    shared.append("\(id.title) (" + s.links.sorted { $0.key < $1.key }.map { k, t in "chord variation \(k + 1): " + t.keys.sorted().compactMap { StyleTrack(rawValue: $0)?.title }.joined(separator: ", ") }.joined(separator: "; ") + ")")
                }
                do {
                    for (k, chords) in try Self.progression(scene).enumerated() where !chords.isEmpty && k < id.element.chordVariations {
                        progressions.append("\(PartID(id.element, id.number, k + 1).name): " + chords.prefix(24).joined(separator: ", ") + (chords.count > 24 ? " and \(chords.count - 24) more" : ""))
                    }
                } catch { unreadProgressions.append(id) }
            } catch { strange[id] = blank }
        }
        all.strange = Set(strange.keys)
        for (id, blank) in strange where out.parts[id] == nil { out.parts[id] = blank }
        if let ppq { out.ppq = ppq }

        func names(_ x: some Sequence<PartID>) -> String { x.sorted().map(\.title).joined(separator: ", ") }
        var notes = ["Opening Pa5X styles is experimental. Compare this one with the keyboard before you rely on it."]
        if !strange.isEmpty { notes.append("These sections are stored in a way this app does not know, so they are not complete: \(names(strange.keys)).") }
        if !out.hasNotes, strange.isEmpty { notes.append("This style contains no patterns.") }
        if !uneven.isEmpty { notes.append("In these sections some tracks are shorter than others. The keyboard may repeat them; here they fall silent: \(names(uneven)).") }
        if !shared.isEmpty { notes.append("Each track has a Chord Table of its own, and some tracks play one pattern in several chord variations. It is shown in each of them: \(shared.joined(separator: "; ")).") }
        if !mixed.isEmpty { notes.append("In these sections the tracks combine their patterns in more ways than can be shown here, so on some chords the keyboard plays another mix: \(names(mixed)).") }
        if !untabled.isEmpty { notes.append("Some tracks have no Chord Table, although their section has several chord variations. The keyboard may play their chord variation 1 on every chord, and not what is shown here: \(untabled.joined(separator: "; ")).") }
        if !lost.isEmpty { notes.append("The Chord Table of these sections could not be read, so the chords of their chord variations are not shown: \(names(lost)).") }
        if !silent.isEmpty {
            let all = silent.sorted { $0.key < $1.key }.map { "\($0.key.name) (\($0.value.joined(separator: ", ")))" }
            notes.append("The Chord Table gives some chords to chord variations that have no notes here: \(all.joined(separator: "; ")).")
        }
        if !progressions.isEmpty { notes.append("On the keyboard these sections follow a chord progression of their own, from the Chords track. Here they play as recorded. \(progressions.joined(separator: "; ")).") }
        if !unreadProgressions.isEmpty { notes.append("These sections have a Chords track that could not be read: \(names(unreadProgressions)).") }
        if !unmetered.isEmpty { notes.append("These sections do not say their time signature, so 4/4 is assumed: \(names(unmetered)).") }
        if unknownChord { notes.append(KorgSet.unknownChordNote) }
        all.style = out; all.notes = notes
        return all
    }

    private static let odd = FormatError("This section is stored in an unknown way.")

    /// The chords of a Chords track, by chord variation. They are text events, such as “B 6 / F#”.
    static func progression(_ scene: Node) throws -> [[String]] {
        guard let node = scene.children.first(where: { $0.isBranch && $0.name.lowercased().hasSuffix(".csc") }) else { return [] }
        return try clip(node).music.map { m in
            m.events.compactMap { e in
                guard case let .meta(1, d) = e.kind, let s = String(bytes: d, encoding: .isoLatin1)?.filter({ !$0.isWhitespace }), !s.isEmpty else { return nil }
                return s
            }
        }
    }

    struct Section {
        var ppq: Int?
        /// By chord variation, from 0. Only those with notes.
        var played: [Int: ChordVariation] = [:]
        var empty: ChordVariation
        var unknownChord = false, mixedTables = false, lostTable = false, uneven = false
        /// The chord variation, from 1, for each of `KorgSet.chordTypes`. Where the tracks differ, the one that shows best what they play.
        var table: [Int] = []
        /// Tracks that play the pattern of another chord variation: by chord variation from 0, then by track, that other one from 0.
        var links: [Int: [Int: Int]] = [:]
        /// Every chord variation that some track plays, from 1.
        var used = Set<Int>()
        /// Tracks without a Chord Table in a section with several chord variations. As far as is known they play pattern 1 on every chord.
        var untabled: [Int] = []
        /// The patterns as they lie in the file, by track, with their lengths and the track's own table. A track without a table has nil.
        var tracks: [Int: (patterns: [TrackData], lengths: [Int], table: [Int]?)] = [:]

        /// What the keyboard should play on one of `KorgSet.chordTypes`: a pattern and its length for each track that is heard.
        func mix(_ chord: Int) -> [Int: (music: TrackData, length: Int)] {
            var out: [Int: (music: TrackData, length: Int)] = [:]
            for (i, t) in tracks {
                let k = (t.table?[chord] ?? 1) - 1
                if t.patterns.indices.contains(k), !t.patterns[k].notes.isEmpty { out[i] = (t.patterns[k], t.lengths[k]) }
            }
            return out
        }
    }

    /// One pattern per track of the style. Track 1 of its MIDI file is the set-up bar, and tracks 2 to 7 are chord
    /// variations 1 to 6. One that was never recorded is there as an empty track if a later one follows.
    private static func section(_ scene: Node, _ id: PartID, _ blank: ChordVariation, ppq: Int?) throws -> Section {
        let limit = id.element.chordVariations
        var out = Section(ppq: ppq, empty: blank), cvs = [ChordVariation](repeating: blank, count: limit), ends = [[Int]](repeating: [], count: limit), lengths = [Int](repeating: 0, count: limit)
        var tables: [Int: [Int]] = [:], spans: [Int: [Int]] = [:], broken = false, seen = Set<StyleTrack>()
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
            let type = text.first { $0.name == "Pattern" }?.attributes["type"]?.lowercased()
            // The type of the table is one tag and its number another. As in a bank, 32 stands for the Fixed type.
            func number(_ tag: String) -> Int? { let all = text.filter { $0.name == tag }; return all.count == 1 ? all[0].attributes["value"].flatMap(Int.init) : nil }
            let ntt = number("NTT").flatMap { n in number("NTR").flatMap { (0...3).contains(n) && (0...1).contains($0) ? $0 * 32 + n : nil } }
            let keys = number("KeyLow").flatMap { l in number("KeyHigh").flatMap { l >= 0 && l <= $0 && $0 < 128 && text.first { $0.name == "KeyRange" }?.attributes["enabled"] == "true" ? (l, $0) : nil } }
            let table = chordNames.compactMap { n in text.first { $0.name == n }?.attributes["cv"].flatMap(Int.init) }
            // Only the entries of a Chord Table have a "cv". A name or a number this app does not know makes the rest doubtful too.
            if hasNotes.contains(true), text.contains(where: { $0.attributes["cv"] != nil }) {
                if table.count == chordNames.count, table.allSatisfy((1...limit).contains) { tables[i] = table } else { broken = true }
            }

            for (k, music) in clip.music.prefix(limit).enumerated() {
                let length = max(0, music.endTick - clip.from)
                lengths[k] = max(lengths[k], length); spans[i, default: []].append(length)
                // Controllers of a pattern without notes are read too, or an edit would delete them unseen.
                if hasNotes[k] { ends[k].append(length) }
                if hasNotes[k], !t.isDrums, let c = text.first(where: { $0.name == "CV\(k + 1)" })?.attributes {
                    if let root = root(c["root"]), let type = chord(c["chord"]) { cvs[k].tracks[i].source = SourceChord(root: root, type: type) } else { out.unknownChord = true }
                }
                if !hasNotes[k] {} else if type == "guitar" { cvs[k].tracks[i].isGuitar = true } else if type == "drum", !t.isDrums { cvs[k].tracks[i].isDrumPattern = true } else if !t.isDrums { cvs[k].tracks[i].ntt = ntt; cvs[k].tracks[i].lowKey = keys?.0; cvs[k].tracks[i].highKey = keys?.1 }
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
        for (i, l) in spans { out.tracks[i] = (l.indices.map { cvs[$0].tracks[i] }, l, tables[i]) }
        for (i, t) in out.tracks where t.patterns.contains(where: { !$0.notes.isEmpty }) && tables[i] == nil { out.untabled.append(i) }
        out.untabled.sort()
        for i in cvs[0].tracks.indices { out.empty.tracks[i].controls = cvs[0].tracks[i].controls }
        let isSplit = cvs.count { !$0.isEmpty } > 1 || tables.values.contains { $0.contains { $0 > 1 } }
        if broken || !isSplit { out.untabled = [] }
        out.lostTable = broken && cvs.count { !$0.isEmpty } > 1
        if !broken { share(tables, spans, &cvs, &ends, &lengths, &out) }
        for k in 0..<limit where k == 0 || !cvs[k].isEmpty {
            var cv = cvs[k]
            let bar = cv.barTicks(out.ppq ?? 384)
            // A track never ends before its last note begins, so one with notes has a length.
            cv.bars = max(1, (lengths[k] + bar - 1) / bar)
            if k == 0 { out.empty.bars = min(cv.bars, 999) }
            guard !cv.isEmpty else { continue }
            guard cv.bars <= 999 else { throw odd }
            if Set(ends[k]).count > 1 { out.uneven = true }
            out.played[k] = cv
        }
        if out.played.count > 1, Set(out.table).count > 1 {
            for k in out.played.keys { out.played[k]!.chords = out.table.indices.filter { out.table[$0] == k + 1 }.map { KorgSet.chordTypes[$0] } }
        }
        return out
    }

    /// Every track has its own Chord Table. This finds the chord variation that stands for each chord, and gives it the patterns that
    /// the other tracks play with it, so that drums recorded once are heard on every chord.
    private static func share(_ tables: [Int: [Int]], _ spans: [Int: [Int]], _ cvs: inout [ChordVariation], _ ends: inout [[Int]], _ lengths: inout [Int], _ out: inout Section) {
        guard !tables.isEmpty else { return }
        let own = cvs
        func plays(_ k: Int, _ i: Int) -> Bool { !own[k - 1].tracks[i].notes.isEmpty }
        // A track that plays one variation on every chord does not say which one is meant.
        let choosing = tables.values.filter { Set($0).count > 1 }, votes = choosing.isEmpty ? Array(tables.values) : Array(choosing)
        out.table = chordNames.indices.map { c in
            func cost(_ k: Int) -> (Int, Int, Int) { (tables.count { $0.value[c] != k && plays(k, $0.key) }, -votes.count { $0[c] == k }, -k) }
            return Set(votes.map { $0[c] }).min { cost($0) < cost($1) }!
        }
        out.used = Set(out.table).union((1...cvs.count).filter { k in tables.contains { $0.value.contains(k) && plays(k, $0.key) } })
        for k in Set(out.table) {
            let chords = out.table.indices.filter { out.table[$0] == k }
            for (i, table) in tables {
                let asked = Dictionary(chords.map { (table[$0], 1) }, uniquingKeysWith: +), most = asked.min { (-$0.value, $0.key) < (-$1.value, $1.key) }!.key
                if plays(k, i) { if asked.keys.contains(where: { $0 != k }) { out.mixedTables = true }; continue }
                if asked.count > 1 { out.mixedTables = true }
                guard most != k, plays(most, i) else { continue }
                cvs[k - 1].tracks[i] = own[most - 1].tracks[i]
                cvs[k - 1].tracks[i].notes = own[most - 1].tracks[i].notes.map { $0.copy(tick: $0.tick, length: $0.length) }
                out.links[k - 1, default: [:]][i] = most - 1
                let end = spans[i]![most - 1]
                ends[k - 1].append(end); lengths[k - 1] = max(lengths[k - 1], end)
            }
        }
    }

    // MARK: Pads and Keyboard Sets

    /// The Pads that a style brings along, each as a style with one section, as `KorgSet.readPads` gives them. The kind of pattern
    /// decides the track, because a pad has no track of its own.
    public func pads() -> [(style: Style, notes: [String])] {
        var out: [(style: Style, notes: [String])] = []
        func walk(_ nodes: [Node]) {
            for n in nodes where n.isBranch {
                let name = n.name.lowercased()
                if name.hasSuffix(".stc") || name.hasSuffix(".ksc") || name.hasSuffix(".ksa") { continue }
                if name.hasSuffix(".pdc") { out.append(Self.pad(n)) } else { walk(n.children) }
            }
        }
        walk(root)
        return out
    }
    private static func pad(_ node: Node) -> (style: Style, notes: [String]) {
        var s = Style(name: bare(node.name))
        s.tempoUnknown = true
        do {
            let type = xml(node.child("ClipDescription.xml"))?.first { $0.name == "Pattern" }?.attributes["type"]?.lowercased(), track = type == "drum" ? "Drum" : type == "bass" ? "Bass" : "Acc1"
            var meter = ChordVariation(), notes = ["Opening Pa5X pads is experimental. Compare this one with the keyboard before you rely on it."], isKnown = false
            for case let .meta(0x58, d) in try clip(node).setup.events.map(\.kind) where d.count >= 2 && (1...64).contains(d[0]) && d[1] <= 5 { meter.beats = Int(d[0]); meter.beatUnit = 1 << Int(d[1]); isKnown = true; break }
            var clip = node; clip.raw = Array("\(track).pdc".utf8)
            let part = PartID(.variation, 1), found = try section(.branch("Var1.scn", [clip]), part, meter, ppq: nil)
            if let p = found.ppq { s.ppq = p }
            for (k, cv) in found.played { s.parts[PartID(.variation, 1, k + 1)] = cv }
            if s.parts.isEmpty { s.parts[part] = found.empty; notes.append("This pad has no notes.") }
            if !isKnown { notes.append("This pad does not say its time signature, so 4/4 is assumed.") }
            if found.unknownChord { notes.append(KorgSet.unknownChordNote) }
            return (s, notes)
        } catch { return (s, ["This pad could not be read: \(error.localizedDescription)"]) }
    }

    /// The four sounds of a .KSC: Lower, Upper 1, Upper 2, Upper 3. A file holds them as four MIDI files at the top, or each in a
    /// branch of its own.
    public func keyboardSounds() -> [KorgSetIndex.Address?] {
        let scene = root.first { $0.name == "Main.ssn" }?.child("RTTracks.scn")
        return ["Lower", "Upper1", "Upper2", "Upper3"].map { n in
            let flat = root.first { $0.name == n + ".mid" && !$0.isBranch }.map { Node.branch(n, [.leaf("Main.mid", $0.bytes ?? [])]) }
            guard let c = scene?.child(n + ".plc") ?? flat, let s = try? Self.clip(c) else { return nil }
            let x = Self.sound(s.setup)
            guard let m = x.msb, let l = x.lsb, let p = x.program else { return nil }
            return KorgSetIndex.Address(msb: m, lsb: l, program: p)
        }
    }
}
