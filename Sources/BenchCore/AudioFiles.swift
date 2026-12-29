import AVFoundation
import Foundation

extension Zone {
    /// Accepts a loop read from a file. Some writers count the end one frame too far, which is safe to correct.
    mutating func setStoredLoop(_ l: SampleLoop?) {
        loop = l
        if let l, l.end > frames, l.end <= frames + 2 { loop = SampleLoop(start: l.start, end: frames) }
        if validLoop == nil { loop = nil }
    }
    /// Turns a loop that plays forward and back into one that only plays forward, by writing the way back into the audio.
    /// The two frames where it turns are heard once each time. What followed the loop is dropped, as it could never be reached.
    mutating func unrollAlternatingLoop() {
        guard let l = validLoop, l.length > 2 else { return }
        channels = channels.map { $0[..<l.end] + $0[(l.start + 1)..<(l.end - 1)].reversed() }
        loop = SampleLoop(start: l.start, end: frames)
    }
    /// A rate of zero or a few hertz comes from a damaged file, and nothing could be done with the audio.
    static func checkedRate(_ rate: Double, _ file: String) throws -> Int {
        guard (1000...768_000).contains(rate) else { throw FormatError("\(file) has an unusable sample rate.") }
        return Int(rate)
    }
}

public enum AudioFiles {
    /// What the header of a recording says, without reading the audio.
    public struct Facts: Sendable, Equatable {
        public var frames: Int, rate: Double, channels: Int
        public var seconds: Double { Double(frames) / max(rate, 1) }
        /// `read` refuses anything longer.
        public var canOpen: Bool { frames <= mostFrames }
        /// Memory it will take once it is open.
        public var bytes: Int { canOpen ? frames * min(2, channels) * 4 : 0 }
    }
    static let mostFrames = 1 << 26
    /// Nil if it cannot be read or holds nothing.
    public static func facts(_ url: URL) -> Facts? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        return Facts(frames: Int(f.length), rate: f.fileFormat.sampleRate, channels: Int(f.processingFormat.channelCount))
    }
    /// Memory a recording will take, from its header alone. Zero if it cannot be read.
    public static func decodedBytes(_ url: URL) -> Int { facts(url)?.bytes ?? 0 }

    /// Reads anything Core Audio can decode, and of more than two channels only the first two. Root key and loop come from a WAV `smpl` chunk when there is one.
    public static func read(_ url: URL) throws -> Zone {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            throw FormatError("\(url.lastPathComponent) is not audio that macOS can read.")
        }
        let rate = try Zone.checkedRate(file.fileFormat.sampleRate, url.lastPathComponent), lanes = min(2, Int(file.processingFormat.channelCount))
        guard file.length > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 18) else {
            throw FormatError("\(url.lastPathComponent) contains no audio.")
        }
        // Compressed silence can unpack to gigabytes. Korg's longest sample is about a million frames.
        guard file.length <= mostFrames else {
            throw FormatError("\(url.lastPathComponent) is \(Int(Double(file.length) / Double(rate) / 60)) minutes long, too long for a sample. Cut it into notes first.")
        }
        var chans = [[Float]](repeating: [], count: lanes)
        for c in chans.indices { chans[c].reserveCapacity(Int(file.length)) }
        // One read can return less than was asked for, so keep going to the end.
        // The position is counted here: asking the file for it raises an exception Swift cannot catch when the header is damaged.
        let total = file.length
        var done: AVAudioFramePosition = 0
        while done < total {
            do { try file.read(into: buf) } catch { throw FormatError("\(url.lastPathComponent) is not audio that macOS can read.") }
            done += AVAudioFramePosition(buf.frameLength)
            guard buf.frameLength > 0 else { break }
            guard let p = buf.floatChannelData else { throw FormatError("\(url.lastPathComponent) could not be decoded.") }
            // A damaged float file can hold NaN or infinity, which would spoil every later calculation.
            for c in chans.indices { chans[c] += UnsafeBufferPointer(start: p[c], count: Int(buf.frameLength)).lazy.map { $0.isFinite ? $0 : 0 } }
        }
        var z = Zone(name: url.deletingPathExtension().lastPathComponent, sampleRate: rate, channels: chans)
        // `try?`: the audio is what matters, so a damaged or unreadable note about it is passed over.
        if let f = try? RangedFile(url), let s = try? smpl(f) ?? inst(f) {
            z.root = s.root; z.tune = s.tune; z.rootFromFile = true
            z.setStoredLoop(s.loop)
            if s.alternating { z.unrollAlternatingLoop() }
        }
        return z
    }

    private typealias Notes = (root: Int, tune: Int, loop: SampleLoop?, alternating: Bool)

    /// The parts of a RIFF or AIFF file, from their headers only: the audio between them can be large, and is on a stick that
    /// may be pulled out. Reading stops where the file no longer makes sense.
    private static func parts(_ f: RangedFile, _ outer: String, _ kinds: [String], big: Bool) throws -> [(tag: String, at: Int, count: Int)]? {
        guard f.stamp.size >= 12 else { return nil }
        var head = ByteReader(try f.read(at: 0, count: 12))
        guard try head.tag() == outer else { return nil }
        try head.skip(4)
        guard kinds.contains(try head.tag()) else { return nil }
        var out: [(tag: String, at: Int, count: Int)] = [], p = 12
        while p + 8 <= f.stamp.size, out.count < 10_000 {
            var r = ByteReader(try f.read(at: p, count: 8))
            let tag = try r.tag(), count = big ? try r.be32() : try r.le32()
            out.append((tag, p + 8, min(count, f.stamp.size - p - 8)))
            p += 8 + count + count % 2
        }
        return out
    }

    private static func smpl(_ f: RangedFile) throws -> Notes? {
        guard let part = try parts(f, "RIFF", ["WAVE"], big: false)?.first(where: { $0.tag == "smpl" }) else { return nil }
        var r = ByteReader(try f.read(at: part.at, count: min(part.count, 60)))
        try r.skip(12)
        let note = try r.le32(), frac = try r.le32()
        try r.skip(8)
        let loops = try r.le32()
        try r.skip(4)
        var loop: SampleLoop?, type = 0
        if loops > 0 {
            try r.skip(4)
            type = try r.le32()
            let s = try r.le32(), e = try r.le32()
            loop = SampleLoop(start: s, end: e + 1)
        }
        // The fraction is how far above the root the sample sounds, so the correction is its negative.
        var root = clamp(note, 0, 127), cents = Int((Double(frac) / 4_294_967_296 * 100).rounded())
        if cents > 50, root < 127 { root += 1; cents -= 100 }
        return (root, -cents, loop, type == 1)
    }

    /// AIFF keeps the root key in INST and the loop points as named positions in MARK.
    private static func inst(_ f: RangedFile) throws -> Notes? {
        guard let all = try parts(f, "FORM", ["AIFF", "AIFC"], big: true) else { return nil }
        var marks: [Int: Int] = [:], found: (root: Int, tune: Int, mode: Int, ends: (Int, Int))?
        for part in all where part.tag == "MARK" || part.tag == "INST" {
            var r = ByteReader(try f.read(at: part.at, count: min(part.count, 1 << 20)))
            if part.tag == "MARK" {
                for _ in 0..<(try r.be16()) {
                    let n = try r.be16(), at = try r.be32(), len = Int(try r.u8())
                    try r.skip(len + (len + 1) % 2)
                    marks[n] = at
                }
            } else {
                let root = Int(try r.u8()), detune = Int(try r.i8())
                try r.skip(6)
                found = (clamp(root, 0, 127), detune, try r.be16(), (try r.be16(), try r.be16()))
            }
        }
        guard let f = found else { return nil }
        // Markers lie between frames, so the end marker is already the first frame after the loop.
        let loop = f.mode == 0 ? nil : marks[f.ends.0].flatMap { s in marks[f.ends.1].map { SampleLoop(start: s, end: $0) } }
        return (f.root, f.tune, loop, f.mode == 2)
    }

    public static func wav(_ z: Zone) -> Data {
        var w = ByteWriter()
        let nc = max(1, z.channels.count)
        var body = ByteWriter()
        body.tag("WAVE")
        body.leChunk("fmt ") {
            $0.le16(1); $0.le16(nc); $0.le32(z.sampleRate); $0.le32(z.sampleRate * nc * 2); $0.le16(nc * 2); $0.le16(16)
        }
        body.leChunk("smpl") {
            let sharp = -z.tune
            let semis = Int(floor(Double(sharp) / 100))
            $0.le32(0); $0.le32(0); $0.le32(1_000_000_000 / max(z.sampleRate, 1))
            $0.le32(clamp(z.root + semis, 0, 127))
            $0.le32(Int(Double(sharp - semis * 100) / 100 * 4_294_967_296))
            $0.le32(0); $0.le32(0); $0.le32(z.validLoop == nil ? 0 : 1); $0.le32(0)
            if let l = z.validLoop {
                $0.le32(0); $0.le32(0); $0.le32(l.start); $0.le32(l.end - 1); $0.le32(0); $0.le32(0)
            }
        }
        body.leChunk("data") { d in
            if z.isStereo {
                var both = [Float](repeating: 0, count: z.frames * 2)
                for i in 0..<z.frames { both[2 * i] = z.channels[0][i]; both[2 * i + 1] = z.channels[1][i] }
                d.pcm(both, bigEndian: false)
            } else { d.pcm(z.channels.first ?? [], bigEndian: false) }
        }
        w.tag("RIFF"); w.le32(body.data.count); w.data.append(body.data)
        return w.data
    }
}
