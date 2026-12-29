import Foundation

/// The names and links in the other files of a Korg set: Sounds, Keyboard Sets and the SongBook.
///
/// A style or a Keyboard Set names a sound by bank and program only. Read SOUND/*.PCG first and those numbers become names.
/// The layouts were learned from korg-set-builder (MIT, see THIRD-PARTY.md), and the two newest sound versions and the
/// SongBook were worked out from a public Pa4X set. See docs/KORG-SET-FILES.md.
public struct KorgSetIndex: Sendable {
    /// What a style, a pad or a Keyboard Set uses to call a sound.
    public struct Address: Hashable, Sendable {
        public var msb: Int, lsb: Int, program: Int
        public init(msb: Int, lsb: Int, program: Int) { self.msb = msb; self.lsb = lsb; self.program = program }
        /// Loaded from a set, not built into the keyboard.
        /// Bank 121.127 holds the keyboard's own drawbar organ.
        public var isUser: Bool { (msb == 120 || msb == 121) && 64...127 ~= lsb && (msb, lsb) != (121, 127) }
    }
    public struct Oscillator: Equatable, Sendable {
        /// The eight-byte identity of the user multisample in RAM.KMP. Nil for a built-in one.
        /// Sounds also hold its number, but that can be stale, so it is not kept.
        public var high: [UInt8]?, low: [UInt8]?
        public var velocities: ClosedRange<Int>
    }
    /// What the Mac needs to play an oscillator. Filters, envelopes, effects and pan are not read.
    struct Voice: Equatable, Sendable {
        /// `id` is nil for a multisample built into the keyboard.
        struct Source: Equatable, Sendable { var id: UInt64?; var level: Int, reversed: Bool }
        /// `high` plays from the velocity `split` up, `low` below it.
        var high: Source, low: Source, split: Int, velocities: ClosedRange<Int>, keys: ClosedRange<Int>
        /// In Korg's own numbers. From 97 up, `delay` is no time but the release of the key.
        var delay: Int, trigger: Int
        var octave: Int, transpose: Int, tune: Int
    }
    /// A layer of one key of a kit. It plays up to the velocity `top`, from where the layer before it ends.
    struct Pad: Equatable, Sendable { var top: Int; var id: UInt64?; var reversed: Bool, transpose: Int, tune: Int }
    public struct Sound: Equatable, Sendable {
        public var name: String, address: Address, isKit: Bool
        public var oscillators: [Oscillator] = []
        /// Identities of the user drum samples a kit plays.
        public var drumSamples: Set<[UInt8]> = []
        /// Empty where a value is not understood.
        var voices: [Voice] = [], pads: [Int: [Pad]] = [:]
        /// False when only the name could be read.
        public var isComplete = false
    }
    public struct KeyboardSet: Equatable, Sendable {
        public var name: String
        /// Lower, Upper 1, Upper 2, Upper 3.
        public var sounds: [Address]
    }
    public struct Song: Equatable, Sendable { public var name: String, genre: String, artist: String, bpm: Int }

    public private(set) var sounds: [Address: Sound] = [:]
    public init() {}
    /// The sounds of a whole set, from `KorgFolder.sounds`. A bank that can't be read only costs its names, so it is skipped.
    public init(soundBanks: [URL]) {
        for u in soundBanks { if let d = try? Data(contentsOf: u) { try? addSounds(d, file: u.lastPathComponent) } }
    }

    /// What the set calls a sound. Nil for one built into the keyboard, or when its bank was not read.
    public func name(_ a: Address) -> String? { sounds[a]?.name }

    /// USER01 to USER12 answer to bank 121 from 64 up, and USERDK or USERDK01 on to bank 120.
    static func bank(file: String) -> (msb: Int, lsb: Int)? {
        let s = (file as NSString).lastPathComponent.uppercased()
        guard s.hasPrefix("USER"), s.hasSuffix(".PCG") else { return nil }
        var rest = s.dropFirst(4).dropLast(4)
        let kit = rest.hasPrefix("DK")
        if kit { rest = rest.dropFirst(2) }
        guard let n = kit && rest.isEmpty ? 1 : Int(rest), (1...64).contains(n) else { return nil }
        return (kit ? 120 : 121, 63 + n)
    }

    public mutating func addSounds(_ data: Data, file: String) throws {
        guard let bank = Self.bank(file: file) else { throw FormatError("This sound bank has an unknown name.") }
        let all = try KorgSet.container(data).filter { $0.kind == 4 }
        guard !all.isEmpty else { throw FormatError("This Korg file contains no sounds.") }
        var budget = KorgSet.Budget(unpacked: KorgSet.maxUnpackedFile, events: 0)
        for r in all where r.slot & 0xFF < 128 {
            let a = Address(msb: bank.msb, lsb: bank.lsb, program: r.slot & 0xFF)
            sounds[a] = (try? Self.sound(r, a, &budget)) ?? Sound(name: r.name, address: a, isKit: bank.msb == 120)
        }
    }

    /// Nine versions are known. Each keeps the same order of blocks and adds bytes, and must fill the resource exactly.
    static func sound(_ r: KorgSet.Resource, _ a: Address, _ budget: inout KorgSet.Budget) throws -> Sound {
        let versions = [0x07_0000, 0x07_0002, 0x07_0003, 0x10_0000, 0x10_0100, 0x10_0200, 0x10_0300, 0x10_0500, 0x10_0600]
        guard let v = versions.firstIndex(of: r.tag >> 8) else { throw FormatError("The sound is of an unknown version.") }
        var b = ByteReader(try r.unpacked(&budget))
        let size = b.end
        if v >= 3 { try b.skip(2) }
        if v < 6 { try b.skip(16) }
        let isKit = try b.u8() & 2 != 0
        var s = Sound(name: r.name, address: a, isKit: isKit), count = 0, odd = false
        func number(_ id: [UInt8]) -> UInt64 { id.reduce(0) { $0 << 8 | UInt64($1) } }
        let step = [152, 172, 180, 177, 179, 191, 191, 198, 200][v]
        if v < 7 {
            try b.skip(v >= 1 ? 7 : 5)
            try b.skip(v >= 5 ? 268 : v >= 3 ? 132 : 34)
            try b.skip(v >= 5 ? 6 : 3)
            count = Int(try b.u8() & 63)
            try b.skip((v >= 2 ? 1 : 0) + (v >= 3 ? 6 : 0) + 14 + (v >= 4 ? 3 : 0))
        } else {
            try b.skip(313 - b.pos)
            guard isKit || (size - 313) % step == 0 else { throw FormatError("The sound is damaged.") }
            count = isKit ? 1 : (size - 313) / step
        }
        for _ in 0..<count {
            let start = b.pos
            var sources: [Voice.Source] = []
            func multisample() throws -> [UInt8]? {
                let id = v >= 1 ? Array(try b.take(8)) : []
                try b.skip(2)
                let user = try b.u8() == 1, rest = Array(try b.take(v >= 7 ? 4 : v >= 5 ? 3 : 1)), found = user && id.contains { $0 != 0 } ? id : nil
                sources.append(.init(id: found.map(number), level: v >= 1 ? Int(rest[0]) : 127, reversed: rest.count > 1 && rest[1] != 0))
                return found
            }
            let high = try multisample(), low = try multisample(), at = b.pos
            try b.skip(2)
            let from = Int(try b.u8()), to = Int(try b.u8())
            guard from <= to, to < 128 else { throw FormatError("The sound is damaged.") }
            s.oscillators.append(Oscillator(high: high, low: low, velocities: from...to))
            if v >= 1 {
                guard b.end - at > 40 else { throw FormatError("The sound is damaged.") }
                let p = at + (v >= 7 ? 37 : 26 + (v >= 3 ? 1 : 0) + (v >= 4 ? 2 : 0) + (v >= 5 ? 2 : 0) + (v == 2 ? 8 : v > 2 ? 4 : 0)), keys = (Int(b.bytes[at + 4]), Int(b.bytes[at + 5]))
                func signed(_ i: Int) -> Int { Int(Int8(bitPattern: b.bytes[i])) }
                let one = Voice(high: sources[0], low: sources[1], split: Int(b.bytes[at + 1]), velocities: from...to, keys: keys.0...max(keys.0, keys.1), delay: Int(b.bytes[at]), trigger: Int(b.bytes[at + 7]),
                                octave: signed(p), transpose: signed(p + 1), tune: Int(Int16(truncatingIfNeeded: Int(b.bytes[p + 2]) << 8 | Int(b.bytes[p + 3]))))
                if keys.0 <= keys.1, keys.1 < 128, abs(one.octave) <= 4, abs(one.transpose) <= 24, abs(one.tune) <= 1200 { s.voices.append(one) } else { odd = true }
            }
            try b.skip(step - (b.pos - start))
        }
        if isKit, v >= 1 {
            if v >= 7 { try b.skip(1) }
            let keys = try (0..<128).map { _ in Array(try b.take(v >= 7 ? 20 : 18)) }, n = try b.be16(), hasID = n & 0x8000 != 0
            var layers: [Pad] = []
            for _ in 0..<(n & 0x7FFF) {
                let x = Array(try b.take(v >= 7 ? 24 : v >= 5 ? 22 : 12)), user = x[0] > 0, id = hasID ? Array(try b.take(8)) : []
                if hasID, user { s.drumSamples.insert(id) }
                layers.append(Pad(top: 0, id: hasID && user ? number(id) : nil, reversed: x[1] != 0, transpose: Int(Int8(bitPattern: x[5])), tune: Int(Int8(bitPattern: x[6]))))
            }
            let wide = v >= 7 ? 2 : 0
            for (k, x) in keys.enumerated() {
                let first = Int(x[0]) << 8 | Int(x[1]), count = Int(x[2 + wide])
                guard (1...8).contains(count), first + count <= layers.count else { continue }
                let tops = x[(10 + wide)..<(10 + wide + count)].map(Int.init)
                guard tops.last == 127, zip(tops, tops.dropFirst()).allSatisfy(<) else { continue }
                s.pads[k] = zip(tops, layers[first..<first + count]).map { var p = $1; p.top = $0; return p }
            }
        }
        // The oldest kits store their keys differently, and only the name of those is used.
        s.isComplete = b.remaining == 0
        if odd || isKit { s.voices = [] }
        guard s.isComplete || isKit && v == 0 else { throw FormatError("The sound is damaged.") }
        return s
    }

    /// The Keyboard Sets of a KEYBOARDSET/*.PRF or PERFORM/*.PRF bank.
    public static func keyboardSets(_ data: Data) throws -> [KeyboardSet] {
        var budget = KorgSet.Budget(unpacked: KorgSet.maxUnpackedFile, events: 0)
        return try KorgSet.container(data).filter { $0.kind == 1 }.map { r in
            KeyboardSet(name: r.name, sounds: ((try? keyboardSounds(r, &budget)) ?? []).first ?? [])
        }
    }

    /// The sounds of each Keyboard Set in one settings resource. A style's settings hold up to four.
    static func keyboardSounds(_ r: KorgSet.Resource, _ budget: inout KorgSet.Budget) throws -> [[Address]] {
        let top = try KorgSet.chunks(try r.unpacked(&budget))
        func address(_ b: ArraySlice<UInt8>) throws -> Address {
            guard b.count >= 4 else { throw FormatError("The settings are damaged.") }
            let i = b.startIndex
            return Address(msb: Int(b[i]), lsb: Int(b[i + 1]), program: Int(b[i + 3]))
        }
        if let old = top.first(where: { $0.tag == 8 || $0.tag == 0x0001_0008 }) {
            let effects = r.tag >> 8 & 0xFF == 3 || old.tag != 8 ? 138 : 42
            var b = ByteReader(old.body)
            try b.skip(12)
            let count = Int(try b.u8())
            try b.skip(56 + 1 + effects + 8 * 37)
            var out: [[Address]] = []
            for _ in 0..<count {
                try b.skip(57 + 14 + effects)
                out.append(try (0..<4).map { _ in try address(try b.take(37).dropFirst(8)) })
            }
            guard b.remaining == 4 else { throw FormatError("The settings are damaged.") }
            return out
        }
        // 03 opens a Keyboard Set. The first leaf 09 in it is Lower, then Upper 1 to 3, each with its place in front.
        var out: [[Address]] = []
        func walk(_ body: [UInt8], _ depth: Int, _ into: Int?) throws {
            guard depth < 12 else { throw FormatError("The settings are damaged.") }
            for c in try KorgSet.chunks(body) {
                if c.tag & 8 != 0 {
                    guard let into, c.tag >> 24 == 9 else { continue }
                    guard c.body.count >= 16, c.body[..<4].elementsEqual([0, 0, 0, UInt8(out[into].count & 3)]) else { throw FormatError("The settings are damaged.") }
                    out[into].append(try address(c.body[12..<16]))
                } else if c.tag == 0x0300_0000 {
                    out.append([])
                    try walk(c.body, depth + 1, out.count - 1)
                } else { try walk(c.body, depth + 1, c.tag == 0x0200_0000 ? nil : into) }
            }
        }
        for c in top where c.tag & 8 == 0 { try walk(c.body, 0, nil) }
        guard out.allSatisfy({ $0.count == 4 }) else { throw FormatError("The settings are damaged.") }
        return out
    }

    /// The entries of a SONGBOOK/SONGDB.SBD/*.SBD bank.
    public static func songs(_ data: Data) throws -> [Song] {
        var budget = KorgSet.Budget(unpacked: KorgSet.maxUnpackedFile, events: 0)
        return try KorgSet.container(data).filter { $0.kind == 11 }.compactMap { r in
            guard let head = try KorgSet.chunks(try r.unpacked(&budget)).first(where: { $0.tag & 0xFFFF_00FF == 8 }) else { return nil }
            var b = ByteReader(head.body)
            func text() throws -> String {
                var out: [UInt8] = []
                while true { let c = try b.u8(); if c == 0 { break }; out.append(c) }
                return String(bytes: out, encoding: .isoLatin1) ?? ""
            }
            guard try b.u8() == 3 else { return nil }
            let genre = try text(), artist = try text()
            return Song(name: r.name, genre: genre, artist: artist, bpm: Int(try b.u8()))
        }
    }
}
