import Foundation

/// A sound of the person's own that a style track plays: a multisample or drum kit made in this app, found by its id.
/// Korg files and MIDI files know nothing of it. There the bank and program numbers beside it count.
public struct OwnSound: Codable, Hashable, Sendable {
    public var id: UUID, name: String
    /// A drum kit has another sound on every key, so its notes must not follow the chords.
    public var isKit: Bool
    public init(id: UUID, name: String, isKit: Bool) { self.id = id; self.name = name; self.isKit = isKit }
}

public extension Multisample {
    /// Every sample has one key of its own, and they are not simply the notes of an instrument that was sampled on every key.
    var isKit: Bool {
        guard !zones.isEmpty, zones.allSatisfy({ $0.low >= $0.high }) else { return false }
        let notes = zones.count { z in SampleNames.hasNote(z.name) || z.detected.map { !$0.isUncertain && $0.note == z.root } == true }
        return notes * 2 <= zones.count || Self.isNamedAsKit(zones)
    }
    /// How a style names it. Nil until it has an id.
    var own: OwnSound? { soundID.map { OwnSound(id: $0, name: name, isKit: isKit) } }
    /// The keys that make a sound.
    var soundingKeys: Set<Int> { zones.reduce(into: []) { $0.formUnion($1.low...max($1.low, $1.high)) } }
}

public extension TrackData {
    /// Everything that says which sound plays, so that no part of it stays behind.
    mutating func takeSound(from d: TrackData) { (bankMSB, bankLSB, program, own) = (d.bankMSB, d.bankLSB, d.program, d.own) }
    func hasSound(of d: TrackData) -> Bool { own?.id == d.own?.id && (own != nil || (bankMSB, bankLSB, program) == (d.bankMSB, d.bankLSB, d.program)) }
}

public extension Style {
    var ownIDs: Set<UUID> { parts.values.reduce(into: []) { s, cv in for t in cv.tracks { if let o = t.own { s.insert(o.id) } } } }
    /// Gives a sound that the style uses another id, or its present name.
    mutating func rename(own id: UUID, to new: OwnSound) {
        for p in parts.keys { for t in parts[p]!.tracks.indices where parts[p]!.tracks[t].own?.id == id { parts[p]!.tracks[t].own = new } }
    }
    /// Gives a track a sound: here, in every section where the track has no notes yet, and wherever it had the same sound as here.
    /// Returns the sections that keep a different one, and those where strumming commands can't be played by a drum kit.
    mutating func give(_ sound: OwnSound, to t: StyleTrack, at part: PartID, everywhere: Bool = false) -> (kept: [PartID], guitar: [PartID]) {
        let here = parts[part]?.tracks[t.rawValue], ids = parts.keys.sorted()
        var kept: [PartID] = [], guitar: [PartID] = []
        for p in ids {
            let d = parts[p]!.tracks[t.rawValue]
            if d.isGuitar, sound.isKit { if !d.notes.isEmpty || p == part { guitar.append(p) }; continue }
            guard everywhere || p == part || d.notes.isEmpty || here.map(d.hasSound) == true else { if d.own?.id != sound.id { kept.append(p) }; continue }
            parts[p]!.tracks[t.rawValue].own = sound
        }
        return (kept, guitar)
    }
    /// What an exported file does not hold, in one sentence each. Nil parts mean all that are exported.
    func ownSoundNotes(_ ids: [PartID]? = nil) -> [String] {
        var seen: [String] = []
        for t in StyleTrack.allCases {
            for p in ids ?? exportedParts {
                guard let d = parts[p]?.tracks[t.rawValue], !d.notes.isEmpty, let o = d.own else { continue }
                let s = "\(t.title) (“\(o.name)”, \(d.program.map { "number \(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\($0)" } ?? "no number yet"))"
                if !seen.contains(s) { seen.append(s) }
            }
        }
        return seen.isEmpty ? [] : ["Your own sounds are not in this file: \(seen.joined(separator: ", ")). The keyboard plays the sound that has this number there. Put your sounds on the keyboard first, then type their numbers for these tracks under Bank and Program Numbers."]
    }
}

/// The sounds that stay in the app from one start to the next. Each is a small project of its own in one folder, so it is as safe as
/// a project: written whole or not at all, and never over what another copy of the app has changed meanwhile.
public final class SoundShelf: @unchecked Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public var id: UUID, name: String, samples: Int, seconds: Double, bytes: Int, date: Date, isKit: Bool
        /// Changes with every edit of the sound.
        public var version: UUID?
        var mark: UUID
    }
    public struct Gone: LocalizedError { public var errorDescription: String? { "The sound was deleted from My Sounds." } }

    public let folder: URL
    private let queue = DispatchQueue(label: "bench.sound-shelf", qos: .utility)
    public init(folder: URL) { self.folder = folder }
    private func url(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).\(Project.fileExtension)") }

    /// Reads names and lengths only, no audio. What cannot be read is left out and counted.
    public func list() -> (entries: [Entry], unread: Int) {
        queue.sync {
            let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == Project.fileExtension }
            let found = Project.sideBySide(all.count) { i in UUID(uuidString: all[i].deletingPathExtension().lastPathComponent).flatMap(self.entry) }
            return (found.compactMap { $0 }.sorted { ($0.name.lowercased(), $0.date) < ($1.name.lowercased(), $1.date) }, found.count { $0 == nil })
        }
    }
    private func entry(_ id: UUID) -> Entry? {
        guard let o = try? Project.outline(url(id)), let m = o.project.banks.first, !m.zones.isEmpty else { return nil }
        return Entry(id: id, name: m.name, samples: m.zones.count, seconds: o.seconds, bytes: o.bytes, date: o.date, isKit: m.isKit, version: m.soundVersion, mark: o.mark)
    }
    /// The sound with its audio. A damaged one gets a new id, so that it never takes the place of what is left of the original.
    public func read(_ id: UUID) throws -> (sound: Multisample, warnings: [String], entry: Entry?) {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: url(id).path) else { throw Gone() }
            // Before the audio: if it changes in between, a later write is refused and nothing is lost.
            let e = entry(id)
            let r = try Project.open(url(id))
            guard var m = r.project.banks.first, !m.zones.isEmpty else { throw FormatError(r.warnings.first ?? "The sound has no samples.") }
            m.soundID = r.warnings.isEmpty ? id : UUID()
            return (m, r.warnings, r.warnings.isEmpty ? e : nil)
        }
    }
    /// `over` is the entry this replaces, or nil for a new sound. Throws `Gone` if it was deleted, and `Project.ChangedOnDisk` if another copy of the app changed it.
    public func write(_ m: Multisample, over old: Entry?) throws -> Entry {
        try queue.sync {
            guard let id = m.soundID, !m.zones.isEmpty else { throw FormatError("The sound has no samples.") }
            let to = url(id), fm = FileManager.default
            if old != nil, !fm.fileExists(atPath: to.path) { throw Gone() }
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // A full disk must never cost the project or its safety copy their room.
            let need = m.sampleBytes * 2, free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
            if let free, free > 0, free < Int64(need) + 500_000_000 { throw FormatError("The disk is almost full.") }
            var s = Style.template(); s.parts = [:]
            try Project(banks: [m], style: s, model: .pa5x).save(to: to, expecting: old.map { .known($0.mark) } ?? .unmarked)
            guard let e = entry(id) else { throw FormatError("The sound could not be read back.") }
            return e
        }
    }
    /// Goes to the Trash, so it can be brought back.
    public func remove(_ id: UUID) throws {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: url(id).path) else { return }
            try FileManager.default.trashItem(at: url(id), resultingItemURL: nil)
        }
    }
}
