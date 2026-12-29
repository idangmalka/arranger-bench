import BenchCore
import SwiftUI

struct SamplesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.current.zones.isEmpty {
                ContentUnavailableView {
                    Label("No samples yet", systemImage: "waveform")
                } description: {
                    Text("Drop recordings, a folder of samples, a Korg KMP or KSC, or a SoundFont here.\nArranger Bench finds each sample's root key and lays them out across the keyboard.")
                } actions: { Button("Open…") { model.openPanel() } }
                    .frame(maxHeight: .infinity)
            } else {
                VSplitView {
                    table.frame(minHeight: 130, idealHeight: 260)
                    detail.frame(minHeight: 300, idealHeight: 360)
                }
            }
            Divider()
            KeyboardStrip().frame(height: 92)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(model.banks.indices, id: \.self) { i in
                    Button("\(i == model.bank ? "✓ " : "")\(model.banks[i].name) (\(model.banks[i].zones.count))") { model.bank = i; model.selection = Set(model.banks[i].zones.prefix(1).map(\.id)) }
                }
                Divider()
                Button("New Multisample") { model.addMultisample(copy: false) }
                Button("Duplicate “\(model.current.name)”") { model.addMultisample(copy: true) }
                Button("Delete “\(model.current.name)”") { model.removeMultisample() }
            } label: { Text(model.banks.count > 1 ? "\(model.bank + 1) of \(model.banks.count)" : "Multisample") }
                .fixedSize().accessibilityLabel("Multisamples")
            NameField(label: "Multisample name", value: model.current.name) { n in model.editSamples("Rename") { $0.name = n } }.frame(maxWidth: 200)
            Spacer()
            Group {
                Text("Applies to \(model.scope)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button("Detect Pitch") { model.detect() }.help("Find the root key and tuning")
                Menu("Map") {
                    Button("Auto Map by Root Key") { model.editSamples("Auto Map") { $0.autoMap() } }
                    Button("Drum Map, One per Key from C2") { model.drumMap() }
                    Button("Velocity Layers by Loudness") { model.layerByLoudness() }
                }.fixedSize().help("Mapping always covers the whole multisample")
                Menu("Process") { ProcessItems(model: model) }.fixedSize()
            }.disabled(model.current.zones.isEmpty)
        }.padding(10)
    }

    private var table: some View {
        Table(model.current.zones, selection: $model.selection) {
            TableColumn("Sample") { Text($0.name).lineLimit(1) }.width(min: 140, ideal: 240)
            TableColumn("Detected") { z in
                if let d = z.detected {
                    Text("\(noteName(d.note)) \(d.cents >= 0 ? "+" : "−")\(abs(d.cents))¢\(d.isUncertain ? " ?" : "")").monospacedDigit()
                        .foregroundStyle(d.note == z.root ? Color.primary : Color.orange)
                        .help(d.isUncertain ? "Hard to read. Check it by ear." : d.note == z.root ? "Matches the root key" : "Differs from the root key")
                } else { Text("—").foregroundStyle(.secondary).help("No clear pitch") }
            }.width(90)
            TableColumn("Root") { Text(noteName($0.root)) }.width(45)
            TableColumn("Tune") { Text("\($0.tune)").monospacedDigit() }.width(40)
            TableColumn("Keys") { Text($0.low == $0.high ? noteName($0.low) : "\(noteName($0.low)) – \(noteName($0.high))") }.width(90)
            TableColumn("Velocity") { Text("\($0.velLow) – \($0.velHigh)").monospacedDigit() }.width(75)
            TableColumn("Length") { Text(String(format: "%.2f s", $0.duration)).monospacedDigit() }.width(60)
            TableColumn("Loop") { Text($0.validLoop == nil ? "Off" : "On").foregroundStyle($0.validLoop == nil ? .secondary : .primary) }.width(40)
            TableColumn("Format") { Text("\(Double($0.sampleRate) / 1000, format: .number) kHz \($0.isStereo ? "stereo" : "mono")").monospacedDigit() }.width(110)
        }
        .onDeleteCommand { model.remove(model.selection) }
        .contextMenu(forSelectionType: UUID.self) { ids in
            Button(ids.count > 1 ? "Remove \(ids.count) Samples" : "Remove") { model.remove(ids) }.disabled(ids.isEmpty)
        }
    }

    @ViewBuilder private var detail: some View {
        let picked = model.selectedZones
        if let z = picked.first {
            HStack(alignment: .top, spacing: 14) {
                WaveformEditor(zone: z).id(z.id)
                inspector(z, picked).frame(width: 236)
            }.padding(12)
        } else {
            Text("Select a sample to edit it.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func inspector(_ z: Zone, _ picked: [Zone]) -> some View {
        let ids = Set(picked.map(\.id)), peak = picked.map(\.peak).max() ?? 0
        func field(_ label: String, _ key: WritableKeyPath<Zone, Int>, _ range: ClosedRange<Int>, isKey: Bool = false) -> some View {
            GridRow {
                Text(label)
                let change: (@escaping (Int) -> Int) -> Void = { f in
                    model.editZones(ids, "Change \(label)", merge: "\(label)\(z.id)") {
                        let v = min(max(f($0[keyPath: key]), range.lowerBound), range.upperBound)
                        $0[keyPath: key] = v
                        // Keep ranges the right way round for every sample being edited.
                        if key == \Zone.low { $0.high = max($0.high, v) } else if key == \Zone.high { $0.low = min($0.low, v) }
                        if key == \Zone.velLow { $0.velHigh = max($0.velHigh, v) } else if key == \Zone.velHigh { $0.velLow = min($0.velLow, v) }
                    }
                }
                ValueField(label: label, value: z[keyPath: key], range: range, isKey: isKey, mixed: Set(picked.map { $0[keyPath: key] }).count > 1,
                           step: { d in change { $0 + d } }) { v in change { _ in v } }
            }
        }
        return ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                if picked.count > 1 {
                    GridRow { Text("Editing \(picked.count) samples together. The waveform shows “\(z.name)”.").lineLimit(3).font(.caption).foregroundStyle(.secondary).gridCellColumns(2) }
                } else {
                    GridRow { Text("Name"); NameField(label: "Sample name", value: z.name) { n in model.editZones(ids, "Rename Sample") { $0.name = n } } }
                }
                field("Root key", \.root, 0...127, isKey: true)
                field("Tune (cents)", \.tune, -99...99)
                field("Lowest key", \.low, 0...127, isKey: true)
                field("Highest key", \.high, 0...127, isKey: true)
                field("Velocity from", \.velLow, 1...127)
                field("Velocity to", \.velHigh, 1...127)
                GridRow {
                    Text("Same pitch")
                    Toggle("all keys", isOn: Binding(get: { z.fixedPitch }, set: { v in model.editZones(ids, "Fixed Pitch") { $0.fixedPitch = v } }))
                        .help("For drums and effects that should not change pitch across their keys")
                }
                GridRow {
                    Text("Peak")
                    HStack(spacing: 6) {
                        Text(peak > 0 ? String(format: "%.1f dB", 20 * log10(peak)) : "silent").foregroundStyle(peak > 1 ? .red : .primary).fixedSize()
                        Button("−1") { model.editZones(ids, "Lower Level") { $0.gain(db: -1) } }.accessibilityLabel("Lower by 1 dB")
                        Button("+1") { model.editZones(ids, "Raise Level") { $0.gain(db: 1) } }.accessibilityLabel("Raise by 1 dB")
                            .disabled(peak * 1.1221 > 1).help("Unavailable when the result would clip")
                    }.controlSize(.small)
                }
            }.monospacedDigit()
        }
    }
}

struct WaveformEditor: View {
    @EnvironmentObject var model: AppModel
    let zone: Zone
    @State private var view = Viewport()
    @State private var draft: SampleLoop?
    @State private var picked: Range<Int>?
    @State private var grab: Grab?
    private enum Grab { case start, end, select(Int) }

    private var total: Double { Double(max(zone.frames, 1)) }
    private var loop: SampleLoop? { draft ?? zone.validLoop }
    private func setLoop(_ l: SampleLoop?) {
        var l = l
        if let x = l { let s = min(max(0, x.start), max(0, zone.frames - 16)); l = SampleLoop(start: s, end: min(max(x.end, s + 16), zone.frames)) }
        model.editZones([zone.id], "Change Loop", merge: "loop\(zone.id)") { $0.loop = l }
    }

    private func moveLoop(start: Int = 0, end: Int = 0) {
        model.editZones([zone.id], "Change Loop", merge: "loop\(zone.id)") { z in
            guard let l = z.validLoop else { return }
            z.loop = SampleLoop(start: min(max(0, l.start + start), max(0, l.end - 16)), end: max(min(l.start + 16, z.frames), min(z.frames, l.end + end)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { view.zoom(2, total: total, minSpan: 64) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel("Zoom out")
                Button { view.zoom(0.5, total: total, minSpan: 64) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel("Zoom in")
                Button("Fit") { view = Viewport(start: 0, span: total) }
                if let l = loop {
                    Button("Loop Start") { focus(l.start) }.help("Zoom to the loop start")
                    Button("Loop End") { focus(l.end) }.help("Zoom to the loop end")
                }
                Spacer()
                if let p = picked, p.count > 16 {
                    Button("Trim to Selection") { model.editZones([zone.id], "Trim") { $0.trim(p) }; picked = nil }
                    Button("Loop Selection") { setLoop(SampleLoop(start: p.lowerBound, end: p.upperBound)); picked = nil }
                } else { Text("Drag to select").font(.caption).foregroundStyle(.secondary) }
            }.controlSize(.small)
            wave
            AxisScroller(view: $view, total: total)
            HStack(spacing: 10) {
                if let l = zone.validLoop {
                    Text("Loop").foregroundStyle(.secondary)
                    ValueField(label: "Loop start", value: l.start, range: 0...max(0, l.end - 16), width: 74, step: { moveLoop(start: $0) }) { setLoop(SampleLoop(start: $0, end: l.end)) }
                    Text("to").foregroundStyle(.secondary)
                    ValueField(label: "Loop end", value: l.end, range: min(l.start + 16, zone.frames)...zone.frames, width: 74, step: { moveLoop(end: $0) }) { setLoop(SampleLoop(start: l.start, end: $0)) }
                    Text(String(format: "%.0f ms", Double(l.length) / Double(zone.sampleRate) * 1000)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Seam(samples: zone.channels[0], loop: l).frame(width: 150, height: 34).help("The join: end of the loop on the left, its start on the right. A smooth line means no click.")
                } else {
                    Text("No loop, so the sample plays once.").foregroundStyle(.secondary)
                    Button("Find Loop") { model.autoLoop() }
                    Spacer()
                }
            }.controlSize(.small).frame(height: 36)
        }
        .onAppear { view = Viewport(start: 0, span: total) }
        .onChange(of: zone.frames) { view = Viewport(start: 0, span: total); picked = nil }
    }

    private func focus(_ frame: Int) {
        view.span = min(total, 600)
        view.start = Double(frame) - view.span / 2
        view.clampTo(total, minSpan: 64)
    }

    private var wave: some View {
        GeometryReader { g in
            let w = max(1, g.size.width), per = view.span / w
            let px: (Int) -> CGFloat = { (Double($0) - view.start) / per }
            let frame: (CGFloat) -> Int = { min(max(Int((view.start + $0 * per).rounded()), 0), zone.frames) }
            Canvas { ctx, size in
                if let p = picked { ctx.fill(Path(CGRect(x: px(p.lowerBound), y: 0, width: px(p.upperBound) - px(p.lowerBound), height: size.height)), with: .color(.accentColor.opacity(0.2))) }
                if let l = loop { ctx.fill(Path(CGRect(x: px(l.start), y: 0, width: max(1, px(l.end) - px(l.start)), height: size.height)), with: .color(.orange.opacity(0.14))) }
                let lanes = zone.channels.count, h = size.height / CGFloat(max(lanes, 1))
                for (c, x) in zone.channels.enumerated() where !x.isEmpty {
                    let mid = h * (CGFloat(c) + 0.5), amp = h / 2 * 0.94
                    ctx.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.4)))
                    var p = Path()
                    if per < 1.5 {
                        // Close up: a line through the individual samples.
                        for f in max(0, Int(view.start))...min(x.count - 1, Int(view.start + view.span) + 1) {
                            let q = CGPoint(x: px(f), y: mid - CGFloat(min(max(x[f], -1), 1)) * amp)
                            if p.isEmpty { p.move(to: q) } else { p.addLine(to: q) }
                        }
                    } else {
                        for i in 0..<Int(size.width) {
                            let a = Int(view.start + Double(i) * per), b = min(x.count, max(a + 1, Int(view.start + Double(i + 1) * per)))
                            guard a < b else { break }
                            var lo = x[a], hi = x[a]
                            for k in stride(from: a, to: b, by: max(1, (b - a) / 160)) { lo = min(lo, x[k]); hi = max(hi, x[k]) }
                            p.move(to: CGPoint(x: CGFloat(i) + 0.5, y: mid - CGFloat(min(hi, 1)) * amp - 0.5))
                            p.addLine(to: CGPoint(x: CGFloat(i) + 0.5, y: mid - CGFloat(max(lo, -1)) * amp + 0.5))
                        }
                    }
                    ctx.stroke(p, with: .color(.accentColor), lineWidth: 1)
                }
                if let l = loop { for f in [l.start, l.end] { ctx.fill(Path(CGRect(x: px(f) - 1, y: 0, width: 2, height: size.height)), with: .color(.orange)) } }
            }
            .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                if grab == nil {
                    let x = v.startLocation.x
                    if let l = loop, min(abs(px(l.start) - x), abs(px(l.end) - x)) < 8 { grab = abs(px(l.start) - x) <= abs(px(l.end) - x) ? .start : .end } else { grab = .select(frame(x)) }
                }
                let f = frame(v.location.x)
                switch grab {
                case .start: if var l = loop { l.start = min(f, l.end - 16); draft = l }
                case .end: if var l = loop { l.end = max(f, l.start + 16); draft = l }
                case .select(let a): picked = min(a, f)..<max(a, f)
                case nil: break
                }
            }.onEnded { _ in if let d = draft { setLoop(d) }; draft = nil; grab = nil })
            .simultaneousGesture(TapGesture().onEnded { picked = nil })
            .pinchZoom($view, total: total, minSpan: 64)
            .onHorizontalScroll { d in view.start += d * per; view.clampTo(total, minSpan: 64) }
        }
        .frame(minHeight: 110)
        .accessibilityLabel("Waveform of \(zone.name)")
        .accessibilityValue(zone.validLoop.map { "Loop from \($0.start) to \($0.end)" } ?? "No loop")
    }
}

/// The few milliseconds either side of the loop's join, drawn as one line.
private struct Seam: View {
    let samples: [Float], loop: SampleLoop
    var body: some View {
        Canvas { ctx, size in
            let n = min(120, loop.length), before = samples[(loop.end - n)..<loop.end], after = samples[loop.start..<min(samples.count, loop.start + n)]
            let all = Array(before) + Array(after), top = CGFloat(max(all.map(abs).max() ?? 1, 0.001))
            var p = Path()
            for (i, v) in all.enumerated() {
                let q = CGPoint(x: CGFloat(i) / CGFloat(max(1, all.count - 1)) * size.width, y: size.height / 2 - CGFloat(v) / top * size.height * 0.45)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            ctx.fill(Path(CGRect(x: size.width / 2, y: 0, width: 1, height: size.height)), with: .color(.orange))
            ctx.stroke(p, with: .color(.accentColor), lineWidth: 1)
        }
        .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}

/// Playable keyboard, A0 to C8, shading the keys each sample covers.
struct KeyboardStrip: View {
    @EnvironmentObject var model: AppModel
    @State private var held: Int?
    private let first = 21, last = 108
    private static let black: Set<Int> = [1, 3, 6, 8, 10]
    private var whites: [Int] { (first...last).filter { !Self.black.contains($0 % 12) } }

    var body: some View {
        GeometryReader { g in
            let ww = g.size.width / CGFloat(whites.count), zones = model.current.zones.sorted { $0.low < $1.low }
            Canvas { ctx, size in
                for (i, k) in whites.enumerated() { draw(ctx, CGRect(x: CGFloat(i) * ww, y: 0, width: ww, height: size.height), k, zones, black: false) }
                for (i, k) in whites.enumerated() where k < last && Self.black.contains((k + 1) % 12) {
                    draw(ctx, CGRect(x: CGFloat(i + 1) * ww - ww * 0.3, y: 0, width: ww * 0.6, height: size.height * 0.6), k + 1, zones, black: true)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let k = key(at: v.location, ww, g.size.height)
                guard k != held else { return }
                if let h = held { model.noteOff(h) }
                held = k
                if let k { model.noteOn(k, velocity: min(127, max(20, Int(v.location.y / g.size.height * 127)))) }
            }.onEnded { _ in if let h = held { model.noteOff(h) }; held = nil })
        }
        .help("Click to play. Lower on the key is louder. A connected MIDI keyboard plays too.")
        .accessibilityLabel("Piano keyboard")
    }

    private func draw(_ ctx: GraphicsContext, _ r: CGRect, _ k: Int, _ zones: [Zone], black: Bool) {
        ctx.fill(Path(r), with: .color(black ? .black : .white))
        if let i = zones.firstIndex(where: { $0.low <= k && k <= $0.high }) {
            let chosen = zones.contains { model.selection.contains($0.id) && $0.low <= k && k <= $0.high }
            ctx.fill(Path(r), with: .color(chosen ? .orange.opacity(0.35) : Color.accentColor.opacity(i % 2 == 0 ? 0.35 : 0.18)))
        }
        if model.heldKeys.contains(k) { ctx.fill(Path(r), with: .color(.orange.opacity(0.8))) }
        ctx.stroke(Path(r), with: .color(.gray), lineWidth: 0.5)
        if zones.contains(where: { $0.root == k }) {
            ctx.fill(Path(ellipseIn: CGRect(x: r.midX - 3.5, y: r.maxY - (black ? 13 : 30), width: 7, height: 7)), with: .color(.orange))
        }
        if !black, k % 12 == 0 {
            ctx.draw(Text(noteName(k)).font(.system(size: 9)).foregroundStyle(.black), at: CGPoint(x: r.midX, y: r.maxY - 9))
        }
    }

    private func key(at p: CGPoint, _ ww: CGFloat, _ h: CGFloat) -> Int? {
        guard p.x >= 0, p.y >= 0, p.y <= h else { return nil }
        let i = Int(p.x / ww)
        guard whites.indices.contains(i) else { return nil }
        if p.y < h * 0.6 {
            let f = p.x / ww - CGFloat(i)
            if f < 0.3, whites[i] > first, Self.black.contains((whites[i] - 1) % 12) { return whites[i] - 1 }
            if f > 0.7, whites[i] < last, Self.black.contains((whites[i] + 1) % 12) { return whites[i] + 1 }
        }
        return whites[i]
    }
}
