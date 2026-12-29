import Foundation

/// Writes a TX16Wx 3 program (.txprog) with its WAV files. A Pa5X with system 1.3 or later imports it as a finished Sound:
/// each group becomes a multisample on an oscillator of its own, with key map, velocity range, level and tuning set.
///
/// Not proved on a keyboard. Korg's guide to TX16Wx says which settings are read; the element names are facts of the file
/// format. Unknown: whether the end of a loop counts as inside it. Here it does not, like the end of the wave itself.
public enum TXProgram {
    private static let folder = "Samples"

    public static func export(_ m: Multisample) throws -> Korg.Export {
        guard !m.zones.isEmpty else { throw FormatError("There are no samples to export.") }
        var out = Korg.Export(), used = Set<String>(), waves = "", groups = "", id = 0, short: [String] = [], count = 0
        let title = clean(m.name, 24), layers = m.layers()
        out.notes += Korg.oscillatorNote(m.name, layers: layers.count, sides: 1, for: .pa5x).map { [$0] } ?? []
        // Korg's guide wants velocity ranges to meet without a gap, and to overlap only on purpose.
        let faults = m.velocityFaults()
        out.notes += [faults.silent, faults.doubled].compactMap { $0 }
        func write(_ z: Zone) -> String {
            let base = clean(z.name, 40)
            var file = base, n = 2
            while !used.insert(file.lowercased()).inserted { file = "\(base) \(n)"; n += 1 }
            out.files.append(("\(title)/\(folder)/\(file).wav", AudioFiles.wav(z)))
            out.audioBytes += z.frames * z.channels.count * 2; count += 1
            return "\(folder)/\(file).wav"
        }
        out.names = [(m.name, [])]
        for (n, layer) in layers.enumerated() {
            let zones = try layer.indices.map { try Korg.prepare(m.zones[$0], &out.notes) }.sorted { ($0.high, $0.low) < ($1.high, $1.low) }
            short += zones.filter(\.hasShortLoop).map(\.name)
            let owner = try Korg.owners(zones, in: m.name, &out.notes)
            var regions = "", paths: [Int: String] = [:], ids: [[Int]: Int] = [:]
            func region(_ i: Int, _ z: Zone, _ low: Int, _ high: Int, original: Int) {
                // Whole semitones of tuning belong to the root. A region tunes by cents, like a Korg multisample.
                let root = clamp(original - z.tune / 100, 0, 127)
                // The root belongs to the wave, so a sample that needs another root is listed again and stored once.
                if ids[[i, root]] == nil {
                    // The region tunes the sample. The file must not ask for the same correction a second time.
                    var plain = z; plain.tune = 0; plain.root = root
                    let path = paths[i] ?? write(plain); paths[i] = path
                    let loop = z.validLoop.map { "<tx:loop tx:name=\"1\" tx:mode=\"Forward\" tx:start=\"\($0.start)\" tx:end=\"\($0.end)\"/>" }
                        ?? "<tx:loop tx:mode=\"None\" tx:start=\"0\" tx:end=\"0\"/>"
                    waves += "  <tx:wave tx:id=\"\(id)\" tx:path=\"\(escaped(path))\" tx:start=\"0\" tx:end=\"\(z.frames)\" tx:root=\"\(root)\">\(loop)</tx:wave>\n"
                    ids[[i, root]] = id; id += 1
                }
                regions += """
                    <tx:region tx:wave="\(ids[[i, root]]!)" tx:attenuation="\(decibels(z.korgLevel))" tx:pan="0" tx:loop="0">
                      <tx:bounds tx:low-key="\(low)" tx:high-key="\(high)" tx:low-vel="\(layer.range.lowerBound)" tx:high-vel="\(layer.range.upperBound)"/>
                      <tx:sound-offsets tx:coarse="0" tx:fine="\(z.tune % 100)"/>
                    </tx:region>

                """
            }
            var from = 0, gaps: [String] = []
            for k in 0...127 where k == 127 || owner[k] != owner[k + 1] {
                if let i = owner[k] {
                    // The format has no fixed pitch, but a key whose root is itself plays the recording as it is.
                    if zones[i].fixedPitch { for key in from...k { region(i, zones[i], key, key, original: key) } } else { region(i, zones[i], from, k, original: zones[i].root) }
                } else {
                    // Korg asks for a region on every key. A silent one keeps these keys as quiet as they were.
                    region(-1, Zone(name: "Silence", sampleRate: 44_100, channels: [[Float](repeating: 0, count: 64)]), from, k, original: 60)
                    gaps.append(from == k ? noteName(k) : "\(noteName(from))–\(noteName(k))")
                }
                from = k + 1
            }
            let velocity = "velocity \(layer.range.lowerBound)–\(layer.range.upperBound)"
            if !gaps.isEmpty {
                out.info.append("Keys without a sample were filled with silence, because the Pa5X needs every key covered: \(gaps.joined(separator: ", "))\(layers.count > 1 ? " (\(velocity))" : "").")
            }
            let mark = layers.count > 1 ? " v\(n + 1)" : "", name = clean(m.name, 24 - mark.count) + mark
            out.names[0].listed.append(name)
            groups += "  <tx:group tx:name=\"\(escaped(name))\" tx:playmode=\"Normal\" tx:output=\"--\">\n\(regions)  </tx:group>\n"
            out.items.append(("\(title)/\(title).txprog", "multisample “\(name)”, \(velocity)"))
        }
        out.notes += Korg.limitNotes(samples: count, bytes: out.audioBytes, shortLoops: short, for: .pa5x)
        var seen = Set<String>()
        out.notes = out.notes.filter { seen.insert($0).inserted }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <tx:program xmlns:tx="http://www.tx16wx.com/3.0/program" tx:name="\(escaped(title))" tx:created-by="30601" tx:quality="Default">
        \(waves)  <tx:bounds tx:low-key="0" tx:high-key="127" tx:low-vel="0" tx:high-vel="127"/>
        \(groups)</tx:program>

        """
        out.files.insert(("\(title)/\(title).txprog", Data(xml.utf8)), at: 0)
        return out
    }

    /// Korg's level offset as a gain. Korg's KRONOS manual says +99 doubles the volume; the straight line below that is inferred.
    static func decibels(_ level: Int) -> String {
        let gain = 1 + Double(clamp(level, -99, 99)) / 99
        return String(format: "%.2f dB", locale: Locale(identifier: "en_US_POSIX"), max(-96, 20 * log10(max(gain, 1e-9))))
    }
    /// Plain letters only. A slash would make a folder, and the other marks are not allowed on the FAT32 stick.
    static func clean(_ s: String, _ most: Int) -> String {
        let edge = CharacterSet(charactersIn: " .")
        let ok = String(asciiFold(s).map { "/\\:*?\"<>|".contains($0) ? "-" : $0 }).trimmingCharacters(in: edge)
        let cut = String(ok.prefix(most)).trimmingCharacters(in: edge)
        return cut.isEmpty ? "Untitled" : cut
    }
    private static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
