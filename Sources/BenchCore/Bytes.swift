import Foundation

public struct FormatError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public extension Error {
    /// What went wrong, with the file it is about, unless the message names it already.
    /// Every file is named the same way, in quotes.
    func naming(_ u: URL) -> String {
        let s = localizedDescription, n = u.lastPathComponent
        if s.contains("“\(n)”") { return s }
        // The whole name only, never a part of another word.
        let name = n.contains(".") ? s.range(of: "(?<![\\w/.-])\(NSRegularExpression.escapedPattern(for: n))(?!\\w)", options: .regularExpression) : nil
        return name.map { s.replacingCharacters(in: $0, with: "“\(n)”") } ?? "“\(n)”: \(s)"
    }
}

/// Bounds-checked reader. Every read throws instead of trapping, so a damaged file cannot crash the app.
struct ByteReader {
    let bytes: [UInt8]
    var pos: Int
    let end: Int

    init(_ data: Data) { bytes = [UInt8](data); pos = 0; end = bytes.count }
    init(_ bytes: [UInt8]) { self.bytes = bytes; pos = 0; end = bytes.count }

    var remaining: Int { end - pos }

    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        guard n >= 0, n <= remaining else { throw FormatError("The file ends unexpectedly.") }
        defer { pos += n }
        return bytes[pos..<pos + n]
    }
    mutating func skip(_ n: Int) throws { _ = try take(n) }
    mutating func u8() throws -> UInt8 { try take(1).first! }
    mutating func i8() throws -> Int8 { Int8(bitPattern: try u8()) }
    mutating func be16() throws -> Int { try take(2).reduce(0) { $0 << 8 | Int($1) } }
    mutating func be32() throws -> Int { try take(4).reduce(0) { $0 << 8 | Int($1) } }
    mutating func le16() throws -> Int { try take(2).reversed().reduce(0) { $0 << 8 | Int($1) } }
    mutating func le32() throws -> Int { try take(4).reversed().reduce(0) { $0 << 8 | Int($1) } }
    mutating func tag() throws -> String { String(decoding: try take(4), as: UTF8.self) }
    mutating func text(_ n: Int) throws -> String {
        let raw = try take(n).prefix { $0 != 0 }
        return (String(bytes: raw, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces)
    }
}

struct ByteWriter {
    var data = Data()
    mutating func u8(_ v: Int) { data.append(UInt8(truncatingIfNeeded: v)) }
    mutating func be16(_ v: Int) { u8(v >> 8); u8(v) }
    mutating func be32(_ v: Int) { be16(v >> 16); be16(v) }
    mutating func le16(_ v: Int) { u8(v); u8(v >> 8) }
    mutating func le32(_ v: Int) { le16(v); le16(v >> 16) }
    mutating func tag(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
    /// Fixed-width ASCII; accents are folded because these formats predate Unicode.
    mutating func text(_ s: String, _ n: Int, pad: UInt8) {
        let raw = asciiFold(s).utf8.prefix(n)
        data.append(contentsOf: raw)
        data.append(contentsOf: [UInt8](repeating: pad, count: n - raw.count))
    }
    mutating func beChunk(_ id: String, _ body: (inout ByteWriter) -> Void) {
        var w = ByteWriter(); body(&w)
        tag(id); be32(w.data.count); data.append(w.data)
    }
    mutating func leChunk(_ id: String, _ body: (inout ByteWriter) -> Void) {
        var w = ByteWriter(); body(&w)
        tag(id); le32(w.data.count); data.append(w.data)
        if w.data.count % 2 == 1 { u8(0) }
    }
}

func asciiFold(_ s: String) -> String {
    let folded = (s.applyingTransform(.toLatin, reverse: false) ?? s).folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
    return String(folded.unicodeScalars.map { (32..<127).contains($0.value) ? Character($0) : "_" })
}

func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }

/// Non-finite input becomes silence: converting NaN to an integer would trap.
func pcm16(_ x: Float) -> Int { x.isFinite ? Int((clamp(x, -1, 32767.0 / 32768.0) * 32768).rounded()) : 0 }

extension ByteWriter {
    /// Writes a whole sample at once; appending byte by byte takes seconds on large banks.
    mutating func pcm(_ x: [Float], bigEndian: Bool) {
        let raw = x.map { v -> Int16 in let s = Int16(pcm16(v)); return bigEndian ? s.bigEndian : s.littleEndian }
        raw.withUnsafeBytes { data.append(contentsOf: $0) }
    }
}

public func noteName(_ n: Int) -> String {
    let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    return names[((n % 12) + 12) % 12] + String(Int(floor(Double(n) / 12)) - 1)
}

/// Parses "C#4", "Db3" or a plain MIDI number.
public func noteNumber(_ text: String) -> Int? {
    let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{266F}", with: "#").replacingOccurrences(of: "\u{266D}", with: "b")
    if let n = Int(t) { return (0...127).contains(n) ? n : nil }
    guard let f = t.first, let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][f.uppercased()] else { return nil }
    var rest = t.dropFirst(), shift = 0
    if rest.first == "#" { shift = 1; rest = rest.dropFirst() } else if rest.first == "b" { shift = -1; rest = rest.dropFirst() }
    guard let octave = Int(rest), (-1...9).contains(octave) else { return nil }
    let n = (octave + 1) * 12 + base + shift
    return (0...127).contains(n) ? n : nil
}
