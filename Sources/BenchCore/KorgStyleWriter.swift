import Foundation

// Writes a style that was opened from a .STY bank back into Korg's own format. The original bytes are kept, and only what was
// edited is made anew, so everything this app does not understand stays as the keyboard wrote it. What is known about the
// format, and how it was checked, is in docs/KORG-STY-FORMAT.md.

/// The bytes one style came from: a bank of its own, with every block as it was found. It travels with the style and its project.
public struct KorgStyleSource: Equatable, Sendable, Codable {
    /// The bank's file name on the keyboard, such as USER01.STY.
    public let file: String
    let bank: Data

    /// `index` counts the styles only, as `KorgSet.readStyles` does.
    public init(bank data: Data, file: String, index: Int) throws {
        var b = try KorgBank(data)
        let styles = b.entries.indices.filter { b.entries[$0].kind == 2 }
        guard styles.indices.contains(index) else { throw FormatError("The bank does not hold this style.") }
        let one = b.entries[styles[index]]
        guard let settings = b.entries.firstIndex(where: { $0.kind == 7 && $0.slot == one.slot }) else { throw FormatError("The bank holds no settings for this style.") }
        b.entries = [styles[index], settings].sorted().map { b.entries[$0] }
        bank = b.data()
        self.file = KorgBank.fileName(file, bank: one.slot >> 8)
    }

    /// A project can be damaged, or made by someone else, and the name becomes part of a path. So it is checked again here.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bank = try c.decode(Data.self, forKey: .bank)
        file = KorgBank.fileName(try c.decode(String.self, forKey: .file), bank: (try? KorgBank(bank))?.entries.first.map { $0.slot >> 8 } ?? 17)
    }

    /// Where the bank has a Guitar Mode track, also one without notes.
    public var guitarTracks: [PartID: Set<StyleTrack>] {
        (try? facts())?.strums.mapValues { Set($0.keys) } ?? [:]
    }

    /// The models the file names, each once. Nil stands for a code that is not known here.
    private var models: [KeyboardModel?] {
        guard let e = try? KorgBank(bank).entries.first(where: { $0.kind == 2 }), let text = e.field(6).map({ String(decoding: $0.filter { $0 != 0 }, as: UTF8.self) }), !text.isEmpty else { return [] }
        let codes: [String: KeyboardModel] = ["Z110A": .pa4x, "Z111A": .pa700, "Z113A": .pa700, "Z112A": .pa1000]
        return text.components(separatedBy: " // ").map { codes[String($0.prefix(5))] }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// The model that saved the style last, if the file names only one and its code is known.
    public var savedBy: KeyboardModel? { models.count == 1 ? models[0] : nil }
    /// What the file says about that, in the words used on screen.
    public var savedByLine: String {
        let all = models, known = all.compactMap { $0?.rawValue }
        if all.isEmpty { return "The file does not say which model saved this style." }
        if all.count == 1 { return known.first.map { "The file says that a \($0) saved this style last." } ?? "The file names a model that this app does not know." }
        return "The file names more than one model\(known.count == all.count ? " (\(known.joined(separator: ", ")))" : ""), and this app can't tell which of them saved this style last."
    }
}

/// The container of a bank: a table of contents and one block for each entry.
struct KorgBank {
    struct Entry {
        /// The entry as it stands in the table of contents, with its length and checksum where the table has them.
        var toc: [UInt8]
        var tag: Int, body: [UInt8], long: Bool

        /// Where the fields of a long entry lie.
        private var fields: [Int: Range<Int>] {
            var out: [Int: Range<Int>] = [:], r = ByteReader(Array(toc.dropFirst(2)))
            for _ in 0..<((try? r.be16()) ?? 0) { if let id = try? r.be16(), let n = try? r.be16(), (try? r.skip(n)) != nil { out[id] = (r.pos + 2 - n)..<(r.pos + 2) } }
            return out
        }
        private func place(_ id: Int) -> Range<Int>? { long ? fields[id] : [0: 18..<24, 2: 0..<18][id] }
        func field(_ id: Int) -> [UInt8]? { place(id).map { Array(toc[$0]) } }
        var kind: Int { Int(field(0)?.first ?? 0) }
        var slot: Int { field(0).map { $0.count > 2 ? Int($0[1]) << 8 | Int($0[2]) : -1 } ?? -1 }
        var name: [UInt8] {
            get { field(2) ?? [] }
            set {
                guard let at = place(2) else { return }
                toc.replaceSubrange(at, with: Array((newValue + [UInt8](repeating: 0, count: at.count)).prefix(at.count - 1)) + [0])
                if long { toc.replaceSubrange((toc.count - 4)..., with: KorgBank.checksum(toc.dropLast(4))) }
            }
        }
    }
    var head: [UInt8], tocTag: Int, entries: [Entry]

    /// Throws unless `data()` gives the very same bytes back, so nothing in the file is lost without a word.
    init(_ data: Data) throws {
        let list = try KorgSet.container(data)
        var r = ByteReader(data)
        try r.skip(8)
        let all = try KorgSet.chunks(Array(try r.take(r.remaining)))
        head = all[0].body; tocTag = all[1].tag; entries = []
        var t = ByteReader(all[1].body)
        for (i, c) in all[2..<(2 + list.count)].enumerated() {
            let long = tocTag != 0x0500_0018, start = t.pos
            if long { try t.skip(try t.be16()) } else { try t.skip(24) }
            let e = Entry(toc: Array(t.bytes[start..<t.pos]), tag: c.tag, body: c.body, long: long)
            guard e.kind == list[i].kind, e.slot == list[i].slot, !long || Array(e.toc.suffix(4)) == Self.checksum(e.toc.dropLast(4)) else { throw Self.unknown }
            entries.append(e)
        }
        guard self.data() == data else { throw Self.unknown }
    }
    static let unknown = FormatError("This bank is not laid out like the ones this app knows, so it can't be saved safely.")

    func data() -> Data {
        var out = Self.chunk(0x0200_0018, head), places = [8 + out.count]
        out += Self.chunk(tocTag, entries.flatMap(\.toc))
        for e in entries { places.append(8 + out.count); out += Self.chunk(e.tag, e.body) }
        out += Self.chunk(0xFE00_0018, Array("KBEG".utf8) + places.flatMap(Self.be32) + Array("KEND".utf8) + Self.be32(places.count))
        return Data(Self.chunk(0x0100_0114, out))
    }

    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 255), UInt8(v & 255)] }
    static func be32(_ v: Int) -> [UInt8] { be16(v >> 16) + be16(v) }
    static func chunk(_ tag: Int, _ body: [UInt8]) -> [UInt8] { be32(tag) + be32(body.count) + body }

    /// The last 4 bytes of a long entry: a CRC over the rest of it, high bit first, with the polynomial EDB88320 and no start value.
    static func checksum(_ b: some Sequence<UInt8>) -> [UInt8] {
        be32(Int(b.reduce(UInt32(0)) { c, x in (0..<8).reduce(c ^ UInt32(x) << 24) { c, _ in c << 1 ^ (c >> 31 == 1 ? 0xEDB8_8320 : 0) } }))
    }

    /// The file's own name if a keyboard could have given it, or else the usual one for the bank number inside. The two need not
    /// agree: a Pa600 saved a FAVORITE01.STY that holds the number of FAVORITE06.STY.
    static func fileName(_ file: String, bank: Int) -> String {
        let stem = (file as NSString).deletingPathExtension.uppercased(), n = Int(stem.suffix(2)) ?? 0
        if n > 0, ["BANK", "USER", "FAVORITE"].contains(where: { stem == $0 + String(format: "%02d", n) }) { return stem + ".STY" }
        let (word, first) = bank < 17 ? ("BANK", 0) : bank < 20 ? ("USER", 17) : ("FAVORITE", 20)
        return word + String(format: "%02d", bank - first + 1) + ".STY"
    }

    /// OC31, using only the kinds of steps found in Korg's own files: 4 or more bytes as they are, then copies, with up to 3 loose
    /// bytes tied to the copy before them.
    static func pack(_ raw: [UInt8]) -> [UInt8] {
        var out = Array("OC31".utf8) + be32(raw.count).reversed(), i = 0, start = 0, tail: Int?
        var last: [Int: Int] = [:], before = [Int](repeating: -1, count: raw.count)
        func note(_ p: Int) {
            guard p + 3 <= raw.count else { return }
            let key = Int(raw[p]) << 16 | Int(raw[p + 1]) << 8 | Int(raw[p + 2])
            before[p] = last[key] ?? -1; last[key] = p
        }
        func literals(_ end: Int) {
            while start < end {
                let n = min(end - start, 65535)
                out += n > 3 && n < 18 ? [UInt8(n - 2)] : n > 17 && n < 274 ? [0, UInt8(n - 18)] : [1] + be16(n)
                out += raw[start..<(start + n)]; start += n
            }
        }
        while i < raw.count {
            note(i)
            var best = (length: 0, distance: 0), from = before[i], tries = 0
            // A stream starts with at least 4 bytes as they are.
            while i >= 4, from >= 0, i - from <= 49_119, tries < 32 {
                var n = 0
                while i + n < raw.count, n < 65535, raw[from + n] == raw[i + n] { n += 1 }
                if n > best.length, n > 3 || n == 3 && i - from <= 2048 { best = (n, i - from) }
                from = before[from]; tries += 1
            }
            guard best.length > 0 else { i += 1; continue }
            if let t = tail, (1...3).contains(i - start) { out[t] |= UInt8(i - start); out += raw[start..<i] } else { literals(i) }
            let (n, d) = best
            if n < 9, d <= 2048 { out += [UInt8((n - 1) << 5 | (d - 1) >> 6), UInt8((d - 1) & 63) << 2] } else {
                let far = d > 16384, x = far ? d - 16385 : d - 1, op = far ? 0x10 | (x >> 14) << 3 : 0x20, short = far ? 9 : 33
                out += n <= short ? [UInt8(op | (n - 2))] : n <= short + 256 ? [UInt8(op), UInt8(n - short - 1)] : [UInt8(op | 1)] + be16(n)
                out += [UInt8(x >> 6 & 255), UInt8(x & 63) << 2]
            }
            tail = out.count - 1
            for p in (i + 1)..<(i + n) { note(p) }
            i += n; start = i
        }
        literals(raw.count)
        return out + [1, 0, 0, raw.reduce(0, ^)]
    }
}

/// A style's blocks, with the parts that may change taken apart.
struct KorgStyleTree {
    struct Slot { var kind: Int, track: Int, phrase: Int }
    struct Arrangement { var length: Int, events: [(tick: Int, meta: [UInt8])], slots: [Slot] }
    struct Element { var id: PartID, blocks: [KorgSet.Chunk], numbers: [Int], variations: [Arrangement] }
    var tag: Int, head: KorgSet.Chunk, phrases: [KorgSet.Chunk], elements: [Element]
    var version: Int { tag >> 16 & 255 }

    /// Throws unless `bytes()` gives the same bytes back. `KorgSet.style` has checked the structure before.
    init(_ raw: [UInt8]) throws {
        let root = try KorgSet.chunks(raw)[0], top = try KorgSet.chunks(root.body), pool = try KorgSet.chunks(top[1].body)
        tag = root.tag; head = top[0]; phrases = Array(pool.dropFirst()); elements = []
        var list = ByteReader(pool[0].body), h = ByteReader(head.body), budget = KorgSet.Budget(unpacked: 0, events: KorgSet.maxEvents)
        try list.skip(4)
        try h.skip(Int(try h.u8()) + 3)
        let present = try h.be16()
        let ids = tag >> 16 & 255 < 5 ? KorgSet.elements.indices.filter { present >> $0 & 1 == 1 }.map { KorgSet.elements[$0] } : KorgSet.elements
        for (id, c) in zip(ids, top[2...]) {
            let blocks = try KorgSet.chunks(c.body)
            let variations = try blocks[2...].map { b -> Arrangement in
                let (length, events, tail) = try KorgSet.events(b.body, &budget), t = Array(tail)
                return Arrangement(length: length, events: events.map { ($0.tick, Array($0.meta)) },
                                   slots: try (0..<Int(t[0])).map { Slot(kind: Int(t[1 + 2 * $0]), track: Int(t[2 + 2 * $0]), phrase: try list.be16() - 1) })
            }
            elements.append(Element(id: id, blocks: Array(blocks.prefix(2)), numbers: (0..<8).filter { blocks[0].body[0] >> $0 & 1 == 1 }.map { $0 + 1 }, variations: variations))
        }
        guard bytes() == raw else { throw FormatError("This style is not built like the ones this app knows, so it can't be saved safely.") }
    }

    /// Phrases are numbered in the order they are first used, and none is left over, as in every file seen.
    func bytes() -> [UInt8] {
        var number: [Int: Int] = [:], order: [Int] = [], list: [UInt8] = []
        for s in elements.flatMap(\.variations).flatMap(\.slots) {
            if number[s.phrase] == nil { order.append(s.phrase); number[s.phrase] = order.count }
            list += KorgBank.be16(number[s.phrase]!)
        }
        let pool = KorgBank.chunk(0x0100_0008, KorgBank.be16(order.count) + KorgBank.be16(list.count / 2) + list) + order.flatMap { KorgBank.chunk(phrases[$0].tag, phrases[$0].body) }
        let all = elements.flatMap { e in
            KorgBank.chunk(0x0300_0000, e.blocks.flatMap { KorgBank.chunk($0.tag, $0.body) } + e.variations.flatMap { a in
                KorgBank.chunk(0x0300_0008, Self.stream(a.length, a.events.map { ($0.tick, [9, 0x7E] + KorgBank.be16($0.meta.count) + $0.meta) })
                    + [UInt8(a.slots.count)] + a.slots.flatMap { [UInt8($0.kind), UInt8($0.track)] })
            })
        }
        return KorgBank.chunk(tag, KorgBank.chunk(head.tag, head.body) + KorgBank.chunk(0x0200_0000, pool) + all)
    }

    static func stream(_ length: Int, _ events: [(tick: Int, bytes: [UInt8])]) -> [UInt8] {
        var out: [UInt8] = [], now = 0
        for (t, b) in events + [(length, [9, 0x2F, 0, 0])] {
            var digits: [UInt8] = [], d = t - now
            while d > 0 { digits.append(UInt8(d & 127) | 128); d >>= 7 }
            out += digits.reversed() + b; now = t
        }
        return KorgBank.be32(length) + KorgBank.be32(out.count) + out
    }

    /// Whether a track with notes, a guitar's too, takes its sound from a bank that the user filled.
    var usesUserSounds: Bool {
        elements.contains { e in e.variations.contains { $0.slots.contains { let s = e.blocks[1].body, at = 6 * $0.track; return (120...121).contains(s[at + 1]) && s[at + 2] >= 64 && s[at + 2] < 128 && hasNotes($0.phrase) } } }
    }

    /// A pattern that can't be read counts as one with notes.
    func hasNotes(_ phrase: Int) -> Bool {
        var budget = KorgSet.Budget(unpacked: 0, events: KorgSet.maxEvents)
        return (try? KorgSet.events(phrases[phrase].body, &budget))?.events.contains { $0.kind == 1 || $0.kind == 13 } ?? true
    }

    /// Puts a phrase in the pool, or finds the one that is already there.
    mutating func add(_ p: KorgSet.Chunk) -> Int {
        if let i = phrases.firstIndex(where: { $0.tag == p.tag && $0.body == p.body }) { return i }
        phrases.append(p)
        return phrases.count - 1
    }
}

public enum KorgStyleWriter {
    public struct Output: Sendable {
        /// The bank with this one style. Empty while there are problems.
        public var bank = Data()
        /// The style's name in the bank.
        public var name = ""
        /// Where it belongs inside the .SET folder.
        public var path = ""
        /// What was changed in the original, in the words used on screen.
        public var changed: [String] = []
        /// What the bank does not hold as shown, or needs a look.
        public var notes: [String] = []
        /// Why nothing can be saved.
        public var problems: [String] = []
        public var isReady: Bool { problems.isEmpty && !bank.isEmpty }
    }
    /// The largest values in 505 styles. More might be fine, but nobody has seen a keyboard read it.
    static let limits = (style: 186_481, phrase: 11_497, phrases: 223, slots: 375)
    /// The longest guitar pattern seen is 20 bars of 4/4.
    static let longestStrum = 20 * 4 * KorgSet.ppq
    static let longestName = 16, tempos = 30...250
    private static let controllers: Set<UInt8> = [1, 2, 10, 11, 16, 64, 71, 74, 80, 81]

    public static func write(_ style: Style) throws -> Output {
        guard let source = style.korg else { throw FormatError("Only a style that was opened from a .STY bank can be saved as one.") }
        var bank = try KorgBank(source.bank), out = Output(path: "STYLE/\(source.file)")
        guard let at = bank.entries.firstIndex(where: { $0.kind == 2 }), let settings = bank.entries.firstIndex(where: { $0.kind == 7 }), style.ppq == KorgSet.ppq else { throw KorgBank.unknown }
        guard let old = try KorgSet.readStyles(source.bank).first?.style, !old.parts.isEmpty else { throw FormatError("The original style is damaged, so it can't be saved again.") }
        func raw(_ i: Int) throws -> [UInt8] {
            let e = bank.entries[i]
            return e.tag & 0x20 == 0 ? e.body : try KorgSet.unpack(e.body, limit: KorgSet.maxUnpackedChunk)
        }
        func put(_ b: [UInt8], _ i: Int) { bank.entries[i].body = bank.entries[i].tag & 0x20 == 0 ? b : KorgBank.pack(b) }

        // The music and the sounds. A style nobody touched keeps its block to the byte.
        let before = try raw(at)
        var edit = Edit(tree: try KorgStyleTree(before), old: old, new: style, out: out)
        edit.run()
        out = edit.out
        let after = edit.tree.bytes()
        if after != before {
            let was = try KorgStyleTree(before), slots = { (t: KorgStyleTree) in t.elements.reduce(0) { $0 + $1.variations.reduce(0) { $0 + $1.slots.count } } }
            let now = try? KorgStyleTree(after)
            func over(_ n: Int, _ was: Int, _ most: Int) -> Bool { n > max(was, most) }
            if now == nil || over(after.count, before.count, limits.style) || over(now!.phrases.count, was.phrases.count, limits.phrases) || over(slots(now!), slots(was), limits.slots)
                || over(now!.phrases.map(\.body.count).max() ?? 0, was.phrases.map(\.body.count).max() ?? 0, limits.phrase) {
                out.problems.append("The style is now larger than any Korg style this app has seen, so a keyboard might not load it. Shorten a section or remove notes.")
            }
            put(after, at)
        }

        if style.bpm != old.bpm || style.tempoUnknown != old.tempoUnknown {
            let bpm = Int(style.bpm.rounded()), b = try raw(settings)
            if let place = tempoPlace(b), old.tempoUnknown != true {
                if tempos.contains(bpm) {
                    if Double(bpm) != style.bpm { out.notes.append("The tempo is saved as \(bpm) BPM, because the bank holds whole numbers only.") }
                    if b[place] != UInt8(bpm) { var c = b; c[place] = UInt8(bpm); put(c, settings); out.changed.append("Tempo") }
                } else { out.problems.append("Set a tempo from \(tempos.lowerBound) to \(tempos.upperBound) BPM.") }
            } else { out.notes.append("The new tempo is not saved, because the place of the tempo in this bank is not known. Set it on the keyboard.") }
        }

        var name = old.name
        if style.name != old.name {
            // The last byte of the name's place stays 0.
            let room = min(longestName, bank.entries[at].name.count - 1)
            name = String(asciiFold(style.name.trimmingCharacters(in: .whitespaces)).prefix(max(0, room))).trimmingCharacters(in: .whitespaces)
            if room < 1 { out.problems.append("This bank has no room for a new name. Call the style “\(old.name)” again.") } else if name.isEmpty { out.problems.append("Give the style a name.") } else if name != old.name {
                let own = bank.entries[at].name
                if bank.entries[settings].name == own { bank.entries[settings].name = Array(name.utf8) }
                bank.entries[at].name = Array(name.utf8)
                out.changed.append("Name")
            }
            // Also where nothing changed, because only the letters that were cut off or replaced are new.
            if room > 0, !name.isEmpty, name != style.name { out.notes.append("The style is named “\(name)” in the bank, which has room for \(room) plain letters.") }
        }
        out.name = name
        if edit.tree.usesUserSounds { out.notes.append("Some tracks play sounds that were loaded from the original set. Those sounds are not in this folder. They must be in the same places on the keyboard, or other sounds are heard.") }
        out.notes += style.ownSoundNotes()
        guard out.problems.isEmpty else { return out }

        // Read it again with the same reader that opened it. What it finds must be what was asked for.
        let data = bank.data(), back = try readBack(data, name: name, bpm: out.changed.contains("Tempo") ? style.bpm.rounded() : old.bpm, parts: edit.expected)
        // A Chord Table that was set here must be there to the entry.
        let tables = StyleFile(try KorgStyleTree(edit.tree.bytes())).tables
        guard edit.tables.allSatisfy({ tables[$0.key] == $0.value }) else { throw FormatError("The Chord Table did not read back as it should, so nothing was saved. This is a fault in Arranger Bench.") }
        // Where notes of one key overlap, the file can't say which end belongs to which note.
        var moved = 0, places: [String] = []
        for p in back.parts.keys.sorted() {
            for t in StyleTrack.allCases {
                func plain(_ s: ChordVariation) -> [[Int]: Int] { Dictionary(s.tracks[t.rawValue].notes.map { ([$0.tick, $0.length, $0.key, $0.velocity, $0.isNoise ? 1 : 0], 1) }, uniquingKeysWith: +) }
                let there = plain(back.parts[p]!), n = plain(edit.expected[p]!).reduce(0) { $0 + max(0, $1.value - there[$1.key, default: 0]) }
                if n > 0 { moved += n; places.append("\(p.title), chord variation \(p.cv), \(t.title)") }
            }
        }
        // A copied track brings settings along on screen that the bank keeps in its own way.
        let settled = back.parts.keys.sorted().flatMap { p in StyleTrack.allCases.filter { t in
            let b = back.parts[p]!.tracks[t.rawValue], d = style.parts[p]!.tracks[t.rawValue]
            func differs<T: Equatable>(_ x: T?, _ y: T?) -> Bool { x != nil && x != y }
            return !b.notes.isEmpty && (b.trackType != d.trackType || differs(d.nttName, b.nttName) || differs(d.lowKey, b.lowKey) || differs(d.highKey, b.highKey))
        }.map { "\(p.title), chord variation \(p.cv), \($0.title)" } }
        if !settled.isEmpty { out.notes.append("The bank keeps its own Track Type, NTT and key range on \(settled.joined(separator: "; ")). They differ from what the mixer shows here. Set them on the keyboard, or give the whole section one NTT and key range here.") }
        out.notes += tableAndTempo(style, old: old, back: back, cut: edit.cutTempo)
        if moved > 0 { out.notes.append("\(moved) note\(moved == 1 ? " overlaps" : "s overlap") another note of the same key, so \(moved == 1 ? "it ends" : "they end") at other times in the bank: \(places.joined(separator: "; ")).") }
        out.bank = data
        return out
    }

    /// The Chord Table and the tempo changes inside a section stay as the bank has them, whatever is copied there.
    private static func tableAndTempo(_ style: Style, old: Style, back: Style, cut: Set<PartID>) -> [String] {
        func list(_ p: [PartID]) -> String { p.map { "\($0.title), chord variation \($0.cv)" }.joined(separator: "; ") }
        let all = back.parts.keys.sorted().filter { style.parts[$0] != nil }
        func both(_ p: PartID) -> (shown: ChordVariation, bank: ChordVariation) { (style.parts[p]!, back.parts[p]!) }
        var out: [String] = []
        // A new chord variation has a note of its own about this.
        let table = all.filter { p in let x = both(p); return style.chordTables?[PartID(p.element, p.number)] == nil && (old.parts[p] != nil || p.cv == 1) && ((x.shown.neverChosen == true) != (x.bank.neverChosen == true) || x.shown.chords != x.bank.chords) }
        let never = table.filter { back.parts[$0]!.neverChosen == true }, other = table.filter { back.parts[$0]!.neverChosen != true }
        if !never.isEmpty { out.append("The bank's Chord Table may never choose \(list(never)), so it may stay silent. Choose the chords that play it in the Chord Table.") }
        if !other.isEmpty {
            out.append("The bank keeps its own Chord Table, which differs from what is shown here: " + other.map { p in let c = back.parts[p]!.chords; return list([p]) + " plays on " + (c.isEmpty ? "every chord" : c.joined(separator: ", ")) }.joined(separator: "; ") + ".")
        }
        let lost = all.filter { p in let x = both(p); return x.shown.changesTempo == true && x.bank.changesTempo != true || cut.contains(p) }
        // Where every track plays something else than before, the changes belonged to other music.
        let kept = all.filter { p in
            let x = both(p)
            guard x.bank.changesTempo == true, let was = old.parts[p] else { return false }
            return x.shown.changesTempo != true || (x.shown.bars, x.shown.beats) != (was.bars, was.beats) || !zip(x.shown.tracks, was.tracks).contains { !$0.notes.isEmpty && sameMusic($0, $1) }
        }
        if !lost.isEmpty { out.append("Tempo changes inside a section are not all saved in \(list(lost)), because this app can't copy or move them. Set them on the keyboard.") }
        if !kept.isEmpty { out.append("The bank keeps the original tempo changes inside \(list(kept)), under the new music. They are not heard here. Check them on the keyboard.") }
        return out
    }

    /// Throws unless the bank holds just this name, tempo and music.
    static func readBack(_ data: Data, name: String, bpm: Double, parts: [PartID: ChordVariation]) throws -> Style {
        _ = try KorgBank(data)
        guard let back = try KorgSet.readStyles(data).first?.style, back.name == name, back.bpm == bpm, Set(back.parts.keys) == Set(parts.keys), parts.allSatisfy({ same(back.parts[$0]!, $1) }) else {
            throw FormatError("The bank did not read back as it should, so nothing was saved. This is a fault in Arranger Bench.")
        }
        return back
    }

    /// Where the tempo is in a style's settings. The three layouts are those of `KorgSet.tempo`.
    static func tempoPlace(_ b: [UInt8]) -> Int? {
        func find(_ r: Range<Int>, _ tags: [Int]) -> (tag: Int, body: Range<Int>)? {
            var p = r.lowerBound
            func word(_ q: Int) -> Int { b[q..<(q + 4)].reduce(0) { $0 << 8 | Int($1) } }
            while p + 8 <= r.upperBound {
                let end = p + 8 + word(p + 4)
                guard end <= r.upperBound else { return nil }
                if tags.contains(word(p)) { return (word(p), (p + 8)..<end) }
                p = end
            }
            return nil
        }
        var place: Int
        if let c = find(0..<b.count, [0x0000_0008, 0x0001_0008]) { place = c.body.lowerBound + 17; return c.body.contains(place) ? place : nil }
        guard let outer = find(0..<b.count, [0]), let main = find(outer.body, [0x0100_0000]) else { return nil }
        if let c = find(main.body, [0x0400_0108]) { place = c.body.lowerBound + 7; return c.body.contains(place) ? place : nil }
        guard let c = find(main.body, [0x0402_0008]) else { return nil }
        place = c.body.lowerBound + 8
        for _ in 0..<2 { guard place < c.body.upperBound, let zero = b[place..<c.body.upperBound].firstIndex(of: 0) else { return nil }; place = zero + 1 }
        guard place + 4 <= c.body.upperBound else { return nil }
        place += 5 + b[place..<(place + 4)].reduce(0) { $0 << 8 | Int($1) }
        return c.body.contains(place) ? place : nil
    }

    // MARK: Comparing

    /// Everything about a note but its identity, in one order. Two notes of one key that overlap can't be told apart in the file,
    /// where each end belongs to the note that began first.
    private static func plain(_ notes: [StyleNote]) -> [[Int]] {
        Dictionary(grouping: notes) { $0.key << 1 | ($0.isNoise ? 1 : 0) }.sorted { $0.key < $1.key }.flatMap { k, n in
            let n = n.sorted { ($0.tick, $0.velocity) < ($1.tick, $1.velocity) }
            return zip(n, n.map { $0.tick + $0.length }.sorted()).map { [k, $0.tick, $1, $0.velocity] }
        }
    }
    private static func sameMusic(_ a: TrackData, _ b: TrackData) -> Bool {
        func order(_ e: [MIDIEvent]) -> [MIDIEvent] { e.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element) }
        return plain(a.notes) == plain(b.notes) && order(a.controls) == order(b.controls)
    }
    private static func same(_ a: ChordVariation, _ b: ChordVariation) -> Bool {
        (a.bars, a.beats, a.beatUnit) == (b.bars, b.beats, b.beatUnit) && zip(a.tracks, b.tracks).allSatisfy {
            sameMusic($0, $1) && ($0.notes.isEmpty || $0.source == $1.source) && [$0.bankMSB, $0.bankLSB, $0.program, $0.expression] == [$1.bankMSB, $1.bankLSB, $1.program, $1.expression]
        }
    }

    // MARK: Editing

    private struct Edit {
        var tree: KorgStyleTree
        let old: Style
        var new: Style, out: Output
        /// What the reader should find afterwards.
        var expected: [PartID: ChordVariation] = [:]
        /// Where a shorter length took away tempo changes.
        var cutTempo = Set<PartID>()
        /// Chord Tables that were set here, as the bank has to hold them.
        var tables: [PartID: [Int]] = [:]
        private var late = 0, volumes = false, keptSource = Set<String>(), unkeyed: [String] = [], keptSound = Set<String>(), leftOut = Set<String>(), strummed: [String] = [], restrummed: [String] = [], uncopied: [String] = [], partly: [String] = [], replaced: [String] = [], recorded: [String] = []

        init(tree: KorgStyleTree, old: Style, new: Style, out: Output) {
            self.tree = tree; self.old = old; self.new = new; self.out = out
            // Strumming that was copied to a track without a guitar pattern stays out of the bank, whose other guitar settings are not known.
            // The mark alone proves nothing: it can be set by hand on a track of ordinary notes, and those are kept.
            for e in tree.elements { for (n, a) in zip(e.numbers, e.variations) {
                let p = PartID(e.id.element, e.id.number, n)
                for (i, t) in KorgSet.tracks.enumerated() where !a.slots.contains(where: { $0.track == i && $0.kind == 3 }) {
                    guard let d = new.parts[p]?.tracks[t.rawValue], d.isGuitar, !d.notes.isEmpty else { continue }
                    let o = old.parts[p]?.tracks[t.rawValue] ?? TrackData()
                    if sameMusic(d, o) { continue }
                    let place = "\(title(p)), \(t.title)", began = Set(o.notes.map { [$0.tick, $0.key] })
                    // A track that shares notes with the original is an edit of it, and those notes are ordinary ones.
                    let isEdit = d.notes.contains { began.contains([$0.tick, $0.key]) }
                    let isCommand = { (n: StyleNote) in (n.isNoise || GuitarMode.name(n.key) != nil) && !began.contains([n.tick, n.key]) }
                    let commands = d.notes.count(where: isCommand)
                    guard commands > 0 else { continue }
                    if isEdit {
                        self.out.problems.append("\(place) is marked as a Guitar Mode track here, but it plays ordinary notes in the original. \(commands) of its notes would count as strumming commands, which this app can't save there. Turn off Guitar Mode Track in the Track menu, or clear the track."); continue
                    }
                    if !o.notes.isEmpty { replaced.append(place) }
                    if commands < d.notes.count {
                        partly.append("\(place) (\(commands) left out)")
                        self.new.parts[p]!.tracks[t.rawValue].notes.removeAll(where: isCommand)
                    } else {
                        uncopied.append(place)
                        self.new.parts[p]!.tracks[t.rawValue] = o
                        self.new.parts[p]!.tracks[t.rawValue].notes = []; self.new.parts[p]!.tracks[t.rawValue].controls = []
                    }
                }
            } }
        }

        private func title(_ p: PartID) -> String { p.title + ", chord variation \(p.cv)" }
        private mutating func change(_ s: String) { if !out.changed.contains(s) { out.changed.append(s) } }

        mutating func run() {
            var held = Set<PartID>()
            for e in tree.elements.indices { element(e); held.formUnion(tree.elements[e].numbers.map { PartID(tree.elements[e].id.element, tree.elements[e].id.number, $0) }) }
            for p in new.parts.keys.sorted() where !held.contains(p) && !new.parts[p]!.isEmpty {
                out.problems.append("The original has no room for \(title(p)), because its older format holds only the sections it came with. Delete it here, or export a MIDI file.")
            }
            // Without a guitar in the original, the mark was set by hand.
            let byHand = old.parts.values.contains { $0.tracks.contains { $0.isGuitar && !$0.notes.isEmpty } } ? "" : " If these are ordinary notes, turn off Guitar Mode Track in the Track menu."
            if late > 0 { out.notes.append("\(late) note\(late == 1 ? "" : "s") past the last bar \(late == 1 ? "is" : "are") left out. Add bars to keep \(late == 1 ? "it" : "them").") }
            if volumes { out.notes.append("Mixer volumes are not saved, because their place in the bank is not known. Set them on the keyboard.") }
            if !keptSource.isEmpty { out.notes.append("The original key and chord stays on \(keptSource.sorted().joined(separator: ", ")), because the bank needs one.") }
            if !unkeyed.isEmpty { out.notes.append("The key and chord chosen here is not saved on \(unkeyed.joined(separator: "; ")). The bank has a drum pattern there, which has no key and chord, so the keyboard does not transpose it.") }
            if !keptSound.isEmpty { out.notes.append("The original sound or expression stays on \(keptSound.sorted().joined(separator: ", ")), where a number is missing here.") }
            if !strummed.isEmpty { out.notes.append("Guitar Mode tracks keep their original strumming: \(strummed.joined(separator: "; ")). The strum heard here is only a rough guess, so check on the keyboard that it fits what you changed around it.") }
            if !restrummed.isEmpty { out.notes.append("The strumming was moved, cut or repeated on the Guitar Mode track of \(restrummed.joined(separator: "; ")). It has only commands that were there before, but whether the keyboard's guitar plays them well in their new places can only be heard there.") }
            if !uncopied.isEmpty { out.notes.append("The guitar is missing on \(uncopied.joined(separator: "; ")). This app can't put Guitar Mode commands where the original bank has none.\(byHand)") }
            if !partly.isEmpty { out.notes.append("Only the ordinary notes are saved on \(partly.joined(separator: "; ")). This app can't put Guitar Mode commands where the original bank has none.\(byHand)") }
            if !replaced.isEmpty { out.notes.append("The original part is no longer in the bank on \(replaced.joined(separator: "; ")), because the strumming took its place here.") }
            if !recorded.isEmpty { out.notes.append("The original key and chord stays on the Guitar Mode track of \(recorded.joined(separator: "; ")), because this app does not know what else depends on it.") }
            if !leftOut.isEmpty { out.notes.append("Controllers that Korg styles do not use were left out of \(leftOut.sorted().joined(separator: ", ")).") }
        }

        private mutating func element(_ e: Int) {
            let id = tree.elements[e].id, at = tree.meterPlace(e), sig = Int(tree.elements[e].blocks[0].body[at])
            let parts = tree.elements[e].numbers.map { PartID(id.element, id.number, $0) }
            // A section made here and never filled is not in the bank, and need not be.
            let live = parts.indices.filter { new.parts[parts[$0]] != nil && (old.parts[parts[$0]] != nil || !new.parts[parts[$0]]!.isEmpty) }

            let meters = Set(live.map { i in let c = new.parts[parts[i]]!; return c.beats << 3 | c.beatUnit.trailingZeroBitCount })
            guard meters.count < 2 else { out.problems.append("Give all chord variations of \(id.title) the same time signature, because a Korg bank has one for the whole section."); return }
            let meter = meters.first ?? sig
            guard meter < 256 else { out.problems.append("\(id.title) has more beats in a bar than a Korg bank can hold."); return }
            if meter != sig {
                tree.elements[e].blocks[0].body[at] = UInt8(meter)
                change("Time signature of \(id.title)")
                func bar(_ m: Int) -> Int { ChordVariation(beats: m >> 3, beatUnit: 1 << (m & 7)).barTicks(KorgSet.ppq) }
                // The empty chord variations of a section follow its time signature too.
                for i in parts.indices where !live.contains(i) { let n = tree.elements[e].variations[i].length; tree.elements[e].variations[i].length = max(1, (n + bar(sig) - 1) / bar(sig)) * bar(meter) }
            }
            table(e, id, parts, live)
            for i in parts.indices {
                if live.contains(i) { variation(e, i, parts[i]) } else if old.parts[parts[i]] != nil { delete(e, i, parts[i], others: live) }
            }
            func plays(_ s: [PartID: ChordVariation]) -> Bool { parts.contains { s[$0]?.tracks.contains { !$0.notes.isEmpty } == true } }
            if plays(old.parts) != plays(expected) { list(e, plays(expected)) }
            sounds(e, live.map { parts[$0] }, id)
        }

        /// Writes a Chord Table that was set here. A table nobody touched keeps its bytes.
        private mutating func table(_ e: Int, _ id: PartID, _ parts: [PartID], _ live: [Int]) {
            guard var want = new.chordTables?[PartID(id.element, id.number)], !live.isEmpty else { return }
            let was = tree.table(e), at = tree.meterPlace(e) + 2
            guard !was.isEmpty else { out.notes.append("The Chord Table of \(id.title) is not saved, because this bank has none there. Set it on the keyboard."); return }
            if want.count < was.count { want += was[want.count...].map { $0 + 1 } }
            if want.count > was.count {
                let left = want[was.count...], names = KorgSet.chordTypes[was.count...].joined(separator: " and ")
                // Only where it makes a difference.
                if left.contains(where: { $0 != want[0] }) { out.notes.append("The Chord Table of this older bank has no entry for \(names), so your choice for \(id.title) is not saved there. Set it on the keyboard.") }
                want = Array(want.prefix(was.count))
            }
            let music = Set(live.map { parts[$0] }.filter { !new.parts[$0]!.isEmpty }.map(\.cv)), silent = Set(want).subtracting(music).sorted()
            if want.map({ $0 - 1 }) != was {
                // The original may do that too, but a choice made here should not be silent by mistake.
                if !silent.isEmpty, !music.isEmpty { out.problems.append("The Chord Table of \(id.title) gives chords to chord variation\(silent.count == 1 ? "" : "s") \(silent.map(String.init).joined(separator: ", ")), which \(silent.count == 1 ? "has" : "have") no notes. Choose another one for them."); return }
                for (i, n) in want.enumerated() { tree.elements[e].blocks[0].body[at + i] = UInt8(n - 1) }
                change("Chord Table of \(id.title)")
            }
            tables[PartID(id.element, id.number)] = want
        }

        /// Newer styles store all sections and list those that play notes. Empty patterns do not count. Older ones list the sections
        /// they store, so there the list stays. A second list, at the end, names every stored section, with notes or not.
        private mutating func list(_ e: Int, _ plays: Bool) {
            guard tree.version >= 5, let bit = KorgSet.elements.firstIndex(of: tree.elements[e].id), let n = tree.head.body.first.map({ Int($0) + 4 }) else { return }
            let at = n + (bit > 7 ? 0 : 1), mask = UInt8(1) << UInt8(bit & 7)
            guard (tree.head.body[at] & mask != 0) != plays else { return }
            guard tree.head.body.count == n + 15 else {
                if plays { out.problems.append("\(tree.elements[e].id.title) can't be added to this style, because its list of sections is of an unknown kind.") }
                return
            }
            tree.head.body[at] ^= mask
            if plays { tree.head.body[at + 13] |= mask }
        }

        private mutating func delete(_ e: Int, _ i: Int, _ part: PartID, others: [Int]) {
            let table = tree.table(e)
            // Each reason is one that holds for this very chord variation.
            let why = others.isEmpty ? "it leaves \(tree.elements[e].id.title) without any music, and this app does not know how a keyboard takes that"
                : table.contains(part.cv - 1) ? "the Chord Table still gives it chords"
                : tree.version != 5 ? "this style is in an older format, where this app has not seen how one is left out" : nil
            if let why { out.problems.append("\(title(part)) was deleted here, but \(why). \(others.isEmpty || tree.version != 5 ? "Undo that, and delete it on the keyboard instead." : "Undo that, or give those chords to another one in the Chord Table.")"); return }
            tree.elements[e].variations[i].events = []; tree.elements[e].variations[i].slots = []
            change(title(part) + " (deleted)")
        }

        private mutating func variation(_ e: Int, _ i: Int, _ part: PartID) {
            let was = old.parts[part], now = new.parts[part]!
            var a = tree.elements[e].variations[i], want = now
            let isResized = was.map { ($0.bars, $0.beats, $0.beatUnit) != (now.bars, now.beats, now.beatUnit) } ?? true
            let length = isResized ? now.length(KorgSet.ppq) : a.length
            if isResized, now.bars > 32 { out.problems.append("\(title(part)) is longer than the 32 bars a Korg style can have."); return }
            // Where each slot goes: kept, replaced by a new phrase, or gone.
            var slots: [(slot: KorgStyleTree.Slot, from: Int?)] = a.slots.enumerated().map { ($1, $0) }, isChanged = false
            for (n, t) in KorgSet.tracks.enumerated() {
                var d = now.tracks[t.rawValue]
                let o = was?.tracks[t.rawValue] ?? TrackData(), place = title(part) + ", " + t.title, mine = a.slots.filter { $0.track == n }
                if d.volume != o.volume { volumes = true }
                late += d.notes.count { $0.tick >= length }
                d.notes.removeAll { $0.tick >= length }
                let whole = d.controls
                d.controls.removeAll { $0.tick >= length }
                if !sameMusic(d, o) || isResized {
                    // A bend or pedal that is let go only after the new end is let go there.
                    d.controls = ChordVariation.clip(whole, length)
                    // What the track had already can stay, whatever it is.
                    let had = Set(o.controls.compactMap { e -> UInt8? in if case let .channel(st, c, _) = e.kind, st & 0xF0 == 0xB0 { return c }; return nil }).union(controllers)
                    let kept = d.controls.filter { if case let .channel(st, c, _) = $0.kind { return st & 0xF0 == 0xB0 ? had.contains(c) : [0xD0, 0xE0].contains(st & 0xF0) }; return false }
                    if kept.count < d.controls.count { leftOut.insert(place); d.controls = kept }
                    // The end of a pattern comes after the last note's end.
                    for k in d.notes.indices { d.notes[k].length = max(1, min(d.notes[k].tick + d.notes[k].length, length - 1) - d.notes[k].tick) }
                }
                want.tracks[t.rawValue] = d
                let strum = mine.first { $0.kind == 3 }, isGuitar = strum != nil
                if isGuitar, sameMusic(d, o), !isResized {
                    if d.source != o.source, !d.notes.isEmpty { recorded.append(place) }
                    want.tracks[t.rawValue].source = o.source
                    continue
                }
                // Korg's own files hold guitar patterns without any notes, some with controllers, so a cleared track can be saved as one.
                if isGuitar, !d.notes.isEmpty, let why = strumming(d, o, mine, length) {
                    out.problems.append(o.notes.isEmpty
                        ? "\(place) is a Guitar Mode track on the keyboard, though it has no notes in the original. New notes there would play as strumming, so this app can't save them. Move them to another track."
                        : "\(place) is a Guitar Mode track on the keyboard. \(why)"); continue
                }
                if isGuitar, !d.notes.isEmpty { restrummed.append(place); if d.source != o.source { recorded.append(place) } }
                let isNew = !sameMusic(d, o) || isResized && !(mine.isEmpty && d.notes.isEmpty && d.controls.isEmpty)
                let kind = (strum ?? mine.first)?.kind ?? (t.isDrums ? 0 : usualKind(n))
                let heard = kind == 0 ? [] : mine.filter { tree.hasNotes($0.phrase) }
                var chord = (heard.first ?? mine.first).map { Array(tree.phrases[$0.phrase].body.suffix(2)) }
                if kind == 1 || kind == 2 {
                    if isNew || d.source != nil && d.source != o.source, Set(heard.map { Array(tree.phrases[$0.phrase].body.suffix(2)) }).count > 1 {
                        out.problems.append("\(place) is made of patterns recorded in different chords, which this app can't join into one. Undo the changes to this track."); continue
                    }
                    if let s = d.source, s != o.source {
                        guard let type = KorgSet.chordTypes.firstIndex(of: s.type) else { out.problems.append("Korg has no chord type “\(s.type)”. Choose another key and chord for \(place)."); continue }
                        chord = [UInt8(type), UInt8((s.root % 12 + 12) % 12)]
                    } else if o.source != nil, d.source == nil { keptSource.insert(place) } else if chord == nil, isNew {
                        // The tracks of one chord variation are nearly always recorded in the same chord.
                        chord = a.slots.first { [1, 2].contains($0.kind) }.map { Array(tree.phrases[$0.phrase].body.suffix(2)) }
                        // Percussion stored like a melody shows no key and chord, so it takes the one it has all over the style.
                        if chord == nil, t.isDrums { chord = onlyChord(n) }
                    }
                    if isNew, chord == nil { out.problems.append("Choose the key and chord that \(place) was recorded in, in the mixer. The keyboard transposes from it."); continue }
                    // Patterns of one track may differ in key and chord. Then the reader's choice stands until something is changed.
                    want.tracks[t.rawValue].source = o.source
                    if !t.isDrums, isNew || d.source != nil && d.source != o.source, let c = chord, Int(c[0]) < KorgSet.chordTypes.count, c[1] < 12 { want.tracks[t.rawValue].source = SourceChord(root: Int(c[1]), type: KorgSet.chordTypes[Int(c[0])]) }
                } else if isGuitar { want.tracks[t.rawValue].source = o.source } else {
                    if d.source != nil, d.source != o.source, !d.notes.isEmpty { unkeyed.append(place) }
                    chord = nil; want.tracks[t.rawValue].source = nil
                }

                if isNew {
                    let was = played(a, n)
                    let p = tree.add((strum.map { tree.phrases[$0.phrase].tag } ?? ((kind + 2) << 24 | 8), Self.phrase(d, length, was.ends, was.order) + (chord ?? [])))
                    let first = slots.firstIndex { $0.slot.track == n } ?? slots.firstIndex { $0.slot.track > n } ?? slots.count
                    slots.removeAll { $0.slot.track == n }
                    slots.insert((.init(kind: kind, track: n, phrase: p), nil), at: first)
                } else if let c = chord, !mine.isEmpty, mine.contains(where: { Array(tree.phrases[$0.phrase].body.suffix(2)) != c }), d.source != o.source {
                    for k in slots.indices where slots[k].slot.track == n { let p = tree.phrases[slots[k].slot.phrase]; slots[k].slot.phrase = tree.add((p.tag, p.body.dropLast(2) + c)) }
                } else { continue }
                isChanged = true
                change(place)
            }
            guard isChanged || isResized else { expected[part] = want; return }
            // A phrase loops until it is stopped, so one as long as the section needs only a start.
            let place = Dictionary(uniqueKeysWithValues: slots.enumerated().compactMap { n, s in s.from.map { ($0, n) } })
            var events = a.events.compactMap { ev -> (tick: Int, meta: [UInt8])? in
                guard ev.tick < length, ev.meta[0] == 3 || ev.meta[0] == 4 else { return ev.tick < length ? ev : nil }
                guard let n = place[Int(ev.meta[1])] else { return nil }
                return (ev.tick, [ev.meta[0], UInt8(n)] + ev.meta.dropFirst(2))
            }
            for (n, s) in slots.enumerated() where s.from == nil {
                let at = events.firstIndex { $0.tick > 0 || $0.meta[0] == 3 && Int($0.meta[1]) > n } ?? events.count
                events.insert((0, [3, UInt8(n), 0, 0]), at: at)
            }
            let guitars = KorgSet.tracks.indices.filter { i in !restrummed.contains("\(title(part)), \(KorgSet.tracks[i].title)") && a.slots.contains { $0.track == i && $0.kind == 3 } && !now.tracks[KorgSet.tracks[i].rawValue].notes.isEmpty }
            if isChanged, !guitars.isEmpty { strummed.append("\(title(part)), \(guitars.map { KorgSet.tracks[$0].title }.joined(separator: " and "))") }
            if a.events.contains(where: { $0.tick >= length && $0.meta[0] == 2 }) { cutTempo.insert(part) }
            a.length = length; a.events = events; a.slots = slots.map(\.slot)
            tree.elements[e].variations[i] = a
            expected[part] = want
            if was == nil {
                change(title(part) + " (new)")
                if part.cv > 1, !tree.table(e).contains(part.cv - 1) { out.notes.append("\(title(part)) is new. Choose the chords that play it in the Chord Table, or it may stay silent.") }
            } else if isResized { change("Length of \(title(part))") }
        }

        /// Why strumming can't be written, or nil if it can: nothing but commands and controllers that this very track had before, only at other times. All
        /// its patterns must name the same chord, and it can't be longer than any guitar pattern seen.
        private func strumming(_ d: TrackData, _ o: TrackData, _ mine: [KorgStyleTree.Slot], _ length: Int) -> String? {
            let patterns = Set(mine.map { [UInt8](tree.phrases[$0.phrase].body.suffix(2)) + KorgBank.be32(tree.phrases[$0.phrase].tag) })
            let had = Set(o.notes.map { [$0.key, $0.velocity, $0.isNoise ? 1 : 0] })
            func plain(_ e: MIDIEvent) -> [UInt8] { if case let .channel(s, a, b) = e.kind { [s & 0xF0, a, b] } else { [] } }
            let controls = Set(o.controls.map(plain)), kinds = Set(o.controls.map { Array(plain($0).prefix(2)) })
            // Letting go of a pedal or bend that the track uses is no new command.
            func isKnown(_ e: MIDIEvent) -> Bool { let p = plain(e); return controls.contains(p) || p == [0xB0, 64, 0] && kinds.contains([0xB0, 64]) || p == [0xE0, 0, 64] && kinds.contains { $0[0] == 0xE0 } }
            if length > KorgStyleWriter.longestStrum { return "With changes to its strumming or its length it can be as long as 20 bars of 4/4, the longest seen in a Korg style. Take bars out, or clear the track." }
            if patterns.count != 1 { return "Its patterns name different chords or are of different kinds, and this app can't join them. Undo the changes to its strumming and its length, or clear the track." }
            guard !o.notes.isEmpty, d.notes.allSatisfy({ had.contains([$0.key, $0.velocity, $0.isNoise ? 1 : 0]) }), d.controls.allSatisfy(isKnown) else { return "This app can only save strumming that is made of commands the track had before. Undo the others, or clear the track." }
            return nil
        }

        /// The kind of pattern a track has elsewhere in the style, or else the usual one.
        private func usualKind(_ track: Int) -> Int {
            tree.elements.lazy.flatMap(\.variations).flatMap(\.slots).first { $0.track == track && $0.kind != 3 }?.kind ?? (track < 2 ? 0 : track == 2 ? 1 : 2)
        }

        /// The last bytes of all patterns with notes on a track, if they are the same throughout the original.
        private func onlyChord(_ track: Int) -> [UInt8]? {
            let all = Set(tree.elements.flatMap(\.variations).flatMap(\.slots).filter { $0.track == track && [1, 2].contains($0.kind) && tree.hasNotes($0.phrase) }.map { Array(tree.phrases[$0.phrase].body.suffix(2)) })
            return all.count == 1 ? all.first : nil
        }

        /// How a note of the original ended: the strength of the release, and whether it had no length at all.
        private struct End { var tick: Int, key: Int, length: Int, velocity: Int, release: UInt8, isPoint: Bool }

        /// What a track plays, looped phrases too. `ends` has its notes, and `order` what is at each tick, in the order of the file: its
        /// place in the usual order, then what it is.
        private func played(_ a: KorgStyleTree.Arrangement, _ track: Int) -> (ends: [End], order: [Int: [[Int]]]) {
            var ends: [End] = [], out: [Int: [[Int]]] = [:], playing: [Int: Int] = [:], budget = KorgSet.Budget(unpacked: 0, events: KorgSet.maxEvents)
            func place(_ i: Int, _ from: Int, _ to: Int) {
                guard a.slots[i].track == track, let p = try? KorgSet.events(tree.phrases[a.slots[i].phrase].body, &budget), p.length > 0, to > from else { return }
                var open: [Int: [KorgSet.Event]] = [:], list: [(tick: Int, what: [Int])] = [], mine: [End] = []
                for ev in p.events {
                    let k = ev.a << 1 | (ev.kind >= 12 ? 1 : 0)
                    switch ev.kind {
                    case 1, 13: open[k, default: []].append(ev); list.append((ev.tick, [2, k, max(1, ev.b)]))
                    case 0, 12:
                        guard open[k]?.isEmpty == false, let on = open[k]?.removeFirst() else { continue }
                        list.append((ev.tick, [on.tick == ev.tick ? 3 : 0, k]))
                        mine.append(End(tick: on.tick, key: k, length: max(1, ev.tick - on.tick), velocity: max(1, on.b), release: UInt8(ev.b), isPoint: ev.tick == on.tick))
                    case 3, 5, 6: list.append((ev.tick, [1, ev.kind, ev.a, ev.b]))
                    default: break
                    }
                }
                for start in stride(from: from, to: to, by: p.length) {
                    guard (try? budget.spend(list.count + mine.count + 1)) != nil else { return }
                    for x in list where start + x.tick <= to { out[start + x.tick, default: []].append(x.what) }
                    for var x in mine where start + x.tick < to { x.tick += start; ends.append(x) }
                }
            }
            for ev in a.events where ev.meta[0] == 3 || ev.meta[0] == 4 {
                let i = Int(ev.meta[1])
                if let from = playing.removeValue(forKey: i) { place(i, from, ev.tick) }
                if ev.meta[0] == 3 { playing[i] = ev.tick }
            }
            for (i, from) in playing.sorted(by: { $0.key < $1.key }) { place(i, from, a.length) }
            // Hundreds of events at one tick are not music, and would take long to search.
            return (ends, out.filter { $0.value.count < 500 })
        }

        /// The end each note had before. A note nobody touched is found by all it is, then an edited one by what it kept.
        private static func ends(_ notes: [StyleNote], _ was: [End], _ length: Int) -> [End?] {
            func key(_ n: StyleNote) -> Int { n.key << 1 | (n.isNoise ? 1 : 0) }
            let mine = notes.map { [$0.tick, key($0), $0.length, $0.velocity] }
            // A shorter section, and the last tick, have cut the notes here in the same way.
            let all = was.map { [$0.tick, $0.key, max(1, min($0.tick + $0.length, length - 1) - $0.tick), $0.velocity] }
            var out = [End?](repeating: nil, count: notes.count), free = Array(was.indices), left = Array(notes.indices)
            for same in [[0, 1, 2, 3], [0, 1], [0, 2, 3], [1, 2, 3]] {
                var pool = Dictionary(grouping: free.reversed()) { i in same.map { all[i][$0] } }, taken = Set<Int>()
                for n in left { if let i = pool[same.map { mine[n][$0] }]?.popLast() { out[n] = was[i]; taken.insert(i) } }
                free.removeAll(where: taken.contains); left.removeAll { out[$0] != nil }
            }
            // A copy of a note ends like it, but has the length that was asked for.
            let like = Dictionary(zip(all, was).map { (Array($0[1...]), $1) }, uniquingKeysWith: { a, _ in a })
            for n in left { out[n] = like[Array(mine[n][1...])]; out[n]?.isPoint = false }
            for n in notes.indices where notes[n].length > 1 { out[n]?.isPoint = false }
            return out
        }

        /// Events that were there before keep their order within a tick. New ones follow the usual one: ends, then controllers, then
        /// beginnings, then the ends of notes without length.
        private static func phrase(_ d: TrackData, _ length: Int, _ ends: [End], _ was: [Int: [[Int]]]) -> [UInt8] {
            var all: [(tick: Int, place: Int, order: Int, bytes: [UInt8])] = [], busy: [Int: Int] = [:], left = was, last: [Int: Int] = [:]
            /// Odd at the place of an old event, even between two of them, and never before `floor`.
            func place(_ tick: Int, _ what: [Int], _ floor: Int = 0) -> Int {
                let list = left[tick] ?? []
                if let i = list.indices.first(where: { 2 * $0 + 1 > floor && list[$0] == what }) { left[tick]![i] = [what[0]]; return 2 * i + 1 }
                return max(floor, list.firstIndex { $0[0] > what[0] }.map { 2 * $0 } ?? .max)
            }
            for e in d.controls {
                guard case let .channel(st, x, y) = e.kind else { continue }
                let kind = st & 0xF0 == 0xB0 ? 3 : st & 0xF0 == 0xE0 ? 6 : 5
                let p = place(e.tick, [1, kind, Int(x), kind == 5 ? 0 : Int(y)], last[e.tick] ?? 0)
                last[e.tick] = p
                all.append((e.tick, p, 1, kind == 5 ? [5, x | 128] : [UInt8(kind), x, y | 128]))
            }
            // Of notes that begin together on one key, the first in the file ends first. So the places go to them by length. The old
            // order had that already, and an edited note joins it.
            let notes = d.notes.sorted { ($0.tick, $0.key, $0.isNoise ? 1 : 0, $0.length) < ($1.tick, $1.key, $1.isNoise ? 1 : 0, $1.length) }
            var starts = zip(notes, Self.ends(notes, ends, length)).map { (note: $0, velocity: clamp($0.velocity, 1, 127), end: $1, on: 0) }
            for i in starts.indices { let n = starts[i].note; starts[i].on = place(n.tick, [2, n.key << 1 | (n.isNoise ? 1 : 0), starts[i].velocity]) }
            var first = 0
            while first < starts.count {
                func same(_ i: Int) -> Bool { let a = starts[first].note, b = starts[i].note; return a.tick == b.tick && a.key == b.key && a.isNoise == b.isNoise }
                let r = first..<(starts[first...].indices.first { !same($0) } ?? starts.count)
                if r.count > 1 {
                    // A note without length ends before one of a single tick.
                    let places = starts[r].map(\.on).sorted(), group = starts[r].sorted { ($0.note.length, $0.end?.isPoint == true ? 0 : 1, $0.on) < ($1.note.length, $1.end?.isPoint == true ? 0 : 1, $1.on) }
                    for (i, at) in r.enumerated() { starts[at] = group[i]; starts[at].on = places[i] }
                }
                first = r.upperBound
            }
            for (n, velocity, end, on) in starts {
                let k = n.key << 1 | (n.isNoise ? 1 : 0)
                // An end belongs to the note of that key that began first, so a point may not lie on a sounding note.
                let isPoint = n.tick >= length - 1 || end?.isPoint == true && busy[k, default: 0] <= n.tick
                busy[k] = max(busy[k, default: 0], isPoint ? n.tick : n.tick + n.length)
                let order = isPoint ? 3 : 0, off = isPoint ? n.tick : n.tick + n.length
                all.append((n.tick, on, 2, [n.isNoise ? 13 : 1, UInt8(n.key), UInt8(velocity) | 128]))
                all.append((off, place(off, [order, k], isPoint ? on : 0), order, [n.isNoise ? 12 : 0, UInt8(n.key), (end?.release ?? (n.isNoise ? 0 : 64)) | 128]))
            }
            return KorgStyleTree.stream(length, all.enumerated().sorted { ($0.element.tick, $0.element.place, $0.element.order, $0.offset) < ($1.element.tick, $1.element.place, $1.element.order, $1.offset) }.map { ($0.element.tick, $0.element.bytes) })
        }

        /// The NTT and the key range. One value serves all chord variations, so it is written only where those that play agree, and only
        /// an NTT that the public banks hold on that kind of track, and key limits between the lowest and the highest in them. What is not written is named in a note.
        private mutating func transpose(_ e: Int, _ n: Int, _ t: StyleTrack, _ live: [PartID], _ id: PartID) {
            let playing = live.filter { p in expected[p] != nil && !new.parts[p]!.tracks[t.rawValue].notes.isEmpty && tree.elements[e].variations[tree.elements[e].numbers.firstIndex(of: p.cv)!].slots.contains { $0.track == n && [1, 2].contains($0.kind) } }
            guard !t.isDrums, !playing.isEmpty, playing.count == live.count(where: { !new.parts[$0]!.tracks[t.rawValue].notes.isEmpty }) else { return }
            func one<T: Hashable>(_ get: (TrackData) -> T?) -> T? { let all = Set(playing.map { get(new.parts[$0]!.tracks[t.rawValue]) }); return all.count == 1 ? all.first! : nil }
            if let v = one(\.ntt), TrackData.nttChoices(t).contains(v), let at = tree.nttPlace(e, n), tree.elements[e].blocks[1].body[at] != UInt8(v) {
                tree.elements[e].blocks[1].body[at] = UInt8(v); change("\(id.title), \(t.title) NTT")
            }
            let at = 6 * n + 4, was = tree.elements[e].blocks[1].body[at...(at + 1)].map(Int.init)
            if let r = one({ d in d.lowKey.flatMap { l in d.highKey.map { [l, $0] } } }), r != was, r[0] <= r[1] {
                guard TrackData.lowKeys.contains(r[0]), TrackData.highKeys.contains(r[1]) else { out.problems.append(TrackData.farKeys(t, id)); return }
                tree.elements[e].blocks[1].body[at] = UInt8(r[0]); tree.elements[e].blocks[1].body[at + 1] = UInt8(r[1]); change("\(id.title), \(t.title) key range")
            }
        }

        /// A bank holds one sound and one expression for each track of a section, shared by its chord variations.
        private mutating func sounds(_ e: Int, _ live: [PartID], _ id: PartID) {
            for (n, t) in KorgSet.tracks.enumerated() {
                transpose(e, n, t, live, id)
                func bytes(_ r: Range<Int>) -> [Int?] { tree.elements[e].blocks[1].body[(6 * n + r.lowerBound)..<(6 * n + r.upperBound)].map { $0 < 128 ? Int($0) : nil } }
                for (what, range) in [("expression", 0..<1), ("sound", 1..<4)] {
                    func value(_ d: TrackData) -> [Int?] { what == "sound" ? [d.bankMSB, d.bankLSB, d.program] : [d.expression] }
                    let was = bytes(range)
                    // The sound of a track without notes in a new section says nothing.
                    let asked = live.filter { value(new.parts[$0]!.tracks[t.rawValue]) != was && (old.parts[$0] != nil || !new.parts[$0]!.tracks[t.rawValue].notes.isEmpty) }
                    let full = asked.filter { !value(new.parts[$0]!.tracks[t.rawValue]).contains(nil) }, values = Set(full.map { value(new.parts[$0]!.tracks[t.rawValue]) })
                    if full.count < asked.count { keptSound.insert("\(id.title), \(t.title)") }
                    if values.count > 1 { out.problems.append("Give \(t.title) the same \(what) in all chord variations of \(id.title), because a Korg bank has one for the whole section.") }
                    if values.count == 1, let v = values.first {
                        for (k, x) in v.enumerated() { tree.elements[e].blocks[1].body[6 * n + range.lowerBound + k] = UInt8(clamp(x!, 0, 127)) }
                        change("\(id.title), \(t.title) \(what)")
                        if full.count < live.count { out.notes.append("The new \(what) of \(t.title) goes to all chord variations of \(id.title), because a Korg bank has one for the whole section.") }
                    }
                    let final = bytes(range)
                    for p in live where expected[p] != nil {
                        if what == "sound" { (expected[p]!.tracks[t.rawValue].bankMSB, expected[p]!.tracks[t.rawValue].bankLSB, expected[p]!.tracks[t.rawValue].program) = (final[0], final[1], final[2]) } else { expected[p]!.tracks[t.rawValue].expression = final[0] }
                    }
                }
            }
        }
    }
}

// MARK: - At the keyboard

public extension KeyboardModel {
    /// What Korg's manual for this model says about loading styles that another model saved.
    func styleBankFacts(_ source: KorgStyleSource?) -> [String] {
        guard isPa else { return ["This keyboard has no arranger styles. Choose a Pa model."] }
        return [source?.savedByLine ?? "The file does not say which model saved this style.", styleBankFact(savedBy: source?.savedBy)]
    }
    internal func styleBankFact(savedBy: KeyboardModel?) -> String {
        if self == .pa5x {
            return "A Pa5X does not load a .SET folder directly. Its Data Conversion command first makes a .KST folder from it. Korg's manual says it can only convert data created with a Pa4X, and that data from other models or programs may work, but may behave in unexpected ways."
        }
        // From the chapters on loading data from other Pa-Series instruments.
        let reads: [KeyboardModel] = switch self {
        case .pa4x: [.pa3x, .pa900, .pa600, .pa300]
        case .pa1000: [.pa4x, .pa700, .pa3x, .pa900, .pa600, .pa300]
        case .pa700: [.pa4x, .pa1000, .pa3x, .pa900, .pa600, .pa300]
        case .pa900: [.pa3x, .pa600]
        case .pa600: [.pa3x]
        case .pa300: [.pa3x, .pa900, .pa600]
        default: []
        }
        let list = "Besides its own, Korg's \(rawValue) manual says it loads styles from the \((reads.map(\.rawValue) + ["older Pa models"]).joined(separator: ", "))."
        guard let savedBy else { return list + " A style from any other model may not load." }
        return savedBy == self ? "Korg's \(rawValue) manual covers loading its own styles." : reads.contains(savedBy) ? list : list + " It does not name the \(savedBy.rawValue), so this style may not load."
    }

    /// How to bring in one style from a .SET folder, without touching anything else in the memory.
    func styleBankSteps(file: String) -> [String] {
        guard isPa else { return [] }
        let bank = (file as NSString).deletingPathExtension, copy = "Copy the whole .SET folder to a USB stick formatted as FAT32 and plug it into the keyboard."
        let check = "Play every section and chord variation of the new style, and compare it with the original. If anything is wrong, delete it and import the MIDI file instead."
        if self == .pa5x {
            return ["Make a backup first. Press FILE, touch Internal, choose Save from the page menu, and save everything into a new .KST folder.", copy,
                    "Press FILE, then MENU, and touch Data Conversion. Choose the .SET folder as Source and a place on the stick as Destination, then touch Convert. This makes a new .KST folder and leaves the memory as it is.",
                    "In File > Drives, open the new .KST folder, then its styles, then the bank, and touch the one style. Do not load the whole .KST folder.",
                    "Choose Load from the page menu. Touch New to put it in a bank of its own, and leave Replace All unticked. In a bank that already holds a style of the same name, that style would be replaced.",
                    check + " If a track is silent on some chords, look at Style Edit > Menu > Chord/Variation Table > Chord Table."]
        }
        return ["Make a backup first. Go to Media > Save, touch New SET, and save everything into it.", copy,
                "Go to Media > Load. Select the .SET folder and touch Open, then open STYLE, then \(bank). Do not load the whole .SET folder or the whole bank, because that replaces the styles in memory.",
                "Select the one style, touch Load, and choose an empty User location. A style already there would be deleted.",
                check + ([.pa4x, .pa1000, .pa700].contains(self) ? " If you hear other sounds than you chose, tick Original Style Sounds on the Volume page." : "")]
    }
}

public extension KorgStyleWriter {
    static let warning = "Experimental: not yet tried on a keyboard. Make a backup of the keyboard first, and load this one style, never the whole set."

    /// The keyboard notes that go beside the folder.
    static func sheet(_ out: Output, for style: Style, _ model: KeyboardModel) -> String {
        var s = ["\(style.name): keyboard notes for \(model.rawValue)", "Written by Arranger Bench", "", "READ FIRST", warning]
        s += model.styleBankFacts(style.korg).map { "- " + $0 }
        s += ["", "LOAD"] + model.styleBankSteps(file: style.korg?.file ?? "").enumerated().map { "\($0 + 1). \($1)" }
        s += ["", "CHANGED"] + (out.changed.isEmpty ? ["Nothing. This is the original style on its own."] : out.changed.map { "- " + $0 })
        s += ["", "Everything else is as it was in the original file, including what this app does not show, such as effects."]
        if !out.notes.isEmpty { s += ["", "CHECK"] + out.notes.map { "- " + $0 } }
        return s.joined(separator: "\n") + "\n"
    }
}
