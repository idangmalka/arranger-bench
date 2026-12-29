import BenchCore
import SwiftUI
import UniformTypeIdentifiers

/// What a sheet does to the open style.
enum StyleJob: String, Identifiable { case copy, bars, table, track; var id: Self { self } }

/// The same items in the Style menu and beside the sections.
struct StyleJobItems: View {
    let model: AppModel
    var body: some View {
        Button("Copy from Another Style…") { open(.copy) }
        Button("Insert, Cut or Duplicate Bars…") { open(.bars) }.disabled(model.cv == nil)
        Button("Chord Table…") { open(.table) }.disabled(model.cv == nil)
        Button("NTT and Key Range…") { open(.track) }.disabled(model.cv == nil || model.track.isDrums)
    }
    private func open(_ j: StyleJob) { model.commitEdits(); model.stop(); model.styleJob = j }
}

struct StyleJobSheet: View {
    let job: StyleJob
    var body: some View {
        switch job {
        case .copy: StyleCopySheet()
        case .bars: BarsSheet()
        case .table: ChordTableSheet()
        case .track: TransposeSheet()
        }
    }
}

extension AppModel {
    /// Copies music in one step that can be undone, and says what could not come along. False if nothing was copied.
    @discardableResult func take(_ c: StyleCopy, from other: Style?, name: String? = nil) -> Bool {
        commitEdits()
        do {
            let r = try style.copying(c, from: other)
            editStyle("Copy \(c.what.rawValue)") { $0 = r.style }
            if !r.notes.isEmpty { announce("Copied \(name.map { "from “\($0)”" } ?? "to \(c.to.title)")", r.notes, warning: true) }
            return true
        } catch { fail("This can't be copied", error); return false }
    }
}

/// A line under a job: what is wrong, or what to know.
private struct JobNote: View {
    let text: String
    var isWarning = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) { if isWarning { WarningMark() }; Text(text).foregroundStyle(isWarning ? .primary : .secondary) }
            .font(.callout).fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }
}

// MARK: - Copy

struct StyleCopySheet: View {
    @EnvironmentObject var model: AppModel
    /// The style the music comes from. Nil is the open one.
    @State var other: Style?
    @State var entries: [AppModel.StyleChoice.Entry] = []
    @State private var picked: AppModel.StyleChoice.Entry?
    @State private var search = ""
    @State private var reading = false
    @State private var trouble: [String] = []
    @State private var what = StyleCopy.What.section
    @State private var from = PartID(.variation, 1)
    @State private var to = PartID(.variation, 1)
    @State private var fromTrack = StyleTrack.drum
    @State private var toTrack = StyleTrack.drum
    @State private var result: StyleCopy.Result?
    @State private var refusal: String?
    @State private var isReady = false
    /// Counts the styles read. Two in one bank can have the same name.
    @State private var reads = 0

    init(other: Style? = nil, entries: [AppModel.StyleChoice.Entry] = [], what: StyleCopy.What = .section) {
        _other = State(initialValue: other); _entries = State(initialValue: entries); _what = State(initialValue: what)
    }

    private var source: Style { other ?? model.style }
    private var copy: StyleCopy {
        func plain(_ p: PartID) -> PartID { what == .section ? PartID(p.element, p.number) : p }
        return StyleCopy(what, from: plain(from), to: plain(to), track: fromTrack, onto: toTrack)
    }
    private struct Key: Equatable { var copy: StyleCopy, reads: Int, other: Bool }

    var body: some View {
        let replaces = replaced
        FitSheet {
            Text("Copy from Another Style").font(.title2.bold())
            HStack {
                Text(other == nil ? "From: this style" : "From: “\(source.name)”").lineLimit(1)
                Spacer()
                if other != nil { Button("Use This Style") { other = nil; picked = nil; reading = false; entries = []; trouble = []; start() } }
                Button("Choose a File…") { choose() }.disabled(reading)
            }
        } content: {
            if reading { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading…") } }
            if entries.count > 1 {
                TextField("Search \(entries.count) styles and pads", text: $search).textFieldStyle(.roundedBorder)
                List(selection: $picked) {
                    ForEach(search.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(search) }) { Text($0.name + ($0.isPad ? " (pad)" : "")).tag($0) }
                }.frame(height: 130).accessibilityLabel("Styles and pads in the file")
            }
            ForEach(trouble, id: \.self) { JobNote(text: $0, isWarning: true) }
            if source.hasNotes {
                Picker("Copy", selection: $what) { ForEach(StyleCopy.What.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).fixedSize()
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow { Text("From"); PlacePicker(label: "From", part: $from, track: $fromTrack, what: what, style: source, onlyFull: true) }
                    GridRow { Text("To"); PlacePicker(label: "To", part: $to, track: $toTrack, what: what, style: model.style, onlyFull: false) }
                }
                if isOnItself { JobNote(text: "Choose where the copy goes, or a file to copy from.") } else if let refusal { JobNote(text: refusal, isWarning: true) } else if let result {
                    if let replaces { JobNote(text: replaces, isWarning: true) }
                    if !result.notes.isEmpty {
                        Text("What to know").font(.headline)
                        ForEach(result.notes, id: \.self) { JobNote(text: $0) }
                    }
                }
            } else if !reading { JobNote(text: other == nil ? "The open style has no notes. Choose a file to copy from." : "This style has no notes.") }
        } bottom: {
            Button("Cancel") { model.styleJob = nil }.keyboardShortcut(.cancelAction)
            Button("Copy") { finish() }.keyboardShortcut(.defaultAction).disabled(result == nil || !isReady || reading)
        }
        .onAppear { start(); to = model.part; toTrack = model.track }
        .onChange(of: picked) { if let picked { read(picked) } }
        .onChange(of: fromTrack) { if fromTrack.isDrums != toTrack.isDrums || other != nil { toTrack = fromTrack } }
        // Working it out reads the file behind the style, which may take a moment.
        .task(id: Key(copy: copy, reads: reads, other: other != nil)) {
            isReady = false
            let c = copy, mine = model.style, theirs = other
            guard source.hasNotes else { result = nil; refusal = nil; return }
            let r = await Task.detached(priority: .userInitiated) { Result { try mine.copying(c, from: theirs) } }.value
            guard !Task.isCancelled else { return }
            switch r { case .success(let x): result = x; refusal = nil; case .failure(let e): result = nil; refusal = e.localizedDescription }
            isReady = true
        }
    }
    private var isOnItself: Bool { let c = copy; return other == nil && c.from == c.to && (what != .track || fromTrack == toTrack) }
    private var replaced: String? {
        let there = what == .section ? (1...to.element.chordVariations).contains { model.style.parts[PartID(to.element, to.number, $0)]?.isEmpty == false }
            : what == .variation ? model.style.parts[to]?.isEmpty == false : model.style.parts[to]?.tracks[toTrack.rawValue].notes.isEmpty == false
        return there ? "This replaces \(what == .section ? "all of \(to.title)" : what == .variation ? to.name : "\(to.name), \(toTrack.title)"). Undo brings it back." : nil
    }
    private func start() {
        let all = source.exportedParts
        from = all.contains(model.part) ? model.part : all.first ?? from
        let t = source.parts[from]?.tracks ?? []
        fromTrack = t.indices.contains(model.track.rawValue) && !t[model.track.rawValue].notes.isEmpty ? model.track : StyleTrack.allCases.first { t.indices.contains($0.rawValue) && !t[$0.rawValue].notes.isEmpty } ?? .drum
    }
    private func finish() {
        guard let result else { return }
        let c = copy, name = other?.name
        model.styleJob = nil
        model.editStyle("Copy \(c.what.rawValue)") { $0 = result.style }
        if model.style.parts[c.to] == nil, let first = (1...c.to.element.chordVariations).map({ PartID(c.to.element, c.to.number, $0) }).first(where: { model.style.parts[$0] != nil }) { model.select(first) } else { model.select(c.to) }
        if c.what == .track { model.track = c.toTrack }
        // They were read before the button was pressed, but some ask for something to be done.
        if !result.notes.isEmpty { model.announce("Copied to \(c.to.title)\(name.map { " from “\($0)”" } ?? "")", result.notes, warning: false) }
    }
    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false; p.canChooseDirectories = true
        p.allowedContentTypes = AppModel.styleTypes.compactMap { UTType(filenameExtension: $0) } + [.folder]
        p.message = "Choose a style bank, a style, a pad file or a MIDI file. It is only read."
        guard model.whileAsking({ p.runModal() }) == .OK, let u = p.url else { return }
        reading = true; trouble = []
        Task {
            let r = await Task.detached(priority: .userInitiated) { AppModel.styleEntries(in: AppModel.look(in: [u]), Job()) }.value
            reading = false
            guard !r.entries.isEmpty else { trouble = r.problems.isEmpty ? ["No style or pad was found in “\(u.lastPathComponent)”."] : r.problems; return }
            entries = r.entries; trouble = r.problems; search = ""
            if picked == r.entries.first { read(r.entries[0]) } else { picked = r.entries.first }
        }
    }
    private func read(_ e: AppModel.StyleChoice.Entry) {
        reading = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { Result { try AppModel.load(e) } }.value
            // Another one may have been picked in the meantime.
            guard picked == e else { if picked == nil { reading = false }; return }
            reading = false; reads += 1; result = nil; isReady = false
            switch r {
            case .success(let x): other = x.style; trouble = []; start()
            case .failure(let error): other = nil; result = nil; trouble = ["“\(e.name)” can't be read. \(error.localizedDescription)"]
            }
        }
    }
}

/// A section, and where it matters a chord variation and a track.
private struct PlacePicker: View {
    let label: String
    @Binding var part: PartID
    @Binding var track: StyleTrack
    let what: StyleCopy.What, style: Style, onlyFull: Bool

    var body: some View {
        let sections = PartID.Element.allCases.flatMap { e in (1...e.count).map { PartID(e, $0) } }
        HStack(spacing: 10) {
            Picker("\(label) section", selection: Binding(get: { PartID(part.element, part.number) }, set: { p in
                let cvs = (1...p.element.chordVariations).filter { style.parts[PartID(p.element, p.number, $0)]?.isEmpty == false }
                part = PartID(p.element, p.number, cvs.contains(part.cv) ? part.cv : cvs.first ?? 1)
            })) {
                ForEach(sections.filter { !onlyFull || full($0) || $0 == PartID(part.element, part.number) }, id: \.self) { Text($0.title + (onlyFull || full($0) ? "" : " (empty)")).tag($0) }
            }.labelsHidden().frame(width: 150)
            if what != .section {
                Picker("\(label) chord variation", selection: Binding(get: { part.cv }, set: { part.cv = $0 })) {
                    ForEach((1...part.element.chordVariations).filter { n in !onlyFull || n == part.cv || style.parts[PartID(part.element, part.number, n)]?.isEmpty == false }, id: \.self) { Text("Chord variation \($0)").tag($0) }
                }.labelsHidden().frame(width: 160)
            }
            if what == .track {
                Picker("\(label) track", selection: $track) {
                    ForEach(StyleTrack.allCases) { t in
                        let n = style.parts[part]?.tracks[t.rawValue].notes.count ?? 0
                        Text("\(t.title) (\(n == 0 ? "empty" : "\(n) notes"))").tag(t)
                    }
                }.labelsHidden().frame(width: 150)
            }
        }
    }
    private func full(_ p: PartID) -> Bool { (1...p.element.chordVariations).contains { style.parts[PartID(p.element, p.number, $0)]?.isEmpty == false } }
}

// MARK: - Bars

struct BarsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var job: BarJob
    @State private var first = 1
    @State private var count = 1
    @State private var all = true
    init(job: BarJob = .insert) { _job = State(initialValue: job) }

    var body: some View {
        let cv = model.cv ?? ChordVariation(), range = (first - 1)..<(first - 1 + count), why = cv.refusal(job, range), others = siblings
        let short = all ? others.filter { model.style.parts[$0]!.refusal(job, range) != nil } : []
        let ids = all ? [model.part] + others : [model.part], strums = model.style.tracks(of: ids, where: \.isGuitar)
        FitSheet {
            Text("Insert, Cut or Duplicate Bars").font(.title2.bold())
            Text("\(model.part.name) has \(cv.bars) bar\(cv.bars == 1 ? "" : "s") of \(cv.beats)/\(cv.beatUnit). All eight tracks change together.").foregroundStyle(.secondary)
        } content: {
            Picker("Job", selection: $job) { Text("Insert").tag(BarJob.insert); Text("Cut").tag(BarJob.cut); Text("Duplicate").tag(BarJob.duplicate) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text(job == .insert ? "Before bar" : "First bar")
                    ValueField(label: "Bar", value: first, range: 1...(cv.bars + 1), step: { first = min(cv.bars + 1, max(1, first + $0)) }) { first = $0 }
                }
                GridRow {
                    Text("Number of bars")
                    ValueField(label: "Number of bars", value: count, range: 1...32, step: { count = min(32, max(1, count + $0)) }) { count = $0 }
                }
            }
            if !others.isEmpty { Toggle("Also in the other chord variations of \(model.part.title)", isOn: $all) }
            if let why { JobNote(text: why, isWarning: true) } else {
                JobNote(text: explained(range))
                if !short.isEmpty { JobNote(text: "\(PartID.list(short)) stay\(short.count == 1 ? "s" : "") as \(short.count == 1 ? "it is" : "they are"), because the length does not allow it.", isWarning: true) }
                if !strums.isEmpty { JobNote(text: "\(strums.map(\.title).joined(separator: ", ")) hold\(strums.count == 1 ? "s" : "") strumming commands. Some set the chord for those after them, so listen to the result on the keyboard.", isWarning: true) }
                if ids.contains(where: { model.style.parts[$0]?.changesTempo == true }) { JobNote(text: "The original changes its tempo in this section. A saved Korg file keeps those changes at their old bars.", isWarning: true) }
            }
        } bottom: {
            Button("Cancel") { model.styleJob = nil }.keyboardShortcut(.cancelAction)
            Button(job.rawValue) {
                // The last number may still be being typed.
                model.commitEdits()
                DispatchQueue.main.async { finish() }
            }.keyboardShortcut(.defaultAction).disabled(why != nil)
        }
    }
    private var siblings: [PartID] { (1...model.part.element.chordVariations).map { PartID(model.part.element, model.part.number, $0) }.filter { $0 != model.part && model.style.parts[$0]?.isEmpty == false } }
    private func explained(_ r: Range<Int>) -> String {
        let bars = r.count == 1 ? "bar \(first)" : "bars \(first) to \(r.upperBound)"
        return switch job {
        case .insert: "\(r.count) empty bar\(r.count == 1 ? "" : "s") \(first > (model.cv?.bars ?? 1) ? "at the end" : "before bar \(first)"). A note that rings into \(r.count == 1 ? "it" : "them") keeps its length."
        case .cut: "Takes out \(bars). A note that began before and ends inside is shortened."
        case .duplicate: "Plays \(bars) again right after."
        }
    }
    private func finish() {
        let range = (first - 1)..<(first - 1 + count), ids = all ? [model.part] + siblings : [model.part]
        guard model.cv?.refusal(job, range) == nil else { return }
        model.editStyle(job.rawValue) { s in _ = s.apply(job, range, to: ids) }
        model.styleJob = nil
    }
}

// MARK: - Chord Table

struct ChordTableSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var table: [Int]?
    @State private var was: [Int]?

    var body: some View {
        let id = PartID(model.part.element, model.part.number), cvs = (1...id.element.chordVariations).filter { model.style.parts[PartID(id.element, id.number, $0)]?.isEmpty == false }
        let silent = Set(table ?? []).subtracting(cvs).sorted(), idle = cvs.filter { !(table ?? []).contains($0) }
        FitSheet {
            Text("Chord Table of \(id.title)").font(.title2.bold())
            Text("Which chord variation plays when you play each chord.").foregroundStyle(.secondary)
        } content: {
            if let table {
                HStack(alignment: .top, spacing: 36) {
                    ForEach([0, 1], id: \.self) { side in
                        let half = (table.count + 1) / 2
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                            ForEach(Array(table.indices).filter { ($0 < half) == (side == 0) }, id: \.self) { i in
                                GridRow {
                                    Text(Style.tableChords[i])
                                    Picker(Style.tableChords[i], selection: Binding(get: { table[i] }, set: { self.table![i] = $0 })) {
                                        ForEach(Set(cvs + [table[i]]).sorted(), id: \.self) { Text("Chord variation \($0)\(cvs.contains($0) ? "" : " (empty)")").tag($0) }
                                    }.labelsHidden().frame(width: 170)
                                }
                            }
                        }
                    }
                }.controlSize(.small)
                Menu("Give All Chords To") { ForEach(cvs, id: \.self) { n in Button("Chord variation \(n)") { self.table = table.map { _ in n } } } }.fixedSize().disabled(cvs.isEmpty)
                if cvs.count < 2 { JobNote(text: "\(id.title) has \(cvs.isEmpty ? "no notes yet" : "one chord variation, so there is nothing to choose between").") }
                if !silent.isEmpty, !cvs.isEmpty { JobNote(text: "Chord variation\(silent.count == 1 ? "" : "s") \(silent.map(String.init).joined(separator: ", ")) \(silent.count == 1 ? "has" : "have") no notes, so these chords would be silent.", isWarning: true) }
                if cvs.count > 1, !idle.isEmpty { JobNote(text: "No chord plays chord variation\(idle.count == 1 ? "" : "s") \(idle.map(String.init).joined(separator: ", ")).") }
                if model.style.stage != nil { JobNote(text: "On a Pa5X each track has a Chord Table of its own. If you change this one, all tracks of \(id.title) follow it.") } else if model.style.korg == nil { JobNote(text: "A MIDI file can't hold the Chord Table. The keyboard notes list it, so that you can set it on the keyboard.") } else if table.count < Style.tableChords.count {
                    JobNote(text: "This bank is of an older kind, whose table has no \(Style.tableChords[table.count...].joined(separator: " and ")).")
                }
            } else { JobNote(text: "This style names chords that Korg's Chord Table does not have, so the table can't be changed here. The checklist shows them.") }
        } bottom: {
            if table != was { Button("Reset") { table = was } }
            Button("Cancel") { model.styleJob = nil }.keyboardShortcut(.cancelAction)
            Button("Set Chord Table") {
                if let table { model.editStyle("Change Chord Table") { $0.setChordTable(table, for: id) } }
                model.styleJob = nil
            }.keyboardShortcut(.defaultAction).disabled(table == nil || table == was)
        }
        .onAppear { if was == nil { was = model.style.chordTable(id); table = was } }
    }
}

// MARK: - NTT and key range

struct TransposeSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var ntt: Int?
    @State private var low = 21
    @State private var high = 108
    @State private var limit: String?
    @State private var nttLimit: String?
    @State private var start: [Int?]?

    var body: some View {
        let t = model.track, d = model.cv?.tracks[t.rawValue] ?? TrackData(), section = PartID(model.part.element, model.part.number), choices = TrackData.nttChoices(t, isStage: model.style.stage != nil)
        FitSheet {
            Text("NTT and Key Range of \(t.title)").font(.title2.bold())
            Text("How the keyboard fits this track to the chord you play. One setting for all chord variations of \(section.title).").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } content: {
            if let limit { JobNote(text: limit, isWarning: true) } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("NTT")
                        Picker("NTT", selection: $ntt) {
                            if ntt == nil { Text("Not set").tag(Int?.none) }
                            if let n = ntt, !choices.contains(n) { Text(TrackData.nttName(n)).tag(Optional(n)) }
                            ForEach(choices, id: \.self) { Text(TrackData.nttName($0)).tag(Optional($0)) }
                        }.labelsHidden().frame(width: 230).disabled(nttLimit != nil)
                    }
                    GridRow {
                        Text("Lowest key")
                        ValueField(label: "Lowest key", value: low, range: TrackData.lowKeys, isKey: true, step: { low = min(TrackData.lowKeys.upperBound, max(0, low + $0)) }) { low = $0 }
                    }
                    GridRow {
                        Text("Highest key")
                        ValueField(label: "Highest key", value: high, range: TrackData.highKeys, isKey: true, step: { high = min(127, max(TrackData.highKeys.lowerBound, high + $0)) }) { high = $0 }
                    }
                }
                if let nttLimit { JobNote(text: nttLimit, isWarning: true) } else if let ntt { JobNote(text: MixerView.nttHelp(ntt)) }
                JobNote(text: "The keyboard moves notes that would fall outside these keys back into the range.")
                if low > high { JobNote(text: "The lowest key is above the highest.", isWarning: true) }
                if model.style.stage != nil { JobNote(text: "The file names these settings, but which number stands for which NTT was worked out from Korg's older style banks. Only values found in real Pa5X styles are offered as NTT. The Mac's preview ignores both.") } else if model.style.korg != nil { JobNote(text: "The places of these settings in the file were worked out by comparing 505 public Korg styles. Only NTT values found there are offered, and only key limits between the lowest and the highest found. The Mac's preview ignores them.") } else { JobNote(text: "A MIDI file can't hold these. The keyboard notes list them, so that you can set them on the keyboard. The Mac's preview ignores them.") }
            }
        } bottom: {
            Button(limit == nil ? "Cancel" : "Close") { model.styleJob = nil }.keyboardShortcut(.cancelAction)
            if limit == nil {
                Button("Set") {
                    // The last key may still be being typed. The same values again change nothing.
                    model.commitEdits()
                    DispatchQueue.main.async {
                        guard low <= high else { return }
                        if start != [ntt, low, high] { model.editStyle("Change NTT and Key Range") { $0.setTranspose(section, t, ntt: ntt, low: low, high: high) } }
                        model.styleJob = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(low > high)
            }
        }
        .onAppear {
            guard start == nil else { return }
            ntt = d.ntt; low = d.lowKey ?? 21; high = d.highKey ?? 108; start = [d.ntt, d.lowKey, d.highKey]
            limit = model.style.settingsLimit(model.part, t); nttLimit = model.style.nttLimit(model.part)
        }
    }
}

// MARK: - Before export

/// Says as soon as an edit makes it so that the style can't be saved in the format it came in. The same writer that exports is asked.
struct SaveWarning: View {
    @EnvironmentObject var model: AppModel
    @State private var problems: [String] = []
    @State private var shows = false

    nonisolated static func problems(_ s: Style) -> [String] {
        guard s.korg != nil || s.stage != nil, s.hasNotes else { return [] }
        do { return try s.korg != nil ? KorgStyleWriter.write(s).problems : KorgStageWriter.write(s).problems } catch { return [error.localizedDescription] }
    }
    var body: some View {
        let format = model.style.korg != nil ? ".STY" : ".STG"
        VStack(spacing: 0) {
            if !problems.isEmpty {
                HStack(spacing: 6) {
                    WarningMark()
                    Text("As it is now, this style can't be saved as \(format): \(problems[0])").lineLimit(1).truncationMode(.tail).help(problems.joined(separator: "\n\n"))
                    Button(problems.count == 1 ? "Show" : "Show All \(problems.count)") { shows = true }.popover(isPresented: $shows, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Why it can't be saved as \(format)").font(.headline)
                            ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(problems, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 260)
                            Text("A MIDI file can still be exported, and the project can be saved.").font(.callout).foregroundStyle(.secondary)
                        }.padding(16).frame(width: 420)
                    }
                    Spacer(minLength: 0)
                }.font(.callout).controlSize(.small).padding(.horizontal, 12).padding(.vertical, 5)
                Divider()
            }
        }
        // After a pause, because a large style takes a moment.
        .task(id: model.revision) {
            let s = model.style
            guard s.korg != nil || s.stage != nil else { problems = []; return }
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) { Self.problems(s) }.value
            if !Task.isCancelled, found != problems { problems = found }
        }
    }
}
