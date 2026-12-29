import Foundation

// Writes a style that was opened from a Pa5X .STG file back into that format. The original file is kept, and only the patterns and
// settings that were edited are made anew. What is known about the format, and how it was checked, is in docs/KORG-SET-FILES.md.

/// The file a Pa5X style came from. It travels with the style and its project, and is read again each time it is needed.
public struct KorgStageSource: Equatable, Sendable, Codable {
    let file: Data
}

public enum KorgStageWriter {
    public static let warning = "Experimental: not yet tried on a keyboard. Make a backup first and save to an empty User location."
    /// The longest name of a style, pad or Keyboard Set that was seen.
    static let longestName = 32

    public static func write(_ style: Style) throws -> KorgStyleWriter.Output {
        guard let source = style.stage else { throw FormatError("Only a style that was opened from a .STG file can be saved as one.") }
        let tree = try KorgTree(source.file), old = try tree.read()
        guard tree.data() == source.file, style.ppq == old.style.ppq, let core = tree.path(".stc"), let session = tree[core].children.firstIndex(where: { $0.name == "Main.ssn" }) else {
            throw FormatError("This style is not built like the ones this app knows, so it can't be saved safely.")
        }
        func edited(_ wide: Set<PartID>, _ level: Set<PartID>) -> Edit { var e = Edit(tree: tree, reading: old, new: style, core: core, session: core + [session], wide: wide, level: level); e.run(); return e }
        var edit = edited([], [])
        guard edit.out.problems.isEmpty else { return edit.out }

        // Read it again with the same reader that opened it. What it finds must be what was asked for.
        var data = edit.tree.data(), back = try KorgTree(data).read()
        func odd() -> Set<PartID> { Set((Array(edit.expected.keys) + back.style.parts.keys).filter { !same(edit.expected[$0], back.style.parts[$0]) }.map { PartID($0.element, $0.number) }).union(wrongChords(old, back, edit.expected, edit.tables)) }
        // Where tracks have different Chord Tables, an edit can change which mix stands for a chord. Then an edited track also gives up
        // the chords on which it played something else than is shown, and if that is not enough, all tracks get one table.
        var wide = Set<PartID>(), level = Set<PartID>()
        for step in 1...2 {
            let left = odd()
            guard !left.isEmpty, left.allSatisfy({ old.sections[$0]?.table.isEmpty == false }) else { break }
            if step == 1 { wide = left } else { level = left }
            edit = edited(wide, level)
            guard edit.out.problems.isEmpty else { return edit.out }
            data = edit.tree.data(); back = try KorgTree(data).read()
        }
        var out = edit.out
        guard back.style.name == out.name, back.style.bpm == edit.bpm, wrongChords(old, back, edit.expected, edit.tables).isEmpty, Set(edit.expected.keys).union(back.style.parts.keys).allSatisfy({ same(edit.expected[$0], back.style.parts[$0]) }), !out.changed.isEmpty || data == source.file else {
            // A track without a table plays its first pattern on every chord, so some edits have no way to be right.
            let bare = wrongChords(old, back, edit.expected, edit.tables).sorted().flatMap { id in back.sections[id]!.tracks.filter { $0.value.table == nil }.keys.sorted().map { "\(id.title), \(StyleTrack(rawValue: $0)!.title)" } }
            guard bare.isEmpty else { out.problems.append("The file has no Chord Table this app can read for \(bare.joined(separator: "; ")), so this edit would be heard on the wrong chords. Undo it, or clear that track."); return out }
            throw FormatError("The style did not read back as it should, so nothing was saved. This is a fault in Arranger Bench.")
        }
        // A Chord Table that was set here must be there to the entry.
        guard edit.tables.allSatisfy({ id, t in back.sections[id]?.table == t }) else { throw FormatError("The Chord Table did not read back as it should, so nothing was saved. This is a fault in Arranger Bench.") }
        var moved = 0, places: [String] = [], settled: [String] = [], unfit: [String] = []
        for p in edit.expected.keys.sorted() where !edit.expected[p]!.isEmpty {
            for t in StyleTrack.allCases {
                let want = edit.expected[p]!.tracks[t.rawValue], has = back.style.parts[p]!.tracks[t.rawValue], place = "\(p.name), \(t.title)"
                guard !want.notes.isEmpty else { continue }
                func count(_ d: TrackData) -> [[Int]: Int] { Dictionary(KorgStageClip.bare(d).map { ($0, 1) }, uniquingKeysWith: +) }
                let there = count(has), n = count(want).reduce(0) { $0 + max(0, $1.value - there[$1.key, default: 0]) }
                if n > 0 { moved += n; places.append(place) }
                if want.trackType != has.trackType { settled.append(place) }
                // Older projects do not know these, which asks for nothing.
                if want.ntt.map({ $0 != has.ntt }) ?? false || want.lowKey.map({ $0 != has.lowKey }) ?? false || want.highKey.map({ $0 != has.highKey }) ?? false { unfit.append(place) }
            }
        }
        let astray = strays(old, back, edit.expected, but: Set(edit.tables.keys))
        if !astray.isEmpty { out.notes.append("On some chords the original plays another pattern than the one shown here. Your edits change what these tracks play on those chords too: \(astray.joined(separator: "; ")). Listen to them on the keyboard.") }
        if moved > 0 { out.notes.append("\(moved) note\(moved == 1 ? " overlaps" : "s overlap") another note of the same key, so \(moved == 1 ? "it ends" : "they end") at other times in the file: \(places.joined(separator: "; ")).") }
        if !settled.isEmpty { out.notes.append("The file keeps its own Track Type on \(settled.joined(separator: "; ")). It differs from what the mixer shows here. Set it on the keyboard.") }
        if !unfit.isEmpty { out.notes.append("The file keeps its own NTT and key range on \(unfit.joined(separator: "; ")). They differ from what the mixer shows here. Set them on the keyboard, or give the whole section one NTT and key range here.") }
        guard edit.fits.allSatisfy({ f in back.sections[f.id]?.tracks[f.track]?.patterns.contains { !$0.notes.isEmpty && (f.ntt == nil || $0.ntt == f.ntt) && (f.keys == nil || [$0.lowKey, $0.highKey] == f.keys!) } ?? false }) else { throw FormatError("The NTT or key range did not read back as it should, so nothing was saved. This is a fault in Arranger Bench.") }
        out.bank = data
        return out
    }

    /// Sections in which some chord would not play what is shown for it. The tracks choose their patterns on their own, so the chord
    /// variations on screen can be right and a chord still wrong. Chords that the original already plays differently are left out.
    static func wrongChords(_ old: KorgTree.Reading, _ new: KorgTree.Reading, _ expected: [PartID: ChordVariation], _ tables: [PartID: [Int]] = [:]) -> Set<PartID> {
        Set(new.sections.filter { id, now in
            let was = tables[id] == nil ? old.sections[id] : nil, table = tables[id] ?? was?.table ?? now.table
            return table.indices.contains { c in
                let p = PartID(id.element, id.number, table[c])
                func plays(_ s: KorgTree.Section, _ cv: ChordVariation?) -> Bool {
                    let mix = s.mix(c), end = cv?.length(old.style.ppq) ?? 0
                    return (0..<8).allSatisfy { i in
                        let want = cv?.tracks[i].notes.isEmpty ?? true ? nil : cv!.tracks[i]
                        guard let m = mix[i] else { return want == nil }
                        // The keyboard transposes from the original key, so that counts too.
                        return want.map { KorgStageClip.same($0, m.music) && $0.source == m.music.source && m.length <= end } ?? false
                    }
                }
                return (was.map { plays($0, old.style.parts[p]) } ?? true) && !plays(now, expected[p])
            }
        }.keys)
    }

    /// Tracks, with their chords, that played something else than is shown and now play something else again, or that did play what is
    /// shown and did not follow the edit. `wrongChords` leaves such chords out, so they have to be said.
    static func strays(_ old: KorgTree.Reading, _ new: KorgTree.Reading, _ expected: [PartID: ChordVariation], but set: Set<PartID> = []) -> [String] {
        old.sections.keys.sorted().flatMap { id -> [String] in
            guard !set.contains(id), let was = old.sections[id], let now = new.sections[id] else { return [] }
            return StyleTrack.allCases.compactMap { t in
                let i = t.rawValue
                func plays(_ m: (music: TrackData, length: Int)?, _ d: TrackData?) -> Bool {
                    guard let m, let d, !d.notes.isEmpty else { return m == nil && d?.notes.isEmpty ?? true }
                    return KorgStageClip.same(m.music, d) && m.music.source == d.source
                }
                let chords = was.table.indices.filter { c in
                    let p = PartID(id.element, id.number, was.table[c]), a = was.mix(c)[i], b = now.mix(c)[i]
                    if plays(a, old.style.parts[p]?.tracks[i]) { return !plays(b, expected[p]?.tracks[i]) }
                    return !plays(b, a?.music) || a?.length != b?.length
                }
                return chords.isEmpty ? nil : "\(id.title), \(t.title) (\(chords.map { KorgSet.chordTypes[$0] }.joined(separator: ", ")))"
            }
        }
    }

    /// Whether two chord variations play the same. One without notes is as good as none.
    static func same(_ a: ChordVariation?, _ b: ChordVariation?) -> Bool {
        guard let x = a, !x.isEmpty, let y = b, !y.isEmpty else { return (a?.isEmpty ?? true) && (b?.isEmpty ?? true) }
        return (x.bars, x.beats, x.beatUnit) == (y.bars, y.beats, y.beatUnit) && StyleTrack.allCases.allSatisfy { t in
            let m = x.tracks[t.rawValue], n = y.tracks[t.rawValue]
            // Controllers without notes count only if they were asked for: others may lie in a pattern that was not shown.
            return m.notes.isEmpty && n.notes.isEmpty && (m.controls.isEmpty || KorgStageClip.same(m, n)) || KorgStageClip.same(m, n) && m.source == n.source && Edit.values(m) == Edit.values(n)
        }
    }

    /// What the files say about each section: its name, its place and its role. The same in all files seen.
    static let scenes: [(id: PartID, name: String, number: Int, role: Int)] = [
        (PartID(.intro, 1), "Intro1", 1, 4), (PartID(.intro, 2), "Intro2", 2, 5), (PartID(.intro, 3), "CountIn", 3, 11),
        (PartID(.variation, 1), "Var1", 4, 0), (PartID(.variation, 2), "Var2", 5, 1), (PartID(.variation, 3), "Var3", 6, 2), (PartID(.variation, 4), "Var4", 7, 3),
        (PartID(.fill, 1), "Fill1", 8, 6), (PartID(.fill, 2), "Fill2", 9, 7), (PartID(.fill, 3), "Fill3", 10, 13), (PartID(.fill, 4), "Fill4", 11, 14),
        (PartID(.breakdown, 1), "Break", 12, 10), (PartID(.ending, 1), "End1", 13, 8), (PartID(.ending, 2), "End2", 14, 9), (PartID(.ending, 3), "End3", 15, 12),
    ]

    // MARK: Editing

    fileprivate struct Edit {
        var tree: KorgTree
        let first: KorgTree, reading: KorgTree.Reading, old: Style
        var new: Style, out = KorgStyleWriter.Output()
        let core: [Int], session: [Int]
        /// Sections in which all tracks are to share one Chord Table, with a pattern of their own for each chord variation.
        let level: Set<PartID>
        /// Sections in which an edited track takes all chords of its chord variation, also those on which it played something else than is shown.
        let wide: Set<PartID>
        /// What the reader should find afterwards.
        var expected: [PartID: ChordVariation] = [:], bpm: Double
        /// Chord Tables that were set here and differ from the file's. All tracks of such a section get the same one.
        var tables: [PartID: [Int]] = [:]
        /// The NTT and key ranges that were changed.
        var fits: [(id: PartID, track: Int, ntt: Int?, keys: [Int?]?)] = []
        private var late = 0, shortened = 0, lost = 0, restrummed: [String] = [], keptSource = Set<String>(), keptSound = Set<String>(), leftOut = Set<String>(), unheard: [String] = [], fresh: [PartID] = [], progressions = Set<PartID>(), hidden = [String: Int](), untabled = Set<String>(), newSounds = false
        /// How this file spells the roots of its original chords, and whether it uses numbers.
        private var roots: [Int: String] = [:], hasNumbers = false
        /// Controllers and other events that this style uses somewhere.
        private var used = Set<[UInt8]>()

        init(tree: KorgTree, reading: KorgTree.Reading, new: Style, core: [Int], session: [Int], wide: Set<PartID>, level: Set<PartID>) {
            self.tree = tree; first = tree; self.reading = reading; old = reading.style; self.new = new; self.core = core; self.session = session; self.wide = wide; self.level = level
            bpm = old.bpm; out.name = old.name
            for d in old.parts.values.flatMap(\.tracks) { used.formUnion(d.controls.compactMap(Self.kind)) }
            func walk(_ n: KorgTree.Node) {
                if n.name == "ClipDescription.xml" { for e in KorgTree.xml(n) ?? [] { if e.name.hasPrefix("CV"), let s = e.attributes["root"], let r = KorgTree.root(s) { roots[r] = s; if Int(s) != nil { hasNumbers = true } } } }
                n.children.forEach(walk)
            }
            tree.root.forEach(walk)
        }

        /// The controller, or the kind of another event.
        private static func kind(_ e: MIDIEvent) -> [UInt8]? { if case let .channel(s, a, _) = e.kind { s & 0xF0 == 0xB0 ? [0xB0, a] : [s & 0xF0] } else { nil } }
        static func values(_ d: TrackData) -> [Int?] { [d.bankMSB, d.bankLSB, d.program, d.volume, d.expression] }
        private mutating func change(_ s: String) { if !out.changed.contains(s) { out.changed.append(s) } }
        private func scene(_ id: PartID) -> KorgTree.Node? { reading.scenes[id].map { first[session + [$0]] } }
        private static func track(_ t: StyleTrack, in scene: KorgTree.Node) -> Int? { scene.children.firstIndex { $0.isBranch && KorgTree.tracks[KorgTree.bare($0.name)] == t } }

        mutating func run() {
            prepare()
            var added: [PartID] = []
            for e in PartID.Element.allCases {
                for n in 1...e.count {
                    let id = PartID(e, n), parts = (1...e.chordVariations).map { PartID(e, n, $0) }
                    if reading.strange.contains(id) {
                        // Such a section shows no notes, or only some, so nothing may be built on it.
                        if parts.contains(where: { p in
                            let a = old.parts[p], b = new.parts[p]
                            return (a == nil) != (b == nil) && !((a ?? b)!.isEmpty) || a.map { a in b.map { b in (a.bars, a.beats, a.beatUnit) != (b.bars, b.beats, b.beatUnit) || !zip(a.tracks, b.tracks).allSatisfy { KorgStageClip.same($0, $1) && ($0.notes.isEmpty || Self.values($0) == Self.values($1)) } } ?? false } ?? false
                        }) { out.problems.append("\(id.title) is stored in a way this app does not know, so changes to it can't be saved. Undo them, or clear it here.") }
                        for p in parts { if let cv = old.parts[p] { expected[p] = cv } }
                    } else if let place = reading.scenes[id] { section(id, parts, place) } else if parts.contains(where: { new.parts[$0]?.isEmpty == false }) { added.append(id) }
                }
            }
            for id in added { add(id) }
            tempo()
            name()
            notes()
        }

        /// Cuts what lies past the end, and leaves out what styles do not use, from everything that was edited.
        private mutating func prepare() {
            for p in new.parts.keys.sorted() {
                var cv = new.parts[p]!
                let was = old.parts[p], end = cv.length(new.ppq)
                if was == nil && cv.isEmpty { continue }
                // What was there from the start is left as it is, even where it goes past the end.
                let isResized = was?.bars != cv.bars, mine = cv.tracks.indices.filter { isResized || !KorgStageClip.same(cv.tracks[$0], was!.tracks[$0]) }
                var cut = cv
                cut.clip(new.ppq)
                for i in mine where cv.tracks[i].controls.contains(where: { $0.tick > end }) || cv.tracks[i].notes.contains(where: { $0.tick + $0.length > end }) {
                    late += cv.tracks[i].notes.count { $0.tick >= end } + cv.tracks[i].controls.count { $0.tick >= end }
                    shortened += cv.tracks[i].notes.count { $0.tick < end && $0.tick + $0.length > end }
                    cv.tracks[i] = cut.tracks[i]
                }
                for t in StyleTrack.allCases {
                    let i = t.rawValue, o = was?.tracks[i] ?? TrackData()
                    if cv.tracks[i].notes.contains(where: \.isNoise) { out.problems.append("\(p.name), \(t.title) holds RX noises, and how a .STG file marks them is not known. Delete them, or export a MIDI file.") }
                    if KorgStageClip.same(cv.tracks[i], o) { continue }
                    for n in cv.tracks[i].notes.indices { cv.tracks[i].notes[n].velocity = clamp(cv.tracks[i].notes[n].velocity, 1, 127); cv.tracks[i].notes[n].length = max(1, cv.tracks[i].notes[n].length) }
                    if KorgStageClip.same(cv.tracks[i], o) { continue }
                    let kept = cv.tracks[i].controls.filter { $0.isKept(by: .pa5x) || Self.kind($0).map(used.contains) ?? false }
                    if kept.count < cv.tracks[i].controls.count { leftOut.insert("\(p.name), \(t.title)"); cv.tracks[i].controls = kept }
                }
                if cv.bars > 32, was?.bars != cv.bars { out.problems.append("\(p.name) is longer than the 32 bars a Pa5X style can have.") }
                new.parts[p] = cv
            }
        }

        private mutating func section(_ id: PartID, _ parts: [PartID], _ place: Int) {
            let found = reading.sections[id]!, ppq = old.ppq, before = out.changed.count
            var scene = tree[session + [place]]
            /// By chord variation: what is there now, or nil where nothing is meant to be.
            let live = parts.map { p in new.parts[p].flatMap { old.parts[p] != nil || !$0.isEmpty ? $0 : nil } }
            let shape = found.empty
            if live.contains(where: { $0.map { ($0.beats, $0.beatUnit) != (shape.beats, shape.beatUnit) } ?? false }) {
                out.problems.append("The time signature of \(id.title) can't be changed in a .STG file by this app. Set it back to \(shape.beats)/\(shape.beatUnit), or export a MIDI file."); return
            }
            for (k, p) in parts.enumerated() { if let cv = live[k], !cv.isEmpty { expected[p] = cv } }
            guard let chosen = table(id, live, found.table) else { return }
            let isLevel = level.contains(id) || tables[id] != nil

            for t in StyleTrack.allCases {
                let i = t.rawValue, want = live.map { $0?.tracks[i] ?? TrackData() }, was = parts.map { old.parts[$0]?.tracks[i] ?? TrackData() }
                guard let at = Self.track(t, in: scene) else {
                    if want.contains(where: { !$0.notes.isEmpty || !$0.controls.isEmpty }) {
                        guard let made = clip(t, id, want, live, like: nil), insert(made, t, into: &scene) else { continue }
                        for k in parts.indices where !want[k].notes.isEmpty { change("\(parts[k].name), \(t.title)") }
                    } else if zip(want, was).contains(where: { Self.values($0) != Self.values($1) && $0.program != nil }) { keptSound.insert("\(id.title), \(t.title)") }
                    continue
                }
                guard let midi = scene.children[at].children.firstIndex(where: { $0.name == "Main.mid" }), let clip = try? KorgStageClip(scene.children[at].children[midi].bytes ?? []) else {
                    out.problems.append("\(id.title), \(t.title) is stored in an unknown way, so this style can't be saved."); continue
                }
                let about = scene.children[at].children.firstIndex { $0.name == "ClipDescription.xml" }
                var c = clip, text = KorgStageText(about.flatMap { scene.children[at].children[$0].bytes } ?? [])
                let isGuitar = text.value("Pattern", "type")?.lowercased() == "guitar"

                // How long each pattern has to be. One that is shorter than its chord variation stays so while the music fits.
                func length(_ k: Int) -> Int? {
                    let has = clip.length(k)
                    guard let cv = live[k] else { return has }
                    let full = cv.length(ppq), fits = has.map { h in want[k].notes.allSatisfy { $0.tick + $0.length <= h } && want[k].controls.allSatisfy { $0.tick <= h } } ?? false
                    guard let o = old.parts[parts[k]] else { return has == nil && want[k].notes.isEmpty && want[k].controls.isEmpty ? nil : full }
                    guard let h = has else { return want[k].notes.isEmpty && want[k].controls.isEmpty && found.links[k]?[i] == nil ? nil : full }
                    if found.links[k]?[i] != nil || was[k].notes.isEmpty && !want[k].notes.isEmpty { return full }
                    if o.bars != cv.bars { return h > (o.bars - 1) * o.barTicks(ppq) || h > full || !fits ? full : h }
                    return fits || KorgStageClip.same(want[k], was[k]) ? h : full
                }
                var own = Set<Int>(), linked = Set<Int>()
                for k in parts.indices {
                    if let j = found.links[k]?[i], let now = live[k] {
                        let sameLength = length(j) == clip.length(j) && now.bars == old.parts[parts[k]]!.bars || length(j) == now.length(ppq)
                        if KorgStageClip.same(want[k], want[j]), want[k].source == want[j].source, !want[k].notes.isEmpty, sameLength, !isLevel { linked.insert(k); continue }
                        own.insert(k); continue
                    }
                    if !KorgStageClip.same(want[k], was[k]) || length(k) != clip.length(k) { own.insert(k) }
                }
                for k in own.sorted() {
                    let place = "\(parts[k].name), \(t.title)", isNew = !KorgStageClip.same(want[k], was[k])
                    if isGuitar, !want[k].notes.isEmpty || !want[k].controls.isEmpty && !was[k].notes.isEmpty, !was.indices.contains(where: { KorgStageClip.same(was[$0], want[k]) && clip.length($0) == length(k) }), !strumming(want[k], was[k]) {
                        out.problems.append("\(place) is a Guitar Mode track on the keyboard, and this app can only save strumming that is made of commands the track had before. Undo the others, or clear the track."); continue
                    }
                    if isGuitar, !want[k].notes.isEmpty { restrummed.append(place) }
                    if !isGuitar, want[k].isGuitar, !want[k].notes.isEmpty, isNew {
                        out.problems.append("\(place) holds strumming commands, and this app can't put them where the original has no Guitar Mode track. Clear the track, or export a MIDI file."); continue
                    }
                    guard let n = length(k) else { continue }
                    // A pattern without notes can hold controllers that were not shown, because its chord variation is empty or shows another one.
                    if let there = found.tracks[i]?.patterns, there.indices.contains(k), there[k].notes.isEmpty, !there[k].controls.isEmpty, ![was[k], want[k]].contains(where: { KorgStageClip.inOrder($0.controls) == KorgStageClip.inOrder(there[k].controls) }) {
                        hidden[place] = there[k].controls.count
                    }
                    if k > 0, text.table == nil, !want[k].notes.isEmpty { untabled.insert(place) }
                    lost += c.set(k, want[k], length: n) { live[$0]?.length(ppq) }
                    change(place)
                }

                // The original chord of each pattern.
                if !t.isDrums {
                    for k in parts.indices where !want[k].notes.isEmpty && !linked.contains(k) {
                        if want[k].source == was[k].source, found.links[k]?[i] == nil, !was[k].notes.isEmpty { continue }
                        source(want[k].source, k, "\(parts[k].name), \(t.title)", parts[k], i, &text)
                    }
                }
                // Each chord has to find what the screen shows for it.
                // A chord on which this track played something else than is shown stays as it is.
                let patterns = found.tracks[i]?.patterns ?? []
                func asShown(_ pattern: Int, _ cv: Int) -> Bool {
                    let a = patterns.indices.contains(pattern - 1) ? patterns[pattern - 1] : TrackData(), b = was[cv - 1]
                    return a.notes.isEmpty && b.notes.isEmpty || KorgStageClip.same(a, b) && a.source == b.source
                }
                if tables[id] != nil, text.table == nil, want.contains(where: { !$0.notes.isEmpty }) {
                    out.problems.append("The Chord Table of \(id.title) can't be saved, because \(t.title) has none in this file that this app can read. Undo the change to the table, or clear that track."); continue
                }
                if !own.isEmpty || isLevel, chosen.count == KorgTree.chordNames.count, let table = text.table {
                    for (n, c) in chosen.enumerated() where table[n] != c && !linked.contains(c - 1) {
                        guard isLevel || (wide.contains(id) || asShown(table[n], c)) && (own.contains(c - 1) || want[c - 1].notes.isEmpty && want.indices.contains(table[n] - 1) && !want[table[n] - 1].notes.isEmpty) else { continue }
                        if text.set(KorgTree.chordNames[n], "cv", "\(c)") { change("Chord Table of \(id.title), \(t.title)") }
                    }
                }
                if !isGuitar { transpose(id, t, want, &text) }
                sounds(id, t, parts, live, want, was, &c)

                if c.bytes != scene.children[at].children[midi].bytes! { scene.children[at].children[midi].bytes = c.bytes }
                if let about, text.bytes != scene.children[at].children[about].bytes! { scene.children[at].children[about].bytes = text.bytes }
            }

            if isLevel, Set(found.tracks.values.compactMap(\.table)).count > 1 { out.notes.append("In \(id.title) the tracks had different Chord Tables. All of them now follow the one shown here" + (found.mixedTables ? ", so some chords can play another mix than in the original." : ".")) }
            for (k, p) in parts.enumerated() {
                let was = old.parts[p]
                if let was, !was.isEmpty, live[k]?.isEmpty ?? true {
                    change(p.name + (live[k] == nil ? " (deleted)" : " (cleared)"))
                    if tables[id] == nil ? found.used.contains(k + 1) : chosen.contains(k + 1), !chosen.isEmpty {
                        let chords = chosen.enumerated().filter { $0.element == k + 1 }.map { KorgSet.chordTypes[$0.offset] }
                        if !chords.isEmpty { unheard.append("\(p.name) (\(chords.joined(separator: ", ")))") }
                    }
                } else if was?.isEmpty ?? true, live[k]?.isEmpty == false {
                    change(p.name + " (new)")
                    if !chosen.contains(k + 1), !(chosen.isEmpty && k == 0) { fresh.append(p) }
                } else if let was, let now = live[k], was.bars != now.bars { change("Length of \(p.name)") }
            }
            if out.changed.count > before, scene.children.contains(where: { $0.name.lowercased().hasSuffix(".csc") }) { progressions.insert(id) }
            tree[session + [place]] = scene
        }

        /// The NTT and the key range. A track has one of each for all chord variations, so they are written only where those that play agree,
        /// and only with values that were seen. What is not written is named in a note.
        private mutating func transpose(_ id: PartID, _ t: StyleTrack, _ want: [TrackData], _ text: inout KorgStageText) {
            let playing = want.filter { !$0.notes.isEmpty && !$0.isDrumPattern && !$0.isGuitar }
            guard !t.isDrums, !playing.isEmpty, text.value("Pattern", "type")?.lowercased() != "drum" else { return }
            var ntt: Int?, keys: [Int?]?, made = text
            if let v = playing[0].ntt, playing.allSatisfy({ $0.ntt == v }), TrackData.nttChoices(t, isStage: true).contains(v), let old = text.value("NTT", "value"), let kind = text.value("NTR", "value"), [old, kind] != ["\(v % 32)", "\(v / 32)"],
               made.set("NTT", "value", "\(v % 32)"), made.set("NTR", "value", "\(v / 32)") {
                ntt = v; text = made; change("\(id.title), \(t.title) NTT")
            }
            if let l = playing[0].lowKey, let h = playing[0].highKey, l <= h, playing.allSatisfy({ $0.lowKey == l && $0.highKey == h }), text.value("KeyRange", "enabled") == "true",
               let low = text.value("KeyLow", "value"), let high = text.value("KeyHigh", "value"), [low, high] != ["\(l)", "\(h)"] {
                guard TrackData.lowKeys.contains(l), TrackData.highKeys.contains(h) else { out.problems.append(TrackData.farKeys(t, id)); return }
                made = text
                if made.set("KeyLow", "value", "\(l)"), made.set("KeyHigh", "value", "\(h)") { keys = [l, h]; text = made; change("\(id.title), \(t.title) key range") }
            }
            if ntt != nil || keys != nil { fits.append((id, t.rawValue, ntt, keys)) }
        }

        /// Whether strumming can be written: nothing but commands and controllers that this chord variation had before, only at other times.
        private func strumming(_ d: TrackData, _ o: TrackData) -> Bool {
            let had = Set(o.notes.map { [$0.key, $0.velocity] }), controls = o.controls.map(\.kind)
            func isKnown(_ e: MIDIEvent) -> Bool {
                guard case let .channel(s, a, b) = e.kind else { return false }
                // Letting go of a pedal or bend that the track uses is no new command.
                return controls.contains(e.kind) || Self.kind(e).map { k in (k == [0xB0, 64] && b == 0 || s & 0xF0 == 0xE0 && a == 0 && b == 64) && o.controls.contains { Self.kind($0) == k } } ?? false
            }
            return !o.notes.isEmpty && d.source == o.source && d.notes.allSatisfy { had.contains([$0.key, $0.velocity]) } && d.controls.allSatisfy(isKnown)
        }

        /// The Chord Table a section is to have: the one set here, or else the file's. Nil if it can't be saved.
        private mutating func table(_ id: PartID, _ live: [ChordVariation?], _ there: [Int]) -> [Int]? {
            guard var want = new.chordTables?[id], want != there, live.contains(where: { $0?.isEmpty == false }) else { return there }
            // An older bank's table stops before the last two chords.
            if want.count < KorgTree.chordNames.count { want += there.count == KorgTree.chordNames.count ? there[want.count...] : [Int](repeating: want[0], count: KorgTree.chordNames.count - want.count)[...] }
            // Without a table, chord variation 1 plays every chord.
            if want == there || there.isEmpty && Set(want) == [1] { return there }
            let silent = Set(want).filter { n in !live.indices.contains(n - 1) || live[n - 1]?.isEmpty != false }.sorted()
            if !silent.isEmpty { out.problems.append("The Chord Table of \(id.title) gives chords to chord variation\(silent.count == 1 ? "" : "s") \(silent.map(String.init).joined(separator: ", ")), which \(silent.count == 1 ? "has" : "have") no notes. Choose another one for them."); return nil }
            tables[id] = want
            return want
        }

        private mutating func source(_ s: SourceChord?, _ k: Int, _ place: String, _ part: PartID, _ i: Int, _ text: inout KorgStageText) {
            let there = text.originalChord(k + 1).flatMap { c in KorgTree.root(c.root).flatMap { r in KorgTree.chordNames.firstIndex(of: c.type).map { SourceChord(root: r, type: KorgSet.chordTypes[$0]) } } }
            guard let s else {
                if text.originalChord(k + 1) != nil { keptSource.insert(place); expected[part]!.tracks[i].source = there }
                return
            }
            if s == there { return }
            let pitch = (s.root % 12 + 12) % 12
            guard let type = KorgSet.chordTypes.firstIndex(of: s.type) else { out.problems.append("A Pa5X style has no chord type “\(s.type)”. Choose another key and chord for \(place)."); return }
            guard let root = roots[pitch] ?? (hasNumbers ? String(pitch) : [0: "C", 2: "D", 4: "E", 5: "F", 7: "G", 9: "A", 11: "B"][pitch]) else {
                out.problems.append("\(place) was recorded in \(s.name), and how a .STG file spells that key is not known. Choose one without a sharp or flat if it is right, or export a MIDI file."); return
            }
            expected[part]!.tracks[i].source = SourceChord(root: pitch, type: s.type)
            if text.setOriginalChord(k + 1, root, KorgTree.chordNames[type]) { change("Key and chord of \(place)") } else { out.problems.append("The key and chord of \(place) can't be saved, because this file has no known place for them.") }
        }

        /// One sound, volume and expression for each track of a section, shared by its chord variations.
        private mutating func sounds(_ id: PartID, _ t: StyleTrack, _ parts: [PartID], _ live: [ChordVariation?], _ want: [TrackData], _ was: [TrackData], _ c: inout KorgStageClip) {
            let cvs = parts.indices.filter { live[$0] != nil && (old.parts[parts[$0]] != nil || !want[$0].notes.isEmpty) }
            for (what, get, controllers) in [("sound", { [$0.bankMSB, $0.bankLSB, $0.program] }, [0, 32, nil]), ("volume", { [$0.volume] }, [7]), ("expression", { [$0.expression] }, [11])] as [(String, (TrackData) -> [Int?], [UInt8?])] {
                let now = get(c.setup), asked = cvs.filter { get(want[$0]) != now }, full = asked.filter { !get(want[$0]).contains(nil) }, values = Set(full.map { get(want[$0]) })
                if asked.contains(where: { !full.contains($0) && !want[$0].notes.isEmpty }) { keptSound.insert("\(id.title), \(t.title)") }
                if values.count > 1 { out.problems.append("Give \(t.title) the same \(what) in all chord variations of \(id.title), because a .STG file has one for the whole section."); continue }
                if let v = values.first {
                    for (n, x) in zip(controllers, v) { c.setUp(n, x!) }
                    change("\(id.title), \(t.title) \(what)")
                    if what == "sound" { newSounds = true }
                    if full.count < cvs.count { out.notes.append("The new \(what) of \(t.title) goes to all chord variations of \(id.title), because a .STG file has one for the whole section.") }
                }
            }
            let d = c.setup
            for p in parts where expected[p] != nil {
                expected[p]!.tracks[t.rawValue].bankMSB = d.bankMSB; expected[p]!.tracks[t.rawValue].bankLSB = d.bankLSB; expected[p]!.tracks[t.rawValue].program = d.program
                expected[p]!.tracks[t.rawValue].volume = d.volume; expected[p]!.tracks[t.rawValue].expression = d.expression
            }
        }

        /// The section whose settings suit a new pattern best: the one the music was copied from, or else one of the same kind.
        private func model(_ t: StyleTrack, _ id: PartID, _ want: [TrackData], _ shape: ChordVariation, like: PartID?) -> PartID? {
            let found = reading.scenes.keys.sorted().filter { p in
                let e = reading.sections[p]!.empty
                return (e.beats, e.beatUnit) == (shape.beats, shape.beatUnit) && scene(p).flatMap { Self.track(t, in: $0) } != nil
            }
            // One with a Chord Table goes first, because without it a new track would play on every chord.
            let tabled = found.filter { reading.sections[$0]!.tracks[t.rawValue]?.table != nil }, all = tabled.isEmpty ? found : tabled
            func holds(_ p: PartID) -> Bool { (1...p.element.chordVariations).contains { n in old.parts[PartID(p.element, p.number, n)].map { cv in want.contains { !$0.notes.isEmpty && KorgStageClip.same($0, cv.tracks[t.rawValue]) } } ?? false } }
            return like.flatMap { l in all.first { $0 == l && holds($0) } } ?? all.first(where: holds) ?? all.first { $0 == like } ?? all.first { $0.element == id.element } ?? all.first
        }

        /// A track for a section that has none, built like one that the same file has elsewhere.
        private mutating func clip(_ t: StyleTrack, _ id: PartID, _ want: [TrackData], _ live: [ChordVariation?], like: PartID?) -> KorgTree.Node? {
            let shape = live.compactMap { $0 }.first!, played = want.indices.filter { !want[$0].notes.isEmpty || !want[$0].controls.isEmpty }
            guard let from = model(t, id, want, shape, like: like), let theirs = scene(from), let at = Self.track(t, in: theirs), var node = Optional(theirs.children[at]),
                  let midi = node.children.firstIndex(where: { $0.name == "Main.mid" }), let about = node.children.firstIndex(where: { $0.name == "ClipDescription.xml" }), var c = try? KorgStageClip(node.children[midi].bytes ?? []) else {
                out.problems.append("\(id.title) can't get a \(t.title) track, because no other section in \(shape.beats)/\(shape.beatUnit) of this style has one that shows how it is stored. Clear it here, or export a MIDI file."); return nil
            }
            var text = KorgStageText(node.children[about].bytes ?? [])
            let isGuitar = text.value("Pattern", "type")?.lowercased() == "guitar"
            c.tracks = [c.tracks[0]]
            if text.table == nil, played.contains(where: { $0 > 0 }) || live.count(where: { $0?.isEmpty == false }) > 1 || Set(reading.sections[id]?.table ?? []).count > 1 {
                out.problems.append("\(id.title) can't get a \(t.title) track, because no \(t.title) track of this style has a Chord Table that could say which chords play it. Clear it here, or export a MIDI file."); return nil
            }
            for k in played {
                let place = "\(PartID(id.element, id.number, k + 1).name), \(t.title)"
                let source = (1...from.element.chordVariations).contains { old.parts[PartID(from.element, from.number, $0)].map { KorgStageClip.same($0.tracks[t.rawValue], want[k]) } ?? false }
                if isGuitar || want[k].isGuitar, !(isGuitar && source) { out.problems.append("\(place) and Guitar Mode do not go together in this file. Clear the track, or export a MIDI file."); return nil }
                lost += c.set(k, want[k], length: live[k]!.length(new.ppq)) { live[$0]?.length(old.ppq) }
            }
            text.clearOriginalChords()
            if !t.isDrums { for k in played { source(want[k].source, k, "\(PartID(id.element, id.number, k + 1).name), \(t.title)", PartID(id.element, id.number, k + 1), t.rawValue, &text) } }
            // In a section that was there the chords go where they go now. In a new one, where the screen says.
            if text.table != nil {
                let there = tables[id] ?? reading.sections[id]?.table ?? [], first = (live.firstIndex { $0?.isEmpty == false } ?? 0) + 1
                for (n, chord) in KorgTree.chordNames.enumerated() {
                    let cv = there.indices.contains(n) ? there[n] : (live.firstIndex { $0?.isEmpty == false && $0!.chords.contains(KorgSet.chordTypes[n]) }).map { $0 + 1 } ?? first
                    text.set(chord, "cv", "\(cv)")
                }
            }
            if !isGuitar { transpose(id, t, want, &text) }
            if from.element != id.element {
                // Variations repeat and the others do not, in all files seen.
                let turns = id.element == .variation ? "-1" : "0"
                text.set("Loop", "number", turns); text.set("Loop", "length", turns)
                let near = reading.scenes.keys.sorted().first { $0.element == id.element }.flatMap(scene)?.children.first { $0.isBranch && KorgTree.tracks[KorgTree.bare($0.name)] != nil }?.child("ClipDescription.xml")?.bytes.map(KorgStageText.init)
                let usual = [PartID.Element.variation: ("4", "2"), .intro: ("4", "2"), .fill: ("1", "3"), .breakdown: ("1", "3"), .ending: ("1", "2")][id.element]!
                text.set("Sync", "start", near?.value("Sync", "start") ?? usual.0); text.set("Sync", "sync", near?.value("Sync", "sync") ?? usual.1)
            }
            sounds(id, t, live.indices.map { PartID(id.element, id.number, $0 + 1) }, live, want, want.map { _ in TrackData() }, &c)
            node.children[midi].bytes = c.bytes; node.children[about].bytes = text.bytes
            out.notes.append("\(t.title) is new in \(id.title). Its other settings are those it has in \(from.title).")
            return node
        }

        /// Puts a track in its place in a section, and in the section's list.
        private mutating func insert(_ clip: KorgTree.Node, _ t: StyleTrack, into scene: inout KorgTree.Node) -> Bool {
            func number(_ n: KorgTree.Node) -> Int { KorgTree.tracks[KorgTree.bare(n.name)].map { $0.rawValue + 1 } ?? 99 }
            let at = scene.children.firstIndex { number($0) > t.rawValue + 1 } ?? scene.children.count
            scene.children.insert(clip, at: at)
            guard let i = scene.children.firstIndex(where: { $0.name == "SceneDescription.xml" }), var text = scene.children[i].bytes.map(KorgStageText.init),
                  text.addResource("<RESOURCE name=\"\(KorgStageText.escaped(clip.name))\" type=\"PadClip\" track=\"\(t.rawValue + 1)\"/>", number: t.rawValue + 1, by: "track", check: { name, n, _ in KorgTree.tracks[KorgTree.bare(name)].map { $0.rawValue + 1 == n } ?? (n > 8) }) else {
                out.problems.append("\(t.title) can't be added to a section, because the section's list of tracks is of an unknown kind."); return false
            }
            scene.children[i].bytes = text.bytes
            return true
        }

        /// A section the file does not have, built like one it has.
        private mutating func add(_ id: PartID) {
            let parts = (1...id.element.chordVariations).map { PartID(id.element, id.number, $0) }, live = parts.map { p in new.parts[p].flatMap { $0.isEmpty ? nil : $0 } }, all = live.compactMap { $0 }, shape = all[0]
            guard all.allSatisfy({ ($0.beats, $0.beatUnit) == (shape.beats, shape.beatUnit) }) else { out.problems.append("Give all chord variations of \(id.title) the same time signature, because a .STG file has one for the whole section."); return }
            for (k, p) in parts.enumerated() { if let cv = live[k] { expected[p] = cv } }
            guard table(id, live, []) != nil else { return }
            let played = StyleTrack.allCases.filter { t in all.contains { !$0.tracks[t.rawValue].notes.isEmpty || !$0.tracks[t.rawValue].controls.isEmpty } }
            guard let from = played.compactMap({ t in model(t, id, live.map { $0?.tracks[t.rawValue] ?? TrackData() }, shape, like: nil) }).first, var made = scene(from),
                  let about = made.child("SceneDescription.xml")?.bytes, let mine = KorgStageWriter.scenes.first(where: { $0.id == id }) else {
                out.problems.append("\(id.title) can't be added, because this style has no section in \(shape.beats)/\(shape.beatUnit) that shows how one is stored. Delete it here, or export a MIDI file."); return
            }
            var text = KorgStageText(about)
            text.removeResources()
            made.raw = Array("\(mine.name).scn".utf8); made.children = [.leaf("SceneDescription.xml", text.bytes)]
            for t in played {
                guard let c = clip(t, id, live.map { $0?.tracks[t.rawValue] ?? TrackData() }, live, like: from), insert(c, t, into: &made) else { return }
            }
            guard let list = tree[session].children.firstIndex(where: { $0.name == "SessionDescription.xml" }), var index = tree[session].children[list].bytes.map(KorgStageText.init),
                  index.addResource("<RESOURCE scenenum=\"\(mine.number)\" role=\"\(mine.role)\" name=\"\(mine.name).scn\"/>", number: mine.number, by: "scenenum", check: { name, n, line in
                      KorgStageWriter.scenes.contains { $0.name + ".scn" == name && $0.number == n && line.contains("role=\"\($0.role)\"") }
                  }) else { out.problems.append("\(id.title) can't be added, because the style's list of sections is of an unknown kind. Delete it here, or export a MIDI file."); return }
            tree[session].children[list].bytes = index.bytes
            func number(_ n: KorgTree.Node) -> Int { KorgStageWriter.scenes.first { $0.name + ".scn" == n.name }?.number ?? 99 }
            let at = tree[session].children.firstIndex { number($0) > mine.number } ?? tree[session].children.count
            tree[session].children.insert(made, at: at)
            for (k, p) in parts.enumerated() where live[k] != nil { change(p.name + " (new)"); if k > 0, live[k]!.chords.isEmpty { fresh.append(p) } }
            if scene(from)!.children.contains(where: { $0.name.lowercased().hasSuffix(".csc") }) { out.notes.append("The chord progression of \(from.title) is not copied to \(id.title). Enter it on the keyboard, in the Chords track.") }
        }

        // MARK: The style as a whole

        private mutating func tempo() {
            guard new.bpm != old.bpm || new.tempoUnknown != old.tempoUnknown else { return }
            let want = Int(new.bpm.rounded())
            guard let stage = tree.root.firstIndex(where: { $0.name == "StageDescription.xml" }), var text = tree.root[stage].bytes.map(KorgStageText.init), old.tempoUnknown != true,
                  let was = text.value("Tempo", "value").flatMap(Double.init), was > 1000 else {
                out.notes.append("The new tempo is not saved, because the place of the tempo in this file is not known. Set it on the keyboard."); return
            }
            guard (30...250).contains(want) else { out.problems.append("Set a tempo from 30 to 250 BPM."); return }
            if Double(want) != new.bpm { out.notes.append("The tempo is saved as \(want) BPM, because a .STG file also holds it as a whole number.") }
            let us = 60_000_000 / want
            guard us != Int(was) else { return }
            text.set("Tempo", "value", "\(us)")
            tree.root[stage].bytes = text.bytes
            bpm = (60_000_000 / Double(us) * 100).rounded() / 100
            // The style repeats it in its description and in the set-up bar of every pattern.
            var others = false
            var style = tree[core]
            if let i = style.children.firstIndex(where: { $0.name == "ClipDescription.xml" }), var t = style.children[i].bytes.map(KorgStageText.init) { if t.set("Tempo", "bpm", "\(want)") { style.children[i].bytes = t.bytes } else { others = true } }
            func walk(_ n: inout KorgTree.Node) {
                for i in n.children.indices {
                    if n.children[i].name == "Main.mid", let b = n.children[i].bytes, var c = try? KorgStageClip(b) { if !c.setTempo(Int(was), us) { others = true }; if c.bytes != b { n.children[i].bytes = c.bytes } } else { walk(&n.children[i]) }
                }
            }
            walk(&style)
            tree[core] = style
            if others { out.notes.append("Some patterns of the original hold a tempo of their own, which stays. Check the tempo on the keyboard.") }
            change("Tempo")
        }

        private mutating func name() {
            guard new.name != old.name else { return }
            let name = String(asciiFold(new.name.trimmingCharacters(in: .whitespaces)).prefix(KorgStageWriter.longestName)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { out.problems.append("Give the style a name."); return }
            guard name != old.name else { return }
            let parent = Array(core.dropLast()), before = first[core].name, ending = before.dropFirst(old.name.count)
            guard !parent.isEmpty, let list = tree[parent].children.firstIndex(where: { $0.name == "SceneDescription.xml" }), var text = tree[parent].children[list].bytes.map(KorgStageText.init),
                  text.rename(first[core].raw, name + ending) else {
                out.problems.append("The name can't be changed, because this file lists it in an unknown way. Call the style “\(old.name)” again."); return
            }
            tree[parent].children[list].bytes = text.bytes
            tree[core].raw = Array((name + ending).utf8)
            if name != new.name { out.notes.append("The style is named “\(name)” in the file, in plain letters and at most \(KorgStageWriter.longestName) of them.") }
            out.name = name
            change("Name")
        }

        private mutating func notes() {
            func say(_ list: some Collection<String>, _ text: (String) -> String) { if !list.isEmpty { out.notes.append(text(list.sorted().joined(separator: "; "))) } }
            if late > 0 { out.notes.append("\(late) event\(late == 1 ? "" : "s") past the last bar \(late == 1 ? "is" : "are") left out. Add bars to keep \(late == 1 ? "it" : "them").") }
            if shortened > 0 { out.notes.append("\(shortened) note\(shortened == 1 ? " rings" : "s ring") past the last bar and \(shortened == 1 ? "ends" : "end") with it.") }
            if lost > 0 { out.notes.append("\(lost) event\(lost == 1 ? "" : "s") that this app does not know lay beyond the new end of a pattern and \(lost == 1 ? "is" : "are") left out.") }
            if !hidden.isEmpty {
                let n = hidden.values.reduce(0, +)
                out.notes.append("\(n) controller\(n == 1 ? "" : "s") of the original in patterns without notes, which \(n == 1 ? "was" : "were") not shown here, \(n == 1 ? "is" : "are") replaced by what you see: \(hidden.keys.sorted().joined(separator: "; ")).")
            }
            say(untabled) { "The file has no Chord Table this app can read for these tracks, so the keyboard may play their chord variation 1 on every chord and never these edits: \($0)." }
            say(restrummed) { "The strumming was moved, cut or repeated on the Guitar Mode track of \($0). It has only commands that were there before, but whether the keyboard's guitar plays them well in their new places can only be heard there." }
            say(leftOut) { "Controllers that Pa5X styles do not use were left out of \($0)." }
            say(keptSource) { "The original key and chord stays on \($0), where none is chosen here." }
            say(keptSound) { "Not saved is the sound, volume or expression of \($0), because the track has no pattern there or a number is missing here." }
            say(unheard) { "These are empty now, and some chords still choose them, so the keyboard is silent on those chords: \($0). Change the Chord Table if that is not wanted." }
            say(fresh.map(\.name)) { "New: \($0). Choose the chords that play them in the Chord Table, or they may stay silent." }
            say(progressions.map(\.title)) { "The chord progression in the Chords track of \($0) stays as it was. Check that it still fits." }
            if newSounds { out.notes.append("Effects that the original adds to a track's sound stay as they were, also under a new sound.") }
            if expected.values.contains(where: { $0.tracks.contains { !$0.notes.isEmpty && $0.own == nil && $0.usesUserSound } }) { out.notes.append("Some tracks play sounds that a user loaded. Those sounds are not in this file. They must be in the same places on the keyboard, or other sounds are heard.") }
            out.notes += new.ownSoundNotes()
        }
    }
}

private extension KorgStageText {
    /// Changes the one place that names this node.
    mutating func rename(_ from: [UInt8], _ to: String) -> Bool {
        let old = String(bytes: from, encoding: .isoLatin1) ?? "", m = find("<RESOURCE(?=\\s)[^<>]*?\\sname\\s*=\\s*(?:\"([^\"<]*)\"|'([^'<]*)')")
        let hit = m.filter { [old, Self.escaped(old)].contains(part($0, 1) + part($0, 2)) }
        guard hit.count == 1 else { return false }
        replace(hit[0].range(at: hit[0].range(at: 1).location == NSNotFound ? 2 : 1), Self.escaped(to))
        return true
    }
}

// MARK: - At the keyboard

public extension KorgStageWriter {
    /// How to try the file without loading it, and then how to keep it. From the chapters on using resources from the drives and on
    /// saving a style in Korg's Pa5X manual.
    static func steps() -> [String] {
        ["Make a backup first. Press FILE, touch Internal, choose Save from the page menu, and save everything into a new .KST folder.",
         "Copy the .STG file into an ordinary folder on a USB stick formatted as FAT32, not into a .KST folder, and plug the stick into the keyboard.",
         "Go to Home > Main and touch the name of the style. In the Select window touch Drives, choose the stick, open the folder and touch the style. It plays from the stick, and nothing in the memory changes.",
         "Play every section and chord variation, and compare them with the original. If anything is wrong, or the keyboard refuses the file, stop here and import the MIDI file instead.",
         "To keep it, choose Save Style from the page menu. Give it a name that is not in use, touch To, and open a User folder. Do not touch a style in that folder, because it would be replaced. Press EXIT, then touch Save."]
    }

    /// The keyboard notes that go beside the file.
    static func sheet(_ out: KorgStyleWriter.Output, for style: Style) -> String {
        var s = ["\(style.name): keyboard notes for Pa5X", "Written by Arranger Bench", "", "READ FIRST", warning, "", "TRY IT, THEN KEEP IT"] + steps().enumerated().map { "\($0 + 1). \($1)" }
        s += ["", "CHANGED"] + (out.changed.isEmpty ? ["Nothing. This is the original style, byte for byte."] : out.changed.map { "- " + $0 })
        s += ["", "Everything else is as it was in the original file, including what this app does not show, such as effects, Keyboard Sets and Pads." + (out.notes.isEmpty ? "" : " Exceptions are named under CHECK.")]
        if !out.notes.isEmpty { s += ["", "CHECK"] + out.notes.map { "- " + $0 } }
        return s.joined(separator: "\n") + "\n"
    }
}
