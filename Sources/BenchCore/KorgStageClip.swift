import Foundation

/// The MIDI file of one track of a Pa5X style, taken apart so that what is not changed keeps its bytes.
struct KorgStageClip {
    struct Event {
        var tick: Int
        /// Whole, also where the file leaves out a status byte that repeats.
        var bytes: [UInt8]
        var isRunning = false
        var status: UInt8 { bytes[0] }
        var isChannel: Bool { status < 0xF0 }
        var isOn: Bool { status & 0xF0 == 0x90 && bytes[2] & 127 > 0 }
        var isOff: Bool { status & 0xF0 == 0x80 || status & 0xF0 == 0x90 && !isOn }
        /// What the reader makes of a controller, a bend, a pressure or a change of sound.
        func control(from: Int, channel: Int) -> MIDIEvent? {
            guard isChannel, !isOn, !isOff else { return nil }
            return MIDIEvent(max(0, tick - from), .channel(status: status & 0xF0 | UInt8(channel), d1: bytes[1] & 127, d2: bytes.count > 2 ? bytes[2] & 127 : 0))
        }
    }
    struct Track {
        var events: [Event] = [], end = 0
        /// The track as it was found. Gone once something is changed.
        fileprivate var raw: [UInt8]?
        /// Anything after the end mark.
        fileprivate var tail: [UInt8] = []

        init(end: Int) { self.end = end }

        init(_ body: [UInt8]) throws {
            var r = ByteReader(body), tick = 0, running: UInt8 = 0
            func varlen(_ r: inout ByteReader) throws -> Int {
                var v = 0
                for _ in 0..<4 { let b = Int(try r.u8()); v = v << 7 | b & 127; if b < 128 { return v } }
                throw FormatError("A pattern is damaged.")
            }
            while r.remaining > 0 {
                tick += try varlen(&r)
                let from = r.pos, b = try r.u8()
                if b == 0xFF {
                    let type = try r.u8()
                    try r.skip(try varlen(&r))
                    if type == 0x2F { tail = Array(r.bytes[r.pos...]); break }
                    events.append(Event(tick: tick, bytes: Array(r.bytes[from..<r.pos])))
                } else if b == 0xF0 || b == 0xF7 {
                    try r.skip(try varlen(&r))
                    events.append(Event(tick: tick, bytes: Array(r.bytes[from..<r.pos])))
                } else {
                    let first = b < 128 ? b : try r.u8()
                    if b >= 128 { running = b }
                    guard running >= 128, running < 0xF0 else { throw FormatError("A pattern is damaged.") }
                    events.append(Event(tick: tick, bytes: [running, first] + (running & 0xE0 != 0xC0 ? [try r.u8()] : []), isRunning: b < 128))
                }
            }
            end = tick; raw = body
        }

        mutating func touch() { raw = nil }

        var body: [UInt8] {
            if let raw { return raw }
            var out: [UInt8] = [], now = 0, last: UInt8 = 0
            func varlen(_ v: Int) -> [UInt8] { var o = [UInt8(v & 127)], x = v >> 7; while x > 0 { o.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }; return o }
            for e in events {
                out += varlen(e.tick - now); now = e.tick
                out += e.isChannel && e.isRunning && e.status == last ? Array(e.bytes.dropFirst()) : e.bytes
                last = e.isChannel ? e.status : 0
            }
            return out + varlen(end - now) + [0xFF, 0x2F, 0] + tail
        }

        /// The notes as the reader pairs them, with the places of their two events.
        func notes(from: Int) -> [(note: [Int], on: Int, off: Int?)] {
            var out: [(note: [Int], on: Int, off: Int?)] = [], open: [UInt8: NoteQueue] = [:]
            for (i, e) in events.enumerated() where e.isOn || e.isOff {
                let key = e.bytes[1] & 127
                if e.isOn {
                    open[key, default: NoteQueue()].push(out.count)
                    out.append(([e.tick - from, max(1, end - e.tick), Int(key), Int(e.bytes[2] & 127)], i, nil))
                } else if let n = open[key]?.pop() { out[n].off = i; out[n].note[1] = max(1, e.tick - from - out[n].note[0]) }
            }
            return out
        }
    }
    private var head: [UInt8], tail: [UInt8]
    var tracks: [Track]

    init(_ b: [UInt8]) throws {
        var r = ByteReader(b)
        head = Array(try r.take(14)); tracks = []
        for _ in 0..<(Int(head[10]) << 8 | Int(head[11])) {
            guard try r.tag() == "MTrk" else { throw FormatError("A pattern is damaged.") }
            tracks.append(try Track(Array(try r.take(try r.be32()))))
        }
        tail = Array(r.bytes[r.pos...])
        guard head.starts(with: Array("MThd".utf8) + [0, 0, 0, 6, 0]), !tracks.isEmpty, bytes == b else { throw FormatError("A pattern is damaged.") }
    }

    var bytes: [UInt8] {
        // Only a file of the kind 1 may hold several tracks.
        var out = Array(head.prefix(8))
        out += [0, tracks.count > 1 ? max(1, head[9]) : head[9]]
        out += KorgBank.be16(tracks.count)
        out += head.suffix(2)
        for t in tracks {
            let b = t.body
            out += Array("MTrk".utf8)
            out += KorgBank.be32(b.count)
            out += b
        }
        return out + tail
    }
    /// Where the music starts.
    var from: Int { tracks[0].end }
    func length(_ k: Int) -> Int? { k + 1 < tracks.count ? max(0, tracks[k + 1].end - from) : nil }
    private var usesRunning: Bool { tracks.contains { $0.events.contains(where: \.isRunning) } }
    private var channel: UInt8 { (tracks.dropFirst() + tracks.prefix(1)).lazy.flatMap(\.events).first(where: \.isChannel).map { $0.status & 15 } ?? 0 }

    // MARK: Music

    /// Everything about notes but their identity, in one order. Of notes on one key that overlap, a MIDI file cannot say which one an
    /// end belongs to: it goes to the one that began first.
    static func plain(_ notes: some Sequence<[Int]>) -> [[Int]] {
        Dictionary(grouping: notes) { $0[2] }.sorted { $0.key < $1.key }.flatMap { k, n in
            let n = n.sorted { ($0[0], $0[3]) < ($1[0], $1[3]) }
            return zip(n, n.map { $0[0] + $0[1] }.sorted()).map { [$0[0], $1, k, $0[3]] }
        }
    }
    static func bare(_ d: TrackData) -> [[Int]] { d.notes.map { [$0.tick, $0.length, $0.key, $0.velocity] } }
    static func inOrder(_ e: [MIDIEvent]) -> [MIDIEvent] { e.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element) }
    static func same(_ a: TrackData, _ b: TrackData) -> Bool { plain(bare(a)) == plain(bare(b)) && inOrder(a.controls) == inOrder(b.controls) }

    /// Makes chord variation `k` play this and last `length` ticks. Events that were there and still fit keep their place and bytes.
    /// Chord variations before it that have no track yet get an empty one, with the length that `others` gives.
    /// Gives the number of events of other kinds that lay beyond the new end and are gone.
    mutating func set(_ k: Int, _ d: TrackData, length: Int, others: (Int) -> Int?) -> Int {
        let running = usesRunning, channel = channel, from = from
        while tracks.count < k + 2 { var t = Track(end: from + (others(tracks.count - 1) ?? length)); t.touch(); tracks.append(t) }
        let was = tracks[k + 1]
        var lost = 0
        for keep in [true, false] {
            let t = Self.edited(was, d, from, length, channel, running, keep, &lost)
            tracks[k + 1] = t
            // Old and new notes on one key can get in each other's way. Then all of them are written afresh.
            if Self.plain(t.notes(from: from).map(\.note)) == Self.plain(Self.bare(d)) { break }
        }
        return lost
    }

    private static func edited(_ was: Track, _ d: TrackData, _ from: Int, _ length: Int, _ channel: UInt8, _ running: Bool, _ keep: Bool, _ lost: inout Int) -> Track {
        var gone = Set<Int>(), want = Dictionary(bare(d).map { ($0, 1) }, uniquingKeysWith: +), paired = Set<Int>()
        for n in was.notes(from: from) {
            paired.formUnion([n.on, n.off ?? n.on])
            if keep, n.off != nil, let left = want[n.note], left > 0 { want[n.note] = left - 1 } else { gone.formUnion([n.on, n.off ?? n.on]) }
        }
        if !keep { gone.formUnion(was.events.indices.filter { was.events[$0].isOff }) }
        // Controllers are compared tick by tick, because their order can matter.
        typealias Key = [UInt8]
        func key(_ e: MIDIEvent) -> Key { if case let .channel(s, a, b) = e.kind { [s & 0xF0, a, b] } else { [] } }
        let there = was.events.enumerated().compactMap { i, e in e.control(from: from, channel: 0).map { (tick: $0.tick, place: i, key: key($0)) } }
        let old = Dictionary(grouping: there, by: \.tick), new = Dictionary(grouping: inOrder(d.controls), by: \.tick)
        var added: [Int: [Event]] = [:]
        for (tick, list) in old where list.map(\.key) != (new[tick] ?? []).map(key) { gone.formUnion(list.map(\.place)) }
        for (tick, list) in new where (old[tick] ?? []).map(\.key) != list.map(key) {
            added[from + tick] = list.map { let k = key($0); return Event(tick: from + tick, bytes: [k[0] | channel, k[1]] + (k[0] & 0xE0 != 0xC0 ? [k[2]] : []), isRunning: running) }
        }

        var ons: [Int: [Event]] = [:], offs: [Int: [Event]] = [:]
        for (n, count) in want.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
            for _ in 0..<count {
                ons[from + n[0], default: []].append(Event(tick: from + n[0], bytes: [0x90 | channel, UInt8(n[2]), UInt8(n[3])], isRunning: running))
                offs[from + n[0] + n[1], default: []].append(Event(tick: from + n[0] + n[1], bytes: [0x80 | channel, UInt8(n[2]), 64], isRunning: running))
            }
        }
        let end = from + length
        lost = 0
        var kept: [Int: [Event]] = [:]
        for (i, e) in was.events.enumerated() where !gone.contains(i) {
            if e.tick > end { if !e.isChannel { lost += 1 }; continue }
            kept[e.tick, default: []].append(e)
        }
        var t = was
        t.touch(); t.end = end; t.events = []
        // Ends first, then controllers, then what begins.
        for tick in Set(kept.keys).union(ons.keys).union(offs.keys).union(added.keys).sorted() {
            var here = kept[tick] ?? []
            here.insert(contentsOf: added[tick] ?? [], at: here.firstIndex(where: \.isOn) ?? here.count)
            t.events += (offs[tick] ?? []) + here + (ons[tick] ?? [])
        }
        return t
    }

    // MARK: Sound

    /// The sound, volume and expression in the set-up bar.
    var setup: TrackData {
        var d = TrackData()
        for e in tracks[0].events where e.isChannel {
            if e.status & 0xF0 == 0xC0 { d.program = d.program ?? Int(e.bytes[1] & 127) }
            guard e.status & 0xF0 == 0xB0 else { continue }
            let v = Int(e.bytes[2] & 127)
            switch e.bytes[1] & 127 { case 0: d.bankMSB = d.bankMSB ?? v; case 32: d.bankLSB = d.bankLSB ?? v; case 7: d.volume = d.volume ?? v; case 11: d.expression = d.expression ?? v; default: break }
        }
        return d
    }
    /// A controller of the set-up bar, or with nil the change of sound. Where the file has none, it goes after the bank and sound.
    mutating func setUp(_ controller: UInt8?, _ value: Int) {
        func fits(_ e: Event) -> Bool { controller.map { e.status & 0xF0 == 0xB0 && e.bytes[1] & 127 == $0 } ?? (e.status & 0xF0 == 0xC0) }
        let v = UInt8(clamp(value, 0, 127)), at = tracks[0].events.indices.filter { tracks[0].events[$0].isChannel && fits(tracks[0].events[$0]) }
        let running = usesRunning, channel = channel
        tracks[0].touch()
        guard at.isEmpty else { for i in at { tracks[0].events[i].bytes[controller == nil ? 1 : 2] = v }; return }
        // A bank only counts if it comes before the change of sound.
        let sound = tracks[0].events.firstIndex { $0.status & 0xF0 == 0xC0 }, isBank = controller == 0 || controller == 32
        let place = isBank ? sound ?? tracks[0].events.count : sound.map { $0 + 1 } ?? tracks[0].events.count
        let tick = place < tracks[0].events.count && isBank ? tracks[0].events[place].tick : place > 0 ? tracks[0].events[place - 1].tick : min(24, tracks[0].end)
        tracks[0].events.insert(Event(tick: tick, bytes: controller.map { [0xB0 | channel, $0, v] } ?? [0xC0 | channel, v], isRunning: running), at: place)
    }

    /// Microseconds per quarter note. Gives false where the file holds another tempo than `old`, and leaves it.
    mutating func setTempo(_ old: Int, _ new: Int) -> Bool {
        var isKnown = true
        for t in tracks.indices {
            for i in tracks[t].events.indices where tracks[t].events[i].bytes.starts(with: [0xFF, 0x51, 3]) {
                guard tracks[t].events[i].bytes.suffix(3).reduce(0, { $0 << 8 | Int($1) }) == old else { isKnown = false; continue }
                tracks[t].touch(); tracks[t].events[i].bytes = [0xFF, 0x51, 3] + KorgBank.be32(new).suffix(3)
            }
        }
        return isKnown
    }
}

/// XML that is changed in place, so that everything around the change keeps its bytes. One byte is one character here.
struct KorgStageText {
    private(set) var text: NSString
    init(_ b: [UInt8]) { text = (String(bytes: b, encoding: .isoLatin1) ?? "") as NSString }
    var bytes: [UInt8] { Array((text as String).data(using: .isoLatin1) ?? Data()) }

    func find(_ pattern: String) -> [NSTextCheckingResult] {
        (try? NSRegularExpression(pattern: pattern, options: .dotMatchesLineSeparators))?.matches(in: text as String, range: NSRange(location: 0, length: text.length)) ?? []
    }
    func part(_ m: NSTextCheckingResult, _ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : text.substring(with: m.range(at: i)) }
    mutating func replace(_ at: NSRange, _ s: String) { put(s, at: at) }
    private mutating func put(_ s: String, at: NSRange) { text = text.replacingCharacters(in: at, with: s) as NSString }

    static func escaped(_ s: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&apos;")].reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
    static func pattern(_ tag: String, _ attribute: String) -> String { "<\(tag)(?=\\s)[^<>]*?\\s\(attribute)\\s*=\\s*(?:\"([^\"<]*)\"|'([^'<]*)')" }
    func value(_ tag: String, _ attribute: String) -> String? {
        let m = find(Self.pattern(tag, attribute))
        return m.count == 1 ? part(m[0], 1) + part(m[0], 2) : nil
    }
    /// Gives false, and changes nothing, unless there is exactly one place.
    @discardableResult mutating func set(_ tag: String, _ attribute: String, _ value: String) -> Bool {
        let m = find(Self.pattern(tag, attribute))
        guard m.count == 1 else { return false }
        put(value, at: m[0].range(at: m[0].range(at: 1).location == NSNotFound ? 2 : 1))
        return true
    }
    /// The line break and spaces before a place.
    private func margin(_ at: Int) -> String {
        let before = text.substring(to: at), m = try? NSRegularExpression(pattern: "\\r?\\n[ \\t]*$")
        return m?.firstMatch(in: before, range: NSRange(location: 0, length: at)).map { (before as NSString).substring(with: $0.range) } ?? ""
    }

    /// Adds a `RESOURCE` line where its number belongs. The other lines must be of the kind described by `check`.
    mutating func addResource(_ line: String, number: Int, by attribute: String, check: (_ name: String, _ number: Int, _ line: String) -> Bool) -> Bool {
        let all = find("<RESOURCE(?=\\s)[^<>]*/>")
        var next: Int?
        for m in all {
            let one = KorgStageText(Array((part(m, 0)).data(using: .isoLatin1) ?? Data()))
            guard let n = one.value("RESOURCE", attribute).flatMap(Int.init), let name = one.value("RESOURCE", "name"), n != number, check(name, n, part(m, 0)) else { return false }
            if n > number, next == nil { next = m.range.location }
        }
        if let next { put(line + margin(next), at: NSRange(location: next, length: 0)) } else if let last = all.last {
            put(margin(last.range.location) + line, at: NSRange(location: NSMaxRange(last.range), length: 0))
        } else {
            guard let p = find("<PARAMS[\\s/>]").first else { return false }
            put(line + margin(p.range.location), at: NSRange(location: p.range.location, length: 0))
        }
        return true
    }
    mutating func removeResources() {
        for m in find("<RESOURCE(?=\\s)[^<>]*/>").reversed() { let n = (margin(m.range.location) as NSString).length; put("", at: NSRange(location: m.range.location - n, length: m.range.length + n)) }
    }

    func originalChord(_ cv: Int) -> (root: String, type: String)? {
        value("CV\(cv)", "root").flatMap { r in value("CV\(cv)", "chord").map { (r, $0) } }
    }
    mutating func clearOriginalChords() { if let m = find("<ORIGINAL_CHORD\\s*>.*?</ORIGINAL_CHORD\\s*>").first { put("<ORIGINAL_CHORD/>", at: m.range) } }
    mutating func setOriginalChord(_ cv: Int, _ root: String, _ type: String) -> Bool {
        if originalChord(cv) != nil { return set("CV\(cv)", "root", root) && set("CV\(cv)", "chord", type) }
        let line = "<CV\(cv) root=\"\(root)\" chord=\"\(type)\"/>", empty = find("<ORIGINAL_CHORD\\s*/>"), full = find("<ORIGINAL_CHORD\\s*>(.*?)</ORIGINAL_CHORD\\s*>")
        guard empty.count + full.count == 1, find("<CV\(cv)(?=[\\s/>])").isEmpty else { return false }
        if let e = empty.first {
            let outer = margin(e.range.location), inner = outer.isEmpty ? "" : outer + "  "
            put("<ORIGINAL_CHORD>" + inner + line + outer + "</ORIGINAL_CHORD>", at: e.range)
        } else {
            let body = full[0].range(at: 1), others = find("<CV(\\d)(?=\\s)[^<>]*/>").filter { NSIntersectionRange($0.range, body).length > 0 }
            if let next = others.first(where: { Int(part($0, 1))! > cv }) { put(line + margin(next.range.location), at: NSRange(location: next.range.location, length: 0)) } else if let last = others.last {
                put(margin(last.range.location) + line, at: NSRange(location: NSMaxRange(last.range), length: 0))
            } else { let outer = margin(full[0].range.location); put((outer.isEmpty ? "" : outer + "  ") + line + outer, at: body) }
        }
        return true
    }

    /// The Chord Table: a chord variation for each of `KorgSet.chordTypes`, or nil if it is not whole.
    var table: [Int]? {
        let t = KorgTree.chordNames.map { value($0, "cv").flatMap(Int.init) }
        return t.contains(nil) ? nil : t.map { $0! }
    }
}
