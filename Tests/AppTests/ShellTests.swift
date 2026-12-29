@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import XCTest

/// Opening, messages, questions, undo memory and the way out of the Library. Everything is made up here.
@MainActor final class ShellTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("BENCH_SNAPSHOT", dir.path, 1)
        // These tests answer Restore and Don't Save, so they must never meet real work.
        let u = try XCTUnwrap(AppModel().recovery?.url.path)
        guard u.hasPrefix(dir.path) else { fatalError("the tests would use \(u)") }
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// A model that fails the test on a question nobody expected.
    func model(_ answers: [Int] = [], during: @escaping (AppModel) -> Void = { _ in }) -> (AppModel, () -> [AppModel.Question]) {
        let m = AppModel()
        var left = answers, asked: [AppModel.Question] = []
        m.ask = { [unowned m] q in
            asked.append(q); during(m)
            guard !left.isEmpty else { XCTFail("unexpected question: \(q.title)"); return 1 }
            return left.removeFirst()
        }
        return (m, { asked })
    }
    func idle(_ m: AppModel) async {
        for _ in 0..<3 { try? await Task.sleep(for: .seconds(0.05)); while m.busy { try? await Task.sleep(for: .seconds(0.02)) } }
    }
    func wav(_ name: String, in d: URL? = nil) throws -> URL {
        let u = (d ?? dir).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Another first letter is another note, or they would be several recordings of one, which is worth a warning.
        var z = smallZone("x", frames: 8000); z.root = 48 + Int(u.lastPathComponent.utf8.first!) % 32 * 2
        try AudioFiles.wav(z).write(to: u)
        return u
    }
    func put(_ bytes: [UInt8], _ path: String) throws -> URL {
        let u = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: u); return u
    }
    func project(_ name: String, _ file: String) throws -> URL {
        let u = dir.appendingPathComponent(file)
        try Project(banks: [Multisample(name: name, zones: [smallZone("a")])], style: .template(), model: .pa700).save(to: u); return u
    }
    static func be32(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(n >> $0 & 255) } }
    static func node(_ kind: String, _ name: String, _ body: [UInt8]) -> [UInt8] { Array("\(kind)\0\(name)\0".utf8) + be32(body.count) + body }
    /// A Pa5X style with one note, and any other file of that kind.
    static func tree(_ body: [UInt8]) -> [UInt8] { Array("Root\0\u{1}\0".utf8) + be32(body.count) + body }
    static func pa5xStyle() -> [UInt8] {
        let setup: [UInt8] = [0, 0xC0, 5, 0x8C, 0, 0xFF, 0x2F, 0], music: [UInt8] = [0x8F, 0, 0x90, 60, 100, 0x81, 0x40, 0x80, 60, 0, 0x87, 0x40, 0xFF, 0x2F, 0]
        let midi = Array("MThd".utf8) + be32(6) + [0, 1, 0, 2, 1, 0x80] + [setup, music].flatMap { Array("MTrk".utf8) + be32($0.count) + $0 }
        let clip = node("Branch", "Bass.pdc", node("Leaf", "Main.mid", midi) + node("Leaf", "ClipDescription.xml", Array("<CLIP><PARAMS/></CLIP>".utf8)))
        let meter = node("Leaf", "SceneDescription.xml", Array("<SCENE><PARAMS><TimeSignature numerator=\"4\" denominator=\"2\"/></PARAMS></SCENE>".utf8))
        let scenes = node("Branch", "Var1.scn", clip + meter)
        let core = node("Branch", "Main.ssn", node("Branch", "SongStyle1.scn", node("Branch", "Groove.stc", node("Branch", "Main.ssn", scenes))))
        return tree(core + node("Leaf", "StageDescription.xml", Array("<STAGE><PARAMS><Tempo value=\"600000\"/></PARAMS></STAGE>".utf8)))
    }
    func set(styles: Int) throws -> URL {
        for i in 1...3 { _ = try put([UInt8](MadeUp.bank([.init(name: "Hit \(i)")], seed: i)), "Gig.KST/PCM/RAM0\(i).PCM") }
        for i in 0..<styles { _ = try put(Self.pa5xStyle(), "Gig.KST/STYLE/Style\(i).STG") }
        _ = try put(MadeUp.keyMap([.init(name: "Hit 1", id: 1 << 32 | 1)], []), "Gig.KST/MULTISMP/RAM.KMP")
        _ = try put(Self.tree(Self.node("Leaf", "Set.xml", Array("<SET/>".utf8))), "Gig.KST/KEYBOARDSET/USER.KSC")
        return dir.appendingPathComponent("Gig.KST")
    }

    // MARK: Where files go

    func testAWholeSetOffersItsStylesAndItsBanks() async throws {
        let (m, asked) = model(), kst = try set(styles: 2)
        m.open([kst]); await idle(m)
        let c = try XCTUnwrap(m.styleChoice)
        XCTAssertEqual(c.entries.map(\.name), ["Style0", "Style1"]); XCTAssertEqual(c.skipped, [], "neither the Keyboard Set nor RAM.KMP is an error")
        XCTAssertEqual(c.set?.korg.banks.count, 3); XCTAssertEqual(c.set?.title, "Gig"); XCTAssertNotNil(c.set?.korg.keyMap)
        XCTAssertNil(m.notice)
        let first = c.entries[0]
        m.styleChoice = nil; m.openStyle(first, set: c.set); await idle(m)
        XCTAssertEqual(m.style.name, "Groove"); XCTAssertEqual(m.workspace, .styles)
        XCTAssertEqual(m.notice?.action?.title, "Show in Library")
        m.notice?.action?.run()
        XCTAssertEqual(m.workspace, .library)
        XCTAssertEqual(asked().count, 0)
    }
    func testBanksGoToTheLibraryWithoutAWord() async throws {
        let (m, _) = model(), pcm = try set(styles: 0).appendingPathComponent("PCM")
        m.open([pcm]); await idle(m)
        XCTAssertEqual(m.workspace, .library); XCTAssertNil(m.notice); XCTAssertFalse(m.hasSamples); XCTAssertFalse(m.isDirty)
        XCTAssertEqual(AppModel.look(in: [pcm]).title, "Gig", "a PCM folder is named after its set")
        let one = AppModel.look(in: [pcm.appendingPathComponent("RAM02.PCM")])
        XCTAssertEqual(one.title, "RAM02"); XCTAssertEqual(one.korg.banks.count, 1)
    }
    func testAFolderOfRecordingsIsNamedAfterItsInnermostFolder() async throws {
        let (m, _) = model(); _ = try wav("Outer/Warm Piano/a.wav"); _ = try wav("Outer/Warm Piano/b.wav")
        _ = try put([1], "Outer/readme.txt")
        m.open([dir.appendingPathComponent("Outer")]); await idle(m)
        XCTAssertEqual(m.current.name, "Warm Piano"); XCTAssertEqual(m.current.zones.count, 2); XCTAssertNil(m.notice, "nothing to say about a text file inside")
    }
    func testBadFilesAreCountedAndGrouped() async throws {
        let (m, _) = model(); var all = [try wav("good.wav")]
        for i in 0..<5 { all.append(try put([1, 2, 3], "bad\(i).wav")) }
        all += [try put([1], "notes.txt"), dir.appendingPathComponent("gone.wav")]
        m.open(all); await idle(m)
        XCTAssertEqual(m.notice?.title, "Opened 1 of 8 files", "the text file and the missing one count too"); XCTAssertEqual(m.notice?.isWarning, true)
        let causes = AppModel.Cause.group(m.notice?.lines ?? [])
        XCTAssertEqual(causes.count, 3, "\(causes.map(\.text))"); XCTAssertEqual(causes.first { $0.lines.count > 1 }?.lines.count, 5)
        XCTAssertEqual(m.current.zones.count, 1)
    }
    /// Styles, recordings and other files opened together once gave two messages, and blamed a text file for not being a style.
    func testMixedFilesGiveOneReport() async throws {
        let (m, _) = model(), wavs = [try wav("a.wav"), try wav("b.wav")]
        let bad = [try put([], "empty.wav"), try put([1], "note.txt"), try put([1, 2, 3], "broken.wav"), try put([1, 2, 3], "broken.mid")]
        m.announce("Older news", ["x.wav: y"])
        m.open(wavs + bad); await idle(m); await idle(m)
        var n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.title, "Opened 2 of 6 files"); XCTAssertEqual(n.summary, "4 can't be opened."); XCTAssertTrue(n.isWarning); XCTAssertEqual(m.workspace, .samples)
        for u in bad { XCTAssertEqual(n.lines.filter { $0.contains(u.lastPathComponent) }.count, 1, u.lastPathComponent) }
        XCTAssertEqual(n.earlier.map(\.title), ["Older news"], "nothing of this action is among the older messages")
        // With a style that does open, it is named, and the count stands beside it.
        m.notice = nil; m.open(wavs + bad + [try put(Self.pa5xStyle(), "g.stg")]); await idle(m); await idle(m)
        n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.title, "Opened “Groove” and 2 sample files"); XCTAssertTrue(n.summary?.hasPrefix("4 of 7 files can't be opened.") == true, n.summary ?? "none")
        for u in bad { XCTAssertEqual(n.lines.filter { $0.contains(u.lastPathComponent) }.count, 1, u.lastPathComponent) }
        XCTAssertEqual(n.earlier.count, 0); XCTAssertEqual(m.workspace, .styles); XCTAssertEqual(n.action?.title, "Show Samples")
        // Nothing opens: no kind of file is named that was not meant.
        m.notice = nil; m.open(Array(bad.suffix(1)) + [bad[0]]); await idle(m)
        XCTAssertEqual(m.notice?.title, "2 files can't be opened")
        m.notice = nil; m.open([bad[3]]); await idle(m); XCTAssertEqual(m.notice?.title, "The file can't be opened")
    }
    func testAProjectAndOtherFilesGiveOneReport() async throws {
        let (m, _) = model()
        m.open([try project("One", "1.abench"), try project("Two", "2.abench"), try wav("extra.wav"), try put([1], "note.txt")]); await idle(m); await idle(m)
        let n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.title, "Only one project was opened"); XCTAssertEqual(n.summary, "1 of 4 files can't be opened, and 1 was left out.", "nothing is wrong with the second project"); XCTAssertEqual(n.lines.count, 2); XCTAssertEqual(n.earlier.count, 0)
    }
    func testBanksOpenedWithRecordingsJoinTheReport() async throws {
        let (m, _) = model(), pcm = try set(styles: 0).appendingPathComponent("PCM"), cut = pcm.appendingPathComponent("RAM02.PCM")
        // Still a bank by its front, but cut off inside its table of contents.
        try Data(contentsOf: cut).prefix(60).write(to: cut)
        m.open([pcm, try wav("a.wav"), try put([1], "note.txt")]); await idle(m)
        while m.library.state != .ready { try await Task.sleep(for: .seconds(0.02)) }
        let n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.earlier.count, 0, "\(n.earlier.map(\.title))"); XCTAssertEqual(n.title, "Opened 3 of 5 files"); XCTAssertEqual(n.lines.filter { $0.contains("RAM02.PCM") }.count, 1, "\(n.lines)")
    }
    /// A bank that is still one by its front, but cut off inside its table of contents.
    private func cutOff(_ bank: Int...) throws { for i in bank { let u = dir.appendingPathComponent("Gig.KST/PCM/RAM0\(i).PCM"); try Data(contentsOf: u).prefix(60).write(to: u) } }
    /// They take longer than three small banks.
    private func longWavs() throws -> [URL] {
        let d = try AudioFiles.wav(smallZone("x", frames: 44100 * 20))
        return try (0..<40).map { let u = dir.appendingPathComponent("long\($0).wav"); try d.write(to: u); return u }
    }
    func testBanksThatAreDoneFirstJoinTheReport() async throws {
        let (m, _) = model(), gig = try set(styles: 0), wavs = try longWavs(); try cutOff(2)
        m.open([gig] + wavs); await settled { m.library.state == .ready }
        XCTAssertTrue(m.busy, "the recordings take longer"); XCTAssertNil(m.notice, "there is more to come")
        await settled { !m.busy }; await idle(m)
        var n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.title, "Opened 42 of 43 files"); XCTAssertTrue(n.isWarning); XCTAssertEqual(n.lines.filter { $0.contains("RAM02.PCM") }.count, 1, "\(n.lines)"); XCTAssertEqual(n.earlier.count, 0)
        // With nothing wrong the banks are named as well.
        m.notice = nil; _ = try set(styles: 0); m.open([gig, try wav("z.wav")]); await idle(m); await settled { m.library.state == .ready }
        XCTAssertEqual(m.notice?.title, "Opened 1 sample file and 3 sample banks"); XCTAssertEqual(m.notice?.isWarning, false)
        // Whoever cancels the recordings still hears of the banks.
        m.notice = nil; try cutOff(3); m.open([gig] + wavs); await settled { m.library.state == .ready && m.progress?.total != nil }
        try XCTUnwrap(m.progress?.cancel)(); await settled { m.notice != nil }
        n = m.notice!; XCTAssertEqual(n.title, "Opened 2 sample banks in the Library"); XCTAssertEqual(n.summary, "1 of 43 files can't be opened."); XCTAssertEqual(n.lines.count, 2, "\(n.lines)"); XCTAssertTrue(n.lines.contains("40 sample files were not opened."))
    }
    func testALaterOpeningLeavesTheEarlierReport() async throws {
        let (m, _) = model(), gig = try set(styles: 0)
        m.open([gig, try wav("a.wav"), try put([1], "note.txt")]); await idle(m); await settled { m.library.state == .ready }
        let first = try XCTUnwrap(m.notice); XCTAssertEqual(first.title, "Opened 4 of 5 files")
        // Its banks are slow this time, so that both reports are there when they come.
        try cutOff(1, 2); var isHeld = true; let read = m.library.readBanks
        m.library.readBanks = { while isHeld { try await Task.sleep(for: .milliseconds(10)) }; return try await read($0, $1, $2) }
        m.open([gig, try wav("b.wav")]); await idle(m); XCTAssertEqual(m.notice?.title, "Opened 1 sample file and 3 sample banks")
        m.announce("Something else", ["x"]); isHeld = false; await settled { m.library.state == .ready }
        let n = try XCTUnwrap(m.notice)
        XCTAssertEqual(n.title, "Opened 2 of 4 files"); XCTAssertEqual(n.lines.count, 1, "\(n.lines)")
        XCTAssertEqual(n.earlier.map(\.title), ["Something else", first.title], "each report once"); XCTAssertEqual(n.earlier.last?.lines, first.lines)
    }
    func testNotesOnTheKeyMapAreInTheReport() async throws {
        let (m, _) = model(), gig = try set(styles: 0)
        // A key table that disagrees with the zones.
        var map = MadeUp.keyMap([.init(name: "Hit 1", id: 1 << 32 | 1)], [.init(name: "M", zones: [(0, 127, 60)])])
        let i = try XCTUnwrap(map.indices.first { $0 + 128 < map.count && map[$0..<$0 + 128].allSatisfy { $0 == 0 } }); map[i + 60] = 9
        _ = try put(map, "Gig.KST/MULTISMP/RAM.KMP")
        m.open([gig, try wav("a.wav")]); await idle(m); await settled { m.library.state == .ready }
        let notes = try XCTUnwrap(m.library.keyMap?.notes); XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(m.notice?.title, "Opened 1 sample file and 3 sample banks"); XCTAssertEqual(m.notice?.lines, notes); XCTAssertEqual(m.notice?.earlier.count, 0)
        m.notice = nil; try cutOff(2); m.open([gig, try wav("b.wav")]); await idle(m); await settled { m.library.state == .ready }
        XCTAssertEqual(m.notice?.lines.count, 2); XCTAssertEqual(m.notice?.lines.last, notes[0])
        // The Library alone says the same.
        m.notice = nil; m.open([gig]); await idle(m); await settled { m.library.state == .ready }
        XCTAssertEqual(m.notice?.title, "Opened 2 of 3 banks"); XCTAssertEqual(m.notice?.lines.last, notes[0])
    }
    func testAFileLeftOutOnPurposeIsNoFailure() async throws {
        let (m, _) = model([0, 0]), long = dir.appendingPathComponent("long.wav"), all = [try put(Self.pa5xStyle(), "g.stg"), try wav("a.wav"), long]
        try AudioFiles.wav(Zone(name: "x", sampleRate: 8000, channels: [[Float](repeating: 0.1, count: 8000 * 310)])).write(to: long)
        m.open(all); await idle(m); await idle(m)
        XCTAssertEqual(m.notice?.title, "Opened “Groove” and 1 sample file"); XCTAssertTrue(m.notice?.summary?.hasPrefix("1 of 3 files was left out.") == true, m.notice?.summary ?? "none")
        m.notice = nil; m.open([long, try put([1, 2, 3], "broken.wav")]); await idle(m); XCTAssertEqual(m.notice?.title, "No files were opened")
    }
    /// The real screens, in the usual window and in the smallest one, less the title bar.
    func testTheDetailsLeaveTheScreenBelowUsable() throws {
        let (m, _) = model(); m.endWelcome(); m.editSamples("t") { _ = $0.add([smallZone("Low E")]) }; m.selection = Set(m.current.zones.map(\.id))
        for size in [NSSize(width: 1240, height: 748), NSSize(width: 1000, height: 628)] {
            for (w, words) in [(Workspace.styles, ["Hear on chord", "Variation 2", "Click to add", "Velocity"]), (.samples, ["Multisample", "Low E", "Root key", "Peak"])] {
                m.workspace = w; m.notice = nil; m.announce("Opened 1 of 26 files", (0..<26).map { "Reason \(Character(UnicodeScalar(65 + $0)!))." }); m.showsDetails = true
                let seen = try wordsOn(ContentView().environmentObject(m), size)
                for t in ["Reason B."] + words { XCTAssertTrue(seen.contains(t), "\(w) at \(size): \(t) is not in: \(seen)") }
            }
        }
    }
    /// A scroll view that was taller than its frame covered the buttons of the workspace below.
    func testTheDetailsNeverCoverHalfARow() throws {
        let (m, _) = model()
        m.announce("Opened 1 of 90 files", (0..<30).map { "Reason \(Character(UnicodeScalar(65 + $0 % 26)!))\($0 < 26 ? "" : "x")." }); m.showsDetails = true
        var top: CGFloat = 0, inside: CGFloat = 0
        for (size, pushed) in [(NSSize(width: 1000, height: 628), false), (NSSize(width: 1000, height: 1000), true)] {
            let v = NewsArea { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { top = $0.minY; inside = $0.height } }.environmentObject(m)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: v); w.orderFrontRegardless(); defer { w.close() }
            RunLoop.main.run(until: Date() + 0.3)
            XCTAssertEqual(top, pushed ? 37 + 240 : 37, accuracy: 1); XCTAssertGreaterThanOrEqual(inside, NewsArea<Color>.least, "the workspace keeps the room it needs")
        }
        XCTAssertEqual(NewsArea<Color>.panel(20), 44); XCTAssertEqual(NewsArea<Color>.panel(900), 240)
    }
    func testNothingToOpenSaysSo() async throws {
        let (m, _) = model(); try FileManager.default.createDirectory(at: dir.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        m.open([dir.appendingPathComponent("Empty")]); await idle(m)
        XCTAssertEqual(m.notice?.title, "Nothing to open"); XCTAssertTrue(m.welcoming, "and the first screen stays")
        m.open([]); XCTAssertFalse(m.busy)
    }
    func testOnlyOneOfTwoProjectsOpensAndTheRestIsNotLost() async throws {
        let (m, _) = model()
        m.open([try project("One", "1.abench"), try project("Two", "2.abench"), try wav("extra.wav")]); await idle(m); await idle(m)
        XCTAssertEqual(m.banks[0].name, "One"); XCTAssertEqual(m.current.zones.count, 2)
        XCTAssertEqual(m.notice?.title, "Only one project was opened")
    }
    func testCancelOpensNothing() async throws {
        let (m, _) = model(); var all: [URL] = []
        for i in 0..<40 { all.append(try wav("w\(i).wav")) }
        m.open(all)
        while m.progress?.total == nil { try await Task.sleep(for: .seconds(0.005)) }
        XCTAssertEqual(m.progress?.total, 40)
        let cancel = try XCTUnwrap(m.progress?.cancel); cancel(); XCTAssertFalse(m.busy)
        await idle(m); try await Task.sleep(for: .seconds(0.5))
        XCTAssertFalse(m.hasSamples); XCTAssertFalse(m.isDirty)
        // A click on the old button must not stop the next job.
        m.open([all[0]]); cancel(); await idle(m)
        XCTAssertTrue(m.hasSamples)
    }
    func testAudioAlreadyOpenCountsAgainstTheLimit() async throws {
        let (m, _) = model()
        let z = smallZone("a", frames: 1000)
        m.editSamples("t") { b in b.zones = [z, z]; b.zones[1].id = UUID(); b.zones[1].name = "b" }
        XCTAssertEqual(m.openBytes, 4000, "shared audio counts once")
        // The file needs 8,000 frames of 4 bytes.
        m.openLimit = 4000 + 31_999
        m.open([try wav("s.wav")]); await idle(m)
        XCTAssertEqual(m.current.zones.count, 2); XCTAssertTrue(m.notice?.lines.first?.contains("with what is already open") == true, "\(m.notice?.lines ?? [])")
        m.openLimit += 1
        m.open([try wav("s.wav")]); await idle(m)
        XCTAssertEqual(m.banks.flatMap(\.zones).count, 3)
    }
    func testDropTextNamesTheResult() throws {
        let u = { (n: String) in URL(fileURLWithPath: "/x/\(n)") }
        XCTAssertEqual(FileDrop.promise([u("a.PCM")]), "Drop to show in Library")
        XCTAssertEqual(FileDrop.promise([u("a.wav")]), "Drop to open in Samples")
        XCTAssertEqual(FileDrop.promise([u("a.STG")]), "Drop to open the style")
        XCTAssertEqual(FileDrop.promise([u("a.abench"), u("b.wav")]), "Drop to open the project")
        XCTAssertNil(FileDrop.promise([u("a.pdf")]))
        XCTAssertNil(FileDrop.promise([u("a.PCG")]), "Sounds alone open nothing"); XCTAssertNil(FileDrop.promise([u("a.pdc")]))
        XCTAssertEqual(FileDrop.promise([u("a.pcg"), u("b.wav")]), "Drop to open in Samples")
        XCTAssertEqual(FileDrop.promise([try set(styles: 1).appendingPathComponent("PCM", isDirectory: true)]), "Drop to show in Library")
    }

    // MARK: Questions

    func testAFileSentDuringTheSaveQuestionWaits() async throws {
        let other = try project("Other", "o.abench")
        var names: [String] = []
        let (m, asked) = model([1, 2], during: { if names.isEmpty { $0.open([other]) }; names.append($0.banks[0].name) })
        m.editSamples("t") { $0.name = "Mine" }
        m.newProject(); await idle(m)
        XCTAssertEqual(asked().count, 2, "after Cancel the waiting file asks for itself")
        XCTAssertEqual(names, ["Mine", "Mine"]); XCTAssertEqual(m.banks[0].name, "Other")
    }
    func testAFileSentDuringTheSavePanelWaits() async throws {
        let other = try project("Other", "o.abench"), (m, _) = model(), to = dir.appendingPathComponent("mine.abench")
        m.pickSaveURL = { m.open([other]); return to }
        m.editSamples("t") { $0.name = "Mine" }
        m.save(); await idle(m); await idle(m)
        XCTAssertEqual(try Project.open(to).project.banks[0].name, "Mine"); XCTAssertEqual(m.banks[0].name, "Other")
    }
    func testAStyleWithOnlyHiddenNotesAsksBeforeItIsReplaced() async throws {
        let (m, asked) = model([1]), name = m.style.name
        m.editPart("t") { $0.bars = 1; $0.tracks[0].notes = [StyleNote(tick: 9999, length: 9, key: 40, velocity: 90)] }
        XCTAssertTrue(m.style.exportedParts.isEmpty)
        m.open([try put(Self.pa5xStyle(), "g.stg")]); await idle(m)
        XCTAssertEqual(asked().first?.buttons, ["Save", "Cancel", "Don't Save"]); XCTAssertEqual(m.style.name, name); XCTAssertTrue(m.style.hasNotes)
    }
    func testTwoCopiesOfAProjectWithoutAMarkNoticeEachOther() async throws {
        let u = try project("Old", "p.abench"), j = u.appendingPathComponent("project.json")
        try String(contentsOf: j, encoding: .utf8).replacingOccurrences(of: #""saved":"[^"]*""#, with: #""saved":null"#, options: .regularExpression).write(to: j, atomically: true, encoding: .utf8)
        let (a, askedA) = model(), (b, askedB) = model([1, 2])
        a.open([u]); b.open([u]); await idle(a); await idle(b)
        a.editSamples("t") { $0.name = "A" }; a.save(); await idle(a)
        XCTAssertEqual(askedA().count, 0, "the first save of an old project needs no question")
        a.editSamples("t") { $0.name = "A2" }; a.save(); await idle(a); XCTAssertEqual(askedA().count, 0)
        b.editSamples("t") { $0.name = "B" }; b.save(); await idle(b)
        XCTAssertEqual(askedB().first?.buttons, ["Save As…", "Cancel", "Replace"])
        XCTAssertEqual(try Project.open(u).project.banks[0].name, "A2"); XCTAssertTrue(b.isDirty)
        b.save(); await idle(b)
        XCTAssertEqual(try Project.open(u).project.banks[0].name, "B", "Replace does replace")
    }
    func testAFailedSaveInterruptsAndOffersAnotherPlace() async throws {
        let good = dir.appendingPathComponent("good.abench"), (m, asked) = model([0]), locked = dir.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        var places = [locked.appendingPathComponent("x.abench"), good]
        m.pickSaveURL = { places.removeFirst() }
        m.editSamples("t") { $0.name = "Mine" }
        var ok: Bool?
        m.save { ok = $0 }; await idle(m); await idle(m)
        XCTAssertEqual(asked().first?.title, "The project could not be saved"); XCTAssertEqual(ok, true); XCTAssertEqual(m.projectURL, good); XCTAssertFalse(m.isDirty)
    }

    // MARK: Recovery

    func testADamagedRecoveryIsOfferedOnce() async throws {
        let f = dir.appendingPathComponent("Recovery/dead"); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        let u = f.appendingPathComponent("Recovery.abench")
        try Project(banks: [Multisample(name: "Work", zones: [smallZone("a", frames: 3000), smallZone("b")])], style: .template(), model: .pa5x).save(to: u)
        let audio = u.appendingPathComponent("Audio"); try FileManager.default.removeItem(at: audio.appendingPathComponent(try FileManager.default.contentsOfDirectory(atPath: audio.path)[0]))
        let (m, asked) = model([0])
        m.offerRecovery(); try await written(m)
        XCTAssertEqual(m.current.zones.count, 1); XCTAssertTrue(m.isDirty); XCTAssertNil(m.projectURL)
        let kept = try XCTUnwrap(m.notice?.reveal); XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path)); XCTAssertTrue(m.notice?.isWarning == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: m.recovery!.url.path), "what was read has a safety copy at once")
        m.offerRecovery(); XCTAssertEqual(asked().count, 1)
    }
    func testNoSafetyCopyIsSaid() async throws {
        // The app's folder cannot be made where a file is.
        let u = try put([1], "blocked"); setenv("BENCH_SNAPSHOT", u.path, 1)
        let m = AppModel(); m.editSamples("t") { $0.name = "x" }
        m.checkSafety()
        XCTAssertEqual(m.notice?.title, "Safety copies can't be kept")
        // A folder that goes read-only later is noticed by the second failed copy.
        setenv("BENCH_SNAPSHOT", dir.path, 1)
        let n = AppModel(); n.editSamples("t") { _ = $0.add([smallZone("a")]) }
        n.checkSafety(); XCTAssertNil(n.notice)
        let home = n.recovery!.url.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.path); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path) }
        n.autosaveNow(); try await written(n); XCTAssertNil(n.notice, "once may be bad luck")
        n.autosaveNow(); try await written(n); XCTAssertEqual(n.notice?.title, "Safety copies can't be kept")
    }

    func testTheSafetyWarningOutlivesTheProjectThatStartedTheApp() async throws {
        let p = try project("Mine", "p.abench"), u = try put([1], "blocked"); setenv("BENCH_SNAPSHOT", u.path, 1)
        let (m, _) = model(), title = "Safety copies can't be kept"
        // As at a start by a double click: the check comes first, then the waiting file.
        m.checkSafety(); m.open([p]); await idle(m)
        XCTAssertEqual(m.banks[0].name, "Mine"); XCTAssertEqual(m.notice?.title, title)
        func tick() async { m.autosaveNow(); try? await written(m) }
        m.notice = nil; await tick(); XCTAssertNil(m.notice, "there is nothing to lose yet")
        m.editSamples("t") { $0.name = "x" }; await tick(); XCTAssertEqual(m.notice?.title, title)
        m.notice = nil; m.editSamples("t") { $0.name = "y" }; await tick(); XCTAssertNil(m.notice, "once is enough")
    }
    /// Until the safety copy is written or has failed, however busy the Mac is.
    private func written(_ m: AppModel) async throws {
        let end = Date() + 30
        while m.autosaving, Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(m.autosaving)
    }
    /// BENCH_COPY_MB=<megabytes of 32-bit audio> prints what a safety copy costs in a project of that size.
    func testWhatASafetyCopyCosts() async throws {
        guard let mb = ProcessInfo.processInfo.environment["BENCH_COPY_MB"].flatMap(Int.init) else { throw XCTSkip("needs BENCH_COPY_MB") }
        let (m, _) = model(), each = 1 << 18
        let zones = (0..<mb).map { i in Zone(name: "s\(i)", sampleRate: 44100, channels: [(0..<each).map { Float(($0 &* 7919 &+ i &* 31) % 4001 - 2000) / 32768 }]) }
        m.editBanks("t") { $0 = [Multisample(name: "a", zones: zones)] }
        func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        for what in ["first copy", "copy after one edit", "copy after another", "one more"] {
            m.editSamples("t") { $0.zones[3].root += 1 }
            let c = cpu(), t = Date(); m.autosaveNow(); let main = -t.timeIntervalSinceNow
            var worst = 0.0
            while m.autosaving { let a = Date(); try await Task.sleep(for: .milliseconds(2)); m.editSamples("drag", merge: "x") { $0.zones[5].tune = ($0.zones[5].tune + 1) % 50 }; worst = max(worst, -a.timeIntervalSinceNow - 0.002) }
            print(String(format: "MEASURE \(mb) MB, \(what): main thread %.1f ms, whole copy %.2f s, processor %.2f s, longest wait of an edit meanwhile %.0f ms", main * 1000, -t.timeIntervalSinceNow, cpu() - c, worst * 1000))
        }
    }
    /// The copy once came only every 30 seconds, so a crash could cost that much work.
    func testACopyFollowsSoonAfterAnEdit() async throws {
        let (m, _) = model()
        func name() -> String? { (try? Project.open(m.recovery!.url))?.project.banks[0].name }
        func wait(for want: String) async throws { let end = Date() + 20; while name() != want, Date() < end { try await Task.sleep(for: .milliseconds(20)) }; XCTAssertEqual(name(), want) }
        m.editSamples("t") { $0.name = "Before" }
        XCTAssertNil(m.copyDelay, "nothing is copied before the app has started")
        m.copyDelay = 0.2
        m.editSamples("t") { $0.name = "One" }; try await wait(for: "One")
        // An edit made while a copy is being written gets the next one, undo counts as an edit, and so does the keyboard.
        m.editSamples("t") { $0.name = "Two" }; m.autosaveNow(); m.editSamples("t") { $0.name = "Three" }; try await wait(for: "Three")
        m.undo(); try await wait(for: "Two")
        m.choose(.pa700); let end = Date() + 20
        while (try? Project.open(m.recovery!.url))?.project.model != .pa700, Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(try Project.open(m.recovery!.url).project.model, .pa700)
        // While someone keeps editing it waits.
        try await written(m); m.copyDelay = 5; m.editSamples("t") { $0.name = "Late" }; try await Task.sleep(for: .seconds(0.3)); XCTAssertFalse(m.autosaving); XCTAssertEqual(name(), "Two")
    }
    func testFailedCopiesCountWhileSomeoneKeepsEditing() async throws {
        let (m, _) = model(); m.editSamples("t") { _ = $0.add([smallZone("a")]) }
        let home = m.recovery!.url.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.path); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path) }
        for i in 0..<2 {
            XCTAssertNil(m.notice)
            m.autosaveNow(); m.editSamples("t") { $0.name = "n\(i)" }; try await written(m)
        }
        XCTAssertEqual(m.notice?.title, "Safety copies can't be kept")
    }
    func testACopyDroppedBySavingIsNoFailure() async throws {
        let (m, _) = model(), to = dir.appendingPathComponent("s.abench"); m.pickSaveURL = { to }
        for i in 0..<4 {
            m.editSamples("t") { $0.zones = [smallZone("a\(i)", frames: 300_000)] }
            m.autosaveNow(); m.save(); await idle(m); try await Task.sleep(for: .seconds(0.2))
            m.editSamples("t") { $0.name = "n\(i)" }
        }
        XCTAssertNil(m.notice)
    }
    func testUnitTestsNeverUseTheRealFolder() throws {
        unsetenv("BENCH_SNAPSHOT"); defer { setenv("BENCH_SNAPSHOT", dir.path, 1) }
        let u = try XCTUnwrap(AppModel().recovery?.url.path)
        XCTAssertFalse(u.contains("Application Support"), u)
    }

    // MARK: Undo memory

    /// Old steps that share their audio go together, and counting them again for each took seconds.
    func testForgettingManyStepsIsQuick() {
        let (m, _) = model()
        m.editSamples("t") { $0.zones = (0..<1000).map { smallZone("s\($0)", frames: 16) } }
        for i in 0..<197 { m.editSamples("Rename") { $0.zones[0].name = "n\(i)" } }
        m.historyLimit = 1000 * 16 * 4
        let t = Date()
        for k in 1...2 { m.editSamples("t") { b in for i in b.zones.indices { b.zones[i].channels = [[Float](repeating: 0.1 * Float(k), count: 16)] } } }
        let s = Date().timeIntervalSince(t)
        print("TRIM \(s) s"); XCTAssertLessThan(s, 4); XCTAssertLessThanOrEqual(m.historyBytes, m.historyLimit)
        m.undo(); XCTAssertEqual(m.current.zones[0].channels[0][1], 0.1); XCTAssertFalse(m.canUndo, "the 198 older steps are gone")
    }

    func testUndoAndRedoShareOneLimit() throws {
        let (m, _) = model(), frames = 1000
        m.historyLimit = 5 * frames * 4
        for i in 0..<20 { m.editSamples("t") { $0.zones = [smallZone("z\(i)", frames: frames)] } }
        XCTAssertEqual(m.historyBytes, 5 * frames * 4); XCTAssertEqual(m.current.zones[0].name, "z19")
        var back = 0
        while m.canUndo { m.undo(); back += 1; XCTAssertLessThanOrEqual(m.historyBytes, 5 * frames * 4) }
        XCTAssertEqual(back, 5); XCTAssertEqual(m.current.zones[0].name, "z14")
        while m.canRedo { m.redo(); XCTAssertLessThanOrEqual(m.historyBytes, 5 * frames * 4) }
        XCTAssertEqual(m.current.zones[0].name, "z19")
        // A step larger than the limit can still be taken back and repeated.
        m.historyLimit = 10
        m.editSamples("t") { $0.zones = [smallZone("big", frames: frames)] }
        m.undo(); XCTAssertEqual(m.current.zones[0].name, "z19"); m.redo(); XCTAssertEqual(m.current.zones[0].name, "big")
    }
    func testFieldEditsKeepAllTheirSteps() {
        let (m, _) = model(); m.historyLimit = 10
        m.editSamples("t") { $0.zones = [smallZone("a", frames: 1000)] }
        for i in 1...50 { m.editSamples("Rename") { $0.zones[0].name = "n\(i)" } }
        for i in (1..<50).reversed() { m.undo(); XCTAssertEqual(m.current.zones[0].name, "n\(i)") }
    }
    /// BENCH_BIG=1 in a release build: 200 field edits with 1 GB of audio open.
    func testManyFieldEditsWithAGigabyteOpen() throws {
        guard ProcessInfo.processInfo.environment["BENCH_BIG"] != nil else { throw XCTSkip("needs BENCH_BIG") }
        let (m, _) = model()
        m.editSamples("t") { b in b.zones = (0..<1000).map { i in Zone(name: "s\(i)", sampleRate: 44100, channels: [[Float](repeating: Float(i), count: 250_000)]) } }
        XCTAssertEqual(m.openBytes, 1_000_000_000)
        let ids = m.current.zones.map(\.id), t = Date()
        for i in 0..<200 { m.editZones([ids[i]], "Change Root") { $0.root = i % 100 } }
        let s = Date().timeIntervalSince(t)
        print("BIG 200 edits \(s) s"); XCTAssertLessThan(s, 1)
        m.undo(); XCTAssertTrue(m.canRedo)
    }

    // MARK: From the Library

    func fresh(_ n: Int, detected: Bool = true) -> [Zone] {
        (0..<n).map { i in var z = Zone(name: "r\(i)", sampleRate: 44100, channels: [(0..<400).map { Float(sin(Double($0) * 0.05)) * 0.4 }]); z.rootFromFile = detected; z.root = 30 + i % 60; return z }
    }
    func testAddingIsOneUndoStep() async {
        let (m, _) = model(); m.workspace = .library
        m.addFromLibrary(fresh(5), .init(place: .newMultisample, name: "Oud"))
        XCTAssertEqual(m.workspace, .samples); XCTAssertEqual(m.banks.map(\.name), ["Oud"]); XCTAssertEqual(m.current.zones.count, 5)
        XCTAssertEqual(m.selection, [m.current.zones[0].id], "typing must not change all five"); XCTAssertEqual(m.newIDs, Set(m.current.zones.map(\.id)), "one command selects them all")
        XCTAssertEqual(m.undoTitle, "Undo Add from Library"); XCTAssertEqual(Set(m.current.zones.map(\.low)).count, 5, "each root has keys of its own")
        m.addFromLibrary(fresh(3), .init(place: .newDrumKit, name: "Kit"))
        XCTAssertEqual(m.current.zones.map(\.low), [36, 37, 38]); XCTAssertEqual(m.current.zones.map(\.high), [36, 37, 38])
        m.bank = 0; m.addFromLibrary(fresh(1), .init(place: .currentMultisample, name: ""))
        XCTAssertEqual(m.banks[0].zones.count, 6); XCTAssertEqual(Set(m.banks.flatMap(\.zones).map(\.id)).count, 9)
        for _ in 0..<3 { m.undo() }
        XCTAssertFalse(m.canUndo); XCTAssertFalse(m.hasSamples)
        m.addFromLibrary([], .init(place: .newDrumKit, name: "x")); XCTAssertFalse(m.canUndo)
    }
    func testManyRecordingsAskFirst() async {
        let (m, asked) = model([1, 0, 0, 0])
        m.addFromLibrary(fresh(300), .init(place: .newMultisample, name: "Lots")); XCTAssertFalse(m.hasSamples, "Cancel adds nothing"); XCTAssertFalse(m.isDirty)
        m.addFromLibrary(fresh(300), .init(place: .newMultisample, name: "Lots"))
        XCTAssertEqual(asked().last?.title, "Make 3 multisamples?"); XCTAssertEqual(asked().last?.buttons, ["Make 3", "Cancel"])
        XCTAssertEqual(m.banks.map(\.name), ["Lots", "Lots 2", "Lots 3"]); XCTAssertEqual(m.banks.map(\.zones.count), [128, 128, 44])
        m.undo(); XCTAssertFalse(m.canUndo)
        m.addFromLibrary(fresh(200), .init(place: .newDrumKit, name: "Hits")); XCTAssertEqual(m.banks.map(\.zones.count), [128, 72])
        m.bank = 1; m.addFromLibrary(fresh(100), .init(place: .currentMultisample, name: ""))
        XCTAssertEqual(m.banks.flatMap(\.zones).count, 300, "nothing chosen is lost"); XCTAssertLessThanOrEqual(m.banks[1].zones.count, 128)
    }
    func testAKeyMapSurvives() async {
        let (m, _) = model(); var z = fresh(176)
        for i in z.indices { z[i].low = i % 88; z[i].high = i % 88; z[i].root = i % 88; z[i].velLow = i < 88 ? 1 : 64; z[i].velHigh = i < 88 ? 63 : 127 }
        m.addFromLibrary(z, .init(place: .newMultisample, name: "Piano"))
        XCTAssertEqual(m.banks.count, 1); XCTAssertEqual(m.current.zones.map(\.low), z.map(\.low)); XCTAssertEqual(m.current.zones.map(\.velHigh), z.map(\.velHigh))
    }
    /// The Library lays drum hits out in parts of 128 and sends them as one list.
    func testSeveralKeyMapsInOneListAskAndStayApart() async {
        func hits(_ n: Int) -> [Zone] {
            stride(from: 0, to: n, by: 128).flatMap { a -> [Zone] in var m = Multisample(name: "", zones: fresh(min(128, n - a), detected: false)); m.mapDrums(); return m.zones }
        }
        let (m, asked) = model([1, 0, 0]), z = hits(200)
        m.addFromLibrary(z, .init(place: .newDrumKit, name: "Kit")); XCTAssertFalse(m.hasSamples)
        m.addFromLibrary(z, .init(place: .newDrumKit, name: "Kit"))
        XCTAssertEqual(asked().last?.title, "Make 2 multisamples?"); XCTAssertEqual(asked().last?.text, "A multisample holds up to 128 recordings, and you chose 200.")
        XCTAssertEqual(m.banks.map(\.name), ["Kit", "Kit 2"]); XCTAssertEqual(m.banks.map(\.zones.count), [128, 72]); XCTAssertEqual(m.banks.flatMap(\.zones).map(\.low), z.map(\.low))
        for b in m.banks { XCTAssertEqual(Set(b.zones.map(\.low)).count, b.zones.count, "no key plays two recordings") }
        m.undo(); XCTAssertFalse(m.canUndo)
        m.addFromLibrary(z, .init(place: .currentMultisample, name: "")); XCTAssertEqual(m.banks.map(\.zones.count), [128, 72])
        // One key too many for a melodic map: the last part is a single zone over the whole keyboard.
        var a = Multisample(name: "", zones: fresh(128)); a.autoMap()
        let (n, _) = model([0])
        n.addFromLibrary(a.zones + fresh(1), .init(place: .newMultisample, name: "Long")); XCTAssertEqual(n.banks.map(\.zones.count), [128, 1])
    }
    func testAHalfGivenKeyMapIsMadeAnew() async {
        let (m, _) = model(); var z = fresh(6); z[2].low = 30; z[2].high = 40
        m.addFromLibrary(z, .init(place: .newMultisample, name: "Mix"))
        XCTAssertEqual(m.banks.count, 1); XCTAssertEqual(Set(m.current.zones.map(\.low)).count, 6)
        XCTAssertTrue(m.current.isAutoMapped)
    }
    func testAKeyMapKeepsItsLayersBesideOtherSamples() async {
        func layers() -> [Zone] {
            var z = fresh(4)
            for i in z.indices { z[i].low = 40 + i % 2; z[i].high = z[i].low; z[i].root = z[i].low; z[i].velLow = i < 2 ? 1 : 64; z[i].velHigh = i < 2 ? 63 : 127 }
            return z
        }
        func keys(_ z: some Sequence<Zone>) -> [[Int]] { z.map { [$0.low, $0.high, $0.velLow, $0.velHigh] } }
        // Free keys: they go in as they are.
        let (m, _) = model(); m.editSamples("t") { $0.name = "Base"; $0.zones = fresh(1); $0.zones[0].high = 35 }
        m.addFromLibrary(layers(), .init(place: .currentMultisample, name: "Oud"))
        XCTAssertEqual(m.banks.count, 1); XCTAssertEqual(keys(m.current.zones.dropFirst()), keys(layers())); XCTAssertNil(m.notice)
        // Taken keys: the group stays whole in a multisample of its own, and the old map stays as it is.
        let (n, _) = model(); n.editSamples("t") { $0.name = "Base"; $0.zones = fresh(2); $0.autoMap() }
        let before = n.current
        n.addFromLibrary(layers(), .init(place: .currentMultisample, name: "Oud"))
        XCTAssertEqual(n.banks.map(\.name), ["Base", "Oud"]); XCTAssertEqual(n.banks[0], before); XCTAssertEqual(n.bank, 1); XCTAssertEqual(keys(n.current.zones), keys(layers()))
        XCTAssertEqual(n.notice?.lines.first, "“Base” already uses some of the same keys. The 4 recordings kept their own keys in “Oud”.")
        // Keys that the Library only suggested give way, so that adding to a mapped instrument still adds to it.
        var new = Multisample(name: "", zones: fresh(3)); for i in 0..<3 { new.zones[i].root = 70 + i * 5 }; new.autoMap()
        n.bank = 0; n.addFromLibrary(new.zones, .init(place: .currentMultisample, name: ""))
        XCTAssertEqual(n.banks[0].zones.count, 5); XCTAssertTrue(n.banks[0].isAutoMapped)
        // Two drum hits join a kit on its next free keys.
        var kit = Multisample(name: "Kit", zones: fresh(3, detected: false)), more = Multisample(name: "", zones: fresh(2, detected: false)); kit.mapDrums(); more.mapDrums()
        let (d, _) = model(); d.editSamples("t") { $0 = kit }
        d.addFromLibrary(more.zones, .init(place: .currentMultisample, name: "")); XCTAssertEqual(d.current.zones.map(\.low), [36, 37, 38, 39, 40])
    }
    func testPitchIsFoundForRecordingsThatBringNone() async {
        let (m, _) = model()
        let z = [220.0, 440].map { hz in Zone(name: "\(hz)", sampleRate: 44100, channels: [(0..<30000).map { Float(sin(Double($0) / 44100 * hz * 2 * .pi)) * 0.4 }]) }
        m.addFromLibrary(z, .init(place: .newMultisample, name: "Sine")); XCTAssertTrue(m.busy); await idle(m)
        XCTAssertEqual(m.current.zones.map(\.root).sorted(), [57, 69])
    }
    func testTooMuchAudioIsRefused() async {
        let (m, _) = model(), long = [Float](repeating: 0, count: 130_000_000)
        m.addFromLibrary([Zone(name: "a", sampleRate: 44100, channels: [long, long])], .init(place: .newMultisample, name: "x"))
        XCTAssertFalse(m.hasSamples); XCTAssertEqual(m.notice?.title, "Too much audio for one multisample")
    }

    // MARK: Messages and settings

    func testLinesWithOneCauseBecomeOne() {
        let l = (1...322).map { "RAM\($0).PCM: \($0 * 3) recordings could not be read." } + ["“A” has no clear pitch.", "“B” has no clear pitch.", "Something else."]
        let c = AppModel.Cause.group(l)
        XCTAssertEqual(c.map(\.lines.count), [322, 2, 1]); XCTAssertEqual(c.flatMap(\.lines).count, l.count, "every line is still there")
        XCTAssertEqual(c[1].text, "“…” has no clear pitch."); XCTAssertEqual(c[2].text, "Something else.")
        XCTAssertEqual(AppModel.Cause.group(["a.wav: The file is damaged."]).map(\.text), ["a.wav: The file is damaged."])
        XCTAssertEqual(AppModel.Cause.group((1...3).map { "“a\($0).wav” is not audio that macOS can read." } + ["“a.sf2” is empty (0 bytes).", "“b.sf2” is empty (0 bytes)."] + ["c.wav: The file is damaged.", "“d.wav”: The file is damaged."]).map(\.title),
                       ["3 files are not audio that macOS can read.", "2 files are empty (0 bytes).", "2 files: The file is damaged."])
    }
    func testNewsKeepsUnreadWarnings() {
        let (m, _) = model()
        m.announce("Done"); XCTAssertEqual(m.notice?.isWarning, false)
        m.announce("Odd", ["x"]); XCTAssertEqual(m.notice?.isWarning, true); XCTAssertEqual(m.notice?.earlier.count, 0, "plain good news may go")
        m.showsDetails = true
        m.announce("Exported", ["1. Copy it.", "2. Load it."], reveal: dir)
        XCTAssertEqual(m.notice?.isWarning, false); XCTAssertEqual(m.notice?.areSteps, true); XCTAssertEqual(m.notice?.earlier.map(\.title), ["Odd"]); XCTAssertFalse(m.showsDetails)
        for i in 0..<8 { m.announce("w\(i)", ["y"]) }
        XCTAssertEqual(m.notice?.earlier.count, 8); XCTAssertEqual(m.notice?.older, 0)
        for i in 8..<30 { m.announce("w\(i)", ["y"]) }
        XCTAssertEqual(m.notice?.earlier.count, AppModel.earlierLimit); XCTAssertEqual(m.notice?.older, 30 - AppModel.earlierLimit, "what is dropped is counted"); XCTAssertTrue(m.notice?.earlier.allSatisfy { $0.earlier.isEmpty } == true)
        m.newProject(); XCTAssertEqual(m.notice?.title, "w29", "a new project does not hide them")
    }
    func testAButtonInTheBarLeavesTheWarnings() {
        let (m, _) = model(); var pressed = 0
        let act = AppModel.Notice.Action(title: "Show Samples") { pressed += 1 }
        m.announce("Opened 1 of 2 files", ["bad.wav is not audio that macOS can read."], warning: true, action: act)
        m.act(on: m.notice!)
        XCTAssertEqual(pressed, 1); XCTAssertEqual(m.notice?.lines.count, 1); XCTAssertNil(m.notice?.action, "it is done")
        // Good news goes, and shows the warning that it covered.
        m.announce("Opened “Waltz”", ["The set also holds 3 sample banks."], warning: false, action: act)
        m.act(on: m.notice!); XCTAssertEqual(pressed, 2); XCTAssertEqual(m.notice?.title, "Opened 1 of 2 files")
        // The button of an earlier message leaves the newest one.
        m.announce("Opened “Tango”", ["x"], action: act); m.announce("Exported", ["1. Copy it."], reveal: dir)
        m.act(on: m.notice!.earlier[0]); XCTAssertEqual(pressed, 3); XCTAssertEqual(m.notice?.title, "Exported"); XCTAssertEqual(m.notice?.earlier.map(\.title), ["Opened “Tango”", "Opened 1 of 2 files"]); XCTAssertNil(m.notice?.earlier[0].action)
        m.notice = nil; m.announce("Opened “Polka”", [], action: act); m.act(on: m.notice!); XCTAssertNil(m.notice)
    }
    func testTheFirstScreenKnowsWhetherSomethingIsOpen() {
        let (m, _) = model(); XCTAssertFalse(m.hasWork)
        m.editSamples("t") { $0.name = "MyWork" }; m.showWelcome(); XCTAssertTrue(m.hasWork)
        m.endWelcome(); XCTAssertEqual(m.banks[0].name, "MyWork")
    }
    func testKeysPlayedInTheLibraryReachNothingBehindIt() {
        let (m, _) = model(); m.workspace = .library
        m.midiNote(60, 100); XCTAssertTrue(m.heldKeys.isEmpty); m.midiNote(60, 0)
        m.workspace = .styles; m.midiNote(62, 100); XCTAssertEqual(m.heldKeys, [62])
        m.workspace = .library; m.midiNote(62, 0); XCTAssertTrue(m.heldKeys.isEmpty, "a key pressed before is still let go")
    }
    func testTheFirstStartAsksOnce() {
        let a = AppModel(); XCTAssertTrue(a.welcoming); XCTAssertEqual(a.keyboard, .pa5x); XCTAssertEqual(KeyboardModel.allCases.first, .pa5x)
        a.choose(.pa700); XCTAssertFalse(a.isDirty); a.workspace = .styles; XCTAssertFalse(a.welcoming)
        a.midiOn = false
        let b = AppModel(); XCTAssertFalse(b.welcoming); XCTAssertEqual(b.keyboard, .pa700); XCTAssertFalse(b.midiOn)
        b.midiNote(60, 100); XCTAssertTrue(b.heldKeys.isEmpty)
        XCTAssertNotEqual(UserDefaults.standard.string(forKey: "keyboard"), "Pa700", "a test must not change the person's own settings")
    }
    func testOneSilentChordVariationIsNotWritten() async throws {
        let (m, _) = model(), out = dir.appendingPathComponent("v.mid"); m.workspace = .styles
        m.pickPartURL = { out }
        m.editPart("t") { $0.bars = 1; $0.tracks[0].notes = [StyleNote(tick: 9999, length: 9, key: 40, velocity: 90)] }
        m.exportPart()
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path)); XCTAssertEqual(m.notice?.isWarning, true)
        m.editPart("t") { $0.tracks[0].notes.append(StyleNote(tick: 0, length: 9, key: 40, velocity: 90)) }
        m.exportPart()
        // The steps say that a Pa5X takes the volume from this file, so it must be in there.
        let volumes = try MIDIFile(Data(contentsOf: out)).events.filter { if case let .channel(s, 7, _) = $0.kind { return s & 0xF0 == 0xB0 }; return false }
        XCTAssertEqual(m.keyboard, .pa5x); XCTAssertEqual(volumes.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path)); XCTAssertTrue(m.notice?.lines.first?.hasPrefix("1 note ") == true, "\(m.notice?.lines ?? [])")
    }
    func testSectionAndTransposeCommands() {
        let (m, _) = model(); m.workspace = .styles
        m.select(PartID(.variation, 1, 5)); m.stepSection(-1); XCTAssertEqual(m.part, PartID(.variation, 1, 5))
        for _ in 0..<40 { m.stepSection(1) }
        XCTAssertEqual(m.part.element, PartID.Element.allCases.last); XCTAssertLessThanOrEqual(m.part.cv, m.part.element.chordVariations)
        m.select(PartID(.variation, 1)); m.editPart("t") { $0.tracks[m.track.rawValue].notes = [StyleNote(tick: 0, length: 9, key: 127, velocity: 90), StyleNote(tick: 0, length: 9, key: 40, velocity: 90)] }
        m.transposeTrack(1); XCTAssertEqual(m.cv?.tracks[m.track.rawValue].notes.map(\.key), [127, 40])
        m.transposeTrack(-1); XCTAssertEqual(m.cv?.tracks[m.track.rawValue].notes.map(\.key), [126, 39])
    }
}
