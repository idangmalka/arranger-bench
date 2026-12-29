import AVFoundation
import Foundation

extension Zone {
    /// Accepts a loop read from a file. Some writers count the end one frame too far, which is safe to correct.
    mutating func setStoredLoop(_ l: SampleLoop?) {
        loop = l
        if let l, l.end > frames, l.end <= frames + 2 { loop = SampleLoop(start: l.start, end: frames) }
        if validLoop == nil { loop = nil }
    }
    /// A rate of zero or a few hertz comes from a damaged file, and nothing could be done with the audio.
    static func checkedRate(_ rate: Double, _ file: String) throws -> Int {
        guard (1000...768_000).contains(rate) else { throw FormatError("\(file) has an unusable sample rate.") }
        return Int(rate)
    }
}

public enum AudioFiles {
    /// Reads anything Core Audio can decode. Root key and loop come from a WAV `smpl` chunk when there is one.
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
        guard file.length <= 1 << 26 else {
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
        if let d = try? Data(contentsOf: url, options: .mappedIfSafe), let s = try? smpl(d) ?? inst(d) {
            z.root = s.root; z.tune = s.tune; z.rootFromFile = true
            z.setStoredLoop(s.loop)
        }
        return z
    }

    private static func smpl(_ data: Data) throws -> (root: Int, tune: Int, loop: SampleLoop?)? {
        var r = ByteReader(data)
        guard try r.tag() == "RIFF" else { return nil }
        try r.skip(4)
        guard try r.tag() == "WAVE" else { return nil }
        while r.remaining >= 8 {
            let id = try r.tag(), size = try r.le32()
            guard id == "smpl" else { try r.skip(size + size % 2); continue }
            try r.skip(12)
            let note = try r.le32(), frac = try r.le32()
            try r.skip(8)
            let loops = try r.le32()
            try r.skip(4)
            var loop: SampleLoop?
            if loops > 0 {
                try r.skip(8)
                let s = try r.le32(), e = try r.le32()
                loop = SampleLoop(start: s, end: e + 1)
            }
            // The fraction is how far above the root the sample sounds, so the correction is its negative.
            var root = clamp(note, 0, 127), cents = Int((Double(frac) / 4_294_967_296 * 100).rounded())
            if cents > 50, root < 127 { root += 1; cents -= 100 }
            return (root, -cents, loop)
        }
        return nil
    }

    /// AIFF keeps the root key in INST and the loop points as named positions in MARK.
    private static func inst(_ data: Data) throws -> (root: Int, tune: Int, loop: SampleLoop?)? {
        var r = ByteReader(data)
        guard try r.tag() == "FORM" else { return nil }
        try r.skip(4)
        guard ["AIFF", "AIFC"].contains(try r.tag()) else { return nil }
        var marks: [Int: Int] = [:], found: (root: Int, tune: Int, ends: (Int, Int)?)?
        while r.remaining >= 8 {
            let id = try r.tag(), size = try r.be32(), next = r.pos + size + size % 2
            if id == "MARK" {
                for _ in 0..<(try r.be16()) {
                    let n = try r.be16(), at = try r.be32(), len = Int(try r.u8())
                    try r.skip(len + (len + 1) % 2)
                    marks[n] = at
                }
            } else if id == "INST" {
                let root = Int(try r.u8()), detune = Int(try r.i8())
                try r.skip(6)
                let mode = try r.be16(), a = try r.be16(), b = try r.be16()
                found = (clamp(root, 0, 127), detune, mode == 0 ? nil : (a, b))
            }
            guard next <= r.end else { break }
            r.pos = next
        }
        guard let f = found else { return nil }
        // Markers lie between frames, so the end marker is already the first frame after the loop.
        let loop = f.ends.flatMap { e in marks[e.0].flatMap { s in marks[e.1].map { SampleLoop(start: s, end: $0) } } }
        return (f.root, f.tune, loop)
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
