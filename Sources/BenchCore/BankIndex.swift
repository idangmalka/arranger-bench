import CryptoKit
import Foundation
import os

/// What a bank says about one recording, without its audio.
public struct BankSample: Sendable, Hashable, Codable {
    public enum Encoding: UInt8, Sendable, Codable {
        case pcm16Little, pcm16Big
        /// Korg's 8-bit compression. Needs two numbers that are not in the bank.
        case compressed8
        /// Two channels, interleaved, left first. That the first one is the left is the custom everywhere else, not proved here.
        case stereo16
        /// Anything not understood yet. Listed, so that nothing goes missing without a word.
        case unknown
    }
    public var name: String
    /// Position in the bank's table of contents, counting damaged entries too. With the bank it identifies a recording; `id` does not.
    public var slot = 0
    /// The number other files of the set use for this recording. Zero when the bank has none.
    public var id: UInt64
    public var encoding: Encoding
    public var rate: Int
    public var frames: Int
    /// As stored: a start of 0 means no loop.
    public var loopStart: Int, loopEnd: Int
    /// Where the sample's chunk begins, and where its audio lies.
    public var chunk: Int, audio: Int, audioBytes: Int
    /// The rate the bank holds, if one of its bits was wrong and `rate` is the mended one.
    public var storedRate: Int?

    /// A first guess for lists. Which frame the end means can only be told from the audio, see `LoopEnd`.
    public var loop: SampleLoop? {
        guard loopStart > 0 else { return nil }
        let l = SampleLoop(start: loopStart, end: loopEnd < frames ? loopEnd + 1 : loopEnd)
        return l.end <= frames && l.length > 1 ? l : nil
    }
    public var duration: Double { Double(frames) / Double(max(rate, 1)) }
}

public struct BankIndex: Sendable, Hashable, Codable {
    public var url: URL
    public var stamp: FileStamp
    public var samples: [BankSample]
    /// Recordings the table of contents names but the file does not hold whole. The others can still be used.
    public var missing: [String]
    /// A fingerprint of the table of contents. FAT keeps times to two seconds, so size and date alone do not show every change.
    var contents: UInt64 = 0

    /// The names, in order, from the block at the front of the file. One read, so a whole stick can be listed at once
    /// while `read` works through the headers.
    public static func names(_ url: URL) throws -> [String] { try contents(RangedFile(url), nil).entries.enumerated().filter { $1.id.first == 6 }.map { $1.name.isEmpty ? "Sample \($0 + 1)" : $1.name } }

    /// Reads only the headers: one block at the front, then about 90 bytes per recording.
    public static func read(_ url: URL) throws -> BankIndex { try read(RangedFile(url), url, nil) }

    /// Outer chunk header, "8" chunk header, 66 bytes of sample header, audio chunk header.
    static let headerBytes = 8 + 8 + 66 + 8

    private typealias Contents = (entries: [(name: String, id: [UInt8], key: [UInt8])], window: Window, digest: UInt64, body: Int, limit: Int)

    /// The part of the file read last. Neighbouring headers often share a block, and one larger read costs a stick no more than a small one.
    private struct Window {
        let file: RangedFile, cancel: CancelFlag?
        var held: [UInt8] = [], at = 0
        mutating func bytes(_ offset: Int, _ n: Int, block: Int) throws -> ArraySlice<UInt8> {
            if offset < at || offset + n > at + held.count {
                guard offset >= 0, n >= 0, n <= file.stamp.size - offset else { throw BankError.damaged(file.name) }
                held = try file.read(at: offset, count: min(max(n, block), file.stamp.size - offset), cancel); at = offset
            }
            return held[(offset - at)..<(offset - at + n)]
        }
    }

    private static func contents(_ f: RangedFile, _ cancel: CancelFlag?) throws -> Contents {
        let notKorg = FormatError("This is not a Korg Pa file."), front = 1 << 15
        f.expectScatteredReads()
        var w = Window(file: f, cancel: cancel)
        guard f.stamp.size >= 8 else { throw notKorg }
        let start = try w.bytes(0, 8, block: front)
        guard be32(start, 0) == 0x0100_0114 else { throw notKorg }
        let limit = min(8 + be32(start, 4), f.stamp.size)
        func chunk(_ offset: Int) throws -> (tag: Int, count: Int) {
            guard offset + 8 <= limit else { throw notKorg }
            let h = try w.bytes(offset, 8, block: front)
            return (be32(h, 0), be32(h, 4))
        }
        let first = try chunk(8)
        guard first.tag == 0x0200_0018, first.count >= 11, first.count < 4096, 16 + first.count <= limit,
              try w.bytes(16 + 7, 4, block: front).elementsEqual("KORF".utf8) else { throw notKorg }
        let at = 16 + first.count, toc = try chunk(at)
        guard toc.count <= 1 << 22, at + 8 + toc.count <= limit else { throw notKorg }
        let body = at + 8 + toc.count, whole = try w.bytes(0, body, block: front)
        return (try KorgSet.entries(tag: toc.tag, Array(whole.suffix(toc.count))), w, whole.withUnsafeBytes(Fingerprint.of), body, limit)
    }

    /// Files whose sample headers turned out to be others than an index said, although size and date agree. An index from
    /// last time must not be used for them again, or opening the folder again would never help.
    private struct Version: Hashable { var path: String, stamp: FileStamp }
    private static let distrusted = OSAllocatedUnfairLock(initialState: Set<Version>())

    /// Whether the open file is still the one this index was made from, as far as size, date and table of contents can tell.
    func matches(_ f: RangedFile, _ cancel: CancelFlag?) -> Bool { f.stamp == stamp && !Self.distrusted.withLock({ $0.contains(Version(path: f.path, stamp: f.stamp)) }) && (try? Self.contents(f, cancel).digest) == contents }

    static func read(_ f: RangedFile, _ url: URL, _ cancel: CancelFlag?) throws -> BankIndex {
        let c = try contents(f, cancel), limit = c.limit, entries = c.entries
        var w = c.window
        var out = BankIndex(url: url, stamp: f.stamp, samples: [], missing: [], contents: c.digest)
        out.samples.reserveCapacity(entries.count)
        var p = c.body
        for (i, e) in entries.enumerated() {
            try cancel?.check()
            let name = e.name.isEmpty ? "Sample \(i + 1)" : e.name, isSample = e.id.first == 6
            guard p + 8 <= limit else { if isSample { out.missing.append(name) }; continue }
            let h = try w.bytes(p, min(headerBytes, limit - p), block: headerBytes)
            let next = p + 8 + be32(h, 4)
            if isSample {
                if next <= limit, let s = sample(h, chunk: p, name: name) {
                    var s = s
                    s.slot = i
                    // Tables of contents before the Pa4X's have no number, so the one in the sample's header stays.
                    if e.key.count == 8 { s.id = e.key.reduce(0) { $0 << 8 | UInt64($1) } }
                    out.samples.append(s)
                } else { out.missing.append(name) }
            }
            p = next
        }
        guard !out.samples.isEmpty || !out.missing.isEmpty else { throw FormatError("This Korg file contains no samples.") }
        return out
    }

    /// Nil when the header contradicts itself.
    static func sample(_ h: ArraySlice<UInt8>, chunk: Int, name: String) -> BankSample? {
        guard h.count >= 8 + 66 else { return nil }
        let body = be32(h, 4), head: Int, audio: Int, little: Bool, bytes: Int
        switch be32(h, 0) {
        case 0x1202_0010:
            guard h.count >= headerBytes, body >= headerBytes - 8, be32(h, 8) == 8 else { return nil }
            let n = be32(h, 12)
            // Every bank seen so far has exactly 66 bytes here.
            guard n == 66, be32(h, 16 + n) == 0x0100_0008 else { return nil }
            (head, audio, little, bytes) = (16, headerBytes, true, be32(h, 20 + n))
            guard bytes == body - (headerBytes - 8) else { return nil }
        case 0x1200_0018:
            guard body >= 66 else { return nil }
            (head, audio, little, bytes) = (8, 8 + 66, false, body - 66)
        default: return nil
        }
        let b = h.startIndex + head, lanes = h[b + 8], kind = h[b + 9], frames = be32(h, head + 14), stored = be32(h, head + 10), rate = KorgPCM.repairedRate(stored)
        guard frames > 0, (1000...768_000).contains(rate) else { return nil }
        let encoding: BankSample.Encoding
        if lanes == 1, kind == 16 {
            guard bytes == frames * 2 else { return nil }
            encoding = little ? .pcm16Little : .pcm16Big
        } else if lanes == 1, kind & 0x80 != 0, bytes == frames { encoding = .compressed8 } else if lanes == 2, kind == 16, little {
            guard bytes == frames * 4 else { return nil }
            encoding = .stereo16
        } else { encoding = .unknown }
        return BankSample(name: name, id: h[b..<(b + 8)].reduce(0) { $0 << 8 | UInt64($1) }, encoding: encoding, rate: rate, frames: frames, loopStart: be32(h, head + 50), loopEnd: be32(h, head + 54),
                          chunk: chunk, audio: chunk + audio, audioBytes: bytes, storedRate: rate == stored ? nil : stored)
    }

    /// Reads one recording and turns it into sound.
    func decode(_ s: BankSample, coefficients: (Double, Double)?, _ cancel: CancelFlag?) throws -> [[Float]] {
        guard s.encoding != .unknown, s.encoding != .compressed8 || coefficients != nil else { throw BankError.unsupported(s.name) }
        return try chunk(s, cancel).withUnsafeBytes { p in
            let a = UnsafeRawBufferPointer(rebasing: p[(s.audio - s.chunk)...])
            switch s.encoding {
            case .compressed8: return [KorgCompression.decode(a.bindMemory(to: UInt8.self), .init(c0: coefficients!.0, c1: coefficients!.1))]
            case .stereo16: return (0..<2).map { BankCodec.pcm16(a, little: true, lane: $0, of: 2) }
            default: return [BankCodec.pcm16(a, little: s.encoding == .pcm16Little)]
            }
        }
    }

    /// The 8-bit codes of a compressed recording, as stored.
    func codes(_ s: BankSample, _ cancel: CancelFlag?) throws -> [UInt8] {
        guard s.encoding == .compressed8 else { throw BankError.unsupported(s.name) }
        return Array(try chunk(s, cancel)[(s.audio - s.chunk)...])
    }

    /// A recording's header and audio, in one read.
    ///
    /// The file must have the size and date it was indexed with, and the header must still say the same. That catches another
    /// file put in its place, except one that agrees in size, date and this header and differs only in the audio itself.
    private func chunk(_ s: BankSample, _ cancel: CancelFlag?) throws -> [UInt8] {
        let f = try RangedFile(url)
        guard f.stamp == stamp else { throw BankError.changed(f.name) }
        return try Self.chunk(s, f, cancel)
    }
    static func chunk(_ s: BankSample, _ f: RangedFile, _ cancel: CancelFlag?) throws -> [UInt8] {
        let raw = try f.read(at: s.chunk, count: s.audio + s.audioBytes - s.chunk, cancel)
        var now = Self.sample(raw[...], chunk: s.chunk, name: s.name)
        // These two come from the table of contents.
        now?.id = s.id; now?.slot = s.slot
        guard now == s else {
            distrusted.withLock { _ = $0.insert(Version(path: f.path, stamp: f.stamp)) }
            throw BankError.changed(f.name)
        }
        return raw
    }
}

/// Short names for content. Two different recordings sharing one by chance is not a practical worry.
enum Fingerprint {
    static func of(_ p: UnsafeRawBufferPointer) -> UInt64 { SHA256.hash(data: p).prefix(8).reduce(0) { $0 << 8 | UInt64($1) } }
    static func hex<D: DataProtocol>(_ d: D) -> String { hex(SHA256.hash(data: d)) }
    static func hex(_ d: SHA256.Digest) -> String { d.prefix(16).map { String(format: "%02x", $0) }.joined() }
}

enum BankCodec {
    /// One lane of 16-bit audio that has `of` lanes side by side.
    static func pcm16(_ p: UnsafeRawBufferPointer, little: Bool, lane: Int = 0, of lanes: Int = 1) -> [Float] {
        let n = p.count / (2 * lanes)
        return [Float](unsafeUninitializedCapacity: n) { out, done in
            for i in 0..<n {
                let v = p.loadUnaligned(fromByteOffset: 2 * (i * lanes + lane), as: UInt16.self)
                out[i] = Float(Int16(bitPattern: little ? UInt16(littleEndian: v) : UInt16(bigEndian: v))) / 32768
            }
            done = n
        }
    }
}

@inline(__always) private func be32(_ b: ArraySlice<UInt8>, _ at: Int) -> Int {
    let i = b.startIndex + at
    return Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
}

extension KorgSet {
    /// The table of contents. `key` is the 8-byte number other files use for the entry, or empty.
    static func entries(tag: Int, _ bytes: [UInt8]) throws -> [(name: String, id: [UInt8], key: [UInt8])] {
        var t = ByteReader(bytes), out: [(name: String, id: [UInt8], key: [UInt8])] = []
        switch tag {
        case 0x0500_0018:
            while t.remaining > 0 { out.append((try t.text(18), Array(try t.take(6)), [])) }
        case 0x0501_0018, 0x0501_0118:
            while t.remaining > 0 {
                var e = ByteReader(Array(try t.take(try t.be16()))), name = "", id: [UInt8] = [], key: [UInt8] = []
                for _ in 0..<(try e.be16()) {
                    let field = try e.be16(), n = try e.be16()
                    var f = ByteReader(Array(try e.take(n)))
                    if field == 2 { name = try f.text(n) } else if field == 0 { id = Array(try f.take(n)) } else if field == 4 { key = Array(try f.take(n)) }
                }
                out.append((name, id, key))
            }
        default: throw FormatError("This Korg file has an unknown table of contents.")
        }
        guard out.allSatisfy({ $0.id.count >= 3 }) else { throw FormatError("The Korg file's table of contents is damaged.") }
        return out
    }
}
