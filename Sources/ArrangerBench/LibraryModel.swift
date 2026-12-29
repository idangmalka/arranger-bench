import AppKit
import BenchCore
import SwiftUI

struct AddRequest {
    enum Place { case newMultisample, currentMultisample, newDrumKit }
    var place: Place, name: String
    /// The slices of a loop, which stay in their order.
    var isLoop = false
}

/// The open sample folder. Kept apart from `AppModel`, because every change there redraws all screens, and because nothing
/// here belongs to the project or to undo.
@MainActor final class LibraryModel: ObservableObject {
    enum State: Equatable { case empty, reading(done: Int, total: Int), ready, unavailable(String) }
    /// The recording in the preview: the row chosen last.
    struct Focus {
        var recording: Recording, zone: Zone? = nil, standing: LibraryAudio.Standing? = nil, peaks: [WaveformPeaks] = []
        /// Why it cannot be heard.
        var problem: String?
        /// Filled for a sound that needs a check. The one in use comes first, and it may be the only one.
        var answers: [LibraryAudio.Clip] = [], answer = 0
        /// The `id` of the zone that was played last. Loading a sound is not hearing it.
        var played: UUID?
        var isHeard: Bool { zone != nil && played == zone?.id }
        /// Some frames look as if a bit had been flipped. Only looked for in recordings that were never compressed.
        var mayBeDamaged = false
        /// The bank held a rate with one wrong bit.
        var isRateMended = false
        var certainty: KorgCompression.Certainty? { standing?.certainty }
        /// Counts the changes of audio, so that only a new waveform is drawn again.
        var version = 0
    }
    /// A longer job that the person started.
    struct Work {
        enum Kind { case reading, exporting }
        var text: String, done = 0, total: Int, kind = Kind.reading, isStopping = false
        /// In seconds, once it can be told.
        var left: Double?
        let id = UUID()
    }

    @Published private(set) var state = State.empty
    /// Rows chosen in the list. The rows themselves never go through SwiftUI.
    @Published private(set) var chosenCount = 0
    @Published private(set) var chosenSeconds = 0.0
    @Published private(set) var shownCount = 0
    /// How many of the chosen ones are on the list to check.
    @Published private(set) var chosenDoubts = 0
    @Published var focus: Focus?
    @Published private(set) var work: Work?
    @Published var proposal: LibraryProposal?
    @Published var export: LibraryExportRequest?
    @Published var search = "" { didSet { if search != oldValue { refilter(); announceCount() } } }
    @Published var filter = LibraryFilter() { didSet { if filter != oldValue { refilter(); announceCount() } } }
    /// The line that asks for the whole set. It goes away for good once dismissed for this folder.
    @Published private(set) var asksForSet = false
    /// What the list to check is about, above it. Folded away it stays so.
    @Published var explainsChecks: Bool { didSet { defaults.set(explainsChecks, forKey: "libraryExplainsChecks") } }
    @Published private(set) var title = ""
    private let defaults: UserDefaults
    @Published var loopOn: Bool { didSet { defaults.set(loopOn, forKey: "libraryLoop"); auditioner.setLooping(loopOn) } }

    let auditioner: Auditioner
    let side = LibrarySide()
    private(set) lazy var list = LibraryListController(self)
    private(set) lazy var sidebar = LibrarySidebarController(self)

    /// Set by `AppModel`. Receives recordings ready for a multisample.
    var onAdd: ((_ zones: [Zone], _ request: AddRequest) -> Void)?
    /// Set by `AppModel`. Shows a result or a warning.
    var onMessage: ((_ title: String, _ lines: [String], _ reveal: URL?) -> Void)?
    /// Hears of banks that could not be read, with the report that `open` was given. True if that report tells it.
    var onTrouble: ((_ report: UUID, _ unread: Int, _ lines: [String]) -> Bool)?
    private var reportID: UUID?
    /// May be set by `AppModel`: opens what the person picked here, styles and all. Without it only the banks are opened.
    var onOpen: (([URL]) -> Void)?

    private(set) var rows = LibraryRows(), library: BankLibrary?, keyMap: KorgKeyMap?
    private(set) var chosen: [Int32] = [], shown: [Int32] = []
    /// What the search says, and what the person has decided on top of it since the folder was opened.
    private var found: [SampleRef: LibraryAudio.Standing] = [:], decided: [SampleRef: LibraryAudio.Standing] = [:]
    /// Decisions that can be taken back, the last one at the end.
    @Published private(set) var decisions: [Decision] = [] { didSet { onDecision?() } }
    struct Decision { var recordings: [Recording], work: Task<LibraryAudio.Undo, Never> }
    /// Keeping and undoing run one after the other. What they touched is looked up again once the last one is through.
    private var job: Task<Void, Never>?, jobs = 0, touched = Set<SampleRef>()
    /// Nothing is being kept or taken back.
    var isSettled: Bool { touched.isEmpty }
    /// Compressed samples with the same audio, which share one decision whatever their names say.
    private var twins: [SampleRef: [SampleRef]] = [:]
    /// Set by `AppModel`, whose menu has the Undo command.
    var onDecision: (() -> Void)?
    private(set) var outlines: [SampleRef: [Int8]] = [:]
    var sort: (column: LibraryColumn, up: Bool)? { didSet { if isChecking { isSortedHere = true }; objectWillChange.send(); refilter() } }
    /// The list to check starts with the most doubtful ones, until a column is clicked there.
    private var isSortedHere = false
    var isChecking: Bool { side.places == [.check] }
    var isByDoubt: Bool { isChecking && !isSortedHere }
    enum KeyMapState { case missing, waiting, read, broken }
    /// Of the set's RAM.KMP. One that is there but can't be read is not missing.
    var keyMapState: KeyMapState { folder.keyMap == nil ? .missing : keyMap != nil ? .read : wasRead ? .broken : .waiting }

    /// Decoded audio stays in memory up to this much. Whatever is on screen fits many times.
    static let cacheBytes = 32 << 20
    static let mostToAdd = 500_000_000
    private var store = SampleStore(limit: LibraryModel.cacheBytes, width: 4)
    private var made: LibraryAudio?, folder = KorgFolder(), generation = 0
    private var opening: Task<Void, Never>?, secondPass: Task<Void, Never>?, listening: Task<Void, Never>?, ahead: Task<Void, Never>?
    private var drawing: Task<Void, Never>?, planning: Task<Void, Never>?, action: Task<Void, Never>?, counting: Task<Void, Never>?, correcting: Task<Void, Never>?, exporting: Task<Void, Never>?
    private var lastStart = ContinuousClock.now - .seconds(1), watchers: [NSObjectProtocol] = [], secondDone = false
    /// Every bank has been tried. False if the disk went away before that.
    private var wasRead = false
    /// Where the banks are, as it was when they were opened.
    private var source: SourceFolder?
    /// Counts the lists shown, and the corrections in them.
    private var version = 0, corrections = 0
    /// Tests put a slow stick here.
    var readBanks: (_ urls: [URL], _ known: [BankIndex], _ onBank: @escaping (Int, BankIndex) -> Void) async throws -> BankLibrary = { try await BankLibrary.index($0, known: $1, onBank: $2) }
    /// The file for decoder numbers, with the answers chosen by ear beside it. Set by `AppModel`. Nothing is kept without it.
    /// Not in Caches, which macOS may empty: the answers can't be worked out again.
    var cacheFile: URL?
    static func cacheFile(in support: URL) -> URL { support.appendingPathComponent("Library/Recovered.plist", isDirectory: false) }
    /// How long the last key press took until its sound was handed to the audio engine.
    private(set) var lastDelay: Duration?

    /// Tests and screenshot runs give a silent player and settings of their own.
    init(auditioner: Auditioner, defaults: UserDefaults = .standard) {
        self.auditioner = auditioner; self.defaults = defaults; loopOn = defaults.bool(forKey: "libraryLoop"); explainsChecks = defaults.bool(forKey: "libraryExplainsChecks")
        // The new place can hold just as many rows, and then nothing else tells the window.
        side.onChange = { [weak self] in self?.isSortedHere = false; self?.objectWillChange.send(); self?.refilter() }
        let center = NSWorkspace.shared.notificationCenter
        for (name, gone) in [(NSWorkspace.didUnmountNotification, true), (NSWorkspace.didMountNotification, false)] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let path = (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path
                MainActor.assumeIsolated {
                    guard let self, let path, self.folder.banks.first?.path.hasPrefix(path == "/" ? path : path + "/") == true else { return }
                    if gone { self.lost() } else { self.reconnect() }
                }
            })
        }
    }

    // MARK: Opening

    /// Starts reading and returns at once. Replaces the open library. `report` is the one that counts files opened with the banks.
    func open(_ folder: KorgFolder, title: String, report: UUID? = nil) {
        guard !folder.banks.isEmpty else { onMessage?("No sample banks here", ["“\(title)” holds no .PCM sample banks that this app can read."], nil); return }
        stopAll()
        generation += 1
        corrections = 0; wasRead = false; source = nil
        self.folder = folder; self.title = title; reportID = report
        self.folder.banks.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if folder.keyMap == nil { self.folder.keyMap = Self.keyMap(beside: self.folder.banks[0]) }
        rows = LibraryRows(); library = nil; keyMap = nil; made = nil; store = SampleStore(limit: Self.cacheBytes, width: 4)
        found = [:]; decided = [:]; decisions = []; touched = []; twins = [:]; comparedFor = nil; outlines = [:]; focus = nil; secondDone = false; proposal = nil; export = nil
        chosen = []; shown = []; chosenCount = 0; chosenSeconds = 0; shownCount = 0
        side.reset(); search = ""; filter = LibraryFilter(); asksForSet = false
        list.show([], choose: [], top: nil)
        state = .reading(done: 0, total: self.folder.banks.count)
        let mine = generation
        opening = Task { [weak self] in await self?.read(mine) }
    }
    /// Stops playing and background work, for quitting.
    func close() { exporting?.cancel(); stopAll(); work = nil }
    /// All but an export, which has its own copy of what it needs. Opening another folder must not leave it half done.
    private func stopAll() {
        auditioner.stop()
        toDraw = []
        for t in [opening, secondPass, listening, ahead, drawing, planning, action, counting] { t?.cancel() }
        opening = nil; secondPass = nil; listening = nil; ahead = nil; drawing = nil; planning = nil; action = nil; counting = nil
        if work?.kind != .exporting { work = nil }
        side.work = nil
    }

    /// Someone who opens only the PCM folder of a set still gets the exact sound.
    private static func keyMap(beside bank: URL) -> URL? {
        let set = bank.deletingLastPathComponent().deletingLastPathComponent(), fm = FileManager.default
        guard let dir = (try? fm.contentsOfDirectory(at: set, includingPropertiesForKeys: nil))?.first(where: { $0.lastPathComponent.uppercased() == "MULTISMP" }) else { return nil }
        return (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.uppercased() == "RAM.KMP" }
    }

    /// Banks as they come in. The callbacks arrive on other threads.
    private final class Arrivals: @unchecked Sendable {
        private let lock = NSLock(), urls: [URL]
        private var banks: [BankIndex?], names: [[String]?] = [], news = false, done = 0
        init(_ u: [URL]) { urls = u; banks = Array(repeating: nil, count: u.count) }
        func put(_ i: Int, _ b: BankIndex) { lock.withLock { if banks[i] == nil { done += 1 }; banks[i] = b; news = true } }
        func put(_ n: [[String]?]) { lock.withLock { names = n; news = true } }
        var count: Int { lock.withLock { done } }
        /// Nil if nothing has changed since the last time.
        func take() -> (library: BankLibrary, waiting: [(bank: Int, names: [String])])? {
            lock.withLock {
                guard news else { return nil }
                news = false
                let waiting = names.enumerated().compactMap { i, n in banks[i] == nil ? n.map { (bank: i, names: $0) } : nil }
                return (.holding(zip(banks, urls).map { $0 ?? .empty($1) }), waiting)
            }
        }
        func library(_ failures: [(url: URL, error: any Error)]) -> BankLibrary { lock.withLock { .holding(zip(banks, urls).map { $0 ?? .empty($1) }, failures: failures) } }
    }

    private func read(_ mine: Int) async {
        let urls = folder.banks, home = urls[0].deletingLastPathComponent(), map = folder.keyMap, arrivals = Arrivals(urls)
        let (known, there) = await Self.away { (BankIndexCache.load(for: home), SourceFolder(home)) }
        guard mine == generation, !Task.isCancelled else { return }
        source = there
        let index = Task.detached(priority: .userInitiated) { [readBanks] in try await readBanks(urls, known) { arrivals.put($0, $1) } }
        // One short read per bank gives all names, long before a slow stick has given up its headers.
        let names = Task.detached(priority: .userInitiated) { if let n = try? await BankLibrary.names(urls) { arrivals.put(n) } }
        let finished = Finished()
        Task.detached { _ = await index.result; finished.set() }
        while !finished.isSet {
            try? await Task.sleep(for: .milliseconds(60))
            guard mine == generation, !Task.isCancelled else { index.cancel(); names.cancel(); return }
            guard !finished.isSet, let part = arrivals.take() else { continue }
            let some = await Self.away { () -> Catalog in
                var c = Catalog.build(part.library)
                c.recordings += part.waiting.flatMap { b, n in n.enumerated().map { Recording(left: SampleRef(bank: b, sample: $0), name: $1, rate: 0, frames: 0) } }
                return c
            }
            guard let r = await keepingCorrections(some, part.library), mine == generation else { index.cancel(); names.cancel(); return }
            if finished.isSet { break }
            install(r, part.library)
            state = .reading(done: arrivals.count, total: urls.count)
            // On a fast disk everything is there before a second look is worth it.
            try? await Task.sleep(for: .milliseconds(250))
        }
        names.cancel()
        let result = await index.result
        guard mine == generation, !Task.isCancelled else { return }
        switch result {
        case .failure(let e):
            guard !(e is CancellationError) else { return }
            state = .unavailable(volume); side.work = nil; list.refreshMarks()
        case .success(let read):
            let whole = arrivals.library(read.failures)
            let (all, found, mapProblem) = await Self.away { () -> (Catalog, KorgKeyMap?, String?) in
                var found: KorgKeyMap?, problem: String?
                if let map {
                    let all = whole.banks.flatMap(\.samples)
                    do {
                        found = try KorgKeyMap.read(try Data(contentsOf: map), compressed: Set(all.filter { $0.encoding == .compressed8 }.map(\.id)), loaded: Set(all.map(\.id)))
                    } catch { problem = "\(map.lastPathComponent), the set's key map, could not be read: \(error.localizedDescription)" }
                }
                try? BankIndexCache.save(read.banks, for: home)
                return (Catalog.build(whole, keyMap: found), found, problem)
            }
            guard let r = await keepingCorrections(all, whole), !Task.isCancelled else { return }
            keyMap = found
            asksForSet = map == nil && !dismissed.contains(home.path)
            install(r, whole)
            wasRead = true; state = .ready
            report(whole, mapProblem)
            startSecondPass()
        }
    }
    private final class Finished: @unchecked Sendable {
        private let lock = NSLock(); private var on = false
        func set() { lock.withLock { on = true } }
        var isSet: Bool { lock.withLock { on } }
    }
    /// Work that reads the disk or takes long, on a thread of its own.
    nonisolated static func away<T>(_ qos: DispatchQoS.QoSClass = .userInitiated, _ f: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in DispatchQueue.global(qos: qos).async { c.resume(returning: f()) } }
    }

    private var dismissed: [String] { get { defaults.stringArray(forKey: "libraryAskedForSet") ?? [] } set { defaults.set(Array(newValue.suffix(50)), forKey: "libraryAskedForSet") } }
    func stopAsking() { asksForSet = false; if let b = folder.banks.first { dismissed.append(b.deletingLastPathComponent().path) } }

    /// One message for the whole folder, with equal causes together.
    private func report(_ l: BankLibrary, _ mapProblem: String?) {
        var lines: [String] = []
        for (why, all) in Dictionary(grouping: l.failures, by: { LibraryExport.reason($0.error) }).sorted(by: { $0.key < $1.key }) {
            lines.append("\(many(all.count, "bank")) could not be read (\(Self.some(all.map(\.url.lastPathComponent)))). \(why)")
        }
        let damaged = l.banks.reduce(0) { $0 + $1.missing.count }
        if damaged > 0 { lines.append("\(many(damaged, "recording")) could not be read, because the file is cut off or damaged there: \(Self.some(l.banks.flatMap(\.missing))).") }
        if let mapProblem { lines.append(mapProblem) }
        let notes = keyMap?.notes ?? [], id = reportID
        // A later look at the same banks is news of its own.
        reportID = nil
        guard !lines.isEmpty || !notes.isEmpty else { return }
        if let id, onTrouble?(id, l.failures.count, lines + notes) == true { return }
        if lines.isEmpty { onMessage?("About the key map of “\(title)”", notes, nil); return }
        onMessage?("Opened \(l.banks.filter { !$0.samples.isEmpty }.count) of \(many(l.banks.count, "bank"))", lines + notes, nil)
    }
    private static func some(_ n: [String]) -> String { n.prefix(6).joined(separator: ", ") + (n.count > 6 ? " and \(n.count - 6) more" : "") }

    /// Puts new rows on screen. What was chosen and where the list stood stay as they were, although the row numbers change.
    func install(_ r: LibraryRows, _ l: BankLibrary) {
        let old = rows.catalog.recordings, top = list.top
        func move(_ i: Int32) -> Int32? { old.indices.contains(Int(i)) ? r.rowOf[old[Int(i)].id] : nil }
        let kept = Set(chosen.compactMap(move)), place = top.flatMap { t in move(t.row).map { (row: $0, offset: t.offset) } }
        if library?.banks != l.banks { made = nil }
        rows = r; library = l; version += 1
        side.show(r, l)
        updateChecks()
        refilter(choose: kept, top: place)
        if let f = focus, let i = r.rowOf[f.recording.id] {
            let now = r.catalog.recordings[Int(i)]
            if now.left != f.recording.left || now.right != f.recording.right || now.frames != f.recording.frames { listen(to: i, play: false) } else { focus?.recording = now }
        }
    }

    var audio: LibraryAudio? {
        if let made { return made }
        guard let library else { return nil }
        let a = LibraryAudio(library: library, store: store, keyMap: keyMap, cache: cacheFile)
        made = a
        return a
    }

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = true; p.allowsMultipleSelection = false
        p.message = "Choose a .KST or .SET folder, or its PCM folder. Nothing on the disk is changed."
        p.prompt = "Open"
        guard p.runModal() == .OK, let u = p.url else { return }
        if let onOpen { return onOpen([u]) }
        Task { open(await Self.away { KorgFolder.scan([u]) }, title: u.deletingPathExtension().lastPathComponent) }
    }

    // MARK: The slow second look

    /// Compares the audio itself, for a better match of left and right, and recovers the compressed recordings.
    private func startSecondPass() {
        guard let library, let audio, !secondDone else { return }
        secondPass?.cancel()
        side.paused = false
        let mine = generation, keyMap = keyMap, total = library.count, isCompared = comparedFor == mine, comparing = "Comparing recordings"
        let counted = Relay<Int>(every: 0.25) { [weak self] n in
            // The last news can come when the next step has begun.
            if self?.generation == mine, self?.side.work?.text == comparing { self?.side.work = .init(text: comparing, done: n, total: total) }
        }
        if !isCompared { side.work = .init(text: comparing, total: total) }
        secondPass = Task(priority: .utility) { [weak self] in
            do {
                // What is on screen goes first, also on a slow stick, but nothing there may hold this up for long.
                try await Task.sleep(for: .milliseconds(120))
                for _ in 0..<150 where self?.isDrawing == true { try await Task.sleep(for: .milliseconds(20)) }
                // Banks that could not be read, or can't be any more, are passed over.
                var good = library.banks.indices.filter { !library.banks[$0].samples.isEmpty }
                if !isCompared {
                    var prints: [SampleRef: UInt64] = [:]
                    while true {
                        do {
                            let found = try await BankLibrary.holding(good.map { library.banks[$0] }).fingerprints { counted.send($0) { $1 } }
                            prints = Dictionary(uniqueKeysWithValues: found.map { (SampleRef(bank: good[$0.bank], sample: $0.sample), $1) }); break
                        } catch { guard let g = await self?.leavingOut(error, library, good) else { throw error }; good = g }
                    }
                    try Task.checkCancellation()
                    if !prints.isEmpty {
                        let better = await Self.away(.utility) { Catalog.build(library, keyMap: keyMap, fingerprints: prints, likeness: library.likeness()) }
                        let same = await Self.away(.utility) { () -> [SampleRef: [SampleRef]] in
                            let all = Dictionary(grouping: prints.keys.filter { library[$0].encoding == .compressed8 }) { prints[$0]! }.values.filter { $0.count > 1 }
                            return Dictionary(uniqueKeysWithValues: all.flatMap { g in g.map { ($0, g) } })
                        }
                        guard let c = await self?.keepingCorrections(better, library, .utility), let self, mine == self.generation else { return }
                        // Reading every bank leaves much freed memory behind, which counts as used until it is given back.
                        await Self.away(.utility) { _ = malloc_zone_pressure_relief(nil, 0) }
                        guard mine == self.generation else { return }
                        self.twins = same
                        self.install(c, library)
                    }
                    guard let self, mine == self.generation else { return }
                    // Going on after a pause does not do this again.
                    self.comparedFor = mine
                }
                guard let self, mine == self.generation else { return }
                let packed = self.rows.catalog.recordings.filter(\.isCompressed)
                if !packed.isEmpty {
                    let text = "Checking compressed recordings"
                    var clock = TimeLeft()
                    self.side.work = .init(text: text, total: packed.count)
                    await audio.prefer(self.wanted)
                    let news = Relay<LibraryAudio.Progress>(every: 0.5) { [weak self] x in
                        guard let self, mine == self.generation else { return }
                        if self.side.work != nil { self.side.work = .init(text: text, done: x.done, total: packed.count, left: clock.after(x.share, at: ProcessInfo.processInfo.systemUptime)) }
                        self.learn(x.found)
                    }
                    while true {
                        let some = Set(good), left = packed.filter { some.contains($0.left.bank) && $0.right.map { some.contains($0.bank) } != false }
                        do { try await audio.prepare(left) { news.send($0) { $1 } }; break } catch { guard let g = await self.leavingOut(error, library, good) else { throw error }; good = g }
                    }
                    news.flush()
                }
                self.secondDone = true; self.side.work = nil
                let notes = await audio.notes
                if mine == self.generation, !notes.isEmpty { self.onMessage?("About the compressed recordings of “\(self.title)”", notes, nil) }
            } catch {
                // After a pause it may be going again already.
                guard let self, mine == self.generation, !Task.isCancelled else { return }
                self.side.work = nil
                self.check(error)
                self.side.paused = !self.secondDone
            }
        }
    }
    /// The folder whose audio has been compared, by its generation.
    private var comparedFor: Int?
    /// What the search should do first: the rows on screen, then the chosen ones.
    private var wanted: [SampleRef] {
        (list.visibleRows + chosen.prefix(1000)).compactMap { i in
            let all = rows.catalog.recordings
            guard all.indices.contains(Int(i)), all[Int(i)].isCompressed, standing(of: all[Int(i)]) == nil else { return nil }
            return all[Int(i)].left
        }
    }
    private func hurry() { if side.work != nil, let audio { let w = wanted; if !w.isEmpty { Task { await audio.prefer(w) } } } }
    /// `good` without the bank this error is about. Nil if it is about something else, such as the whole disk.
    private func leavingOut(_ e: any Error, _ l: BankLibrary, _ good: [Int]) async -> [Int]? {
        switch e {
        case BankError.unavailable(let n), BankError.changed(let n), BankError.damaged(let n):
            let rest = good.filter { l.banks[$0].url.lastPathComponent != n }
            guard rest.count < good.count else { return nil }
            return await isGone(e) ? nil : rest
        default: return nil
        }
    }
    /// The list for a new catalog, with everything the person has corrected so far, also while this was being made. Nil if it is no longer wanted.
    private func keepingCorrections(_ new: Catalog, _ library: BankLibrary, _ qos: DispatchQoS.QoSClass = .userInitiated) async -> LibraryRows? {
        let mine = generation
        while !Task.isCancelled {
            let seen = corrections, now = rows.catalog
            let r = await Self.away(qos) { () -> LibraryRows in var c = new; if seen > 0 { c.keepCorrections(of: now) }; return LibraryRows(c, library) }
            guard mine == generation else { return nil }
            if seen == corrections { return r }
        }
        return nil
    }
    func pauseSecondPass() { secondPass?.cancel(); side.work = nil; side.paused = true }
    func resumeSecondPass() { startSecondPass() }

    func learn(_ new: [SampleRef: LibraryAudio.Standing]) {
        guard new.contains(where: { found[$0.key] != $0.value }) else { return }
        found.merge(new) { $1 }
        updateChecks()
        if side.places.contains(.check) || filter.soundOnly { refilter(choose: Set(chosen), top: list.top) } else { list.refreshMarks() }
    }
    /// Of both sides together. Nil for recordings that were never compressed, or not looked at yet.
    func standing(of r: Recording) -> LibraryAudio.Standing? {
        let a = decided[r.left] ?? found[r.left]
        guard let right = r.right, let b = decided[right] ?? found[right] else { return a }
        return a.map { $0 & b } ?? b
    }
    /// Nobody has settled it: several answers fit, or the best guess was kept without listening.
    private func isDoubtful(_ r: Recording) -> Bool { r.isCompressed && standing(of: r).map { $0.certainty == .check || $0.pick == .unheard } ?? true }
    func needsCheck(_ r: Recording) -> Bool { r.isCompressed && standing(of: r)?.certainty == .check }
    private func updateChecks() {
        let n = rows.catalog.recordings.reduce(0) { $0 + (needsCheck($1) ? 1 : 0) }
        if side.checks != n { side.checks = n }
        countDoubts()
    }
    private func countDoubts() { let n = chosenRecordings.reduce(0) { $0 + (needsCheck($1) ? 1 : 0) }; if chosenDoubts != n { chosenDoubts = n } }

    // MARK: The disk

    private var volume: String {
        let u = folder.banks.first ?? URL(fileURLWithPath: "/"), p = u.pathComponents
        return p.count > 2 && p[1] == "Volumes" ? p[2] : title
    }
    private var away: String { "“\(volume)” is not connected." }
    /// The rows stay: names can still be searched while the stick is away.
    func lost() {
        guard state != .empty, state != .unavailable(volume) else { return }
        auditioner.stop()
        opening?.cancel(); secondPass?.cancel(); drawing?.cancel(); planning?.cancel(); listening?.cancel(); ahead?.cancel()
        side.work = nil
        state = .unavailable(volume)
        // Its sound or its waveform was on the way and won't come now.
        if let f = focus, f.problem == nil, f.peaks.isEmpty { focus?.problem = away }
        let old = store
        Task { await old.removeAll() }
        list.refreshMarks()
    }
    func reconnect() {
        guard case .unavailable = state, let first = folder.banks.first else { return }
        let mine = generation
        Task {
            let banks = folder.banks, (there, now) = await Self.away { (banks.contains { access($0.path, R_OK) == 0 }, SourceFolder(first.deletingLastPathComponent())) }
            guard mine == generation, case .unavailable = state else { return }
            guard there else { onMessage?("“\(volume)” is still not connected", ["Plug the stick in and try again, or choose where the folder is now."], nil); return }
            // It went away before everything was read.
            guard wasRead else { return open(folder, title: title) }
            source = now; state = .ready
            list.refreshMarks(); drawVisible()
            if let i = focusRow { listen(to: i, play: false) }
            startSecondPass()
        }
    }
    /// After an error, finds out whether the disk is gone.
    private func check(_ e: any Error) {
        let mine = generation
        Task { if await isGone(e), mine == generation { lost() } }
    }
    /// False if only one bank can't be read.
    private func isGone(_ e: any Error) async -> Bool {
        guard case BankError.unavailable = e, let s = sourceFolder else { return false }
        return await Self.away { s.isGone }
    }
    private var sourceFolder: SourceFolder? { source ?? folder.banks.first.map { SourceFolder($0.deletingLastPathComponent()) } }
    var isConnected: Bool { if case .unavailable = state { return false }; return state != .empty }

    #if DEBUG
    /// For pictures of a state that lasts only a moment on a fast disk.
    func showReading(_ done: Int, of total: Int) { state = .reading(done: done, total: total) }
    func showWaiting() {
        for (n, i) in list.visibleRows.enumerated() where n % 3 != 0 { outlines[rows.catalog.recordings[Int(i)].left] = n == 4 ? [] : nil }
        if focus != nil { focus!.peaks = [] }
        list.refreshMarks()
    }
    #endif

    // MARK: Rows

    private func refilter() { refilter(choose: Set(chosen), top: nil) }
    private func refilter(choose: Set<Int32>, top: (row: Int32, offset: CGFloat)?) {
        side.places = side.places.filter { if case .group(let id) = $0 { return rows.groupAt[id] != nil }; return true }
        var out = rows.rows(in: side.places, marked: needsCheck)
        let inOrder = out != nil && sort == nil && side.places.count == 1 && { if case .group = side.places.first! { return true }; return false }()
        let found = rows.search(search)
        if let found { out = (out ?? Array(0..<Int32(rows.count))).filter { found.rows[Int($0)] } }
        side.narrow(to: found?.groups)
        var r = out ?? Array(0..<Int32(rows.count))
        if filter.isOn {
            let all = rows.catalog.recordings
            r = r.filter { i in let x = all[Int(i)]; return filter.keeps(x) && !(filter.soundOnly && isDoubtful(x)) }
        }
        if isByDoubt { let all = rows.catalog.recordings; r = rows.sorted(r) { self.standing(of: all[Int($0)])?.doubt ?? 0 } } else if !inOrder { r = rows.sorted(r, by: sort?.column ?? .bank, ascending: sort?.up ?? true) }
        list.showSort(isByDoubt ? nil : sort)
        shown = r
        if shownCount != r.count { shownCount = r.count }
        list.show(r, choose: choose, top: top)
        drawVisible()
    }
    func clearFilters() { search = ""; filter = LibraryFilter(); if shownCount == 0 { side.places = [.all] } }
    private func announceCount() {
        counting?.cancel()
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        counting = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { AccessibilityNotification.Announcement(countText).post() }
        }
    }
    var countText: String { shownCount == rows.count ? many(rows.count, "recording") : "\(shownCount.formatted()) of \(rows.count.formatted())" }

    /// The list reports a new choice. `last` is the row added last, nil after Select All.
    func choose(_ picked: [Int32], last: Int32?, repeated: Bool) {
        chosen = picked
        if chosenCount != picked.count { chosenCount = picked.count }
        let s = picked.reduce(0.0) { $0 + rows.catalog.recordings[Int($1)].duration }
        if chosenSeconds != s { chosenSeconds = s }
        countDoubts()
        if picked.count > 1 { hurry() }
        if picked.isEmpty { listening?.cancel(); auditioner.stop(); focus = nil; drawVisible() }
        if let last { listen(to: last, play: playOnSelect, repeated: repeated) }
    }
    var chosenRecordings: [Recording] { chosen.map { rows.catalog.recordings[Int($0)] } }
    /// The one group on show, if the sidebar has just that.
    var shownGroup: RecordingGroup? { if side.places.count == 1, case .group(let id) = side.places.first! { return rows.group(id) }; return nil }

    func showGroup(of i: Int32) { if let g = rows.groupOf[i] { clearFilters(); side.places = [.group(rows.catalog.groups[g].id)] } }
    func groupName(of i: Int32) -> String? { rows.groupOf[i].map { rows.catalog.groups[$0].name } }

    /// Exchanges left and right of the recording in the preview.
    func swapSides() { correct { $0.swapSides($1) } }
    func separateSides() { correct { $0.separate($1) } }
    private func correct(_ f: @escaping (inout Catalog, SampleRef) -> Void) {
        guard let id = focus?.recording.id else { return }
        let mine = generation, heard = auditioner.playing != nil, before = correcting
        correcting = Task {
            // One after the other, each on top of what is on screen by then.
            await before?.value
            while mine == generation, let library, let i = rows.rowOf[id] {
                let c = rows.catalog, now = c.recordings[Int(i)].id, seen = version
                let r = await Self.away { () -> LibraryRows in var c = c; f(&c, now); return LibraryRows(c, library) }
                guard mine == generation else { return }
                guard seen == version else { continue }
                corrections += 1
                install(r, library)
                if heard, let i = focusRow, i == rows.rowOf[id] { listen(to: i, play: true) }
                return
            }
        }
    }

    // MARK: Hearing

    /// On at first, except with VoiceOver: speech and sound would collide.
    var playOnSelect: Bool {
        get { defaults.object(forKey: "playOnSelect") as? Bool ?? !NSWorkspace.shared.isVoiceOverEnabled }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "playOnSelect") }
    }
    private var focusRow: Int32? { focus.flatMap { rows.rowOf[$0.recording.id] } }
    var isPlaying: Bool { focus?.zone != nil && auditioner.playing == focus?.zone?.id }

    /// Shows a recording in the preview, and plays it. The small waveforms wait for it, so every way out of here has to start them again. While a key is held, a new one starts at most every 80 ms, and the last one always does.
    func listen(to i: Int32, play: Bool, repeated: Bool = false) {
        let asked = ContinuousClock.now, r = rows.catalog.recordings[Int(i)], mine = generation
        listening?.cancel(); ahead?.cancel(); drawing?.cancel(); planning?.cancel()
        if !play { auditioner.stop() }
        focus = Focus(recording: r, standing: standing(of: r), version: (focus?.version ?? 0) + 1)
        guard isConnected else { focus?.problem = away; return }
        guard r.frames > 0, let audio else { focus?.problem = "The details of this recording are still being read."; return drawVisible() }
        let wait = repeated && play ? max(.zero, .milliseconds(80) - (asked - lastStart)) : .zero
        listening = Task { [weak self] in
            if wait > .zero { do { try await Task.sleep(for: wait) } catch { return } }
            do {
                let clip = try await audio.clip(r)
                // A late read must not be heard over the recording chosen since.
                guard !Task.isCancelled, let self, mine == self.generation else { return }
                self.show(clip)
                if play { self.start(clip.zone); self.lastStart = .now; self.lastDelay = self.lastStart - asked - wait }
                self.readAhead(from: i)
                let (peaks, small) = await Self.away { let p = clip.zone.channels.map(WaveformPeaks.init); return (p, Self.outline(clip.zone, p)) }
                guard !Task.isCancelled else { return }
                self.focus?.peaks = peaks; self.focus?.version += 1
                if self.outlines[r.left] == nil { self.outlines[r.left] = small; self.list.refreshWave(r.left) }
                if let l = self.library { self.focus?.isRateMended = [r.left, r.right].contains { $0.map { l[$0].storedRate != nil } ?? false } }
                if clip.certainty == nil {
                    let odd = await Self.away(.utility) { clip.zone.channels.contains { SampleDamage.suspiciousFrames($0) >= SampleDamage.limit } }
                    guard !Task.isCancelled else { return }
                    if odd { self.focus?.mayBeDamaged = true }
                }
                if self.needsCheck(r) {
                    let all = (try? await audio.answers(r)) ?? []
                    guard !Task.isCancelled else { return }
                    self.focus?.answers = all
                }
            } catch {
                guard !Task.isCancelled, let self, mine == self.generation else { return }
                defer { self.drawVisible() }
                if error is CancellationError { return }
                self.auditioner.stop()
                let gone = await self.isGone(error)
                guard !Task.isCancelled, mine == self.generation else { return }
                if gone { self.lost() }
                self.focus?.problem = Self.explain(error, gone: gone)
            }
        }
    }
    private func show(_ clip: LibraryAudio.Clip) {
        focus?.zone = clip.zone; focus?.standing = clip.standing
        if let id = focus?.recording.left, let c = clip.standing { learn([id: c]) }
    }
    private func start(_ z: Zone, from frame: Int = 0) {
        focus?.played = z.id
        auditioner.play(z, from: frame, looping: loopOn && z.validLoop != nil) { [weak self] e in
            self?.focus?.problem = e.localizedDescription
            if self?.focus?.played == z.id { self?.focus?.played = nil }
        }
    }
    static func explain(_ e: any Error, gone: Bool = false) -> String {
        if case BankError.unsupported = e { return "This recording uses Korg's 8-bit compression, and its sound could not be recovered." }
        return LibraryExport.reason(e, gone: gone)
    }
    /// The rows below will most likely be asked for next.
    private func readAhead(from i: Int32) {
        guard let audio, let at = list.position(of: i) else { return drawVisible() }
        let next = (1...2).compactMap { shown.indices.contains(at + $0) ? rows.catalog.recordings[Int(shown[at + $0])] : nil }
        ahead = Task(priority: .utility) { [weak self] in
            for r in next where !Task.isCancelled && r.frames < 2_000_000 { _ = try? await audio.clip(r) }
            if !Task.isCancelled { self?.drawVisible() }
        }
    }
    func togglePlay() {
        if isPlaying { return auditioner.stop() }
        if let z = focus?.zone { start(z) } else if let i = focusRow { listen(to: i, play: true) }
    }
    func play(from second: Double) { if let z = focus?.zone { start(z, from: Int(second * Double(z.sampleRate))) } }

    /// Plays one of the decodes that fit, to compare them by ear.
    func hear(answer n: Int) {
        guard let f = focus, f.answers.indices.contains(n) else { return }
        let z = f.answers[n].zone, ref = f.recording.left
        focus?.answer = n; focus?.zone = z; focus?.version += 1
        start(z)
        Task {
            let peaks = await Self.away { z.channels.map(WaveformPeaks.init) }
            if focus?.recording.left == ref, focus?.answer == n { focus?.peaks = peaks; focus?.version += 1 }
        }
    }
    /// Keeps the one that is on, from now on and in every export, and goes on to the next that needs a check.
    func keepAnswer() {
        guard let f = focus, needsCheck(f.recording) else { return }
        let r = f.recording, n = f.answers.indices.contains(f.answer) ? f.answer : 0, heard = f.isHeard
        if let z = f.zone { outlines[r.left] = Self.outline(z) }
        decide([r], heard ? .byEar : .unheard) { n > 0 ? await $0.choose(n, for: r, byEar: heard) : await $0.accept([r], byEar: heard) }
    }
    /// Keeps the best guess for all chosen recordings that need a check, without asking about each.
    func keepBestGuesses() {
        let all = chosenRecordings.filter(needsCheck)
        decide(all, .unheard) { await $0.accept(all, byEar: false) }
    }
    private func decide(_ all: [Recording], _ pick: LibraryAudio.Pick, _ act: @escaping (LibraryAudio) async -> LibraryAudio.Undo) {
        guard !all.isEmpty, let audio else { return }
        for s in alike(all.flatMap(Self.sides).filter { (decided[$0] ?? found[$0])?.certainty == .check }) { decided[s] = .init(.recovered, pick: pick) }
        // The next one below, or else the nearest above.
        let at = all.compactMap { rows.rowOf[$0.id].flatMap(list.position) }, ids = Set(all.map(\.id))
        func open(_ i: Int) -> Bool { let r = rows.catalog.recordings[Int(shown[i])]; return !ids.contains(r.id) && needsCheck(r) }
        let next = isChecking ? at.max().flatMap { a in (a + 1..<max(a + 1, shown.count)).first(where: open) ?? (0..<a).last(where: open) }.map { shown[$0] } : nil
        // One after the other, so that they are taken back in the right order.
        let before = job, work = Task { await before?.value; return await act(audio) }
        decisions.append(Decision(recordings: all, work: work))
        follow(Task { _ = await work.value }, all, audio)
        if let r = focus?.recording, ids.contains(r.id) { focus?.standing = standing(of: r); focus?.answers = []; focus?.answer = 0 }
        updateChecks()
        guard isChecking else { list.refreshMarks(); for r in all { list.refreshWave(r.left) }; return }
        refilter(choose: next.map { [$0] } ?? [], top: list.top)
        if let next { list.reveal(next); listen(to: next, play: playOnSelect) }
    }
    /// Takes the last decision back and shows what it was about.
    func undoDecision() {
        guard let d = decisions.popLast(), let audio else { return }
        let before = job
        follow(Task { await before?.value; await audio.undo(await d.work.value) }, d.recordings, audio) { [self] in
            let back = d.recordings.compactMap { rows.rowOf[$0.id] }
            if side.places.contains(.check) { refilter(choose: Set(back), top: list.top) }
            if let i = back.first, isChecking { list.reveal(i) }
            if let i = back.count == 1 ? back[0] : focusRow { listen(to: i, play: false) }
        }
    }
    private static func sides(_ r: Recording) -> [SampleRef] { [r.left, r.right].compactMap { $0 } }
    private func alike(_ s: some Sequence<SampleRef>) -> Set<SampleRef> { Set(s.flatMap { twins[$0] ?? [$0] }) }
    /// Shows what is really kept once `work` is done, for these recordings and all with the same audio. If something else was
    /// decided meanwhile, that does it for both.
    private func follow(_ work: Task<Void, Never>, _ about: [Recording], _ audio: LibraryAudio, then: (() -> Void)? = nil) {
        job = work; jobs += 1; touched.formUnion(about.flatMap(Self.sides))
        let number = jobs, mine = generation
        Task {
            await work.value
            guard mine == generation, number == jobs else { return }
            let refs = alike(touched), now = await audio.standing(rows.catalog.recordings.filter { Self.sides($0).contains(where: refs.contains) })
            guard mine == generation, number == jobs else { return }
            touched = []
            let changed = refs.contains { (decided[$0] ?? found[$0]) != (now[$0] ?? found[$0]) }
            for s in refs { decided[s] = now[s] }
            if changed {
                updateChecks()
                if let r = focus?.recording { focus?.standing = standing(of: r) }
                if side.places.contains(.check) || filter.soundOnly { refilter(choose: Set(chosen), top: list.top) } else { list.refreshMarks() }
            }
            then?()
        }
    }
    var undoTitle: String? { decisions.last.map { $0.recordings.count == 1 ? "Undo Keep Sound" : "Undo Keep \($0.recordings.count.formatted()) Sounds" } }

    // MARK: Small waveforms

    /// 48 pairs of lowest and highest value, one byte each.
    nonisolated static func outline(_ z: Zone, _ peaks: [WaveformPeaks]? = nil) -> [Int8] {
        let n = z.frames
        guard n > 0 else { return [] }
        let p = peaks ?? z.channels.map(WaveformPeaks.init)
        return (0..<48).flatMap { k -> [Int8] in
            let a = min(n * k / 48, n - 1), r = a..<max(a + 1, n * (k + 1) / 48), v = zip(p, z.channels).map { $0.range(r, of: $1) }
            return [Int8(max(-1, min(0, v.map(\.low).min()!)) * 127), Int8(min(1, max(0, v.map(\.high).max()!)) * 127)]
        }
    }
    /// Waveforms still to be made, the most wanted one first, and those being made now.
    private var toDraw: [Recording] = [], inHand = Set<SampleRef>()
    /// Something on screen still waits for its waveform.
    var isDrawing: Bool { list.visibleRows.contains { i in let r = rows.catalog.recordings[Int(i)]; return outlines[r.left] == nil && r.frames > 0 } }
    static let drawnAtOnce = 4

    /// Makes the waveforms of the rows on screen, once scrolling has paused, and of the next screen. Choosing a recording goes first.
    /// One already begun is finished: news in the list to check comes faster than some of them take.
    func drawVisible() {
        planning?.cancel()
        guard isConnected, audio != nil else { return }
        hurry()
        planning = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self, !Task.isCancelled, self.isConnected, let audio = self.audio else { return }
            @MainActor func open(_ all: [Int32]) -> [Recording] { all.map { self.rows.catalog.recordings[Int($0)] }.filter { self.outlines[$0.left] == nil && $0.frames > 0 } }
            let here = open(self.list.visibleRows), ids = Set(here.map(\.left)), next = open(self.list.rows(ahead: 1)).filter { !ids.contains($0.left) }
            // Those that were never compressed take no search, so a long one must not keep them waiting.
            self.toDraw = [here, next].flatMap { $0.filter { !$0.isCompressed } + $0.filter(\.isCompressed) }
            guard self.drawing?.isCancelled != false, !self.toDraw.isEmpty else { return }
            self.drawing = Task(priority: .userInitiated) { [weak self] in
                await withTaskGroup(of: Void.self) { g in for _ in 0..<Self.drawnAtOnce { g.addTask { await self?.drawNext(audio) } } }
                guard !Task.isCancelled, let self else { return }
                self.drawing = nil
                if !self.toDraw.isEmpty { self.drawVisible() }
            }
        }
    }
    private func drawNext(_ audio: LibraryAudio) async {
        while !Task.isCancelled, !toDraw.isEmpty {
            // One that is being given up, because a recording was chosen, is taken again after that.
            guard let at = toDraw.firstIndex(where: { !inHand.contains($0.left) }) else { try? await Task.sleep(for: .milliseconds(20)); continue }
            let r = toDraw.remove(at: at), mine = generation
            guard outlines[r.left] == nil else { continue }
            inHand.insert(r.left); defer { inHand.remove(r.left) }
            do {
                let clip = try await audio.clip(r), o = await Self.away { Self.outline(clip.zone) }
                guard mine == generation else { return }
                outlines[r.left] = o
                if let c = clip.standing { learn([r.left: c]) }
            } catch {
                guard mine == generation, !(error is CancellationError), !Task.isCancelled else { return }
                if await isGone(error) { return check(error) }
                outlines[r.left] = []
            }
            list.refreshWave(r.left)
        }
    }

    // MARK: Actions

    /// Opens the proposal for the chosen recordings, or for the whole group on show if none is chosen.
    func make(_ place: AddRequest.Place) {
        let group = shownGroup
        var picked = chosenRecordings
        if picked.isEmpty, let group { picked = group.members.map { rows.catalog.recordings[$0] } }
        var seen = Set<SampleRef>()
        picked = picked.filter { $0.frames > 0 && seen.insert($0.id).inserted }
        guard work == nil, isConnected, !picked.isEmpty, let audio, let from = sourceFolder else { return }
        let size = picked.reduce(0) { $0 + $1.frames * ($1.isStereo ? 2 : 1) * 4 }
        guard size <= Self.mostToAdd else {
            onMessage?("That is too much audio for a multisample", ["\(many(picked.count, "recording")) would take \(bytes(size)) of memory. Choose fewer, or export them as WAV instead."], nil); return
        }
        let ids = Set(picked.map(\.id))
        // A selection inside one instrument gets the instrument's keys.
        let home = group ?? rows.catalog.groups.first { g in [.keyMap, .instrument].contains(g.kind) && ids.count > 1 && ids.isSubset(of: g.members.map { rows.catalog.recordings[$0].id }) }
        let catalog = rows.catalog, mine = generation, names = rows.bankNames
        let (job, counted) = begin("Reading", picked.count)
        action = Task { [weak self] in
            let r = await LibraryProposal.read(picked, audio, from: from, findRoots: place != .newDrumKit) { counted.send($0) { max($0, $1) } }
            guard let self, mine == self.generation, !Task.isCancelled else { return }
            self.end(job)
            if r.gone { self.lost() }
            guard !r.clips.isEmpty else {
                self.onMessage?("Nothing could be read", LibraryProposal.grouped(r.failures), nil)
                return
            }
            self.auditioner.stop()
            self.proposal = LibraryProposal(place: place, catalog: catalog, group: place == .newDrumKit ? nil : home, clips: r.clips, failures: r.failures, bankNames: names, marked: self.needsCheck, order: picked)
        }
    }
    /// Puts a loop that was cut into slices back together.
    func rebuildLoop() {
        guard let g = shownGroup, rows.catalog.canRebuild(g), work == nil, let audio, let from = sourceFolder else { return }
        let picked = g.members.map { rows.catalog.recordings[$0] }, mine = generation
        let (job, counted) = begin("Reading", picked.count)
        action = Task { [weak self] in
            let r = await LibraryProposal.read(picked, audio, from: from, findRoots: false) { counted.send($0) { max($0, $1) } }
            guard let self, mine == self.generation, !Task.isCancelled else { return }
            self.end(job)
            if r.gone { self.lost() }
            let z = r.failures.isEmpty ? await Self.away { SliceLoop.join(picked.compactMap { r.clips[$0.id]?.zone }) } : nil
            guard let z else { self.onMessage?("The loop could not be rebuilt", r.failures.isEmpty ? ["The slices do not fit together."] : LibraryProposal.grouped(r.failures), nil); return }
            self.onAdd?([z], AddRequest(place: .newMultisample, name: z.name))
        }
    }
    func add(_ p: LibraryProposal) {
        proposal = nil
        // Several multisamples come out only where a key map says so. Each has its own keys.
        for m in p.multisamples where !m.zones.isEmpty { onAdd?(m.zones, AddRequest(place: p.place, name: m.name, isLoop: p.isLoop)) }
    }

    /// Asks about an export of the chosen recordings, or of all that are shown if none is chosen.
    func askExport(_ some: [Recording]? = nil) {
        guard work == nil, isConnected, let library else { return }
        let r = (some ?? (chosen.isEmpty ? shown.map { rows.catalog.recordings[Int($0)] } : chosenRecordings)).filter { $0.frames > 0 }
        guard !r.isEmpty else { return }
        export = LibraryExportRequest(recordings: r, library: library)
    }
    func askExport(bank b: Int) { askExport(rows.rows(in: [.bank(b)], marked: { _ in false })?.map { rows.catalog.recordings[Int($0)] }) }
    func run(_ plan: LibraryExport.Plan, into parent: URL) {
        guard let audio, work == nil else { return }
        export = nil
        let mine = generation, folder: URL
        do { folder = try LibraryExport.newFolder("Arranger Bench Recordings", in: parent) } catch { onMessage?("Nothing was exported", [error.localizedDescription], nil); return }
        let (job, counted) = begin("Exporting", plan.items.count, .exporting)
        exporting = Task { [weak self] in
            let r = await LibraryExport.run(plan, audio: audio, into: folder) { counted.send($0) { max($0, $1) } }
            // Another folder may be open by now. The person still hears how it went.
            guard let self else { return }
            self.end(job)
            if r.sourceGone, mine == self.generation { self.lost() }
            let (title, lines) = Self.summary(r, plan.items.count)
            self.onMessage?(title, lines, r.written > 0 ? folder : nil)
        }
    }
    nonisolated static func summary(_ r: LibraryExport.Outcome, _ total: Int) -> (String, [String]) {
        var lines = LibraryProposal.grouped(r.failures)
        if r.skipped > 0 { lines.insert("Stopped before the other \(many(r.skipped, "file")). What was written is complete.", at: 0) }
        if !r.hasIndex { lines.append("The list index.csv could not be written.") } else if !lines.isEmpty { lines.append("index.csv in the folder lists every recording and what happened to it.") }
        return (r.written == total ? "Exported \(many(total, "file"))" : r.written == 0 ? "Nothing was exported" : "Exported \(r.written.formatted()) of \(many(total, "file"))", lines)
    }
    func stopWork() {
        guard var w = work, !w.isStopping else { return }
        guard w.kind == .exporting else { action?.cancel(); work = nil; return }
        // An export still finishes the files it is writing and then reports.
        exporting?.cancel()
        w.text = "Stopping"; w.isStopping = true; work = w
    }
    private func begin(_ text: String, _ total: Int, _ kind: Work.Kind = .reading) -> (UUID, Relay<Int>) {
        let w = Work(text: text, total: total, kind: kind)
        work = w
        return (w.id, Relay(every: 0.1) { [weak self] n in if self?.work?.id == w.id { self?.work?.done = n } })
    }
    /// Something else may have been started since.
    private func end(_ job: UUID) { if work?.id == job { work = nil } }
    /// For a single recording dragged out.
    func fail(_ e: any Error) async { onMessage?("A recording could not be exported", [LibraryExport.reason(e, gone: await isGone(e))], nil) }
    func copyNames() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(chosenRecordings.map(\.name).joined(separator: "\n"), forType: .string)
    }
    func showBank(of r: Recording) { if let library { NSWorkspace.shared.activateFileViewerSelecting([library.banks[r.left.bank].url]) } }
}

/// What the sidebar shows. Apart from `LibraryModel`, so that moving through the list never lays out hundreds of rows here.
@MainActor final class LibrarySide: ObservableObject {
    struct Row: Identifiable { var place: LibraryPlace, name: String, detail = "", isBare = false, count: Int, problem: String?, fault = "", isExact = false; var id: LibraryPlace { place } }
    @Published var places: Set<LibraryPlace> = [.all] { didSet { if places != oldValue { onChange() } } }
    @Published fileprivate(set) var checks = 0
    /// The groups that are folded out.
    @Published var open = Set<LibraryPlace>()
    /// Set together with `banks`, which tells SwiftUI.
    fileprivate(set) var total = 0, copies = 0, copyBytes = 0, instruments: [Row] = [], loops: [Row] = [], folders: [Row] = [], missing: [String] = []
    @Published fileprivate(set) var banks: [Row] = []
    @Published fileprivate(set) var work: LibraryModel.Work?
    /// The slow second look was stopped before its end.
    @Published fileprivate(set) var paused = false
    /// The groups that the search leaves, by id. Nil without a search.
    @Published private(set) var matching: Set<String>?
    var onChange: () -> Void = {}

    fileprivate func narrow(to ids: Set<String>?) { if matching != ids { matching = ids } }
    /// What the search leaves of a list. A chosen line stays, or nothing would say where the list is.
    func shown(_ rows: [Row]) -> [Row] {
        guard let matching else { return rows }
        return rows.filter { if case .group(let id) = $0.place { return matching.contains(id) || places.contains($0.place) }; return true }
    }
    fileprivate func reset() { matching = nil; places = [.all]; total = 0; checks = 0; copies = 0; copyBytes = 0; instruments = []; loops = []; folders = []; banks = []; missing = []; work = nil; paused = false; open = [] }
    fileprivate func show(_ r: LibraryRows, _ l: BankLibrary) {
        func list(_ p: LibraryPlace) -> [Row] {
            r.catalog.groups.enumerated().filter { LibraryRows.place(of: $1.kind) == p }.map { i, g in
                let lost = r.catalog.missingSamples(in: g), gaps = g.missing.count, have = Set(g.members).count
                return Row(place: .group(g.id), name: g.name, detail: r.details[i].text, isBare: r.details[i].isBare, count: have, problem: lost > 0 ? "\(many(lost, "sample")) of this instrument \(lost == 1 ? "is" : "are") in none of the open banks." : gaps > 0 ? "\(many(gaps, "slice")) \(gaps == 1 ? "is" : "are") missing." : nil, fault: lost > 0 ? "\(many(lost, "sample")) missing" : gaps > 0 ? "\(have.formatted()) of \((have + gaps).formatted()) slices" : "", isExact: g.kind == .keyMap)
            }.map { ($0, ($0.isExact ? 0 : 1, $0.isBare ? 1 : 0, LibraryRows.sortKey($0.name), LibraryRows.sortKey($0.detail))) }.sorted { $0.1 < $1.1 }.map(\.0)
        }
        let bad = Dictionary(l.failures.map { ($0.url, LibraryExport.reason($0.error)) }) { a, _ in a }
        total = r.count; copies = r.spare.count; copyBytes = r.spare.bytes
        instruments = list(.instruments); loops = list(.loops); folders = list(.folders); missing = r.catalog.missingBanks
        banks = l.banks.enumerated().map { i, b in
            Row(place: .bank(i), name: r.bankNames[i], count: r.bankCounts[i], problem: bad[b.url] ?? (b.missing.isEmpty ? nil : "\(many(b.missing.count, "recording")) could not be read: the file is cut off or damaged there."), fault: bad[b.url] != nil ? "Can't be read" : b.missing.isEmpty ? "" : "\(b.missing.count.formatted()) can't be read")
        }
    }
}

/// Passes news from any thread to the main one, at most every so often, and never loses the last.
final class Relay<T>: @unchecked Sendable {
    private let lock = NSLock(), wait: Double, act: @MainActor (T) -> Void
    private var held: T?, waiting = false
    init(every s: Double, _ act: @escaping @MainActor (T) -> Void) { wait = s; self.act = act }
    /// `merge` joins news that is still waiting with the new.
    func send(_ x: T, _ merge: (T, T) -> T) {
        let start = lock.withLock { () -> Bool in held = held.map { merge($0, x) } ?? x; defer { waiting = true }; return !waiting }
        if start { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.flush() } }
    }
    func flush() {
        let x = lock.withLock { () -> T? in defer { held = nil; waiting = false }; return held }
        if let x { MainActor.assumeIsolated { act(x) } }
    }
}
