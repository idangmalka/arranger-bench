@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import XCTest

/// The export and test kit sheets: what is in sight, how high they are, and what waits behind a click.
@MainActor final class SheetTests: XCTestCase {
    private func host(_ v: some View) -> NSHostingView<AnyView> {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let w = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: AnyView(v)); w.contentView = h
        w.orderFrontRegardless(); addTeardownBlock { @MainActor in w.close() }
        settle(h)
        return h
    }
    private func settle(_ h: NSView) { for _ in 0..<4 { RunLoop.main.run(until: Date() + 0.25); h.window?.setContentSize(h.fittingSize) } }
    private func said(_ h: NSView) -> String {
        var out: [String] = []
        func walk(_ e: Any, _ depth: Int) {
            guard depth < 60, let o = e as? NSObject else { return }
            func get(_ s: String) -> Any? { o.responds(to: Selector((s))) ? o.perform(Selector((s)))?.takeUnretainedValue() : nil }
            out += ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { get($0) as? String ?? (get($0) as? NSAttributedString)?.string }
            for c in get("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
        }
        walk(h, 0)
        return out.joined(separator: "|")
    }
    /// A style with something to say of every kind.
    private func full(_ notes: [String] = []) -> AppModel {
        let m = AppModel(); m.choose(.pa5x)
        m.editStyle("t") { s in
            var p = s.parts[PartID(.variation, 1)]!
            for t in [StyleTrack.bass, .acc1, .acc2] { p.tracks[t.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90)]; p.tracks[t.rawValue].ntt = 0; p.tracks[t.rawValue].source = SourceChord(root: 0, type: "Maj") }
            p.tracks[StyleTrack.acc1.rawValue].isGuitar = true; p.tracks[StyleTrack.acc1.rawValue].unknownSettings = true
            p.tracks[StyleTrack.acc2.rawValue].bankMSB = 121; p.tracks[StyleTrack.acc2.rawValue].bankLSB = 64; p.tracks[StyleTrack.acc2.rawValue].program = 5
            p.tracks[0].notes.append(StyleNote(tick: 41 * 4 * 480, length: 100, key: 48, velocity: 90))
            p.changesTempo = true; p.bars = 40
            s.parts[PartID(.variation, 1)] = p
            s.fileNotes = ["Left out, because Korg styles have no such section: Fill In BA."] + notes
        }
        return m
    }

    func testNoWarningAboutALossWaitsForAClick() {
        let m = full(["Ignored other markers: fn:x.", "The style has no channel table (CASM), so the standard Yamaha channel order was used.", "A note in words nobody has written yet."]), h = host(ExportSheet(kind: .style).environmentObject(m)), all = said(h)
        for want in m.style.exportNotes(for: .pa5x) + ["Left out, because Korg styles have no such section: Fill In BA.", "A note in words nobody has written yet.", "Ignored other markers: fn:x.", ExportSheet.caveat(.style, .pa5x)] { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        for want in ["The changes are left out.", "Sounds from the original set: Acc 2.", "Unknown track settings.", "Set by hand, because the import leaves them out: tempo, track volumes, Key/Chord, NTT"] { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        XCTAssertFalse(all.contains("channel table"), "nothing was lost, so it is folded away"); XCTAssertTrue(all.contains("Good to know (1)"))
        XCTAssertFalse(all.contains("No problems found")); XCTAssertTrue(all.contains("\(m.style.importSteps(for: .pa5x).count) Steps on the Keyboard"))
        // The caution comes before the rest.
        XCTAssertLessThan(all.range(of: "Not yet tried on a real Pa5X")!.lowerBound, all.range(of: "Longer than the 32 bars")!.lowerBound)
    }
    func testMusicBeforeTheFirstSectionIsNeverCalledFine() throws {
        func marker(_ t: Int, _ s: String) -> MIDIEvent { MIDIEvent(t, .meta(type: 6, data: Array(s.utf8))) }
        func hit(_ t: Int) -> [MIDIEvent] { [MIDIEvent(t, .channel(status: 0x99, d1: 36, d2: 90)), MIDIEvent(t + 60, .channel(status: 0x89, d1: 36, d2: 0))] }
        for (opening, before, note) in [([marker(0, "Opening")], 16, "16 notes before the first section marker were left out."), ([], 1, "1 note before the first section marker was left out."), ([marker(0, "Opening")], 0, nil)] {
            var f = MIDIFile(); f.endTick = 9600
            f.events = opening + (0..<before).flatMap { hit($0 * 480) } + [marker(7680, "v1cv1")] + hit(7680)
            let r = try Style.read(f.data(), name: "f"), m = AppModel(); m.choose(.pa5x)
            XCTAssertEqual(r.style.parts.values.flatMap(\.tracks).reduce(0) { $0 + $1.notes.count }, 1)
            XCTAssertEqual(r.notes.first { $0.contains("before the first section") }, note.map { $0 + " To keep \(before == 1 ? "it, give it a section marker of its own" : "them, give them a section marker of their own"), such as i1cv1 for Intro 1." })
            m.editStyle("t") { $0 = r.style; $0.fileNotes = r.notes }
            let all = said(host(ExportSheet(kind: .style).environmentObject(m)))
            for n in r.notes { XCTAssertTrue(all.contains(n), "\(n): \(all)") }
            if note != nil { XCTAssertFalse(all.contains("No problems found"), all) }
        }
    }
    func testVelocityLayersThatSoundTogetherAreAWarning() async throws {
        func zone(_ v: ClosedRange<Int>) -> Zone { var z = Zone(name: "P\(v.lowerBound)", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }]); z.root = 60; z.low = 0; z.high = 127; z.velLow = v.lowerBound; z.velHigh = v.upperBound; return z }
        let both = Multisample(name: "Piano", zones: [zone(1...80), zone(60...127)]), want = try XCTUnwrap(both.velocityFaults().doubled)
        for f in [SampleFormat.korg, .soundFont, .sound] {
            let p = try SamplePlan.make([both], f, .pa5x, name: "Piano")
            XCTAssertTrue(p.notes.contains(want), "\(f)"); XCTAssertFalse(p.info.contains(want)); XCTAssertTrue(p.sheet("Piano", .pa5x).components(separatedBy: "IMPORT")[0].contains(want))
        }
        let m = AppModel(); m.choose(.pa5x); m.editSamples("t") { $0 = both }
        let h = host(ExportSheet(kind: .samples).environmentObject(m))
        for _ in 0..<50 where said(h).contains("Preparing") { try await Task.sleep(for: .milliseconds(100)) }
        settle(h); let all = said(h)
        XCTAssertTrue(all.contains("plays more than one velocity layer at once"), all); XCTAssertFalse(all.contains("No problems found"), all)
    }
    func testAnotherKeyboardOrFormatShowsItsWarningsFirst() async throws {
        let m = full(), h = host(ExportSheet(kind: .style, showsSteps: true).environmentObject(m).environment(\.sheetRoom, 1200))
        XCTAssertTrue(said(h).contains("1. \(m.style.importSteps(for: .pa5x)[0])"))
        m.choose(.pa700); settle(h); let all = said(h)
        for want in ["Longer than the 32 bars allowed", ExportSheet.caveat(.style, .pa700)] { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        XCTAssertFalse(all.contains("1. \(m.style.importSteps(for: .pa700)[0])"))
        // The same for the format of samples.
        let d = UserDefaults.standard, old = d.string(forKey: "sampleFormat"); defer { d.set(old, forKey: "sampleFormat") }
        d.set(SampleFormat.korg.rawValue, forKey: "sampleFormat"); m.choose(.pa5x)
        m.editSamples("t") { $0.zones = [Zone(name: "A", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }])] }
        let s = host(ExportSheet(kind: .samples, showsSteps: true).environmentObject(m).environment(\.sheetRoom, 1200)), caveat = ExportSheet.caveat(.samples, .pa5x)
        for _ in 0..<50 where !said(s).contains("Steps on the Keyboard") { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(said(s).contains(caveat))
        d.set(SampleFormat.soundFont.rawValue, forKey: "sampleFormat")
        for _ in 0..<50 where !said(s).contains(caveat) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(said(s).contains(caveat), said(s))
    }
    func testASheetIsAsHighAsItsContentAndNeverHigherThanTheWindow() {
        let m = full(), sheet = ExportSheet(kind: .style).environmentObject(m)
        let roomy = host(sheet.environment(\.sheetRoom, 1200)), tight = host(sheet.environment(\.sheetRoom, 420))
        XCTAssertGreaterThan(roomy.fittingSize.height, 480); XCTAssertLessThan(roomy.fittingSize.height, 900)
        XCTAssertFalse(said(roomy).contains("More below"), "all of it is in sight")
        XCTAssertEqual(tight.fittingSize.height, 420, accuracy: 1); XCTAssertTrue(said(tight).contains("More below")); XCTAssertTrue(said(tight).contains("Export…"))
        // A short sheet has no empty space to fill.
        let plain = AppModel(); plain.choose(.pa5x)
        plain.editStyle("t") { $0.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90)] }
        XCTAssertLessThan(host(ExportSheet(kind: .style).environmentObject(plain)).fittingSize.height, roomy.fittingSize.height - 100)
    }
    func testTheStepsTakeTheirOwnPage() {
        let m = full(), all = said(host(ExportSheet(kind: .style, showsSteps: true).environmentObject(m).environment(\.sheetRoom, 1200)))
        for (n, s) in m.style.importSteps(for: .pa5x).enumerated() { XCTAssertTrue(all.contains("\(n + 1). \(s)"), s) }
    }
    func testTheTestKitIsInSightAsAWhole() async throws {
        let m = AppModel(); m.choose(.pa5x)
        let h = host(KeyboardTestKitSheet().environmentObject(m))
        for _ in 0..<60 where !said(h).contains("5. Style") { try await Task.sleep(for: .milliseconds(100)) }
        settle(h); let all = said(h)
        XCTAssertTrue(all.contains("5. Style (MIDI file)")); XCTAssertFalse(all.contains("More below"), all); XCTAssertLessThanOrEqual(h.fittingSize.height, 680)
        XCTAssertLessThan(all.range(of: "Back up the keyboard first")!.lowerBound, all.range(of: "1. Korg")!.lowerBound)
        XCTAssertEqual(KeyboardTestKitSheet.heard(["It rings.", "It hums.", "It rings. Twice."]), ["It rings.", "It hums.", "The same as test 1. Twice."])
    }
    func testWarningsThatRepeatArePutTogether() {
        let loud = (0..<6).map { "“S\($0)” is louder than full scale and will distort." }, taken = (1...3).map { "“T\($0)” overlaps another sample, so it does not play on some keys from C\($0) to F#\($0)." }
        let g = WarningGroup.together([loud[0], "Something else.", taken[0]] + loud[1...] + taken[1...])
        XCTAssertEqual(g.map(\.text), ["\(loud[0]) The same goes for 5 more: “S1”, “S2”, “S3” and 2 others.", "Something else.", "\(taken[0]) With other keys or numbers, this also goes for 2 more: “T2”, “T3”."])
        XCTAssertEqual(g.flatMap(\.all).sorted(), (loud + taken + ["Something else."]).sorted(), "each is there in full")
        XCTAssertEqual(WarningGroup.together(Array(loud[..<2])).map(\.text), Array(loud[..<2]), "two are no wall")
        // Different faults never hide in one group.
        XCTAssertEqual(WarningGroup.together(["“A” is loud.", "“B” is loud.", "“C” is short.", "“D” is short."]).count, 4)
    }
    func testOnlyKnownHarmlessNotesWait() throws {
        let long = "Variation 1 is longer than 32 bars, the most a Pa5X accepts. Reduce the bar count before exporting."
        XCTAssertFalse(ExportSheet.canWait(long, beside: [])); XCTAssertTrue(ExportSheet.canWait(long, beside: ["Longer than the 32 bars allowed: Variation 1."]))
        for n in ["Ignored other markers: Opening.", "Only the first tempo, 90 BPM, was kept. A style has one tempo.", "Ignored MIDI channels 1: styles use channels 9–16 only.", "Variation 1: no free track for the extra layer Pad."] { XCTAssertFalse(ExportSheet.canWait(n, beside: []), n) }
        for m in KeyboardModel.allCases {
            XCTAssertTrue(ExportSheet.caveat(.samples, m).hasPrefix("Not yet tried on a real \(m.isPa ? m.rawValue : "keyboard")."))
            XCTAssertEqual(ExportSheet.caveat(.samples, m).contains("already there is deleted"), m.isPa); XCTAssertEqual(ExportSheet.caveat(.samples, m).contains("switch it off"), !m.isPa)
        }
    }

    func testTheMixerNeverCutsAKeyboardSetting() {
        // Every kind of setting at once, with the longest names.
        var d = TrackData(); d.notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90)]
        d.isGuitar = true; d.ntt = 3; d.lowKey = 22; d.highKey = 116; d.unknownSettings = true
        // The least the editor has at 1000 points with the checklist open, without its margins.
        XCTAssertLessThanOrEqual(host(TrackSettings(track: .acc1, data: d)).fittingSize.width, 580 - 24)
        // Without strumming there is a button to change them, which needs room too.
        var plain = d; plain.isGuitar = false
        XCTAssertLessThanOrEqual(host(TrackSettings(track: .acc1, data: plain).environmentObject(AppModel())).fittingSize.width, 580 - 24)
        XCTAssertEqual(MixerView.explained(d).map(\.text), ["Guitar track", "NTT Parallel/No Transpose", "key range A#0 to G#8", "unknown settings"])
        XCTAssertEqual(MixerView.fits(MixerView.settings(d)), ["Guitar track, Parallel/No Transpose, A#0 to G#8, unknown settings", "Guitar track + 3 more", "4 settings"])
        XCTAssertEqual(MixerView.fits([]), [""]); XCTAssertEqual(MixerView.fits(["Parallel/Fifth"]).first, "Parallel/Fifth")
        let m = full(); m.track = .acc1
        XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Acc 1: Guitar track, NTT Parallel/Root, unknown settings"))
        // The bank can hold a guitar track without notes. The line below the mixer must say the same as its row.
        m.editPart("t") { $0.tracks[StyleTrack.acc3.rawValue].isGuitar = true }; m.track = .acc3
        XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Acc 3: Guitar track, empty"))
        m.track = .drum; XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Drum: no Track Type, NTT or key range to set on the keyboard"))
        // Volume and Key/Chord are set by hand too, so the line must not say that nothing is.
        m.editPart("t") { $0.tracks[StyleTrack.bass.rawValue].ntt = nil; $0.tracks[StyleTrack.bass.rawValue].volume = 70 }; m.track = .bass
        XCTAssertTrue(m.style.sheet(for: .pa5x).contains("volume 70")); XCTAssertFalse(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("nothing to set"))
        let all = [0, 1, 2, 3, 32, 35].map { MixerView.nttHelp($0) }
        XCTAssertEqual(Set(all).count, 6); XCTAssertTrue(all[1].contains("is made from the fifth")); XCTAssertTrue(MixerView.nttHelp(9).contains("not known"))
    }
    func testTheButtonForDoubtfulRecordingsIsShort() {
        XCTAssertEqual(LibraryProposal.doubtfulTitle(7, leaveOut: true), "Leave Out 7 Doubtful"); XCTAssertEqual(LibraryProposal.doubtfulTitle(7, leaveOut: false), "Include 7 Doubtful")
    }
}
