import AppKit
import BenchCore
import SwiftUI
import UniformTypeIdentifiers

enum Workspace: String, CaseIterable { case library = "Library", samples = "Samples", styles = "Styles" }

@MainActor
final class AppModel: ObservableObject {
    /// Styles found in the opened files, for the person to pick from. `index` is the place inside a Korg bank.
    struct StyleChoice: Identifiable {
        struct Entry: Identifiable, Hashable { let url: URL; let index: Int?; let name: String; var isPad = false; var id: Self { self }
            /// The Sound banks of the same set, for the names of its sounds.
            var sounds: [URL] = []
        }
        let id = UUID(); let entries: [Entry]; let skipped: [String]
        /// The rest of the set, if it holds sample banks.
        var set: Found? = nil
        /// In the order they were found: styles by name, then pads.
        var files: [URL] { var seen = Set<URL>(); return entries.map(\.url).filter { seen.insert($0).inserted } }
    }
    /// Something only the person can decide. The first button is the default.
    struct Question { var title: String, text: String, buttons: [String]; var destructive: Int? = nil }
    enum ExportKind: Identifiable { case samples, style, testKit; var id: Self { self } }
    private struct Snapshot {
        var banks: [Multisample], bank: Int, selection: Set<UUID>, style: Style, part: PartID, track: StyleTrack
        var workspace: Workspace, revision: Int, name: String, set: KorgFolder?, sounds: [UUID: Multisample]
    }

    @Published var workspace = Workspace.samples {
        willSet { if newValue != workspace { commitEdits(); library.auditioner.stop() } }
        didSet { if welcoming { endWelcome() }; if workspace != oldValue { typing.releaseAll() } }
    }
    @Published var banks = [Multisample(name: Multisample.unnamed)] { didSet { knownChecks = nil } }
    /// Sounds of the person's own that the style plays and that are not open in Samples, see `OwnSounds`.
    @Published var sounds: [UUID: Multisample] = [:] { didSet { knownChecks = nil } }
    @Published var own = OwnSounds()
    /// My Sounds on the disk.
    lazy var shelf: SoundShelf? = supportFolder.map { SoundShelf(folder: $0.appendingPathComponent("My Sounds", isDirectory: true)) }
    // Text still being typed belongs to what is on screen now, so it is applied before anything else is shown.
    @Published var bank = 0 { willSet { if newValue != bank { commitEdits() } } }
    @Published var selection = Set<UUID>() { willSet { if newValue != selection { commitEdits(); if workspace == .samples { library.auditioner.stop() } } } }
    /// What was added last. Only the first of it is selected, because typing changes every selected sample.
    @Published private(set) var added = Set<UUID>()
    /// Words that hide the samples without them. Empty shows all.
    @Published var sampleFilter = ""
    @Published var style = Style.template() { didSet { knownChecks = nil; knownNotes = nil } }
    private var knownChecks: [StyleCheck]?
    private var knownNotes: (keyboard: KeyboardModel, notes: [String])?
    /// What the style on screen says to check. Worked out once for each change, because many views ask.
    /// What the export window will warn of for the chosen keyboard, without what the checklist says anyway.
    var exportNotes: [String] {
        guard !style.exportedParts.isEmpty else { return [] }
        if let k = knownNotes, k.keyboard == keyboard { return k.notes }
        let hasGuitar = checks.contains { $0.kind == .guitar }, n = style.exportNotes(for: keyboard).filter { !(hasGuitar && $0.contains(": Set the Track Type to Guitar")) && !$0.hasPrefix("Your own sounds are not in this file") }
        knownNotes = (keyboard, n)
        return n
    }
    var checks: [StyleCheck] { if let c = knownChecks { return c }; let used = style.ownIDs
        let c = used.isEmpty ? style.checks : style.checks(ownKeys: used.reduce(into: [:]) { $0[$1] = sound($1)?.soundingKeys }); knownChecks = c; return c }
    /// The track whose bank and program numbers are open.
    @Published var numbersFor: StyleTrack?
    @Published var part = PartID(.variation, 1) { willSet { if newValue != part { commitEdits() } } didSet { if part != oldValue { fetchOwnSounds() } } }
    @Published var track = StyleTrack.drum
    @Published var muted = Set<Int>()
    @Published var solo: Int?
    @Published var playing = false
    @Published var click = false { didSet { refreshPlayback() } }
    @Published var recording = false
    @Published var recordGrid = 4
    @Published var chordRoot = 0 { didSet { fetchOwnSounds(); refreshPlayback() } }
    @Published var chordType = Style.previewChords[0] { didSet { fetchOwnSounds(); refreshPlayback() } }
    /// Whether Guitar Mode tracks are heard as a rough strum. Without it they are silent.
    @Published var strums: Bool { didSet { defaults.set(!strums, forKey: "strumsOff"); fetchOwnSounds(); refreshPlayback() } }
    /// Whether a set's user sounds are heard with its own recordings while a style plays.
    @Published var playsSet: Bool { didSet { defaults.set(!playsSet, forKey: "setSoundsOff"); refreshPlayback() } }
    /// The set the open style came from, if it holds all that takes. It goes and comes back with that style on undo and redo.
    /// Never saved: a project opened later plays the Mac's sounds.
    @Published private(set) var setSounds: SetSounds?
    @Published private(set) var fromSet = FromSet()
    struct FromSet {
        /// What was asked for: the sound and the keys of each track. The same number can mean another sound, which its name gives away.
        struct Wish: Equatable { var address: KorgSetIndex.Address, name: String?, keys: Set<Int> }
        var wishes: [Int: Wish] = [:], sounds: [Int: SetSounds.Instrument] = [:], unread = SetSounds.Unread(), trouble: String?
    }
    private var setFolder: KorgFolder?
    private var soundTask: Task<Void, Never>?
    @Published private(set) var keyboard: KeyboardModel
    /// One job at a time. While it runs the window and the editing commands are off, and files to open wait.
    @Published var progress: Progress? { didSet { if progress == nil, oldValue != nil { idleSoon() } } }
    var busy: Bool { progress != nil }
    /// What the message bar shows. Use `announce` for news.
    @Published var notice: Notice? { didSet { if notice?.id != oldValue?.id { showsDetails = false }; if let n = notice, n.id != oldValue?.id { speak(n) } } }
    @Published var showsDetails = false
    /// True from the first start until the person begins something.
    @Published private(set) var welcoming: Bool
    @Published var midiOn: Bool { didSet { defaults.set(!midiOn, forKey: "midiOff"); if !midiOn { for k in Array(pressed.keys) { midiNote(k, 0) } } } }
    @Published var export: ExportKind? { didSet { if export == nil, oldValue != nil { idleSoon() } } }
    /// The open sheet for a job on the style, see `StyleJob`.
    @Published var styleJob: StyleJob? { didSet { if styleJob == nil, oldValue != nil { idleSoon() } } }
    @Published var styleChoice: StyleChoice? { didSet { if styleChoice == nil, oldValue != nil { idleSoon() } } }
    /// Counts the styles shown, so the piano roll can go to the first notes of each.
    @Published private(set) var opened = 0
    @Published var devices: [String] = []
    @Published var heldKeys = Set<Int>()
    private static let isUnitTest = NSClassFromString("XCTestCase") != nil
    /// Musical Typing: the Mac's own keyboard plays notes. Tests get no window.
    @Published var showsTyping = false { didSet { if showsTyping != oldValue { if !showsTyping || Self.isUnitTest { typing.close() } else { typing.open() } } } }
    private(set) lazy var typing = TypingKeyboard(self)
    /// The track whose wheels were moved last, so that they go back when another is played.
    private var wheelTrack: StyleTrack?
    var canRecord: Bool { recording || showsTyping || midiOn && !devices.isEmpty }
    @Published var projectURL: URL?
    @Published private var undoStack: [Snapshot] = []
    @Published private var redoStack: [Snapshot] = []
    @Published private(set) var revision = 0 { didSet { copySoon() } }
    @Published private var savedRevision = 0
    /// Applies text that is still being typed.
    var pendingEdit: (() -> Bool)?
    /// Grows whenever text fields have to show the stored value again, whatever was typed.
    @Published private(set) var fieldReset = 0
    private var savedKeyboard: KeyboardModel
    /// The style as it was opened or last saved, to tell whether opening another would lose work.
    private var keptStyle: Style?
    /// The latest open actions, newest last.
    var reports: [OpenReport] = []
    private var waitingFiles: [URL] = [], whenIdle: [() -> Void] = []
    private var lastRevision = 0, autosaved = (revision: -1, keyboard: KeyboardModel?.none)
    private var lastMerge = (key: "", at: Date.distantPast)
    private var audioWaiting = 0, audioAnswered = 0
    private var recordingNotes: [Int: (tick: Int, velocity: Int, at: Date, track: StyleTrack, part: PartID)] = [:]
    /// Where each held MIDI key was pressed, so that its release goes to the same place.
    private var pressed: [Int: (workspace: Workspace, track: StyleTrack)] = [:]
    private(set) var autosaving = false, asking = 0, failedCopies = 0, deviceWarned = false
    /// `clears` counts how often the safety copy was dropped on purpose.
    private var clears = 0, saidUnsafe = false
    private var projectID: UUID?
    var wantsRefresh = false
    private var lastProgress = 0.0
    private var ticker: Timer?, autosave: Timer?, soon: Timer?, midi: MIDIInput?

    let samplePlayer = SamplePlayer(), stylePlayer = StylePlayer()
    let library: LibraryModel
    static let playOnSelectKey = "playOnSelect"
    /// Test runs keep their settings beside their pictures and make no sound.
    private let defaults: UserDefaults, isTest: Bool, supportFolder: URL?
    let isSilent: Bool
    /// Shows a question and returns the place of the button. Tests put their answers here.
    var ask: @MainActor (Question) -> Int = { q in
        let a = NSAlert()
        a.messageText = q.title; a.informativeText = q.text
        for (i, b) in q.buttons.enumerated() { a.addButton(withTitle: b).hasDestructiveAction = i == q.destructive }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    init() {
        let test = Self.testFolder
        defaults = test.flatMap { UserDefaults(suiteName: "\($0)/settings") } ?? .standard
        supportFolder = Self.supportFolder(test); isTest = test != nil; isSilent = isTest && ProcessInfo.processInfo.environment["BENCH_PLAY"] == nil
        library = LibraryModel(auditioner: Auditioner(silent: isSilent), defaults: defaults)
        let known = defaults.string(forKey: "keyboard").flatMap(KeyboardModel.init), k = known ?? .pa5x
        keyboard = k; savedKeyboard = k; welcoming = known == nil; midiOn = !defaults.bool(forKey: "midiOff"); strums = !defaults.bool(forKey: "strumsOff"); playsSet = !defaults.bool(forKey: "setSoundsOff"); keptStyle = style
        library.cacheFile = supportFolder.map(LibraryModel.cacheFile(in:))
        library.onOpen = { [weak self] in self?.open($0, toLibrary: true) }
        library.onAdd = { [weak self] in self?.addFromLibrary($0, $1) }
        library.onDecision = { [weak self] in self?.objectWillChange.send() }
        library.onMessage = { [weak self] in self?.announce($0, $1, reveal: $2) }
        library.onTrouble = { [weak self] in self?.addBankTrouble($0, unread: $1, $2) ?? false }
    }
    func choose(_ k: KeyboardModel) { keyboard = k; defaults.set(k.rawValue, forKey: "keyboard"); copySoon() }
    /// Keeps the keyboard on show, so the question is not asked again.
    func endWelcome() { guard welcoming else { return }; welcoming = false; choose(keyboard) }
    func showWelcome() { welcoming = true }
    /// Something is open, so the first screen leads back to it and never calls it empty.
    var hasWork: Bool { projectURL != nil || hasSamples || style.hasNotes || isDirty || canUndo }
    /// True if there was text to apply, whether or not it made sense.
    @discardableResult func commitEdits() -> Bool { 
        let e = pendingEdit; pendingEdit = nil
        guard e?() == true else { return false }
        // The field may now belong to something else with the same value, so it must drop what was typed.
        fieldReset += 1
        return true
    }
    private func idleSoon() { DispatchQueue.main.async { self.becameIdle() } }
    private func becameIdle() {
        guard isIdle else { return }
        if !whenIdle.isEmpty { whenIdle.removeFirst()(); return becameIdle() }
        if !waitingFiles.isEmpty { let u = waitingFiles; waitingFiles = []; open(u) }
    }
    /// Nothing is running, and nobody is choosing from the list of styles.
    private var isIdle: Bool { !busy && styleChoice == nil && styleJob == nil && export == nil && !isAsking }
    var isAsking: Bool { asking > 0 }
    /// Files that Finder sends while a question or a file panel is up must not change what it is about.
    func whileAsking<T>(_ act: () -> T) -> T {
        asking += 1
        defer { asking -= 1; idleSoon() }
        return act()
    }
    func question(_ q: Question) -> Int { whileAsking { ask(q) } }

    /// Runs work on another thread with the window off. After Cancel nothing more happens, and a late result is thrown away.
    func run<T>(_ text: String, total: Int? = nil, canStop: Bool = false, _ work: @escaping @Sendable (Job) -> T, then: @escaping @MainActor (T) -> Void) {
        let job = Job()
        var ended = false
        progress = Progress(text: text, done: total.map { _ in 0 }, total: total, cancel: canStop ? { [weak self] in
            guard !ended else { return }
            ended = true; job.stop(); self?.progress = nil
        } : nil)
        Task {
            while !ended {
                try? await Task.sleep(for: .seconds(0.1))
                if !ended, total != nil, progress?.done != job.done { progress?.done = job.done }
            }
        }
        Task {
            let r = await Task.detached(priority: .userInitiated) { work(job) }.value
            guard !ended else { return }
            ended = true; progress = nil
            then(r)
        }
    }
    func afterWork(_ act: @escaping () -> Void) { if isIdle { act() } else { whenIdle.append(act) } }

    /// Starts everything that touches the system, once the window is up.
    func launch() {
        guard midi == nil else { return }
        midi = MIDIInput(onDevices: { [weak self] in self?.devices = $0 }, onNote: { [weak self] in self?.midiNote($0, $1) })
        midi?.start()
        copyDelay = 3
        // Still needed for someone who never pauses, and after a copy that failed.
        autosave = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.autosaveNow() } }
        loadShelf()
        offerRecovery()
        checkSafety()
    }
    /// Says at once if this copy of the app has no folder for its safety copies.
    func checkSafety() { if hasNoSafetyFolder { warnAboutSafety() } }
    private var hasNoSafetyFolder: Bool { recovery.map { !FileManager.default.fileExists(atPath: $0.url.deletingLastPathComponent().path) } ?? true }

    var current: Multisample { banks.indices.contains(bank) ? banks[bank] : Multisample(name: "") }
    var cv: ChordVariation? { style.parts[part] }
    var selectedZones: [Zone] { current.zones.filter { selection.contains($0.id) } }
    /// Process commands act on the selection, or on every sample the name filter shows when nothing is selected.
    var targetIDs: Set<UUID> { let s = Set(selectedZones.map(\.id)); return s.isEmpty ? Set(SampleTable.rows(current.zones, find: sampleFilter, order: []).map(\.id)) : s }
    var scope: String {
        let n = targetIDs.count
        if n == 0 { return "no samples" }
        if selectedZones.isEmpty, n < current.zones.count { return "the \(n) shown" }
        return n == current.zones.count ? (n == 1 ? "1 sample" : "all \(n) samples") : "\(n) selected"
    }
    /// The samples added last, if they are more than one, not selected already, and in the multisample on show.
    var newIDs: Set<UUID> { let n = added.intersection(current.zones.map(\.id)); return n.count > 1 && n != selection ? n : [] }
    func selectNew() { let n = newIDs; if !n.isEmpty { sampleFilter = ""; selection = n } }
    func selectFirst(of new: [Zone]) {
        added = Set(new.map(\.id))
        selection = Set(current.zones.filter { added.contains($0.id) }.prefix(1).map(\.id))
    }
    var hasSamples: Bool { banks.contains { !$0.zones.isEmpty } }
    var isDirty: Bool { revision != savedRevision || keyboard != savedKeyboard && (hasSamples || projectURL != nil || revision > 0) }

    // MARK: Editing and undo

    private func snapshot(_ name: String) -> Snapshot {
        Snapshot(banks: banks, bank: bank, selection: selection, style: style, part: part, track: track, workspace: workspace, revision: revision, name: name, set: setFolder, sounds: sounds)
    }
    private func commit(_ before: Snapshot, merge: String?) {
        let now = Date()
        // Typing in one field or dragging one slider is a single step; separate commands never are.
        if merge == nil || merge != lastMerge.key || now.timeIntervalSince(lastMerge.at) > 1.5 { undoStack.append(before) }
        lastMerge = (merge ?? "", now)
        redoStack = []
        lastRevision += 1; revision = lastRevision
        while undoStack.count > 200 { undoStack.removeFirst() }
        // Adding up every snapshot takes long with thousands of samples, and only new audio can make the total grow.
        if Self.audioDiffers(before.banks, banks) || before.sounds != sounds { trimHistory() }
    }
    /// Audio kept only for undo and redo.
    var historyLimit = 1_500_000_000
    /// Forgets the steps furthest from now. The next step either way always stays.
    private func trimHistory() {
        // Counted once and then subtracted, because hundreds of steps can go before the last user of a buffer does.
        let live = Self.buffers(banks + sounds.values)
        var users: [UnsafeRawPointer: Int] = [:], total = 0
        for s in undoStack + redoStack { for (p, n) in Self.buffers(s.banks + s.sounds.values) where live[p] == nil { if users[p] == nil { total += n }; users[p, default: 0] += 1 } }
        var undos = 0, redos = 0
        func forget(_ s: Snapshot) { for (p, n) in Self.buffers(s.banks + s.sounds.values) { if let k = users[p] { users[p] = k - 1; if k == 1 { total -= n } } } }
        while total > historyLimit {
            let u = undoStack.count - undos, r = redoStack.count - redos
            if u > 1, u >= r { forget(undoStack[undos]); undos += 1 } else if r > 1 { forget(redoStack[redos]); redos += 1 } else { break }
        }
        if undos > 0 { undoStack.removeFirst(undos) }
        if redos > 0 { redoStack.removeFirst(redos) }
    }
    private static func audioDiffers(_ a: [Multisample], _ b: [Multisample]) -> Bool {
        func start(_ c: [Float]) -> UnsafePointer<Float>? { c.withUnsafeBufferPointer(\.baseAddress) }
        guard a.count == b.count else { return true }
        return zip(a, b).contains { m, n in
            m.zones.count != n.zones.count || zip(m.zones, n.zones).contains { y, z in
                y.channels.count != z.channels.count || zip(y.channels, z.channels).contains { $0.count != $1.count || start($0) != start($1) }
            }
        }
    }
    /// Bytes of each audio buffer, once, however many samples share it.
    private static func buffers(_ b: [Multisample]) -> [UnsafeRawPointer: Int] {
        var d: [UnsafeRawPointer: Int] = [:]
        for m in b { for z in m.zones { for c in z.channels { c.withUnsafeBytes { p in if let a = p.baseAddress { d[a] = p.count } } } } }
        return d
    }
    /// Audio open now.
    var openBytes: Int { Self.buffers(banks + sounds.values).values.reduce(0, +) }
    var historyBytes: Int {
        let live = Set(Self.buffers(banks + sounds.values).keys)
        var old: [UnsafeRawPointer: Int] = [:]
        for s in undoStack + redoStack { old.merge(Self.buffers(s.banks + s.sounds.values)) { a, _ in a } }
        return old.filter { !live.contains($0.key) }.values.reduce(0, +)
    }

    func editBanks(_ name: String, merge: String? = nil, _ change: (inout [Multisample]) -> Void) { edit(name, merge: merge) { b, _ in change(&b) } }
    /// Changes samples and the style in one step, so that a track never plays something that undo has taken away.
    func edit(_ name: String, merge: String? = nil, refresh: Bool = true, _ change: (inout [Multisample], inout Style) -> Void) {
        commitEdits()
        let before = snapshot(name)
        var b = banks, s = style
        change(&b, &s)
        let keep = b == banks ? [] : identify(&b, after: banks, &s)
        if s != style { s.syncChordTables() }
        let hasNewStyle = s != style
        let hasNewBanks = b != banks
        if hasNewBanks { banks = b; bank = min(bank, max(0, banks.count - 1)) }
        if hasNewStyle { style = s }
        settleSounds(before: before.banks)
        // The same track can play a newer version of the same sound.
        guard hasNewStyle || hasNewBanks || sounds != before.sounds else { return }
        commit(before, merge: merge)
        shelve(keep)
        fetchOwnSounds()
        if hasNewStyle, refresh { refreshPlayback() }
    }
    func editSamples(_ name: String, merge: String? = nil, _ change: (inout Multisample) -> Void) {
        let i = bank
        editBanks(name, merge: merge) { if $0.indices.contains(i) { change(&$0[i]) } }
    }
    /// Finds samples by identity, never by position, so a late edit cannot land on the wrong one.
    func editZones(_ ids: Set<UUID>, _ name: String, merge: String? = nil, _ change: (inout Zone) -> Void) {
        editSamples(name, merge: merge) { m in for i in m.zones.indices where ids.contains(m.zones[i].id) { change(&m.zones[i]) } }
    }
    func editStyle(_ name: String, merge: String? = nil, refresh: Bool = true, _ change: (inout Style) -> Void) { edit(name, merge: merge, refresh: refresh) { _, s in change(&s) } }
    func editPart(_ name: String, merge: String? = nil, refresh: Bool = true, _ change: (inout ChordVariation) -> Void) {
        commitEdits()
        guard var c = style.parts[part] else { return }
        change(&c)
        editStyle(name, merge: merge.map { "\($0) \(part.marker)" }, refresh: refresh) { $0.parts[part] = c }
    }
    var undoTitle: String { libraryUndo ?? undoStack.last.map { "Undo \($0.name)" } ?? "Undo" }
    var redoTitle: String { redoStack.last.map { "Redo \($0.name)" } ?? "Redo" }
    /// In the Library the last decision about a sound comes first.
    var libraryUndo: String? { workspace == .library ? library.undoTitle : nil }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() {
        if libraryUndo != nil { return library.undoDecision() }
        guard !busy else { return }
        let before = revision
        // Text that means nothing changed nothing, so there is only the field to put right.
        if commitEdits(), revision == before { return }
        if let s = undoStack.popLast() { redoStack.append(snapshot(s.name)); restore(s) }
    }
    func redo() { guard !busy else { return }; commitEdits(); if let s = redoStack.popLast() { undoStack.append(snapshot(s.name)); restore(s) } }
    private func restore(_ s: Snapshot) {
        let audioChanges = Self.audioDiffers(s.banks, banks) || s.sounds != sounds
        // Show the workspace that changes, so nothing is undone out of sight.
        if s.banks != banks { workspace = s.style != style ? s.workspace : .samples } else if s.style != style { workspace = .styles }
        banks = s.banks; sounds = s.sounds; bank = s.bank; selection = s.selection; style = s.style; part = s.part; track = s.track; revision = s.revision
        if s.set != setFolder { useSet(s.set) }
        lastMerge = ("", .distantPast); fieldReset += 1
        if audioChanges { trimHistory() }
        shelveRestored(); fetchOwnSounds()
        refreshPlayback()
    }

    /// Gives a sound another id everywhere in this project, also in what undo and redo bring back. It is no step of its own, because undoing it
    /// would bring back the clash it ends, but the project has changed.
    func renameSound(_ id: UUID, to new: UUID) {
        func change(_ b: inout [Multisample], _ l: inout [UUID: Multisample], _ s: inout Style) {
            for i in b.indices where b[i].soundID == id { b[i].soundID = new }
            if var m = l.removeValue(forKey: id) { m.soundID = new; l[new] = m }
            if let o = (b.first { $0.soundID == new } ?? l[new])?.own { s.rename(own: id, to: o) }
        }
        func change(_ x: inout Snapshot) { change(&x.banks, &x.sounds, &x.style); lastRevision += 1; x.revision = lastRevision }
        for i in undoStack.indices { change(&undoStack[i]) }
        for i in redoStack.indices { change(&redoStack[i]) }
        var b = banks, l = sounds, s = style
        change(&b, &l, &s)
        banks = b; sounds = l
        if s != style { style = s }
        lastRevision += 1; revision = lastRevision
        fetchOwnSounds()
    }

    // MARK: Project

    private var project: Project { Project(banks: banks, style: style, model: keyboard, sounds: spareSounds) }

    /// Calls back with true once the current work is saved or the person chose to drop it, and false if they cancelled.
    func whenSafe(_ then: @escaping (Bool) -> Void) {
        // Otherwise notes could still arrive while the save runs, and be lost.
        if recording { stop() }
        commitEdits()
        guard isDirty else { return then(true) }
        switch question(.init(title: "Save the changes to “\(projectURL?.deletingPathExtension().lastPathComponent ?? "this project")”?",
                              text: "Your changes will be lost if you don't save them.", buttons: ["Save", "Cancel", "Don't Save"], destructive: 2)) {
        case 0: save(then: then)
        case 2: then(true)
        default: then(false)
        }
    }
    func newProject() {
        guard !busy else { return }
        whenSafe { [self] ok in
            guard ok else { return }
            replaceAll(Project(banks: [Multisample(name: Multisample.unnamed)], style: .template(), model: keyboard), url: nil)
        }
    }
    func replaceAll(_ p: Project, url: URL?, keepRecovery: Bool = false) {
        stop(); endWelcome()
        useSet(nil)
        // What this app wrote for another project says nothing about this one.
        own.versions = [:]
        banks = p.banks; sounds = Dictionary((p.sounds ?? []).compactMap { m in m.soundID.map { ($0, m) } }) { a, _ in a }; bank = 0; style = p.style; keyboard = p.model; savedKeyboard = p.model; projectURL = url; projectID = nil
        keptStyle = keepRecovery ? nil : p.style; opened += 1
        selection = Set(banks[0].zones.prefix(1).map(\.id)); added = []
        let parts = p.style.exportedParts
        part = parts.first ?? PartID(.variation, 1); track = firstTrack; muted = []; solo = nil
        // A warning nobody has read yet outlives the project, such as the one that no safety copies can be kept.
        undoStack = []; redoStack = []; keepOnlyWarnings()
        lastRevision += 1; revision = lastRevision; savedRevision = revision
        fetchOwnSounds()
        if !keepRecovery { removeRecovery() }
    }
    func save(as new: Bool = false, replacing: Bool = false, then: @escaping (Bool) -> Void = { _ in }) {
        guard !busy else { return then(false) }
        commitEdits()
        var target = projectURL
        if new || target == nil {
            guard let u = whileAsking(pickSaveURL) else { return then(false) }
            target = u
        }
        let url = target!, content = project, at = revision, known = projectID, isOurs = url == projectURL && !replacing
        run("Saving…") { _ in
            // Opening always gives an id, also for a project from a version that wrote none.
            Result { try content.save(to: url, expecting: !isOurs ? .any : known.map { .known($0) } ?? .unmarked) }
        } then: { [self] outcome in
            let id: UUID
            switch outcome {
            case .success(let x): id = x
            case .failure(is Project.ChangedOnDisk): return askAboutChange(url, then)
            case .failure(let e):
                // Unsaved work is at stake, so this one does interrupt.
                let q = Question(title: "The project could not be saved", text: "\(e.localizedDescription) Your work is still open. Save it somewhere else to keep it.", buttons: ["Save As…", "Cancel"])
                return question(q) == 0 ? save(as: true, then: then) : then(false)
            }
            projectID = id; projectURL = url; savedRevision = at; savedKeyboard = content.model; keptStyle = content.style
            remember(url)
            if !isDirty { removeRecovery() }
            then(true)
        }
    }
    /// Asks where to save. Tests put their answer here.
    lazy var pickSaveURL: @MainActor () -> URL? = { [unowned self] in
        let p = NSSavePanel()
        p.nameFieldStringValue = (projectURL?.deletingPathExtension().lastPathComponent ?? "My Project") + "." + Project.fileExtension
        p.allowedContentTypes = [UTType(filenameExtension: Project.fileExtension, conformingTo: .package) ?? .package]
        return p.runModal() == .OK ? p.url : nil
    }
    private func remember(_ url: URL) { if !isTest { NSDocumentController.shared.noteNewRecentDocumentURL(url) } }
    private func askAboutChange(_ url: URL, _ then: @escaping (Bool) -> Void) {
        switch question(.init(title: "“\(url.deletingPathExtension().lastPathComponent)” was changed by another copy of the app",
                              text: "Saving here would replace those changes with yours.", buttons: ["Save As…", "Cancel", "Replace"], destructive: 2)) {
        case 0: save(as: true, then: then)
        case 2: save(replacing: true, then: then)
        default: then(false)
        }
    }
    /// `others` are files that came with the project, and `left` counts more projects that did.
    private func openProject(_ url: URL, others: [URL] = [], left: Int = 0) {
        whenSafe { [self] ok in
            guard ok else { return }
            let name = url.deletingPathExtension().lastPathComponent
            run("Opening “\(name)”…", canStop: true) { _ in Result { try Project.open(url) } } then: { [self] r in
                var news = OpenReport(total: 1 + left, left: left, hasSpareProjects: left > 0)
                if left > 0 { news.problems.append("\(left) more \(left == 1 ? "project was" : "projects were") left out, because one project can be open at a time.") }
                switch r {
                case .success(let x):
                    // With audio missing, a save in place would delete for good what may only have failed to read.
                    let whole = x.warnings.isEmpty
                    replaceAll(x.project, url: whole ? url : nil); projectID = whole ? x.id : nil
                    if !hasSamples, !style.exportedParts.isEmpty { workspace = .styles }
                    remember(url)
                    news.project = name
                    if !whole { news.problems += x.warnings + ["“\(name)” was opened as an untitled copy, so the original file stays as it is."] }
                case .failure(let e):
                    news.failed += 1; news.problems.insert("The project “\(name)” can't be opened. \(e.localizedDescription)", at: 0)
                }
                if !news.problems.isEmpty { tell(news) }
                if !others.isEmpty { open(others, after: news) }
            }
        }
    }

    /// Set only for test runs, which must never see or replace the settings and the recovery copy of someone's real work.
    /// Unit tests always get a folder of their own, in a release build and without BENCH_SNAPSHOT too.
    private static var testFolder: String? {
        var asked: String?
        #if DEBUG
        asked = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"]
        #else
        if isUnitTest { asked = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] }
        #endif
        return asked ?? (isUnitTest ? FileManager.default.temporaryDirectory.appendingPathComponent("arranger-bench-tests-\(getpid())").path : nil)
    }
    private static func supportFolder(_ test: String?) -> URL? {
        if let test { return URL(fileURLWithPath: test) }
        return try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Arranger Bench", isDirectory: true)
    }
    private(set) lazy var recovery: RecoveryStore? = supportFolder.map { RecoveryStore(base: $0) }
    /// Seconds without an edit before the next safety copy. Nil, so never, until the app has started.
    var copyDelay: Double?
    private var lastCopy = 0.0
    private func copySoon() {
        guard let copyDelay else { return }
        // Only new audio is written, so most copies take a moment. After one that took long the next waits longer.
        let wait = min(max(copyDelay, lastCopy * 5), 30)
        if let soon { soon.fireDate = Date() + wait; return }
        soon = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            self.soon = nil
            // A copy that is being written looks again when it is done.
            if self.busy { self.copySoon() } else { self.autosaveNow() }
        } }
    }
    func autosaveNow() {
        guard isDirty, autosaved != (revision, keyboard), !autosaving, !busy else { return }
        // Said again once there is work to lose, because the first warning came before there was any.
        guard let recovery else { if !saidUnsafe { saidUnsafe = true; warnAboutSafety() }; return }
        let at = revision, model = keyboard, cleared = clears, start = Date()
        autosaving = true
        recovery.write(project) { ok in
            // A failed copy is tried again on the next tick. A copy dropped because the work was saved has not failed.
            Task { @MainActor in
                self.autosaving = false; self.lastCopy = -start.timeIntervalSinceNow
                if ok, self.revision != at || self.keyboard != model { self.copySoon() }
                if ok { self.autosaved = (at, model); self.failedCopies = 0; self.saidUnsafe = false } else if self.clears == cleared {
                    self.failedCopies += 1
                    if !self.saidUnsafe, self.failedCopies > 1 || self.hasNoSafetyFolder { self.saidUnsafe = true; self.warnAboutSafety() }
                }
            }
        }
    }
    private func warnAboutSafety() {
        announce("Safety copies can't be kept", ["If the app closes unexpectedly, unsaved work will be lost, so save often. The disk may be full, or the app's folder in Application Support may be locked."] + (recovery?.failure.map { [$0.localizedDescription] } ?? []))
    }
    private func removeRecovery() { autosaved = (-1, nil); clears += 1; recovery?.clear() }
    func offerRecovery() {
        guard let recovery else { return }
        // Older versions share one file and hold no lock, so it is only safe to take when none is running.
        let id = Bundle.main.bundleIdentifier
        if id == nil || NSRunningApplication.runningApplications(withBundleIdentifier: id!).allSatisfy({ $0 == .current }) { recovery.importLegacy() }
        // Files sent by Finder wait until the last question is answered.
        whileAsking {
            for o in recovery.orphans() {
                switch question(.init(title: "Restore unsaved work?", text: "Arranger Bench closed before your changes of \(o.date.formatted(date: .abbreviated, time: .shortened)) were saved.",
                                      buttons: ["Restore", "Ask Again Later", "Move to Trash"], destructive: 2)) {
                case 0: return restore(o, recovery)
                case 2: recovery.discard(o)
                default: continue
                }
            }
        }
    }
    func restore(_ o: RecoveryStore.Orphan, _ recovery: RecoveryStore) {
        do {
            let r = try Project.open(o.url)
            replaceAll(r.project, url: nil, keepRecovery: true)
            savedRevision = -1
            rescueSounds()
            if !hasSamples { workspace = .styles }
            if r.warnings.isEmpty { clears += 1; return recovery.adopt(o) }
            // What could be read is open and gets a safety copy of its own. The damaged original is kept, but not offered at every start.
            let kept = try? recovery.setAside(o)
            autosaveNow()
            announce("Restored, with problems", r.warnings + [kept.map { "The original was kept as “\($0.lastPathComponent)”." } ?? "The original could not be moved, so it will be offered again."], reveal: kept, warning: true)
        } catch {
            let kept = try? recovery.setAside(o)
            announce("The recovered work can't be opened", [error.localizedDescription] + (kept.map { ["It was kept as “\($0.lastPathComponent)”."] } ?? []), reveal: kept, warning: true)
        }
    }
    /// An export takes a while and is easily forgotten. False if it is to go on.
    func mayEndExport() -> Bool {
        guard library.work?.kind == .exporting else { return true }
        guard question(.init(title: "Stop the export and quit?", text: "Recordings are still being written. Those already written are complete.", buttons: ["Stop and Quit", "Cancel"])) == 0 else { return false }
        library.stopWork()
        // The file being written is finished or taken away, so that no half one is left.
        let end = Date() + 5
        while library.work?.kind == .exporting, Date() < end { RunLoop.main.run(until: Date() + 0.05) }
        return true
    }
    /// The app is really going away, with the person's consent.
    func finish() { finishShelf(); library.close(); samplePlayer.cleanUp(); recovery?.end() }

    // MARK: Opening

    nonisolated static let audioTypes = ["wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "mp3", "m4a"]
    nonisolated static let bankTypes = ["ksc", "kmp", "ksf", "sf2", "pcm", "pcg"]
    nonisolated static let styleTypes = ["mid", "midi", "kar", "sty", "stg", "prs", "sst", "bcs", "pcs", "fps", "pad", "pdc"]

    func openPanel() {
        guard !busy else { return }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = (Self.audioTypes + Self.bankTypes + Self.styleTypes + [Project.fileExtension]).compactMap { UTType(filenameExtension: $0) } + [.folder]
        p.message = "Choose a project, samples, a style, or a folder: a whole SET or KST folder, its PCM folder, or your own recordings."
        if whileAsking({ p.runModal() }) == .OK { open(p.urls) }
    }

    /// Asks for the files of a new sound. Tests put their answer here.
    lazy var pickSamples: @MainActor () -> [URL]? = {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.allowedContentTypes = (Self.audioTypes + ["ksf", "kmp", "ksc", "sf2"]).compactMap { UTType(filenameExtension: $0) } + [.folder]
        p.message = "Choose one or more recordings, a folder of them, a Korg KMP or KSC, or a SoundFont. They become a sound of your own."
        p.prompt = "Import"
        return p.runModal() == .OK ? p.urls : nil
    }

    /// What was found in the opened files, sorted by who reads it.
    struct Found: Sendable {
        /// Files of a Korg set. Its sample banks go to the Library.
        var korg = KorgFolder(), title = ""
        /// For the Samples workspace.
        var audio: [URL] = [], banks: [URL] = []
        /// From the headers of the recordings.
        var facts: [URL: AudioFiles.Facts] = [:]
        var styles: [URL] = [], skipped: [String] = []
        /// How many files `skipped` is about, and how many of them were only too many.
        var missed = 0, left = 0
        mutating func skip(_ why: String, files: Int = 1) { skipped.append(why); missed += files }
        /// Everything that was to be opened, readable or not. A set's banks are only offered where it holds styles.
        var count: Int { missed + styles.count + audio.count + banks.count + (styles.isEmpty ? korg.banks.count : 0) }
        /// The folder of the recordings, which is usually named after the instrument.
        var folder: String?
        var bankCount: String { "\(korg.banks.count) sample bank\(korg.banks.count == 1 ? "" : "s")" }
    }

    /// `toLibrary` when the Library asked: then its banks go first, and styles beside them are offered.
    func open(_ urls: [URL], toLibrary: Bool = false) { open(urls, toLibrary: toLibrary, after: nil) }
    /// `news` is about a project that came with the files.
    private func open(_ urls: [URL], toLibrary: Bool = false, after news: OpenReport?) {
        guard !urls.isEmpty else { return }
        guard isIdle else { waitingFiles += urls; return }
        commitEdits()
        let projects = urls.filter { $0.pathExtension.lowercased() == Project.fileExtension }
        if let p = projects.first { return openProject(p, others: urls.filter { !projects.contains($0) }, left: Set(projects).count - 1) }
        run(urls.count == 1 ? "Looking in “\(urls[0].lastPathComponent)”…" : "Looking through \(urls.count) files…", canStop: true) { _ in Self.look(in: urls) } then: { self.route($0, toLibrary: toLibrary, after: news) }
    }

    nonisolated static func look(in urls: [URL]) -> Found {
        let fm = FileManager.default, types = audioTypes + bankTypes + styleTypes
        func isFolder(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
        func type(_ u: URL) -> String { u.pathExtension.lowercased() }
        func inOrder(_ l: [URL]) -> [URL] { l.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending } }
        /// A PCM folder is named after the set it belongs to.
        func name(_ folder: URL) -> String {
            let f = folder.lastPathComponent.uppercased() == "PCM" && folder.pathComponents.count > 2 ? folder.deletingLastPathComponent() : folder
            return ["set", "kst"].contains(type(f)) ? f.deletingPathExtension().lastPathComponent : f.lastPathComponent
        }
        var out = Found()
        let gone = urls.filter { !fm.fileExists(atPath: $0.path) }, direct = Set(urls.map(\.standardizedFileURL))
        for u in gone { out.skip("“\(u.lastPathComponent)” can't be found. If it is on another drive, connect it first.") }
        out.korg = KorgFolder.scan(urls.filter { !gone.contains($0) })
        out.korg.banks = inOrder(out.korg.banks)
        if let u = out.korg.banks.first {
            let home = u.deletingLastPathComponent()
            out.title = urls.count > 1 || isFolder(urls[0]) ? name(urls.count == 1 ? urls[0] : home) : u.deletingPathExtension().lastPathComponent
            // The PCM folder alone was chosen, but the key map is in the folder beside it.
            let map = home.deletingLastPathComponent().appendingPathComponent("MULTISMP/RAM.KMP")
            if out.korg.keyMap == nil, home.lastPathComponent.uppercased() == "PCM", KorgFolder.kind(of: map) == .keyMap { out.korg.keyMap = map }
        }
        // The samples of a Korg multisample are read through its KMP or KSC, not one by one.
        let used = Korg.referenced(by: out.korg.other.filter { ["ksc", "kmp"].contains(type($0)) && !direct.contains($0.standardizedFileURL) })
        var rest: [URL] = []
        for u in out.korg.other {
            let given = direct.contains(u.standardizedFileURL), t = type(u)
            if types.contains(t), (try? fm.attributesOfItem(atPath: u.path)[.size] as? Int) == 0 { out.skip("“\(u.lastPathComponent)” is empty (0 bytes)."); continue }
            if types.contains(t), t != "pcg", t != "pcm" { if given || !used.contains(u.standardizedFileURL.path.lowercased()) { rest.append(u) } } else if t == "pcm" || t == "pcg" && given {
                out.skip("“\(u.lastPathComponent)” can't be read as a Korg \(t == "pcm" ? "sample" : "Sound") bank. Either it is damaged, or it is another kind of file with the same ending. If it came from the keyboard, copy it from there again.")
            } else if given { out.skip("“\(u.lastPathComponent)” is not a supported format.") }
        }
        rest = inOrder(rest)
        if rest.count > 2000 { out.skip("\((rest.count - 2000).formatted()) more files were left out. At most 2,000 can be opened at once.", files: rest.count - 2000); out.left = rest.count - 2000; rest = Array(rest.prefix(2000)) }
        out.styles = inOrder(out.korg.styles) + rest.filter { styleTypes.contains(type($0)) && !out.korg.pads.contains($0) } + inOrder(out.korg.pads)
        out.audio = rest.filter { (audioTypes + ["ksf"]).contains(type($0)) }
        out.banks = rest.filter { ["ksc", "kmp", "sf2"].contains(type($0)) }
        let recordings = out.audio.filter { type($0) != "ksf" }
        for (u, x) in zip(recordings, parallelMap(recordings) { AudioFiles.facts($0) }) { out.facts[u] = x }
        if urls.count == 1, isFolder(urls[0]) {
            let homes = Set(out.audio.map { $0.deletingLastPathComponent().lastPathComponent })
            out.folder = homes.count == 1 ? homes.first : urls[0].lastPathComponent
        }
        for u in out.korg.ignored where direct.contains(u.standardizedFileURL) { out.skip(type(u) == "pdc" ? "“\(u.lastPathComponent)” is a Pa5X pad, which this app cannot read yet." : "“\(u.lastPathComponent)” holds settings of the keyboard, which are of no use here.") }
        for u in out.korg.sounds where direct.contains(u.standardizedFileURL) { out.skip("“\(u.lastPathComponent)” holds Sounds. They only name what a style plays, so open the whole set folder instead.") }
        if out.korg.keyMap != nil, out.korg.banks.isEmpty, out.styles.isEmpty { out.skip("“\(out.korg.keyMap!.lastPathComponent)” says which keys play which recordings, and the recordings are in other files. Open the whole set folder.") }
        return out
    }
    func route(_ f: Found, toLibrary: Bool = false, after news: OpenReport? = nil) {
        let hasSamples = !f.audio.isEmpty || !f.banks.isEmpty
        var r = news ?? OpenReport()
        r.add(f)
        if news == nil, f.korg.banks.isEmpty, f.styles.isEmpty, !hasSamples {
            return announce("Nothing to open", f.skipped.isEmpty ? ["The folder holds no files that this app can read."] : f.skipped, warning: true)
        }
        if !f.styles.isEmpty, toLibrary, !f.korg.banks.isEmpty {
            showInLibrary(f)
            announce("This set also holds styles", f.skipped, warning: !f.skipped.isEmpty, action: .init(title: "Choose a Style…") { [weak self] in self?.findStyles(f, r) })
            return
        }
        if !f.styles.isEmpty {
            // A set's sample banks can take gigabytes, so they are offered, and do not open just because a style was wanted.
            return findStyles(f, r)
        }
        r.banks = f.korg.banks.count; keep(r)
        // Banks that were opened alone need no report. The Library itself says what is wrong with them.
        if !f.korg.banks.isEmpty { showInLibrary(f, report: hasSamples || r.total > r.banks ? r.id : nil) }
        if hasSamples { openSamples(f, r.id, beside: !f.korg.banks.isEmpty) } else if !f.skipped.isEmpty || news != nil && notice?.id == r.id { tell(r) }
    }
    /// Reading goes on in the background, so the window stays free.
    func showInLibrary(_ f: Found, report: UUID? = nil) { workspace = .library; library.open(f.korg, title: f.title, report: report) }
    private func libraryOffer(_ f: Found?) -> Notice.Action? {
        guard let f, !f.korg.banks.isEmpty else { return nil }
        return .init(title: "Show in Library") { [weak self] in self?.showInLibrary(f) }
    }

    var firstTrack: StyleTrack { StyleTrack.allCases.first { !(cv?.tracks[$0.rawValue].notes.isEmpty ?? true) } ?? .drum }

    private func findStyles(_ f: Found, _ news: OpenReport) {
        run("Reading styles…", total: f.styles.count, canStop: true) { Self.styleEntries(in: f, $0) } then: { [self] (r: (entries: [StyleChoice.Entry], problems: [String])) in
            var news = news
            news.failed += r.problems.count; news.problems += r.problems
            let set = f.korg.banks.isEmpty ? nil : f, hasSamples = !f.audio.isEmpty || !f.banks.isEmpty
            if r.entries.isEmpty { news.action = libraryOffer(set) }
            keep(news)
            if r.entries.count > 1 { styleChoice = StyleChoice(entries: r.entries, skipped: news.problems, set: set) } else if let e = r.entries.first { openStyle(e, set: set) } else if !hasSamples { tell(news) }
            // By then the style is open, or nobody wanted one.
            if hasSamples { afterWork { let r = self.reports.first { $0.id == news.id } ?? news; self.openSamples(f, r.id, beside: r.style != nil || r.project != nil || set != nil && self.workspace == .library) } }
        }
    }
    /// The styles and pads in some files, and what could not be read.
    nonisolated static func styleEntries(in f: Found, _ job: Job) -> (entries: [StyleChoice.Entry], problems: [String]) {
        let pads = Set(f.korg.pads)
        var entries: [StyleChoice.Entry] = [], problems: [String] = []
        for u in f.styles where !job.isStopped {
            do {
                let data = try Data(contentsOf: u), name = u.deletingPathExtension().lastPathComponent
                if data.prefix(4) == Data("MThd".utf8) || KorgTree.isTree(data) {
                    entries.append(.init(url: u, index: nil, name: name, isPad: pads.contains(u)))
                    // One style on its own also offers the Pads it brings along. In a whole set they would bury the styles.
                    if f.styles.count == 1, let t = try? KorgTree(data) {
                        let inside = t.pads(), silent = inside.filter { !$0.style.parts.isEmpty && !$0.style.hasNotes }.map { "“\($0.style.name)”" }
                        entries += inside.enumerated().filter { $0.element.style.hasNotes }.map { .init(url: u, index: $0.offset, name: $0.element.style.name, isPad: true) }
                        for p in inside where p.style.parts.isEmpty { problems.append("Pad “\(p.style.name)”: \(p.notes.first ?? "This pad could not be read.")") }
                        if !silent.isEmpty { problems.append("\(silent.count) pad\(silent.count == 1 ? " has" : "s have") no notes: \(silent.joined(separator: ", ")).") }
                    }
                } else if pads.contains(u) || u.pathExtension.lowercased() == "pad" {
                    entries += try KorgSet.padNames(data).enumerated().map { .init(url: u, index: $0.offset, name: $0.element, isPad: true) }
                } else if !KorgSet.isContainer(data) {
                    let isMIDI = ["mid", "midi", "kar"].contains(u.pathExtension.lowercased())
                    throw FormatError("This is not a \(isMIDI ? "MIDI file" : "style this app can read"). Either it is damaged, or it is another kind of file with the same ending.")
                } else { entries += try KorgSet.styleNames(data).enumerated().map { .init(url: u, index: $0.offset, name: $0.element) } }
            } catch { problems.append(error.naming(u)) }
            job.step()
        }
        for i in entries.indices { entries[i].sounds = f.korg.sounds }
        return (entries, problems)
    }
    /// A project holds one style, so an edited one is offered for saving before another takes its place.
    func openStyle(_ e: StyleChoice.Entry, set: Found? = nil) {
        commitEdits()
        if style != keptStyle, style.hasNotes { whenSafe { ok in if ok { self.readStyle(e, set) } } } else { readStyle(e, set) }
    }
    /// Reads one style or pad. A bank's own bytes and the names of its set's sounds come along.
    nonisolated static func load(_ e: StyleChoice.Entry) throws -> (style: Style, notes: [String]) {
        func read() throws -> (style: Style, notes: [String]) {
            let data = try Data(contentsOf: e.url)
            guard let i = e.index else {
                if KorgTree.isTree(data) { return try KorgTree(data).style() }
                let m = try Style.read(data, name: e.name)
                return (m.style, m.notes)
            }
            let all = try KorgTree.isTree(data) ? KorgTree(data).pads() : e.isPad ? KorgSet.readPads(data) : KorgSet.readStyles(data)
            guard all.indices.contains(i), !all[i].style.parts.isEmpty else {
                throw FormatError(all.indices.contains(i) ? all[i].notes.first ?? "The style is damaged." : "The file changed on disk.")
            }
            var x = all[i]
            // A bank that can't be written back can still be opened and edited.
            if !e.isPad { x.style.korg = try? KorgStyleSource(bank: data, file: e.url.lastPathComponent, index: i) }
            return x
        }
        var x = try read()
        if !e.sounds.isEmpty { x.style.nameSounds(from: KorgSetIndex(soundBanks: e.sounds)) }
        return x
    }
    private func readStyle(_ e: StyleChoice.Entry, _ set: Found?) {
        run("Opening “\(e.name)”…", canStop: true) { _ in Result { try Self.load(e) } } then: { [self] r in
            switch r {
            case .success(let x):
                var s = x.style
                s.fileNotes = x.notes
                let old = !style.hasNotes ? [] : ["This took the place of “\(style.name)”, because a project holds one style. Undo brings it back. To keep both, use Save As for this one."]
                show(s, notes: (s.tempoUnknown == true ? [Style.noTempoNote] : []) + x.notes, aside: old, set: set, in: reports.last)
            case .failure(let error): 
                var r = reports.last ?? OpenReport(total: 1)
                r.badStyle = e.name; r.failed += 1; r.problems.insert(r.total > 1 ? "“\(e.name)”: \(error.localizedDescription)" : error.localizedDescription, at: 0); r.action = libraryOffer(set)
                tell(r)
            }
        }
    }
    /// `aside` is worth saying, but nothing is wrong.
    func show(_ s: Style, notes: [String], aside: [String] = [], set: Found? = nil, in report: OpenReport? = nil) {
        stop(); endWelcome()
        editStyle("Open Style", refresh: false) { $0 = s }
        useSet(set?.korg)
        part = s.exportedParts.first ?? s.parts.keys.sorted().first ?? PartID(.variation, 1)
        track = firstTrack; muted = []; solo = nil; workspace = .styles
        keptStyle = s; opened += 1
        let offer = libraryOffer(set), more = set.map { ["The set also holds \($0.bankCount)."] } ?? []
        let list = checks, line = Style.summary(list, strums: strums), serious = !notes.isEmpty || list.contains { $0.kind.needsALook || $0.kind == .sounds || $0.kind == .unknown }
        let checklist = line == nil ? nil : Notice.Action(title: "Show Checklist") { UserDefaults.standard.set(true, forKey: "showChecklist") }
        var r = report ?? OpenReport(total: 1)
        r.style = s.name; r.styleLine = line; r.isSerious = serious; r.action = offer ?? checklist
        r.problems = keyboard.openingNotes(notes) + r.problems; r.aside += aside + more
        guard serious || line != nil || !r.problems.isEmpty || !r.aside.isEmpty || offer != nil else { return keep(r) }
        tell(r)
    }

    /// Longer than this is hardly a sample, so it opens only if the person says so.
    nonisolated static let longSeconds = 300.0
    /// The recordings to open, and what to say about the others. Nil if the person thought better of it.
    private func askAboutLong(_ f: Found) -> (audio: [URL], left: [String])? {
        let long = f.audio.filter { u in f.facts[u].map { $0.canOpen && $0.seconds > Self.longSeconds } ?? false }
        guard let first = long.first else { return (f.audio, []) }
        func minutes(_ u: URL) -> String { "\(Int((f.facts[u]!.seconds / 60).rounded())) minutes long" }
        let one = long.count == 1, size = ByteCountFormatter.string(fromByteCount: Int64(long.reduce(0) { $0 + f.facts[$1]!.bytes }), countStyle: .memory)
        let mixed = f.audio.count + f.banks.count > long.count, open = mixed ? "Open All" : "Open Anyway"
        let title = one ? "“\(first.lastPathComponent)” is \(minutes(first))" : "\(long.count) recordings are longer than \(Int(Self.longSeconds / 60)) minutes"
        let text = "\(one ? "It" : "Together they") would take about \(size) of memory, and twice that while opening. A Korg keyboard keeps at most about 24 seconds of a sample at 44.1 kHz, so \(one ? "this is" : "these are") best cut into single notes first."
        switch question(.init(title: title, text: text, buttons: mixed ? ["Leave \(one ? "It" : "Them") Out", open, "Cancel"] : ["Cancel", open])) {
        case 0 where mixed: return (f.audio.filter { !long.contains($0) }, long.map { "“\($0.lastPathComponent)” was left out, because it is \(minutes($0))." })
        case 1: return (f.audio, [])
        default: return nil
        }
    }
    /// Where imported samples go. With a target they become a sound of their own, and the track plays it at once.
    struct SoundTarget { var track: StyleTrack? }
    func openSamples(_ f: Found, _ id: UUID, beside: Bool = false, for target: SoundTarget? = nil) {
        let asked = f.audio.count + f.banks.count
        func change(_ edit: (inout OpenReport) -> Void) { if var r = reports.first(where: { $0.id == id }) { edit(&r); keep(r) } }
        change { $0.isReading = true }
        guard let (audio, left) = askAboutLong(f) else {
            change { $0.isUnsaid = $0.isUnsaid || beside }
            return endReading(id, unopened: asked)
        }
        let facts = f.facts
        if !beside, target?.track == nil { workspace = .samples }
        let files = audio.count + f.banks.count, room = openLimit - openBytes, isFirst = !self.hasSamples
        run("Reading and detecting pitch…", total: files, canStop: true) { Self.load(audio, f.banks, facts, room: room, isFirst: isFirst, $0) } then: { [self] r in
            var lines = r.warnings + left, aside: [String] = []
            // New files must not change what a track plays already.
            let inUse = target == nil && !r.zones.isEmpty && current.soundID.map(style.ownIDs.contains) == true, apart = target != nil || inUse, usedName = current.name, usedID = current.soundID
            let before = apart ? [] : current.zones
            var overflow: [Zone] = [], firstNew: UUID?, given = Given()
            edit("Add Samples") { b, s in
                if apart {
                    let new = Self.sounds(of: r.zones, named: f.folder, drums: target?.track?.isDrums == true)
                    let at = b.indices.contains(bank) && !b[bank].zones.isEmpty ? bank + 1 : b.count
                    b.insert(contentsOf: new, at: at)
                    b = b.filter { !$0.zones.isEmpty || $0.name != Multisample.unnamed } + r.sets
                    let first = (new + r.sets).first
                    firstNew = first?.zones.first?.id
                    if let t = target?.track, let i = b.firstIndex(where: { m in m.zones.contains { $0.id == firstNew } }) {
                        b[i].soundID = UUID(); b[i].soundVersion = UUID(); own.fresh.insert(b[i].soundID!)
                        given = give(b[i].own!, to: t, &s)
                    }
                    return
                }
                if !r.zones.isEmpty {
                    if let folder = f.folder, b[bank].zones.isEmpty, b[bank].name == Multisample.unnamed { b[bank].name = folder }
                    overflow = b[bank].add(r.zones)
                    Self.insert(overflow, named: "Added Samples", into: &b, at: bank + 1)
                }
                if !r.sets.isEmpty { b = b.filter { !$0.zones.isEmpty || $0.name != Multisample.unnamed } + r.sets }
            }
            if apart { if let i = banks.firstIndex(where: { m in m.zones.contains { $0.id == firstNew } }) { bank = i } } else if !r.sets.isEmpty { bank = banks.count - r.sets.count } else if !overflow.isEmpty, overflow.count == r.zones.count { bank += 1 }
            selectFirst(of: r.zones + r.sets.flatMap(\.zones))
            if !overflow.isEmpty { aside.append("\(before.isEmpty ? "" : "Your key map was left as it is. ")\(overflow.count) sample\(overflow.count == 1 ? "" : "s") found no free keys and went into “Added Samples”.") }
            if inUse { aside.append("They went into “\(current.name)”, because your style plays “\(usedName)” and that must not change unasked.") }
            let mystery = r.zones.filter { !$0.hasPitch }
            // The samples that began a multisample here, and became a kit because most of them have no pitch.
            let fresh = before.isEmpty ? r.zones : overflow, kit = Multisample.isKit(fresh) ? Set(fresh.map(\.id)) : []
            if !kit.isEmpty, fresh.contains(where: \.hasPitch) { lines.append(Self.kitLine(fresh)) }
            let loose = mystery.filter { !kit.contains($0.id) }
            tellAboutTakes(of: r.zones, &lines, &aside)
            if !loose.isEmpty, mystery.count < r.zones.count { lines.append(Self.unpitchedLine(loose, in: current)) }
            let doubtful = r.zones.filter { $0.detected?.isUncertain == true && !$0.rootFromFile && !kit.contains($0.id) }
            if !doubtful.isEmpty { lines.append("Check the root by ear for \(Self.names(doubtful, in: current)). The pitch was hard to read.") }
            let none = r.zones.isEmpty && r.sets.isEmpty
            if !none { endWelcome() }
            guard var news = reports.first(where: { $0.id == id }) else { return }
            news.isReading = false; news.isUnsaid = false
            news.failed += r.failed; news.left += left.count + r.left; news.samples = none ? 0 : files - r.failed - r.left
            // Reasons that are already there came first, but a reader looks for what is wrong with these files.
            news.problems = lines + news.problems; news.aside += aside
            if beside, !none, news.action == nil || news.style != nil && news.action?.title == "Show Checklist" { news.action = .init(title: "Show Samples") { [weak self] in self?.workspace = .samples } }
            if news.action == nil, inUse, let id = usedID { let ids = Set(r.zones.map(\.id)); news.action = .init(title: "Add to “\(usedName)”") { [weak self] in self?.move(ids, to: id) } }
            if news.action == nil, !crowded(r.zones).isEmpty { news.action = layers(for: r.zones) }
            if let t = target?.track, !none { track = t; news.aside.insert(given.isHere ? "\(t.title) plays “\(current.name)” now." : "“\(current.name)” is in Samples, but \(t.title) keeps its guitar here.", at: 0); news.aside += given.lines; if let a = given.action { news.action = a } }
            guard !news.problems.isEmpty || !news.aside.isEmpty || beside else { return keep(news) }
            tell(news)
        }
        // Comes after the above, or alone if reading was cancelled.
        afterWork { [weak self] in self?.endReading(id, unopened: asked) }
    }
    /// Puts samples that found no key into multisamples of their own.
    static func insert(_ zones: [Zone], named name: String, into b: inout [Multisample], at: Int, byName: Bool = true) {
        var rest = zones, i = 0
        while !rest.isEmpty {
            var m = Multisample(name: i == 0 ? name : "\(name) \(i + 1)")
            rest = m.add(rest, byName: byName)
            b.insert(m, at: at + i); i += 1
        }
    }
    /// Of these samples, the roots they share with others although only one can lie on that key.
    private func crowded(_ zones: [Zone]) -> [Int] { let new = Set(zones.map(\.id)); return current.crowdedRoots.filter { r in current.zones.contains { $0.root == r && new.contains($0.id) } } }
    /// Makes the layers where these samples are, even if another multisample is on screen by then.
    private func layers(for zones: [Zone]) -> Notice.Action {
        let ids = Set(crowded(zones).flatMap { r in current.zones.filter { $0.root == r }.map(\.id) })
        return .init(title: "Make Velocity Layers") { [weak self] in
            guard let self, let at = banks.firstIndex(where: { $0.zones.contains { ids.contains($0.id) } }) else { return }
            if bank != at { commitEdits(); bank = at; selectFirst(of: banks[at].zones.filter { ids.contains($0.id) }) }
            workspace = .samples; layerByLoudness()
        }
    }
    /// Several recordings of one note: layers if their names say how hard they were played, and otherwise a warning.
    private func tellAboutTakes(of zones: [Zone], _ lines: inout [String], _ aside: inout [String]) {
        let new = Set(zones.map(\.id)), mine = current.zones.filter { new.contains($0.id) }
        let made = Multisample.takes(mine, drums: true).filter { g in g.allSatisfy { $0.low == g[0].low } && zip(g, g.dropFirst()).allSatisfy { $0.velHigh < $1.velLow } }.count
        if made > 0 { aside.append("By their names, \(made == 1 ? "one note has" : "\(made) notes have") soft and loud recordings. They became velocity layers.") }
        let r = crowded(zones)
        guard !r.isEmpty else { return }
        lines.append("\(r.count == 1 ? "\(noteName(r[0])) has" : "\(r.count) notes have") more than one recording: \(r.prefix(8).map { k in "\(noteName(k)) (\(current.zones.count { $0.root == k }))" }.joined(separator: ", "))\(r.count > 8 ? " and \(r.count - 8) more" : ""). Only one can play on its own key. The others are on keys beside it, where they sound wrong, or are not heard at all. If they are soft and loud recordings, make velocity layers of them.")
    }
    /// For a mixed batch in which most samples have no pitch.
    static func kitLine(_ zones: [Zone]) -> String {
        // A kick or a tom can seem to have a pitch, so only the sure ones are named.
        let pitched = zones.filter { $0.rootFromFile || $0.detected?.isUncertain == false }, one = pitched.count == 1
        let what = "Most of these \(zones.count) samples have no clear pitch, so all were laid out as a drum kit: each at its own pitch on a key of its own."
        if Multisample.isNamedAsKit(zones), !Multisample.isMostlyUnpitched(zones) { return "By their names these are drums, so they were laid out as a drum kit: each at its own pitch, on the key a General MIDI kit has it on. If they are notes after all, select them all, choose Detect Pitch, and then Map > Auto Map by Root Key." }
        return pitched.isEmpty ? what : what + " \(names(pitched)) \(one ? "has" : "have") a pitch. To play \(one ? "it" : "them") as notes, open \(one ? "it" : "them") in a multisample of \(one ? "its" : "their") own."
    }
    static func unpitchedLine(_ zones: [Zone], in made: Multisample) -> String {
        let ids = Set(zones.map(\.id)).intersection(made.parked), aside = made.zones.filter { ids.contains($0.id) }, one = zones.count == 1
        let place = aside.count < zones.count ? "" : aside.count == 1 ? " It was put on \(noteName(aside[0].low)), away from the other notes." : " They were put on keys of their own, away from the other notes: \(aside.prefix(8).map { noteName($0.low) }.joined(separator: ", "))\(aside.count > 8 ? " and \(aside.count - 8) more" : "")."
        return "No clear pitch in \(names(zones, in: made)).\(place) If \(one ? "it" : "one of them") is a note, set its root key by hand and choose Map > Auto Map by Root Key."
    }
    /// Named as the list of samples shows them, if they are in the multisample on screen.
    private static func names(_ z: [Zone], in made: Multisample? = nil) -> String {
        let shown = Multisample(name: "", zones: z).distinctNames().merging(made?.distinctNames() ?? [:]) { $1 }
        return z.prefix(8).map { "“\(shown[$0.id] ?? $0.name)”" }.joined(separator: ", ") + (z.count > 8 ? " and \(z.count - 8) more" : "")
    }

    /// Audio open at once, in bytes. What is already open counts.
    var openLimit = 3 << 30
    nonisolated private static func load(_ audio: [URL], _ bankFiles: [URL], _ facts: [URL: AudioFiles.Facts], room: Int, isFirst: Bool, _ job: Job) -> (zones: [Zone], sets: [Multisample], warnings: [String], failed: Int, left: Int) {
        var warnings: [String] = [], sets: [Multisample] = [], failed = 0, over = 0
        // Checked before decoding: a folder of songs would otherwise fill all memory at once.
        var room = room
        for u in bankFiles where !job.isStopped {
            defer { job.step() }
            func size(_ path: String) -> Int { (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0 }
            let isFont = u.pathExtension.lowercased() == "sf2"
            // 16-bit audio takes twice the room once it is open.
            let parts = isFont ? [u.path] : Korg.referenced(by: [u])
            let need = parts.union(Korg.referenced(by: parts.map { URL(fileURLWithPath: $0) }.filter { $0.pathExtension == "kmp" })).reduce(0) { $0 + size($1) * 2 }
            guard need <= room else { over += 1; continue }
            do {
                let n = sets.count
                switch u.pathExtension.lowercased() {
                case "ksc": let x = try Korg.readKSC(u); sets += x.multisamples; warnings += x.warnings
                case "kmp": let x = try Korg.readKMP(u); sets.append(x.multisample); warnings += x.warnings
                default: sets += try SoundFont.read(try Data(contentsOf: u))
                }
                room -= sets[n...].reduce(0) { $0 + $1.sampleBytes * 2 }
            } catch { failed += 1; warnings.append(error.naming(u)) }
        }
        var fits: [URL] = []
        for u in audio { let n = facts[u]?.bytes ?? AudioFiles.decodedBytes(u); if n <= room { room -= n; fits.append(u) } else { over += 1; job.step() } }
        if over > 0 { warnings.append("\(over) file\(over == 1 ? " was" : "s were") left out, because more than 3 GB of audio\(isFirst ? "" : ", with what is already open,") is too much to have open at once.") }
        let results = parallelMap(fits) { u -> Result<Zone, Error> in
            Result {
                guard !job.isStopped else { throw CancellationError() }
                defer { job.step() }
                var z = u.pathExtension.lowercased() == "ksf" ? try Korg.readKSF(u) : try AudioFiles.read(u)
                z.detected = PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate)
                if !z.rootFromFile { z.applyDetectedPitch() }
                return z
            }
        }
        var zones: [Zone] = []
        for ((u, name), r) in zip(zip(fits, AudioFiles.names(for: fits)), results) { switch r { case .success(var z): if u.pathExtension.lowercased() != "ksf" { z.name = name }; zones.append(z); case .failure(let e): failed += 1; warnings.append(e.naming(u)) } }
        for ((u, name), r) in zip(zip(fits, AudioFiles.names(for: fits)), results) {
            guard case .success = r, let s = AudioFiles.shortfall(u) else { continue }
            func seconds(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(x < 10 ? 2 : 1)).locale(Locale(identifier: "en_US"))) }
            warnings.append("“\(name)” is incomplete. It holds \(seconds(s.held)) of the \(seconds(s.promised)) seconds it should have. Only that part was opened. Copy the file again from where it came from.")
        }
        for (u, r) in zip(fits, results) {
            guard let n = facts[u]?.channels, n > 2, case .success = r else { continue }
            warnings.append("“\(u.lastPathComponent)” has \(n) channels. Only the first two were opened, as left and right. To use others, save them as mono or stereo files first.")
        }
        return (zones, Korg.joinStereo(sets.filter { !$0.zones.isEmpty }), warnings, failed, over)
    }

    // MARK: Sample actions

    /// Applies a change to the target samples off the main thread. The closure returns a message when a sample was left alone.
    func process(_ name: String, _ status: String, failure: String = "Some samples were left unchanged",
                 _ change: @escaping @Sendable (inout Zone) -> String?) {
        guard !busy else { return }
        commitEdits()
        let ids = targetIDs, input = current.zones.filter { ids.contains($0.id) }
        guard !input.isEmpty else { return }
        run(status, total: input.count, canStop: true) { job in
            parallelMap(input) { z -> (Zone, String?) in
                guard !job.isStopped else { return (z, nil) }
                defer { job.step() }
                var z = z
                let m = change(&z)
                return (z, m)
            }
        } then: { [self] out in
            let done = Dictionary(out.map { ($0.0.id, $0.0) }) { a, _ in a }
            editSamples(name) { m in for i in m.zones.indices { if let z = done[m.zones[i].id] { m.zones[i] = z } } }
            let lines = out.compactMap(\.1)
            if !lines.isEmpty { announce(failure, lines, warning: true) }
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
            return announce("Nothing to match", ["Select at least two samples, or none to match them all."], warning: true)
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
        if !left.isEmpty { announce("More samples than keys", ["A keyboard map has 128 keys, so \(left.count) samples moved to a new multisample."], warning: false) }
    }
    func remove(_ ids: Set<UUID>) {
        editSamples(ids.count == 1 ? "Remove Sample" : "Remove Samples") { $0.zones.removeAll { ids.contains($0.id) } }
        selection.subtract(ids)
    }
    func addMultisample(copy: Bool) {
        commitEdits()
        var m = copy ? current : Multisample(name: Multisample.unnamed)
        if copy { m.name += " copy"; m.soundID = nil; m.soundVersion = nil; for i in m.zones.indices { m.zones[i].id = UUID() } }
        editBanks(copy ? "Duplicate Multisample" : "New Multisample") { $0.insert(m, at: bank + 1) }
        bank += 1; selection = Set(current.zones.prefix(1).map(\.id))
    }
    func removeMultisample() {
        editBanks("Delete Multisample") { $0.remove(at: bank); if $0.isEmpty { $0 = [Multisample(name: Multisample.unnamed)] } }
        selection = Set(current.zones.prefix(1).map(\.id))
    }
    /// Plays a key of the multisample on screen, or of another one.
    func noteOn(_ key: Int, velocity: Int = 100, in other: Multisample? = nil) {
        guard other != nil || hasSamples else { return }
        heldKeys.insert(key)
        guard !isSilent else { return }
        library.auditioner.stop()
        samplePlayer.on(key, velocity: velocity, in: other ?? current, done: audioReply { _ in })
    }
    func noteOff(_ key: Int) { heldKeys.remove(key); if !isSilent { samplePlayer.off(key) } }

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
    /// The style as the preview plays it, on the chosen chord and with the strum. Never saved or exported.
    var heardStyle: Style {
        let written = chordType == Style.previewChords[0], s = written ? style : style.following(root: chordRoot, type: chordType, part: part)
        return strums ? s.strumming(part, on: written ? nil : SourceChord(root: chordRoot, type: chordType)) : s
    }
    /// Something in this section is played as a strum.
    var hasStrumming: Bool { style.hasStrumming(part) }
    /// The tracks of this section that play with the set's recordings.
    var setTracks: [Int: SetSounds.Instrument] {
        guard playsSet, setSounds != nil, let cv else { return [:] }
        return fromSet.sounds.filter { i, _ in
            guard cv.tracks[i].own == nil, let w = fromSet.wishes[i], let a = SetSounds.address(cv.tracks[i]) else { return false }
            return w.address == a && w.name == style.soundName(a)
        }
    }
    private func useSet(_ folder: KorgFolder?) { soundTask?.cancel(); fromSet = FromSet(); setFolder = folder; setSounds = folder.flatMap { SetSounds($0) } }
    /// Reads what the section needs. The loop starts with the Mac's sounds and changes over when the others are there.
    private func fetchSounds() {
        let heard = heardStyle
        guard playsSet, let setSounds, let cv = heard.parts[part] else { return }
        var wishes: [Int: FromSet.Wish] = [:]
        for (i, t) in cv.tracks.enumerated() { if t.own == nil, let a = SetSounds.address(t), !t.notes.isEmpty { wishes[i] = .init(address: a, name: heard.soundName(a), keys: Set(t.notes.map(\.key))) } }
        guard wishes != fromSet.wishes || fromSet.trouble != nil else { return }
        soundTask?.cancel()
        soundTask = Task { [weak self, part] in
            let r: Result<([Int: SetSounds.Instrument], SetSounds.Unread), Error>
            do { r = .success((try await setSounds.instruments(for: heard, part: part), try await setSounds.unread(for: heard, part: part))) } catch { r = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            let old = self.setTracks
            switch r {
            case .success(let (s, u)): self.fromSet = FromSet(wishes: wishes, sounds: s, unread: u)
            case .failure(let e): self.fromSet = FromSet(trouble: e.localizedDescription)
            }
            guard self.setTracks != old else { return }
            if self.recording { self.wantsRefresh = true } else { self.refreshPlayback() }
        }
    }
    private func startStyle() {
        fetchSounds()
        guard !isSilent else { return }
        stylePlayer.play(heardStyle, part: part, muted: effectiveMutes, click: click || recording, sounds: setTracks.merging(ownTracks) { $1 }, done: audioReply { $0.stop() })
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

    /// A note from the Mac's keyboard. It goes where one from a MIDI keyboard goes, and in the Library it plays the chosen recording.
    func typedNote(_ key: Int, _ velocity: Int) {
        midiNote(key, velocity, typed: true)
        // After the note, because the first one starts the sound that the wheels act on.
        if velocity > 0, workspace == .styles { turnWheels(for: track) }
    }
    func typedWheels(bend: Int, modulation: Int) {
        guard !isSilent else { return }
        samplePlayer.wheels(bend: bend, modulation: modulation)
        if workspace == .styles || wheelTrack != nil { turnWheels(for: track) }
    }
    private func turnWheels(for t: StyleTrack) {
        let w = typing.state
        guard !isSilent, wheelTrack != nil || w.bend != 0 || w.modulation != 0 else { return }
        if let old = wheelTrack, old != t { stylePlayer.wheels(bend: 0, modulation: 0, track: old) }
        stylePlayer.wheels(bend: w.bend, modulation: w.modulation, track: t)
        wheelTrack = w.bend == 0 && w.modulation == 0 ? nil : t
    }

    func midiNote(_ key: Int, _ velocity: Int, typed: Bool = false) {
        guard midiOn || typed || velocity == 0 else { return }
        let from = velocity > 0 ? (workspace: workspace, track: track) : pressed[key] ?? (workspace: workspace, track: track)
        pressed[key] = velocity > 0 ? from : nil
        // The Library has no keys on screen, so only the typed ones play there. The track behind it must not sound.
        if from.workspace == .library {
            if velocity == 0 { if heldKeys.contains(key) { noteOff(key) } } else if typed, let z = library.focus?.zone { noteOn(key, velocity: velocity, in: z.onAllKeys) } else { pressed[key] = nil }
            return
        }
        if from.workspace == .samples {
            if velocity > 0 { noteOn(key, velocity: velocity) } else { noteOff(key) }
            return
        }
        if velocity > 0 { heldKeys.insert(key) } else { heldKeys.remove(key) }
        // A key that is a strumming command sounds as a wrong low note on the Mac.
        let commands = cv?.tracks[from.track.rawValue].isGuitar == true && !GuitarMode.melody.contains(key)
        if !isSilent, !commands { stylePlayer.live(key, velocity: velocity, track: from.track, program: cv?.tracks[from.track.rawValue].program) }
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
            guard audioAnswered < ticket, !deviceWarned else { return }
            onError(self); deviceWarned = true
            announce("The sound device isn't responding", [
                "Editing and exporting still work. Pick another output in System Settings > Sound, or unplug and reconnect the device, then save and reopen the app."], warning: true)
        }
        return { error in
            Task { @MainActor in
                self.audioAnswered = max(self.audioAnswered, ticket); self.deviceWarned = false
                if let error { onError(self); self.fail("Can't play", error) }
            }
        }
    }

    var canExport: Bool { switch workspace { case .library: false; case .samples: hasSamples; case .styles: !style.exportedParts.isEmpty } }
    func showTestKit() { guard !busy, export == nil else { return }; commitEdits(); export = .testKit }
    func showExport() { guard !busy, canExport else { return }; commitEdits(); export = workspace == .samples ? .samples : .style }
    /// Writes the chord variation on screen as a MIDI file of its own.
    func exportPart() {
        guard !busy, workspace == .styles else { return }
        commitEdits()
        guard let cv else { return }
        let end = cv.length(style.ppq), late = cv.tracks.reduce(0) { $0 + $1.notes.filter { $0.tick >= end }.count }, name = "\(part.title), chord variation \(part.cv)"
        guard style.exportedParts.contains(part) else {
            return announce("\(name) was not exported", [late == 0 ? "It has no notes." : "All of its notes (\(late)) lie past the last bar, so the file would be silent and would replace the section on the keyboard with silence. Add bars to bring the notes back."], warning: true)
        }
        guard let u = whileAsking(pickPartURL) else { return }
        do {
            let x = try style.partExport(part, for: keyboard)
            try x.data.write(to: u, options: .atomic)
            Companion.remove(for: u)
            let lost = late == 0 ? [] : ["\(late) note\(late == 1 ? "" : "s") past the last bar \(late == 1 ? "was" : "were") left out."]
            let mine = style.ownSoundNotes([part])
            announce("Exported “\(u.lastPathComponent)”", lost + mine + x.steps.enumerated().map { "\($0 + 1). \($1)" }, summary: x.warning, reveal: u, warning: late > 0 || x.warning != nil || !mine.isEmpty)
        } catch { fail("Export failed", error) }
    }
    /// Asks where to write one chord variation. Tests put their answer here.
    lazy var pickPartURL: @MainActor () -> URL? = { [unowned self] in
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(SamplePlan.clean(style.name)) \(part.marker).mid"
        return p.runModal() == .OK ? p.url : nil
    }

    // MARK: Style commands of the menu bar

    /// The section before or after this one, as the sidebar lists them.
    func stepSection(_ by: Int) {
        let all = PartID.Element.allCases.flatMap { e in (1...e.count).map { PartID(e, $0) } }
        guard let i = all.firstIndex(of: PartID(part.element, part.number)), all.indices.contains(i + by) else { return }
        select(PartID(all[i + by].element, all[i + by].number, min(part.cv, all[i + by].element.chordVariations)))
    }
    /// The current track holds Guitar Mode commands. Each key is a command of its own, so transposing would mix them up.
    var isGuitarTrack: Bool { cv?.tracks[track.rawValue].isGuitar == true }
    /// Whether there are commands to mix up, here or in any section. A guitar track without notes has none.
    func holdsCommands(everywhere: Bool) -> Bool { everywhere ? style.parts.values.contains { $0.tracks[track.rawValue].isGuitar && !$0.tracks[track.rawValue].notes.isEmpty } : isGuitarTrack }
    /// Moves the notes that stay on the keyboard. Sections with commands stay as they are.
    func shiftTrack(_ by: Int, everywhere: Bool) {
        editTrack("Transpose", everywhere: everywhere, commands: false) { for i in $0.indices where (0...127).contains($0[i].key + by) { $0[i].key += by } }
    }
    func transposeTrack(_ by: Int) {
        guard !isGuitarTrack else { return }
        editTrack("Transpose", everywhere: false) { n in
            // All or nothing, so that the notes keep their distances.
            if n.allSatisfy({ (0...127).contains($0.key + by) }) { for i in n.indices { n[i].key += by } }
        }
    }

    // MARK: From the Library

    /// Adds recordings from the Library as one undo step, then shows the Samples workspace.
    /// Zones that come with key ranges, as from a key map, keep them. Others are mapped here.
    func addFromLibrary(_ zones: [Zone], _ request: AddRequest) {
        guard !zones.isEmpty else { return }
        guard isIdle else { return afterWork { self.addFromLibrary(zones, request) } }
        // 16-bit size, as the Library shows it.
        let size = zones.reduce(0) { $0 + $1.frames * $1.channels.count * 2 }
        guard size <= 500_000_000 else {
            return announce("Too much audio for one multisample", ["You chose \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)), and the limit is 500 MB. Choose fewer recordings, or export them as WAV instead."], warning: true)
        }
        guard openBytes + size * 2 <= openLimit else {
            return announce("Too much audio is open", ["With these recordings, more than 3 GB would be open at once. Remove samples you no longer need, or save this project and start another."], warning: true)
        }
        // Fresh identities, because the same recording can be added twice.
        let new = zones.map { z -> Zone in var z = z; z.id = UUID(); return z }, maps = Self.maps(in: new)
        // The Library may not have listened for the pitch yet.
        guard request.place != .newDrumKit, maps == nil, new.allSatisfy({ $0.detected == nil && !$0.rootFromFile }) else { return place(new, request, maps) }
        run("Detecting pitch…", total: new.count, canStop: true) { job in
            parallelMap(new) { z -> Zone in
                guard !job.isStopped else { return z }
                defer { job.step() }
                var z = z
                z.detected = PitchDetector.detect(z.forAnalysis, sampleRate: z.sampleRate); z.applyDetectedPitch()
                return z
            }
        } then: { self.place($0, request, nil) }
    }
    private static func clash(_ a: Zone, _ b: Zone) -> Bool { a.low <= b.high && b.low <= a.high && a.velLow <= b.velHigh && b.velLow <= a.velHigh }
    /// The key maps that the zones bring along, or nil if they have to be mapped here.
    /// The Library lays out parts of 128 and hands them over as one list, so a zone that would sound together with an earlier one starts the next map.
    private static func maps(in zones: [Zone]) -> [[Zone]]? {
        // One zone over the whole keyboard among others has not been given keys.
        guard zones.allSatisfy({ $0.low != 0 || $0.high != 127 || $0.velLow != 1 || $0.velHigh != 127 }) else { return nil }
        var out: [[Zone]] = []
        for z in zones {
            if let i = out.firstIndex(where: { !$0.contains { clash($0, z) } }) { out[i].append(z) } else { out.append([z]) }
            // Hardly any two fit beside each other, so this is no map.
            if out.count > (zones.count + 127) / 128 + 3 { return nil }
        }
        return out
    }
    /// Keys as this app gives them out itself, so other keys lose nothing.
    private static func isOwnLayout(_ zones: [Zone]) -> Bool {
        guard zones.allSatisfy({ $0.velLow == 1 && $0.velHigh == 127 }) else { return false }
        return Multisample(name: "", zones: zones).isAutoMapped || [true, false].contains { byName in
            var drums = Multisample(name: "", zones: zones)
            return drums.mapDrums(byName: byName).isEmpty && zip(drums.zones, zones).allSatisfy { $0.low == $1.low && $0.high == $1.high && $0.root == $1.root }
        }
    }
    private func place(_ zones: [Zone], _ request: AddRequest, _ maps: [[Zone]]?) {
        let given = request.name.trimmingCharacters(in: .whitespaces), name = given.isEmpty ? Multisample.unnamed : request.name
        var b = banks, at = bank, lines: [String] = []
        func many(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }
        func numbered(_ parts: [[Zone]], _ name: String) -> [Multisample] { parts.enumerated().map { Multisample(name: $0 == 0 ? name : "\(name) \($0 + 1)", zones: $1) } }
        /// Up to 128 to each, in the order chosen.
        func several() -> [Multisample] {
            numbered(stride(from: 0, to: zones.count, by: 128).map { Array(zones[$0..<min($0 + 128, zones.count)]) }, name).map {
                var m = Multisample(name: $0.name)
                if request.place == .newDrumKit { m.zones = $0.zones; m.mapDrums(byName: !request.isLoop) } else { _ = m.add($0.zones, byName: !request.isLoop) }
                return m
            }
        }
        /// More than one multisample is made only after asking.
        func agreed(_ new: [Multisample]) -> Bool {
            if new.count < 2 { return true }
            let why = new.allSatisfy { $0.zones.count <= 128 } && zones.count > 128 ? "A multisample holds up to 128 recordings, and you chose \(zones.count)." : "Some of the recordings have the same keys, and would sound together in one multisample."
            return question(.init(title: "Make \(new.count) multisamples?", text: why, buttons: ["Make \(new.count)", "Cancel"])) == 0
        }
        if request.place == .currentMultisample {
            let old = current
            if let maps, old.zones.isEmpty {
                let new = numbered(maps, old.name)
                guard agreed(new) else { return }
                b.replaceSubrange(at...at, with: new)
            } else if let maps, maps.count == 1, !zones.contains(where: { z in old.zones.contains { Self.clash($0, z) } }) {
                b[at].zones += zones
            } else if let maps, !maps.allSatisfy(Self.isOwnLayout) {
                // Its layers and keys belong together, so nothing of it is squeezed in between.
                let new = numbered(maps, given.isEmpty ? "\(old.name) 2" : request.name)
                guard agreed(new) else { return }
                b.insert(contentsOf: new, at: at + 1); at += 1
                lines.append("“\(old.name)” already uses some of the same keys. \(zones.count == 1 ? "The recording kept its" : "The \(zones.count) recordings kept their") own keys in “\(new[0].name)”\(new.count > 1 ? " and \(many(new.count - 1, "more multisample"))" : "").")
            } else {
                // A multisample made by adding has at most 128 samples, but one from a key map may already hold more.
                let room = max(0, 128 - old.zones.count), rest = b[at].add(Array(zones.prefix(room)), byName: !request.isLoop) + zones.dropFirst(room)
                if zones.count > room {
                    let more = (rest.count + 127) / 128
                    guard question(.init(title: "Make \(many(more, "more multisample"))?", text: "A multisample holds up to 128 recordings. “\(old.name)” has room for \(room), and you chose \(zones.count).", buttons: ["Make \(more) More", "Cancel"])) == 0 else { return }
                } else if !rest.isEmpty { lines.append("The key map of “\(old.name)” was left as it is. \(many(rest.count, "recording")) found no free keys and went into “\(old.name) 2”.") }
                Self.insert(rest, named: "\(old.name) 2", into: &b, at: at + 1, byName: !request.isLoop)
                if rest.count == zones.count { at += 1 }
            }
        } else {
            let new = maps.map { numbered($0, name) } ?? several()
            guard agreed(new) else { return }
            b = b.filter { !$0.zones.isEmpty || $0.name != Multisample.unnamed }
            at = b.count
            b += new
        }
        editBanks("Add from Library") { $0 = b }
        bank = at; selectFirst(of: zones); workspace = .samples
        let mystery = maps != nil || request.place == .newDrumKit ? [] : zones.filter { !$0.hasPitch }
        if !mystery.isEmpty, mystery.count < zones.count { lines.append(Multisample.isKit(zones) && (request.place != .currentMultisample || current.zones.count == zones.count) ? Self.kitLine(zones) : Self.unpitchedLine(mystery, in: current)) }
        var aside: [String] = []
        if maps == nil { tellAboutTakes(of: zones, &lines, &aside) }
        let offer = maps == nil && !crowded(zones).isEmpty ? layers(for: zones) : nil
        if !lines.isEmpty { announce("Added \(many(zones.count, "recording"))", lines + aside, warning: true, action: offer) } else if !aside.isEmpty { announce("Added \(many(zones.count, "recording"))", aside, warning: false) }
    }

    // MARK: News

    /// News that must not interrupt. News with nothing to show in Finder counts as a warning unless told otherwise.
    func announce(_ title: String, _ lines: [String] = [], summary: String? = nil, reveal: URL? = nil, warning: Bool? = nil, action: Notice.Action? = nil, id: UUID = UUID()) {
        var n = Notice(id: id, title: title, lines: lines, summary: summary, reveal: reveal, warning: warning, action: action)
        // Without this, news of a second file would wipe out the warnings about the first.
        if var old = notice {
            n.earlier = old.earlier
            old.earlier = []
            // The same message with more in it takes the place of the old one.
            if old.id != id, old.isWarning || old.action != nil { n.earlier.insert(old, at: 0) }
            n.earlier.removeAll { $0.id == id || $0.title == title && $0.lines == lines }
            n.older = old.older + max(0, n.earlier.count - Self.earlierLimit)
            n.earlier = Array(n.earlier.prefix(Self.earlierLimit))
        }
        notice = n
    }
    static let earlierLimit = 20
    /// Does what a message offers. Warnings stay, because the button says nothing about whether they were read.
    func act(on n: Notice) {
        guard let run = n.action?.run else { return }
        if var now = notice {
            if now.id == n.id { now.action = nil }
            for i in now.earlier.indices where now.earlier[i].id == n.id { now.earlier[i].action = nil }
            let isLatest = now.id == n.id
            notice = now
            if isLatest { keepOnlyWarnings() }
        }
        run()
    }
    /// Takes down news that asks for nothing.
    private func keepOnlyWarnings() {
        guard let now = notice else { return }
        var left = now.earlier.filter(\.isWarning)
        if now.isWarning { var n = now; n.earlier = left; notice = n; return }
        guard !left.isEmpty else { return notice = nil }
        var n = left.removeFirst(); n.earlier = left; n.older = now.older
        notice = n
    }
    func fail(_ title: String, _ error: Error) { announce(title, [error.localizedDescription], warning: true) }
    private func speak(_ n: Notice) { if !isTest { AccessibilityNotification.Announcement(([n.title] + (n.summary.map { [$0] } ?? Array(n.lines.prefix(1)))).joined(separator: ". ")).post() } }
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
