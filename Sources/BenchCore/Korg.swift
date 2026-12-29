import Foundation

/// Korg KMP / KSF / KSC, written from the format appendix in Korg's own manuals.
/// All values are big-endian. Each KMP sits beside a folder of the same name
/// that holds its KSF samples. Triton-family workstations also use a KSC file listing the KMPs.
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
            $0.pcm(samples, bigEndian: true)
        }
        w.beChunk("SNO1") { $0.be32(number) }
        w.beChunk("NAME") { $0.text(name, 24, pad: 32) }
        return w.data
    }

    static let maxDecodedBytes = 3 << 30
    /// Samples already read for one bank. Regions that share a file share its memory, and a small file cannot unpack without end.
    private final class Cache {
        var zones: [URL: Zone] = [:], bytes = 0
        func read(_ u: URL) throws -> Zone {
            if let z = zones[u] { return z }
            let z = try readKSF(u, following: 0)
            bytes += z.frames * 4
            guard bytes <= maxDecodedBytes else { throw FormatError("The bank unpacks to more than 3 GB, which is too much to open.") }
            zones[u] = z
            return z
        }
    }

    public static func readKSF(_ url: URL) throws -> Zone { try readKSF(url, following: 0) }

    private static func readKSF(_ url: URL, following depth: Int) throws -> Zone {
        let file = url.lastPathComponent
        let c = try chunks(try Data(contentsOf: url))
        guard let smp = c["SMP1"] else { throw FormatError("\(file) is not a Korg sample.") }
        var p = ByteReader(smp)
        var name = try p.text(16)
        // One byte of default bank, then a three-byte start address.
        let start = try p.be32() & 0xFFFFFF
        try p.skip(4)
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
        let rate = try Zone.checkedRate(Double(try d.be32()), file), attr = Int(try d.u8())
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
            z.setStoredLoop(SampleLoop(start: ls, end: le + 1))
        }
        if start > 0, start < z.frames - 1, attr & Attr.reverse == 0 { z.trim(start..<z.frames) }
        return z
    }

    // MARK: KMP

    public static func kmp(name: String, number: Int,
                           regions: [(root: Int, top: Int, tune: Int, level: Int, fixed: Bool, file: String)]) -> Data {
        var w = ByteWriter()
        w.beChunk("MSP1") { $0.text(name, 16, pad: 32); $0.u8(regions.count); $0.u8(1) }
        w.beChunk("NAME") { $0.text(name, 24, pad: 32) }
        w.beChunk("RLP1") {
            for r in regions {
                $0.u8(r.root & 0x7F | (r.fixed ? 0x80 : 0)); $0.u8(r.top & 0x7F)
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

    public static func readKMP(_ url: URL) throws -> (multisample: Multisample, warnings: [String]) { try readKMP(url, Cache()) }
    private static func readKMP(_ url: URL, _ cache: Cache) throws -> (multisample: Multisample, warnings: [String]) {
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
                var z = try cache.read(u)
                z.id = UUID()
                z.root = key & 0x7F; z.fixedPitch = key & 0x80 != 0; z.tune = tune; z.korgLevel = level; z.rootFromFile = true
                z.low = min(low, top); z.high = top
                out.zones.append(z)
            } catch { warnings.append("\(name): \(error.naming(u))") }
        }
        return (out, warnings)
    }

    public static func readKSC(_ url: URL) throws -> (multisamples: [Multisample], warnings: [String]) {
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let folder = url.deletingLastPathComponent(), own = url.deletingPathExtension()
        var out: [Multisample] = [], warnings: [String] = [], loose = Multisample(name: own.lastPathComponent)
        let cache = Cache()
        var listed = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), listed.insert(line.uppercased()).inserted else { continue }
            let ext = (line as NSString).pathExtension.uppercased()
            guard ext == "KMP" || ext == "KSF" else { continue }
            guard let u = find(line, in: [own, folder]) else { warnings.append("\(line) is missing."); continue }
            do {
                if ext == "KMP" {
                    let r = try readKMP(u, cache); out.append(r.multisample); warnings += r.warnings
                } else { loose.zones.append(try cache.read(u)) }
            } catch { warnings.append(error.naming(u)) }
        }
        if !loose.zones.isEmpty { out.append(loose) }
        guard !out.isEmpty else { throw FormatError("No multisamples could be opened from \(url.lastPathComponent).") }
        return (joinStereo(out), warnings)
    }

    /// Korg stores stereo as two mono multisamples. Rejoins a pair only when everything but the audio agrees.
    public static func joinStereo(_ list: [Multisample]) -> [Multisample] {
        var out: [Multisample] = []
        for m in list {
            if let last = out.last, last.name.count > 2, m.name.count > 2, last.name.dropLast(2) == m.name.dropLast(2),
               ["-L", "_L"].contains(String(last.name.suffix(2))), ["-R", "_R"].contains(String(m.name.suffix(2))),
               last.zones.count == m.zones.count, zip(last.zones, m.zones).allSatisfy({ a, b in
                   [a.root, a.tune, a.low, a.high, a.frames, a.sampleRate, a.korgLevel] == [b.root, b.tune, b.low, b.high, b.frames, b.sampleRate, b.korgLevel]
                       && a.loop == b.loop && a.fixedPitch == b.fixedPitch && !a.isStereo && !b.isStereo
               }) {
                var j = Multisample(name: String(m.name.dropLast(2)), zones: last.zones)
                for i in j.zones.indices { j.zones[i].channels.append(m.zones[i].channels[0]) }
                out[out.count - 1] = j
            } else { out.append(m) }
        }
        return out
    }

    /// Lower-case paths of the KMP and KSF files that these KSC and KMP files load, so a folder is not read twice.
    public static func referenced(by lists: [URL]) -> Set<String> {
        var out = Set<String>()
        for u in lists {
            let own = u.deletingPathExtension(), folder = u.deletingLastPathComponent()
            guard let data = try? Data(contentsOf: u) else { continue }
            var names: [String] = []
            if u.pathExtension.lowercased() == "ksc" {
                names = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            } else if let rlp = try? chunks(data)["RLP1"] {
                var r = ByteReader(rlp)
                while r.remaining >= 18 { try? r.skip(6); names.append((try? r.text(12)) ?? "") }
            }
            for n in Set(names) { if let f = find(n, in: [own, folder]) { out.insert(f.standardizedFileURL.path.lowercased()) } }
        }
        return out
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

    public struct Export: Sendable {
        /// Relative path and contents of every file.
        public var files: [(path: String, data: Data)] = []
        /// The multisamples to load on the keyboard, in order.
        public var items: [(file: String, about: String)] = []
        /// What will be missing, changed or refused.
        public var notes: [String] = []
        /// Facts about how the export is arranged. Nothing is wrong with these.
        public var info: [String] = []
        /// What the keyboard will list for each multisample: plain letters, cut short, with marks for sides and layers.
        public var names: [(name: String, listed: [String])] = []
        /// The same for samples whose names have letters that the files cannot hold.
        public var samples: [(name: String, listed: [String])] = []
        public var audioBytes = 0
    }

    /// Writes multisamples for one keyboard model. KMP has no velocity, stereo or key gaps, so each layer and
    /// each side becomes its own multisample, and gaps are filled with a silent sample.
    public static func export(_ list: [Multisample], named bank: String, for model: KeyboardModel) throws -> Export {
        let list = list.filter { !$0.zones.isEmpty }
        guard !list.isEmpty else { throw FormatError("There are no samples to export.") }
        var out = Export(), stems = Set<String>(), names = Set<String>(), number = 0, layered = false, stereoUsed = false, short: [String] = [], count = 0
        let folder = fileStem(bank, 8)
        for ms in list {
            let layers = ms.layers(), stereo = ms.zones.contains(where: \.isStereo)
            layered = layered || layers.count > 1
            stereoUsed = stereoUsed || stereo
            out.notes += oscillatorNote(ms.name, layers: layers.count, sides: stereo ? 2 : 1, for: model).map { [$0] } ?? []
            let faults = ms.velocityFaults()
            out.notes += [faults.silent, faults.doubled].compactMap { $0 }
            // Names are cut to 16 characters, so two long ones can end up the same. The keyboard lists them by name.
            // One number serves the whole multisample, so its layers and sides stay together.
            var tag = "", again = 2
            func title(_ layer: Int, _ side: Int) -> String {
                let label = tag + (layers.count > 1 ? " v\(layer + 1)" : "") + (stereo ? model.stereoSuffixes[side] : "")
                return String(asciiFold(ms.name).prefix(16 - label.count)) + label
            }
            func titles() -> [String] { layers.indices.flatMap { l in (0..<(stereo ? 2 : 1)).map { title(l, $0) } } }
            while !names.isDisjoint(with: titles()) { tag = " \(again)"; again += 1 }
            names.formUnion(titles())
            let sampleNames = ms.shortNames(16)
            out.names.append((ms.name, titles()))
            for (ln, layer) in layers.enumerated() {
                let zones = try layer.indices.map { try prepare(ms.zones[$0], &out.notes) }.sorted { ($0.high, $0.low) < ($1.high, $1.low) }
                let owner = try owners(zones, in: ms.name, &out.notes)
                short += zones.filter(\.hasShortLoop).map(\.name)
                let topKey = owner.lastIndex { $0 != nil }!
                let layerMark = layers.count > 1 ? "\(ln + 1)" : ""
                // One stem for both sides, so a stereo pair shares its name. Eight characters is the format's limit.
                var stem = "", n = 1
                repeat {
                    let tail = layerMark + (n > 1 ? "\(layerMark.isEmpty ? "" : "N")\(n)" : ""), room = (stereo ? 6 : 8) - tail.count
                    stem = fileStem(ms.name, max(1, room)) + tail; n += 1
                } while !stems.insert(stem).inserted
                for side in 0..<(stereo ? 2 : 1) {
                    let suffix = stereo ? model.stereoSuffixes[side] : "", name = title(ln, side), file = stem + suffix
                    var regions: [(Int, Int, Int, Int, Bool, String)] = [], written: [Int: String] = [:]
                    func add(_ z: Zone, _ audio: [Float], _ top: Int, _ index: Int) {
                        // A sample that returns on higher keys is stored once and used twice.
                        let f = written[index] ?? String(format: "MS%03d%03d.KSF", number % 1000, written.count)
                        if written[index] == nil {
                            out.files.append(("\(folder)/\(file)/\(f)", ksf(name: sampleNames[z.id] ?? z.name, samples: audio, sampleRate: z.sampleRate, loop: z.validLoop, number: written.count)))
                            out.audioBytes += audio.count * 2; count += 1
                            written[index] = f
                        }
                        regions.append((z.root, top, z.tune, z.korgLevel, z.fixedPitch, f))
                    }
                    for k in 0...topKey where k == topKey || owner[k] != owner[k + 1] {
                        if let i = owner[k] { add(zones[i], zones[i].channels[min(side, zones[i].channels.count - 1)], k, i) } else {
                            var quiet = Zone(name: "Silence", sampleRate: zones[0].sampleRate, channels: [[Float](repeating: 0, count: 64)])
                            quiet.root = k
                            add(quiet, quiet.channels[0], k, -1)
                        }
                    }
                    guard regions.count <= 128 else { throw FormatError("“\(ms.name)” needs \(regions.count) key zones in one layer; KMP allows 128.") }
                    out.files.append(("\(folder)/\(file).KMP", kmp(name: name, number: number, regions: regions)))
                    var about = ms.name
                    if layers.count > 1 { about += ", velocity \(layer.range.lowerBound)–\(layer.range.upperBound)" }
                    if stereo { about += side == 0 ? ", left" : ", right" }
                    if !tag.isEmpty { about += ", listed as “\(name)”" }
                    out.items.append(("\(folder)/\(file).KMP", about))
                    number += 1
                }
            }
        }
        var told = Set<String>()
        for z in list.flatMap(\.zones) where !z.name.allSatisfy(\.isASCII) && told.insert(z.name).inserted { out.samples.append((z.name, [String(asciiFold(z.name).prefix(16))])) }
        if layered { out.info.append("Each velocity layer is its own multisample. Set the velocity ranges listed here in the keyboard's Sound Edit.") }
        if stereoUsed { out.info.append("Stereo samples became left and right multisample pairs.") }
        out.notes += limitNotes(samples: count, bytes: out.audioBytes, shortLoops: short, for: model)
        if model.writesKSC {
            let names = out.items.map { ($0.file as NSString).lastPathComponent }
            out.files.append(("\(folder).KSC", Data((["#KORG Script Version 1.0"] + names).joined(separator: "\r\n").appending("\r\n").utf8)))
        }
        var seen = Set<String>()
        out.notes = out.notes.filter { seen.insert($0).inserted }
        return out
    }

    /// Which zone plays on each key. A Korg multisample has one sample per key, so where zones overlap,
    /// the narrower one is the special case and wins. Expects the zones of one velocity layer, sorted by key.
    static func owners(_ zones: [Zone], in name: String, _ notes: inout [String]) throws -> [Int?] {
        var owner = [Int?](repeating: nil, count: 128)
        for (i, z) in zones.enumerated() {
            for k in z.low...max(z.low, z.high) { if let o = owner[k], zones[o].high - zones[o].low <= z.high - z.low { continue }; owner[k] = i }
        }
        for (i, z) in zones.enumerated() {
            guard owner.contains(i) else {
                throw FormatError("In “\(name)”, “\(z.name)” is hidden behind other samples on the same keys. Use Map > Auto Map or Drum Map, or give them different velocity ranges.")
            }
            let lost = (z.low...max(z.low, z.high)).filter { owner[$0] != i }
            if let a = lost.first, let b = lost.last { notes.append("“\(z.name)” overlaps another sample, so it does not play on some keys from \(noteName(a)) to \(noteName(b)). A Korg multisample has one sample per key.") }
        }
        return owner
    }

    /// A Sound has a fixed number of oscillators, and a layer that finds none stays silent.
    public static func oscillatorNote(_ name: String, layers: Int, sides: Int, for model: KeyboardModel) -> String? {
        guard let most = model.maxOscillators, layers * sides > most else { return nil }
        return "“\(name)” needs \(layers * sides) oscillators (\(layers) velocity layers\(sides == 2 ? ", left and right" : "")), but a Sound has \(most). Use fewer velocity layers."
    }
    /// What the keyboard's own limits say about an export as a whole. Memory counts samples as they are, not compressed.
    public static func limitNotes(samples: Int, bytes: Int, shortLoops: [String], for model: KeyboardModel) -> [String] {
        var out: [String] = []
        if let most = model.maxSamples, samples > most {
            out.append("This holds \(samples.formatted()) samples, more than the \(most.formatted()) a \(model.rawValue) can keep. Export it in parts.")
        }
        if let mb = model.sampleMemoryMB, bytes > mb * 1_048_576 {
            out.append("This needs \((bytes + 1_048_575) / 1_048_576) MB, more than the \(mb) MB of sample memory in a \(model.rawValue)."
                + (model.compressesSamples && bytes <= mb * 2_097_152 ? " It may fit if the keyboard compresses the samples, which lowers their quality for good." : ""))
        }
        let names = NSOrderedSet(array: shortLoops).array as? [String] ?? []
        if model.compressesSamples, let first = names.first {
            out.append("“\(first)”\(names.count > 1 ? " and \(names.count - 1) more have loops" : " has a loop") shorter than \(KeyboardModel.shortestLoop) samples. The keyboard cannot compress \(names.count > 1 ? "them" : "it"), so leave Compression off.")
        }
        return out
    }

    /// Brings a sample inside the limits every Pa manual states: 11,025 to 48,000 Hz and 1,048,576 frames.
    public static func prepare(_ zone: Zone, _ notes: inout [String]) throws -> Zone {
        var z = zone
        if !KeyboardModel.sampleRates.contains(z.sampleRate) {
            let to = z.sampleRate == 88_200 || z.sampleRate == 176_400 ? 44_100 : z.sampleRate > 48_000 ? 48_000 : 22_050
            notes.append("“\(z.name)” was converted from \(z.sampleRate) to \(to) Hz, because Korg accepts 11,025–48,000 Hz.")
            z = try z.resampled(to: to)
        }
        if z.frames > KeyboardModel.maxSampleFrames {
            let lost = z.validLoop.map { $0.end > KeyboardModel.maxSampleFrames } ?? false
            z.trim(0..<KeyboardModel.maxSampleFrames)
            z.fadeOutIfUnlooped()
            notes.append("“\(z.name)” was shortened to \(String(format: "%.1f", z.duration)) seconds, Korg's longest sample.\(lost ? " Its loop lay beyond that and was removed." : "")")
        }
        if z.peak > 1 { notes.append("“\(z.name)” is louder than full scale and will distort. Use Process > Normalize.") }
        return z
    }

    static func fileStem(_ s: String, _ n: Int) -> String {
        let ok = asciiFold(s).uppercased().filter { $0.isLetter || $0.isNumber }
        return String((ok.isEmpty ? "BANK" : ok).prefix(n))
    }
}

extension Zone {
    /// Korg's compression refuses a loop this short.
    public var hasShortLoop: Bool { validLoop.map { $0.length < KeyboardModel.shortestLoop } ?? false }
    mutating func fadeOutIfUnlooped() { if validLoop == nil { fadeOut(ms: 20) } }
}
