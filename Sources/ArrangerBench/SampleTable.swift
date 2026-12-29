import BenchCore
import SwiftUI
import UniformTypeIdentifiers

/// The samples of one multisample. Sorting and filtering change only what is shown, never the map.
struct SampleTable: View {
    @EnvironmentObject var model: AppModel
    @Binding var finding: Bool
    @State private var order: [KeyPathComparator<Zone>] = []
    @FocusState private var typing: Bool

    private var find: String { model.sampleFilter }

    nonisolated static func rows(_ zones: [Zone], find: String, order: [KeyPathComparator<Zone>]) -> [Zone] {
        // Searched by the names on screen.
        let words = find.split(separator: " "), names = words.isEmpty ? [:] : Multisample(name: "", zones: zones).distinctNames()
        let shown = words.isEmpty ? zones : zones.filter { z in words.allSatisfy { (names[z.id] ?? z.name).range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
        return order.isEmpty ? shown : shown.sorted(using: order)
    }

    var body: some View {
        let names = model.current.distinctNames(), rows = Self.rows(model.current.zones, find: find, order: order), parked = model.current.parked
        VStack(spacing: 0) {
            if finding || !order.isEmpty {
                HStack(spacing: 8) {
                    if finding {
                        TextField("Filter samples by name", text: $model.sampleFilter).textFieldStyle(.roundedBorder).frame(maxWidth: 240).focused($typing)
                            .onExitCommand { close() }.accessibilityLabel("Filter samples by name")
                        Text("\(rows.count) of \(model.current.zones.count)").foregroundStyle(.secondary).monospacedDigit()
                        Button("Done") { close() }
                    }
                    Spacer()
                    if !order.isEmpty { Button("Show in Map Order") { order = [] }.help("Undo the sorting. Sorting never changes the key map.") }
                }.controlSize(.small).padding(.horizontal, 10).padding(.vertical, 5)
                Divider()
            }
            table(rows, names, parked).overlay { if rows.isEmpty { Text("No sample name contains “\(find)”.").foregroundStyle(.secondary) } }
        }
        .onChange(of: finding) { if finding { DispatchQueue.main.async { typing = true } } else { model.sampleFilter = "" } }
        .onChange(of: find) {
            // Commands act on the selection, so it must not hold samples that are out of sight.
            guard !find.isEmpty else { return }
            let seen = Self.rows(model.current.zones, find: find, order: order), keep = model.selection.intersection(seen.map(\.id))
            model.selection = keep.isEmpty ? Set(seen.prefix(1).map(\.id)) : keep
        }
        .onChange(of: model.bank) { close() }
        .onDisappear { close() }
    }
    private func close() { finding = false; model.sampleFilter = "" }

    private func table(_ rows: [Zone], _ names: [UUID: String], _ parked: Set<UUID>) -> some View {
        Table(of: Zone.self, selection: $model.selection, sortOrder: $order) {
            TableColumn("Sample", value: \.name, comparator: .localizedStandard) { z in Text(names[z.id] ?? z.name).lineLimit(1).truncationMode(.middle).help(names[z.id] ?? z.name) }.width(min: 100, ideal: 130)
            TableColumn("Detected") { Detected(zone: $0, isParked: parked.contains($0.id)) }.width(94)
            TableColumn("Root", value: \.root) { Text(noteName($0.root)) }.width(45)
            TableColumn("Tune", value: \.tune) { number("\($0.tune < 0 ? "−" : "")\(abs($0.tune))") }.width(40)
            TableColumn("Keys", value: \.low) { Text($0.low == $0.high ? noteName($0.low) : "\(noteName($0.low)) – \(noteName($0.high))") }.width(90)
            TableColumn("Velocity", value: \.velLow) { Text("\($0.velLow) – \($0.velHigh)").monospacedDigit() }.width(75)
            TableColumn("Length", value: \.duration) { number(String(format: "%.2f s", $0.duration)) }.width(60)
            TableColumn("Loop") { Text($0.validLoop == nil ? "Off" : "On").foregroundStyle($0.validLoop == nil ? .secondary : .primary) }.width(40)
            TableColumn("Format", value: \.sampleRate) { Text("\(Double($0.sampleRate) / 1000, format: .number) kHz \($0.isStereo ? "stereo" : "mono")").monospacedDigit() }.width(110)
        } rows: {
            ForEach(rows) { z in TableRow(z).itemProvider { WavDrag.provider(z) } }
        }
        .onDeleteCommand { model.remove(model.selection) }
        .contextMenu(forSelectionType: UUID.self) { ids in
            Button("Play") { model.selection = ids; model.playChosenSample() }.disabled(ids.count != 1)
            Divider()
            Button("Select All") { model.selection = Set(rows.map(\.id)) }
            Button("Select the Others") { model.selection = Set(rows.map(\.id)).subtracting(ids) }.disabled(ids.isEmpty || ids.count == rows.count)
            Divider()
            Button("Detect Pitch") { model.selection = ids; model.detect() }.disabled(ids.isEmpty)
            Menu("Process") { ProcessItems(model: model, clicked: ids) }.disabled(ids.isEmpty)
            Divider()
            Button(ids.count > 1 ? "Remove \(ids.count) Samples" : "Remove") { model.remove(ids) }.disabled(ids.isEmpty)
        } primaryAction: { ids in if ids.count == 1 { model.selection = ids; model.playChosenSample() } }
        .accessibilityLabel("Samples")
    }
    private func number(_ s: String) -> some View { Text(s).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }

    private struct Detected: View {
        let zone: Zone, isParked: Bool
        private static let about = "No clear pitch was found, so this sample has a key of its own, away from the other notes. If it is a note, set its root key and choose Map > Auto Map by Root Key."
        var body: some View {
            if isParked {
                HStack(spacing: 3) { Text("No pitch"); WarningMark() }.help(Self.about).accessibilityElement(children: .ignore).accessibilityLabel(Self.about)
            } else if let d = zone.detected {
                let differs = d.note != zone.root, about = [differs ? "Differs from the root key." : "Matches the root key.", d.isUncertain ? "Hard to read, so check it by ear." : ""].filter { !$0.isEmpty }.joined(separator: " ")
                HStack(spacing: 3) {
                    Text("\(noteName(d.note)) \(d.cents >= 0 ? "+" : "−")\(abs(d.cents))¢\(d.isUncertain ? " ?" : "")").monospacedDigit()
                    if differs { WarningMark() }
                }.help(about).accessibilityElement(children: .ignore).accessibilityLabel("\(noteName(d.note)) \(d.cents) cents. \(about)")
            } else { Text("—").foregroundStyle(.secondary).help("No clear pitch").accessibilityLabel("No clear pitch") }
        }
    }
}

/// Hands a sample to the Finder or another app as a WAV file, written only when it is dropped.
enum WavDrag {
    static func provider(_ z: Zone) -> NSItemProvider {
        let p = NSItemProvider(), name = SamplePlan.clean(z.name)
        p.suggestedName = name
        p.registerFileRepresentation(forTypeIdentifier: UTType.wav.identifier, visibility: .all) { done in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bench-drag-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let u = dir.appendingPathComponent("\(name).wav")
                    try AudioFiles.wav(z).write(to: u)
                    done(u, false, nil)
                    // The receiver has its own copy by now, or soon will.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 120) { try? FileManager.default.removeItem(at: dir) }
                } catch { done(nil, false, error) }
            }
            return nil
        }
        return p
    }
}

/// The multisamples of a project, shown when there are two or more.
struct MultisampleList: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List(selection: Binding(get: { Optional(model.bank) }, set: { if let i = $0 { model.showMultisample(i) } })) {
            Section("Multisamples") {
                ForEach(Array(model.banks.enumerated()), id: \.offset) { i, m in
                    HStack {
                        Text(m.name).lineLimit(1).help(m.name)
                        Spacer()
                        Text("\(m.zones.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }.tag(i).accessibilityElement(children: .ignore).accessibilityLabel("\(m.name), \(m.zones.count) sample\(m.zones.count == 1 ? "" : "s")")
                }.onMove { model.moveMultisamples($0, to: $1) }
            }
            if !model.own.entries.isEmpty {
                Section("My Sounds") { ForEach(model.own.entries) { MySound(entry: $0) } }
            }
        }
        .listStyle(.sidebar).onDeleteCommand { model.removeMultisample() }.accessibilityLabel("Multisamples")
    }
}

/// A sound that is kept from one start to the next. It is read from the disk only when it is wanted.
private struct MySound: View {
    @EnvironmentObject var model: AppModel
    let entry: SoundShelf.Entry
    var body: some View {
        let isOpen = model.banks.contains { $0.soundID == entry.id }
        HStack(spacing: 4) {
            Text(entry.name).lineLimit(1).foregroundStyle(isOpen ? .secondary : .primary)
            Spacer(minLength: 0)
            Menu { items(isOpen) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary).fixedSize().accessibilityLabel("\(entry.name), actions")
        }
        .contentShape(Rectangle()).onTapGesture(count: 2) { model.openSound(entry.id) }
        .contextMenu { items(isOpen) }
        .help("\(entry.name): \(many(entry.samples, "sample")), \(seconds(entry.seconds)), \(bytes(entry.bytes)). Double-click to open it.")
        .accessibilityElement(children: .contain)
    }
    @ViewBuilder private func items(_ isOpen: Bool) -> some View {
        Button(isOpen ? "Show" : "Open") { model.openSound(entry.id) }
        Menu("Use in Style") { ForEach(StyleTrack.allCases) { t in Button(t.title) { model.useSound(entry.id, on: t); model.workspace = .styles } } }
        Divider()
        Button("Delete from My Sounds…") { model.forgetSound(entry) }
    }
}

extension AppModel {
    func showMultisample(_ i: Int) {
        guard banks.indices.contains(i), i != bank else { return }
        bank = i; selection = Set(banks[i].zones.prefix(1).map(\.id))
    }
    func moveMultisamples(_ from: IndexSet, to: Int) {
        var order = Array(banks.indices)
        order.move(fromOffsets: from, toOffset: to)
        guard order != Array(banks.indices), let now = order.firstIndex(of: bank) else { return }
        let chosen = selection
        editBanks("Reorder Multisamples") { b in b = order.map { b[$0] } }
        bank = now; selection = chosen
    }

    /// Plays the chosen sample as it was recorded, or stops it. With several chosen, the one in the waveform plays.
    /// Space does this in the Samples workspace.
    func playChosenSample() {
        let a = library.auditioner
        commitEdits()
        guard let z = selectedZones.first, z.frames > 0 else { return a.stop() }
        if a.playing == z.id { return a.stop() }
        a.play(z, looping: z.validLoop != nil) { [weak self] e in self?.fail("Can't play", e) }
    }
    /// False if the fade would have reached into the loop of a sample, which then stays as it was.
    func fadeOut() {
        process("Fade Out", "Working…", failure: "Some samples were not faded") {
            $0.fadeOut(ms: 50) ? nil : "“\($0.name)” loops almost to its end, so a fade would be heard each time round. Remove the loop first, or trim the sample after it."
        }
    }
}
