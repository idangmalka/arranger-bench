#if DEBUG
import AppKit
import BenchCore

/// Development aid: `BENCH_SNAPSHOT=<folder> ArrangerBench <files>` opens the files, draws each workspace to a PNG and exits.
/// Needed where screen recording is not permitted. Not compiled into release builds.
enum DebugSnapshot {
    @MainActor static func runIfAsked(_ model: AppModel) {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] else { return }
        Task {
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(for: .seconds(1.2))
                guard let v = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil })?.contentView?.superview,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no window"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            @MainActor func sheet(_ name: String) async {
                guard let v = NSApp.windows.first(where: { $0.sheetParent != nil })?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("no sheet"); return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            @MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)); while model.busy != nil { try? await Task.sleep(for: .seconds(0.1)) } }
            NSApp.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["BENCH_DARK"] == nil ? .aqua : .darkAqua)
            let small = ProcessInfo.processInfo.environment["BENCH_SMALL"] != nil
            NSApp.windows.first { $0.isVisible }?.setContentSize(small ? NSSize(width: 1000, height: 680) : NSSize(width: 1240, height: 800))
            if ProcessInfo.processInfo.environment["BENCH_CHECK"] != nil { await checks(model, dir); exit(0) }
            print("clean at launch:", !model.isDirty, "undo:", model.canUndo)
            await shot("empty")
            model.open(CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) })
            await wait(0.5)
            if let c = model.styleChoice {
                await wait(0.8); await sheet("style-chooser"); model.styleChoice = nil; await wait(0.6)
                model.openStyle(c.entries[0]); await wait(0.5); model.workspace = .styles; await shot("korg-style")
            }
            print("notice:", model.notice.map { "\($0.title) \($0.lines)" } ?? "none")
            model.notice = nil
            model.workspace = .samples
            model.autoLoop(); await wait(0.3)
            print("loops:", model.current.zones.map { $0.validLoop.map { "\($0.start)-\($0.end)" } ?? "none" })
            model.notice = nil
            await shot("samples")
            model.export = .samples
            await shot("export-samples-behind"); await sheet("export-samples")
            model.export = nil
            // Removing the selected sample while its inspector is open once crashed the app.
            let n = model.current.zones.count
            if let last = model.current.zones.last { model.selection = [last.id]; await wait(0.4); model.remove([last.id]); await wait(0.4) }
            print("removed one:", model.current.zones.count == n - 1, model.undoTitle)
            model.undo(); print("undone:", model.current.zones.count == n)
            model.workspace = .styles
            model.select(PartID(.variation, 1)); model.track = .drum
            await shot("styles")
            model.export = .style
            await wait(0.8); await sheet("export-style")
            model.export = nil
            model.select(PartID(.variation, 1, 2))
            await shot("styles-empty")
            // Playing is heard in the room, so it has to be asked for.
            guard ProcessInfo.processInfo.environment["BENCH_PLAY"] != nil else { exit(0) }
            model.select(PartID(.variation, 1)); model.togglePlay()
            for i in 0..<6 { await wait(1); print("play \(i + 1)s progress:", model.stylePlayer.progress ?? -1, "notice:", model.notice?.title ?? "none") }
            exit(0)
        }
    }

    /// Drives the app through sequences that once lost work. Plays no sound.
    @MainActor private static func checks(_ model: AppModel, _ dir: String) async {
        func pause(_ s: Double = 0.4) async { try? await Task.sleep(for: .seconds(s)) }
        func idle() async { await pause(0.05); while model.busy != nil { await pause(0.05) }; await pause(0.1) }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what) }
        /// The topmost, leftmost editable field showing this text.
        func field(_ shown: String) -> NSTextField? {
            var all: [NSTextField] = []
            func walk(_ v: NSView) { if let t = v as? NSTextField, t.isEditable, t.stringValue == shown { all.append(t) }; v.subviews.forEach(walk) }
            if let c = NSApp.windows.first(where: { $0.isVisible })?.contentView { walk(c) }
            func at(_ v: NSView) -> (Int, Int) { let r = v.convert(v.bounds, to: nil); return (-Int(r.midY), Int(r.minX)) }
            return all.min { at($0) < at($1) }
        }
        func type(_ text: String, _ shown: String) async -> Bool {
            guard let f = field(shown), let w = f.window else { return false }
            w.makeFirstResponder(f); await pause(0.2)
            guard let e = f.currentEditor() as? NSTextView else { return false }
            e.selectAll(nil)
            for c in text { e.insertText(String(c), replacementRange: e.selectedRange()); await pause(0.05) }
            return true
        }
        func zone(_ n: Int, _ seconds: Int) -> Zone {
            var z = Zone(name: "S\(n)", sampleRate: 44100, channels: [(0..<44100 * seconds).map { Float(sin(Double($0) * 0.03)) * 0.3 }])
            z.root = 48 + n * 4; z.rootFromFile = true
            return z
        }
        let song = URL(fileURLWithPath: "\(dir)/song.abench"), small = URL(fileURLWithPath: "\(dir)/small.abench")
        for u in [song, small] { try? FileManager.default.removeItem(at: u) }
        try? Project(banks: [Multisample(name: "Small", zones: [zone(9, 1)])], style: .template(), model: .pa1000).save(to: small)

        model.editSamples("t") { m in _ = m.add((0..<8).map { zone($0, 10) }); m.name = "Big" }
        model.projectURL = song
        model.save(); model.newProject(); model.open([small])
        check(model.banks[0].name == "Big", "New and Open wait while a save runs")
        await idle(); await idle()
        check(model.banks[0].name == "Small" && model.projectURL == small, "a file opened during a save opens afterwards")
        check((try? Project.open(song).project.banks[0].zones.count) == 8, "the big project was saved whole")
        check(!model.isDirty && model.keyboard == .pa1000, "a freshly opened project is unchanged and brings its keyboard")
        model.choose(.pa700); check(model.isDirty, "choosing a keyboard is a change"); model.choose(.pa1000)

        model.open([song]); await idle()
        model.selection = [model.current.zones[0].id]; await pause()
        check(await type("Grand Piano", "Big"), "found the name field")
        model.save(); await idle()
        check((try? Project.open(song).project.banks[0].name) == "Grand Piano", "saving includes text still being typed")
        check(!model.isDirty, "and leaves nothing unsaved")

        let a = model.current.zones[0].id, b = model.current.zones[2].id
        check(await type("77", "127"), "found a number field")
        model.selection = [b]; NSApp.windows.first { $0.isVisible }?.makeFirstResponder(nil); await pause()
        func z(_ id: UUID) -> Zone { model.current.zones.first { $0.id == id }! }
        check(z(a).velHigh == 77 && z(b).velHigh == 127, "a typed value stays with its own sample")
        _ = await type("55", "127"); model.undo(); await pause()
        check(z(b).velHigh == 127 && z(a).velHigh == 77 && model.canRedo, "undo takes back what was being typed")
        model.selection = Set(model.current.zones.prefix(3).map(\.id)); await pause()
        _ = await type("C3", ""); model.commitEdits(); await pause()
        check(model.current.zones.prefix(3).allSatisfy { $0.root == 48 }, "typing sets every selected sample")

        model.process("Normalize", "Normalizing…") { $0.normalize(); return nil }
        model.undo(); check(model.current.zones[0].root == 48, "undo waits while a process runs"); await idle()

        model.workspace = .styles; await pause()
        for (t, was) in [("97", "120"), ("128", "97"), ("135", "128")] { _ = await type(t, was); model.commitEdits(); await pause(0.2); check(model.style.bpm == Double(t), "typing tempo \(t) gives \(model.style.bpm)") }
        _ = await type("38", "33"); model.commitEdits()
        check(model.cv?.tracks[0].program == 38 && model.undoTitle == "Undo Change Program", "a program number is one edit")
        // The program number of one chord variation, then another shown before the text is applied.
        model.editStyle("t") { $0.parts[PartID(.variation, 1, 2)] = $0.parts[PartID(.variation, 1)] }; await pause()
        func program(_ cv: Int) -> Int? { model.style.parts[PartID(.variation, 1, cv)]?.tracks[0].program }
        check(await type("40", "38"), "found the program field")
        model.select(PartID(.variation, 1, 2)); await pause()
        check(program(1) == 40 && program(2) == 38, "a typed value stays in its own chord variation")
        check(field("38") != nil && field("40") == nil, "and the field shows the new one")
        _ = await type("50", "38"); model.undo(); await pause()
        check(program(2) == 38 && field("38") != nil && field("50") == nil, "undo also puts the text field right")
        let steps = model.undoTitle
        _ = await type("abc", "38"); model.undo(); await pause()
        check(model.undoTitle == steps && field("abc") == nil, "undo of meaningless text takes back nothing else")
        model.workspace = .samples
        model.addMultisample(copy: false); model.bank = 0; await pause()
        check(await type("First", "Grand Piano"), "found the name field again")
        model.bank = 1; await pause()
        check(model.banks.map(\.name) == ["First", Multisample.unnamed], "a typed name stays with its own multisample")
        model.bank = 0; model.selection = [a]; await pause()
        _ = await type("C5", "C3"); model.editSamples("Auto Map") { $0.autoMap() }; await pause()
        check(z(a).root == 72 && z(a).low > 48, "a map uses the root still being typed")
        var other = Style.template(name: "Second"); other.parts[PartID(.variation, 1)]!.tracks[0].notes = [StyleNote(tick: 0, length: 100, key: 40, velocity: 90)]
        other.fileNotes = ["From the file."]
        model.show(other, notes: ["From the file."]); await pause()
        check(model.style.sheet(for: .pa1000).contains("From the file."), "import notes are there at export")
        model.notice = nil; await pause()
        model.showExport(); await pause(); check(model.export == .style, "export opens"); model.export = nil
    }
}
#endif
