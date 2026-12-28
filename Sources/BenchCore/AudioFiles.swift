import AVFoundation
import Foundation

public enum AudioFiles {
    /// Reads anything Core Audio can decode. Root key and loop come from a WAV `smpl` chunk when there is one.
    public static func read(_ url: URL) throws -> Zone {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            throw FormatError("\(url.lastPathComponent) is not audio that macOS can read.")
        }
        let n = AVAudioFrameCount(clamp(file.length, 0, Int64(UInt32.max)))
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else {
            throw FormatError("\(url.lastPathComponent) contains no audio.")
        }
        try file.read(into: buf)
        guard let p = buf.floatChannelData else { throw FormatError("\(url.lastPathComponent) could not be decoded.") }
        let chans = (0..<min(2, Int(buf.format.channelCount))).map {
            Array(UnsafeBufferPointer(start: p[$0], count: Int(buf.frameLength)))
        }
        var z = Zone(name: url.deletingPathExtension().lastPathComponent,
                     sampleRate: Int(file.fileFormat.sampleRate), channels: chans)
        if let d = try? Data(contentsOf: url), let s = try? smpl(d) {
            z.root = s.root; z.tune = s.tune; z.loop = s.loop; z.rootFromFile = true
            if z.validLoop == nil { z.loop = nil }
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
            for i in 0..<z.frames { for c in z.channels { d.le16(pcm16(c[i])) } }
        }
        w.tag("RIFF"); w.le32(body.data.count); w.data.append(body.data)
        return w.data
    }
}
