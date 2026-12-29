import Foundation

/// SoundFont 2.01 reader and writer for sample maps: key and velocity ranges, root, tuning, loops, stereo pairs.
/// Envelopes, filters and modulators are not carried over.
public enum SoundFont {
    private enum Gen {
        static let start = 0, end = 1, loopStart = 2, loopEnd = 3, startC = 4, endC = 12, pan = 17, release = 38
        static let instrument = 41, keyRange = 43, velRange = 44, loopStartC = 45, attenuation = 48, loopEndC = 50
        static let coarse = 51, fine = 52, sampleID = 53, sampleModes = 54, scaleTuning = 56, rootKey = 58
    }

    // MARK: Write

    /// An instrument name as the file holds it: 19 plain letters, with a mark that is never cut off.
    public static func instrumentName(_ name: String, _ mark: String = "") -> String { asciiFold(name).prefix(19 - mark.count) + mark }

    public static func write(_ ms: Multisample) throws -> Data { try write([ms], name: ms.name) }

    /// Each multisample becomes one instrument with its own preset.
    public static func write(_ list: [Multisample], name title: String) throws -> Data { try write(list, title, keys: nil) }

    /// Apple's sampler plays the first 256 key ranges of a bank and silently leaves out the rest.
    static let previewLimit = 256
    /// It also goes no higher than the pitch of this key. Keys above it borrow the difference from the root.
    private static let previewTop = 120
    /// Whether a key needs a range of its own in the preview.
    private static func alone(_ z: Zone, _ k: Int) -> Bool { z.fixedPitch || k > previewTop }
    struct PreviewBlock { var keys: ClosedRange<Int>, ranges: Int, bytes: Int }

    /// Splits the keyboard into stretches that the sampler can hold whole. `sounds` tells which keys have a sample at all.
    static func previewBlocks(_ ms: Multisample) -> (blocks: [PreviewBlock], sounds: [Bool]) {
        let owners = ms.layers().map { ms.keyOwners($0.indices) }
        var blocks: [PreviewBlock] = [], here = Set<Int>()
        for k in 0...127 {
            let on = owners.compactMap { $0[k] }
            let more = owners.reduce(0) { n, o in o[k].map { alone(ms.zones[$0], k) || k == 0 || o[k - 1] != $0 ? n + 1 : n } ?? n }
            if blocks.isEmpty || blocks[blocks.count - 1].ranges + more > previewLimit {
                here = []
                blocks.append(PreviewBlock(keys: k...k, ranges: on.count, bytes: 0))
            } else {
                blocks[blocks.count - 1].keys = blocks[blocks.count - 1].keys.lowerBound...k
                blocks[blocks.count - 1].ranges += more
            }
            for i in on where here.insert(i).inserted { blocks[blocks.count - 1].bytes += ms.zones[i].frames * ms.zones[i].channels.count * 2 }
        }
        return (blocks, (0...127).map { k in owners.contains { $0[k] != nil } })
    }

    /// What `SamplePlayer` hands to Apple's sampler for some of the keys. It differs from the exported file in two ways:
    /// where zones overlap only the one a Korg would play is there, and each key of a fixed-pitch zone has a root of its own,
    /// because the sampler ignores scale tuning. So does each of the highest keys.
    static func preview(_ ms: Multisample, keys part: ClosedRange<Int> = 0...127) throws -> Data { try preview(ms, spread(ms, Set(part))) }
    private static func preview(_ ms: Multisample, _ keys: [UUID: [ClosedRange<Int>]], release: (Zone) -> Int = { _ in -3986 }) throws -> Data {
        try write([Multisample(name: ms.name, zones: ms.zones.filter { keys[$0.id] != nil })], ms.name, keys: keys, release: release)
    }
    private static func spread(_ ms: Multisample, _ part: Set<Int>) -> [UUID: [ClosedRange<Int>]] {
        var keys: [UUID: [ClosedRange<Int>]] = [:]
        for l in ms.layers() {
            let owners = ms.keyOwners(l.indices)
            for k in part.sorted() {
                guard let i = owners[k] else { continue }
                let z = ms.zones[i]
                if !alone(z, k), let last = keys[z.id]?.last, last.upperBound == k - 1 { keys[z.id]![keys[z.id]!.count - 1] = last.lowerBound...k } else { keys[z.id, default: []].append(k...k) }
            }
        }
        return keys
    }

    /// A person's own sound for one sampler, as `SamplePlayer` would play it. If it is too big, the keys in `first` come first, and `missing` are
    /// those left out. `rings` lets samples without a loop sound to their end, like drums.
    static func own(_ ms: Multisample, first: Set<Int>, rings: Bool, limit: Int) throws -> (data: Data, missing: Set<Int>) {
        let zones = Dictionary(ms.zones.map { ($0.id, $0) }) { a, _ in a }, on = ms.soundingKeys.intersection(0...127)
        func fits(_ k: [UUID: [ClosedRange<Int>]]) -> Bool {
            var ranges = 0, bytes = 0
            for (id, r) in k { let z = zones[id]!; ranges += r.count * z.channels.count; bytes += z.frames * z.channels.count * 2 }
            return ranges <= previewLimit && bytes <= limit
        }
        var part = on, keys = spread(ms, on)
        if !fits(keys) {
            part = []; keys = [:]
            // Then those around the middle of the keyboard, where most is played.
            for k in on.sorted(by: { (first.contains($0) ? 0 : 1, abs($0 - 60), $0) < (first.contains($1) ? 0 : 1, abs($1 - 60), $1) }) {
                let more = spread(ms, part.union([k]))
                if fits(more) { part.insert(k); keys = more }
            }
        }
        guard !keys.isEmpty else { throw FormatError("“\(ms.name)” is too big to play in a style.") }
        return (try preview(ms, keys) { rings && $0.validLoop == nil ? 7973 : -3986 }, on.subtracting(part))
    }

    /// For `SetSounds`: every zone sounds, also where several lie on one key. `release` is in timecents, for 100 dB.
    static func layered(_ ms: Multisample, release: Int? = nil) throws -> Data {
        let keys = Dictionary(uniqueKeysWithValues: ms.zones.map { z in (z.id, z.low > previewTop ? (z.low...z.high).map { $0...$0 } : (z.high <= previewTop ? [z.low...z.high] : [z.low...previewTop] + (previewTop + 1...z.high).map { $0...$0 })) })
        return try write([ms], ms.name, keys: keys) { _ in release ?? -3986 }
    }
    private static func write(_ list: [Multisample], _ title: String, keys: [UUID: [ClosedRange<Int>]]?, release: (Zone) -> Int = { _ in -3986 }) throws -> Data {
        let list = list.filter { !$0.zones.isEmpty }
        guard !list.isEmpty else { throw FormatError("There are no samples to export.") }
        guard list.count <= 128 else { throw FormatError("A SoundFont bank holds 128 instruments; this would need \(list.count).") }
        var smpl = ByteWriter(), shdr = ByteWriter(), ibag = ByteWriter(), igen = ByteWriter(), firstBag: [Int] = []
        var sampleCount = 0, genCount = 0
        smpl.data.reserveCapacity(list.reduce(0) { $0 + $1.sampleBytes + $1.zones.count * 200 })
        for ms in list {
          firstBag.append(ibag.data.count / 4)
          let names = ms.shortNames(17)
          for z in ms.zones {
            for (side, audio) in z.channels.enumerated() {
                let begin = smpl.data.count / 2
                smpl.pcm(audio, bigEndian: false)
                let end = smpl.data.count / 2
                for _ in 0..<46 { smpl.le16(0) }   // required guard points
                let l = z.validLoop ?? SampleLoop(start: 0, end: audio.count)
                let suffix = z.isStereo ? (side == 0 ? "_L" : "_R") : ""
                shdr.text(String(asciiFold(names[z.id] ?? z.name).prefix(19 - suffix.count)) + suffix, 20, pad: 0)
                shdr.le32(begin); shdr.le32(end); shdr.le32(begin + l.start); shdr.le32(begin + l.end)
                shdr.le32(z.sampleRate); shdr.u8(z.root); shdr.u8(0)
                shdr.le16(z.isStereo ? (side == 0 ? sampleCount + 1 : sampleCount - 1) : 0)
                shdr.le16(z.isStereo ? (side == 0 ? 4 : 2) : 1)

                for r in keys.map({ $0[z.id] ?? [] }) ?? [z.low...max(z.low, z.high)] {
                    ibag.le16(genCount); ibag.le16(0)
                    let own = keys != nil && alone(z, r.lowerBound), k = r.lowerBound
                    let root = !own ? z.root : z.fixedPitch ? min(k, previewTop) : max(0, z.root - max(0, k - previewTop))
                    // Key range must come first, velocity second and sample last.
                    igen.le16(Gen.keyRange); igen.u8(r.lowerBound); igen.u8(r.upperBound)
                    igen.le16(Gen.velRange); igen.u8(z.velLow); igen.u8(z.velHigh)
                    // The default release of 1 ms cuts a low note off with a click. This one takes 0.1 s to fall by 100 dB.
                    var gens = [(Gen.release, release(z)), (Gen.rootKey, root), (Gen.coarse, z.tune / 100), (Gen.fine, z.tune % 100),
                                (Gen.sampleModes, z.validLoop == nil ? 0 : 1)]
                    if z.fixedPitch, !own { gens.append((Gen.scaleTuning, 0)) }
                    if z.isStereo { gens.append((Gen.pan, side == 0 ? -500 : 500)) }
                    gens.append((Gen.sampleID, sampleCount))
                    for (g, v) in gens { igen.le16(g); igen.le16(v) }
                    genCount += 2 + gens.count
                }
                sampleCount += 1
            }
          }
        }
        guard smpl.data.count < Int(UInt32.max) / 2 else { throw FormatError("That is too much audio for one SoundFont.") }
        guard sampleCount < 65535, genCount < 65535 else { throw FormatError("That is too many samples for one SoundFont.") }
        shdr.text("EOS", 46, pad: 0)
        let lastBag = ibag.data.count / 4
        ibag.le16(genCount); ibag.le16(0)
        igen.le32(0)
        let names = list.map { instrumentName($0.name) }

        var body = ByteWriter()
        body.tag("sfbk")
        body.leChunk("LIST") {
            $0.tag("INFO")
            $0.leChunk("ifil") { $0.le16(2); $0.le16(1) }
            $0.leChunk("isng") { $0.text("EMU8000", 8, pad: 0) }
            $0.leChunk("INAM") { $0.text(String(title.prefix(63)), 64, pad: 0) }
            $0.leChunk("ISFT") { $0.text("Arranger Bench", 16, pad: 0) }
        }
        body.leChunk("LIST") { $0.tag("sdta"); $0.leChunk("smpl") { $0.data.append(smpl.data) } }
        body.leChunk("LIST") {
            $0.tag("pdta")
            $0.leChunk("phdr") {
                for (i, n) in names.enumerated() {
                    $0.text(n, 20, pad: 0); $0.le16(i); $0.le16(0); $0.le16(i); $0.le32(0); $0.le32(0); $0.le32(0)
                }
                $0.text("EOP", 20, pad: 0); $0.le16(0); $0.le16(0); $0.le16(names.count); $0.le32(0); $0.le32(0); $0.le32(0)
            }
            $0.leChunk("pbag") { for i in 0...names.count { $0.le16(i); $0.le16(0) } }
            $0.leChunk("pmod") { $0.text("", 10, pad: 0) }
            $0.leChunk("pgen") { for i in names.indices { $0.le16(Gen.instrument); $0.le16(i) }; $0.le32(0) }
            $0.leChunk("inst") {
                for (i, n) in names.enumerated() { $0.text(n, 20, pad: 0); $0.le16(firstBag[i]) }
                $0.text("EOI", 20, pad: 0); $0.le16(lastBag)
            }
            $0.leChunk("ibag") { $0.data.append(ibag.data) }
            $0.leChunk("imod") { $0.text("", 10, pad: 0) }
            $0.leChunk("igen") { $0.data.append(igen.data) }
            $0.leChunk("shdr") { $0.data.append(shdr.data) }
        }
        var w = ByteWriter()
        w.tag("RIFF"); w.le32(body.data.count); w.data.append(body.data)
        return w.data
    }

    // MARK: Read

    private struct Header { var name = "", start = 0, end = 0, ls = 0, le = 0, rate = 0, root = 60, corr = 0, link = 0, type = 1 }

    /// Every instrument in the file becomes one multisample.
    public static func read(_ data: Data) throws -> [Multisample] {
        var r = ByteReader(data)
        guard try r.tag() == "RIFF" else { throw FormatError("This is not a SoundFont file.") }
        try r.skip(4)
        guard try r.tag() == "sfbk" else { throw FormatError("This is not a SoundFont file.") }
        var t: [String: Range<Int>] = [:]
        while r.remaining >= 8 {
            let id = try r.tag(), size = min(try r.le32(), r.remaining), next = r.pos + size
            if id == "LIST" {
                _ = try r.tag()
                while r.pos + 8 <= next {
                    let sub = try r.tag(), n = min(try r.le32(), r.remaining)
                    t[sub] = r.pos..<r.pos + n
                    r.pos = min(r.end, r.pos + n + n % 2)
                }
            }
            r.pos = min(r.end, next + size % 2)
        }
        func table(_ id: String) throws -> ByteReader {
            guard let x = t[id] else { throw FormatError("The SoundFont is missing its “\(id)” table.") }
            return ByteReader(Array(r.bytes[x]))
        }
        guard let pcm = t["smpl"] else { throw FormatError("The SoundFont contains no sample data.") }

        var sh = try table("shdr"), headers: [Header] = []
        while sh.remaining >= 46 {
            var h = Header()
            h.name = try sh.text(20)
            h.start = try sh.le32(); h.end = try sh.le32(); h.ls = try sh.le32(); h.le = try sh.le32()
            h.rate = try sh.le32(); h.root = Int(try sh.u8()); h.corr = Int(try sh.i8())
            h.link = try sh.le16(); h.type = try sh.le16()
            headers.append(h)
        }
        var ir = try table("inst"), insts: [(String, Int)] = []
        while ir.remaining >= 22 { insts.append((try ir.text(20), try ir.le16())) }
        var br = try table("ibag"), bags: [Int] = []
        while br.remaining >= 4 { bags.append(try br.le16()); try br.skip(2) }
        var gr = try table("igen"), gens: [(Int, Int)] = []
        while gr.remaining >= 4 { gens.append((try gr.le16(), try gr.le16())) }

        // Zones often share one sample. Decoding it once lets them share the memory too.
        struct Key: Hashable { var a: Int, b: Int, att: Int }
        var cache: [Key: [Float]] = [:], decoded = 0
        func audio(_ a: Int, _ b: Int, _ att: Int) throws -> [Float] {
            let key = Key(a: a, b: b, att: att)
            if let hit = cache[key] { return hit }
            let gain = Float(pow(10, -Double(att) / 200))
            let base = pcm.lowerBound, total = pcm.count / 2
            let lo = clamp(a, 0, total), hi = clamp(b, lo, total)
            // A small damaged file can ask for the same audio thousands of times.
            decoded += (hi - lo) * 4
            guard decoded <= Korg.maxDecodedBytes else { throw FormatError("The SoundFont unpacks to more than 3 GB, which is too much to open.") }
            let x = (lo..<hi).map {
                Float(Int16(bitPattern: UInt16(r.bytes[base + $0 * 2]) | UInt16(r.bytes[base + $0 * 2 + 1]) << 8)) / 32768 * gain
            }
            cache[key] = x
            return x
        }
        var out: [Multisample] = []
        for i in 0..<max(0, insts.count - 1) {
            var ms = Multisample(name: insts[i].0), global: [Int: Int] = [:]
            var sides: [(sample: Int, zone: Int, pan: Int)] = []
            let from = insts[i].1, to = insts[i + 1].1
            guard from <= to, to < bags.count else { throw FormatError("The SoundFont's instrument table is damaged.") }
            for b in from..<to {
                guard bags[b] <= bags[b + 1], bags[b + 1] <= gens.count else { throw FormatError("The SoundFont's zone table is damaged.") }
                var g = global
                for (k, v) in gens[bags[b]..<bags[b + 1]] { g[k] = v }
                guard let sid = g[Gen.sampleID] else { if b == from { global = g }; continue }
                guard sid < headers.count else { continue }
                let h = headers[sid]
                guard h.type & 0x8000 == 0 else { continue }   // refers to ROM in an old sound card
                func s(_ k: Int) -> Int { Int(Int16(truncatingIfNeeded: g[k] ?? 0)) }
                let a = h.start + s(Gen.start) + 32768 * s(Gen.startC)
                let e = h.end + s(Gen.end) + 32768 * s(Gen.endC)
                var x = try audio(a, e, clamp(s(Gen.attenuation), 0, 1440))
                guard x.count > 1, (1000...768_000).contains(h.rate) else { continue }
                var z = Zone(name: h.name, sampleRate: h.rate, channels: [x])
                let kr = g[Gen.keyRange] ?? 0x7F00, vr = g[Gen.velRange] ?? 0x7F00
                z.low = min(kr & 0xFF, 127); z.high = clamp(kr >> 8, z.low, 127)
                z.velLow = clamp(vr & 0xFF, 1, 127); z.velHigh = clamp(vr >> 8, z.velLow, 127)
                z.fixedPitch = g[Gen.scaleTuning] == 0
                let own = h.root <= 127 ? h.root : 60
                let key = g[Gen.rootKey].map { Int(Int16(truncatingIfNeeded: $0)) } ?? -1
                // Whole semitones of tuning fold into the root key, leaving only cents.
                let cents = s(Gen.coarse) * 100 + s(Gen.fine) + h.corr
                let semis = Int((Double(cents) / 100).rounded())
                z.root = clamp(((0...127).contains(key) ? key : own) - (z.fixedPitch ? 0 : semis), 0, 127)
                z.tune = cents - semis * 100
                if z.fixedPitch, abs(cents) <= 99 { z.tune = cents } else if z.fixedPitch {
                    // The root has no effect on a sample with a fixed pitch, so whole semitones go into its speed.
                    z.sampleRate = clamp(Int((Double(h.rate) * pow(2, Double(semis) / 12)).rounded()), 1000, 768_000)
                }
                if s(Gen.sampleModes) & 1 == 1 {
                    z.setStoredLoop(SampleLoop(start: h.ls + s(Gen.loopStart) + 32768 * s(Gen.loopStartC) - a,
                                               end: h.le + s(Gen.loopEnd) + 32768 * s(Gen.loopEndC) - a))
                }
                // Join the second half of a stereo pair to the first.
                // It is either linked in the sample table, or two mono samples panned hard left and right.
                let pan = s(Gen.pan), linked = h.type == 2 || h.type == 4
                if let k = sides.lastIndex(where: { side in
                    let o = ms.zones[side.zone]
                    guard !o.isStereo, o.sampleRate == z.sampleRate, o.low == z.low, o.high == z.high, o.velLow == z.velLow, o.velHigh == z.velHigh,
                          abs(o.frames - z.frames) <= max(64, z.frames / 20) else { return false }
                    return linked ? side.sample == h.link : headers[side.sample].type == 1 && o.root == z.root && o.tune == z.tune && abs(pan) >= 400 && abs(side.pan) >= 400 && (pan < 0) != (side.pan < 0)
                }) {
                    let n = sides[k].zone, isRight = linked ? h.type == 2 : pan > 0
                    var other = ms.zones[n].channels[0]
                    let long = max(other.count, x.count)
                    other += [Float](repeating: 0, count: long - other.count); x += [Float](repeating: 0, count: long - x.count)
                    ms.zones[n].channels = isRight ? [other, x] : [x, other]
                    if ms.zones[n].name.hasSuffix("_L") || ms.zones[n].name.hasSuffix("_R") { ms.zones[n].name.removeLast(2) }
                } else {
                    ms.zones.append(z)
                    sides.append((sid, ms.zones.count - 1, pan))
                }
            }
            if !ms.zones.isEmpty { out.append(ms) }
        }
        guard !out.isEmpty else { throw FormatError("The SoundFont contains no usable instruments.") }
        return out
    }
}
