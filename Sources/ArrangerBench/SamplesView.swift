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
                    Text("Drop WAV or AIFF files, a Korg KSC or KMP, or a SoundFont here.\nRoot keys are detected as files are added.")
                } actions: { Button("Open…") { model.openPanel() } }
                    .frame(maxHeight: .infinity)
            } else {
                VSplitView {
                    table.frame(minHeight: 140)
                    detail.frame(minHeight: 260)
                }
            }
            Divider()
            KeyboardStrip().frame(height: 92)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if model.banks.count > 1 {
                Picker("Multisample", selection: Binding(get: { model.bank }, set: { model.bank = $0; model.selection = [] })) {
                    ForEach(model.banks.indices, id: \.self) { Text(model.banks[$0].name).tag($0) }
                }.labelsHidden().frame(maxWidth: 200)
            }
            TextField("Name", text: Binding(get: { model.current.name }, set: { n in model.editSamples("name") { $0.name = n } }))
                .textFieldStyle(.roundedBorder).frame(maxWidth: 200)
            Spacer()
            Group {
                Button("Detect pitch") { model.detect() }.help("Find the root key and tuning of the selected samples, or all of them")
                Button("Auto map") { model.editSamples("auto map") { $0.autoMap() } }.help("Split the keyboard halfway between root keys")
                Button("Drum map") { model.editSamples("drum map") { $0.mapDrums() } }.help("One sample per key, from C2 up")
                Button("Velocity layers") { model.editSamples("layers") { $0.layerByLoudness() } }.help("Stack samples that share a root key, quietest first")
                Menu("Process") {
                    Button("Normalize") { model.editZones("normalize") { $0.normalize() } }
                    Button("Match loudness") { model.matchLoudness() }
                    Divider()
                    Button("Trim silence before attack") { model.editZones("trim attack") { $0.trimAttack() } }
                    Button("Soften attack (5 ms fade in)") { model.editZones("fade in") { $0.fadeIn(ms: 5) } }
                    Button("Fade out (50 ms)") { model.editZones("fade out") { $0.fadeOut(ms: 50) } }
                    Divider()
                    Button("Find loop") { model.autoLoop() }
                    Button("Crossfade loop (20 ms)") { model.editZones("crossfade") { $0.crossfadeLoop() } }
                    Button("Remove loop") { model.editZones("unloop") { $0.loop = nil } }
                }.fixedSize()
            }.disabled(model.current.zones.isEmpty)
        }.padding(10)
    }

    private var table: some View {
        Table(model.current.zones, selection: $model.selection) {
            TableColumn("Sample") { Text($0.name).lineLimit(1) }.width(min: 140, ideal: 240)
            TableColumn("Detected") { z in
                if let d = z.detected {
                    Text("\(noteName(d.note)) \(d.cents >= 0 ? "+" : "−")\(abs(d.cents))¢").monospacedDigit()
                        .foregroundStyle(d.note == z.root ? Color.primary : Color.orange)
                        .help(d.note == z.root ? "Matches the root key" : "Differs from the root key")
                } else { Text("—").foregroundStyle(.secondary) }
            }.width(80)
            TableColumn("Root") { Text(noteName($0.root)) }.width(50)
            TableColumn("Tune") { Text("\($0.tune)").monospacedDigit() }.width(45)
            TableColumn("Keys") { Text("\(noteName($0.low)) – \(noteName($0.high))") }.width(90)
            TableColumn("Velocity") { Text("\($0.velLow) – \($0.velHigh)").monospacedDigit() }.width(75)
            TableColumn("Length") { Text(String(format: "%.2f s", $0.duration)).monospacedDigit() }.width(60)
            TableColumn("Loop") { Text($0.validLoop == nil ? "Off" : "On").foregroundStyle($0.validLoop == nil ? .secondary : .primary) }.width(40)
            TableColumn("Format") { Text("\($0.sampleRate) Hz \($0.isStereo ? "stereo" : "mono")").monospacedDigit() }.width(110)
        }
        .onDeleteCommand { model.removeSelected() }
        .contextMenu { Button("Remove") { model.removeSelected() }.disabled(model.selection.isEmpty) }
    }

    @ViewBuilder private var detail: some View {
        if let i = model.focused {
            let z = model.current.zones[i]
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    WaveformView(zone: z) { l in model.editSamples("loop") { $0.zones[i].loop = l } }
                    Text(z.validLoop.map { "Loop \($0.start) – \($0.end), \($0.length) frames. Drag the orange edges to move it." } ?? "No loop. Use Process > Find loop to add one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                inspector(i, z).frame(width: 230)
            }.padding(12)
        } else {
            Text("Select a sample to edit it.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func inspector(_ i: Int, _ z: Zone) -> some View {
        func field(_ key: WritableKeyPath<Zone, Int>, _ name: String) -> Binding<Int> {
            Binding(get: { model.current.zones.indices.contains(i) ? model.current.zones[i][keyPath: key] : 0 },
                    set: { v in model.editSamples(name) { $0.zones[i][keyPath: key] = v } })
        }
        return ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Name")
                    TextField("", text: Binding(get: { z.name }, set: { n in model.editSamples("zone name") { $0.zones[i].name = n } })).textFieldStyle(.roundedBorder)
                }
                GridRow { Text("Root key"); Stepper(noteName(z.root), value: field(\.root, "root"), in: 0...127) }
                GridRow { Text("Tune"); Stepper("\(z.tune) cents", value: field(\.tune, "tune"), in: -99...99) }
                GridRow { Text("Lowest key"); Stepper(noteName(z.low), value: field(\.low, "low"), in: 0...z.high) }
                GridRow { Text("Highest key"); Stepper(noteName(z.high), value: field(\.high, "high"), in: z.low...127) }
                GridRow { Text("Velocity from"); Stepper("\(z.velLow)", value: field(\.velLow, "vel low"), in: 1...z.velHigh) }
                GridRow { Text("Velocity to"); Stepper("\(z.velHigh)", value: field(\.velHigh, "vel high"), in: z.velLow...127) }
                GridRow {
                    Text("Level")
                    HStack {
                        Button("−1 dB") { model.editSamples("gain") { $0.zones[i].gain(db: -1) } }
                        Button("+1 dB") { model.editSamples("gain") { $0.zones[i].gain(db: 1) } }.disabled(z.peak >= 0.99)
                    }.controlSize(.small)
                }
            }.monospacedDigit()
        }
    }
}

struct WaveformView: View {
    let zone: Zone
    let setLoop: (SampleLoop) -> Void
    @State private var draft: SampleLoop?
    @State private var grab: Bool?   // true: start edge, false: end edge

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, n = CGFloat(max(zone.frames, 1)), loop = draft ?? zone.validLoop
            ZStack {
                Canvas { ctx, size in
                    let mid = size.height / 2, x = zone.channels[0], cols = Int(size.width)
                    guard cols > 0, !x.isEmpty else { return }
                    var p = Path()
                    for c in 0..<cols {
                        let a = c * x.count / cols, b = max(a + 1, (c + 1) * x.count / cols)
                        var lo: Float = 0, hi: Float = 0
                        for k in stride(from: a, to: min(b, x.count), by: max(1, (b - a) / 200)) { lo = min(lo, x[k]); hi = max(hi, x[k]) }
                        p.move(to: CGPoint(x: CGFloat(c) + 0.5, y: mid - CGFloat(hi) * mid * 0.95 - 0.5))
                        p.addLine(to: CGPoint(x: CGFloat(c) + 0.5, y: mid - CGFloat(lo) * mid * 0.95 + 0.5))
                    }
                    ctx.stroke(p, with: .color(.accentColor), lineWidth: 1)
                }
                .id(zone.id)
                if let l = loop {
                    let a = CGFloat(l.start) / n * w, b = CGFloat(l.end) / n * w
                    Rectangle().fill(.orange.opacity(0.15)).frame(width: max(1, b - a)).position(x: (a + b) / 2, y: g.size.height / 2)
                    ForEach([a, b], id: \.self) { x in Rectangle().fill(.orange).frame(width: 2).position(x: x, y: g.size.height / 2) }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                guard let base = zone.validLoop else { return }
                if grab == nil {
                    let a = abs(CGFloat(base.start) / n * w - v.startLocation.x), b = abs(CGFloat(base.end) / n * w - v.startLocation.x)
                    guard min(a, b) < 10 else { return }
                    grab = a < b
                }
                let f = min(max(Int(v.location.x / w * n), 0), zone.frames)
                var l = draft ?? base
                if grab! { l.start = min(f, l.end - 16) } else { l.end = max(f, l.start + 16) }
                draft = l
            }.onEnded { _ in
                if let d = draft { setLoop(d) }
                draft = nil; grab = nil
            })
        }
        .frame(minHeight: 120)
        .accessibilityLabel("Waveform of \(zone.name)")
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
            let ww = g.size.width / CGFloat(whites.count), zones = model.current.zones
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
                if let h = held { model.samplePlayer.off(h) }
                held = k
                if let k { model.noteOn(k, velocity: min(127, max(20, Int(v.location.y / g.size.height * 127)))) }
            }.onEnded { _ in if let h = held { model.samplePlayer.off(h) }; held = nil })
        }
        .help("Click to play. Lower on the key is louder.")
        .accessibilityLabel("Piano keyboard")
    }

    private func draw(_ ctx: GraphicsContext, _ r: CGRect, _ k: Int, _ zones: [Zone], black: Bool) {
        ctx.fill(Path(r), with: .color(black ? .black : .white))
        if let i = zones.firstIndex(where: { $0.low <= k && k <= $0.high }) {
            ctx.fill(Path(r), with: .color(Color.accentColor.opacity(i % 2 == 0 ? 0.35 : 0.18)))
        }
        if held == k { ctx.fill(Path(r), with: .color(.orange.opacity(0.7))) }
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
