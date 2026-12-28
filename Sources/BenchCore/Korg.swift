import Foundation

/// Korg KMP / KSF / KSC, written from the format appendix in Korg's own manuals.
/// All values are big-endian. Layout on disk:
///   BANK.KSC, BANK/NAME000.KMP, BANK/NAME000/MS000000.KSF
public enum Korg {
    enum Attr { static let compressed = 0x10, noSecondStart = 0x20, reverse = 0x40, loopOff = 0x80 }

    private static func chunks(_ data: Data) throws -> [String: [UInt8]] {
        var r = ByteReader(data), out: [String: [UInt8]] = [:]
        while r.remaining >= 8 {
            let id = try r.tag(), size = try r.be32()
            // Some writers leave the final size too large; accept what is there.
            let body = Array(try r.take(min(size, r.remaining)))
            if out[id] == nil { out[id] = body }
        }
        return out
    }

    // MARK: KSF

    public static func ksf(name: String, samples: [Float], sampleRate: Int, loop: SampleLoop?, number: Int) -> Data {
        var w = ByteWriter()
        let last = max(0, samples.count - 1)
        w.beChunk("SMP1") {
            $0.text(name, 16, pad: 32)
            $0.be32(0); $0.be32(0)
            $0.be32(loop?.start ?? last)
            $0.be32(loop.map { $0.end - 1 } ?? last)   // Korg stores the last frame played
        }
        w.beChunk("SMD1") {
            $0.be32(sampleRate)
            $0.u8(Attr.noSecondStart | (loop == nil ? Attr.loopOff : 0))
            $0.u8(0); $0.u8(1); $0.u8(16)
            $0.be32(samples.count)
            for s in samples { $0.be16(pcm16(s)) }
        }
        w.beChunk("SNO1") { $0.be32(number) }
        w.beChunk("NAME") { $0.text(name, 24, pad: 32) }
        return w.data
    }

    public static func readKSF(_ url: URL) throws -> Zone { try readKSF(url, following: 0) }

    private static func readKSF(_ url: URL, following depth: Int) throws -> Zone {
        let file = url.lastPathComponent
        let c = try chunks(try Data(contentsOf: url))
        guard let smp = c["SMP1"] else { throw FormatError("\(file) is not a Korg sample.") }
        var p = ByteReader(smp)
        var name = try p.text(16)
        try p.skip(8)
        let ls = try p.be32(), le = try p.be32()
        if let long = c["NAME"] {
            var n = ByteReader(long)
            let t = try n.text(min(24, n.remaining))
            if !t.isEmpty { name = t }
        }
        guard let smd = c["SMD1"] else {
            throw FormatError("\(file) is part of a sample split across disks, which is not supported.")
        }
        var d = ByteReader(smd)
        let rate = try d.be32(), attr = Int(try d.u8())
        try d.skip(1)
        let nch = Int(try d.u8()), bits = Int(try d.u8()), count = try d.be32()
        guard attr & Attr.compressed == 0 else { throw FormatError("\(file) uses Korg compression, which is not supported.") }
        guard nch <= 1 else { throw FormatError("\(file) has \(nch) channels; Korg samples are mono.") }

        var audio: [Float] = []
        if d.remaining == 0, let ref = c["SMF1"], depth == 0 {
            // Shared audio: this file only points at another KSF beside it.
            var n = ByteReader(ref)
            let other = try n.text(min(12, n.remaining))
            guard let u = find(other, in: [url.deletingLastPathComponent()]) else {
                throw FormatError("\(file) shares the audio of \(other), which is missing.")
            }
            audio = try readKSF(u, following: 1).channels[0]
        } else if bits == 16 {
            let raw = Array(try d.take(min(count, d.remaining / 2) * 2))
            audio = stride(from: 0, to: raw.count, by: 2).map {
                Float(Int16(bitPattern: UInt16(raw[$0]) << 8 | UInt16(raw[$0 + 1]))) / 32768
            }
        } else if bits == 8 {
            audio = try d.take(min(count, d.remaining)).map { Float(Int8(bitPattern: $0)) / 128 }
        } else { throw FormatError("\(file) has an unsupported \(bits)-bit format.") }

        if attr & Attr.reverse != 0 { audio.reverse() }
        var z = Zone(name: name, sampleRate: rate, channels: [audio])
        if attr & (Attr.loopOff | Attr.reverse) == 0 {
            z.loop = SampleLoop(start: ls, end: le + 1)
            if z.validLoop == nil { z.loop = nil }
        }
        return z
    }

    // MARK: KMP

    public static func kmp(name: String, number: Int,
                           regions: [(root: Int, top: Int, tune: Int, level: Int, file: String)]) -> Data {
        var w = ByteWriter()
        w.beChunk("MSP1") { $0.text(name, 16, pad: 32); $0.u8(regions.count); $0.u8(1) }
        w.beChunk("NAME") { $0.text(name, 24, pad: 32) }
        w.beChunk("RLP1") {
            for r in regions {
                $0.u8(r.root & 0x7F); $0.u8(r.top & 0x7F)
                $0.u8(clamp(r.tune, -99, 99)); $0.u8(clamp(r.level, -99, 99))
                $0.u8(64); $0.u8(0)
                $0.text(r.file, 12, pad: 0)
            }
        }
        w.beChunk("RLP2") { for _ in regions { $0.be32(0) } }
        w.beChunk("RLP3") { for _ in regions { $0.be32(0); $0.be16(0) } }
        w.beChunk("MNO1") { $0.be32(number) }
        return w.data
    }

    public static func readKMP(_ url: URL) throws -> (multisample: Multisample, warnings: [String]) {
        let c = try chunks(try Data(contentsOf: url))
        guard let msp = c["MSP1"], let rlp = c["RLP1"] else {
            throw FormatError("\(url.lastPathComponent) is not a Korg multisample.")
        }
        var m = ByteReader(msp)
        var name = try m.text(16)
        let count = Int(try m.u8())
        if let long = c["NAME"] {
            var n = ByteReader(long)
            let t = try n.text(min(24, n.remaining))
            if !t.isEmpty { name = t }
        }
        let folder = url.deletingLastPathComponent(), own = url.deletingPathExtension()
        var r = ByteReader(rlp), out = Multisample(name: name), warnings: [String] = [], low = 0
        for _ in 0..<count {
            let key = Int(try r.u8()), top = Int(try r.u8() & 0x7F)
            let tune = Int(try r.i8()), level = Int(try r.i8())
            try r.skip(2)
            let file = try r.text(12)
            defer { low = min(127, top + 1) }
            if file.uppercased().hasPrefix("SKIPPEDSAMPL") { continue }
            if file.uppercased().hasPrefix("INTERNAL") {
                warnings.append("\(name): \(file) lives in the keyboard's ROM and cannot be opened."); continue
            }
            guard let u = find(file, in: [own, folder]) else {
                warnings.append("\(name): \(file) is missing."); continue
            }
            do {
                var z = try readKSF(u)
                z.root = key & 0x7F; z.tune = tune; z.korgLevel = level
                z.low = min(low, top); z.high = top
                out.zones.append(z)
            } catch { warnings.append(error.localizedDescription) }
        }
        return (out, warnings)
    }

    public static func readKSC(_ url: URL) throws -> (multisamples: [Multisample], warnings: [String]) {
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let folder = url.deletingLastPathComponent(), own = url.deletingPathExtension()
        var out: [Multisample] = [], warnings: [String] = [], loose = Multisample(name: own.lastPathComponent)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let ext = (line as NSString).pathExtension.uppercased()
            guard ext == "KMP" || ext == "KSF" else { continue }
            guard let u = find(line, in: [own, folder]) else { warnings.append("\(line) is missing."); continue }
            do {
                if ext == "KMP" {
                    let r = try readKMP(u); out.append(r.multisample); warnings += r.warnings
                } else { loose.zones.append(try readKSF(u)) }
            } catch { warnings.append(error.localizedDescription) }
        }
        if !loose.zones.isEmpty { out.append(loose) }
        guard !out.isEmpty else { throw FormatError("No multisamples could be opened from \(url.lastPathComponent).") }
        return (out, warnings)
    }

    /// Case-insensitive lookup, limited to plain file names so a file cannot point outside its own folder.
    private static func find(_ name: String, in folders: [URL]) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\") else { return nil }
        for f in folders {
            let list = (try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? []
            if let hit = list.first(where: { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) { return hit }
        }
        return nil
    }

    // MARK: Export

    /// Builds every file of a KSC bank as relative path -> contents.
    /// KMP has no velocity or stereo, so each layer and each side becomes its own multisample.
    public static func bank(_ ms: Multisample, named bank: String) throws -> (files: [(path: String, data: Data)], notes: [String]) {
        guard !ms.zones.isEmpty else { throw FormatError("There are no samples to export.") }
        let stem = fileStem(bank, 8)
        var files: [(String, Data)] = [], notes: [String] = [], list: [String] = []
        let layers = ms.layers()
        let stereo = ms.zones.contains(where: \.isStereo)
        for (ln, layer) in layers.enumerated() {
            let zones = layer.indices.map { ms.zones[$0] }.sorted { ($0.high, $0.low) < ($1.high, $1.low) }
            guard zones.count <= 128, Set(zones.map(\.high)).count == zones.count else {
                throw FormatError("Two samples end on the same key in one velocity layer. Use Auto map, or give them different velocity ranges.")
            }
            var next = 0
            for z in zones {
                if z.low > next { notes.append("Keys \(noteName(next))–\(noteName(z.low - 1)) had no sample; “\(z.name)” now covers them, because KMP cannot store gaps.") }
                if z.low < next { notes.append("“\(z.name)” overlapped its neighbour and now starts at \(noteName(next)).") }
                next = z.high + 1
            }
            for side in 0..<(stereo ? 2 : 1) {
                let num = list.count
                var name = ms.name
                let suffix = (layers.count > 1 ? " v\(ln + 1)" : "") + (stereo ? (side == 0 ? "-L" : "-R") : "")
                name = String(asciiFold(name).prefix(16 - suffix.count)) + suffix
                let kmpStem = fileStem(ms.name, 5) + String(format: "%03d", num)
                var regions: [(Int, Int, Int, Int, String)] = []
                for (i, z) in zones.enumerated() {
                    let f = String(format: "MS%03d%03d.KSF", num, i)
                    files.append(("\(stem)/\(kmpStem)/\(f)",
                                  ksf(name: z.name, samples: z.channels[min(side, z.channels.count - 1)],
                                      sampleRate: z.sampleRate, loop: z.validLoop, number: i)))
                    regions.append((z.root, z.high, z.tune, z.korgLevel, f))
                }
                files.append(("\(stem)/\(kmpStem).KMP", kmp(name: name, number: num, regions: regions)))
                list.append(kmpStem + ".KMP")
            }
        }
        if layers.count > 1 { notes.append("Each velocity layer became its own multisample. Set the velocity ranges in the keyboard's Sound Edit.") }
        if stereo { notes.append("Stereo samples were written as a -L and -R multisample pair.") }
        files.append(("\(stem).KSC", Data((["#KORG Script Version 1.0"] + list).joined(separator: "\r\n").appending("\r\n").utf8)))
        return (files.map { (path: $0.0, data: $0.1) }, notes)
    }

    static func fileStem(_ s: String, _ n: Int) -> String {
        let ok = asciiFold(s).uppercased().filter { $0.isLetter || $0.isNumber }
        return String((ok.isEmpty ? "BANK" : ok).prefix(n))
    }
}
