import Foundation

/// The sample banks inside a Korg .SET folder: PCM/RAM01.PCM and so on.
///
/// The wrapper is the one style banks use. The place of the sample fields was learned from korg-set-builder (MIT, see
/// THIRD-PARTY.md) for the Pa600, and worked out from a real bank for the Pa5X, which stores the audio little-endian.
/// A bank holds only recordings. Which keys they belong to is in the set's MULTISMP/RAM.KMP.
public enum KorgPCM {
    public struct Bank: Sendable {
        public var zones: [Zone] = []
        /// Names of samples in Korg's 8-bit compression. Decoding them needs numbers that are not in this file.
        public var compressed: [String] = []
        public var damaged: [String] = []
        /// Names of samples whose rate had one wrong bit and was mended.
        public var mendedRates: [String] = []
    }

    public static func read(_ data: Data) throws -> Bank {
        let samples = try KorgSet.container(data).filter { $0.kind == 6 }
        guard !samples.isEmpty else { throw FormatError("This Korg file contains no samples.") }
        var bank = Bank(), room = Korg.maxDecodedBytes
        for (i, s) in samples.enumerated() {
            let name = s.name.isEmpty ? "Sample \(i + 1)" : s.name
            do {
                guard let z = try zone(s, name, &room) else { bank.compressed.append(name); continue }
                bank.zones.append(z.zone)
                if z.mended { bank.mendedRates.append(name) }
            } catch { bank.damaged.append(name) }
        }
        return bank
    }

    /// Nil for a compressed sample.
    private static func zone(_ s: KorgSet.Resource, _ name: String, _ room: inout Int) throws -> (zone: Zone, mended: Bool)? {
        let damaged = FormatError("The sample is damaged.")
        let head: [UInt8], audio: [UInt8], little: Bool
        switch s.tag {
        case 0x1202_0010:
            let parts = try KorgSet.chunks(s.body)
            guard parts.count == 2, parts[0].tag == 8, parts[1].tag == 0x0100_0008 else { throw damaged }
            (head, audio, little) = (parts[0].body, parts[1].body, true)
        case 0x1200_0018:
            guard s.body.count >= 66 else { throw damaged }
            (head, audio, little) = (Array(s.body[..<66]), Array(s.body[66...]), false)
        default: throw damaged
        }
        guard head.count >= 66 else { throw damaged }
        func be32(_ at: Int) -> Int { head[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        if head[9] & 0x80 != 0 { return nil }
        let frames = be32(14), lanes = Int(head[8])
        guard head[9] == 16, lanes == 1 || lanes == 2 && little, frames > 0, audio.count == frames * lanes * 2 else { throw damaged }
        room -= frames * lanes * 4
        guard room >= 0 else { throw FormatError("The bank is too large.") }
        let stored = be32(10), rate = repairedRate(stored)
        var z = Zone(name: name, sampleRate: try Zone.checkedRate(Double(rate), name), channels: audio.withUnsafeBytes { p in
            (0..<lanes).map { BankCodec.pcm16(p, little: little, lane: $0, of: lanes) }
        })
        z.loop = LoopEnd.best(start: be32(50), storedEnd: be32(54), channels: z.channels)
        return (z, rate != stored)
    }

    private static let standardRates = [8000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
    /// Some banks hold a rate with one wrong bit. A rate that is one bit away from exactly one standard rate is that rate.
    /// Close ones are left alone: 44,032 and 47,872 Hz are common, only a few cents off, and may be meant.
    static func repairedRate(_ rate: Int) -> Int {
        guard !standardRates.contains(rate) else { return rate }
        let near = standardRates.filter { ($0 ^ rate).nonzeroBitCount == 1 }
        return near.count == 1 && abs(near[0] - rate) > near[0] / 20 ? near[0] : rate
    }

    /// Joins the two sides of a stereo recording, which a set stores as “name L” and “name R”.
    public static func joinStereo(_ zones: [Zone]) -> [Zone] {
        // Only the loop's start: which frame its end means was judged for each side alone, and is settled below for both.
        func key(_ z: Zone) -> String { "\(z.name.dropLast())|\(z.frames)|\(z.sampleRate)|\(z.loop.map { "\($0.start)" } ?? "")" }
        func side(_ z: Zone) -> Character? { z.isStereo || z.name.count < 2 ? nil : z.name.last.flatMap { "LR".contains($0) ? $0 : nil } }
        var right: [String: [Int]] = [:], used = Set<Int>(), joined: [Int: Int] = [:]
        for (i, z) in zones.enumerated() where side(z) == "R" { right[key(z), default: []].append(i) }
        for (i, z) in zones.enumerated() where side(z) == "L" {
            guard let k = right[key(z)]?.firstIndex(where: { abs((zones[$0].loop?.end ?? 0) - (z.loop?.end ?? 0)) < 4 }) else { continue }
            let r = right[key(z)]!.remove(at: k)
            joined[i] = r; used.insert(r)
        }
        return zones.indices.filter { !used.contains($0) }.map { i in
            guard let r = joined[i] else { return zones[i] }
            var z = zones[i]
            z.channels.append(zones[r].channels[0])
            if let a = z.loop, let b = zones[r].loop, a.end != b.end { z.loop = LoopEnd.best(start: a.start, ends: [a.end, b.end], channels: z.channels) }
            z.name = String(z.name.dropLast()).trimmingCharacters(in: .whitespaces)
            return z
        }
    }
}
