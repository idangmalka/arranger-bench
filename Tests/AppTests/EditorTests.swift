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
        m.sampleFilter = "zither"; looped { m.selection.isEmpty }
        XCTAssertTrue(m.selection.isEmpty); XCTAssertTrue(m.targetIDs.isEmpty); XCTAssertEqual(m.scope, "no samples")
        m.process("Normalize", "x") { $0.normalize(); return nil }; m.detect(); wait()
        XCTAssertFalse(m.busy); XCTAssertEqual(m.banks[0], before); XCTAssertFalse(m.canUndo)
        m.sampleFilter = "g3"; looped { !m.selection.isEmpty }
        XCTAssertEqual(m.selectedZones.map(\.name), ["Soft Tine G3"]); XCTAssertEqual(m.scope, "1 selected")
        // Choosing nothing by hand means the rows on screen, not the hidden ones.
        m.selection = []
        XCTAssertEqual(m.targetIDs, [before.zones[1].id]); XCTAssertEqual(m.scope, "the 1 shown")
        // Leaving the multisample ends the filter.
        m.showMultisample(1); looped { m.sampleFilter.isEmpty }
        XCTAssertEqual(m.sampleFilter, ""); m.selection = []; XCTAssertEqual(m.scope, "all 12 samples")
    }
    func testFadeOutSaysWhyItDidNothing() {
        let m = filled(); var z = zone("Held", 0, 127, seconds: 1); z.loop = SampleLoop(start: 1000, end: 44_000)
        m.banks = [Multisample(name: "H", zones: [z])]; m.selection = [z.id]
        m.fadeOut(); looped { m.notice != nil }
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
        m.undo(); looped { !tree(w).contains { $0.role == "AXSlider" && $0.label == "Velocity" } }
        // Nothing is chosen now, so commands reach every note again.
        m.editPart("Move") { $0.tracks[1].notes[1].tick += 7 }; RunLoop.main.run(until: Date() + 0.3)
        _ = try quantize().perform(NSSelectorFromString("accessibilityPerformPress")); looped { m.cv?.tracks[1].notes[1].tick == 240 }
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
        var d = TrackData(), s = Style(name: "x"); d.bankMSB = 121; d.bankLSB = 64; d.program = 5
        func title(_ t: StyleTrack, _ m: KeyboardModel = .pa5x) -> String { s.soundLabel(t, d, on: m).title }
        XCTAssertEqual(title(.acc1), "User sound")
        s.soundNames = ["121.64.5": "Warm Oud", "121.24.33": "My Bass"]; XCTAssertEqual(title(.acc1), "Warm Oud")
        d.bankLSB = 24; d.program = 33; XCTAssertEqual(title(.bass), "My Bass", "the set's own name wins")
        s.soundNames = nil; XCTAssertEqual(title(.bass), "Dark E.Bass 2")
        XCTAssertTrue(s.soundLabel(.bass, d, on: .pa5x).about.hasPrefix("Bank 121.24, program 33."), "the number stays within reach")
        d.bankLSB = 3; d.bankMSB = 98; XCTAssertEqual(title(.acc1), "Korg 98.3.33")
        d.bankMSB = 120; d.bankLSB = 0; d.program = 40; XCTAssertEqual(title(.drum), "Brush kit")
        d.program = nil; XCTAssertEqual(title(.drum), "Not chosen")
    }


    /// A style as a Korg file gives it: strumming on Acc 1, drums on Acc 2 and settings no MIDI file can carry.
    private func korg() -> AppModel {
        let m = filled()
        m.editStyle("t") { s in
            for cv in 1...2 {
                var p = s.parts[PartID(.variation, 1)]!
                p.tracks[StyleTrack.acc1.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 24, velocity: 90), StyleNote(tick: 480, length: 100, key: 7, velocity: 11), StyleNote(tick: 960, length: 100, key: 60, velocity: 90)]
                p.tracks[StyleTrack.acc1.rawValue].isGuitar = true
                p.tracks[StyleTrack.acc2.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 36, velocity: 90)]
                p.tracks[StyleTrack.acc2.rawValue].isDrumPattern = true
                p.tracks[0].ntt = 3; p.tracks[0].lowKey = 28; p.tracks[0].highKey = 48
                p.tracks[0].bankMSB = 121; p.tracks[0].bankLSB = 64; p.tracks[0].program = 5
                s.parts[PartID(.variation, 1, cv)] = p
            }
        }
        return m
    }
    private func checklist(_ on: Bool) { UserDefaults.standard.setVolatileDomain(["showChecklist": on, "showMixer": true], forName: UserDefaults.argumentDomain) }
    private func frame(_ w: NSWindow, _ found: (Node) -> Bool) -> NSRect? {
        tree(w).first(where: found).flatMap { ($0.element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue }
    }

    func testAKorgStyleOpensWithOneLine() throws {
        let m = korg(), s = m.style
        m.strums = false; m.show(s, notes: []); m.showsDetails = false
        let n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.summary, "1 of 8 tracks is a guitar track, silent here. 1 of 8 tracks needs the set's own sounds. 3 things to set on the keyboard.")
        XCTAssertEqual(n.warning, true); XCTAssertEqual(n.action?.title, "Show Checklist")
        XCTAssertFalse(n.lines.contains { $0.contains("cv1") || $0.contains("Acc 1") }, "\(n.lines)")
        let w = host(MessageBar(notice: n).environmentObject(m), NSSize(width: 1000, height: 200)); defer { w.close() }
        XCTAssertTrue(said(w).contains(n.summary!), "the line is on screen without opening anything")
        m.strums = true; m.notice = nil; m.show(s, notes: [])
        XCTAssertEqual(m.notice?.summary?.hasPrefix("1 of 8 tracks is a guitar track, strummed only roughly here."), true)
        // The strum is heard on the chosen chord, and the style stays as it is.
        m.select(PartID(.variation, 1)); XCTAssertTrue(m.hasStrumming); XCTAssertNotEqual(m.heardStyle, m.style); XCTAssertEqual(m.style, s)
        m.strums = false; XCTAssertEqual(m.heardStyle, m.style); m.strums = true
        // A plain style has nothing to say.
        m.notice = nil; m.show(filled().style, notes: []); XCTAssertNil(m.notice?.summary)
    }
    private func said(_ w: NSWindow) -> [String] {
        tree(w).flatMap { n in [n.label] + (n.element.responds(to: NSSelectorFromString("accessibilityValue")) ? [n.element.value(forKey: "accessibilityValue") as? String ?? ""] : []) }
    }

    func testTheChecklistStandsBesideTheEditor() throws {
        checklist(true); defer { UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain) }
        for size in [NSSize(width: 1240, height: 748), NSSize(width: 1000, height: 628)] {
            let w = host(StylesView().environmentObject(korg()), size); defer { w.close() }
            let close = try XCTUnwrap(frame(w) { $0.label == "Close checklist" }), roll = try XCTUnwrap(frame(w) { $0.label.hasPrefix("Notes of") }), inside = w.frame
            XCTAssertLessThanOrEqual(roll.maxX, close.minX, "the panel covers no part of the piano roll")
            XCTAssertLessThanOrEqual(close.maxX, inside.maxX, "the panel fits the window")
            XCTAssertGreaterThan(roll.width, 300); XCTAssertGreaterThan(roll.height, 120)
            for f in tree(w).filter({ Self.controls.contains($0.role) && !["Scroller", "StepperArrow"].contains(where: String(describing: type(of: $0.element)).contains) }) where f.label.isEmpty { XCTFail("\(f.role) has no label") }
        }
    }
    func testAPlaceInTheChecklistOpensItsSection() throws {
        let m = korg(); m.select(PartID(.fill, 1)); m.track = .drum
        let w = host(ChecklistPanel(open: [.guitar]).environmentObject(m), NSSize(width: 280, height: 700)); defer { w.close() }
        let row = try XCTUnwrap(tree(w).first { $0.label == "Variation 1, Chord variations 1, 2: Acc 1" }, tree(w).map(\.label).joined(separator: "|"))
        _ = row.element.perform(NSSelectorFromString("accessibilityPerformPress")); looped { m.track == .acc1 }
        XCTAssertEqual(m.part, PartID(.variation, 1)); XCTAssertEqual(m.track, .acc1)
    }
    func testSectionsAreMarked() {
        let m = korg(), here = SectionMarks.marking(m.checks) { $0.element == .variation && $0.number == 1 }
        XCTAssertEqual(here.map(\.kind), [.guitar, .trackType, .ntt, .keyRange]); XCTAssertEqual(SectionMarks.symbols(here), ["guitars.fill", "slider.horizontal.3"])
        XCTAssertEqual(SectionMarks.marking(m.checks) { $0.element == .variation && $0.number == 2 }.count, 0)
        checklist(false); defer { UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain) }
        let w = host(StylesView().environmentObject(m), NSSize(width: 1240, height: 748)); defer { w.close() }
        XCTAssertEqual(said(w).filter { $0.hasPrefix("Strumming on Acc 1") }.count, 2, "both chord variations say it")
        let mark = host(SectionMarks(checks: here), NSSize(width: 80, height: 20)); defer { mark.close() }
        XCTAssertTrue(said(mark).contains { $0.hasPrefix("Strumming on Acc 1") })
    }
    /// The one volume field serves whichever track is selected. What is typed belongs to the track it was typed for.
    func testAVolumeBeingTypedStaysWithItsTrack() {
        let m = korg(); m.editPart("t") { for i in $0.tracks.indices { $0.tracks[i].volume = nil } }
        for id in m.style.parts.keys { m.editStyle("t") { for i in $0.parts[id]!.tracks.indices { $0.parts[id]!.tracks[i].volume = nil } } }
        m.track = .bass
        let w = host(MixerView().environmentObject(m), NSSize(width: 900, height: 260)); defer { w.close() }
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
        let f = fields(w.contentView!); XCTAssertEqual(f.count, 1)
        w.makeFirstResponder(f[0]); RunLoop.main.run(until: Date() + 0.3)
        (w.fieldEditor(false, for: f[0]) as? NSTextView)?.insertText("80", replacementRange: NSRange(location: 0, length: 0)); RunLoop.main.run(until: Date() + 0.3)
        XCTAssertNotNil(m.pendingEdit, "typing arrived")
        m.track = .acc1; RunLoop.main.run(until: Date() + 0.5)
        XCTAssertEqual(m.cv?.tracks[StyleTrack.bass.rawValue].volume, 80); XCTAssertNil(m.cv?.tracks[StyleTrack.acc1.rawValue].volume)
        m.undo(); XCTAssertNil(m.cv?.tracks[StyleTrack.bass.rawValue].volume)
    }
    func testTheMixerShowsWhatTheKeyboardNeeds() {
        let m = korg(), t = m.cv!.tracks; m.track = .bass
        XCTAssertEqual(MixerView.explained(t[0]).map(\.text), ["NTT Parallel/No Transpose", "keys E1 to C3"]); XCTAssertEqual(MixerView.type(t[StyleTrack.acc1.rawValue]), "Guitar")
        XCTAssertEqual(MixerView.type(t[StyleTrack.acc2.rawValue]), "Drum"); XCTAssertNil(MixerView.type(TrackData()))
        let w = host(MixerView().environmentObject(m), NSSize(width: 900, height: 260)); defer { w.close() }
        XCTAssertTrue(said(w).contains("Selected track, Bass: NTT Parallel/No Transpose, keys E1 to C3"))
        XCTAssertFalse(tree(w).contains { $0.role == "AXTextField" && $0.label.contains("Program") }, "raw numbers stay behind the sound")
        let p = host(SoundNumbers(track: .bass).environmentObject(m), NSSize(width: 260, height: 200)); defer { p.close() }
        XCTAssertEqual(tree(p).filter { $0.role == "AXTextField" }.map(\.label), ["Bass Bank", "Bass Bank LSB", "Bass Program"])
    }
    func testStrummingCommandsAreNamedAndNeverMoved() {
        let m = korg(); m.track = .acc1
        let w = host(PianoRoll().environmentObject(m), NSSize(width: 900, height: 400)); defer { w.close() }
        let all = said(w).joined(separator: "|")
        for name in ["Full Down, bar", "Chord on G", "Gm7b5, bar"] { XCTAssertTrue(all.contains(name), "\(name): \(all)") }
        let before = m.cv!.tracks[m.track.rawValue].notes
        m.transposeTrack(1); XCTAssertEqual(m.cv!.tracks[m.track.rawValue].notes, before)
        m.track = .bass; let bass = m.cv!.tracks[0].notes[0].key
        m.transposeTrack(1); XCTAssertEqual(m.cv!.tracks[0].notes[0].key, bass + 1)
    }

    /// The track is empty and unmarked in most sections of a real guitar style, and Apply to Every Section reaches the others from there.
    func testStrummingCommandsStayWhenEverySectionMoves() {
        let m = korg(), empty = PartID(.variation, 2); m.track = .acc1; m.select(empty)
        let t = m.track.rawValue; m.editStyle("t") { $0.parts[empty] = ChordVariation() }
        XCTAssertFalse(m.isGuitarTrack); XCTAssertTrue(m.holdsCommands(everywhere: true)); XCTAssertFalse(m.holdsCommands(everywhere: false))
        func keys() -> [[Int]] { (1...2).map { m.style.parts[PartID(.variation, 1, $0)]!.tracks[t].notes.map(\.key) } }
        let before = keys()
        m.shiftTrack(1, everywhere: true); XCTAssertEqual(keys(), before)
        // Ordinary notes in the other sections still move.
        m.editTrack("t", everywhere: false) { $0 = [StyleNote(tick: 0, length: 100, key: 60, velocity: 90)] }
        m.shiftTrack(12, everywhere: true); XCTAssertEqual(keys(), before); XCTAssertEqual(m.cv!.tracks[t].notes.map(\.key), [72])
        m.track = .bass; m.select(PartID(.variation, 1)); let bass = m.style.parts[PartID(.variation, 1, 2)]!.tracks[0].notes[0].key
        m.shiftTrack(1, everywhere: true); XCTAssertEqual(m.style.parts[PartID(.variation, 1, 2)]!.tracks[0].notes[0].key, bass + 1)
    }
    func testExportingAGuitarPartWarns() throws {
        let m = korg(), out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mid"); defer { try? FileManager.default.removeItem(at: out) }
        m.pickPartURL = { out }; m.workspace = .styles; m.select(PartID(.variation, 1)); m.notice = nil
        m.editPart("t") { cv in let end = cv.length(480); for t in cv.tracks.indices { cv.tracks[t].notes.removeAll { $0.tick >= end } } }
        m.exportPart()
        let n = try XCTUnwrap(m.notice)
        XCTAssertTrue(n.isWarning); XCTAssertTrue(n.areSteps, "\(n.lines)"); XCTAssertTrue(n.lines.contains { $0.contains("Acc 1 to Guitar, Acc 2 to Drum") })
        let w = host(MessageBar(notice: n).environmentObject(m), NSSize(width: 1000, height: 200)); defer { w.close() }
        XCTAssertTrue(said(w).contains { $0.hasPrefix("Acc 1: Set the Track Type to Guitar") }, "the warning is on screen without opening anything")
    }
    func testTheChecklistSaysWhichExportHasTheTextFile() {
        let w = host(ChecklistPanel(open: []).environmentObject(korg()), NSSize(width: 280, height: 700)); defer { w.close() }
        XCTAssertTrue(said(w).contains("Saved as a text file when you export the whole style.")); XCTAssertFalse(said(w).contains { $0.contains("every export") })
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
        for dark in [false, true] { try shot("checklist-open-\(dark ? "dark" : "light")", ChecklistPanel(open: [.guitar, .ntt, .trackType]).environmentObject(korg()), NSSize(width: 280, height: 700), dark: dark) }
        for (tag, width, dark) in [("light", 1240.0, false), ("dark", 1240, true), ("small", 1000, false)] {
            let m = korg(), u = FileManager.default.temporaryDirectory.appendingPathComponent("Modern Pop V1cv1.mid"); defer { try? FileManager.default.removeItem(at: u) }
            m.workspace = .styles; m.pickPartURL = { u }; m.notice = nil; m.exportPart(); m.showsDetails = true
            try shot("exported-part-\(tag)", VStack(spacing: 0) { MessageBar(notice: try! XCTUnwrap(m.notice)); MessageDetails(notice: try! XCTUnwrap(m.notice)) }.environmentObject(m), NSSize(width: width, height: 260), dark: dark)
        }
        try shot("sound-numbers", SoundNumbers(track: .bass).environmentObject(korg()), NSSize(width: 280, height: 200))
        let one = filled(); one.banks.removeLast()
        try shot("samples-one", SamplesView().environmentObject(one))
        try shot("samples-empty", SamplesView().environmentObject(AppModel()))
        let hot = filled(); hot.banks[0].zones[1].gain(db: 6); hot.selection = Set(hot.banks[0].zones.map(\.id))
        try shot("samples-many", SamplesView().environmentObject(hot))
        try shot("table-filter", SampleTable(finding: .constant(true)).environmentObject(filled()), NSSize(width: 1000, height: 260))
    }
}
