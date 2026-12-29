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
        for want in SheetNote.list(m.style.exportNotes(for: .pa5x)).map(\.head) + ["Left out: Fill In BA.", "A note in words nobody has written yet.", "Ignored other markers: fn:x."] + ExportSheet.cautions(.style, .pa5x).map(\.head) { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        for want in ["Tempo changes are left out.", "Needs sounds from the original set: Acc 2.", "Some track settings can't be read.", "Set by hand on the keyboard: tempo, Key/Chord, NTT"] { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        XCTAssertTrue(all.contains("Warning: Longer than the 32 bars allowed")); XCTAssertFalse(all.contains("Warning: Tempo changes"), "a loss is no danger, but it is in sight")
        XCTAssertFalse(all.contains("channel table"), "nothing was lost, so it is folded away"); XCTAssertTrue(all.contains("Good to know (1)"))
        XCTAssertFalse(all.contains("No problems found")); XCTAssertTrue(all.contains("\(m.style.importSteps(for: .pa5x).count) Steps on the Keyboard"))
        // The caution comes before the rest.
        XCTAssertLessThan(all.range(of: "Not yet tried on a real Pa5X")!.lowerBound, all.range(of: "Longer than the 32 bars")!.lowerBound)
        XCTAssertLessThan(all.range(of: "Longer than the 32 bars")!.lowerBound, all.range(of: "Tempo changes are left out.")!.lowerBound, "dangers first")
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
            for n in SheetNote.list(r.notes, unknown: .loss) { XCTAssertTrue(all.contains(n.head), "\(n): \(all)") }
            if note != nil { XCTAssertTrue(all.contains("before the first section marker w")); XCTAssertFalse(all.contains("No problems found"), all) }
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
        for want in ["Longer than the 32 bars allowed", ExportSheet.cautions(.style, .pa700)[1].head] { XCTAssertTrue(all.contains(want), "\(want): \(all)") }
        XCTAssertFalse(all.contains("1. \(m.style.importSteps(for: .pa700)[0])"))
        // The same for the format of samples.
        let d = UserDefaults.standard, old = d.string(forKey: "sampleFormat"); defer { d.set(old, forKey: "sampleFormat") }
        d.set(SampleFormat.korg.rawValue, forKey: "sampleFormat"); m.choose(.pa5x)
        m.editSamples("t") { $0.zones = [Zone(name: "A", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }])] }
        let s = host(ExportSheet(kind: .samples, showsSteps: true).environmentObject(m).environment(\.sheetRoom, 1200)), caveat = ExportSheet.cautions(.samples, .pa5x)[1].head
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
    /// Short lines, and never a fact that can't be reached.
    func testEveryNoteHasAShortLineAndItsFullText() {
        let danger = ["This needs 5000 MB, more than the 4096 MB of sample memory in a Pa5X.", "In “A”, some samples share keys. Korg says that the keyboard may refuse such a SoundFont. Use Map > Auto Map, or export Korg multisamples.",
                      "C2 and 2 more keys have more than 16 samples, the most velocity layers a Drum Kit key of the Pa5X can hold.", "Acc 1, Acc 3: Set the Track Type to Guitar on the keyboard, or the Guitar Mode commands play as low, wrong notes. They are exported as the notes that record them."]
        let loss = ["Some tracks play sounds that a user loaded. Those sounds are not in this file. They must be in the same places on the keyboard, or other sounds are heard.", "16 notes before the first section marker were left out. To keep them, give them a section marker of their own, such as i1cv1 for Intro 1."]
        let note = ["The tempo is saved as 105 BPM, because the bank holds whole numbers only."]
        let all = SheetNote.list(note + loss + danger)
        XCTAssertEqual(all.map(\.weight), [.danger, .danger, .danger, .danger, .loss, .loss, .note]); XCTAssertEqual(Set(all.flatMap(\.full)), Set(danger + loss + note)); XCTAssertTrue(all.allSatisfy { $0.head.count <= 90 }, "\(all.map(\.head))")
        XCTAssertEqual(all.map(\.head), ["Too big: 5000 MB, and the keyboard has 4096 MB of sample memory.", "The keyboard may refuse “A”.", "Some keys have more than the 16 layers the keyboard can hold.", "Set the Track Type of Acc 1, Acc 3 to Guitar, or wrong notes play.",
                                          "Some tracks need user sounds that are not included.", "16 notes before the first section marker were left out.", "The tempo is rounded to 105 BPM."])
        let loud = (0..<5).map { "“S\($0)” is louder than full scale and will distort. Use Process > Normalize." }, g = SheetNote.list(loud)
        XCTAssertEqual(g.map(\.head), ["“S0” and 4 more are too loud and will distort."]); XCTAssertEqual(g[0].full, loud); XCTAssertEqual(SheetNote.list([loud[0]])[0].head, "“S0” is too loud and will distort.")
        let layers = (1...2).map { "Variation \($0): no free track for the extra layer Pad." }
        XCTAssertEqual(SheetNote.list(layers).map(\.head), ["Some layers are left out."]); XCTAssertEqual(SheetNote.list(layers)[0].full, layers)
        // Words that nobody foresaw stay in sight as a whole, and are taken seriously.
        let new = "Something new. It has a second sentence that matters."
        XCTAssertEqual(SheetNote.list([new]), [SheetNote(.danger, new)]); XCTAssertEqual(SheetNote.list([new], unknown: .loss)[0].weight, .loss)
    }
    /// The notes that a real export makes are all known, so that none falls back to a wall of words.
    func testTheNotesOfTheWritersAreKnown() throws {
        let tone = [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 1.5 }]
        var zones = (0..<3).map { i in var z = Zone(name: "Z\(i)", sampleRate: 96_000, channels: tone); z.low = 40; z.high = 60 + i; z.root = 50; z.korgLevel = 3; return z }
        zones[0].velHigh = 80; zones[1].velLow = 60; zones[2].velLow = 100
        for f in SampleFormat.allCases { for m in [KeyboardModel.pa5x, .pa3x, .pa1000] {
            guard let p = try? SamplePlan.make([Multisample(name: "M", zones: zones)], f, m, name: "M") else { continue }
            for n in p.notes { XCTAssertFalse(SheetNote.list([n])[0].full.isEmpty, n) }
        } }
        for m in KeyboardModel.allCases where m.isPa { for n in full().style.exportNotes(for: m) { let x = SheetNote.list([n])[0]; XCTAssertTrue(x.head != n || n.count < 90, n) } }
        for m in KeyboardModel.allCases where m.isPa { XCTAssertFalse(SheetNote.list([m.styleBankFacts(nil).joined(separator: " ")])[0].full.isEmpty) }
    }
    func testNamesTheKeyboardShowsDifferentlyAreSaid() async throws {
        func plan(_ name: String, _ f: SampleFormat, stereo: Bool = false) throws -> SamplePlan {
            let tone = (0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }
            return try SamplePlan.make([Multisample(name: name, zones: [Zone(name: name, sampleRate: 44100, channels: stereo ? [tone, tone] : [tone])])], f, .pa5x, name: name)
        }
        for f in [SampleFormat.korg, .soundFont, .sound] {
            XCTAssertEqual(try plan("Flute", f).listed, [], f.rawValue)
            let p = try plan("Žalud", f); XCTAssertEqual(p.listed, [.init(name: "Žalud", shown: ["Zalud"])], f.rawValue)
            XCTAssertTrue(p.sheet("x", .pa5x).contains("NAMES ON THE KEYBOARD\n- “Žalud” should appear as “Zalud”."))
            XCTAssertTrue(try plan("חליל", f).listed[0].shown[0].allSatisfy(\.isASCII))
        }
        let two = try plan("Flute", .korg, stereo: true); XCTAssertEqual(ListedName.notes(two.listed), [SheetNote(.note, "On the keyboard, “Flute” should appear as “Flute_L” and “Flute_R”.")])
        XCTAssertTrue(try plan("חליל", .kit).notes[0].contains("Nobody has tried")); XCTAssertEqual(try plan("Kick", .kit).notes, [])
        var s = Style.template(name: "חליל"); s.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90)]
        XCTAssertTrue(s.exportNotes(for: .pa5x)[0].contains("Nobody has tried")); XCTAssertTrue(s.sheet(for: .pa5x).contains("Nobody has tried"))
        let m = AppModel(); m.choose(.pa5x); m.editSamples("t") { $0 = Multisample(name: "Žalud", zones: [Zone(name: "A", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }])]) }
        let h = host(ExportSheet(kind: .samples).environmentObject(m))
        for _ in 0..<50 where said(h).contains("Preparing") { try await Task.sleep(for: .milliseconds(100)) }
        settle(h); XCTAssertTrue(said(h).contains("On the keyboard, “Žalud” should appear as “Zalud”.") || UserDefaults.standard.string(forKey: "sampleFormat") != nil, said(h))
    }
    /// A name can hold any mark, and what is lost is said without a click.
    func testShortLinesKeepNamesAndLosses() {
        for n in ["{a|b}", "$1 \\2", "12” kick", "חליל"] {
            let t = "“\(n)” is louder than full scale and will distort. Use Process > Normalize."
            XCTAssertEqual(SheetNote.list([t])[0].head, "“\(n)” is too loud and will distort.")
            if !n.contains("”") { XCTAssertEqual(SheetNote.list([t, t.replacingOccurrences(of: n, with: "B"), t.replacingOccurrences(of: n, with: "C")])[0].head, "“\(n)” and 2 more are too loud and will distort.") }
        }
        let cut = "“Pad” was shortened to 21.8 seconds, Korg's longest sample."
        XCTAssertEqual(SheetNote.list([cut])[0].head, "“Pad” is cut to the longest length Korg allows.")
        XCTAssertEqual(SheetNote.list([cut + " Its loop lay beyond that and was removed."])[0].head, "“Pad” is cut to the longest length Korg allows, and its loop is removed.")
        XCTAssertEqual(SheetNote.list((0..<3).map { cut.replacingOccurrences(of: "Pad", with: "P\($0)") + " Its loop lay beyond that and was removed." })[0].head, "“P0” and 2 more are cut to the longest length Korg allows, and their loops are removed.")
    }
    /// Every model with every maker of a style: the sheet never calls doubtful loading fine.
    func testLoadingAStyleFolderIsWeighed() {
        for m in KeyboardModel.allCases where m.isPa {
            let n = SheetNote.list([m.styleBankFacts(nil).joined(separator: " ")])[0]
            XCTAssertEqual(n.weight, .danger, m.rawValue); XCTAssertFalse(n.full.isEmpty)
        }
    }
    func testASampleWithOtherLettersIsNamedToo() throws {
        let tone = (0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }
        let p = try SamplePlan.make([Multisample(name: "Flute", zones: [Zone(name: "Žalud", sampleRate: 44100, channels: [tone])])], .korg, .pa5x, name: "Flute")
        XCTAssertEqual(p.listed, [.init(name: "Žalud", shown: ["Zalud"])]); XCTAssertTrue(p.files.contains { $0.data.range(of: Data("Zalud".utf8)) != nil })
    }
    func testTheOpenReportCountsRight() {
        var r = AppModel.OpenReport(); r.total = 2; r.failed = 1
        XCTAssertEqual(r.title, "No samples were opened"); XCTAssertEqual(r.summary, "1 of 2 files can't be opened.")
        r.total = 1; XCTAssertEqual(r.title, "The file can't be opened"); XCTAssertNil(r.summary)
        r.total = 7; r.failed = 5; r.left = 2; XCTAssertEqual(r.title, "5 files can't be opened"); XCTAssertEqual(r.summary, "2 were left out.")
        func title(_ rest: String) -> String { AppModel.Cause.group((1...3).map { "“A\($0).pdc” \(rest)" }.map { $0.replacingOccurrences(of: ".pdc", with: ".wav") })[0].title }
        XCTAssertEqual(title("is empty."), "3 files are empty."); XCTAssertEqual(title("is a Pa5X pad, which this app cannot read yet."), "“…” is a Pa5X pad, which this app cannot read yet. (3 times)")
        struct E: LocalizedError { var errorDescription: String? }
        func named(_ s: String, _ f: String) -> String { E(errorDescription: s).naming(URL(fileURLWithPath: "/x/\(f)")) }
        XCTAssertEqual(named("A.wav is damaged.", "A.wav"), "“A.wav” is damaged."); XCTAssertEqual(named("DATA.wav is damaged.", "A.wav"), "“A.wav”: DATA.wav is damaged.")
        XCTAssertEqual(named("The data is damaged.", "data"), "“data”: The data is damaged.")
    }
    func testASentenceThatBeginsWithAHebrewNameReadsFromTheLeft() {
        XCTAssertEqual("“חליל” is too loud.".leftToRight, "\u{200E}“חליל” is too loud."); XCTAssertEqual("“Žalud” is too loud.".leftToRight, "“Žalud” is too loud.")
    }
    func testOnlyKnownHarmlessNotesWait() throws {
        let long = "Variation 1 is longer than 32 bars, the most a Pa5X accepts. Reduce the bar count before exporting."
        XCTAssertFalse(ExportSheet.canWait(long, beside: [])); XCTAssertTrue(ExportSheet.canWait(long, beside: ["Longer than the 32 bars allowed: Variation 1."]))
        for n in ["Ignored other markers: Opening.", "Only the first tempo, 90 BPM, was kept. A style has one tempo.", "Ignored MIDI channels 1: styles use channels 9–16 only.", "Variation 1: no free track for the extra layer Pad."] { XCTAssertFalse(ExportSheet.canWait(n, beside: []), n) }
        for m in KeyboardModel.allCases {
            let said = ExportSheet.cautions(.samples, m)
            XCTAssertTrue(said[0].head.hasPrefix("Not yet tried on a real \(m.isPa ? m.rawValue : "keyboard").")); XCTAssertEqual(said[1].weight, .danger); XCTAssertTrue(said.allSatisfy(\.full.isEmpty), "nothing to unfold")
            XCTAssertEqual(said[1].head.contains("already there is deleted"), m.isPa); XCTAssertEqual(said.contains { $0.head.contains("switch it off") }, !m.isPa)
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
        XCTAssertEqual(MixerView.explained(d).map(\.text), ["Track Type Guitar", "NTT Parallel/No Transpose", "keys A#0 to G#8", "more this app can't read"])
        let m = full(); m.track = .acc1
        XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Acc 1: Track Type Guitar, NTT Parallel/Root, more this app can't read"))
        // The bank can hold a guitar track without notes. The line below the mixer must say the same as its row.
        m.editPart("t") { $0.tracks[StyleTrack.acc3.rawValue].isGuitar = true }; m.track = .acc3
        XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Acc 3: Track Type Guitar, no notes"))
        m.track = .drum; XCTAssertTrue(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("Selected track, Drum: no special settings on the keyboard"))
        // Volume and Key/Chord are set by hand too, so the line must not say that nothing is.
        m.editPart("t") { $0.tracks[StyleTrack.bass.rawValue].ntt = nil; $0.tracks[StyleTrack.bass.rawValue].volume = 70 }; m.track = .bass
        XCTAssertTrue(m.style.sheet(for: .pa5x).contains("volume 70")); XCTAssertFalse(said(host(MixerView().environmentObject(m).frame(width: 740))).contains("nothing to set"))
        let all = [0, 1, 2, 3, 32, 35].map { MixerView.nttHelp($0) }
        XCTAssertEqual(Set(all).count, 6); XCTAssertTrue(all[1].contains("is made from the fifth")); XCTAssertTrue(MixerView.nttHelp(9).contains("not known"))
    }
    /// Few files name a volume. A column of empty fields said nothing.
    func testVolumesHaveAColumnOnlyWhereThereAreAny() {
        let m = full(); m.track = .bass
        func mixer() -> String { said(host(MixerView().environmentObject(m).frame(width: 740))) }
        let none = mixer()
        XCTAssertTrue(none.contains("Bass Volume")); XCTAssertFalse(none.contains("Drum Volume"), "only the selected track asks")
        XCTAssertFalse(m.style.importSteps(for: .pa5x).joined().contains("volume")); XCTAssertTrue(m.style.importSteps(for: .pa700).joined().contains("set the tempo listed"))
        m.editPart("t") { $0.tracks[StyleTrack.bass.rawValue].volume = 70 }
        XCTAssertTrue(mixer().contains("Drum Volume")); XCTAssertTrue(m.style.importSteps(for: .pa5x).joined().contains("tempo and track volumes"))
        // Only the selected track asks for a chord.
        m.track = .drum; XCTAssertFalse(mixer().contains("Not known")); m.track = .acc4; XCTAssertTrue(mixer().contains("Not known"))
    }
    func testTheNotesNameTheSounds() {
        var s = Style.template(name: "N"); let v = PartID(.variation, 1)
        for (t, a) in [(StyleTrack.bass, [121, 0, 33]), (.drum, [120, 0, 32]), (.acc1, [121, 64, 5]), (.acc2, [98, 3, 4]), (.acc3, [121, 65, 9]), (.acc4, [121, 24, 33])] {
            s.parts[v]!.tracks[t.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 48, velocity: 90)]
            s.parts[v]!.tracks[t.rawValue].bankMSB = a[0]; s.parts[v]!.tracks[t.rawValue].bankLSB = a[1]; s.parts[v]!.tracks[t.rawValue].program = a[2]
        }
        s.soundNames = ["121.64.5": "My Oud"]
        let text = s.sheet(for: .pa5x)
        for want in ["sound 121.0.33 (Finger Bass, General MIDI)", "sound 120.0.32 (Jazz kit, General MIDI)", "sound 121.64.5 (My Oud)", "sound 121.24.33 (Dark E.Bass 2)", "sound 98.3.4\n", "sound 121.65.9\n"] { XCTAssertTrue(text.contains(want), "\(want): \(text)") }
    }
    func testTheButtonForDoubtfulRecordingsIsShort() {
        XCTAssertEqual(LibraryProposal.doubtfulTitle(7, leaveOut: true), "Leave Out 7 Doubtful"); XCTAssertEqual(LibraryProposal.doubtfulTitle(7, leaveOut: false), "Include 7 Doubtful")
    }
}
