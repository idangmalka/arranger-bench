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
            do { try file.read(into: buf) } catch {
                // An AIFF that breaks off gives what it holds, and then an error instead of an end.
                if done > 0, shortfall(url) != nil { break }
                throw FormatError("\(url.lastPathComponent) is not audio that macOS can read.")
            }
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
        try promised(f, outer, kinds, big: big)?.map { ($0.tag, $0.at, min($0.count, f.stamp.size - $0.at)) }
    }
    /// The same with the lengths the headers claim, which can lie beyond the end of the file.
    private static func promised(_ f: RangedFile, _ outer: String, _ kinds: [String], big: Bool) throws -> [(tag: String, at: Int, count: Int)]? {
        guard f.stamp.size >= 12 else { return nil }
        var head = ByteReader(try f.read(at: 0, count: 12))
        guard try head.tag() == outer else { return nil }
        try head.skip(4)
        guard kinds.contains(try head.tag()) else { return nil }
        var out: [(tag: String, at: Int, count: Int)] = [], p = 12
        while p + 8 <= f.stamp.size, out.count < 10_000 {
            var r = ByteReader(try f.read(at: p, count: 8))
            let tag = try r.tag(), count = big ? try r.be32() : try r.le32()
            out.append((tag, p + 8, count))
            p += 8 + count + count % 2
        }
        return out
    }

    /// How much of a recording is there, and how much its header promises, in seconds. Nil if nothing is missing, or if it can't be known.
    public struct Shortfall: Equatable, Sendable { public var held: Double, promised: Double }
    public static func shortfall(_ url: URL) -> Shortfall? { (try? RangedFile(url)).flatMap { try? shortfall($0) } }

    /// A program that writes while it records may not know the length yet. It leaves 0 or the largest number it can write, less a little.
    private static func isPlaceholder(_ n: Int) -> Bool { n == 0 || n >= 0xFFFF_0000 || (0x7FFF_0000...0x8000_0000).contains(n) }
    private static func shortfall(_ f: RangedFile) throws -> Shortfall? {
        /// Some writers count a header into the length, so a few bytes too many mean nothing.
        func compare(_ held: Int, _ claimed: Int, _ perSecond: Double) -> Shortfall? {
            claimed - held > 64 && perSecond > 0 ? Shortfall(held: Double(max(0, held)) / perSecond, promised: Double(claimed) / perSecond) : nil
        }
        let large = try promised(f, "RF64", ["WAVE"], big: false)
        if let all = try large ?? promised(f, "RIFF", ["WAVE"], big: false) {
            guard let form = all.first(where: { $0.tag == "fmt " }), let data = all.first(where: { $0.tag == "data" }) else { return nil }
            var r = ByteReader(try f.read(at: form.at, count: 16)), claimed = data.count
            try r.skip(4)
            let rate = try r.le32(), stated = try r.le32(), block = try r.le16(), perSecond = stated > 0 ? stated : rate * block
            if large != nil, claimed == 0xFFFF_FFFF, let real = all.first(where: { $0.tag == "ds64" }) {
                var d = ByteReader(try f.read(at: real.at, count: 16))
                try d.skip(8)
                let low = try d.le32(), high = try d.le32()
                guard high < 1 << 16 else { return nil }
                claimed = high << 32 | low
                if claimed == 0 { return nil }
            } else if isPlaceholder(claimed) { return nil }
            return compare(f.stamp.size - data.at, claimed, Double(perSecond))
        }
        guard let all = try promised(f, "FORM", ["AIFF", "AIFC"], big: true), let form = all.first(where: { $0.tag == "COMM" }), let sound = all.first(where: { $0.tag == "SSND" }), !isPlaceholder(sound.count) else { return nil }
        var r = ByteReader(try f.read(at: form.at, count: min(form.count, 22)))
        guard form.count >= 18 else { return nil }
        let sides = try r.be16(), frames = try r.be32(), bits = try r.be16(), power = try r.be16() & 0x7FFF, top = try r.be32()
        try r.skip(4)
        // The sample rate is an 80-bit number. Its first 32 bits are plenty.
        let rate = Double(top) * pow(2, Double(power - 16383 - 31)), packing = form.count >= 22 ? try r.tag() : "NONE"
        guard rate >= 1, rate < 1e7, sides > 0, !isPlaceholder(frames) else { return nil }
        // The chunk begins with eight bytes of its own.
        let held = min(sound.count, f.stamp.size - sound.at) - 8, isPlain = ["NONE", "sowt", "twos", "fl32", "FL32", "fl64", "FL64", "in24", "in32"].contains(packing)
        // Packed audio has no fixed size per frame, so the share that is there has to do. IMA 4:1 counts packets of 64 frames.
        if !isPlain { return compare(held, sound.count - 8, Double(sound.count - 8) / (Double(frames * (packing == "ima4" ? 64 : 1)) / rate)) }
        let frame = sides * ((bits + 7) / 8)
        return compare(held, max(sound.count - 8, frames * frame), rate * Double(frame))
    }

    /// Names for recordings that are opened together. Where several files have the same one, the folder or the ending tells them apart.
    public static func names(for files: [URL]) -> [String] {
        var out = files.map { $0.deletingPathExtension().lastPathComponent }
        for (_, same) in Dictionary(grouping: files.indices, by: { out[$0].lowercased() }) where same.count > 1 {
            let folder = same.map { files[$0].deletingLastPathComponent().lastPathComponent }, ending = same.map { files[$0].pathExtension.lowercased() }
            for marks in [folder, ending, zip(folder, ending).map { "\($0), \($1)" }, same.indices.map { "\($0 + 1)" }] where Set(marks.map { $0.lowercased() }).count == same.count {
                for (i, m) in zip(same, marks) { out[i] += " (\(m))" }
                break
            }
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
