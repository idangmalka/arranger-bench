import Foundation

// Read-only importer for Korg Pa style banks: the .STY files inside a .SET folder.
//
// The container layout, the OC31/OC32 compression, and the place of the sounds and the tempo were
// learned from korg-set-builder (https://github.com/e0534131896-eng/korg-set-builder), used under this licence:
//
//   MIT License
//
//   Copyright (c) 2026 e0534131896-eng
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.
//
// The pattern data (events, phrases, elements, keys and chords) is documented in KORG-STY-FORMAT.md.

public enum KorgSet {
    /// Ticks per quarter note in every style seen so far.
    static let ppq = 384
    /// The largest style seen unpacks to 0.19 MB, and the largest bank to 1.6 MB.
    static let maxUnpackedChunk = 2 << 20
    static let maxUnpackedFile = 64 << 20
    /// Ticks in one chord variation. The longest seen is 32 bars, 49152 ticks.
    static let maxLength = 1 << 20
    /// Events read and placed for one file. Short phrases repeat, so a tiny file could ask for billions.
    static let maxEvents = 4_000_000

    /// The names in a .STY bank, in file order, without unpacking the styles.
    public static func styleNames(_ data: Data) throws -> [String] {
        try container(data).filter { $0.kind == 2 }.map(\.name)
    }

    /// Every style of a .STY bank, in the order of `styleNames`. A style that is damaged comes back with no parts and
    /// a note saying so, so the others are still usable. It throws if the bank, or every style in it, is unreadable.
    public static func readStyles(_ data: Data) throws -> [(style: Style, notes: [String])] {
        let all = try container(data), styles = all.filter { $0.kind == 2 }
        guard !styles.isEmpty else { throw FormatError("This Korg file contains no styles.") }
        var settings: [Int: Resource] = [:]
        for r in all where r.kind == 7 { settings[r.slot] = settings[r.slot] ?? r }

        var budget = Budget(unpacked: maxUnpackedFile, events: maxEvents)
        var out: [(style: Style, notes: [String])] = [], failure: FormatError?
        // Each settings block is read once, however many styles claim it.
        var tempos: [Int: Int] = [:]
        for r in styles {
            if let block = settings.removeValue(forKey: r.slot) { tempos[r.slot] = try? tempo(block, &budget) }
            let bpm = tempos[r.slot]
            var one: (style: Style, notes: [String])
            do {
                one = try style(r, &budget)
                if bpm == nil { one.style.tempoUnknown = true }
            } catch let e as FormatError {
                failure = e
                one = (Style(name: r.name), ["This style could not be read: \(e.message)"])
            }
            if let bpm { one.style.bpm = Double(bpm) }
            out.append(one)
        }
        if let failure, out.allSatisfy({ $0.style.parts.isEmpty }) { throw failure }
        return out
    }

    /// The names in a .PAD bank, in file order.
    public static func padNames(_ data: Data) throws -> [String] {
        try container(data).filter { $0.kind == 9 }.map(\.name)
    }

    /// Every pad of a .PAD bank. A pad is stored as a style whose music is all in Variation 1, on one track, so each
    /// comes back as a style with one section. The kind of pattern decides the track, because a pad has no track of its own.
    /// A damaged pad comes back without parts and with a note, like a damaged style.
    public static func readPads(_ data: Data) throws -> [(style: Style, notes: [String])] {
        let pads = try container(data).filter { $0.kind == 9 }
        guard !pads.isEmpty else { throw FormatError("This Korg file contains no pads.") }
        var budget = Budget(unpacked: maxUnpackedFile, events: maxEvents)
        return pads.map { r in
            do {
                var one = try style(r, &budget, pad: true)
                one.style.tempoUnknown = true
                return one
            } catch { return (Style(name: r.name), ["This pad could not be read: \(error.localizedDescription)"]) }
        }
    }

    struct Budget {
        var unpacked: Int, events: Int

        mutating func spend(_ n: Int) throws {
            events -= n
            guard events >= 0 else { throw FormatError("The style is too large.") }
        }
    }

    // MARK: Container

    struct Resource {
        var name: String
        /// 2 is a style, 7 the settings that belong to it (tempo, effects, STS).
        var kind: Int
        /// Bank and position. A style and its settings share it.
        var slot: Int
        var packed: Bool
        var body: [UInt8]
        var tag = 0

        func unpacked(_ budget: inout Budget) throws -> [UInt8] {
            let size = packed ? try KorgSet.unpackedSize(body) : body.count
            guard size <= min(KorgSet.maxUnpackedChunk, budget.unpacked) else { throw FormatError("The style is too large.") }
            // Counted first, so that data which turns out to be damaged uses up the limit too.
            budget.unpacked -= size
            return packed ? try KorgSet.unpack(body, limit: size) : body
        }
    }

    typealias Chunk = (tag: Int, body: [UInt8])

    /// Splits a byte run into tagged chunks, which must fill it exactly.
    static func chunks(_ bytes: [UInt8]) throws -> [Chunk] {
        var r = ByteReader(bytes), out: [Chunk] = []
        while r.remaining > 0 {
            let tag = try r.be32(), n = try r.be32()
            out.append((tag, Array(try r.take(n))))
        }
        return out
    }

    static func container(_ data: Data) throws -> [Resource] {
        var r = ByteReader(data)
        guard r.remaining >= 8, try r.be32() == 0x0100_0114 else { throw FormatError("This is not a Korg Pa file.") }
        let all = try chunks(Array(try r.take(try r.be32())))
        guard all.count >= 3, all[0].tag == 0x0200_0018, all[0].body.count >= 11,
              all[0].body[7..<11].elementsEqual("KORF".utf8), all[all.count - 1].tag >> 24 == 0xFE
        else { throw FormatError("This is not a Korg Pa file.") }

        var entries: [(name: String, id: [UInt8])] = []
        var t = ByteReader(all[1].body)
        switch all[1].tag {
        case 0x0500_0018:
            while t.remaining > 0 { entries.append((try t.text(18), Array(try t.take(6)))) }
        case 0x0501_0018, 0x0501_0118:
            while t.remaining > 0 {
                var e = ByteReader(Array(try t.take(try t.be16()))), name = "", id: [UInt8] = []
                for _ in 0..<(try e.be16()) {
                    let field = try e.be16(), n = try e.be16()
                    var f = ByteReader(Array(try e.take(n)))
                    if field == 2 { name = try f.text(n) } else if field == 0 { id = Array(try f.take(n)) }
                }
                entries.append((name, id))
            }
        default: throw FormatError("This Korg file has an unknown table of contents.")
        }
        let body = all[2..<(all.count - 1)]
        guard entries.count == body.count, entries.allSatisfy({ $0.id.count >= 3 }) else {
            throw FormatError("The Korg file's table of contents is damaged.")
        }
        return zip(entries, body).map { e, c in
            Resource(name: e.name, kind: Int(e.id[0]), slot: Int(e.id[1]) << 8 | Int(e.id[2]), packed: c.tag & 0x20 != 0, body: c.body, tag: c.tag)
        }
    }

    static func unpackedSize(_ b: [UInt8]) throws -> Int {
        guard b.count >= 12, b[0] == 0x4F, b[1] == 0x43, b[2] == 0x33, b[3] == 0x31 || b[3] == 0x32 else { throw FormatError("The compressed data is damaged.") }
        return Int(b[4]) | Int(b[5]) << 8 | Int(b[6]) << 16 | Int(b[7]) << 24
    }

    /// OC31 and OC32 are the same LZ77 stream: runs of literals, copies at three distance ranges, then a checksum.
    static func unpack(_ b: [UInt8], limit: Int) throws -> [UInt8] {
        let damaged = FormatError("The compressed data is damaged.")
        let size = try unpackedSize(b)
        guard size <= limit else { throw FormatError("The compressed data is too large.") }
        var out: [UInt8] = [], p = 8
        out.reserveCapacity(size)

        func next() throws -> Int {
            guard p < b.count else { throw damaged }
            defer { p += 1 }
            return Int(b[p])
        }
        func literals(_ n: Int) throws {
            guard n <= b.count - p, n <= size - out.count else { throw damaged }
            out.append(contentsOf: b[p..<p + n]); p += n
        }
        while true {
            let op = try next()
            if op < 0x10 {
                if op == 0 { try literals(18 + next()); continue }
                if op > 1 { try literals(op + 2); continue }
                let n = try next() << 8 | next()
                if n == 0 { break }
                try literals(n)
                continue
            }
            let length: Int, distance: Int, tail: Int
            if op >= 0x40 {
                let a = try next()
                length = op >> 5 + 1; distance = (op & 31) << 6 + a >> 2 + 1; tail = a & 3
            } else {
                let far = op < 0x20, m = op & (far ? 7 : 31)
                if m == 0 { length = try (far ? 10 : 34) + next() } else if m == 1 { length = try next() << 8 | next() } else { length = m + 2 }
                let a = try next(), c = try next()
                distance = a << 6 + c >> 2 + 1 + (far ? 16384 + (op & 8) << 11 : 0); tail = c & 3
            }
            guard distance <= out.count, length <= size - out.count else { throw damaged }
            for _ in 0..<length { out.append(out[out.count - distance]) }
            try literals(tail)
        }
        guard out.count == size, try next() == Int(out.reduce(0, ^)) else { throw damaged }
        return out
    }

    // MARK: Events

    struct Event {
        var tick: Int, kind: Int, a: Int, b: Int
        var meta: ArraySlice<UInt8> = []
    }

    /// Reads one event stream. Delta bytes all have the top bit set, and a zero delta is simply absent.
    /// The times must add up to the stated length, which catches damage that would otherwise turn into wrong notes.
    static func events(_ b: [UInt8], _ budget: inout Budget) throws -> (length: Int, events: [Event], tail: ArraySlice<UInt8>) {
        let damaged = FormatError("A pattern is damaged.")
        var r = ByteReader(b)
        let length = try r.be32(), size = try r.be32()
        guard size <= r.remaining, length <= maxLength else { throw damaged }
        let end = r.pos + size
        var out: [Event] = [], p = r.pos, tick = 0
        while p < end {
            var delta = 0, digits = 0
            while p < end, b[p] >= 0x80 {
                delta = delta << 7 | Int(b[p] & 0x7F); p += 1; digits += 1
                guard digits <= 4 else { throw damaged }
            }
            tick += delta
            guard tick <= length, p < end else { throw damaged }
            var kind = Int(b[p]); p += 1
            // 0x40 announces one more byte, normally the MIDI channel. The track is already known, so it adds nothing.
            if kind & 0x40 != 0 { kind &= 0x3F; p += 1 }
            let extra = kind == 9 ? 3 : kind == 5 ? 1 : 2
            guard [0, 1, 3, 5, 6, 9, 12, 13].contains(kind), extra <= end - p else { throw damaged }
            var e = Event(tick: tick, kind: kind, a: Int(b[p]), b: extra == 1 ? 0 : Int(b[p + 1] & 0x7F))
            if kind == 9 {
                let n = Int(b[p + 1]) << 8 | Int(b[p + 2])
                guard n <= end - p - 3 else { throw damaged }
                e.meta = b[(p + 3)..<(p + 3 + n)]
                p += n
            } else {
                e.a &= 0x7F
            }
            p += extra
            if kind == 9, e.a == 0x2F {
                guard p == end, tick == length else { throw damaged }
                try budget.spend(out.count)
                return (length, out, b[end...])
            }
            out.append(e)
        }
        throw damaged
    }

    struct Phrase {
        /// 0 drum, 1 bass, 2 accompaniment, 3 guitar.
        var kind: Int
        var length: Int
        var notes: [(tick: Int, length: Int, key: Int, velocity: Int, noise: Bool)] = []
        var controls: [(tick: Int, status: UInt8, a: UInt8, b: UInt8)] = []
        /// The chord type and key it was recorded in.
        var chord: (type: Int, key: Int)?
        var source: SourceChord? {
            chord.flatMap { c in KorgSet.chordTypes.indices.contains(c.type) ? SourceChord(root: c.key, type: KorgSet.chordTypes[c.type]) : nil }
        }

        init(_ c: Chunk, _ budget: inout Budget) throws {
            kind = c.tag >> 24 - 2
            guard (0...3).contains(kind) else { throw FormatError("The style has an unknown kind of pattern.") }
            let (length, events, tail) = try KorgSet.events(c.body, &budget)
            self.length = length
            // The notes waiting for their end, by key, oldest first. `ended` counts those already dealt with.
            // RX noises (13 on, 12 off) are a second set of 128 keys, so a noise never ends a note.
            var open = [[Int]](repeating: [], count: 256), ended = [Int](repeating: 0, count: 256)
            for e in events {
                let noise = e.kind >= 12, slot = noise ? 128 + e.a : e.a
                switch e.kind {
                case 1, 13:
                    open[slot].append(notes.count)
                    notes.append((e.tick, length - e.tick, e.a, max(1, e.b), noise))
                case 0, 12:
                    if ended[slot] < open[slot].count {
                        let i = open[slot][ended[slot]]
                        notes[i].length = max(1, e.tick - notes[i].tick); ended[slot] += 1
                    }
                case 3: controls.append((e.tick, 0xB0, UInt8(e.a), UInt8(e.b)))
                case 5: controls.append((e.tick, 0xD0, UInt8(e.a), 0))
                case 6: controls.append((e.tick, 0xE0, UInt8(e.a), UInt8(e.b)))
                default: break
                }
            }
            if kind > 0, tail.count >= 2 {
                let type = Int(tail[tail.startIndex]), key = Int(tail[tail.startIndex + 1])
                if type < 128, key < 12 { chord = (type, key) }
            }
        }
    }

    // MARK: Styles

    /// The order in which a style stores its elements.
    static let elements: [PartID] = [
        PartID(.variation, 1), PartID(.variation, 2), PartID(.variation, 3), PartID(.variation, 4),
        PartID(.intro, 1), PartID(.intro, 2), PartID(.fill, 1), PartID(.fill, 2), PartID(.ending, 1), PartID(.ending, 2),
        PartID(.breakdown, 1), PartID(.intro, 3), PartID(.ending, 3), PartID(.fill, 3), PartID(.fill, 4),
    ]
    static let tracks: [StyleTrack] = [.drum, .perc, .bass, .acc1, .acc2, .acc3, .acc4, .acc5]
    /// Chord types by number, in the order of the Chord Table in Korg's manuals. Older styles stop before the last two.
    static let chordTypes = ["Maj", "Maj6", "Maj7", "Maj7b5", "sus4", "sus2", "Maj7sus4", "m", "m6", "m7", "m7b5", "mM7", "7", "7b5", "7sus4",
                             "dim", "dimM7", "aug", "7aug", "Maj7aug", "1+5", "1+8", "b5", "dim7"]

    /// Reads everything but the tempo, which is in the settings.
    static func style(_ r: Resource, _ budget: inout Budget, pad: Bool = false) throws -> (style: Style, notes: [String]) {
        let damaged = FormatError("The style's structure is damaged.")
        let root = try chunks(try r.unpacked(&budget))
        guard root.count == 1, root[0].tag >> 24 == 1 else { throw damaged }
        let top = try chunks(root[0].body)
        guard top.count >= 2, top[0].tag >> 24 == 1, top[0].tag & 8 != 0, top[1].tag == 0x0200_0000,
              top[2...].allSatisfy({ $0.tag == 0x0300_0000 }) else { throw damaged }

        var h = ByteReader(top[0].body)
        let inner = try h.text(Int(try h.u8()))
        try h.skip(3)
        let present = try h.be16()
        var ids = Self.elements
        // Newer pads store either all fifteen elements, or only the first, whatever the version says.
        if root[0].tag >> 16 & 0xFF < 5 || (pad && top.count - 2 != ids.count) {
            // Older styles store only the elements they have, listed in a bit mask.
            ids = ids.indices.filter { present >> $0 & 1 == 1 }.map { Self.elements[$0] }
        }
        guard top.count - 2 == ids.count else { throw damaged }

        // Chord variations share phrases through a list of phrase numbers, used up in order.
        let pool = try chunks(top[1].body)
        guard let list = pool.first, list.tag == 0x0100_0008 else { throw damaged }
        let phrases = try pool.dropFirst().map { try Phrase($0, &budget) }
        var l = ByteReader(list.body), slots: [Int] = []
        guard try l.be16() == phrases.count else { throw damaged }
        for _ in 0..<(try l.be16()) { slots.append(try l.be16() - 1) }
        guard slots.allSatisfy(phrases.indices.contains) else { throw damaged }
        var nextSlot = 0

        var style = Style(name: r.name.isEmpty ? inner : r.name), log = Log()
        style.ppq = ppq
        for (id, chunk) in zip(ids, top[2...]) {
            let parts = try chunks(chunk.body)
            guard parts.count >= 2, parts[0].tag >> 24 == 1, parts[1].tag >> 24 == 2,
                  parts[2...].allSatisfy({ $0.tag == 0x0300_0008 }) else { throw damaged }
            let setup = parts[0].body, sounds = parts[1].body
            let at = parts[0].tag >> 16 & 0xFF == 0 ? 2 : 1
            guard setup.count > at, sounds.count >= 48 else { throw damaged }
            let numbers = (0..<8).filter { setup[0] >> $0 & 1 == 1 }.map { $0 + 1 }
            guard numbers.count == parts.count - 2, numbers.allSatisfy({ $0 <= id.element.chordVariations }) else { throw damaged }
            let beats = Int(setup[at] >> 3), unit = 1 << Int(setup[at] & 7)
            guard beats > 0, unit <= 32 else { throw damaged }
            // The Chord Table: its length, then which chord variation plays each chord type.
            let table = setup.dropFirst(at + 2).prefix(Int(setup.dropFirst(at + 1).first ?? 0)).map { Int($0) + 1 }
            var filled: [Int] = []

            for (number, c) in zip(numbers, parts[2...]) {
                let (length, events, tail) = try Self.events(c.body, &budget)
                guard let n = tail.first.map(Int.init), tail.count == 1 + 2 * n, nextSlot + n <= slots.count else { throw damaged }
                if n == 0 { continue }
                let mine = slots[nextSlot..<(nextSlot + n)].map { phrases[$0] }
                nextSlot += n
                var targets: [Int] = []
                for i in 0..<n {
                    let kind = Int(tail[tail.startIndex + 1 + 2 * i]), track = Int(tail[tail.startIndex + 2 + 2 * i])
                    guard kind == mine[i].kind, track < 8 else { throw damaged }
                    targets.append(track)
                }

                // Only a pad's first section plays. Pads copied from styles carry the other fourteen as empty leftovers.
                if pad, id != Self.elements[0] || number > 1 { continue }
                let part = PartID(id.element, id.number, number)
                filled.append(number)
                var cv = ChordVariation(bars: 1, beats: beats, beatUnit: unit)
                cv.bars = max(1, (length + cv.barTicks(ppq) - 1) / cv.barTicks(ppq))
                let lead: StyleTrack? = pad ? [.drum, .bass, .acc1, .acc1][mine[0].kind] : nil
                for (i, t) in Self.tracks.enumerated() {
                    // A pad's sound is in the first place, even for a melody.
                    if pad, i > 0 { continue }
                    let t = lead ?? t
                    let s = sounds[(sounds.startIndex + 6 * i)...].prefix(4).map { $0 < 128 ? Int($0) : nil }
                    cv.tracks[t.rawValue].expression = s[0]
                    cv.tracks[t.rawValue].bankMSB = s[1]
                    cv.tracks[t.rawValue].bankLSB = s[2]
                    cv.tracks[t.rawValue].program = s[3]
                }

                func place(_ i: Int, _ from: Int, _ to: Int) throws {
                    let p = mine[i], t = lead ?? Self.tracks[targets[i]]
                    guard to > from, p.length > 0 else { return }
                    log.add(p, t, part)
                    if p.kind != 3, !p.notes.isEmpty { log.addSound(Int(sounds[6 * targets[i] + 1]), Int(sounds[6 * targets[i] + 2]), t) }
                    if p.kind == 1 || p.kind == 2, !p.notes.isEmpty { log.addSettings(sounds, targets[i], t, part) }
                    if p.kind == 3 { return }
                    if !t.isDrums, !p.notes.isEmpty, cv.tracks[t.rawValue].source == nil { cv.tracks[t.rawValue].source = p.source }
                    for start in stride(from: from, to: to, by: p.length) {
                        try budget.spend(p.notes.count + p.controls.count + 1)
                        for n in p.notes where n.tick < to - start {
                            let tick = start + n.tick
                            cv.tracks[t.rawValue].notes.append(StyleNote(tick: tick, length: min(n.length, to - tick), key: n.key, velocity: n.velocity, isNoise: n.noise))
                            if n.noise { log.noises += 1 }
                        }
                        for e in p.controls where e.tick < to - start {
                            cv.tracks[t.rawValue].controls.append(MIDIEvent(start + e.tick, .channel(status: e.status | UInt8(t.channel), d1: e.a, d2: e.b)))
                        }
                    }
                }
                // Start and stop messages chain phrases along a track. A phrase repeats until it is stopped.
                var playing: [Int: Int] = [:]
                for e in events where e.kind == 9 && e.a == 0x7E {
                    guard e.meta.count >= 2 else { throw damaged }
                    let code = e.meta[e.meta.startIndex], i = Int(e.meta[e.meta.startIndex + 1])
                    if code == 2 { log.tempoChanges.insert(part); continue }
                    guard code == 3 || code == 4, i < n else { throw damaged }
                    if let from = playing.removeValue(forKey: i) { try place(i, from, e.tick) }
                    if code == 3 { playing[i] = e.tick }
                }
                for (i, from) in playing.sorted(by: { $0.key < $1.key }) { try place(i, from, length) }
                style.parts[part] = cv
            }
            // With one chord variation, or a table that always picks the same one, there is nothing to choose between.
            let used = Set(table)
            guard filled.count > 1, !table.isEmpty, table.count <= Self.chordTypes.count else { continue }
            for n in filled {
                let part = PartID(id.element, id.number, n)
                if !used.contains(n) { log.unused.insert(part) } else if used.count > 1 {
                    style.parts[part]!.chords = table.indices.filter { table[$0] == n }.map { Self.chordTypes[$0] }
                    log.hasChordTable = true
                }
            }
        }
        guard nextSlot == slots.count else { throw damaged }

        return (style, (log.hasMusic ? [] : ["This style contains no patterns."]) + log.notes())
    }

    /// The settings have had three layouts. The tempo is one byte, after a byte of unknown flags.
    static func tempo(_ r: Resource, _ budget: inout Budget) throws -> Int {
        func inside(_ c: [Chunk], _ tag: Int) throws -> [Chunk] {
            guard let x = c.first(where: { $0.tag == tag }) else { throw FormatError("The style settings are damaged.") }
            return try chunks(x.body)
        }
        let top = try chunks(try r.unpacked(&budget))
        var bytes: ByteReader
        if let old = top.first(where: { $0.tag == 0x0000_0008 || $0.tag == 0x0001_0008 }) {
            bytes = ByteReader(old.body)
            try bytes.skip(17)
        } else {
            let main = try inside(try inside(top, 0), 0x0100_0000)
            if let c = main.first(where: { $0.tag == 0x0400_0108 }) {
                bytes = ByteReader(c.body)
                try bytes.skip(7)
            } else if let c = main.first(where: { $0.tag == 0x0402_0008 }) {
                bytes = ByteReader(c.body)
                try bytes.skip(8)
                for _ in 0..<2 { while try bytes.u8() != 0 {} }
                try bytes.skip(try bytes.be32() + 1)
            } else { throw FormatError("The style settings are of an unknown version.") }
        }
        let bpm = Int(try bytes.u8())
        guard bpm >= 20 else { throw FormatError("The tempo is out of range.") }
        return bpm
    }

    // MARK: Import notes

    /// Collects what the app cannot represent, so that nothing is dropped silently.
    struct Log {
        var tempoChanges = Set<PartID>(), unused = Set<PartID>(), hasChordTable = false, hasMusic = false, noises = 0, guitarNoises = false
        var guitar = [PartID: Set<StyleTrack>]()
        private var drums = Set<StyleTrack>()
        private var chords: [String: Int] = [:], unknownChords = false
        private var ranges: [String: [PartID: Set<StyleTrack>]] = [:], tables: [Int: [PartID: Set<StyleTrack>]] = [:], odd = [PartID: Set<StyleTrack>]()
        private var userSounds = Set<StyleTrack>()

        /// Banks 120 and 121 with 64 or more after them hold the sounds a user loaded: USER01.PCG, USER02.PCG, USERDK.PCG.
        mutating func addSound(_ msb: Int?, _ lsb: Int?, _ t: StyleTrack) {
            if let msb, let lsb, [120, 121].contains(msb), (64...127).contains(lsb) { userSounds.insert(t) }
        }
        mutating func addChord(_ c: SourceChord?) {
            if let c { chords[c.name, default: 0] += 1 } else { unknownChords = true }
        }

        mutating func add(_ p: Phrase, _ t: StyleTrack, _ part: PartID) {
            if !p.notes.isEmpty { hasMusic = true }
            if p.kind == 3 {
                if !p.notes.isEmpty { guitar[part, default: []].insert(t) }
                if p.notes.contains(where: \.noise) { guitarNoises = true }
                return
            }
            if p.kind == 0, !t.isDrums, !p.notes.isEmpty { drums.insert(t) }
            if p.chord != nil, !p.notes.isEmpty { addChord(p.source) }
        }

        /// Settings of a bass or accompaniment track that a MIDI file cannot carry. `sounds` holds 6 bytes per track,
        /// then, depending on its version, 4 to 6 lists of one byte per track. Only the fourth list is identified.
        mutating func addSettings(_ sounds: [UInt8], _ i: Int, _ t: StyleTrack, _ part: PartID) {
            let low = Int(sounds[6 * i + 4]), high = Int(sounds[6 * i + 5])
            if low > 21 || high < 108, low <= high, high < 128 { ranges["\(noteName(low)) to \(noteName(high))", default: [:]][part, default: []].insert(t) }
            for (list, usual) in [0, 0, 0, nil, 4, 0].enumerated() where 48 + 8 * list + i < sounds.count {
                let v = Int(sounds[48 + 8 * list + i])
                if let usual { if v != usual { odd[part, default: []].insert(t) } } else { tables[v, default: [:]][part, default: []].insert(t) }
            }
        }

        func list(_ items: [String], _ limit: Int = 8) -> String {
            items.prefix(limit).joined(separator: ", ") + (items.count > limit ? " and \(items.count - limit) more" : "")
        }
        private func places(_ p: [PartID: Set<StyleTrack>], _ limit: Int = 8) -> String {
            list(p.sorted { $0.key < $1.key }.map { "\($0.key.marker) \(StyleTrack.allCases.filter($0.value.contains).map(\.title).joined(separator: "/"))" }, limit)
        }

        func notes() -> [String] {
            var out: [String] = []
            if !guitar.isEmpty { out.append("Guitar Mode tracks hold strumming commands, not notes, so they are left empty and the style will sound incomplete: \(places(guitar)).\(guitarNoises ? " Their RX noises are left out too." : "")") }
            if !userSounds.isEmpty {
                out.append("Some tracks use sounds stored in the original set, not built into the keyboard: \(StyleTrack.allCases.filter(userSounds.contains).map(\.title).joined(separator: ", ")). Load that set's sounds first, or choose other sounds.")
            }
            if let main = chords.min(by: { ($1.value, $0.key) < ($0.value, $1.key) })?.key {
                out.append("\(chords.count == 1 ? "Recorded" : "Mostly recorded") in \(main). The mixer shows the key and chord of each track. Set the same Key/Chord on the keyboard.")
            }
            if unknownChords { out.append("Some tracks were recorded on a chord type this app does not know. Their key and chord is shown as Not set.") }
            if hasChordTable { out.append("Some sections play a different chord variation for some chords. Each one shows its chords. Set the same Chord Table on the keyboard.") }
            if !unused.isEmpty { out.append("The original Chord Table seems never to play these chord variations: \(list(unused.sorted().map(\.marker))).") }
            // Parallel/Fifth is by far the most common, so only the others are listed.
            let names = [0: "Parallel/Root", 2: "Parallel/i-Series", 3: "Parallel/No Transpose", 32: "Fixed/Chord", 35: "Fixed/No Transpose"]
            let ntt = tables.filter { $0.key != 1 }.sorted { $0.key < $1.key }.map { "\(names[$0.key] ?? "unknown type \($0.key)") on \(places($0.value, 4))" }
            if !ntt.isEmpty { out.append("Set NTT on the keyboard to Parallel/Fifth, except on some tracks. The file seems to ask for \(ntt.joined(separator: "; ")).") }
            if !ranges.isEmpty { out.append("Some tracks had a limited key range: \(list(ranges.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { "\($0.key) on \(places($0.value, 2))" }, 4)).") }
            if !odd.isEmpty { out.append("Some tracks have settings this app could not identify. Compare them with the original: \(places(odd)).") }
            if !drums.isEmpty { out.append("These tracks play drum patterns, so set their Track Type to Drum: \(StyleTrack.allCases.filter(drums.contains).map(\.title).joined(separator: ", ")).") }
            if noises == 1 { out.append("One RX noise, such as a string squeak, is kept and exported. You don't hear it here, because only the keyboard's own sounds have it.") }
            if noises > 1 { out.append("\(noises) RX noises, such as string squeaks, are kept and exported. You don't hear them here, because only the keyboard's own sounds have them.") }
            if !tempoChanges.isEmpty { out.append("Tempo changes inside a part were left out: \(list(tempoChanges.sorted().map(\.marker))).") }
            return out
        }
    }
}
