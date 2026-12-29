import BenchCore
import SwiftUI

/// A multisample or drum kit as the app would make it, for the person to look over before anything changes.
struct LibraryProposal: Identifiable {
    struct Clip: Sendable { var zone: Zone, standing: LibraryAudio.Standing?, root: RootGuess? }
    struct Line: Identifiable {
        var recording: Recording, bank: String, own: [String], included = true
        /// What only the layout shows. A line that is left out keeps what was last said about it.
        var sharesRoot = false, isFar = false
        var doubts: [String] { own + (sharesRoot ? ["Same root key as another recording"] : isFar ? ["Far from its root key"] : []) }
        /// As they come out with the lines now ticked. Several for a recording that lies on more than one stretch of keys.
        var zones: [Zone] = []
        var id: SampleRef { recording.id }
    }
    let id = UUID()
    var place: AddRequest.Place, name: String
    private(set) var lines: [Line] = [], multisamples: [Multisample] = [], failures: [LibraryExport.Failure]
    /// Where the keys come from.
    private(set) var source = ""
    /// Nothing here has a clear pitch, as with drums and loops. It is said once for all of them, with a drum kit as the way out.
    private(set) var isUnpitched = false
    private let catalog: Catalog, clips: [SampleRef: Clip]
    private var group: RecordingGroup?
    /// The slices of a loop keep their order, whatever it is called.
    private let isLoop: Bool

    init(place: AddRequest.Place, catalog: Catalog, group: RecordingGroup?, clips: [SampleRef: Clip], failures: [LibraryExport.Failure], bankNames: [String], marked: (Recording) -> Bool, order: [Recording]) {
        isLoop = group?.kind == .slices
        self.place = place; self.catalog = catalog; self.clips = clips; self.failures = failures
        var some = group
        some?.members = group?.members.filter { clips[catalog.recordings[$0].id] != nil } ?? []
        self.group = some
        name = group?.name ?? LibraryRows.sharedName(order.map(\.name)) ?? (place == .newDrumKit ? "New Drum Kit" : Multisample.unnamed)
        isUnpitched = place != .newDrumKit && group?.kind != .keyMap && !clips.isEmpty && clips.values.allSatisfy { $0.root?.isClear != true }
        for r in order {
            guard let c = clips[r.id] else { continue }
            var doubts: [String] = []
            if marked(r) || c.standing?.certainty == .check { doubts.append("Check the sound by ear") } else if c.standing?.pick == .unheard { doubts.append("Best guess, not listened to") }
            if place != .newDrumKit, group?.kind != .keyMap, !isUnpitched, let d = c.root?.doubt { doubts.append(d) }
            if r.pairing == .probablePair { doubts.append("Left and right may not belong together") }
            if r.pairing == .otherSideMissing { doubts.append("Other side missing") }
            lines.append(Line(recording: r, bank: bankNames.indices.contains(r.left.bank) ? bankNames[r.left.bank] : "", own: doubts))
        }
        arrange()
    }
    var includedCount: Int { lines.reduce(0) { $0 + ($1.included ? 1 : 0) } }
    var zoneCount: Int { multisamples.reduce(0) { $0 + $1.zones.count } }

    mutating func include(_ id: SampleRef, _ on: Bool) { if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].included = on; arrange() } }
    /// The same recordings as a drum kit. It asks nothing about pitch.
    mutating func makeDrumKit() {
        if name == Multisample.unnamed { name = "New Drum Kit" }
        place = .newDrumKit; isUnpitched = false; group = nil
        arrange()
    }
    /// Without those to check, something is still left.
    var canLeaveOutDoubtful: Bool { lines.contains { $0.included && $0.doubts.isEmpty } }
    mutating func includeDoubtful(_ on: Bool) {
        guard on || canLeaveOutDoubtful else { return }
        if on { for i in lines.indices where !lines[i].doubts.isEmpty { lines[i].included = true }; return arrange() }
        // Without those, others may get better keys, so what is only far from its root is looked at again.
        for i in lines.indices where !lines[i].own.isEmpty || lines[i].sharesRoot { lines[i].included = false }
        arrange()
        while canLeaveOutDoubtful, lines.contains(where: { $0.included && !$0.doubts.isEmpty }) { for i in lines.indices where !lines[i].doubts.isEmpty { lines[i].included = false }; arrange() }
    }

    /// Lays the ticked recordings out again. The audio is shared, so this costs little.
    private mutating func arrange() {
        let on = lines.filter(\.included).map(\.recording)
        // The name tells which recording a finished zone came from.
        func tag(_ r: Recording) -> String { "\(r.left.bank):\(r.left.sample)" }
        let tagged = on.map { r -> (Recording, Clip) in var c = clips[r.id]!; c.zone.name = tag(r); return (r, c) }
        var made: [Multisample] = [], isDrums = false
        if place != .newDrumKit, let group, group.kind == .keyMap || group.kind == .instrument {
            made = catalog.zones(for: group, clips: Dictionary(uniqueKeysWithValues: tagged.map { ($0.0.id, $0.1.zone) }))
        }
        // An instrument whose names hold no notes is laid out like any other choice.
        if made.contains(where: { !$0.zones.isEmpty }) || group?.kind == .keyMap && place != .newDrumKit, let group {
            source = group.kind == .keyMap ? "Keys come from the set's own key map." : "Notes come from the names, the octave from the sound."
        } else {
            let pitched = tagged.filter { $0.1.root?.note != nil }.count
            let drums = place == .newDrumKit || pitched * 2 < tagged.count || !isLoop && Multisample.isNamedAsKit(on.map { Zone(name: $0.name, sampleRate: 44100, channels: []) })
            // The layout goes by the real names.
            var tags: [UUID: String] = [:]
            isDrums = drums
            source = drums ? isLoop ? "A key for each slice, in their order, and each at its own pitch." : "A key for each drum, by its name where that says which one it is, and each at its own pitch." : "Root keys come from the sound and the names."
            // Parts of 128, each laid out over the whole keyboard, because a multisample holds no more.
            for a in stride(from: 0, to: tagged.count, by: 128) {
                var m = Multisample(name: name, zones: tagged[a..<min(a + 128, tagged.count)].map { r, c in
                    var z = c.zone
                    z.id = UUID(); tags[z.id] = z.name; z.name = r.name
                    if !drums, let n = c.root?.note { z.root = n; z.tune = 0; z.rootFromFile = true }
                    if !drums { z.detected = c.root?.detected }
                    return z
                })
                let left = drums ? m.mapDrums(byName: !isLoop) : m.mapPitched()
                made.append(m)
                if !left.isEmpty { var more = Multisample(name: name, zones: left); more.mapDrums(byName: !isLoop); made.append(more) }
            }
            for m in made.indices { for z in made[m].zones.indices { made[m].zones[z].name = tags[made[m].zones[z].id]! } }
            // Handed over as one, so that it is one step to undo.
            if made.count > 1 { made = [Multisample(name: name, zones: made.flatMap(\.zones))] }
        }
        let names = Dictionary(on.map { (tag($0), $0.name) }) { a, _ in a }
        var found: [String: [Zone]] = [:]
        for m in made.indices { for z in made[m].zones.indices { let t = made[m].zones[z].name; made[m].zones[z].name = names[t] ?? t; found[t, default: []].append(made[m].zones[z]) } }
        for i in lines.indices { lines[i].zones = lines[i].included ? found[tag(lines[i].recording)] ?? [] : [] }
        multisamples = made
        markLayout(drums: place == .newDrumKit || isDrums)
    }
    /// Two recordings for one key can't both be reached: one of them gets keys that belong elsewhere, or none worth having.
    private mutating func markLayout(drums: Bool) {
        let on = lines.indices.filter { lines[$0].included }
        for i in on { lines[i].sharesRoot = false; lines[i].isFar = false }
        // A key map says itself which recording lies where.
        guard !drums, group?.kind != .keyMap else { return }
        var first: [Int: [Int]] = [:]
        // The one that keeps the root key is the first without other doubts.
        for i in on.filter({ lines[$0].own.isEmpty }) + on.filter({ !lines[$0].own.isEmpty }) {
            guard let z = lines[i].zones.first else { continue }
            if first[z.root, default: []].contains(where: { let o = lines[$0].zones[0]; return o.velLow <= z.velHigh && z.velLow <= o.velHigh }) { lines[i].sharesRoot = true } else { first[z.root, default: []].append(i) }
            lines[i].isFar = !lines[i].zones.contains { $0.low <= $0.root && $0.root <= $0.high }
        }
    }
    mutating func finish() { if multisamples.count == 1 { multisamples[0].name = name.trimmingCharacters(in: .whitespaces).isEmpty ? Multisample.unnamed : name } }

    /// Reads a few at a time and works out root keys on the way. What cannot be read is reported, not lost.
    static func read(_ rows: [Recording], _ audio: LibraryAudio, from source: SourceFolder, findRoots: Bool, progress: @escaping @Sendable (Int) -> Void) async -> (clips: [SampleRef: Clip], failures: [LibraryExport.Failure], gone: Bool) {
        await withTaskGroup(of: (Int, Result<Clip, any Error>).self) { group in
            var clips: [SampleRef: Clip] = [:], failures: [(Int, any Error)] = [], next = 0, done = 0
            func add() {
                guard next < rows.count, !Task.isCancelled else { return }
                let i = next, r = rows[i]
                next += 1
                group.addTask {
                    do {
                        let c = try await audio.clip(r)
                        let root = findRoots ? await LibraryModel.away { RootGuess(c.zone, note: r.note) } : nil
                        return (i, .success(Clip(zone: c.zone, standing: c.standing, root: root)))
                    } catch { return (i, .failure(error)) }
                }
            }
            for _ in 0..<6 { add() }
            for await (i, r) in group {
                switch r {
                case .success(let c): clips[rows[i].id] = c
                case .failure(let e): if !(e is CancellationError) { failures.append((i, e)) }
                }
                done += 1; progress(done); add()
            }
            let lost = failures.contains { if case BankError.unavailable = $0.1 { true } else { false } }, gone = lost ? await LibraryModel.away { source.isGone } : false
            return (clips, failures.sorted { $0.0 < $1.0 }.map { .init(name: rows[$0.0].name, reason: LibraryExport.reason($0.1, gone: gone)) }, gone)
        }
    }
    /// One line per cause, with a few names.
    static func grouped(_ f: [LibraryExport.Failure]) -> [String] {
        Dictionary(grouping: f, by: \.reason).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { why, all in
            "\(many(all.count, "recording")) left out: \(why) (\(all.prefix(4).map { "“\($0.name)”" }.joined(separator: ", "))\(all.count > 4 ? " and \((all.count - 4).formatted()) more" : ""))"
        }
    }
}

extension LibraryProposal {
    static func doubtfulTitle(_ n: Int, leaveOut: Bool) -> String { "\(leaveOut ? "Leave Out" : "Include") \(n) Doubtful" }
}

struct LibraryProposalSheet: View {
    @ObservedObject var library: LibraryModel
    @State var proposal: LibraryProposal
    @Environment(\.dismiss) private var dismiss

    private var title: String { switch proposal.place { case .newMultisample: "New Multisample"; case .currentMultisample: "Add to Current Multisample"; case .newDrumKit: "New Drum Kit" } }
    private func keys(_ l: LibraryProposal.Line) -> String {
        guard l.included else { return "Left out" }
        guard let z = l.zones.first else { return "No key" }
        let first = z.low == z.high ? noteName(z.low) : "\(noteName(z.low)) – \(noteName(z.high))"
        return l.zones.count > 1 ? "\(first) and \(l.zones.count - 1) more" : first
    }
    var body: some View {
        let p = proposal, doubtful = p.lines.filter { !$0.doubts.isEmpty }.count
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            if p.place != .currentMultisample {
                HStack { Text("Name"); TextField("Name", text: $proposal.name).textFieldStyle(.roundedBorder).frame(maxWidth: 300).disabled(p.multisamples.count > 1) }
            }
            if p.isUnpitched {
                HStack(alignment: .firstTextBaseline) {
                    Label("\(p.lines.count == 1 ? "This recording has" : "None of these recordings has") a clear pitch, as with drums and loops. A drum kit gives each one its own key and never changes its pitch.", systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Make a New Drum Kit Instead") { proposal.makeDrumKit() }
                }
            }
            Text(p.place == .currentMultisample ? "The recordings take the free keys. The keys below are a suggestion." : p.source).foregroundStyle(Color.quiet)
            Table(p.lines) {
                TableColumn("Use") { l in
                    Toggle("Use “\(l.recording.name)”", isOn: Binding(get: { l.included }, set: { proposal.include(l.id, $0) })).labelsHidden().toggleStyle(.checkbox)
                }.width(30)
                TableColumn("Recording") { l in Text(l.recording.name).lineLimit(1).help("\(l.recording.name), \(l.bank)") }.width(min: 120, ideal: 160)
                TableColumn("Root") { l in Text(l.zones.first.map { noteName($0.root) } ?? "").monospacedDigit() }.width(40)
                TableColumn("Keys") { l in Text(keys(l)).monospacedDigit() }.width(min: 70, ideal: 84)
                TableColumn("Velocity") { l in Text(l.zones.first.map { "\($0.velLow) – \($0.velHigh)" } ?? "").monospacedDigit() }.width(64)
                TableColumn("Please check") { l in
                    if !l.doubts.isEmpty { Label(l.doubts.joined(separator: ". "), systemImage: "exclamationmark.triangle").lineLimit(nil).fixedSize(horizontal: false, vertical: true) }
                }.width(min: 200, ideal: 250)
            }.frame(minHeight: 200)
            if !p.failures.isEmpty { ForEach(LibraryProposal.grouped(p.failures), id: \.self) { Label($0, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true) } }
            HStack {
                let on = p.lines.contains { !$0.doubts.isEmpty && $0.included }
                if doubtful > 0, !on || p.canLeaveOutDoubtful {
                    Button(LibraryProposal.doubtfulTitle(doubtful, leaveOut: on)) { proposal.includeDoubtful(!on) }.help("The recordings with a note under “Please check”")
                }
                Text("\(p.includedCount.formatted()) of \(many(p.lines.count, "recording"))\(p.zoneCount > 128 ? ". A multisample holds 128, so this makes several." : "")").foregroundStyle(Color.quiet).monospacedDigit()
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(p.place == .currentMultisample ? "Add" : "Create") { proposal.finish(); library.add(proposal) }.keyboardShortcut(.defaultAction).disabled(p.zoneCount == 0)
            }
        }.padding(20).frame(width: 780, height: 500)
    }
}

/// The question before an export.
struct LibraryExportRequest: Identifiable {
    let id = UUID()
    let recordings: [Recording], library: BankLibrary
}
struct LibraryExportSheet: View {
    @ObservedObject var library: LibraryModel
    let request: LibraryExportRequest
    @State private var options = LibraryExport.Options()
    @State private var plan: LibraryExport.Plan?
    @State private var folder: URL?
    @Environment(\.dismiss) private var dismiss

    init(library: LibraryModel, request: LibraryExportRequest, folder: URL? = nil) {
        self.library = library; self.request = request
        var o = LibraryExport.Options()
        o.folderPerBank = Set(request.recordings.map(\.left.bank)).count > 1
        _options = State(initialValue: o); _folder = State(initialValue: folder)
    }
    private var mustSplit: Bool { request.recordings.count > LibraryExport.filesPerFolder }
    private var free: Int? { folder.flatMap(LibraryExport.freeBytes) }
    private var need: Int? { folder.flatMap { f in plan.map { $0.bytes(on: f) } } }
    private var isShort: Bool { if let n = need, let f = free { return n > f }; return false }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = "Choose where to put the folder with the WAV files."; p.prompt = "Choose"
        if p.runModal() == .OK { folder = p.url }
    }
    var body: some View {
        let unsure = request.recordings.filter(library.needsCheck).count
        VStack(alignment: .leading, spacing: 12) {
            Text("Export \(many(request.recordings.count, "Recording")) as WAV").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                Toggle("One folder per bank", isOn: $options.folderPerBank).disabled(mustSplit).help(mustSplit ? "Needed for so many files. A USB stick can't hold them in one folder." : "")
                Toggle("Keep loops", isOn: $options.keepLoops)
                Toggle("Join left and right into one stereo file", isOn: $options.joinSides)
            }
            Divider()
            if let plan { Text("\(many(plan.items.count, "file")), about \(bytes(plan.bytes)). A list of them, index.csv, comes with it.").monospacedDigit().fixedSize(horizontal: false, vertical: true) } else { Text("Counting…").foregroundStyle(Color.quiet) }
            HStack {
                if let folder {
                    Label(folder.lastPathComponent, systemImage: "folder").lineLimit(1)
                    if let free { Text("\(bytes(free)) free").foregroundStyle(Color.quiet) }
                } else { Text("No folder chosen yet.").foregroundStyle(Color.quiet) }
                Spacer()
                Button(folder == nil ? "Choose Folder…" : "Change…") { choose() }
            }
            if isShort, let need, let free { Label("Not enough room: this needs \(bytes(need)), and \(bytes(free)) is free. Choose another disk or fewer recordings.", systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true) }
            if unsure > 0 { Label("\(many(unsure, "recording")) still \(unsure == 1 ? "needs" : "need") a check by ear. The best guess is exported and marked in index.csv.", systemImage: "questionmark.circle").fixedSize(horizontal: false, vertical: true) }
            Text("The files go into a new folder. Nothing is replaced.").foregroundStyle(Color.quiet)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export") { if let plan, let folder { library.run(plan, into: folder) } }.keyboardShortcut(.defaultAction).disabled(plan == nil || folder == nil || isShort)
            }
        }.padding(20).frame(width: 460)
            .task(id: options) { let o = options; let p = await LibraryModel.away { LibraryExport.plan(request.recordings, in: request.library, o) }; if o == options { plan = p } }
    }
}
