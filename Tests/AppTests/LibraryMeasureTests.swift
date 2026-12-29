@testable import ArrangerBench
@testable import BenchCore
import SwiftUI
import XCTest

/// Slow or private measurements, each run only when asked for by an environment variable. They print numbers, never names.
@MainActor final class LibraryMeasureTests: XCTestCase {
    private var dir: URL!
    private let env = ProcessInfo.processInfo.environment
    /// Test groups run side by side and share the standard settings.
    private let settings = UserDefaults(suiteName: FileManager.default.temporaryDirectory.appendingPathComponent("library-settings-\(UUID().uuidString)").path)!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("measure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for k in ["NSTableView Columns v3 library", "NSTableView Sort Ordering v2 library"] { UserDefaults.standard.removeObject(forKey: k) }
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    private func model() -> LibraryModel { let l = LibraryModel(auditioner: Auditioner(silent: true), defaults: settings); l.cacheFile = nil; return l }
    private func until(_ s: Double = 60, _ ok: () -> Bool) async { let end = Date().addingTimeInterval(s); while !ok() { guard Date() < end else { return XCTFail("too slow") }; try? await Task.sleep(for: .milliseconds(3)) } }
    private func times(_ what: String, _ n: Int, limit: Double, _ w: NSWindow, _ f: (Int) -> Void) {
        var t = (0..<n).map { i in autoreleasepool { let a = ContinuousClock.now; f(i); settle(w); return milliseconds(.now - a) } }
        t.sort()
        print("MEASURE \(what): median \(String(format: "%.1f", t[n / 2])) ms, 95% \(String(format: "%.1f", t[n * 95 / 100])) ms, worst \(String(format: "%.1f", t[n - 1])) ms")
        XCTAssertLessThan(t[n * 95 / 100], limit, what)
    }

    /// LIBRARY_MEASURE=1, release build. The whole screen with 40,000 rows and 300 groups.
    func testFortyThousandRows() async throws {
        guard env["LIBRARY_MEASURE"] != nil else { throw XCTSkip("needs LIBRARY_MEASURE") }
        let before = footprint(), l = model(), (r, b) = MadeUp.rows(40_000)
        l.playOnSelect = false
        let w = offscreen(NSSize(width: 1240, height: 760), LibraryView(library: l)); defer { w.close() }
        l.open({ var f = KorgFolder(); f.banks = [URL(fileURLWithPath: "/nowhere/x/RAM01.PCM")]; return f }(), title: "Made up"); l.close()
        let a = ContinuousClock.now; l.install(r, b); settle(w)
        print("MEASURE first display \(milliseconds(.now - a)) ms")
        times("search on and off", 11, limit: 100, w) { l.search = $0 % 2 == 0 ? "piano soft" : "" }
        times("search, one letter", 11, limit: 100, w) { l.search = $0 % 2 == 0 ? "a" : "" }
        l.search = ""
        times("filter by loop", 11, limit: 100, w) { l.filter.loop = $0 % 2 == 0 ? .yes : .any }
        times("filter by length", 11, limit: 100, w) { l.filter.lengths = $0 % 2 == 0 ? [.short, .medium] : [] }
        l.filter = LibraryFilter(); settle(w); XCTAssertEqual(l.shownCount, 40_000)
        print("MEASURE memory so far \((footprint() - before) >> 20) MB more")
        for c in LibraryColumn.allCases where c != .wave { times("sort by \(c.rawValue)", 7, limit: 100, w) { l.sort = (c, $0 % 2 == 0) } }
        l.sort = nil
        times("choose a group", 7, limit: 100, w) { l.side.places = [.group("g\($0)")] }
        times("choose all banks", 7, limit: 100, w) { l.side.places = $0 % 2 == 0 ? Set((0..<229).map(LibraryPlace.bank)) : [.all] }
        l.side.places = [.all]; settle(w)
        l.list.table.selectRowIndexes([999], byExtendingSelection: false); settle(w)
        times("move one row", 200, limit: 10, w) { l.list.table.selectRowIndexes([1000 + $0], byExtendingSelection: false); l.list.table.scrollRowToVisible(1000 + $0) }
        times("select all, select none", 10, limit: 100, w) { if $0 % 2 == 0 { l.list.table.selectAll(nil) } else { l.list.table.deselectAll(nil) } }
        l.list.table.selectAll(nil)
        times("sort with all selected", 6, limit: 100, w) { l.sort = (.length, $0 % 2 == 0) }
        XCTAssertEqual(l.chosenCount, 40_000)
        print("MEASURE memory \((footprint() - before) >> 20) MB more")
    }

    /// LIBRARY_MEASURE=1: from the choice of a row to its audio in the engine.
    func testDelayBeforeTheSound() async throws {
        guard env["LIBRARY_MEASURE"] != nil else { throw XCTSkip("needs LIBRARY_MEASURE") }
        let f = try MadeUp.folder(dir, (0..<4).map { b in (0..<100).map { .init(name: "S\(b) \($0)", frames: $0 % 10 == 0 ? 900_000 : 60_000) } })
        let l = model(); l.playOnSelect = true
        l.open(f, title: "Set"); await until { l.state == .ready }
        try await delays(l, "made-up banks", stride(from: 0, to: 400, by: 7).map { $0 })
        l.close()
    }
    /// The rows are far apart, so nothing has been read ahead.
    private func delays(_ l: LibraryModel, _ what: String, _ at: [Int]) async throws {
        var t: [Double] = []
        for x in at {
            // The second look makes the list shorter meanwhile.
            let i = x % l.shown.count, r = l.rows.catalog.recordings[Int(l.shown[i])]
            guard !r.isCompressed else { continue }
            let a = ContinuousClock.now
            l.listen(to: l.shown[i], play: true)
            await until { l.isPlaying || l.focus?.problem != nil }
            guard l.focus?.problem == nil else { continue }
            // The voice has the audio once the engine's queue has run.
            _ = try l.auditioner.output.render(64)
            t.append(milliseconds(.now - a))
        }
        t.sort()
        print("MEASURE delay, \(what), \(t.count) recordings: median \(String(format: "%.1f", t[t.count / 2])) ms, 95% \(String(format: "%.1f", t[t.count * 95 / 100])) ms, worst \(String(format: "%.1f", t.last!)) ms")
        XCTAssertLessThan(t[t.count * 95 / 100], 50)
    }

    /// BENCH_BANKS=<folder of PCM banks>: the real thing.
    func testTheOwnersFolder() async throws {
        guard let path = env["BENCH_BANKS"] else { throw XCTSkip("needs BENCH_BANKS") }
        var f = KorgFolder()
        f.banks = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }
        let base = footprint(), l = model(); l.playOnSelect = true
        var messages: [(String, [String])] = []; l.onMessage = { messages.append(($0, $1)); _ = $2 }
        let w = offscreen(NSSize(width: 1240, height: 760), LibraryView(library: l)); defer { w.close() }
        settle(w)
        let a = ContinuousClock.now
        l.open(f, title: "Folder")
        await until { l.shownCount > 0 }; let first = milliseconds(.now - a)
        settle(w); let drawn = milliseconds(.now - a)
        await until(120) { l.state == .ready }; let ready = milliseconds(.now - a)
        print("MEASURE folder: first rows \(Int(first)) ms (drawn \(Int(drawn)) ms), all headers \(Int(ready)) ms, \(l.library!.count) samples, \(l.rows.count) rows, \(l.rows.catalog.groups.count) groups, messages \(messages.count)")
        XCTAssertLessThan(first, 1000)
        let n = l.shownCount, opened = footprint()
        try await delays(l, "the folder", (0..<150).map { ($0 * 7919 + 13) % n })
        // Browse: page through the list, then walk along rows as with a held key.
        var most = 0; let played = footprint()
        for i in 0..<120 { autoreleasepool { l.list.table.scrollRowToVisible((i * 1013) % n); settle(w) }; try await Task.sleep(for: .milliseconds(120)); most = max(most, footprint()) }
        for i in 0..<300 { autoreleasepool { l.list.table.selectRowIndexes([5000 + i], byExtendingSelection: false); l.list.table.scrollRowToVisible(5000 + i); settle(w) }; try await Task.sleep(for: .milliseconds(20)); most = max(most, footprint()) }
        print("MEASURE browsing: most memory \(most >> 20) MB, of which \(base >> 20) MB before the library, \(opened >> 20) MB once open, \(played >> 20) MB after the listening; \(l.outlines.count) waveforms; second look \(l.side.work.map { "\($0.text) \($0.done)/\($0.total)" } ?? "done")")
        XCTAssertLessThan(most, 300 << 20)
        if let s = env["BENCH_SECOND"].flatMap(Double.init) {
            let t = ContinuousClock.now
            while l.side.work != nil, milliseconds(.now - t) < s * 1000 { try await Task.sleep(for: .milliseconds(200)); most = max(most, footprint()) }
            print("MEASURE second look: \(l.side.work.map { "\($0.text) \($0.done)/\($0.total)" } ?? "done") after \(Int(milliseconds(.now - t) / 1000)) s, most memory \(most >> 20) MB, \(l.rows.count) rows, \(l.rows.catalog.recordings.filter { $0.right != nil }.count) pairs, \(l.side.checks) to check, \(l.rows.spare.count) copies")
            guard l.side.work == nil else { return l.close() }
            l.side.places = [.check]; l.list.table.selectAll(nil); let n = l.side.checks, k = ContinuousClock.now
            l.keepBestGuesses(); settle(w); let shown = milliseconds(.now - k)
            if let d = l.decisions.last { _ = await d.work.value; let kept = milliseconds(.now - k); l.undoDecision(); await until { l.side.checks == n }; print("MEASURE keeping \(n) best guesses: on screen after \(Int(shown)) ms, kept after \(Int(kept)) ms, all back after \(Int(milliseconds(.now - k) - kept)) ms") }
        }
        l.close()
    }

    /// BENCH_BANKS again: how long the waveforms on screen take while everything is still being checked in the background.
    func testWaveformsOnScreenInTheOwnersFolder() async throws {
        guard let path = env["BENCH_BANKS"] else { throw XCTSkip("needs BENCH_BANKS") }
        var f = KorgFolder()
        f.banks = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }
        let l = model(); l.playOnSelect = false
        let w = offscreen(NSSize(width: 1240, height: 760), LibraryView(library: l)); defer { w.close() }
        l.open(f, title: "Folder"); await until(120) { l.state == .ready }; settle(w)
        func blank() -> Int { l.list.visibleRows.filter { let r = l.rows.catalog.recordings[Int($0)]; return r.frames > 0 && l.outlines[r.left] == nil }.count }
        await until(60) { blank() == 0 }
        await until(120) { l.side.work?.text.hasPrefix("Checking") == true }
        for (what, places) in [("all recordings", Set([LibraryPlace.all])), ("the list to check", [.check])] {
            if places == [.check] { await until(120) { l.side.checks > 400 } }
            l.side.places = places; settle(w)
            var t: [Double] = [], late = 0
            for i in 0..<20 {
                autoreleasepool { l.list.table.scroll(NSPoint(x: 0, y: l.list.table.rect(ofRow: (i * 7919 + 211) % max(1, l.shownCount - 40)).minY)); settle(w) }
                let a = ContinuousClock.now
                while blank() > 0, milliseconds(.now - a) < 5000 { try await Task.sleep(for: .milliseconds(5)) }
                if blank() > 0 { late += 1 }; t.append(milliseconds(.now - a))
            }
            t.sort()
            print("MEASURE waveforms, \(what): a screen is complete after \(Int(t[10])) ms (median), \(Int(t[17])) ms (9 in 10), \(late) of 20 not within 5 s; background \(l.side.work.map { "\($0.done)/\($0.total)" } ?? "done")")
        }
        l.close()
    }

    /// BENCH_BANKS again, as a slow stick would give it: the headers come one bank at a time, long after the names.
    func testTheOwnersFolderFromASlowStick() async throws {
        guard let path = env["BENCH_BANKS"] else { throw XCTSkip("needs BENCH_BANKS") }
        var f = KorgFolder()
        f.banks = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { $0.pathExtension.uppercased() == "PCM" }
        let l = model(); l.playOnSelect = false
        l.readBanks = { urls, _, onBank in
            let all = try await BankLibrary.index(urls)
            for (i, b) in all.banks.enumerated() { try await Task.sleep(for: .milliseconds(20)); onBank(i, b) }
            return all
        }
        let w = offscreen(NSSize(width: 1240, height: 760), LibraryView(library: l)); defer { w.close() }
        settle(w)
        let a = ContinuousClock.now
        l.open(f, title: "Folder")
        await until { l.shownCount > 0 }; settle(w)
        let first = milliseconds(.now - a), names = l.rows.count, waiting = l.rows.catalog.recordings.filter { $0.frames == 0 }.count
        var looks = Set<Int>()
        await until(120) { looks.insert(l.rows.catalog.recordings.filter { $0.frames == 0 }.count); return l.state == .ready }
        print("MEASURE slow stick: first rows \(Int(first)) ms, \(names) rows of which \(waiting) wait for their header, \(looks.count) steps, all headers \(Int(milliseconds(.now - a))) ms, \(l.rows.count) rows")
        XCTAssertLessThan(first, 1000); XCTAssertGreaterThan(waiting, 0)
        l.close()
    }

    // MARK: Pictures

    private func shot(_ name: String, _ v: NSView, to d: String) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return XCTFail(name) }
        if v.superview != nil || v.window?.contentView === v { NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        v.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); v.bounds.fill() }
        NSGraphicsContext.restoreGraphicsState() }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(d)/\(name).png"))
    }
    /// LIBRARY_SHOTS=<folder>: every state, light, dark and at the smallest window.
    func testPictures() async throws {
        guard let d = env["LIBRARY_SHOTS"] else { throw XCTSkip("needs LIBRARY_SHOTS") }
        let names = MadeUp.sounds.flatMap { s in MadeUp.kinds.map { "\(s) \($0)" } }
        let banks = (0..<8).map { b in (0..<40).map { i -> MadeUp.S in .init(name: names[(b * 40 + i) % names.count] + " \(b + 1)", codes: i % 9 == 4, frames: 3000 + (i * i * 97 + b * 5000) % 90_000, rate: i % 7 == 0 ? 48000 : 44100, loop: i % 5 == 0 ? 1500 : 0, lanes: 1, hz: 110 * pow(2, Double(i % 24) / 12), seed: i) } }
        let folder = try MadeUp.folder(dir, banks)
        for (tag, look, size) in [("light", NSAppearance.Name.aqua, NSSize(width: 1240, height: 748)), ("dark", .darkAqua, NSSize(width: 1240, height: 748)), ("small", .aqua, NSSize(width: 1000, height: 628))] {
            let l = model(); l.playOnSelect = false
            let w = offscreen(size, LibraryView(library: l)); w.appearance = NSAppearance(named: look); w.setContentSize(size)
            func snap(_ n: String) async { try? await Task.sleep(for: .milliseconds(500)); settle(w); shot("\(tag)-\(n)", w.contentView!.superview!, to: d) }
            await snap("1-empty")
            // Reading: some banks are in, the rest is waiting.
            l.open(folder, title: "My Set"); await until { l.state == .ready }
            await until(400) { l.side.work == nil }
            await snap("2-ready")
            let all = l.rows.catalog, lib = l.library!
            var c = all
            for k in 0..<9 { c.groups.append(RecordingGroup(id: "x\(k)", kind: [.instrument, .slices, .folder][k % 3], name: "\(MadeUp.sounds[k]) \(MadeUp.kinds[k % 7])", members: Array(k * 12..<k * 12 + 12), missing: k == 1 ? [3] : [])) }
            c.recordings[1].right = SampleRef(bank: 2, sample: 3); c.recordings[1].pairing = .probablePair; c.recordings[2].pairing = .otherSideMissing; c.recordings[3].copies = [SampleRef(bank: 5, sample: 1), SampleRef(bank: 6, sample: 1), SampleRef(bank: 7, sample: 1)]
            c.missingBanks = ["RAM04.PCM"]
            l.install(LibraryRows(c, lib), lib)
            /// By place in the catalog, which is not the order of the list.
            func choose(_ rows: IndexSet, _ n: String) async { l.list.table.selectRowIndexes(IndexSet(rows.compactMap { l.list.position(of: Int32($0)) }), byExtendingSelection: false); await until { l.focus == nil || l.focus?.peaks.isEmpty == false || l.focus?.problem != nil }; await snap(n) }
            await choose([5], "3-chosen-loop")
            await choose([1], "4-probably-stereo")
            await choose([2], "5-one-side")
            await choose([3], "6-copies")
            await choose([all.recordings.firstIndex { $0.isCompressed }!], "7-compressed")
            l.learn(Dictionary(uniqueKeysWithValues: all.recordings.enumerated().filter { $1.isCompressed && $0 % 2 == 0 }.map { ($1.left, .init(.check)) }))
            await choose([0], "8-check-list")
            let before = l.focus
            l.side.places = [.check]; settle(w); try? await Task.sleep(for: .milliseconds(300))
            if var f = before, let z = f.zone { f.standing = .init(.check); f.recording.hasLoop = false; f.answers = (0..<3).map { _ in LibraryAudio.Clip(zone: z, .init(.check)) }; l.focus = f }
            await snap("9-check-by-ear")
            if var f = l.focus { f.answers = Array(f.answers.prefix(1)); l.focus = f; await snap("9b-one-answer"); f.answers = []; f.standing = nil; f.recording.pairing = .mono; f.mayBeDamaged = true; l.focus = f; await snap("9c-may-be-damaged") }
            l.side.places = [.group("x0")]; l.list.table.deselectAll(nil); await snap("10-group")
            l.make(.newMultisample); await until { l.proposal != nil }
            if let p = l.proposal {
                let s = offscreen(NSSize(width: 700, height: 500), LibraryProposalSheet(library: l, proposal: p)); s.appearance = w.appearance; settle(s); try? await Task.sleep(for: .milliseconds(400)); settle(s); shot("\(tag)-11-proposal", s.contentView!, to: d); s.close(); l.proposal = nil
            }
            l.side.places = [.all]; l.askExport()
            if let e = l.export {
                let s = offscreen(NSSize(width: 460, height: 400), LibraryExportSheet(library: l, request: e, folder: dir)); s.appearance = w.appearance; settle(s); try? await Task.sleep(for: .milliseconds(400)); settle(s); shot("\(tag)-12-export", s.contentView!, to: d); s.close(); l.export = nil
            }
            l.search = "zither"; await snap("13-no-match"); l.search = ""
            l.filter.lengths = [.tiny]; l.filter.loop = .yes; await snap("14-filtered"); l.filter = LibraryFilter()
            try FileManager.default.moveItem(at: dir.appendingPathComponent("PCM"), to: dir.appendingPathComponent("away"))
            l.listen(to: l.shown[60], play: false); await until { !l.isConnected }; await snap("15-disconnected")
            try FileManager.default.moveItem(at: dir.appendingPathComponent("away"), to: dir.appendingPathComponent("PCM"))
            #if DEBUG
            l.showReading(3, of: 8); await snap("16-reading")
            #endif
            l.close(); w.close()
        }
    }
}
