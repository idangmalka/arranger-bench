import BenchCore
import SwiftUI

/// Where each key lies across the width, A0 to C8.
struct KeyLayout {
    static let first = 21, last = 108
    static func isBlack(_ k: Int) -> Bool { [1, 3, 6, 8, 10].contains(k % 12) }
    static let whites = (first...last).filter { !isBlack($0) }
    private static let place = Dictionary(uniqueKeysWithValues: whites.enumerated().map { ($1, $0) })
    let width: CGFloat
    var white: CGFloat { width / CGFloat(Self.whites.count) }

    /// The left and right edge of a key. White keys are cut where black ones stand, so that neighbours never overlap.
    func span(_ k: Int) -> (left: CGFloat, right: CGFloat) {
        let k = min(max(k, Self.first), Self.last)
        if Self.isBlack(k) { let x = CGFloat(Self.place[k - 1]! + 1) * white; return (x - white * 0.3, x + white * 0.3) }
        let x = CGFloat(Self.place[k]!) * white
        return (x + (k > Self.first && Self.isBlack(k - 1) ? white * 0.3 : 0), x + white - (k < Self.last && Self.isBlack(k + 1) ? white * 0.3 : 0))
    }
    /// The key at a point, where `depth` runs from 0 at the back to 1 at the front.
    func key(x: CGFloat, depth: CGFloat) -> Int? {
        let i = Int((x / white).rounded(.down))
        guard x >= 0, (0...1).contains(depth), Self.whites.indices.contains(i) else { return nil }
        let k = Self.whites[i]
        if depth < 0.6 {
            let f = x / white - CGFloat(i)
            if f < 0.3, k > Self.first, Self.isBlack(k - 1) { return k - 1 }
            if f > 0.7, k < Self.last, Self.isBlack(k + 1) { return k + 1 }
        }
        return k
    }
}

/// Playable keyboard, A0 to C8. The bars along the top show the keys each sample covers.
struct KeyboardStrip: View {
    @EnvironmentObject var model: AppModel
    @State private var held: Int?
    /// The key the arrow keys have moved to.
    @State private var cursor = 60
    @FocusState private var focused: Bool
    @State private var pointer = KeyPointer()
    private let band: CGFloat = 10

    var body: some View {
        GeometryReader { g in
            let l = KeyLayout(width: g.size.width), zones = model.current.zones.sorted { ($0.low, $0.velLow) < ($1.low, $1.velLow) }
            Canvas { ctx, size in
                var kind = [(chosen: Bool, odd: Bool, root: Bool)?](repeating: nil, count: 128)
                var ranges: [ClosedRange<Int>] = []
                for z in zones {
                    let r = z.low...max(z.low, z.high)
                    if ranges.last != r { ranges.append(r) }
                    let odd = ranges.count % 2 == 1, chosen = model.selection.contains(z.id)
                    for k in r where k < 128 { kind[k] = (chosen || kind[k]?.chosen == true, kind[k]?.odd ?? odd, kind[k]?.root == true) }
                }
                for z in zones where (0..<128).contains(z.root) { kind[z.root] = (kind[z.root]?.chosen ?? false, kind[z.root]?.odd ?? false, true) }
                for black in [false, true] { for k in KeyLayout.first...KeyLayout.last where KeyLayout.isBlack(k) == black { draw(ctx, l, k, kind[k], zones, size.height) } }
                // Wide ones first, so that none is hidden. Chosen ones last, so that they lie on top of other layers on the same keys.
                for chosen in [false, true] {
                    for z in zones.sorted(by: { Self.width($0) > Self.width($1) }) where model.selection.contains(z.id) == chosen && z.low <= KeyLayout.last && z.high >= KeyLayout.first {
                        let a = l.span(z.low).left, b = l.span(max(z.low, z.high)).right
                        ctx.fill(Path(CGRect(x: a + 0.5, y: 2, width: max(1.5, b - a - 1), height: band - 4)), with: .color(chosen ? .accentColor : .secondary.opacity(0.55)))
                    }
                }
            }
            .contentShape(Rectangle())
            .modifier(KeyMenu(pointer: pointer, layout: l, band: band, height: g.size.height))
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if v.startLocation.y < band { return }
                let depth = (v.location.y - band) / max(1, g.size.height - band)
                let k = l.key(x: v.location.x, depth: depth)
                // No hovering is reported while the button is down.
                if let k, k != pointer.key { pointer.key = k }
                play(k, velocity: min(127, max(20, Int(depth * 127))))
            }.onEnded { v in
                play(nil)
                // A click on a bar chooses the sample it stands for.
                if v.startLocation.y < band, let k = l.key(x: v.startLocation.x, depth: 0), let id = Self.pick(at: k, zones, chosen: model.selection) {
                    // With Shift or Command it joins the ones already chosen, or leaves them.
                    let more = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
                    guard more else { model.selection = [id]; return }
                    let here = model.shownZones.filter { $0.low <= k && k <= max($0.low, $0.high) }.map(\.id)
                    if here.allSatisfy(model.selection.contains) { model.selection.subtract(here) } else { model.selection.formUnion(here) }
                }
            })
        }
        .focusable(interactions: .activate).focusEffectDisabled().focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { p in
            play(nil)
            cursor = min(max(cursor + (p.key == .rightArrow ? 1 : -1) * (p.modifiers.contains(.shift) ? 12 : 1), KeyLayout.first), KeyLayout.last)
            return .handled
        }
        .onKeyPress(.space) { model.playChosenSample(); return .handled }
        .onKeyPress(keys: [.return], phases: [.down, .up]) { p in play(p.phase == .down ? cursor : nil); return .handled }
        .onChange(of: focused) { if !focused { play(nil) } else if let z = model.selectedZones.first { cursor = min(max(z.root, KeyLayout.first), KeyLayout.last) } }
        .onDisappear { play(nil) }
        .help("Click to play. Lower on the key is louder. A connected MIDI keyboard plays too. The bars show which keys each sample covers; click one to choose the sample, and again for the next sample on the same keys. With Shift or Command, a click adds the samples there. Right-click a key for more. From the keyboard: Left and Right Arrow move, Return plays.")
        .accessibilityRepresentation { buttons }
    }

    private static func width(_ z: Zone) -> Int { max(0, z.high - z.low) }
    /// The sample a click on the bars chooses: the narrowest on that key, which lies on top. Another click goes on to the next one there.
    static func pick(at k: Int, _ zones: [Zone], chosen: Set<UUID>) -> UUID? {
        let here = zones.filter { $0.low <= k && k <= max($0.low, $0.high) }.sorted { (width($0), $0.high, $0.velLow) < (width($1), $1.high, $1.velLow) }.map(\.id)
        guard chosen.count == 1, let i = here.firstIndex(where: chosen.contains) else { return here.first }
        return here[(i + 1) % here.count]
    }
    /// For each sample the key nearest its root on which it is the one that plays. Samples with narrower ones on all their keys are missing.
    static func ownKeys(_ ms: Multisample) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for l in ms.layers() {
            for (k, i) in ms.keyOwners(l.indices).enumerated() {
                guard let z = i.map({ ms.zones[$0] }) else { continue }
                if let o = out[z.id], abs(o - z.root) <= abs(k - z.root) { continue }
                out[z.id] = k
            }
        }
        return out
    }

    /// One button per sample, for VoiceOver.
    private var buttons: some View {
        let own = Self.ownKeys(model.current)
        return VStack {
            ForEach(model.current.zones) { z in
                let k = own[z.id]
                Button(Self.label(z) + (k == nil ? ", never plays, because other samples cover its keys" : "")) {
                    guard let k else { return }
                    model.noteOn(k, velocity: (z.velLow + z.velHigh) / 2)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.noteOff(k) }
                }.disabled(k == nil).accessibilityHint(k == nil ? "" : "Plays the sample").accessibilityAddTraits(model.selection.contains(z.id) ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Piano keyboard")
    }
    static func label(_ z: Zone) -> String {
        "\(z.name), \(z.low == z.high ? noteName(z.low) : "\(noteName(z.low)) to \(noteName(z.high))"), root \(noteName(z.root))" + (z.velLow > 1 || z.velHigh < 127 ? ", velocity \(z.velLow) to \(z.velHigh)" : "")
    }

    private func play(_ k: Int?, velocity: Int = 100) {
        guard k != held else { return }
        if let h = held { model.noteOff(h) }
        held = k
        if let k { model.noteOn(k, velocity: velocity) }
    }

    private func draw(_ ctx: GraphicsContext, _ l: KeyLayout, _ k: Int, _ kind: (chosen: Bool, odd: Bool, root: Bool)?, _ zones: [Zone], _ height: CGFloat) {
        let black = KeyLayout.isBlack(k), s = l.span(k)
        let i = black ? s.left : (KeyLayout.whites.firstIndex(of: k).map { CGFloat($0) * l.white } ?? 0)
        let r = CGRect(x: i, y: band, width: black ? s.right - s.left : l.white, height: (height - band) * (black ? 0.6 : 1))
        ctx.fill(Path(r), with: .color(black ? .black : .white))
        if let kind, zones.contains(where: { $0.low <= k && k <= $0.high }) { ctx.fill(Path(r), with: .color(.accentColor.opacity(kind.chosen ? 0.55 : kind.odd ? 0.3 : 0.14))) }
        if model.heldKeys.contains(k) { ctx.fill(Path(r), with: .color(.accentColor)) }
        ctx.stroke(Path(r), with: .color(.gray), lineWidth: 0.5)
        if focused, k == cursor { ctx.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(black ? .white : .black), lineWidth: 2) }
        if kind?.root == true {
            let dot = CGRect(x: r.midX - 3.5, y: r.maxY - (black ? 13 : 31), width: 7, height: 7)
            ctx.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(.white))
            ctx.fill(Path(ellipseIn: dot), with: .color(Color(white: 0.1)))
        }
        if !black, k % 12 == 0 {
            ctx.draw(Text(noteName(k)).font(.system(size: 10)).foregroundStyle(.black), at: CGPoint(x: r.midX, y: r.maxY - 9))
        }
    }
}

/// The right-click menu of a piano key: choose the samples that play on it, or give the chosen ones a new place.
/// It follows the pointer itself, so that the piano is not drawn again for every move.
@MainActor private final class KeyPointer: ObservableObject { @Published var key: Int? }
private struct KeyMenu: ViewModifier {
    @EnvironmentObject var model: AppModel
    @ObservedObject var pointer: KeyPointer
    let layout: KeyLayout, band: CGFloat, height: CGFloat
    func body(content: Content) -> some View {
        content.onContinuousHover { p in
            // Where the pointer was last stays: the menu itself takes it away from the piano.
            guard case .active(let at) = p, let k = layout.key(x: at.x, depth: min(1, max(0, (at.y - band) / max(1, height - band)))), k != pointer.key else { return }
            pointer.key = k
        }.contextMenu { if let key = pointer.key { items(key) } }
    }
    @ViewBuilder private func items(_ k: Int) -> some View {
        let here = model.shownZones.filter { $0.low <= k && k <= max($0.low, $0.high) }, chosen = model.selectedZones, name = noteName(k)
        Section("Samples on \(name)") {
            ForEach(here.prefix(12)) { z in Button("Select “\(z.name)”" + (z.velLow > 1 || z.velHigh < 127 ? ", velocity \(z.velLow) to \(z.velHigh)" : "")) { model.selection = [z.id] } }
            if here.count > 1 { Button("Select All \(here.count)") { model.selection = Set(here.map(\.id)) } }
            if here.isEmpty { Text("None") }
        }
        Section(chosen.count == 1 ? "For “\(chosen[0].name)”" : "For the \(chosen.count) Selected Samples") {
            Button("Set Root Key to \(name)") { model.placeSelection("Set Root Key") { $0.root = k } }
            Button("Set Lowest Key to \(name)") { model.placeSelection("Set Lowest Key") { $0.low = k; $0.high = max($0.high, k) } }
            Button("Set Highest Key to \(name)") { model.placeSelection("Set Highest Key") { $0.high = k; $0.low = min($0.low, k) } }
        }.disabled(chosen.isEmpty)
        if !model.showsTyping { Divider(); Button("Musical Typing") { model.showsTyping = true } }
    }
}
extension AppModel {
    /// The samples the name filter shows. Nothing out of sight may join a selection.
    var shownZones: [Zone] { SampleTable.rows(current.zones, find: sampleFilter, order: []) }
    func placeSelection(_ name: String, _ change: (inout Zone) -> Void) { commitEdits(); editZones(Set(selectedZones.map(\.id)), name, change) }
}
