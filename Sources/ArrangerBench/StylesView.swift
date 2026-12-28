import BenchCore
import SwiftUI

struct StylesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HSplitView {
            PartList().frame(minWidth: 170, idealWidth: 190, maxWidth: 260)
            VStack(spacing: 0) {
                transport
                Divider()
                if model.cv != nil {
                    MixerView()
                    Divider()
                    PianoRoll()
                } else {
                    ContentUnavailableView {
                        Label("\(model.part.title), chord variation \(model.part.cv) is empty", systemImage: "pianokeys")
                    } actions: {
                        Button("Create \(model.part.marker)") { model.createPart() }
                    }.frame(maxHeight: .infinity)
                }
            }.frame(minWidth: 700, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var transport: some View {
        HStack(spacing: 14) {
            Button { model.togglePlay() } label: { Image(systemName: model.playing ? "stop.fill" : "play.fill").frame(width: 18) }
                .keyboardShortcut(.space, modifiers: []).disabled(model.cv == nil)
                .help("Play or stop").accessibilityLabel(model.playing ? "Stop" : "Play")
            TextField("Style name", text: Binding(get: { model.style.name }, set: { n in model.editStyle("style name") { $0.name = n } }))
                .textFieldStyle(.roundedBorder).frame(width: 170)
            HStack(spacing: 4) {
                TextField("Tempo", value: Binding(get: { model.style.bpm }, set: { v in model.editStyle("tempo") { $0.bpm = min(max(v, 30), 300) } }), format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 56)
                Text("BPM").foregroundStyle(.secondary)
            }
            if let cv = model.cv {
                Stepper("\(cv.bars) bar\(cv.bars == 1 ? "" : "s")", value: Binding(get: { cv.bars }, set: { v in
                    let ppq = model.style.ppq
                    model.editPart("bars") { $0.bars = v; $0.clip(ppq) }
                }), in: 1...32)
                Picker("Time", selection: Binding(get: { "\(cv.beats)/\(cv.beatUnit)" }, set: { s in
                    let p = s.split(separator: "/").compactMap { Int($0) }, ppq = model.style.ppq
                    model.editPart("time signature") { $0.beats = p[0]; $0.beatUnit = p[1]; $0.clip(ppq) }
                })) {
                    let common = ["2/4", "3/4", "4/4", "5/4", "5/8", "6/8", "7/8", "9/8", "12/8"], now = "\(cv.beats)/\(cv.beatUnit)"
                    ForEach(common.contains(now) ? common : common + [now], id: \.self) { Text($0).tag($0) }
                }.fixedSize()
            }
            Spacer()
        }.padding(10)
    }
}

extension AppModel {
    func createPart() {
        editStyle("create part") { s in
            // A new chord variation starts as a copy of the first one, which is usually what gets varied.
            s.parts[part] = s.parts[PartID(part.element, part.number)] ?? Style.template().parts[PartID(part.element, part.number)]!
        }
    }
    func copyPart(to dest: PartID) {
        guard let c = cv else { return }
        editStyle("copy part") { $0.parts[dest] = c }
        part = dest
    }
}

private struct PartList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { PartID(model.part.element, model.part.number) }, set: { if let p = $0 { model.select(p) } })) {
                ForEach(PartID.Element.allCases, id: \.self) { e in
                    Section(e.title) {
                        ForEach(1...e.count, id: \.self) { n in
                            let used = (1...e.chordVariations).filter { model.style.parts[PartID(e, n, $0)] != nil }.count
                            HStack {
                                Text("\(e.title) \(n)")
                                Spacer()
                                Text(used == 0 ? "empty" : "\(used) CV").font(.caption).foregroundStyle(.secondary)
                            }.tag(PartID(e, n))
                        }
                    }
                }
            }.listStyle(.sidebar)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Chord variation").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(1...model.part.element.chordVariations, id: \.self) { n in
                        let id = PartID(model.part.element, model.part.number, n), on = id == model.part
                        Button { model.select(id) } label: {
                            Text("\(n)").frame(width: 24, height: 22)
                                .background(on ? Color.accentColor : Color.secondary.opacity(model.style.parts[id] == nil ? 0.08 : 0.25), in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(on ? Color.white : Color.primary)
                        }.buttonStyle(.plain).accessibilityLabel("Chord variation \(n)")
                    }
                }
                Menu("Copy this to") {
                    ForEach(PartID.Element.allCases, id: \.self) { e in
                        Menu(e.title) {
                            ForEach(1...e.count, id: \.self) { n in
                                ForEach(1...e.chordVariations, id: \.self) { c in
                                    let id = PartID(e, n, c)
                                    Button("\(id.title), CV \(c)\(model.style.parts[id] == nil ? "" : " (replace)")") { model.copyPart(to: id) }.disabled(id == model.part)
                                }
                            }
                        }
                    }
                }.disabled(model.cv == nil)
                Button("Delete this variation") { model.editStyle("delete part") { $0.parts[model.part] = nil } }.disabled(model.cv == nil)
            }.controlSize(.small).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MixerView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 2) {
            ForEach(StyleTrack.allCases) { row($0) }
        }.padding(8)
    }

    private func row(_ t: StyleTrack) -> some View {
        let d = model.cv?.tracks[t.rawValue] ?? TrackData(), on = model.track == t
        let silent = model.effectiveMutes.contains(t.rawValue)
        return HStack(spacing: 10) {
            Button { model.track = t } label: {
                HStack {
                    Text(t.title).fontWeight(on ? .semibold : .regular)
                    Spacer()
                    Text(d.notes.isEmpty ? "" : "\(d.notes.count) notes").font(.caption).opacity(0.7)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).frame(width: 130)
            toggle("M", "Mute \(t.title)", model.muted.contains(t.rawValue), .orange) {
                model.muted.formSymmetricDifference([t.rawValue]); model.refreshPlayback()
            }
            toggle("S", "Solo \(t.title)", model.solo == t.rawValue, .yellow) {
                model.solo = model.solo == t.rawValue ? nil : t.rawValue; model.refreshPlayback()
            }
            soundMenu(t, d).frame(width: 190)
            number("Bank", d.bankMSB, t, \.bankMSB)
            number("LSB", d.bankLSB, t, \.bankLSB)
            number("Prog", d.program, t, \.program)
            Slider(value: Binding(get: { Double(d.expression ?? 127) }, set: { v in model.editPart("expression \(t.id)") { $0.tracks[t.rawValue].expression = Int(v) } }), in: 0...127)
                .frame(minWidth: 70).help("Expression (CC 11)").accessibilityLabel("Expression for \(t.title)")
            Text("\(d.expression ?? 127)").monospacedDigit().frame(width: 28, alignment: .trailing)
        }
        .controlSize(.small).padding(.horizontal, 8).padding(.vertical, 2)
        .background(on ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .opacity(silent ? 0.55 : 1)
    }

    private func toggle(_ s: String, _ label: String, _ on: Bool, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(s).font(.caption.bold()).frame(width: 20, height: 18)
                .background(on ? color : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(on ? Color.black : Color.primary)
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func soundMenu(_ t: StyleTrack, _ d: TrackData) -> some View {
        let gm = d.bankMSB == 121 || d.bankMSB == nil
        let title = t.isDrums ? "Drum kit \(d.program ?? 0)" : gm ? GM.programs[min(127, d.program ?? 0)] : "Korg \(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\(d.program ?? 0)"
        return Menu(title) {
            if t.isDrums {
                ForEach([(0, "Standard"), (8, "Room"), (16, "Power"), (24, "Electronic"), (25, "Analog"), (32, "Jazz"), (40, "Brush"), (48, "Orchestra")], id: \.0) { k in
                    Button(k.1) { set(t, 120, k.0) }
                }
            } else {
                let families = ["Piano", "Chromatic", "Organ", "Guitar", "Bass", "Strings", "Ensemble", "Brass", "Reed", "Pipe", "Lead", "Pad", "Effects", "World", "Percussive", "Noises"]
                ForEach(families.indices, id: \.self) { f in
                    Menu(families[f]) { ForEach(f * 8..<f * 8 + 8, id: \.self) { p in Button(GM.programs[p]) { set(t, 121, p) } } }
                }
            }
        }
    }
    private func set(_ t: StyleTrack, _ msb: Int, _ p: Int) {
        model.editPart("sound") { $0.tracks[t.rawValue].bankMSB = msb; $0.tracks[t.rawValue].bankLSB = 0; $0.tracks[t.rawValue].program = p }
    }
    private func number(_ label: String, _ v: Int?, _ t: StyleTrack, _ key: WritableKeyPath<TrackData, Int?>) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: Binding<Int?>(get: { v }, set: { n in
                guard n != v else { return }
                model.editPart(label) { $0.tracks[t.rawValue][keyPath: key] = n.map { min(max($0, 0), 127) } }
            }), format: .number).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 40)
        }
    }
}

private struct PianoRoll: View {
    @EnvironmentObject var model: AppModel
    @State private var selected = Set<UUID>()
    @State private var grid = 4            // steps per quarter note
    @State private var zoom: CGFloat = 120 // points per quarter note
    @State private var drag: Drag?
    @FocusState private var focused: Bool

    private struct Drag { var ids: Set<UUID>; var resize: Bool; var ticks = 0; var keys = 0 }
    private let rowH: CGFloat = 14

    private var notes: [StyleNote] { model.cv?.tracks[model.track.rawValue].notes ?? [] }
    private var ppq: Int { model.style.ppq }
    private var step: Int { max(1, ppq / grid) }
    private func x(_ tick: Int) -> CGFloat { CGFloat(tick) / CGFloat(ppq) * zoom }
    private func y(_ key: Int) -> CGFloat { CGFloat(127 - key) * rowH }

    var body: some View {
        VStack(spacing: 0) {
            tools
            Divider()
            ScrollViewReader { sv in
                ScrollView(.vertical) {
                    HStack(spacing: 0) {
                        labels
                        ScrollView(.horizontal) { roll }
                    }
                }
                .onAppear { reveal(sv) }
                .onChange(of: model.track) { selected = []; reveal(sv) }
                .onChange(of: model.part) { selected = []; reveal(sv) }
            }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onDeleteCommand(perform: deleteSelected)
        .onMoveCommand { d in
            let (t, k) = d == .left ? (-step, 0) : d == .right ? (step, 0) : d == .up ? (0, 1) : (0, -1)
            change("nudge", selected) { n in n.tick = max(0, n.tick + t); n.key = min(127, max(0, n.key + k)) }
        }
    }

    private var tools: some View {
        HStack(spacing: 14) {
            Text(model.track.title).fontWeight(.semibold)
            Picker("Grid", selection: $grid) {
                ForEach([(1, "1/4"), (2, "1/8"), (3, "1/8 triplet"), (4, "1/16"), (6, "1/16 triplet"), (8, "1/32")], id: \.0) { Text($0.1).tag($0.0) }
            }.fixedSize()
            Button("Quantize") {
                let s = step
                change("quantize", selected.isEmpty ? Set(notes.map(\.id)) : selected) { $0.tick = ($0.tick + s / 2) / s * s }
            }.disabled(notes.isEmpty)
            Button("Delete") { deleteSelected() }.disabled(selected.isEmpty)
            if let v = notes.first(where: { selected.contains($0.id) })?.velocity {
                Text("Velocity \(v)").monospacedDigit()
                Slider(value: Binding(get: { Double(v) }, set: { n in change("velocity", selected) { $0.velocity = Int(n) } }), in: 1...127).frame(width: 120)
            } else { Text("Click to add a note, drag to move it, drag its right edge to resize.").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
            Slider(value: $zoom, in: 30...300).frame(width: 90).accessibilityLabel("Zoom")
        }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var labels: some View {
        VStack(spacing: 0) {
            ForEach((0...127).reversed(), id: \.self) { k in
                let drum = model.track.isDrums ? GM.drums[k] : nil
                Text(drum ?? (k % 12 == 0 || model.track.isDrums ? noteName(k) : ""))
                    .font(.system(size: 9)).lineLimit(1).padding(.trailing, 5)
                    .frame(width: 74, height: rowH, alignment: .trailing)
                    .background([1, 3, 6, 8, 10].contains(k % 12) ? Color.secondary.opacity(0.18) : .clear)
                    .contentShape(Rectangle()).id(k)
                    .onTapGesture { audition(k) }
            }
        }
    }

    private var roll: some View {
        let cv = model.cv ?? ChordVariation(), len = cv.length(ppq), w = x(len), h = rowH * 128, shown = notes.map(moved)
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                for k in 0...127 where [1, 3, 6, 8, 10].contains(k % 12) {
                    ctx.fill(Path(CGRect(x: 0, y: y(k), width: size.width, height: rowH)), with: .color(.secondary.opacity(0.08)))
                }
                for k in stride(from: 0, through: 120, by: 12) {
                    ctx.fill(Path(CGRect(x: 0, y: y(k) + rowH - 0.5, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.5)))
                }
                let bar = cv.barTicks(ppq), beat = max(1, bar / cv.beats)
                for t in stride(from: 0, through: len, by: step) {
                    let a = t % bar == 0 ? 0.7 : t % beat == 0 ? 0.35 : 0.13
                    ctx.fill(Path(CGRect(x: x(t), y: 0, width: t % bar == 0 ? 1.5 : 0.75, height: size.height)), with: .color(.secondary.opacity(a)))
                }
                for n in shown {
                    let p = Path(roundedRect: rect(n), cornerRadius: 2.5)
                    ctx.fill(p, with: .color((selected.contains(n.id) ? Color.orange : .accentColor).opacity(0.4 + 0.6 * Double(n.velocity) / 127)))
                    ctx.stroke(p, with: .color(.primary.opacity(0.35)), lineWidth: 0.5)
                }
            }
            .frame(width: w, height: h)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !model.playing)) { _ in
                if let p = model.stylePlayer.progress { Rectangle().fill(.red).frame(width: 1.5, height: h).offset(x: w * p) }
            }.allowsHitTesting(false)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(dragging).onEnded(dropped))
        .accessibilityLabel("Piano roll, \(notes.count) notes")
    }

    private func rect(_ n: StyleNote) -> CGRect { CGRect(x: x(n.tick), y: y(n.key) + 1, width: max(4, x(n.length) - 1), height: rowH - 2) }

    /// Where a note would land if the current drag ended now.
    private func moved(_ n: StyleNote) -> StyleNote {
        guard let d = drag, d.ids.contains(n.id), d.ticks != 0 || d.keys != 0 else { return n }
        var n = n
        let end = model.cv?.length(ppq) ?? 0
        if d.resize { n.length = min(max(step / 2, n.length + d.ticks), end - n.tick) } else {
            n.tick = min(max(0, n.tick + d.ticks), max(0, end - 1)); n.key = min(127, max(0, n.key + d.keys))
        }
        return n
    }

    private func dragging(_ v: DragGesture.Value) {
        focused = true
        if drag == nil {
            if let hit = notes.last(where: { rect($0).insetBy(dx: -1, dy: -1).contains(v.startLocation) }) {
                if NSEvent.modifierFlags.contains(.shift) { selected.insert(hit.id) } else if !selected.contains(hit.id) { selected = [hit.id] }
                let r = rect(hit)
                drag = Drag(ids: selected, resize: v.startLocation.x > r.maxX - min(6, r.width / 3))
                audition(hit.key)
            } else {
                let key = 127 - Int(v.startLocation.y / rowH), t = Int(v.startLocation.x / zoom * CGFloat(ppq)) / step * step
                guard (0...127).contains(key), t >= 0, t < (model.cv?.length(ppq) ?? 0) else { return }
                let n = StyleNote(tick: t, length: step, key: key, velocity: 100)
                let ppq = ppq
                model.editPart("add note \(n.id)") { $0.tracks[model.track.rawValue].notes.append(n); $0.clip(ppq) }
                selected = [n.id]
                drag = Drag(ids: [n.id], resize: true)   // keep dragging to set the length
                audition(key)
            }
        }
        let raw = Double(v.translation.width / zoom) * Double(ppq)
        drag?.ticks = Int((raw / Double(step)).rounded()) * step
        if drag?.resize == false { drag?.keys = -Int((v.translation.height / rowH).rounded()) }
    }

    private func dropped(_ v: DragGesture.Value) {
        guard let d = drag else { return }
        if d.ticks != 0 || d.keys != 0 {
            let result = Dictionary(uniqueKeysWithValues: notes.filter { d.ids.contains($0.id) }.map { ($0.id, moved($0)) })
            change("move notes \(UUID())", d.ids) { $0 = result[$0.id] ?? $0 }
        }
        drag = nil
    }

    private func change(_ name: String, _ ids: Set<UUID>, _ f: (inout StyleNote) -> Void) {
        guard !ids.isEmpty else { return }
        let t = model.track.rawValue, ppq = ppq
        model.editPart(name) { cv in
            for i in cv.tracks[t].notes.indices where ids.contains(cv.tracks[t].notes[i].id) { f(&cv.tracks[t].notes[i]) }
            cv.clip(ppq)
        }
    }
    private func deleteSelected() {
        guard !selected.isEmpty else { return }
        model.editPart("delete notes") { $0.tracks[model.track.rawValue].notes.removeAll { selected.contains($0.id) } }
        selected = []
    }
    private func audition(_ k: Int) {
        guard !model.playing else { return }
        model.stylePlayer.audition(k, track: model.track, program: model.cv?.tracks[model.track.rawValue].program)
    }
    private func reveal(_ sv: ScrollViewProxy) {
        let keys = notes.map(\.key).sorted()
        sv.scrollTo(keys.isEmpty ? (model.track.isDrums ? 42 : model.track == .bass ? 40 : 60) : keys[keys.count / 2], anchor: .center)
    }
}
