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
    }

    public static func read(_ data: Data) throws -> Bank {
        let samples = try KorgSet.container(data).filter { $0.kind == 6 }
        guard !samples.isEmpty else { throw FormatError("This Korg file contains no samples.") }
        var bank = Bank(), room = Korg.maxDecodedBytes
        for (i, s) in samples.enumerated() {
            let name = s.name.isEmpty ? "Sample \(i + 1)" : s.name
            do {
                guard let z = try zone(s, name, &room) else { bank.compressed.append(name); continue }
                bank.zones.append(z)
            } catch { bank.damaged.append(name) }
        }
        return bank
    }

    /// Nil for a compressed sample.
    private static func zone(_ s: KorgSet.Resource, _ name: String, _ room: inout Int) throws -> Zone? {
        let damaged = FormatError("The sample is damaged.")
        var head: [UInt8], audio: [UInt8], little = false
        switch s.tag {
        case 0x1202_0010:
            let parts = try KorgSet.chunks(s.body)
            guard parts.count == 2, parts[0].tag == 8, parts[1].tag == 0x0100_0008 else { throw damaged }
            (head, audio, little) = (parts[0].body, parts[1].body, true)
        case 0x1200_0018:
            guard s.body.count >= 66 else { throw damaged }
            (head, audio) = (Array(s.body[..<66]), Array(s.body[66...]))
        default: throw damaged
        }
        guard head.count >= 66 else { throw damaged }
        func be32(_ at: Int) -> Int { head[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        if head[9] & 0x80 != 0 { return nil }
        let frames = be32(14), lanes = Int(head[8])
        guard head[9] == 16, lanes == 1, frames > 0, audio.count == frames * 2 else { throw damaged }
        room -= frames * 4
        guard room >= 0 else { throw FormatError("The bank is too large.") }
        var z = Zone(name: name, sampleRate: try Zone.checkedRate(Double(be32(10)), name), channels: [(0..<frames).map { i in
            let a = UInt16(audio[2 * i]), b = UInt16(audio[2 * i + 1])
            return Float(Int16(bitPattern: little ? b << 8 | a : a << 8 | b)) / 32768
        }])
        // Without a loop, the start is 0. The end names the last frame, except where it equals the length.
        let start = be32(50), end = be32(54)
        if start > 0 { z.setStoredLoop(SampleLoop(start: start, end: end < frames ? end + 1 : end)) }
        return z
    }

    /// Joins the two sides of a stereo recording, which a set stores as “name L” and “name R”.
    public static func joinStereo(_ zones: [Zone]) -> [Zone] {
        func key(_ z: Zone) -> String { "\(z.name.dropLast())|\(z.frames)|\(z.sampleRate)|\(z.loop.map { "\($0.start)-\($0.end)" } ?? "")" }
        func side(_ z: Zone) -> Character? { z.isStereo || z.name.count < 2 ? nil : z.name.last.flatMap { "LR".contains($0) ? $0 : nil } }
        var right: [String: [Int]] = [:], used = Set<Int>(), joined: [Int: Int] = [:]
        for (i, z) in zones.enumerated() where side(z) == "R" { right[key(z), default: []].append(i) }
        for (i, z) in zones.enumerated() where side(z) == "L" {
            guard let r = right[key(z)]?.first else { continue }
            right[key(z)]!.removeFirst(); joined[i] = r; used.insert(r)
        }
        return zones.indices.filter { !used.contains($0) }.map { i in
            guard let r = joined[i] else { return zones[i] }
            var z = zones[i]
            z.channels.append(zones[r].channels[0])
            z.name = String(z.name.dropLast()).trimmingCharacters(in: .whitespaces)
            return z
        }
    }
}
