import Foundation

/// Everything open in the app. Saved as a folder that Finder shows as one file:
/// project.json holds the maps and the style, Audio/<sample id>.f32 the untouched 32-bit samples.
public struct Project: Equatable, Sendable, Codable {
    public static let fileExtension = "abench"
    public var version = 1
    public var banks: [Multisample]
    public var style: Style
    public var model: KeyboardModel

    public init(banks: [Multisample], style: Style, model: KeyboardModel) { self.banks = banks; self.style = style; self.model = model }

    private struct AudioInfo: Codable { var channels: Int; var frames: Int }
    private struct Stored: Codable { var project: Project; var audio: [String: AudioInfo] }

    public func save(to url: URL) throws {
        let fm = FileManager.default
        var stored = Stored(project: self, audio: [:])
        // Build beside the target and swap at the end, so a failed save never harms the old project.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: work) }
        let draft = work.appendingPathComponent(url.lastPathComponent), audio = draft.appendingPathComponent("Audio")
        try fm.createDirectory(at: audio, withIntermediateDirectories: true)
        var seen = Set<UUID>()
        for b in stored.project.banks.indices {
            for i in stored.project.banks[b].zones.indices {
                // Copies of a multisample can share ids; each stored sample needs its own.
                if !seen.insert(stored.project.banks[b].zones[i].id).inserted {
                    stored.project.banks[b].zones[i].id = UUID(); seen.insert(stored.project.banks[b].zones[i].id)
                }
                let z = stored.project.banks[b].zones[i]
                stored.audio[z.id.uuidString] = AudioInfo(channels: z.channels.count, frames: z.frames)
                var d = Data(capacity: z.frames * z.channels.count * 4)
                for c in z.channels { c.map { $0.bitPattern.littleEndian }.withUnsafeBytes { d.append(contentsOf: $0) } }
                try d.write(to: audio.appendingPathComponent(z.id.uuidString + ".f32"))
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        try enc.encode(stored).write(to: draft.appendingPathComponent("project.json"))
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: draft) } else { try fm.moveItem(at: draft, to: url) }
    }

    /// Damaged or missing audio is reported and skipped, so the rest of the project still opens.
    public static func open(_ url: URL) throws -> (project: Project, warnings: [String]) {
        let json: Data
        do { json = try Data(contentsOf: url.appendingPathComponent("project.json")) } catch {
            throw FormatError("“\(url.lastPathComponent)” is not an Arranger Bench project.")
        }
        struct Peek: Decodable { struct P: Decodable { var version: Int }; var project: P }
        if let v = try? JSONDecoder().decode(Peek.self, from: json).project.version, v > 1 {
            throw FormatError("This project was made by a newer version of Arranger Bench.")
        }
        var stored: Stored
        do { stored = try JSONDecoder().decode(Stored.self, from: json) } catch { throw FormatError("The project file is damaged.") }
        var warnings: [String] = []
        for b in stored.project.banks.indices {
            stored.project.banks[b].zones = stored.project.banks[b].zones.compactMap { z in
                guard let info = stored.audio[z.id.uuidString], (1...2).contains(info.channels), info.frames > 0, info.frames < 1 << 31,
                      let d = try? Data(contentsOf: url.appendingPathComponent("Audio/\(z.id.uuidString).f32")),
                      d.count == info.channels * info.frames * 4 else {
                    warnings.append("The audio of “\(z.name)” is missing or damaged."); return nil
                }
                var z = z
                let all = d.withUnsafeBytes { p in (0..<info.channels * info.frames).map { i -> Float in
                    let v = Float(bitPattern: UInt32(littleEndian: p.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
                    return v.isFinite ? v : 0
                } }
                z.channels = (0..<info.channels).map { Array(all[$0 * info.frames..<($0 + 1) * info.frames]) }
                z.sanitize()
                return z
            }
        }
        if stored.project.banks.isEmpty { stored.project.banks = [Multisample(name: "New Multisample")] }
        stored.project.style.sanitize()
        return (stored.project, warnings)
    }
}

extension Zone {
    /// Forces every field into range, for data that came from a hand-edited or damaged file.
    mutating func sanitize() {
        sampleRate = clamp(sampleRate, 1000, 768_000)
        root = clamp(root, 0, 127); tune = clamp(tune, -99, 99); korgLevel = clamp(korgLevel, -99, 99)
        low = clamp(low, 0, 127); high = clamp(high, low, 127)
        velLow = clamp(velLow, 1, 127); velHigh = clamp(velHigh, velLow, 127)
        if validLoop == nil { loop = nil }
        if detected?.isUsable == false { detected = nil }
    }
}

extension Style {
    mutating func sanitize() {
        ppq = clamp(ppq, 24, 32_767); bpm = bpm.isFinite ? clamp(bpm, 30, 300) : 120
        parts = parts.filter { id, cv in
            (1...id.element.count).contains(id.number) && (1...id.element.chordVariations).contains(id.cv) && cv.tracks.count == StyleTrack.allCases.count
        }
        for id in parts.keys {
            parts[id]!.bars = clamp(parts[id]!.bars, 1, 999)
            parts[id]!.beats = clamp(parts[id]!.beats, 1, 32)
            if ![1, 2, 4, 8, 16, 32].contains(parts[id]!.beatUnit) { parts[id]!.beatUnit = 4 }
            for t in 0..<StyleTrack.allCases.count {
                parts[id]!.tracks[t].notes = parts[id]!.tracks[t].notes.filter { $0.tick >= 0 && $0.length > 0 && (0...127).contains($0.key) && (1...127).contains($0.velocity) }
                parts[id]!.tracks[t].controls.removeAll { $0.tick < 0 }
                for k in [\TrackData.bankMSB, \.bankLSB, \.program, \.expression, \.volume] {
                    parts[id]!.tracks[t][keyPath: k] = parts[id]!.tracks[t][keyPath: k].map { clamp($0, 0, 127) }
                }
                if let c = parts[id]!.tracks[t].source { parts[id]!.tracks[t].source = SourceChord(root: (c.root % 12 + 12) % 12, type: c.type) }
            }
        }
    }
}
