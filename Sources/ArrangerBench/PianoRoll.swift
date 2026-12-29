import BenchCore
import SwiftUI

struct PianoRoll: View {
    @EnvironmentObject var model: AppModel
    @State private var selected = Set<UUID>()
    @State private var view = Viewport()   // in ticks
    @State private var drag: Drag?
    @State private var box: CGRect?
    @State private var everywhere = false
    @State private var velocityDraft: Double?
    @FocusState private var focused: Bool
    private static var clipboard: (notes: [StyleNote], ppq: Int) = ([], 480)

    private struct Drag { var ids: Set<UUID>; var resize: Bool; var ticks = 0; var keys = 0; var copy = false }
    private let rowH: CGFloat = 14, gutter: CGFloat = 74

    private var cv: ChordVariation { model.cv ?? ChordVariation() }
    private var notes: [StyleNote] { cv.tracks[model.track.rawValue].notes }
    private var ppq: Int { model.style.ppq }
    private var grid: Int { model.recordGrid }   // steps per quarter note
    private var step: Int { max(1, ppq / grid) }
    private var length: Int { cv.length(ppq) }
    private func y(_ key: Int) -> CGFloat { CGFloat(127 - key) * rowH }

    var body: some View {
        VStack(spacing: 0) {
            tools
            Divider()
            GeometryReader { g in
                let w = max(1, g.size.width - gutter)
                VStack(spacing: 0) {
                    ruler(w).frame(height: 18).padding(.leading, gutter)
                    ScrollViewReader { sv in
                        ScrollView(.vertical) {
                            HStack(spacing: 0) {
                                labels
                                roll(w)
                            }
                        }
                        // One turn later, the scroll view has its final height.
                        .onAppear { fit(w); DispatchQueue.main.async { reveal(sv) } }
                        .onChange(of: model.opened) { selected = []; fit(w); reveal(sv) }
                        .onChange(of: model.track) { selected = []; reveal(sv) }
                        .onChange(of: model.part) { selected = []; fit(w); reveal(sv) }
                        .onChange(of: ppq) { selected = []; fit(w); reveal(sv) }
                        .onChange(of: length) { view.clampTo(Double(length), minSpan: Double(ppq)) }
                    }
                    AxisScroller(view: $view, total: Double(length)).padding(.leading, gutter).padding(.vertical, 3)
                }
            }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onDeleteCommand(perform: deleteSelected)
        .onMoveCommand { d in
            let (t, k) = d == .left ? (-step, 0) : d == .right ? (step, 0) : d == .up ? (0, 1) : (0, -1)
            let by = Style.move(notes.filter { selected.contains($0.id) }, ticks: t, keys: k, within: length), end = length
            guard by.ticks != 0 || by.keys != 0 else { return }
            change("Nudge Notes", selected, merge: "nudge \(selected.hashValue)") { n in if n.tick < end { n.tick += by.ticks; n.key += by.keys } }
        }
        .onCommand(#selector(NSResponder.selectAll(_:))) { selected = Set(notes.filter { $0.tick < length }.map(\.id)) }
        .onCommand(#selector(NSText.copy(_:))) { copy() }
        .onCommand(#selector(NSText.cut(_:))) { copy(); deleteSelected() }
        .onCommand(#selector(NSText.paste(_:))) { paste() }
    }

    private var tools: some View {
        HStack(spacing: 12) {
            Text(model.track.title).fontWeight(.semibold)
            Picker("Grid", selection: $model.recordGrid) {
                ForEach([(1, "1/4"), (2, "1/8"), (3, "1/8 triplet"), (4, "1/16"), (6, "1/16 triplet"), (8, "1/32")], id: \.0) { Text($0.1).tag($0.0) }
            }.fixedSize()
            Button("Quantize") {
                let s = step, end = length
                change("Quantize", selected.isEmpty ? Set(notes.map(\.id)) : selected) { n in
                    guard n.tick < end else { return }
                    // A note just before the end is an early downbeat, so it belongs at the start of the loop.
                    let t = (n.tick + s / 2) / s * s
                    n.tick = t >= end ? 0 : t
                    n.length = min(n.length, end - n.tick)
                }
            }.disabled(notes.isEmpty).help("Move \(selected.isEmpty ? "all" : "the selected") notes to the grid")
            trackMenu
            if let v = notes.first(where: { selected.contains($0.id) })?.velocity {
                Text("Velocity \(Int(velocityDraft ?? Double(v)))").monospacedDigit().frame(width: 82, alignment: .leading)
                Slider(value: Binding(get: { velocityDraft ?? Double(v) }, set: { velocityDraft = $0 }), in: 1...127) { editing in
                    if !editing, let d = velocityDraft {
                        // Keep the differences between the chosen notes.
                        let by = Int(d) - v
                        velocityDraft = nil
                        change("Change Velocity", selected) { $0.velocity = min(127, max(1, $0.velocity + by)) }
                    }
                }.frame(width: 110).accessibilityLabel("Velocity")
                Button("Delete") { deleteSelected() }
            } else { Text("Click to add. Shift-drag to select, Option-drag to copy.").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 0)
            Button { view.zoom(1.5, total: Double(length), minSpan: Double(ppq)) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel("Zoom out")
            Button { view.zoom(1 / 1.5, total: Double(length), minSpan: Double(ppq)) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel("Zoom in")
        }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var trackMenu: some View {
        Menu("Track") {
            Toggle("Apply to Every Section", isOn: $everywhere)
            Divider()
            Group {
                Button("Octave Up") { shift(12) }
                Button("Octave Down") { shift(-12) }
                Button("Semitone Up") { shift(1) }
                Button("Semitone Down") { shift(-1) }
                Divider()
                Button("Louder (+10%)") { scale(1.1) }
                Button("Softer (−10%)") { scale(0.9) }
                Divider()
                Button("Remove Notes Above B6") { model.editTrack("Remove High Notes", everywhere: everywhere) { $0.removeAll { $0.key >= 96 } } }
                    .help("Clears guitar and string noises left by Yamaha Mega Voices")
                Button("Remove Overlaps") {
                    model.editTrack("Remove Overlaps", everywhere: everywhere) { $0 = Style.tidied($0) }
                }
                Button("Clear Track") { model.editTrack("Clear Track", everywhere: everywhere) { $0 = [] } }
            }
        }.fixedSize()
    }
    private func shift(_ by: Int) {
        model.editTrack("Transpose", everywhere: everywhere) { for i in $0.indices where (0...127).contains($0[i].key + by) { $0[i].key += by } }
    }
    private func scale(_ by: Double) {
        model.editTrack("Change Loudness", everywhere: everywhere) { for i in $0.indices { $0[i].velocity = min(127, max(1, Int((Double($0[i].velocity) * by).rounded()))) } }
    }

    private func ruler(_ w: CGFloat) -> some View {
        Canvas { ctx, size in
            let bar = cv.barTicks(ppq), k = w / view.span, every = max(1, Int((42 / (Double(bar) * k)).rounded(.up)))
            for b in stride(from: 0, to: cv.bars, by: every) {
                let x = (Double(b * bar) - view.start) * k
                guard x > -40, x < size.width else { continue }
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.secondary))
                ctx.draw(Text("\(b + 1)").font(.system(size: 10)).foregroundStyle(.secondary), at: CGPoint(x: x + 5, y: size.height / 2), anchor: .leading)
            }
        }.background(.bar).accessibilityHidden(true)
    }

    private var labels: some View {
        VStack(spacing: 0) {
            ForEach((0...127).reversed(), id: \.self) { k in
                let drum = model.track.isDrums ? GM.drums[k] : nil
                Text(drum ?? (k % 12 == 0 || model.track.isDrums ? noteName(k) : ""))
                    .font(.system(size: 9)).lineLimit(1).padding(.trailing, 5)
                    .frame(width: gutter, height: rowH, alignment: .trailing)
                    .background(model.heldKeys.contains(k) ? Color.orange.opacity(0.6) : [1, 3, 6, 8, 10].contains(k % 12) ? Color.secondary.opacity(0.18) : .clear)
                    .contentShape(Rectangle()).id(k)
                    .onTapGesture { audition(k) }
            }
        }.accessibilityHidden(true)
    }

    private func roll(_ w: CGFloat) -> some View {
        let k = w / view.span, h = rowH * 128, by = dragOffset, landed = notes.map { moved($0, by) }
        let shown = drag?.copy == true ? notes + landed.filter { drag!.ids.contains($0.id) } : landed
        func px(_ t: Int) -> CGFloat { (Double(t) - view.start) * k }
        func rect(_ n: StyleNote) -> CGRect { CGRect(x: px(n.tick), y: y(n.key) + 1, width: max(4, CGFloat(n.length) * k - 1), height: rowH - 2) }
        return ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                for n in 0...127 where [1, 3, 6, 8, 10].contains(n % 12) {
                    ctx.fill(Path(CGRect(x: 0, y: y(n), width: size.width, height: rowH)), with: .color(.secondary.opacity(0.08)))
                }
                for n in stride(from: 0, through: 120, by: 12) {
                    ctx.fill(Path(CGRect(x: 0, y: y(n) + rowH - 0.5, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.5)))
                }
                let bar = cv.barTicks(ppq), beat = max(1, bar / max(1, cv.beats))
                // Hide lines that would crowd together when zoomed out.
                let line = CGFloat(step) * k >= 5 ? step : CGFloat(beat) * k >= 5 ? beat : bar * max(1, Int((5 / (Double(bar) * k)).rounded(.up)))
                for t in stride(from: max(0, Int(view.start) / line * line), through: min(length, Int(view.start + view.span)), by: line) {
                    let a = t % bar == 0 ? 0.7 : t % beat == 0 ? 0.35 : 0.13
                    ctx.fill(Path(CGRect(x: px(t), y: 0, width: t % bar == 0 ? 1.5 : 0.75, height: size.height)), with: .color(.secondary.opacity(a)))
                }
                for n in shown {
                    let r = rect(n)
                    guard r.maxX > 0, r.minX < size.width, n.tick < length else { continue }
                    let p = Path(roundedRect: r, cornerRadius: 2.5)
                    ctx.fill(p, with: .color((selected.contains(n.id) ? Color.orange : .accentColor).opacity(0.4 + 0.6 * Double(n.velocity) / 127)))
                    ctx.stroke(p, with: .color(.primary.opacity(0.35)), lineWidth: 0.5)
                }
                if let b = box { ctx.fill(Path(b), with: .color(.accentColor.opacity(0.15))); ctx.stroke(Path(b), with: .color(.accentColor), lineWidth: 1) }
            }
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !model.playing)) { t in
                let tick = model.playing ? model.stylePlayer.progress.map { Int($0 * Double(length)) } : nil
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if let tick { Rectangle().fill(.red).frame(width: 1.5, height: h).offset(x: px(tick)) }
                }
                .onChange(of: t.date) {
                    guard let tick, drag == nil, Double(tick) < view.start || Double(tick) > view.start + view.span else { return }
                    view.start = Double(tick); view.clampTo(Double(length), minSpan: Double(ppq))
                }
            }.allowsHitTesting(false)
        }
        .frame(width: w, height: h, alignment: .topLeading).clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in dragging(v, k, rect) }.onEnded { _ in dropped() })
        .pinchZoom($view, total: Double(length), minSpan: Double(ppq))
        .onHorizontalScroll { d in view.start += d / k; view.clampTo(Double(length), minSpan: Double(ppq)) }
        .accessibilityRepresentation { accessibleNotes }
    }

    /// Lets VoiceOver walk through the notes, change their pitch and delete them.
    private var accessibleNotes: some View {
        VStack {
            ForEach(notes.sorted { ($0.tick, $0.key) < ($1.tick, $1.key) }) { n in
                let bar = cv.barTicks(ppq), beat = max(1, bar / max(1, cv.beats))
                Text("\(model.track.isDrums ? GM.drums[n.key] ?? noteName(n.key) : noteName(n.key)), bar \(n.tick / bar + 1), beat \(n.tick % bar / beat + 1)")
                    .accessibilityValue("Velocity \(n.velocity)")
                    .accessibilityAdjustableAction { d in change("Change Pitch", [n.id]) { $0.key = min(127, max(0, $0.key + (d == .increment ? 1 : -1))) } }
                    .accessibilityAction(named: "Delete") { selected = [n.id]; deleteSelected() }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Notes of \(model.track.title)")
    }

    private var dragOffset: (ticks: Int, keys: Int) {
        drag.map { d in Style.move(notes.filter { d.ids.contains($0.id) }, ticks: d.ticks, keys: d.keys, within: length) } ?? (0, 0)
    }
    /// Where a note would land if the current drag ended now.
    private func moved(_ n: StyleNote, _ by: (ticks: Int, keys: Int)) -> StyleNote {
        guard let d = drag, d.ids.contains(n.id), n.tick < length, d.ticks != 0 || d.keys != 0 else { return n }
        var n = n
        if d.resize { n.length = min(max(step / 2, n.length + d.ticks), max(1, length - n.tick)) } else {
            n.tick += by.ticks; n.key += by.keys
        }
        return n
    }

    private func dragging(_ v: DragGesture.Value, _ k: CGFloat, _ rect: (StyleNote) -> CGRect) {
        let keys = NSEvent.modifierFlags
        if drag == nil, box == nil {
            model.commitEdits()
            focused = true
            let hit = notes.last { $0.tick < length && rect($0).insetBy(dx: -1, dy: -1).contains(v.startLocation) }
            if let hit {
                if keys.contains(.shift) { selected.formSymmetricDifference([hit.id]) } else if !selected.contains(hit.id) { selected = [hit.id] }
                let r = rect(hit), copying = keys.contains(.option)
                drag = Drag(ids: selected, resize: !copying && v.startLocation.x > r.maxX - min(6, r.width / 3), copy: copying)
                audition(hit.key)
            } else if keys.contains(.shift) {
                box = CGRect(origin: v.startLocation, size: .zero)
            } else {
                let key = 127 - Int(v.startLocation.y / rowH), t = Int(view.start + v.startLocation.x / k) / step * step
                guard (0...127).contains(key), t >= 0, t < length else { return }
                let n = StyleNote(tick: t, length: min(step, length - t), key: key, velocity: 100)
                model.editPart("Add Note") { $0.tracks[model.track.rawValue].notes.append(n) }
                selected = [n.id]
                drag = Drag(ids: [n.id], resize: true)   // keep dragging to set the length
                audition(key)
            }
        }
        if box != nil {
            let b = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y), width: abs(v.translation.width), height: abs(v.translation.height))
            box = b
            selected = Set(notes.filter { rect($0).intersects(b) }.map(\.id))
            return
        }
        drag?.ticks = Int((Double(v.translation.width / k) / Double(step)).rounded()) * step
        if drag?.resize == false { drag?.keys = -Int((v.translation.height / rowH).rounded()) }
    }

    private func dropped() {
        box = nil
        guard let d = drag else { return }
        defer { drag = nil }
        guard d.ticks != 0 || d.keys != 0 else { return }
        let by = dragOffset, result = notes.filter { d.ids.contains($0.id) && $0.tick < length }.map { moved($0, by) }
        // Held against an edge, a move ends where it began.
        guard d.resize || by.ticks != 0 || by.keys != 0 else { return }
        if d.copy {
            let new = result.map { StyleNote(tick: $0.tick, length: min($0.length, max(1, length - $0.tick)), key: $0.key, velocity: $0.velocity) }
            model.editPart("Copy Notes") { $0.tracks[model.track.rawValue].notes += new }
            selected = Set(new.map(\.id))
        } else {
            let by = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
            change(d.resize ? "Resize Notes" : "Move Notes", d.ids) { $0 = by[$0.id] ?? $0 }
        }
    }

    private func change(_ name: String, _ ids: Set<UUID>, merge: String? = nil, _ f: (inout StyleNote) -> Void) {
        let t = model.track.rawValue
        model.editPart(name, merge: merge) { cv in for i in cv.tracks[t].notes.indices where ids.contains(cv.tracks[t].notes[i].id) { f(&cv.tracks[t].notes[i]) } }
    }
    private func deleteSelected() {
        let ids = selected
        model.editPart("Delete Notes") { $0.tracks[model.track.rawValue].notes.removeAll { ids.contains($0.id) } }
        selected = []
    }
    private func copy() { Self.clipboard = (notes.filter { selected.contains($0.id) }, ppq) }
    /// Pastes at the same position, so a pattern can be carried to another section or track.
    private func paste() {
        let scale = Double(ppq) / Double(Self.clipboard.ppq)
        let new = Self.clipboard.notes.map { StyleNote(tick: Int(Double($0.tick) * scale), length: max(1, Int(Double($0.length) * scale)), key: $0.key, velocity: $0.velocity) }
            .filter { $0.tick < length }.map { StyleNote(tick: $0.tick, length: min($0.length, length - $0.tick), key: $0.key, velocity: $0.velocity) }
        guard !new.isEmpty else { return }
        model.editPart("Paste Notes") { $0.tracks[model.track.rawValue].notes += new }
        selected = Set(new.map(\.id))
    }
    private func audition(_ k: Int) {
        guard !model.playing else { return }
        model.stylePlayer.audition(k, track: model.track, program: model.cv?.tracks[model.track.rawValue].program)
    }
    /// Shows up to four bars, or the whole section if it is shorter.
    private func fit(_ w: CGFloat) { view = Viewport(start: 0, span: Double(min(length, cv.barTicks(ppq) * 4))) }
    private func reveal(_ sv: ScrollViewProxy) {
        let keys = notes.map(\.key).sorted()
        let middle = keys.isEmpty ? (model.track.isDrums ? 42 : model.track == .bass ? 40 : 60)
            : keys.last! - keys.first! > 20 ? keys[keys.count / 2] : (keys.first! + keys.last!) / 2
        sv.scrollTo(middle, anchor: .center)
    }
}
