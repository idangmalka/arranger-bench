import AppKit
import BenchCore
import SwiftUI
import UniformTypeIdentifiers

enum Workspace: String, CaseIterable { case samples = "Samples", styles = "Styles" }

@MainActor
final class AppModel: ObservableObject {
    struct Notice: Identifiable { var id = UUID(); var title: String; var lines: [String]; var reveal: URL? = nil }
    /// Styles found in the opened files, for the person to pick from. `index` is the place inside a Korg bank.
    struct StyleChoice: Identifiable {
        struct Entry: Identifiable, Hashable { let url: URL; let index: Int?; let name: String; var id: Self { self } }
        let id = UUID(); let entries: [Entry]; let skipped: [String]
    }
    enum ExportKind: Identifiable { case samples, style; var id: Self { self } }
    private struct Snapshot {
        var banks: [Multisample], bank: Int, selection: Set<UUID>, style: Style, part: PartID, track: StyleTrack
        var workspace: Workspace, revision: Int, name: String
    }

    @Published var workspace = Workspace.samples { willSet { if newValue != workspace { commitEdits() } } }
    @Published var banks = [Multisample(name: Multisample.unnamed)]
    // Text still being typed belongs to what is on screen now, so it is applied before anything else is shown.
    @Published var bank = 0 { willSet { if newValue != bank { commitEdits() } } }
    @Published var selection = Set<UUID>() { willSet { if newValue != selection { commitEdits() } } }
    @Published var style = Style.template()
    @Published var part = PartID(.variation, 1) { willSet { if newValue != part { commitEdits() } } }
    @Published var track = StyleTrack.drum
    @Published var muted = Set<Int>()
    @Published var solo: Int?
    @Published var playing = false
    @Published var click = false { didSet { refreshPlayback() } }
    @Published var recording = false
    @Published var recordGrid = 4
    @Published var chordRoot = 0 { didSet { refreshPlayback() } }
    @Published var chordType = Style.previewChords[0] { didSet { refreshPlayback() } }
    @Published private(set) var keyboard: KeyboardModel
    /// One job at a time. While it runs the window and the editing commands are off, and files to open wait.
    @Published var busy: String? { didSet { if busy == nil, oldValue != nil { DispatchQueue.main.async { self.becameIdle() } } } }
    @Published var notice: Notice?
    @Published var export: ExportKind?
    @Published var styleChoice: StyleChoice? { didSet { if styleChoice == nil, oldValue != nil { DispatchQueue.main.async { self.becameIdle() } } } }
    /// Counts the styles shown, so the piano roll can go to the first notes of each.
    @Published private(set) var opened = 0
    @Published var devices: [String] = []
    @Published var heldKeys = Set<Int>()
    @Published var projectURL: URL?
    @Published private var undoStack: [Snapshot] = []
    @Published private var redoStack: [Snapshot] = []
    @Published private var revision = 0
    @Published private var savedRevision = 0
    /// Applies text that is still being typed.
    var pendingEdit: (() -> Bool)?
    /// Grows whenever text fields have to show the stored value again, whatever was typed.
    @Published private(set) var fieldReset = 0
    private var savedKeyboard: KeyboardModel
    /// The style as it was opened or last saved, to tell whether opening another would lose work.
    private var keptStyle: Style?
    private var waitingFiles: [URL] = [], whenIdle: [() -> Void] = []
    private var lastRevision = 0, autosaved = (revision: -1, keyboard: KeyboardModel?.none)
    private var lastMerge = (key: "", at: Date.distantPast)
    private var audioWaiting = 0, audioAnswered = 0
    private var recordingNotes: [Int: (tick: Int, velocity: Int, at: Date, track: StyleTrack, part: PartID)] = [:]
    /// Where each held MIDI key was pressed, so that its release goes to the same place.
    private var pressed: [Int: (workspace: Workspace, track: StyleTrack)] = [:]
    private var wantsRefresh = false, lastProgress = 0.0
    private var ticker: Timer?, autosave: Timer?, midi: MIDIInput?

    let samplePlayer = SamplePlayer(), stylePlayer = StylePlayer()

    init() {
        let k = UserDefaults.standard.string(forKey: "keyboard").flatMap(KeyboardModel.init) ?? .pa4x
        keyboard = k; savedKeyboard = k; keptStyle = style
    }
    func choose(_ k: KeyboardModel) { keyboard = k; UserDefaults.standard.set(k.rawValue, forKey: "keyboard") }
    /// True if there was text to apply, whether or not it made sense.
    @discardableResult func commitEdits() -> Bool { 
        let e = pendingEdit; pendingEdit = nil
        guard e?() == true else { return false }
        // The field may now belong to something else with the same value, so it must drop what was typed.
        fieldReset += 1
        return true
    }
    private func becameIdle() {
        guard isIdle else { return }
        if !whenIdle.isEmpty { whenIdle.removeFirst()(); return becameIdle() }
        if !waitingFiles.isEmpty { let u = waitingFiles; waitingFiles = []; open(u) }
    }
    /// Nothing is running, and nobody is choosing from the list of styles.
    private var isIdle: Bool { busy == nil && styleChoice == nil }
    func afterWork(_ act: @escaping () -> Void) { if isIdle { act() } else { whenIdle.append(act) } }

    /// Starts everything that touches the system, once the window is up.
    func launch() {
        guard midi == nil else { return }
        midi = MIDIInput(onDevices: { [weak self] in self?.devices = $0 }, onNote: { [weak self] in self?.midiNote($0, $1) })
        midi?.start()
        autosave = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.autosaveNow() } }
        offerRecovery()
    }

    var current: Multisample { banks.indices.contains(bank) ? banks[bank] : Multisample(name: "") }
    var cv: ChordVariation? { style.parts[part] }
    var selectedZones: [Zone] { current.zones.filter { selection.contains($0.id) } }
    /// Process commands act on the selection, or on everything when nothing is selected.
    var targetIDs: Set<UUID> { let s = Set(selectedZones.map(\.id)); return s.isEmpty ? Set(current.zones.map(\.id)) : s }
    var scope: String {
        let n = targetIDs.count
        return n == current.zones.count ? (n == 1 ? "1 sample" : "all \(n) samples") : "\(n) selected"
    }
    var hasSamples: Bool { banks.contains { !$0.zones.isEmpty } }
    var isDirty: Bool { revision != savedRevision || keyboard != savedKeyboard && (hasSamples || projectURL != nil || revision > 0) }

    // MARK: Editing and undo

    private func snapshot(_ name: String) -> Snapshot {
        Snapshot(banks: banks, bank: bank, selection: selection, style: style, part: part, track: track, workspace: workspace, revision: revision, name: name)
    }
    private func commit(_ before: Snapshot, merge: String?) {
        let now = Date()
        // Typing in one field or dragging one slider is a single step; separate commands never are.
        if merge == nil || merge != lastMerge.key || now.timeIntervalSince(lastMerge.at) > 1.5 { undoStack.append(before) }
        lastMerge = (merge ?? "", now)
        redoStack = []
        lastRevision += 1; revision = lastRevision
        while undoStack.count > 200 || (undoStack.count > 1 && undoBytes > 1_500_000_000) { undoStack.removeFirst() }
    }
    /// Audio held only by undo. Snapshots share unchanged samples, so each buffer counts once.
    private var undoBytes: Int {
        func buffers(_ b: [Multisample]) -> [UnsafeRawPointer: Int] {
            var d: [UnsafeRawPointer: Int] = [:]
            for m in b { for z in m.zones { for c in z.channels { c.withUnsafeBytes { p in if let a = p.baseAddress { d[a] = p.count } } } } }
            return d
        }
        let live = Set(buffers(banks).keys)
        var old: [UnsafeRawPointer: Int] = [:]
        for s in undoStack { old.merge(buffers(s.banks)) { a, _ in a } }
        return old.filter { !live.contains($0.key) }.values.reduce(0, +)
    }

    func editBanks(_ name: String, merge: String? = nil, _ change: (inout [Multisample]) -> Void) {
        commitEdits()
        let before = snapshot(name)
        var b = banks
        change(&b)
        guard b != banks else { return }
        banks = b
        bank = min(bank, max(0, banks.count - 1))
        commit(before, merge: merge)
    }
    func editSamples(_ name: String, merge: String? = nil, _ change: (inout Multisample) -> Void) {
        let i = bank
        editBanks(name, merge: merge) { if $0.indices.contains(i) { change(&$0[i]) } }
    }
    /// Finds samples by identity, never by position, so a late edit cannot land on the wrong one.
    func editZones(_ ids: Set<UUID>, _ name: String, merge: String? = nil, _ change: (inout Zone) -> Void) {
        editSamples(name, merge: merge) { m in for i in m.zones.indices where ids.contains(m.zones[i].id) { change(&m.zones[i]) } }
    }
    func editStyle(_ name: String, merge: String? = nil, refresh: Bool = true, _ change: (inout Style) -> Void) {
        commitEdits()
        let before = snapshot(name)
        var s = style
        change(&s)
        guard s != style else { return }
        style = s
        commit(before, merge: merge)
        if refresh { refreshPlayback() }
    }
    func editPart(_ name: String, merge: String? = nil, refresh: Bool = true, _ change: (inout ChordVariation) -> Void) {
        commitEdits()
        guard var c = style.parts[part] else { return }
        change(&c)
        editStyle(name, merge: merge.map { "\($0) \(part.marker)" }, refresh: refresh) { $0.parts[part] = c }
    }
    var undoTitle: String { undoStack.last.map { "Undo \($0.name)" } ?? "Undo" }
    var redoTitle: String { redoStack.last.map { "Redo \($0.name)" } ?? "Redo" }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() {
        guard busy == nil else { return }
        let before = revision
        // Text that means nothing changed nothing, so there is only the field to put right.
        if commitEdits(), revision == before { return }
        if let s = undoStack.popLast() { redoStack.append(snapshot(s.name)); restore(s) }
    }
    func redo() { guard busy == nil else { return }; commitEdits(); if let s = redoStack.popLast() { undoStack.append(snapshot(s.name)); restore(s) } }
    private func restore(_ s: Snapshot) {
        // Show the workspace that changes, so nothing is undone out of sight.
        if s.banks != banks { workspace = .samples } else if s.style != style { workspace = .styles }
        banks = s.banks; bank = s.bank; selection = s.selection; style = s.style; part = s.part; track = s.track; revision = s.revision
        lastMerge = ("", .distantPast); fieldReset += 1
        refreshPlayback()
    }

    // MARK: Project

    private var project: Project { Project(banks: banks, style: style, model: keyboard) }

    /// Calls back with true once the current work is saved or the person chose to drop it, and false if they cancelled.
    func whenSafe(_ then: @escaping (Bool) -> Void) {
        // Otherwise notes could still arrive while the save runs, and be lost.
        if recording { stop() }
        commitEdits()
        guard isDirty else { return then(true) }
        let a = NSAlert()
        a.messageText = "Save the changes to “\(projectURL?.deletingPathExtension().lastPathComponent ?? "this project")”?"
        a.informativeText = "Your changes will be lost if you don't save them."
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch a.runModal() {
        case .alertFirstButtonReturn: save(then: then)
        case .alertThirdButtonReturn: then(true)
        default: then(false)
        }
    }
    func newProject() {
        guard busy == nil else { return }
        whenSafe { [self] ok in
            guard ok else { return }
            replaceAll(Project(banks: [Multisample(name: Multisample.unnamed)], style: .template(), model: keyboard), url: nil)
        }
    }
    private func replaceAll(_ p: Project, url: URL?, keepRecovery: Bool = false) {
        stop()
        banks = p.banks; bank = 0; style = p.style; keyboard = p.model; savedKeyboard = p.model; projectURL = url
        keptStyle = keepRecovery ? nil : p.style; opened += 1
        selection = Set(banks[0].zones.prefix(1).map(\.id))
        let parts = p.style.exportedParts
        part = parts.first ?? PartID(.variation, 1); track = firstTrack; muted = []; solo = nil
        undoStack = []; redoStack = []
        lastRevision += 1; revision = lastRevision; savedRevision = revision
        if !keepRecovery { removeRecovery() }
    }
    func save(as new: Bool = false, then: @escaping (Bool) -> Void = { _ in }) {
        guard busy == nil else { return then(false) }
        commitEdits()
        var target = projectURL
        if new || target == nil {
            let p = NSSavePanel()
            p.nameFieldStringValue = (projectURL?.deletingPathExtension().lastPathComponent ?? "My Project") + "." + Project.fileExtension
            p.allowedContentTypes = [UTType(filenameExtension: Project.fileExtension, conformingTo: .package) ?? .package]
            guard p.runModal() == .OK, let u = p.url else { return then(false) }
            target = u
        }
        let url = target!, content = project, at = revision
        busy = "Saving…"
        Task {
            let failure = await Task.detached { () -> Error? in do { try content.save(to: url); return nil } catch { return error } }.value
            busy = nil
            if let failure { fail("The project could not be saved", failure); return then(false) }
            projectURL = url; savedRevision = at; savedKeyboard = content.model; keptStyle = content.style
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            if !isDirty { removeRecovery() }
            then(true)
        }
    }
    private func openProject(_ url: URL, others: [URL] = []) {
        whenSafe { [self] ok in
            guard ok else { return }
            busy = "Opening…"
            Task {
                let r = await Task.detached { Result { try Project.open(url) } }.value
                busy = nil
                switch r {
                case .success(let x):
                    replaceAll(x.project, url: url)
                    if !hasSamples, !style.exportedParts.isEmpty { workspace = .styles }
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                    if !x.warnings.isEmpty { notice = Notice(title: "Project opened, with problems", lines: x.warnings) }
                    if !others.isEmpty { open(others) }
                case .failure(let e): fail("The project can't be opened", e)
                }
            }
        }
    }

    private var recoveryURL: URL? {
        #if DEBUG
        // A test run must never see or replace the recovery copy of someone's real work.
        if let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] { return URL(fileURLWithPath: dir).appendingPathComponent("Recovery.abench") }
        #endif
        return try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Arranger Bench", isDirectory: true).appendingPathComponent("Recovery.abench")
    }
    private func autosaveNow() {
        guard isDirty, autosaved != (revision, keyboard), busy == nil, let url = recoveryURL else { return }
        let content = project, at = revision
        Task {
            let ok = await Task.detached(priority: .utility) { () -> Bool in
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try content.save(to: url)
                    return true
                } catch { return false }
            }.value
            // A failed copy is tried again on the next tick. One that finished after a real save is no longer needed.
            if ok { autosaved = (at, content.model) }
            if ok, !isDirty { removeRecovery() }
        }
    }
    private func removeRecovery() { autosaved = (-1, nil); if let u = recoveryURL { try? FileManager.default.removeItem(at: u) } }
    private func offerRecovery() {
        guard let u = recoveryURL, FileManager.default.fileExists(atPath: u.path) else { return }
        let a = NSAlert()
        a.messageText = "Restore unsaved work?"
        a.informativeText = "Arranger Bench closed before your last changes were saved."
        a.addButton(withTitle: "Restore")
        a.addButton(withTitle: "Discard").hasDestructiveAction = true
        guard a.runModal() == .alertFirstButtonReturn else { return removeRecovery() }
        do {
            let r = try Project.open(u)
            replaceAll(r.project, url: nil, keepRecovery: true)
            savedRevision = -1
            if !hasSamples { workspace = .styles }
            if !r.warnings.isEmpty { notice = Notice(title: "Restored, with problems", lines: r.warnings) }
        } catch { fail("The recovered work can't be opened", error) }
    }
    /// The app is really going away, with the person's consent.
    func finish() { samplePlayer.cleanUp(); removeRecovery() }

    // MARK: Opening

    static let audioTypes = ["wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "mp3", "m4a"]
    static let bankTypes = ["ksc", "kmp", "ksf", "sf2", "pcm"]
    static let styleTypes = ["mid", "midi", "kar", "sty", "prs", "sst", "bcs", "pcs", "fps"]

    func openPanel() {
        guard busy == nil else { return }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = (Self.audioTypes + Self.bankTypes + Self.styleTypes + [Project.fileExtension]).compactMap { UTType(filenameExtension: $0) } + [.folder]
        p.message = "Choose a project, samples or a folder of samples, Korg or SoundFont files, or a style."
        if p.runModal() == .OK { open(p.urls) }
    }

    func open(_ urls: [URL]) {
        guard isIdle else { waitingFiles += urls; return }
        commitEdits()
        var files: [URL] = [], tooMany = 0, setBanks = 0, folder: String?
        for u in urls {
            if u.pathExtension.lowercased() == Project.fileExtension {
                return openProject(u, others: urls.filter { $0.pathExtension.lowercased() != Project.fileExtension })
            }
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &isFolder)
            guard isFolder.boolValue else { files.append(u); continue }
            // A folder is usually named after the instrument recorded in it.
            if urls.count == 1 { folder = u.lastPathComponent }
            let inside = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var found = (inside?.compactMap { $0 as? URL } ?? []).filter { (Self.audioTypes + Self.bankTypes + Self.styleTypes).contains($0.pathExtension.lowercased()) }
            // The samples of a Korg bank are read through its KMP or KSC, not one by one.
            // The sample banks of a whole set can take gigabytes, so they do not open just because a style was wanted.
            if found.contains(where: { Self.styleTypes.contains($0.pathExtension.lowercased()) }) {
                let banks = found.filter { $0.pathExtension.lowercased() == "pcm" }
                found.removeAll { $0.pathExtension.lowercased() == "pcm" }
                if !banks.isEmpty { setBanks += banks.count }
            }
            let used = Korg.referenced(by: found.filter { ["ksc", "kmp"].contains($0.pathExtension.lowercased()) })
            found.removeAll { used.contains($0.standardizedFileURL.path.lowercased()) }
            if found.count > 2000 { tooMany += found.count - 2000 }
            files += found.prefix(2000)
        }
        func pick(_ t: [String]) -> [URL] {
            files.filter { t.contains($0.pathExtension.lowercased()) }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        let audio = pick(Self.audioTypes + ["ksf"]), sets = pick(["ksc", "kmp", "sf2", "pcm"]), styles = pick(Self.styleTypes)
        var skipped = files.filter { !(audio + sets + styles).contains($0) }.map { "“\($0.lastPathComponent)” is not a supported format." }
        if tooMany > 0 { skipped.append("\(tooMany) more files were left out. At most 2,000 can be opened at once.") }
        if setBanks > 0 { skipped.append("This set also holds \(setBanks) sample bank\(setBanks == 1 ? "" : "s"). To open one, choose a .PCM file from its PCM folder.") }
        if audio.isEmpty, sets.isEmpty, styles.isEmpty {
            notice = Notice(title: "Nothing to open", lines: skipped.isEmpty ? ["The folder holds no supported files."] : skipped)
            return
        }
        if !styles.isEmpty {
            findStyles(styles, skipped)
            if !audio.isEmpty || !sets.isEmpty { afterWork { [folder] in self.openSamples(audio, sets, [], folder: folder, besideStyles: true) } }
        } else { openSamples(audio, sets, skipped, folder: folder) }
    }

    var firstTrack: StyleTrack { StyleTrack.allCases.first { !(cv?.tracks[$0.rawValue].notes.isEmpty ?? true) } ?? .drum }

    private func findStyles(_ urls: [URL], _ skipped: [String]) {
        busy = "Reading styles…"
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> (entries: [StyleChoice.Entry], problems: [String]) in
                var entries: [StyleChoice.Entry] = [], problems: [String] = []
                for u in urls {
                    do {
                        let data = try Data(contentsOf: u)
                        if data.prefix(4) == Data("MThd".utf8) {
                            entries.append(.init(url: u, index: nil, name: u.deletingPathExtension().lastPathComponent))
                        } else { entries += try KorgSet.styleNames(data).enumerated().map { .init(url: u, index: $0.offset, name: $0.element) } }
                    } catch { problems.append("\(u.lastPathComponent): \(error.localizedDescription)") }
                }
                return (entries, problems)
            }.value
            busy = nil
            let skipped = skipped + r.problems
            if r.entries.count > 1 { styleChoice = StyleChoice(entries: r.entries, skipped: skipped) } else if let e = r.entries.first { openStyle(e, skipped) } else {
                notice = Notice(title: "No style could be opened", lines: skipped)
            }
        }
    }
    /// A project holds one style, so an edited one is offered for saving before another takes its place.
    func openStyle(_ e: StyleChoice.Entry, _ skipped: [String] = []) {
        commitEdits()
        if style != keptStyle, !style.exportedParts.isEmpty { whenSafe { ok in if ok { self.readStyle(e, skipped) } } } else { readStyle(e, skipped) }
    }
    private func readStyle(_ e: StyleChoice.Entry, _ skipped: [String]) {
        busy = "Opening “\(e.name)”…"
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> Result<(style: Style, notes: [String]), Error> in
                Result {
                    let data = try Data(contentsOf: e.url)
                    guard let i = e.index else { let m = try Style.read(data, name: e.name); return (m.style, m.notes) }
                    let all = try KorgSet.readStyles(data)
                    guard all.indices.contains(i), !all[i].style.parts.isEmpty else {
                        throw FormatError(all.indices.contains(i) ? all[i].notes.first ?? "The style is damaged." : "The file changed on disk.")
                    }
                    return all[i]
                }
            }.value
            busy = nil
            switch r {
            case .success(let x):
                var s = x.style
                s.fileNotes = x.notes
                let old = style.exportedParts.isEmpty ? [] : ["This took the place of “\(style.name)”, because a project holds one style. Undo brings it back. To keep both, use Save As for this one."]
                show(s, notes: (s.tempoUnknown == true ? [Style.noTempoNote] : []) + x.notes + skipped + old)
            case .failure(let error): fail("“\(e.name)” can't be opened", error)
            }
        }
    }
    func show(_ s: Style, notes: [String]) {
        stop()
        editStyle("Open Style", refresh: false) { $0 = s }
        part = s.exportedParts.first ?? s.parts.keys.sorted().first ?? PartID(.variation, 1)
        track = firstTrack; muted = []; solo = nil; workspace = .styles
        keptStyle = s; opened += 1
        if !notes.isEmpty { notice = Notice(title: "Style opened", lines: notes) }
    }

    private func openSamples(_ audio: [URL], _ bankFiles: [URL], _ skipped: [String], folder: String?, besideStyles: Bool = false) {
        if !besideStyles { workspace = .samples }
        busy = "Reading and detecting pitch…"
        Task {
            let r = await Task.detached(priority: .userInitiated) { Self.load(audio, bankFiles) }.value
            busy = nil
            var lines = r.warnings + skipped
            let before = current.zones
            var overflow: [Zone] = []
            editBanks("Add Samples") { b in
                if !r.zones.isEmpty {
                    if let folder, b[bank].zones.isEmpty, b[bank].name == Multisample.unnamed { b[bank].name = folder }
                    overflow = b[bank].add(r.zones)
                    if !overflow.isEmpty {
                        var rest = overflow, at = bank + 1
                        while !rest.isEmpty {
                            var extra = Multisample(name: at == bank + 1 ? "Added Samples" : "Added Samples \(at - bank)")
                            rest = extra.add(rest)
                            b.insert(extra, at: at); at += 1
                        }
                    }
                }
                if !r.sets.isEmpty { b = b.filter { !$0.zones.isEmpty } + r.sets }
            }
            if !r.sets.isEmpty { bank = banks.count - r.sets.count } else if !overflow.isEmpty, overflow.count == r.zones.count { bank += 1 }
            selection = Set(r.sets.isEmpty ? r.zones.map(\.id).filter(Set(current.zones.map(\.id)).contains) : current.zones.prefix(1).map(\.id))
            if !overflow.isEmpty { lines.append("\(before.isEmpty ? "" : "Your key map was left as it is. ")\(overflow.count) sample\(overflow.count == 1 ? "" : "s") found no free keys and went into “Added Samples”.") }
            let mystery = r.zones.filter { $0.detected == nil && !$0.rootFromFile }
            if !mystery.isEmpty, mystery.count < r.zones.count { lines.append("No clear pitch in \(Self.names(mystery)). Set the root by hand, or use Drum map.") }
            let doubtful = r.zones.filter { $0.detected?.isUncertain == true && !$0.rootFromFile }
            if !doubtful.isEmpty { lines.append("Check the root by ear for \(Self.names(doubtful)). The pitch was hard to read.") }
            let none = r.zones.isEmpty && r.sets.isEmpty
            if besideStyles, !none { lines.insert("The samples are in the Samples workspace.", at: 0) }
            guard !lines.isEmpty else { return }
            if besideStyles { tell(none ? "Samples not opened" : "Samples opened too", lines) } else { notice = Notice(title: none ? "Nothing was opened" : "Opened, with notes", lines: lines) }
        }
    }
    /// Adds to the message on screen instead of replacing it.
    private func tell(_ title: String, _ lines: [String]) {
        if var n = notice { n.lines += ["\(title):"] + lines; notice = n } else { notice = Notice(title: title, lines: lines) }
    }
    private static func names(_ z: [Zone]) -> String {
        z.prefix(8).map { "“\($0.name)”" }.joined(separator: ", ") + (z.count > 8 ? " and \(z.count - 8) more" : "")
    }

    nonisolated private static func load(_ audio: [URL], _ bankFiles: [URL]) -> (zones: [Zone], sets: [Multisample], warnings: [String]) {
        var warnings: [String] = [], sets: [Multisample] = [], pcmRoom = 1 << 30
        func list(_ n: [String]) -> String { n.prefix(12).joined(separator: ", ") + (n.count > 12 ? " and \(n.count - 12) more" : "") }
        for u in bankFiles {
            do {
                switch u.pathExtension.lowercased() {
                case "ksc": let x = try Korg.readKSC(u); sets += x.multisamples; warnings += x.warnings
                case "kmp": let x = try Korg.readKMP(u); sets.append(x.multisample); warnings += x.warnings
                case "pcm":
                    let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    guard size <= pcmRoom else { throw FormatError("left out, because more than 1 GB of sample banks is too much to open at once.") }
                    pcmRoom -= size
                    let x = try KorgPCM.read(try Data(contentsOf: u)), name = u.deletingPathExtension().lastPathComponent
                    // The key map is in another file, so every recording gets a key of its own.
                    var rest = KorgPCM.joinStereo(x.zones), n = 1
                    while !rest.isEmpty {
                        var m = Multisample(name: n == 1 ? name : "\(name) \(n)", zones: rest)
                        rest = m.mapDrums(); sets.append(m); n += 1
                    }
                    if !x.zones.isEmpty { warnings.append("\(u.lastPathComponent): opened \(x.zones.count) recordings. The file does not say which keys they belong to, so each one has its own key. Left and right sides found together were joined.") }
                    if !x.compressed.isEmpty { warnings.append("\(u.lastPathComponent): \(x.compressed.count) recordings use Korg's 8-bit compression, which this app cannot read yet: \(list(x.compressed)).") }
                    if !x.damaged.isEmpty { warnings.append("\(u.lastPathComponent): could not read \(list(x.damaged)).") }
                default: sets += try SoundFont.read(try Data(contentsOf: u))
                }
            } catch { warnings.append("\(u.lastPathComponent): \(error.localizedDescription)") }
        }
        let results = parallelMap(audio) { u -> Result<Zone, Error> in
            Result {
                var z = u.pathExtension.lowercased() == "ksf" ? try Korg.readKSF(u) : try AudioFiles.read(u)
                z.detected = PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate)
                if !z.rootFromFile { z.applyDetectedPitch() }
                return z
            }
        }
        var zones: [Zone] = []
        for r in results { switch r { case .success(let z): zones.append(z); case .failure(let e): warnings.append(e.localizedDescription) } }
        return (zones, Korg.joinStereo(sets.filter { !$0.zones.isEmpty }), warnings)
    }

    // MARK: Sample actions

    /// Applies a change to the target samples off the main thread. The closure returns a message when a sample was left alone.
    func process(_ name: String, _ status: String, failure: String = "Some samples were left unchanged",
                 _ change: @escaping @Sendable (inout Zone) -> String?) {
        guard busy == nil else { return }
        commitEdits()
        let ids = targetIDs, input = current.zones.filter { ids.contains($0.id) }
        guard !input.isEmpty else { return }
        busy = status
        Task {
            let out = await Task.detached(priority: .userInitiated) { parallelMap(input) { z -> (Zone, String?) in var z = z; let m = change(&z); return (z, m) } }.value
            busy = nil
            let done = Dictionary(uniqueKeysWithValues: out.map { ($0.0.id, $0.0) })
            editSamples(name) { m in for i in m.zones.indices { if let z = done[m.zones[i].id] { m.zones[i] = z } } }
            let lines = out.compactMap(\.1)
            if !lines.isEmpty { notice = Notice(title: failure, lines: lines) }
        }
    }
    func detect() {
        process("Detect Pitch", "Detecting pitch…", failure: "Pitch detection") { z in
            guard let e = PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate) else { return "“\(z.name)” has no clear pitch and was left unchanged." }
            z.detected = e; z.applyDetectedPitch()
            return e.isUncertain ? "“\(z.name)” was hard to read. Check \(noteName(e.note)) by ear." : nil
        }
    }
    func matchLoudness() {
        commitEdits()
        let t = current.zones.filter { targetIDs.contains($0.id) && $0.loudnessDb.isFinite }
        guard t.count > 1 else {
            notice = Notice(title: "Nothing to match", lines: ["Select at least two samples, or none to match them all."]); return
        }
        let loud = t.map(\.loudnessDb), mean = loud.reduce(0, +) / Double(loud.count)
        // One shared target that never pushes any sample into clipping.
        let room = zip(t, loud).map { z, l in -0.1 - 20 * log10(Double(z.peak)) + l }.min()!
        let goal = min(mean, room)
        process("Match Loudness", "Matching loudness…") { if $0.loudnessDb.isFinite { $0.gain(db: goal - $0.loudnessDb) }; return nil }
    }
    func autoLoop() {
        process("Find Loop", "Finding loops…", failure: "No good loop found") {
            $0.autoLoop() == nil ? "“\($0.name)” is too short, or changes too much, to loop cleanly." : nil
        }
    }
    func layerByLoudness() {
        commitEdits()
        var m = current
        do { try m.layerByLoudness(); editSamples("Velocity Layers") { $0 = m } } catch { fail("Can't build layers", error) }
    }
    func drumMap() {
        var left: [Zone] = []
        editBanks("Drum Map") { b in
            left = b[bank].mapDrums()
            if !left.isEmpty { b.insert(Multisample(name: "\(b[bank].name) 2", zones: left), at: bank + 1) }
        }
        if !left.isEmpty { notice = Notice(title: "More samples than keys", lines: ["A keyboard map has 128 keys, so \(left.count) samples moved to a new multisample."]) }
    }
    func remove(_ ids: Set<UUID>) {
        editSamples(ids.count == 1 ? "Remove Sample" : "Remove Samples") { $0.zones.removeAll { ids.contains($0.id) } }
        selection.subtract(ids)
    }
    func addMultisample(copy: Bool) {
        commitEdits()
        var m = copy ? current : Multisample(name: Multisample.unnamed)
        if copy { m.name += " copy"; for i in m.zones.indices { m.zones[i].id = UUID() } }
        editBanks(copy ? "Duplicate Multisample" : "New Multisample") { $0.insert(m, at: bank + 1) }
        bank += 1; selection = Set(current.zones.prefix(1).map(\.id))
    }
    func removeMultisample() {
        editBanks("Delete Multisample") { $0.remove(at: bank); if $0.isEmpty { $0 = [Multisample(name: Multisample.unnamed)] } }
        selection = Set(current.zones.prefix(1).map(\.id))
    }
    func noteOn(_ key: Int, velocity: Int = 100) {
        guard hasSamples else { return }
        heldKeys.insert(key)
        samplePlayer.on(key, velocity: velocity, in: current, done: audioReply { _ in })
    }
    func noteOff(_ key: Int) { heldKeys.remove(key); samplePlayer.off(key) }

    // MARK: Style actions

    func select(_ p: PartID) { part = p; refreshPlayback() }
    var effectiveMutes: Set<Int> { solo.map { s in Set(0..<8).subtracting([s]) } ?? muted }
    func togglePlay() {
        if playing { stop(); return }
        guard cv != nil else { return }
        playing = true
        startStyle()
    }
    func stop() {
        if recording { for k in Array(recordingNotes.keys) { finishNote(k) } }
        stylePlayer.stop(); playing = false; recording = false
        ticker?.invalidate(); ticker = nil; recordingNotes = [:]; wantsRefresh = false
    }
    func refreshPlayback() {
        guard playing else { return }
        guard cv != nil else { stop(); return }
        startStyle()
    }
    private func startStyle() {
        let heard = chordType == Style.previewChords[0] ? style : style.following(root: chordRoot, type: chordType, part: part)
        stylePlayer.play(heard, part: part, muted: effectiveMutes, click: click || recording, done: audioReply { $0.stop() })
    }
    func toggleRecord() {
        guard cv != nil else { return }
        if recording { for k in Array(recordingNotes.keys) { finishNote(k) }; recording = false; ticker?.invalidate(); ticker = nil; refreshPlayback(); return }
        recording = true
        chordType = Style.previewChords[0]
        if playing { refreshPlayback() } else { togglePlay() }
        lastProgress = 0
        // New notes join the loop when it comes round, so recording never interrupts what is playing.
        ticker = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.stylePlayer.progress else { return }
                if p < self.lastProgress - 0.5, self.wantsRefresh { self.wantsRefresh = false; self.refreshPlayback() }
                self.lastProgress = p
            }
        }
    }

    func midiNote(_ key: Int, _ velocity: Int) {
        let from = velocity > 0 ? (workspace: workspace, track: track) : pressed[key] ?? (workspace: workspace, track: track)
        pressed[key] = velocity > 0 ? from : nil
        if from.workspace == .samples {
            if velocity > 0 { noteOn(key, velocity: velocity) } else { noteOff(key) }
            return
        }
        if velocity > 0 { heldKeys.insert(key) } else { heldKeys.remove(key) }
        stylePlayer.live(key, velocity: velocity, track: from.track, program: cv?.tracks[from.track.rawValue].program)
        guard recording else { return }
        if velocity == 0 { return finishNote(key) }
        guard let cv, let p = stylePlayer.progress else { return }
        recordingNotes[key] = (Int(p * Double(cv.length(style.ppq))), velocity, Date(), from.track, part)
    }
    private func finishNote(_ key: Int) {
        guard let on = recordingNotes.removeValue(forKey: key), let cv = style.parts[on.part] else { return }
        let len = cv.length(style.ppq), step = max(1, style.ppq / max(recordGrid, 1))
        // Timed by the clock, not the position: a note may be held for a whole loop or longer.
        let held = Int(Date().timeIntervalSince(on.at) * style.bpm / 60 * Double(style.ppq))
        let start = recordGrid == 0 ? on.tick % len : (on.tick + step / 2) / step * step % len
        let n = StyleNote(tick: start, length: min(max(style.ppq / 16, held), len - start), key: key, velocity: on.velocity)
        // It belongs where the key was pressed, whatever is on screen now.
        editStyle("Record", merge: "record \(on.part.marker)", refresh: false) { $0.parts[on.part]?.tracks[on.track.rawValue].notes.append(n) }
        wantsRefresh = true
    }

    /// Reports an audio error, or says so if the sound device has not answered after five seconds.
    private func audioReply(onError: @escaping @MainActor (AppModel) -> Void) -> @Sendable (Error?) -> Void {
        audioWaiting += 1
        let ticket = audioWaiting
        Task {
            try? await Task.sleep(for: .seconds(5))
            guard audioAnswered < ticket, notice == nil else { return }
            onError(self)
            notice = Notice(title: "The sound device isn't responding", lines: [
                "Editing and exporting still work. Pick another output in System Settings > Sound, or unplug and reconnect the device, then save and reopen the app."])
        }
        return { error in
            Task { @MainActor in
                self.audioAnswered = max(self.audioAnswered, ticket)
                if let error { onError(self); self.fail("Can't play", error) }
            }
        }
    }

    func showExport() { guard busy == nil else { return }; commitEdits(); export = workspace == .samples ? .samples : .style }
    func fail(_ title: String, _ error: Error) { notice = Notice(title: title, lines: [error.localizedDescription]) }
}

private final class Slots<R>: @unchecked Sendable {
    private var out: [R?]
    private let lock = NSLock()
    init(_ n: Int) { out = [R?](repeating: nil, count: n) }
    func put(_ r: R, at i: Int) { lock.withLock { out[i] = r } }
    var all: [R] { out.map { $0! } }
}
/// Runs `f` over all items on every core, keeping order.
func parallelMap<T: Sendable, R>(_ items: [T], _ f: @escaping @Sendable (T) -> R) -> [R] {
    let slots = Slots<R>(items.count)
    DispatchQueue.concurrentPerform(iterations: items.count) { slots.put(f(items[$0]), at: $0) }
    return slots.all
}
