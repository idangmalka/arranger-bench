import Foundation

public struct MIDIEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case channel(status: UInt8, d1: UInt8, d2: UInt8)
        case meta(type: UInt8, data: [UInt8])
    }
    public var tick: Int
    public var kind: Kind
    public init(_ tick: Int, _ kind: Kind) { self.tick = tick; self.kind = kind }
}

/// Standard MIDI File. All tracks are merged on read; writing always produces format 0, the only one Pa keyboards import.
public struct MIDIFile {
    public var ppq = 480
    public var events: [MIDIEvent] = []
    public var endTick = 0
    /// Bytes after the last track. Yamaha styles keep their CASM section here.
    public var trailer: [UInt8] = []
    public init() {}

    public init(_ data: Data) throws {
        var r = ByteReader(data)
        guard try r.tag() == "MThd" else { throw FormatError("This is not a MIDI file.") }
        let hlen = try r.be32()
        guard hlen >= 6 else { throw FormatError("The MIDI header is damaged.") }
        _ = try r.be16()
        let tracks = try r.be16()
        ppq = try r.be16()
        guard ppq > 0, ppq & 0x8000 == 0 else { throw FormatError("MIDI files with SMPTE timing are not supported.") }
        try r.skip(hlen - 6)
        for _ in 0..<tracks {
            guard r.remaining >= 8 else { break }
            guard try r.tag() == "MTrk" else { throw FormatError("The MIDI file has a damaged track.") }
            let size = try r.be32()
            var t = ByteReader(Array(try r.take(size)))
            try parse(&t)
        }
        trailer = Array(r.bytes[r.pos...])
        // Stable, so events on one tick keep their file order.
        events = events.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element)
    }

    private mutating func parse(_ t: inout ByteReader) throws {
        func varlen(_ t: inout ByteReader) throws -> Int {
            var v = 0
            for _ in 0..<4 { let b = Int(try t.u8()); v = v << 7 | b & 0x7F; if b < 0x80 { return v } }
            throw FormatError("The MIDI file has an invalid length value.")
        }
        var tick = 0, running: UInt8 = 0
        while t.remaining > 0 {
            tick += try varlen(&t)
            var b = try t.u8()
            if b == 0xFF {
                let type = try t.u8(), n = try varlen(&t), body = Array(try t.take(n))
                if type == 0x2F { break }
                events.append(MIDIEvent(tick, .meta(type: type, data: body)))
            } else if b == 0xF0 || b == 0xF7 {
                try t.skip(try varlen(&t))
            } else {
                var d1: UInt8
                if b >= 0x80 { running = b; d1 = try t.u8() } else { d1 = b; b = running }
                guard b >= 0x80, b < 0xF0 else { throw FormatError("The MIDI file has an invalid event.") }
                let two = b & 0xE0 != 0xC0
                let d2 = two ? try t.u8() : 0
                d1 &= 0x7F
                events.append(MIDIEvent(tick, .channel(status: b, d1: d1, d2: d2 & 0x7F)))
            }
        }
        endTick = max(endTick, tick)
    }

    /// Events must already be in tick order.
    public func data() -> Data {
        var t = ByteWriter(), last = 0
        func varlen(_ v: Int) {
            var stack = [v & 0x7F], x = v >> 7
            while x > 0 { stack.append(x & 0x7F | 0x80); x >>= 7 }
            for b in stack.reversed() { t.u8(b) }
        }
        for e in events {
            varlen(max(0, e.tick - last)); last = max(last, e.tick)
            switch e.kind {
            case let .channel(s, a, b):
                t.u8(Int(s)); t.u8(Int(a)); if s & 0xE0 != 0xC0 { t.u8(Int(b)) }
            case let .meta(type, d):
                t.u8(0xFF); t.u8(Int(type)); varlen(d.count); t.data.append(contentsOf: d)
            }
        }
        varlen(max(0, endTick - last)); t.u8(0xFF); t.u8(0x2F); t.u8(0)
        var w = ByteWriter()
        w.beChunk("MThd") { $0.be16(0); $0.be16(1); $0.be16(ppq) }
        w.beChunk("MTrk") { $0.data.append(t.data) }
        return w.data
    }
}
