import BenchCore
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Musical Typing: the Mac's keyboard plays notes while its small window is open.
@MainActor final class TypingKeyboard: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var state = MusicalTyping()
    private unowned let model: AppModel
    /// Which key each finger, or the mouse, holds down. Notes that only the sustain keeps are in `ringing`.
    private var down: [Int: Int] = [:], ringing = Set<Int>(), bends: [UInt16] = []
    private var monitor: Any?, panel: NSPanel?, watching: [AnyCancellable] = []
    static let mouse = -1

    init(_ m: AppModel) { model = m }

    // MARK: Playing

    func press(_ key: Int, velocity: Int? = nil, by source: Int) {
        lift(source)
        guard (0...127).contains(key) else { return }
        // The same note again starts anew, as on a piano with the pedal down.
        if ringing.remove(key) != nil || down.values.contains(key) { model.typedNote(key, 0) }
        down[source] = key
        model.typedNote(key, velocity ?? state.velocity)
    }
    func lift(_ source: Int) {
        guard let key = down.removeValue(forKey: source), !down.values.contains(key) else { return }
        if state.sustain { ringing.insert(key) } else { model.typedNote(key, 0) }
    }
    /// Lets go of everything. Needed whenever the release of a key might not reach the app.
    func releaseAll() {
        for k in Set(down.values).union(ringing) { model.typedNote(k, 0) }
        down = [:]; ringing = []; bends = []
        if state.bend != 0 { state.bend = 0; sendWheels() }
    }
    func toggleSustain() {
        state.sustain.toggle()
        guard !state.sustain else { return }
        for k in ringing.subtracting(down.values) { model.typedNote(k, 0) }
        ringing = []
    }
    func moveOctave(_ by: Int) { state.moveOctave(by) }
    func center(on key: Int) { state.center(on: key) }
    func changeVelocity(_ by: Int) { state.changeVelocity(by) }
    func setVelocity(_ v: Int) { state.setVelocity(v) }
    func setModulation(_ v: Int) { state.modulation = v; sendWheels() }
    func setBend(_ v: Int) { guard v != state.bend else { return }; state.bend = v; sendWheels() }
    private func sendWheels() { model.typedWheels(bend: state.bend, modulation: state.modulation) }

    /// True if the key was meant for the piano, and nobody else may see it.
    func take(_ code: UInt16, down isDown: Bool, repeated: Bool = false) -> Bool {
        guard isDown else {
            if let i = bends.firstIndex(of: code) { bends.remove(at: i); setBend(bends.last == MusicalTyping.bends[0] ? -1 : bends.isEmpty ? 0 : 1); return true }
            guard down[Int(code)] != nil else { return false }
            lift(Int(code)); return true
        }
        guard let c = MusicalTyping.command(code) else { return MusicalTyping.isCharacter(code) }
        // The next answer to choose by ear has the number keys.
        switch c {
        case .bend, .modulation: if model.workspace == .library, model.library.isChecking { return false }
        default: break
        }
        if case .velocity(let v) = c { changeVelocity(v); return true }
        guard !repeated else { return true }
        switch c {
        case .note(let n): press(state.base + n, by: Int(code))
        case .octave(let n): moveOctave(n)
        case .bend(let b): if !bends.contains(code) { bends.append(code) }; setBend(b)
        case .modulation(let v): setModulation(v)
        case .sustain: toggleSustain()
        case .velocity: break
        }
        return true
    }
    private func take(_ e: NSEvent) -> Bool {
        if e.type == .flagsChanged {
            // macOS keeps the release of a key to itself while Command is down.
            if e.modifierFlags.contains(.command) { releaseAll() }
            return false
        }
        if e.type == .keyUp { return take(e.keyCode, down: false) }
        guard e.modifierFlags.intersection([.command, .option, .control]).isEmpty, !(e.keyCode == MusicalTyping.tab && e.modifierFlags.contains(.shift)),
              !model.busy, !model.welcoming, model.export == nil, model.styleChoice == nil,
              let w = e.window, w === panel || w.identifier?.rawValue == "main", w.attachedSheet == nil, !(w.firstResponder is NSText) else { return false }
        return take(e.keyCode, down: true, repeated: e.isARepeat)
    }

    // MARK: The window

    func open() {
        guard monitor == nil else { return }
        // The cursor may still be in a name, which would get the letters. What was typed so far is kept.
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), w.firstResponder is NSText { model.commitEdits(); w.makeFirstResponder(nil) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            MainActor.assumeIsolated { self?.take(e) == true ? nil : e }
        }
        let n = NotificationCenter.default
        // An open menu, too, keeps the release of a key to itself.
        watching = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification, NSMenu.didBeginTrackingNotification].map { x in n.publisher(for: x).sink { [weak self] _ in MainActor.assumeIsolated { self?.releaseAll() } } }
        let p = panel ?? makePanel()
        panel = p
        p.orderFront(nil)
    }
    func close() {
        releaseAll()
        if state.modulation != 0 { setModulation(0) }
        if state.sustain { state.sustain = false }
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil; watching = []
        panel?.orderOut(nil)
    }
    private func makePanel() -> NSPanel {
        // It never becomes the key window, so the lists and menus go on working as before.
        let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: true)
        p.title = "Musical Typing"; p.isFloatingPanel = true; p.becomesKeyOnlyIfNeeded = true; p.isReleasedWhenClosed = false; p.delegate = self
        let v = NSHostingView(rootView: TypingView(typing: self, library: model.library).environmentObject(model))
        p.contentView = v; p.setContentSize(v.fittingSize)
        if let main = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.frame { p.setFrameOrigin(NSPoint(x: main.midX - p.frame.width / 2, y: main.minY + 130)) } else { p.center() }
        return p
    }
    func windowWillClose(_ n: Notification) { model.showsTyping = false }
    #if DEBUG
    var picture: NSView? { panel?.contentView }
    #endif
}

/// What is printed on a key in the language in use, or in a Latin one if that has other letters.
enum KeyCap {
    private static let names = Dictionary(uniqueKeysWithValues: (0...50).map { (UInt16($0), read(UInt16($0))) })
    static func name(_ code: UInt16) -> String { names[code] ?? "" }
    private static func read(_ code: UInt16) -> String {
        guard let s = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return "" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
        let e = data.withUnsafeBytes { UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out) }
        return e == noErr ? String(utf16CodeUnits: out, count: n).uppercased() : ""
    }
}

struct TypingView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var typing: TypingKeyboard
    @ObservedObject var library: LibraryModel
    private static let codes = MusicalTyping.notes.sorted { $0.value < $1.value }
    static let whites = codes.filter { !KeyLayout.isBlack($0.value) }
    // On a line of its own: together with the one above, the compiler gave both the same filter.
    static let blacks = codes.filter { KeyLayout.isBlack($0.value) }
    private static let white: CGFloat = 46, black: CGFloat = 30, tall: CGFloat = 128, short: CGFloat = 78
    static let width = white * CGFloat(whites.count)
    private var state: MusicalTyping { typing.state }

    /// The left edge of a note, counted from the lowest C.
    private static func left(_ n: Int) -> CGFloat {
        let below = CGFloat(whites.filter { $0.value < n }.count) * white
        return KeyLayout.isBlack(n) ? below - black / 2 : below
    }
    static func note(at p: CGPoint) -> Int? {
        guard p.x >= 0, p.x < width, p.y >= 0, p.y <= tall else { return nil }
        if p.y < short, let b = blacks.first(where: { (left($0.value)..<left($0.value) + black).contains(p.x) }) { return b.value }
        return whites[Int(p.x / white)].value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            wheels
            overview
            piano
            settings
            Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(14).fixedSize()
        .contentShape(Rectangle()).contextMenu { menu }
    }

    private var hint: String {
        if model.welcoming { return "Open samples or a style first." }
        return switch model.workspace {
        case .library: library.focus?.zone == nil ? "Choose a recording to play it." : library.isChecking ? "Plays the chosen recording. The number keys choose a sound here." : "Plays the chosen recording. \(noteName(60)) is the pitch it was recorded at."
        case .samples: model.current.zones.isEmpty ? "Open samples to play them." : "Plays the multisample on screen."
        case .styles: "Plays the \(model.track.title) track."
        }
    }
    private func cap(_ code: UInt16, _ text: String, on: Bool = false, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 1) { Text(code == MusicalTyping.tab ? "Tab" : KeyCap.name(code)).font(.system(size: 12, weight: .semibold)); Text(text).font(.system(size: 10)) }
                .frame(minWidth: 34, minHeight: 30).padding(.horizontal, 4)
                .foregroundStyle(on ? Color.white : .primary)
                .background(on ? Color.accentColor : Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var wheels: some View {
        HStack(spacing: 5) {
            Text("Pitch").font(.caption).foregroundStyle(.secondary)
            ForEach([-1, 1], id: \.self) { b in
                cap(MusicalTyping.bends[b < 0 ? 0 : 1], b < 0 ? "−" : "+", on: state.bend == b, b < 0 ? "Bend down while held" : "Bend up while held") {}
                    .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in typing.setBend(b) }.onEnded { _ in typing.setBend(0) })
            }
            Spacer(minLength: 16)
            Text("Modulation").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(zip(MusicalTyping.modulations, MusicalTyping.levels)), id: \.0) { c, v in
                cap(c, v == 0 ? "Off" : v == 127 ? "Max" : "\(v)", on: state.modulation == v, v == 0 ? "Modulation off" : "Modulation \(v)") { typing.setModulation(v) }
            }
        }.frame(width: Self.width)
    }
    /// All the piano's keys, with the ones in reach marked. A click goes there.
    private var overview: some View {
        let l = KeyLayout(width: Self.width), a = l.span(state.base).left, b = l.span(state.base + MusicalTyping.span).right
        return Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for k in KeyLayout.whites { ctx.stroke(Path(CGRect(x: l.span(k).left, y: 0, width: l.white, height: size.height)), with: .color(.gray.opacity(0.5)), lineWidth: 0.5) }
            for k in KeyLayout.first...KeyLayout.last where KeyLayout.isBlack(k) { let s = l.span(k); ctx.fill(Path(CGRect(x: s.left, y: 0, width: s.right - s.left, height: size.height * 0.6)), with: .color(.black)) }
            let r = CGRect(x: a, y: 1, width: max(4, b - a), height: size.height - 2)
            ctx.fill(Path(r), with: .color(.accentColor.opacity(0.3))); ctx.stroke(Path(r), with: .color(.accentColor), lineWidth: 2)
        }
        .frame(width: Self.width, height: 24)
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in if let k = l.key(x: v.location.x, depth: 1) { typing.center(on: k) } })
        .help("Click or drag to choose the octave")
        .accessibilityElement().accessibilityLabel("Octave").accessibilityValue(reach)
        .accessibilityAdjustableAction { typing.moveOctave($0 == .increment ? 1 : -1) }
    }
    private var reach: String { "\(noteName(state.base)) to \(noteName(min(127, state.base + MusicalTyping.span)))" }

    private var piano: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.whites, id: \.key) { key($0.key, $0.value, false) }
            ForEach(Self.blacks, id: \.key) { key($0.key, $0.value, true) }
        }
        .frame(width: Self.width, height: Self.tall, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            let n = Self.note(at: v.location).map { $0 + state.base }
            guard n != held else { return }
            held = n
            // Lower on the key is louder, as on the piano in Samples.
            if let n { typing.press(n, velocity: min(127, max(20, Int(v.location.y / (KeyLayout.isBlack(n) ? Self.short : Self.tall) * 127))), by: TypingKeyboard.mouse) } else { typing.lift(TypingKeyboard.mouse) }
        }.onEnded { _ in held = nil; typing.lift(TypingKeyboard.mouse) })
        .help("Click to play. Lower on the key is louder.")
        .accessibilityElement().accessibilityLabel("Piano keys, \(reach)")
    }
    @State private var held: Int?

    private func key(_ code: UInt16, _ n: Int, _ black: Bool) -> some View {
        let k = state.base + n, on = model.heldKeys.contains(k), shape = UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
        return shape.fill(on ? Color.accentColor : black ? Color(white: 0.12) : .white)
            .overlay { shape.strokeBorder(Color.gray, lineWidth: 0.5) }
            .overlay(alignment: .bottom) {
                VStack(spacing: 2) {
                    Text(KeyCap.name(code)).font(.system(size: 14, weight: .semibold))
                    if !black { Text(n % 12 == 0 ? noteName(k) : " ").font(.system(size: 10)) }
                }.foregroundStyle(on || black ? .white : .black).padding(.bottom, 6)
            }
            .frame(width: black ? Self.black : Self.white, height: black ? Self.short : Self.tall)
            .offset(x: Self.left(n))
    }

    private var settings: some View {
        HStack(spacing: 5) {
            cap(MusicalTyping.tab, "Sustain", on: state.sustain, "Sustain, like holding a pedal") { typing.toggleSustain() }
            Spacer(minLength: 12)
            Text("Octave").font(.caption).foregroundStyle(.secondary)
            cap(MusicalTyping.octaves[0], "−", "Octave down") { typing.moveOctave(-1) }
            Text(noteName(state.base)).monospacedDigit().frame(width: 30)
            cap(MusicalTyping.octaves[1], "+", "Octave up") { typing.moveOctave(1) }
            Spacer(minLength: 12)
            Text("Velocity").font(.caption).foregroundStyle(.secondary)
            cap(MusicalTyping.velocities[0], "−", "Softer") { typing.changeVelocity(-1) }
            Text("\(state.velocity)").monospacedDigit().frame(width: 30)
            cap(MusicalTyping.velocities[1], "+", "Louder") { typing.changeVelocity(1) }
        }.frame(width: Self.width)
    }
    @ViewBuilder private var menu: some View {
        Button("Octave Up") { typing.moveOctave(1) }
        Button("Octave Down") { typing.moveOctave(-1) }
        Button("Back to \(noteName(MusicalTyping.start))") { typing.center(on: MusicalTyping.start + MusicalTyping.span / 2) }
        Divider()
        Menu("Velocity") { ForEach([("Soft", 40), ("Medium", 70), ("Normal", 100), ("Loudest", 127)], id: \.1) { t, v in Button("\(t) (\(v))") { typing.setVelocity(v) } } }
        Toggle("Sustain", isOn: Binding(get: { state.sustain }, set: { if $0 != state.sustain { typing.toggleSustain() } }))
        Button("Modulation Off") { typing.setModulation(0) }.disabled(state.modulation == 0)
        Divider()
        Button("Close Musical Typing") { model.showsTyping = false }
    }
}
