import AppKit
@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest

/// Says it is in front, so that it takes clicks although it is never shown.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// The Samples and Styles screens, drawn in a window that is never shown. Makes no sound.
@MainActor final class EditorTests: XCTestCase {
    private func zone(_ name: String, _ low: Int, _ high: Int, root: Int? = nil, hz: Double = 220, seconds: Double = 0.5, loop: Bool = false) -> Zone {
        let n = Int(44_100 * seconds)
        var z = Zone(name: name, sampleRate: 44_100, channels: [(0..<n).map { Float(sin(Double($0) * hz * 2 * .pi / 44_100) * 0.8 * exp(-2 * Double($0) / Double(n))) }])
        z.low = low; z.high = high; z.root = root ?? (low + high) / 2; z.rootFromFile = true
        if loop { z.loop = SampleLoop(start: n / 2, end: n / 2 + 4410) }
        return z
    }
    private func filled() -> AppModel {
        let m = AppModel()
        var a = zone("Soft Tine C3", 0, 53, root: 48, loop: true), b = zone("Soft Tine G3", 54, 66, root: 60, hz: 392), c = zone("Soft Tine E4", 67, 127, root: 71, hz: 330)
        a.detected = PitchEstimate(frequency: 130.8, confidence: 0.99); b.detected = PitchEstimate(frequency: 196.5, confidence: 0.99); c.detected = PitchEstimate(frequency: 494, confidence: 0.8)
        let kit = (0..<12).map { zone("Hit \($0)", 36 + $0, 36 + $0, seconds: 0.1) }
        m.banks = [Multisample(name: "Soft Tines", zones: [a, b, c]), Multisample(name: "Hand Drums", zones: kit)]
        m.selection = [b.id]
        var s = Style.template(name: "Slow Shuffle")
        for v in 1...2 {
            let p = PartID(.variation, v)
            s.parts[p]!.tracks[1].notes = (0..<16).map { StyleNote(tick: $0 * 240, length: 110, key: [36, 42, 38, 42][$0 % 4], velocity: 40 + $0 * 5) }
            s.parts[p]!.tracks[0].notes = (0..<8).map { StyleNote(tick: $0 * 480, length: 400, key: 36 + $0 % 5, velocity: 90) }
        }
        s.parts[PartID(.variation, 1)]!.tracks[0].notes.append(StyleNote(tick: 90_000, length: 10, key: 40, velocity: 90))
        s.tempoUnknown = true
        m.style = s
        return m
    }
    /// Lays the view out in a window off the screen. The window has to be ordered in, or tables stay empty.
    private func host(_ v: some View, _ size: NSSize, dark: Bool = false) -> NSWindow {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // Without this SwiftUI does not build what VoiceOver reads.
        app.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let w = KeyWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = NSHostingView(rootView: v.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date() + 0.8)
        return w
    }
    private struct Node { var role: String, label: String, element: NSObject }
    private func tree(_ w: NSWindow) -> [Node] {
        var out: [Node] = []
        func walk(_ e: Any, _ depth: Int) {
            guard depth < 60, let o = e as? NSObject else { return }
            func get(_ s: String) -> Any? { o.responds(to: Selector((s))) ? o.perform(Selector((s)))?.takeUnretainedValue() : nil }
            let texts = ["accessibilityLabel", "accessibilityTitle"].compactMap { get($0) as? String ?? (get($0) as? NSAttributedString)?.string }.filter { !$0.isEmpty }
            out.append(Node(role: get("accessibilityRole") as? String ?? "", label: texts.first ?? "", element: o))
            for c in get("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
        }
        walk(w.contentView!, 0)
        return out
    }
    private static let controls: Set<String> = ["AXButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXSlider", "AXTextField", "AXIncrementor", "AXRadioButton", "AXDisclosureTriangle"]

    func testEveryControlHasALabel() {
        let m = filled()
        for (name, view, least) in [("Samples", AnyView(SamplesView().environmentObject(m)), 28), ("Styles", AnyView(StylesView().environmentObject(m)), 60),
                                    ("Remap", AnyView(DrumRemapSheet(track: .drum).environmentObject(m)), 12)] {
            let w = host(view, NSSize(width: 1240, height: 760)); defer { w.close() }
            // The parts of a scroll bar, a stepper and a table's header belong to macOS.
            let found = tree(w).filter { Self.controls.contains($0.role) && !["Scroller", "StepperArrow", "TableHeader"].contains(where: String(describing: type(of: $0.element)).contains) }
            let named = found.filter { !$0.label.isEmpty }
            if ProcessInfo.processInfo.environment["BENCH_SHOTS"] != nil { for f in found { print(name, f.role, "“\(f.label)”", type(of: f.element)) } }
            print("\(name): \(found.count) controls, \(found.count - named.count) without a label")
            XCTAssertGreaterThanOrEqual(found.count, least, "the tree was not built")
            for f in found where f.label.isEmpty { XCTFail("\(name): \(f.role) \(type(of: f.element)) has no label") }
        }
    }

    func testTheKeyboardOffersOneButtonPerSample() {
        let m = filled(), w = host(KeyboardStrip().environmentObject(m), NSSize(width: 1000, height: 100)); defer { w.close() }
        let names = tree(w).filter { $0.role == "AXButton" }.map(\.label)
        XCTAssertEqual(names, ["Soft Tine C3, C-1 to F3, root C3", "Soft Tine G3, F#3 to F#4, root C4", "Soft Tine E4, G4 to G9, root B4"])
        var z = zone("Hard", 60, 60); z.velLow = 100
        XCTAssertEqual(KeyboardStrip.label(z), "Hard, C4, root C4, velocity 100 to 127")
    }

    func testKeysNeverOverlapAndAreFoundWhereTheyAreDrawn() {
        let l = KeyLayout(width: 1040)
        for k in KeyLayout.first...KeyLayout.last {
            let s = l.span(k)
            XCTAssertGreaterThan(s.right, s.left)
            if k > KeyLayout.first { XCTAssertGreaterThanOrEqual(s.left, l.span(k - 1).right - 0.001, "key \(k)") }
            XCTAssertEqual(l.key(x: (s.left + s.right) / 2, depth: 0.3), k)
            if !KeyLayout.isBlack(k) { XCTAssertEqual(l.key(x: (s.left + s.right) / 2, depth: 0.9), k) }
        }
        XCTAssertNil(l.key(x: -1, depth: 0.5)); XCTAssertNil(l.key(x: 1040, depth: 0.5)); XCTAssertNil(l.key(x: 10, depth: 1.1))
    }

    func testSpaceAndEscape() {
        func act(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], typing: Bool = false, playing: Bool = false) -> SampleKeys.Act? {
            SampleKeys.act(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!, typing: typing, playing: playing)
        }
        XCTAssertEqual(act(49), .playOrStop); XCTAssertNil(act(49, typing: true)); XCTAssertNil(act(49, .command))
        XCTAssertEqual(act(53, playing: true), .stop); XCTAssertNil(act(53)); XCTAssertNil(act(0, playing: true))
    }

    func testSpaceReachesTheChosenSample() {
        let m = filled(), w = host(SamplesView().environmentObject(m), NSSize(width: 1000, height: 648))
        var asked = 0
        /// Playing first applies what is being typed, which can be seen from here.
        func press(_ again: Bool = false) {
            m.pendingEdit = { asked += 1; return true }
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: again, keyCode: 49)!)
        }
        w.makeFirstResponder(nil)
        press(); XCTAssertEqual(asked, 1)
        press(true); XCTAssertEqual(asked, 1, "holding the key down does not start it again")
        m.progress = .init(text: "x"); press(); XCTAssertEqual(asked, 1); m.progress = nil
        w.contentView = NSView(); RunLoop.main.run(until: Date() + 0.3)
        m.pendingEdit = nil; asked = 0
        press(); XCTAssertEqual(asked, 0, "the key is free again once the screen is gone")
        w.close()
    }

    func testSpaceBelongsToAFocusedControl() throws {
        let table = NSTableView(), button = NSButton(title: "B", target: nil, action: nil)
        XCTAssertTrue(SampleKeys.isControl(button, navigating: true)); XCTAssertFalse(SampleKeys.isControl(button, navigating: false), "Tab cannot have led there")
        XCTAssertFalse(SampleKeys.isControl(table, navigating: true)); XCTAssertFalse(SampleKeys.isControl(nil, navigating: true)); XCTAssertFalse(SampleKeys.isControl(NSWindow(), navigating: true))

        // The same with the real monitor and keyboard navigation on.
        let m = filled(), w = host(SamplesView().environmentObject(m), NSSize(width: 1000, height: 648)); defer { w.close() }
        let on: @convention(block) (AnyObject) -> Bool = { _ in true }, method = try XCTUnwrap(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isFullKeyboardAccessEnabled)))
        let old = method_setImplementation(method, imp_implementationWithBlock(on)); defer { method_setImplementation(method, old) }
        w.contentView!.addSubview(button)
        var asked = 0
        func press(_ r: NSResponder?) {
            XCTAssertTrue(w.makeFirstResponder(r))
            m.pendingEdit = { asked += 1; return true }
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
        }
        press(button); XCTAssertEqual(asked, 0, "the button keeps its key")
        press(nil); XCTAssertEqual(asked, 1)
        m.pendingEdit = nil
    }

    // MARK: Keyboard bars

    func testNestedSamplesCanBeChosenAndHeard() {
        var wide = zone("Wide", 36, 96, root: 60), narrow = zone("Narrow", 58, 62, root: 60), hard = zone("Hard", 58, 62, root: 60), hidden = zone("Hidden", 58, 62, root: 60)
        for z in [\Zone.velHigh] { wide[keyPath: z] = 90; narrow[keyPath: z] = 90; hidden[keyPath: z] = 90 }
        hard.velLow = 91; hidden.high = 63
        let zones = [wide, narrow, hard], ms = Multisample(name: "N", zones: zones + [hidden])
        // Each click on the same place goes one further, and every sample gets its turn.
        var chosen = Set<UUID>(), seen: [String] = []
        for _ in 0..<4 { chosen = [KeyboardStrip.pick(at: 60, zones, chosen: chosen)!]; seen.append(zones.first { chosen.contains($0.id) }!.name) }
        XCTAssertEqual(seen, ["Narrow", "Hard", "Wide", "Narrow"])
        XCTAssertEqual(KeyboardStrip.pick(at: 40, zones, chosen: [wide.id]), wide.id); XCTAssertNil(KeyboardStrip.pick(at: 30, zones, chosen: []))
        let own = KeyboardStrip.ownKeys(ms)
        XCTAssertEqual(own, [wide.id: 57, narrow.id: 60, hard.id: 60, hidden.id: 63])
        for (id, k) in own { let layer = ms.layers().first { l in l.indices.contains { ms.zones[$0].id == id } }!; XCTAssertEqual(ms.keyOwners(layer.indices)[k].map { ms.zones[$0].id }, id) }
        // A sample that never plays says so and cannot be pressed.
        let m = filled(); hidden.high = 62; hidden.low = 57; narrow.low = 57; narrow.high = 60; hard.velLow = 1; hard.velHigh = 90; hard.low = 61
        m.banks = [Multisample(name: "N", zones: [narrow, hard, hidden])]
        let w = host(KeyboardStrip().environmentObject(m), NSSize(width: 1000, height: 100)); defer { w.close() }
        let b = tree(w).filter { $0.role == "AXButton" }
        XCTAssertEqual(b.map { $0.label.contains("never plays") }, [false, false, true])
        XCTAssertEqual(b.map { ($0.element as AnyObject).isAccessibilityEnabled?() ?? true }, [true, true, false])
    }

    // MARK: Waveform

    func testNoClickIsLeftOutOfTheWaveform() {
        var state: UInt64 = 3
        func random(_ n: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int(state >> 33) % n }
        let n = 1_000_000, width = 900
        var x = [Float](repeating: 0, count: n), at = Set<Int>()
        while at.count < 1000 { at.insert(random(n)) }
        for (i, f) in at.enumerated() { x[f] = (i % 2 == 0 ? 1 : -1) * Float(0.3 + Double(random(700)) / 1000) }
        let peaks = WaveformPeaks(x)
        for (start, span) in [(0.0, Double(n)), (123_456.7, 300_000.3), (500_000, 5000)] {
            let per = span / Double(width), columns = WaveShape.columns(x, peaks, start: start, per: per, width: width)
            let here = at.filter { Double($0) >= start && Double($0) < Double(Int(start + span)) }
            let drawn = here.filter { f in columns.indices.contains { i in f >= Int(start + Double(i) * per) && f < Int(start + Double(i + 1) * per) && columns[i].low <= x[f] && x[f] <= columns[i].high } }
            print("clicks drawn: \(drawn.count) of \(here.count)")
            XCTAssertEqual(drawn.count, here.count)
        }
    }
    func testPeaksFollowEveryChangeOfTheAudio() {
        let cache = PeakCache()
        var z = zone("a", 0, 1)
        XCTAssertEqual(cache(z.channels)[0].range(0..<z.frames, of: z.channels[0]).high, z.channels[0].max())
        for _ in 0..<20 { z.gain(db: -1); XCTAssertEqual(cache(z.channels)[0].range(0..<z.frames, of: z.channels[0]).high, z.channels[0].max()) }
    }

    // MARK: Table, list and lane

    func testFilterAndSort() {
        let z = filled().banks[0].zones + [zone("Été 10", 1, 2), zone("Été 9", 1, 2)]
        func names(_ f: String, _ o: [KeyPathComparator<Zone>] = []) -> [String] { SampleTable.rows(z, find: f, order: o).map(\.name) }
        XCTAssertEqual(names("ete"), ["Été 10", "Été 9"])
        XCTAssertEqual(names("ete", [KeyPathComparator(\.name, comparator: .localizedStandard)]), ["Été 9", "Été 10"])
        XCTAssertEqual(names("TINE g3"), ["Soft Tine G3"]); XCTAssertEqual(names("zither"), []); XCTAssertEqual(names(" ").count, 5)
        XCTAssertEqual(names("tine", [KeyPathComparator(\.root, order: .reverse)]), ["Soft Tine E4", "Soft Tine G3", "Soft Tine C3"])
    }
    func testCommandsNeverReachSamplesTheFilterHides() {
        let m = filled(), before = m.banks[0], w = host(SamplesView().environmentObject(m), NSSize(width: 1000, height: 648)); defer { w.close() }
        func wait() { RunLoop.main.run(until: Date() + 0.3) }
        m.sampleFilter = "zither"; wait()
        XCTAssertTrue(m.selection.isEmpty); XCTAssertTrue(m.targetIDs.isEmpty); XCTAssertEqual(m.scope, "no samples")
        m.process("Normalize", "x") { $0.normalize(); return nil }; m.detect(); wait()
        XCTAssertFalse(m.busy); XCTAssertEqual(m.banks[0], before); XCTAssertFalse(m.canUndo)
        m.sampleFilter = "g3"; wait()
        XCTAssertEqual(m.selectedZones.map(\.name), ["Soft Tine G3"]); XCTAssertEqual(m.scope, "1 selected")
        // Choosing nothing by hand means the rows on screen, not the hidden ones.
        m.selection = []
        XCTAssertEqual(m.targetIDs, [before.zones[1].id]); XCTAssertEqual(m.scope, "the 1 shown")
        // Leaving the multisample ends the filter.
        m.showMultisample(1); wait()
        XCTAssertEqual(m.sampleFilter, ""); m.selection = []; XCTAssertEqual(m.scope, "all 12 samples")
    }
    func testFadeOutSaysWhyItDidNothing() {
        let m = filled(); var z = zone("Held", 0, 127, seconds: 1); z.loop = SampleLoop(start: 1000, end: 44_000)
        m.banks = [Multisample(name: "H", zones: [z])]; m.selection = [z.id]
        m.fadeOut(); RunLoop.main.run(until: Date() + 0.5)
        XCTAssertEqual(m.banks[0].zones[0].channels, z.channels); XCTAssertEqual(m.notice?.lines.count, 1); XCTAssertTrue(m.notice?.lines[0].contains("Held") == true)
    }
    func testDraggedSampleIsARealWavFile() throws {
        var z = zone("Tine/1", 40, 50, root: 45, loop: true); z.channels.append(z.channels[0].map { -$0 })
        let p = WavDrag.provider(z), got = expectation(description: "file")
        XCTAssertEqual(p.registeredTypeIdentifiers, [UTType.wav.identifier])
        var back: Result<Zone, Error>?
        p.loadFileRepresentation(forTypeIdentifier: UTType.wav.identifier) { u, e in
            back = Result { if let e { throw e }; return try AudioFiles.read(XCTUnwrap(u)) }
            got.fulfill()
        }
        wait(for: [got], timeout: 10)
        let r = try XCTUnwrap(back).get()
        XCTAssertEqual(r.frames, z.frames); XCTAssertEqual(r.loop, z.loop); XCTAssertEqual(r.root, 45); XCTAssertTrue(r.isStereo)
        XCTAssertFalse(r.name.contains("/"))
    }
    func testReorderingMultisamplesKeepsTheChosenOne() {
        let m = filled()
        m.moveMultisamples([0], to: 2)
        XCTAssertEqual(m.banks.map(\.name), ["Hand Drums", "Soft Tines"]); XCTAssertEqual(m.bank, 1); XCTAssertEqual(m.selectedZones.map(\.name), ["Soft Tine G3"])
        m.undo()
        XCTAssertEqual(m.banks.map(\.name), ["Soft Tines", "Hand Drums"]); XCTAssertEqual(m.bank, 0); XCTAssertEqual(m.selectedZones.map(\.name), ["Soft Tine G3"])
        m.moveMultisamples([0], to: 1); XCTAssertFalse(m.canUndo, "nothing moved")
        m.showMultisample(1); XCTAssertEqual(m.selectedZones.map(\.name), ["Hit 0"])
    }
    func testAStrokeAcrossTheLaneSkipsNoNote() {
        let notes = (0..<10).map { StyleNote(tick: $0 * 100, length: 50, key: 40, velocity: 64) }
        let p = StyleNote.painted(notes, from: (0, 10), to: (900, 100), reach: 5, only: [], within: 850)
        XCTAssertEqual(p.map(\.velocity), [10, 20, 30, 40, 50, 60, 70, 80, 90, 64], "the last one is past the end")
        let one = StyleNote.painted(notes, from: (900, 100), to: (0, 10), reach: 5, only: [notes[3].id], within: 850)
        XCTAssertEqual(one.map(\.velocity), [64, 64, 64, 40, 64, 64, 64, 64, 64, 64])
        XCTAssertEqual(StyleNote.painted(notes, from: (203, 127), to: (203, 127), reach: 5, only: [], within: 850).map(\.velocity), [64, 64, 127, 64, 64, 64, 64, 64, 64, 64])
    }
    func testUndoneNotesDoNotStayChosen() throws {
        let m = filled(); m.track = .drum
        let n = StyleNote(tick: 130, length: 60, key: 50, velocity: 100)
        m.editPart("Add Note") { $0.tracks[1].notes.append(n) }
        let w = host(PianoRoll(selected: [n.id]).environmentObject(m), NSSize(width: 1000, height: 400)); defer { w.close() }
        /// The slider for the velocity of the chosen notes is there only while some are chosen.
        func quantize() throws -> NSObject { try XCTUnwrap(tree(w).first { $0.role == "AXButton" && $0.label == "Quantize" }).element }
        XCTAssertTrue(tree(w).contains { $0.role == "AXSlider" && $0.label == "Velocity" })
        m.undo(); RunLoop.main.run(until: Date() + 0.3)
        XCTAssertFalse(tree(w).contains { $0.role == "AXSlider" && $0.label == "Velocity" })
        // Nothing is chosen now, so commands reach every note again.
        m.editPart("Move") { $0.tracks[1].notes[1].tick += 7 }; RunLoop.main.run(until: Date() + 0.3)
        _ = try quantize().perform(NSSelectorFromString("accessibilityPerformPress")); RunLoop.main.run(until: Date() + 0.3)
        XCTAssertEqual(m.cv?.tracks[1].notes[1].tick, 240)
    }
    func testRemapWarnsWhenDrumsMeet() {
        XCTAssertEqual(DrumRemapSheet.names([38, 20]), "Snare 1 (D2), G#0")
        for (map, warnings) in [([:], 0), ([36: 38, 38: 36], 0), ([36: 38], 2)] as [([Int: Int], Int)] {
            let w = host(DrumRemapSheet(track: .drum, map: map).environmentObject(filled()), NSSize(width: 540, height: 340)); defer { w.close() }
            let said = tree(w).map { n in n.element.responds(to: NSSelectorFromString("accessibilityValue")) ? n.element.value(forKey: "accessibilityValue") as? String ?? n.label : n.label }.filter { $0.contains("Also used by") }
            XCTAssertEqual(Set(said).count, warnings, "\(map)")
        }
    }
    func testMixerNamesKorgSounds() {
        var d = TrackData(); d.bankMSB = 121; d.bankLSB = 64; d.program = 5
        XCTAssertEqual(MixerView.title(.acc1, d) { $0 == .init(msb: 121, lsb: 64, program: 5) ? "Warm Oud" : nil }, "Warm Oud")
        XCTAssertEqual(MixerView.title(.acc1, d) { _ in nil }, "User sound")
        d.bankLSB = 3; d.bankMSB = 100; XCTAssertEqual(MixerView.title(.acc1, d) { _ in nil }, "Korg 100.3.5")
        d.bankMSB = 120; d.bankLSB = 0; d.program = 40; XCTAssertEqual(MixerView.title(.drum, d) { _ in nil }, "Brush kit")
        d.program = nil; XCTAssertEqual(MixerView.title(.drum, d) { _ in nil }, "Not set")
    }

    /// `BENCH_SHOTS=<folder>` draws the screens to look at.
    func testDrawScreens() throws {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_SHOTS"] else { throw XCTSkip("needs BENCH_SHOTS") }
        func shot(_ name: String, _ v: some View, _ size: NSSize = NSSize(width: 1240, height: 748), dark: Bool = false, then: () -> Void = {}) throws {
            let w = host(v, size, dark: dark); defer { w.close() }
            then(); RunLoop.main.run(until: Date() + 0.4)
            let c = w.contentView!, rep = try XCTUnwrap(c.bitmapImageRepForCachingDisplay(in: c.bounds))
            c.cacheDisplay(in: c.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        let small = NSSize(width: 1000, height: 628), keep = UserDefaults.standard.object(forKey: "showMixer")
        defer { UserDefaults.standard.set(keep, forKey: "showMixer") }
        for (tag, size, dark) in [("light", NSSize(width: 1240, height: 748), false), ("dark", NSSize(width: 1240, height: 748), true), ("small", small, false)] {
            UserDefaults.standard.set(true, forKey: "showMixer")
            try shot("samples-\(tag)", SamplesView().environmentObject(filled()), size, dark: dark)
            let m = filled(); m.bank = 1; m.selection = Set(m.banks[1].zones.prefix(4).map(\.id))
            try shot("samples-kit-\(tag)", SamplesView().environmentObject(m), size, dark: dark)
            try shot("styles-\(tag)", StylesView().environmentObject(filled()), size, dark: dark)
            UserDefaults.standard.set(false, forKey: "showMixer")
            try shot("styles-collapsed-\(tag)", StylesView().environmentObject(filled()), size, dark: dark)
            try shot("remap-merge-\(tag)", DrumRemapSheet(track: .drum, map: [36: 38]).environmentObject(filled()), NSSize(width: 540, height: 340), dark: dark)
            try shot("remap-\(tag)", DrumRemapSheet(track: .drum).environmentObject(filled()), NSSize(width: 540, height: 340), dark: dark)
        }
        let roll = filled()
        try shot("roll-chosen", PianoRoll(selected: Set(roll.cv!.tracks[1].notes[2..<6].map(\.id))).environmentObject(roll), NSSize(width: 900, height: 400))
        roll.track = .bass; roll.muted = [0]; roll.solo = 1
        try shot("mixer-on", MixerView().environmentObject(roll), NSSize(width: 900, height: 240))
        let one = filled(); one.banks.removeLast()
        try shot("samples-one", SamplesView().environmentObject(one))
        try shot("samples-empty", SamplesView().environmentObject(AppModel()))
        let hot = filled(); hot.banks[0].zones[1].gain(db: 6); hot.selection = Set(hot.banks[0].zones.map(\.id))
        try shot("samples-many", SamplesView().environmentObject(hot))
        try shot("table-filter", SampleTable(finding: .constant(true)).environmentObject(filled()), NSSize(width: 1000, height: 260))
    }
}
