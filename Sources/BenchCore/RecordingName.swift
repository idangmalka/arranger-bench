import Foundation

/// What the name of a recording says: which side of a stereo recording it is, and its note, velocity or slice number.
/// Works on bytes, because a set holds tens of thousands of names and all of them are read before the list appears.
public struct RecordingName: Equatable, Sendable {
    public enum Side: UInt8, Sendable { case left, right }
    public enum Kind: UInt8, Sendable { case note, slice, other }

    public var kind = Kind.other
    /// The part that recordings of one instrument, loop or folder share, for comparing.
    public var base = ""
    /// The same for showing. Empty when the name is only a note or a number.
    public var title = ""
    /// Middle C is 60 and written C4. The octave is only what the name claims.
    public var note: Int?, velocity: Int?
    /// The number of a slice, or the number at the end of any other name.
    public var number: Int?

    /// `name` is without its side, as `split` or `inner` returns it. `isCut` says that the name fills the 16 characters
    /// many programs stop at, so that a number at its end may have lost digits.
    public init(_ name: String, isCut: Bool = false) {
        let b = Self.trimmed(Array(name.utf8)[...], " ")
        if let (at, n) = Self.bracket(b), b.last == Self.close, b.count - at >= 4 {
            // Two or more digits in brackets: a slice of a loop. Programs that cut loops always write 00, 01, 02.
            kind = .slice; number = n; base = Self.text(b[..<at]) + "("; title = Self.shown(b[..<at])
        } else if let k = Self.numberedKey(b) {
            kind = .note; note = k.note; base = Self.text(b[..<k.at]); title = Self.shown(b[..<k.at])
        } else if let k = Self.writtenNote(b, isCut: isCut) {
            kind = .note; note = k.note; velocity = k.velocity
            // “01 C3”, “02 D3”: a running number, not a part of the name.
            var front = Self.text(b[..<k.at])
            if k.at - b.startIndex == 3, b[b.startIndex].isDigit, b[b.startIndex + 1].isDigit, b[b.startIndex + 2] == 32 { front = "# " } else { title = Self.shown(b[..<k.at]) }
            base = front + "*" + k.layer
            if !k.layer.isEmpty { title += (title.isEmpty ? "" : " ") + k.layer }
        } else {
            var c = Self.withoutCode(b)
            if let (at, n) = Self.bracket(c) { number = n; c = c[..<at] }
            base = Self.text(c); title = Self.shown(c)
        }
    }

    // MARK: Sides

    /// “Name L”, “NameR”, “Name(05L)”. `stem` is what the other side has in common.
    public static func split(_ name: String) -> (stem: String, side: Side)? {
        let u = name.utf8
        guard var at = u.index(u.endIndex, offsetBy: -1, limitedBy: u.startIndex) else { return nil }
        let closed = u[at] == close
        if closed { guard at > u.startIndex else { return nil }; at = u.index(before: at) }
        guard at > u.startIndex, let side = side(u[at]) else { return nil }
        return (String(name[..<at]) + (closed ? ")" : ""), side)
    }

    /// A side that is not at the end: “Name -L 3”, “NameL(03)”, and “…_Le” cut short at 16 characters.
    public static func inner(_ name: String) -> (stem: String, side: Side)? {
        let b = Array(name.utf8)
        if b.count == 16, b[14...].elementsEqual("Le".utf8) || b[14...].elementsEqual("Ri".utf8) { return (text(b[..<14]) + "|", b[14] == 0x4C ? .left : .right) }
        var e = b.count
        let closed = b.last == close
        if closed { e -= 1 }
        var d = e
        while d > 0, b[d - 1].isDigit { d -= 1 }
        guard d < e, d > 0 else { return nil }
        let open = b[d - 1] == 0x28
        var p = open ? d - 1 : d
        if p > 0, !open || !closed || side(b[p - 1]) == nil, b[p - 1] == 32 { p -= 1 }
        guard p > 0, let s = side(b[p - 1]) else { return nil }
        // “xyL(03)” is a side. “Vol2” or “Bell 3” is not, so elsewhere no letter may touch the L or R.
        guard p == 1 || !b[p - 2].isLetter || open && closed && p == d - 1 else { return nil }
        return (text(b[..<(p - 1)]) + "|" + text(b[p...]), s)
    }

    /// The name to show for a stem.
    public static func display(_ stem: String) -> String {
        var b = Array(stem.utf8)
        if let bar = b.lastIndex(of: 0x7C) {
            let tail = trimmed(b[(bar + 1)...], " ").drop { $0 == 32 }
            b = Array(trimmed(b[..<bar], separators)) + (tail.isEmpty || tail.first == 0x28 ? [] : [32]) + tail
        }
        // “Name (L)” leaves empty brackets.
        if b.suffix(2).elementsEqual([0x28, close]) { b.removeLast(2) }
        return text(trimmed(b[...], separators))
    }

    /// False for “BELL” or “Dist GTR”, where the L or R ends a word in capitals. Asked only when no other side was found.
    static func showsASide(_ name: String) -> Bool {
        let b = name.utf8.reversed().drop { $0 == close }.dropFirst()
        return b.first.map { !(0x41...0x5A).contains($0) } ?? false
    }

    // MARK: Parts

    private static let close: UInt8 = 0x29, separators = " -_"
    private static func side(_ b: UInt8) -> Side? { b == 0x4C ? .left : b == 0x52 ? .right : nil }
    private static func text(_ b: some Sequence<UInt8>) -> String { String(decoding: Array(b), as: UTF8.self) }
    private static func trimmed(_ b: ArraySlice<UInt8>, _ set: String) -> ArraySlice<UInt8> {
        var b = b
        while let l = b.last, set.utf8.contains(l) { b.removeLast() }
        return b
    }
    private static func shown(_ b: ArraySlice<UInt8>) -> String {
        var b = trimmed(b, " -_(")
        while let f = b.first, " -_".utf8.contains(f) { b.removeFirst() }
        return text(b)
    }
    private static func value(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 * 10 + Int($1 - 48) } }

    /// A number at the end, with or without brackets, and where it starts.
    private static func bracket(_ b: ArraySlice<UInt8>) -> (Int, Int)? {
        let e = b.last == close ? b.endIndex - 1 : b.endIndex
        var d = e
        while d > b.startIndex, b[d - 1].isDigit { d -= 1 }
        guard d < e, e - d < 10 else { return nil }
        let open = d > b.startIndex && b[d - 1] == 0x28
        if b.last == close, !open { return nil }
        return (open ? d - 1 : d, value(b[d..<e]))
    }

    /// “-060”, or “Name_060_c3”, where the number must agree with the letter.
    private static func numberedKey(_ b: ArraySlice<UInt8>) -> (at: Int, note: Int)? {
        let t = trimmed(b, separators), s = t.startIndex
        if t.count == 4, t[s] == 0x2D, t[(s + 1)...].allSatisfy(\.isDigit), value(t[(s + 1)...]) < 128 { return (s, value(t[(s + 1)...])) }
        guard let bar = t.lastIndex(of: 0x5F), bar - s >= 4, t[bar - 4] == 0x5F, t[(bar - 3)..<bar].allSatisfy(\.isDigit), let k = letter(t, bar + 1) else { return nil }
        var i = k.next
        if i < t.endIndex, t[i] == 0x2D { i += 1 }
        let n = value(t[(bar - 3)..<bar])
        return i == t.endIndex - 1 && t[i].isDigit && n < 128 && n % 12 == k.pitch ? (bar - 4, n) : nil
    }

    /// A note letter with its sharp or flat. H is the German B.
    private static func letter(_ b: ArraySlice<UInt8>, _ at: Int) -> (pitch: Int, next: Int)? {
        guard at < b.endIndex else { return nil }
        let c = b[at] | 0x20
        guard c >= 0x61, c <= 0x68 else { return nil }
        let pitch = [9, 11, 0, 2, 4, 5, 7, 11][Int(c - 0x61)]
        guard at + 1 < b.endIndex, b[at + 1] == 0x23 || b[at + 1] == 0x62 else { return (pitch, at + 1) }
        return ((pitch + (b[at + 1] == 0x23 ? 1 : 11)) % 12, at + 2)
    }

    private typealias Written = (at: Int, note: Int, velocity: Int?, layer: String)

    /// The last “C#3” that no letter or digit touches. One that is followed by a velocity comes first,
    /// because some programs add a random code such as “D7K2” to the end.
    private static func writtenNote(_ b: ArraySlice<UInt8>, isCut: Bool) -> Written? {
        var plain: Written?
        for at in b.indices.reversed() {
            if at > b.startIndex, b[at - 1].isLetter || b[at - 1].isDigit || b[at - 1] == 0x23 { continue }
            guard let k = letter(b, at) else { continue }
            var i = k.next, sign = 0
            if i < b.endIndex, b[i] == 32 { i += 1 }
            if i < b.endIndex, b[i] == 0x2D || b[i] == 0x2B { sign = b[i] == 0x2D ? -1 : 1; i += 1 }
            guard i < b.endIndex, b[i].isDigit else { continue }
            if i + 1 < b.endIndex, b[i + 1].isDigit || b[i + 1] == 0x2E { continue }
            // Octave -1 exists. “C-3” cannot be meant that way, so there the dash only separates.
            let digit = Int(b[i] - 48)
            var note = ((sign < 0 && digit == 1 ? -1 : digit) + 1) * 12 + k.pitch
            if note > 127 { note -= 12 }
            let rest = b[(i + 1)...], v = velocity(rest, isCut: isCut)
            if let v { return (at, note, v, "") }
            if plain == nil { plain = (at, note, nil, layer(rest)) }
        }
        return plain
    }

    /// “-V127”, “-127” or “ 100” right after a note.
    private static func velocity(_ rest: ArraySlice<UInt8>, isCut: Bool) -> Int? {
        var i = rest.startIndex
        while i < rest.endIndex, rest[i] == 32 || rest[i] == 0x2D { i += 1 }
        if i < rest.endIndex, rest[i] | 0x20 == 0x76 { i += 1 }
        var e = i
        while e < rest.endIndex, rest[e].isDigit { e += 1 }
        guard (2...3).contains(e - i), i > rest.startIndex, (1...127).contains(value(rest[i..<e])) else { return nil }
        return isCut && e == rest.endIndex && e - i < 3 ? nil : value(rest[i..<e])
    }

    /// “-ff”, “-l2”: a short word after the note.
    private static func layer(_ rest: ArraySlice<UInt8>) -> String {
        var r = rest
        while let f = r.first, f == 32 || f == 0x2D { r.removeFirst() }
        r = trimmed(r, separators)
        let letters = r.prefix { ($0 | 0x20) >= 0x61 && ($0 | 0x20) <= 0x7A }, after = r.dropFirst(letters.count)
        guard (1...3).contains(letters.count), after.isEmpty || after.count == 1 && after.first!.isDigit else { return "" }
        // A lone V is a velocity whose number was cut off.
        return letters.count == 1 && letters.first! | 0x20 == 0x76 ? "" : text(r)
    }

    /// Without a random code at the end, such as “-7Q2X”.
    private static func withoutCode(_ b: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard let dash = b.lastIndex(of: 0x2D), dash > b.startIndex else { return b }
        let c = b[(dash + 1)...]
        return (3...5).contains(c.count) && c.allSatisfy { $0.isDigit || $0 >= 0x41 && $0 <= 0x5A } && c.contains(where: \.isDigit) ? b[..<dash] : b
    }
}

extension UInt8 {
    var isDigit: Bool { self >= 48 && self <= 57 }
    /// Anything outside ASCII counts as a letter.
    var isLetter: Bool { self >= 128 || (self | 0x20) >= 0x61 && (self | 0x20) <= 0x7A }
}
