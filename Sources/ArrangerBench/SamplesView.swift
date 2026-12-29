import BenchCore
import SwiftUI

struct SamplesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.isShort) private var isShort
    @State private var finding = false

    var body: some View {
        HStack(spacing: 0) {
            if model.banks.count > 1 || !model.own.entries.isEmpty {
                MultisampleList().frame(width: 180)
                Divider()
            }
            editor
        }
        .modifier(SampleKeys(model: model, auditioner: model.library.auditioner))
        .onChange(of: model.selection) { if let p = model.library.auditioner.playing, !model.selection.contains(p) { model.library.auditioner.stop() } }
        .onDisappear { model.library.auditioner.stop() }
    }

    private var editor: some View {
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
                    SampleTable(finding: $finding).frame(minHeight: 130, idealHeight: 260)
                    detail.frame(minHeight: 300, idealHeight: 360)
                }
                if !isShort {
                    Divider()
                    KeyboardStrip().frame(height: 100)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                Button("New Multisample") { model.addMultisample(copy: false) }
                Button("Duplicate “\(model.current.name)”") { model.addMultisample(copy: true) }
                Button("Delete “\(model.current.name)”") { model.removeMultisample() }
                Divider()
                Button("Import Samples as a New Sound…") { model.importSounds(for: nil) }
                Button("Keep “\(model.current.name)” in My Sounds") { model.keepInMySounds() }.disabled(model.current.zones.isEmpty || model.isKept)
            } label: { Text("Multisample") }
                .fixedSize()
            NameField(label: "Multisample name", value: model.current.name) { n in model.editSamples("Rename") { $0.name = n } }.frame(maxWidth: 200)
            if !model.current.zones.isEmpty {
                Menu("Use in Style") { ForEach(StyleTrack.allCases) { t in Button(t.title) { model.useCurrentSound(on: t) } } }
                    .fixedSize().help("Play a track of the style with “\(model.current.name)”")
            }
            Spacer()
            if !model.current.zones.isEmpty {
                Button { finding.toggle() } label: { Image(systemName: "magnifyingglass") }.keyboardShortcut("f", modifiers: [.command, .option])
                    .help("Filter the samples by name (⌥⌘F)").accessibilityLabel("Filter samples")
                if !model.newIDs.isEmpty { Button("Select \(model.newIDs.count) New") { model.selectNew() }.help("Select every sample that was just added, to change them together").fixedSize() }
                Text("Applies to \(model.scope)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button("Detect Pitch") { model.detect() }.help("Find the root key and tuning").disabled(model.targetIDs.isEmpty)
                Menu("Map") {
                    Button("Auto Map by Root Key") { model.editSamples("Auto Map") { $0.autoMap() } }
                    Button("Drum Map, Drums by Name") { model.drumMap() }
                    Button("Velocity Layers by Loudness") { model.layerByLoudness() }
                }.fixedSize().help("Mapping always covers the whole multisample")
                Menu("Process") { ProcessItems(model: model) }.fixedSize()
            }
        }.padding(10)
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
                caption(label)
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
                    GridRow { Text("Editing \(picked.count) samples together. The waveform shows “\(model.current.distinctNames()[z.id] ?? z.name)”.").lineLimit(3).font(.caption).foregroundStyle(.secondary).gridCellColumns(2) }
                } else {
                    GridRow { caption("Name"); NameField(label: "Sample name", value: z.name) { n in model.editZones(ids, "Rename Sample") { $0.name = n } } }
                }
                field("Root key", \.root, 0...127, isKey: true)
                field("Tune (cents)", \.tune, -99...99)
                field("Lowest key", \.low, 0...127, isKey: true)
                field("Highest key", \.high, 0...127, isKey: true)
                field("Velocity from", \.velLow, 1...127)
                field("Velocity to", \.velHigh, 1...127)
                GridRow {
                    Toggle("Same pitch on every key", isOn: Binding(get: { z.fixedPitch }, set: { v in model.editZones(ids, "Fixed Pitch") { $0.fixedPitch = v } }))
                        .help("For drums and effects that should not change pitch across their keys").gridCellColumns(2)
                }
                GridRow {
                    caption("Peak")
                    HStack(spacing: 6) {
                        Text(peak > 0 ? String(format: "%.1f dB", 20 * log10(peak)) : "silent").fixedSize()
                        if peak > 1 { WarningMark().help("Louder than full scale. It will distort. Use Process > Normalize.") }
                        Button("−1") { model.editZones(ids, "Lower Level") { $0.gain(db: -1) } }.accessibilityLabel("Lower by 1 dB")
                        Button("+1") { model.editZones(ids, "Raise Level") { $0.gain(db: 1) } }.accessibilityLabel("Raise by 1 dB")
                            .disabled(peak * 1.1221 > 1).help("Unavailable when the result would clip")
                    }.controlSize(.small)
                }
            }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// One width for every label, so that nothing moves when the selection changes.
    private func caption(_ s: String) -> some View { Text(s).lineLimit(1).frame(width: 84, alignment: .leading) }
}

/// Space plays or stops the chosen sample and Esc stops it, unless someone is typing, a sheet is open or Space belongs to a button.
struct SampleKeys: ViewModifier {
    let model: AppModel, auditioner: Auditioner
    @State private var monitor: Any?
    enum Act { case playOrStop, stop }
    static func act(_ e: NSEvent, typing: Bool, onControl: Bool = false, playing: Bool) -> Act? {
        guard !typing, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
        return e.keyCode == 49 ? onControl ? nil : .playOrStop : e.keyCode == 53 && playing ? .stop : nil
    }
    /// With keyboard navigation on in macOS, Tab reaches buttons, checkboxes and menus, and Space works the one it is on.
    static func isControl(_ r: NSResponder?, navigating: Bool) -> Bool { navigating && r is NSView && !(r is NSTableView) }
    func body(content: Content) -> some View {
        content.onAppear {
            monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                MainActor.assumeIsolated {
                    guard let w = e.window, w.sheetParent == nil, w.attachedSheet == nil, !(w is NSPanel), !model.busy,
                          let act = Self.act(e, typing: w.firstResponder is NSText, onControl: Self.isControl(w.firstResponder, navigating: NSApp.isFullKeyboardAccessEnabled),
                                             playing: auditioner.playing != nil) else { return e }
                    if act == .stop { auditioner.stop() } else if !e.isARepeat { model.playChosenSample() }
                    return nil
                }
            }
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }
}

private struct PlayButton: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var auditioner: Auditioner
    let zone: Zone
    var body: some View {
        let on = auditioner.playing == zone.id
        Button { model.playChosenSample() } label: { Image(systemName: on ? "stop.fill" : "play.fill").frame(width: 14) }
            .help(on ? "Stop (Space)" : "Play this recording at its own pitch (Space)").accessibilityLabel(on ? "Stop" : "Play \(zone.name)")
    }
}
/// Where the recording is playing. It has a view of its own, so that the waveform is not drawn again for every step.
private struct Playhead: View {
    @ObservedObject var auditioner: Auditioner
    let zone: Zone, view: Viewport
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: auditioner.playing != zone.id)) { _ in
                if auditioner.playing == zone.id, let t = auditioner.position {
                    let x = (t * Double(zone.sampleRate) - view.start) / view.span * g.size.width
                    if (0...g.size.width).contains(x) { Rectangle().fill(Color.primary).frame(width: 1.5).offset(x: x) }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The peaks of the sample on screen, worked out once for each version of its audio.
final class PeakCache {
    /// Holding the audio itself keeps its address from being used again for something else.
    private var kept: [[Float]] = [], peaks: [WaveformPeaks] = []
    func callAsFunction(_ channels: [[Float]]) -> [WaveformPeaks] {
        func start(_ c: [Float]) -> UnsafePointer<Float>? { c.withUnsafeBufferPointer(\.baseAddress) }
        if kept.count != channels.count || zip(kept, channels).contains(where: { $0.count != $1.count || start($0) != start($1) }) {
            peaks = channels.map(WaveformPeaks.init); kept = channels
        }
        return peaks
    }
}
enum WaveShape {
    /// The lowest and highest value in each of `width` columns that show `per` frames each. No frame is ever left out.
    static func columns(_ x: [Float], _ peaks: WaveformPeaks, start: Double, per: Double, width: Int) -> [(low: Float, high: Float)] {
        var out: [(low: Float, high: Float)] = []
        out.reserveCapacity(width)
        for i in 0..<max(0, width) {
            let a = max(0, Int(start + Double(i) * per)), b = min(x.count, max(a + 1, Int(start + Double(i + 1) * per)))
            guard a < b else { break }
            out.append(peaks.range(a..<b, of: x))
        }
        return out
    }
}

struct WaveformEditor: View {
    @EnvironmentObject var model: AppModel
    let zone: Zone
    @State private var view = Viewport()
    @State private var draft: SampleLoop?
    @State private var picked: Range<Int>?
    @State private var grab: Grab?
    @State private var peaks = PeakCache()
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
                PlayButton(auditioner: model.library.auditioner, zone: zone)
                Button { view.zoom(2, total: total, minSpan: 64) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel("Zoom out")
                Button { view.zoom(0.5, total: total, minSpan: 64) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel("Zoom in")
                Button("Fit") { view = Viewport(start: 0, span: total) }.accessibilityLabel("Show the whole sample")
                if let l = loop {
                    Button("Loop Start") { focus(l.start) }.help("Zoom to the loop start")
                    Button("Loop End") { focus(l.end) }.help("Zoom to the loop end")
                }
                Spacer()
                if let p = picked, p.count > 16 {
                    Button("Trim to Selection") { model.editZones([zone.id], "Trim") { $0.trim(to: p) }; picked = nil }
                        .help("Keeps only the selected part. Cuts are faded over 2 ms so that they do not click.")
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
                let peaks = peaks(zone.channels), lanes = zone.channels.count, h = size.height / CGFloat(max(lanes, 1))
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
                        for (i, v) in WaveShape.columns(x, peaks[c], start: view.start, per: per, width: Int(size.width.rounded(.up))).enumerated() {
                            p.move(to: CGPoint(x: CGFloat(i) + 0.5, y: mid - CGFloat(min(max(v.high, -1), 1)) * amp - 0.5))
                            p.addLine(to: CGPoint(x: CGFloat(i) + 0.5, y: mid - CGFloat(max(min(v.low, 1), -1)) * amp + 0.5))
                        }
                    }
                    ctx.stroke(p, with: .color(.accentColor), lineWidth: 1)
                }
                if let l = loop { for f in [l.start, l.end] { ctx.fill(Path(CGRect(x: px(f) - 1, y: 0, width: 2, height: size.height)), with: .color(.orange)) } }
            }
            .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay { Playhead(auditioner: model.library.auditioner, zone: zone, view: view) }
            .contentShape(Rectangle())
            .pointer { p in loop.map { min(abs(px($0.start) - p.x), abs(px($0.end) - p.x)) < 8 } == true ? .resizeLeftRight : .iBeam }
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
