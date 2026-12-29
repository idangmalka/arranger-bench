import AppKit
import BenchCore
import UniformTypeIdentifiers

/// The person's own sounds: kept in My Sounds from one start to the next, and played by the tracks of a style.
///
/// A style never depends on My Sounds. The sounds it uses are among the multisamples in Samples or in `AppModel.sounds`, both are part
/// of undo and are saved with the project. My Sounds holds copies, so changing or deleting one there changes no style.
struct OwnSounds {
    /// What My Sounds holds, by name.
    var entries: [SoundShelf.Entry] = []
    /// Sounds still to be written, as they are now.
    var pending: [UUID: Multisample] = [:]
    /// Every version this copy of the app has made or read. An entry with another one was changed elsewhere.
    var versions: [UUID: Set<UUID>] = [:]
    /// Made in the edit that is running, with an id already.
    var fresh = Set<UUID>()
    /// Deleted by the person while the app runs, so nothing that was still being written brings them back.
    var deleted = Set<UUID>()
    var writing = false, timer: Timer?
    /// The versions that are being written, and those that could not be. The latter wait for the next edit or the end of the app.
    var batch: [UUID: UUID?] = [:], failed: [UUID: UUID?] = [:]
    /// Written since the list was last asked for.
    var recent = Set<UUID>()
    /// The list has been read, and whether sounds of a restored safety copy wait for that.
    var isListed = false, rescues = false
    /// Sounds ready to play. An old one goes on playing until the new one is there.
    var made: [Key: (version: UUID?, sound: SetSounds.Instrument)] = [:]
    var making: [Key: (version: UUID?, first: Set<Int>, task: Task<Void, Never>)] = [:]
    /// The keys a sound was last made for. What is missing then does not fit.
    var tried: [Key: Set<Int>] = [:]
    /// The versions that can't be played at all, or not on every key, and were spoken of.
    var unfit: [Key: UUID?] = [:], cut: [UUID: UUID?] = [:]
    struct Key: Hashable { var id: UUID, rings: Bool }
}

extension AppModel {
    // MARK: Which sound is which

    /// A sound that the style uses, open in Samples or not.
    func sound(_ id: UUID) -> Multisample? { banks.first { $0.soundID == id && !$0.zones.isEmpty } ?? sounds[id] }
    /// Those that are not open in Samples, for the project file.
    var spareSounds: [Multisample] { let ids = style.ownIDs; return sounds.filter { ids.contains($0.key) }.sorted { $0.key.uuidString < $1.key.uuidString }.map(\.value) }

    /// Gives new multisamples their ids and changed ones a new version. Returns what My Sounds is to hold.
    /// Runs inside the edit, so undo never parts a sound from the tracks that play it.
    func identify(_ b: inout [Multisample], after old: [Multisample], _ style: inout Style) -> [Multisample] {
        var before: [UUID: Multisample] = [:], seen = Set<UUID>(), keep: [Multisample] = []
        for m in old { if let id = m.soundID { before[id] = m } }
        for i in b.indices {
            if b[i].zones.isEmpty { b[i].soundID = nil; b[i].soundVersion = nil; continue }
            if let id = b[i].soundID, seen.contains(id) { b[i].soundID = nil }
            guard let id = b[i].soundID else {
                // An older project has multisamples without an id. Changing one is no reason to put it into My Sounds.
                let wasThere = old.contains { o in o.soundID == nil && !o.zones.isEmpty && o.zones.contains { z in b[i].zones.contains { $0.id == z.id } } }
                b[i].soundID = UUID(); b[i].soundVersion = UUID(); seen.insert(b[i].soundID!)
                if !wasThere { keep.append(b[i]) }
                continue
            }
            seen.insert(id)
            if own.fresh.remove(id) != nil { keep.append(b[i]); continue }
            guard let was = before[id], was != b[i] else { continue }
            let isKnown = own.pending[id] != nil || own.entries.contains { $0.id == id }
            let latest = own.pending[id]?.soundVersion ?? own.entries.first { $0.id == id }?.version, mine = own.versions[id] ?? []
            // To have read the newest is not enough: the one that changes must come from the same line.
            let isMine = latest.map { v in v == was.soundVersion || mine.contains(v) && was.soundVersion.map(mine.contains) == true } ?? true
            b[i].soundVersion = UUID()
            if !isMine {
                // My Sounds has moved on, in another project or another copy of the app. This one becomes a sound of its own.
                b[i].soundID = UUID(); seen.insert(b[i].soundID!)
                style.rename(own: id, to: b[i].own!)
                keep.append(b[i])
            } else {
                if isKnown { keep.append(b[i]); if let v = was.soundVersion { own.versions[id, default: []].insert(v) } }
                if was.name != b[i].name || was.isKit != b[i].isKit { style.rename(own: id, to: b[i].own!) }
            }
        }
        for m in keep { own.versions[m.soundID!, default: []].insert(m.soundVersion!) }
        return keep
    }
    /// Keeps the audio of what the style plays when it leaves Samples, and lets go of what nothing uses.
    func settleSounds(before old: [Multisample]) {
        let open = Set(banks.compactMap { $0.zones.isEmpty ? nil : $0.soundID }), used = style.ownIDs
        var now = sounds.filter { used.contains($0.key) && !open.contains($0.key) }
        for m in old { if let id = m.soundID, !m.zones.isEmpty, used.contains(id), !open.contains(id), now[id] == nil { now[id] = m } }
        if now != sounds { sounds = now }
    }

    // MARK: My Sounds

    func loadShelf() {
        guard let shelf else { return }
        own.recent = []
        Task {
            let r = await Task.detached(priority: .utility) { shelf.list() }.value
            // A sound written meanwhile is newer than the list, and one deleted meanwhile is gone.
            let mine = own.entries.filter { own.recent.contains($0.id) }
            own.entries = (r.entries.filter { e in !own.recent.contains(e.id) && !own.deleted.contains(e.id) } + mine).sorted { $0.name.lowercased() < $1.name.lowercased() }
            own.isListed = true
            if own.rescues { rescueSounds() }
            if r.unread > 0 { announce("\(r.unread) of My Sounds can't be read", ["Damaged, or made by a newer version of the app. \(r.unread == 1 ? "It stays" : "They stay") in the folder."], reveal: shelf.folder, warning: true) }
        }
    }
    /// After a crash the safety copy may hold sounds that never reached My Sounds.
    func rescueSounds() {
        own.rescues = !own.isListed
        guard own.isListed else { return }
        let lost = banks.filter { m in m.soundVersion != nil && !m.zones.isEmpty && !own.entries.contains { $0.id == m.soundID } }
        for m in lost { own.versions[m.soundID!, default: []].insert(m.soundVersion!) }
        shelve(lost)
    }
    /// Undo and redo bring back an older state of a sound, and My Sounds follows.
    func shelveRestored() {
        shelve(banks.filter { m in
            guard let id = m.soundID, !m.zones.isEmpty else { return false }
            guard let latest = own.pending[id]?.soundVersion ?? own.entries.first(where: { $0.id == id })?.version, let now = m.soundVersion, let mine = own.versions[id] else { return false }
            return latest != now && mine.contains(latest) && mine.contains(now)
        })
    }
    /// Writes them a moment after the last change.
    func shelve(_ list: [Multisample]) {
        guard !list.isEmpty, shelf != nil else { return }
        for m in list { if let id = m.soundID { own.pending[id] = m } }
        guard copyDelay != nil else { return }
        own.timer?.invalidate()
        own.timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.writeShelf() } }
    }
    func writeShelf() {
        guard let shelf, !own.writing, !own.pending.isEmpty else { return }
        let list = own.pending, old = Dictionary(own.entries.map { ($0.id, $0) }) { a, _ in a }
        own.writing = true; own.batch = list.mapValues(\.soundVersion)
        Task {
            let done = await Task.detached(priority: .utility) { list.map { id, m in (m, Result { try shelf.write(m, over: old[id]) }) } }.value
            own.writing = false
            for (m, r) in done { wrote(m, r) }
            // A sound that changed meanwhile is written again.
            shelve(own.pending.filter { own.failed[$0.key] != $0.value.soundVersion }.map(\.value))
        }
    }
    private func wrote(_ m: Multisample, _ r: Result<SoundShelf.Entry, Error>) {
        let id = m.soundID!
        switch r {
        case .success(let e):
            own.failed[id] = nil
            if own.pending[id]?.soundVersion == m.soundVersion { own.pending[id] = nil }
            guard !own.deleted.contains(id) else { return }
            own.recent.insert(id)
            own.entries = (own.entries.filter { $0.id != id } + [e]).sorted { $0.name.lowercased() < $1.name.lowercased() }
        case .failure(is SoundShelf.Gone):
            own.entries.removeAll { $0.id == id }; own.pending[id] = nil
        case .failure(is Project.ChangedOnDisk):
            // Another copy of the app has changed it. That one stays, and this one goes on as a sound of its own.
            var mine = own.pending[id] ?? m
            let new = UUID(), line = own.versions[id] ?? [], isHere = mine.soundVersion.map(line.contains) == true
            mine.soundID = new
            own.pending[id] = nil; own.failed[id] = nil; own.versions[id] = nil; own.entries.removeAll { $0.id == id }
            own.versions[new] = line.union(mine.soundVersion.map { [$0] } ?? [])
            // Another project may be open by now, whose sound was never part of this.
            if isHere { renameSound(id, to: new) }
            loadShelf(); shelve([mine])
            announce("“\(mine.name)” was also changed by another copy of the app", ["Both versions are kept in My Sounds." + (isHere ? " This project goes on with yours." : "")], warning: true)
        case .failure(let e):
            // It is tried again with the next edit and when the app ends, and spoken of once.
            defer { own.failed[id] = m.soundVersion }
            guard own.failed[id] == nil else { return }
            announce("“\(m.name)” is not in My Sounds yet", ["\(e.localizedDescription) It is still open here. Save the project to keep it."], warning: true)
        }
    }
    /// Before the app ends. Waits until everything is on the disk.
    func finishShelf() {
        own.timer?.invalidate()
        guard let shelf else { return }
        let old = Dictionary(own.entries.map { ($0.id, $0) }) { a, _ in a }
        // What is being written right now ends first, because the shelf does one thing at a time. Its entry is read again then.
        let fresh = own.writing ? Dictionary(shelf.list().entries.map { ($0.id, $0) }) { a, _ in a } : old
        for (id, m) in own.pending where fresh[id]?.version != m.soundVersion {
            // Only what this copy of the app has just written may be replaced. For anything else the old mark no longer fits, and it stays.
            let isOurs = fresh[id].map { f in own.batch[id].map { $0 == f.version } ?? false } ?? false
            do { _ = try shelf.write(m, over: isOurs ? fresh[id] : old[id]) } catch is Project.ChangedOnDisk {
                // Either the write that was running came first, or another copy of the app did. Then both are kept.
                let there = shelf.list().entries.first { $0.id == id }
                if let there, own.writing, own.batch[id].map({ $0 == there.version }) == true, (try? shelf.write(m, over: there)) != nil { continue }
                var mine = m
                mine.soundID = UUID(); mine.soundVersion = UUID()
                _ = try? shelf.write(mine, over: nil)
            } catch {}
        }
        own.pending = [:]
    }
    /// For one that came with an older project, or that was deleted from My Sounds.
    func keepInMySounds() {
        commitEdits()
        guard banks.indices.contains(bank), !current.zones.isEmpty else { return }
        if isKept { return }
        if current.soundID == nil { editBanks("Keep in My Sounds") { $0[bank].soundID = UUID(); $0[bank].soundVersion = UUID() } }
        own.versions[current.soundID!, default: []].insert(current.soundVersion!)
        own.deleted.remove(current.soundID!)
        shelve([current])
    }
    var isKept: Bool { current.soundID.map { id in own.pending[id] != nil && own.failed[id] == nil || own.entries.contains { $0.id == id } } ?? false }

    func forgetSound(_ e: SoundShelf.Entry) {
        guard let shelf, !busy else { return }
        let used = StyleTrack.allCases.filter { t in style.parts.values.contains { $0.tracks[t.rawValue].own?.id == e.id } }.map(\.title)
        let text = "It goes to the Trash. " + (used.isEmpty ? "Projects that use it keep their own copy." : "This style uses it for \(used.joined(separator: ", ")), and keeps its own copy.")
        guard whileAsking({ ask(.init(title: "Delete “\(e.name)” from My Sounds?", text: text, buttons: ["Move to Trash", "Cancel"], destructive: 0)) }) == 0 else { return }
        own.pending[e.id] = nil; own.deleted.insert(e.id)
        do { try shelf.remove(e.id); own.entries.removeAll { $0.id == e.id } } catch { own.deleted.remove(e.id); fail("“\(e.name)” can't be deleted", error) }
    }
    /// Reads a sound of My Sounds and hands it on. One that is open already is not read again.
    private func fetch(_ id: UUID, _ then: @escaping (Multisample) -> Void) {
        // One from an older project has no id yet, and is known by its first sample.
        if let m = banks.first(where: { !$0.zones.isEmpty && ($0.soundID ?? $0.zones[0].id) == id }) ?? own.pending[id] ?? (own.entries.contains { $0.id == id } ? nil : sounds[id]) {
            if own.pending[id] != nil, let v = m.soundVersion { own.versions[id, default: []].insert(v) }
            return then(m)
        }
        guard let shelf, !busy else { return }
        guard openBytes + (own.entries.first { $0.id == id }?.bytes ?? 0) * 2 <= openLimit else {
            return announce("Too much audio is open", ["With this sound, more than 3 GB would be open at once. Remove samples you no longer need first."], warning: true)
        }
        run("Opening the sound…") { _ in Result { try shelf.read(id) } } then: { [self] r in
            switch r {
            case .success(let x):
                if let v = x.sound.soundVersion, x.warnings.isEmpty, own.versions[id]?.contains(v) != true { own.versions[id] = [v] }
                if let e = x.entry { own.recent.insert(id); own.entries = (own.entries.filter { $0.id != id } + [e]).sorted { $0.name.lowercased() < $1.name.lowercased() } }
                if !x.warnings.isEmpty { announce("“\(x.sound.name)” is damaged", x.warnings, warning: true) }
                then(x.sound)
            case .failure(is SoundShelf.Gone): own.entries.removeAll { $0.id == id }; announce("The sound is no longer in My Sounds", warning: true)
            case .failure(let e): fail("The sound can't be opened", e)
            }
        }
    }
    /// The style may hold an older version under the same id. That one goes on as a sound of its own, so that nothing changes unasked.
    private func makeRoom(for m: Multisample, _ s: inout Style) {
        guard let id = m.soundID, var old = sounds[id], old.soundVersion != m.soundVersion else { return }
        old.soundID = UUID()
        s.rename(own: id, to: old.own!); sounds[old.soundID!] = old; sounds[id] = nil
    }
    /// Shows a sound in Samples, where it can be heard and changed.
    /// `ofStyle` when the style's own copy is meant, which may be older than the one in My Sounds.
    func openSound(_ id: UUID, ofStyle: Bool = false) {
        commitEdits()
        if let i = banks.firstIndex(where: { $0.soundID == id && !$0.zones.isEmpty }) { workspace = .samples; showMultisample(i); return }
        let show: (Multisample, Bool) -> Void = { [self] m, isNew in
            edit("Open Sound") { b, s in
                if isNew { makeRoom(for: m, &s) }
                b = b.filter { !$0.zones.isEmpty || $0.name != Multisample.unnamed } + [m]
            }
            workspace = .samples; showMultisample(banks.count - 1)
            selection = Set(current.zones.prefix(1).map(\.id))
        }
        if ofStyle, let m = sounds[id] { show(m, false) } else { fetch(id) { show($0, true) } }
    }

    // MARK: Sounds on tracks

    /// Everything a track can take: what is open in Samples first, then the rest of My Sounds.
    var soundChoices: [(id: UUID, name: String, isOpen: Bool)] {
        let open = banks.filter { !$0.zones.isEmpty }.map { m in (m.soundID ?? m.zones[0].id, m.name, true) }, here = Set(open.map(\.0))
        let kept = own.entries.filter { !here.contains($0.id) }.map { ($0.id, $0.name, false) }, listed = here.union(kept.map(\.0))
        return open + kept + sounds.filter { !listed.contains($0.key) }.map { ($0.key, $0.value.name, false) }.sorted { $0.1 < $1.1 }
    }
    func useSound(_ id: UUID, on t: StyleTrack) { fetch(id) { [self] m in put(m, on: t) } }
    /// The multisample on screen, for a track of the style.
    func useCurrentSound(on t: StyleTrack) {
        commitEdits()
        guard !current.zones.isEmpty else { return }
        put(current, on: t)
        workspace = .styles
    }
    /// What to say after a track got a sound, and a way to give it the rest of the sections too.
    struct Given { var lines: [String] = [], action: Notice.Action?, isHere = true }
    func give(_ o: OwnSound, to t: StyleTrack, everywhere: Bool = false, _ s: inout Style) -> Given {
        if s.parts[part] == nil, let p = s.exportedParts.first ?? s.parts.keys.sorted().first { part = p }
        let (kept, guitar) = s.give(o, to: t, at: part, everywhere: everywhere)
        var out = Given(isHere: s.parts[part]?.tracks[t.rawValue].own?.id == o.id)
        if !guitar.isEmpty { out.lines.append("\(PartID.list(guitar)) \(guitar.count == 1 ? "keeps its" : "keep their") guitar, because a drum kit can't play strumming commands.") }
        guard !kept.isEmpty else { return out }
        out.lines.append("\(PartID.list(kept)) \(kept.count == 1 ? "keeps its" : "keep their") other sound.")
        out.action = .init(title: "Use in Every Section") { [weak self] in
            // It may have been renamed or removed by then.
            guard let self, let now = sound(o.id)?.own else { return }
            var more = Given()
            edit("Use in Every Section") { _, s in more = self.give(now, to: t, everywhere: true, &s) }
            if !more.lines.isEmpty { announce("\(t.title) plays “\(now.name)”", more.lines, warning: false) }
        }
        return out
    }
    private func put(_ m: Multisample, on t: StyleTrack) {
        var given = Given()
        edit("Use “\(m.name)”") { b, s in
            var m = m
            if let i = b.firstIndex(where: { $0.soundID == m.soundID && $0.zones == m.zones && !$0.zones.isEmpty }) {
                // A multisample from an older project has no id yet.
                if b[i].soundID == nil { b[i].soundID = UUID(); b[i].soundVersion = UUID() }
                m = b[i]
            } else {
                makeRoom(for: m, &s)
                sounds[m.soundID!] = m
            }
            given = give(m.own!, to: t, &s)
        }
        track = t
        if !given.lines.isEmpty { announce(given.isHere ? "\(t.title) plays “\(m.name)”" : "\(t.title) keeps its guitar here", given.lines, warning: false, action: given.action) }
    }
    /// Files that were added beside a sound in use, after all to that sound. What finds no free key stays where it is.
    func move(_ ids: Set<UUID>, to id: UUID) {
        guard let from = banks.firstIndex(where: { m in m.zones.contains { ids.contains($0.id) } }), banks.contains(where: { $0.soundID == id }), banks[from].soundID != id else { return }
        edit("Add Samples") { b, _ in
            let new = b[from].zones.filter { ids.contains($0.id) }, to = b.firstIndex { $0.soundID == id }!
            let left = Set(b[to].add(new).map(\.id))
            b[from].zones.removeAll { ids.contains($0.id) && !left.contains($0.id) }
            if b[from].zones.isEmpty { b.remove(at: from) }
        }
        workspace = .samples
        if let i = banks.firstIndex(where: { $0.soundID == id }) { showMultisample(i); selectFirst(of: current.zones.filter { ids.contains($0.id) }) }
    }
    /// New sounds from imported files, named after their folder, what their names share, or the one file.
    static func sounds(of zones: [Zone], named folder: String?, drums: Bool) -> [Multisample] {
        guard !zones.isEmpty else { return [] }
        let name = folder ?? (zones.count == 1 ? zones[0].name : LibraryRows.sharedName(zones.map(\.name))) ?? (drums ? "My Kit" : "My Sound")
        var first = Multisample(name: name), out: [Multisample] = [], rest: [Zone] = []
        if drums { first.zones = zones; rest = first.mapDrums() } else { rest = first.add(zones) }
        out = [first]
        insert(rest, named: "\(name) 2", into: &out, at: 1)
        return out
    }
    /// Goes back to the sound that the numbers name, in every section that has this own sound on the track.
    func stopUsingSound(on t: StyleTrack) {
        guard let o = cv?.tracks[t.rawValue].own else { return }
        editStyle("Use the Built-in Sound") { s in for p in s.parts.keys where s.parts[p]!.tracks[t.rawValue].own?.id == o.id { s.parts[p]!.tracks[t.rawValue].own = nil } }
    }

    /// Audio and Korg samples for one track, straight from the disk.
    func importSounds(for t: StyleTrack?) {
        guard !busy, let urls = whileAsking(pickSamples) else { return }
        importSounds(urls, for: t)
    }
    /// One new sound from these files. With a track, it goes there at once.
    func importSounds(_ urls: [URL], for t: StyleTrack?) {
        run(urls.count == 1 ? "Looking in “\(urls[0].lastPathComponent)”…" : "Looking through \(urls.count) files…", canStop: true) { _ in Self.look(in: urls) } then: { [self] f in
            guard !f.audio.isEmpty || !f.banks.isEmpty else {
                return announce("No samples in there", f.korg.banks.isEmpty ? f.skipped : ["Open a Korg sample bank in the Library first, and make a multisample or a drum kit of its recordings."], warning: true)
            }
            var r = OpenReport()
            r.add(f); keep(r)
            openSamples(f, r.id, for: .init(track: t))
        }
    }

    // MARK: Hearing them

    /// What each track of the section on screen plays of the person's own.
    var ownTracks: [Int: SetSounds.Instrument] {
        var out: [Int: SetSounds.Instrument] = [:]
        for (i, d) in (cv?.tracks ?? []).enumerated() { if let o = d.own, let k = key(o, i), let x = own.made[k] { out[i] = x.sound } }
        return out
    }
    private func key(_ o: OwnSound, _ track: Int) -> OwnSounds.Key? { sound(o.id) == nil ? nil : .init(id: o.id, rings: o.isKit || StyleTrack(rawValue: track)!.isDrums) }
    /// Prepares what the section on screen needs. The loop changes over when a sound is ready.
    func fetchOwnSounds() {
        let used = style.ownIDs
        own.made = own.made.filter { used.contains($0.key.id) }
        for (k, m) in own.making where !used.contains(k.id) { m.task.cancel(); own.making[k] = nil }
        var wanted: [OwnSounds.Key: Set<Int>] = [:]
        for (i, d) in (cv?.tracks ?? []).enumerated() { if let o = d.own, let k = key(o, i) { wanted[k, default: []].formUnion(d.notes.map(\.key)) } }
        // On another chord, and strummed, a track plays other keys than those written.
        if !wanted.isEmpty, let heard = heardStyle.parts[part] { for (i, d) in heard.tracks.enumerated() { if let o = d.own, let k = key(o, i) { wanted[k]?.formUnion(d.notes.map(\.key)) } } }
        for (k, first) in wanted {
            let m = sound(k.id)!
            // Undo may have brought back what is ready already.
            if let x = own.making[k], x.version != m.soundVersion { x.task.cancel(); own.making[k] = nil }
            if let x = own.made[k], x.version == m.soundVersion, x.sound.missing.isDisjoint(with: first) || own.tried[k] == first {
                // What is still being made was meant for another section or chord, and would leave out keys of this one.
                own.making[k]?.task.cancel(); own.making[k] = nil
                continue
            }
            if own.unfit[k] == .some(m.soundVersion) { continue }
            if let x = own.making[k], x.version == m.soundVersion, x.first == first { continue }
            own.making[k]?.task.cancel()
            own.making[k] = (m.soundVersion, first, Task { [weak self] in
                // Several edits in a row make one sound.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                let r = await Task.detached(priority: .userInitiated) { Result { try SetSounds.Instrument(own: m, first: first, rings: k.rings) } }.value
                guard let self, !Task.isCancelled else { return }
                own.making[k] = nil; own.tried[k] = first
                switch r {
                case .success(let x): own.unfit[k] = nil; own.made[k] = (m.soundVersion, x); if !x.missing.isEmpty { tellCut(m, x.missing) }
                case .failure(let e): own.made[k] = nil; own.unfit[k] = m.soundVersion; announce("“\(m.name)” can't be played in the style", [e.localizedDescription], warning: true)
                }
                if recording { wantsRefresh = true } else { refreshPlayback() }
                tellPlayer()
            })
        }
        tellPlayer()
    }
    /// One sampler plays a track, and it holds only so much. What the style plays comes first.
    private func tellCut(_ m: Multisample, _ missing: Set<Int>) {
        guard let id = m.soundID, own.cut.updateValue(m.soundVersion, forKey: id) == nil else { return }
        let k = missing.sorted()
        announce("“\(m.name)” is too big to play on every key in Styles", ["\(k.count) of its \(m.soundingKeys.count) keys are silent there, between \(noteName(k[0])) and \(noteName(k[k.count - 1])). Keys that the section plays are loaded first, and then those in the middle. In Samples it plays on all keys, and nothing is missing from the sound itself."], warning: true)
    }
    private func tellPlayer() { if !isSilent { stylePlayer.own(ownTracks) } }
    /// True while a sound of the section is still being prepared for the first time.
    var isPreparingSound: Bool { own.making.keys.contains { own.made[$0] == nil } }

    /// The name of the sample or of the drum on a key, for tracks that show drums.
    func drumName(_ k: Int) -> String? {
        if let o = cv?.tracks[track.rawValue].own, track.isDrums || o.isKit, let m = sound(o.id) { return m.zones.first { $0.low...max($0.low, $0.high) ~= k }?.name }
        return track.isDrums ? GM.drums[k] : nil
    }
    /// Other sections of a track that is not for drums may play an instrument, so only those with this kit are remapped.
    var remapsOnly: UUID? { track.isDrums ? nil : cv?.tracks[track.rawValue].own?.id }
    var showsDrums: Bool { track.isDrums || cv?.tracks[track.rawValue].own?.isKit == true }

    /// Brings the sounds of the style into Samples and opens the export there.
    func exportOwnSounds() {
        guard !busy, export == nil else { return }
        let spare = spareSounds
        if !spare.isEmpty { edit("Open Sounds") { b, _ in b = b.filter { !$0.zones.isEmpty || $0.name != Multisample.unnamed } + spare } }
        if let id = style.ownIDs.first(where: { id in banks.contains { $0.soundID == id } }), let i = banks.firstIndex(where: { $0.soundID == id }) { workspace = .samples; showMultisample(i) }
        workspace = .samples; showExport()
    }
}
