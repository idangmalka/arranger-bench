#if DEBUG
import AppKit
import BenchCore
import SwiftUI

/// Development aid: `BENCH_SNAPSHOT=<folder> ArrangerBench <files>` opens the files, draws each workspace to a PNG and exits.
/// `BENCH_STATES=welcome,bar,...` draws only those states, see `state`. BENCH_DARK and BENCH_SMALL change the look, BENCH_CHECK runs the checks.
/// Needed where screen recording is not permitted. Makes no sound unless BENCH_PLAY is set. Not compiled into release builds.
enum DebugSnapshot {
    @MainActor static func runIfAsked(_ model: AppModel) {
        guard let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] else { return }
        // The Library must not play what a picture happens to choose. This reaches no settings file.
        UserDefaults.standard.setVolatileDomain([AppModel.playOnSelectKey: false], forName: UserDefaults.argumentDomain)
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
                // A sheet draws no background of its own, which would leave dark pictures white on white.
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                v.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); v.bounds.fill() }
                NSGraphicsContext.restoreGraphicsState()
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
            @MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)); while model.busy { try? await Task.sleep(for: .seconds(0.1)) } }
            NSApp.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["BENCH_DARK"] == nil ? .aqua : .darkAqua)
            let small = ProcessInfo.processInfo.environment["BENCH_SMALL"] != nil
            NSApp.windows.first { $0.isVisible }?.setContentSize(small ? NSSize(width: 1000, height: 680) : NSSize(width: 1240, height: 800))
            if ProcessInfo.processInfo.environment["BENCH_CHECK"] != nil { await checks(model, dir); exit(0) }
            let files = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
            if let list = ProcessInfo.processInfo.environment["BENCH_STATES"] {
                if !files.isEmpty {
                    model.open(files); await wait(1)
                    print("opened to:", model.workspace.rawValue, "bars:", model.notice == nil ? 0 : 1, "earlier:", model.notice?.earlier.count ?? 0, "sheets:", NSApp.windows.filter { $0.sheetParent != nil }.count)
                }
                // A bank with several styles asks which one to open. Only the chooser's own picture wants that question, and one that looks for a style itself.
                var first = model.styleChoice?.entries.first; let set = model.styleChoice?.set
                for s in list.split(separator: ",") {
                    if s != "chooser", s != "set-sounds", let e = first {
                        first = nil; model.styleChoice = nil; await wait(0.6)
                        model.openStyle(e, set: set); await wait(0.6)
                    }
                    await state(String(s), model); try? await Task.sleep(for: .seconds(0.8))
                    if NSApp.windows.contains(where: { $0.sheetParent != nil }) { await sheet(String(s)) } else { await shot(String(s)) }
                    model.progress = nil; model.styleChoice = nil; model.export = nil; model.styleJob = nil; model.library.proposal = nil; await wait(0.6)
                }
                exit(0)
            }
            await shot("welcome"); model.endWelcome()
            print("clean at launch:", !model.isDirty, "undo:", model.canUndo)
            await shot("empty")
            model.open(files)
            await wait(0.5)
            if let c = model.styleChoice {
                await wait(0.8); await sheet("style-chooser"); model.styleChoice = nil; await wait(0.6)
                model.openStyle(c.entries[0]); await wait(0.5); model.workspace = .styles; await shot("korg-style")
            }
            print("notice:", model.notice.map { "\($0.title) \($0.lines)" } ?? "none", "sheets:", NSApp.windows.filter { $0.sheetParent != nil }.count)
            if model.notice != nil { await shot("message"); model.showsDetails = true; await shot("message-details") }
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

    /// One screen that is hard to reach by hand.
    @MainActor private static func state(_ name: String, _ model: AppModel) async {
        let said = model.notice
        if name != "opened" { model.notice = nil }
        let lines = (1...12).map { "“Recording \($0).wav”: The file is damaged." } + ["Check the root by ear for “Low string”. The pitch was hard to read."]
        switch name {
        case "welcome": model.showWelcome()
        case "bar": model.endWelcome(); model.announce("Opened 88 of 100 files", lines)
        case "bar-details": model.endWelcome(); model.announce("Opened 88 of 100 files", lines); try? await Task.sleep(for: .seconds(0.1)); model.showsDetails = true
        case "bar-steps": model.endWelcome(); model.announce("Exported “Grand Piano”", ["1. Copy the folder to a USB stick.", "2. Plug it into the keyboard."], reveal: URL(fileURLWithPath: "/")); try? await Task.sleep(for: .seconds(0.1)); model.showsDetails = true
        // What was said about the files given on the command line.
        case "report", "report-details": model.notice = said; model.showsDetails = name == "report-details"
        case "styles-details", "samples-details", "library-details":
            model.workspace = name == "styles-details" ? .styles : name == "samples-details" ? .samples : .library
            model.announce("Opened 1 of 26 files", (0..<26).map { "Reason \(Character(UnicodeScalar(65 + $0)!))." }); try? await Task.sleep(for: .seconds(0.1)); model.showsDetails = true
        case "bar-line": model.endWelcome(); model.announce("Nothing to match", ["Select at least two samples, or none to match them all."], warning: true)
        case "progress": model.endWelcome(); model.progress = .init(text: "Reading and detecting pitch…", done: 40, total: 214, cancel: {})
        case "library": model.workspace = .library
        // The list to check, once enough is known, with the first row chosen; then several rows; then after a decision.
        case "library-check", "library-check-many", "library-kept":
            let l = model.library
            model.workspace = .library
            for _ in 0..<600 where l.state != .ready { try? await Task.sleep(for: .seconds(0.1)) }
            for _ in 0..<600 where l.side.work != nil && l.side.checks < 20 { try? await Task.sleep(for: .seconds(0.1)) }
            if !l.isChecking { l.side.places = [.check]; try? await Task.sleep(for: .seconds(0.5)) }
            if name == "library-kept" { l.keepBestGuesses(); try? await Task.sleep(for: .seconds(0.5)) } else { l.list.table.selectRowIndexes(name == "library-check" ? [0] : IndexSet(0..<min(8, l.shownCount)), byExtendingSelection: false) }
            for _ in 0..<50 where l.focus?.answers.isEmpty != false { try? await Task.sleep(for: .seconds(0.1)) }
        // The same list with its explanation open.
        case "library-check-long": await state("library-check", model); model.library.explainsChecks = true
        case "library-search": model.workspace = .library; model.library.side.open = [.instruments, .loops, .folders]; model.library.search = "p"
        // Waveforms that are still to come, and one that can't be drawn.
        case "library-waiting":
            model.workspace = .library; model.library.side.places = [.all]; try? await Task.sleep(for: .seconds(4))
            model.library.list.table.selectRowIndexes([0], byExtendingSelection: false); try? await Task.sleep(for: .seconds(2)); model.library.showWaiting()
        // The list to check by name and not by doubt.
        case "library-check-sorted": await state("library-check", model); model.library.sort = (.name, true)
        // The disk is gone before all waveforms were made.
        case "library-away": await state("library-waiting", model); model.library.lost()
        case "library-open": model.workspace = .library; model.library.side.open = [.instruments, .loops, .folders]
        case "samples": model.workspace = .samples
        // Musical Typing with real key events, sent through the app as macOS sends them.
        case "typing-live":
            func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what) }
            guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return check(false, "the main window is there") }
            func send(_ t: NSEvent.EventType, _ code: UInt16, _ c: String, _ flags: NSEvent.ModifierFlags = []) async {
                if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
                try? await Task.sleep(for: .seconds(0.15))
            }
            w.makeKeyAndOrderFront(nil); w.makeFirstResponder(nil); try? await Task.sleep(for: .seconds(0.3))
            print("active:", NSApp.isActive, "key window:", NSApp.keyWindow?.title ?? "none")
            func find(_ m: NSMenu) -> NSMenuItem? { for i in m.items { if i.title == "Musical Typing" { return i }; if let s = i.submenu, let f = find(s) { return f } }; return nil }
            if let i = NSApp.mainMenu.flatMap(find) { check(i.keyEquivalent == "k" && i.keyEquivalentModifierMask == .command && i.isEnabled, "the menu has it on Command-K") } else { check(false, "the menu has it") }
            let wasKey = NSApp.keyWindow === w
            func field(_ v: NSView) -> NSTextField? { if let f = v as? NSTextField, f.isEditable { return f }; for s in v.subviews { if let f = field(s) { return f } }; return nil }
            // Opened with the cursor in a name.
            if let f = w.contentView.flatMap(field) { w.makeFirstResponder(f); try? await Task.sleep(for: .seconds(0.2)) }
            check(w.firstResponder is NSText, "the cursor is in a name")
            await send(.keyDown, 40, "k", .command)
            // An app that macOS did not bring to the front gets no menu shortcuts. Then the menu item is chosen instead.
            if !wasKey, !model.showsTyping { print("not in front, so the shortcut itself was not tried"); if let i = NSApp.mainMenu.flatMap(find), let m = i.menu { m.performActionForItem(at: m.index(of: i)) }; try? await Task.sleep(for: .seconds(0.4)) }
            check(model.showsTyping, "Musical Typing opens")
            check((NSApp.keyWindow === w) == wasKey, "and its window does not take the keyboard")
            await send(.keyDown, 0, "ש"); check(model.heldKeys == [60], "the A key plays C4, in Hebrew too")
            await send(.keyDown, 13, "w"); check(model.heldKeys == [60, 61], "two keys at once")
            await send(.keyUp, 0, "a"); await send(.keyUp, 13, "w"); check(model.heldKeys.isEmpty, "and both end")
            await send(.keyDown, 0, "a"); await send(.flagsChanged, 55, "", .command); check(model.heldKeys.isEmpty, "Command lets go of all notes")
            await send(.keyUp, 0, "a")
            await send(.keyDown, 0, "a"); NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSApp.mainMenu); check(model.heldKeys.isEmpty, "a menu lets go of all notes"); await send(.keyUp, 0, "a")
            if let f = w.contentView.flatMap(field) {
                w.makeFirstResponder(f); try? await Task.sleep(for: .seconds(0.2))
                await send(.keyDown, 0, "a"); check(model.heldKeys.isEmpty && f.currentEditor()?.string.contains("a") == true, "a letter typed in a text field is text"); await send(.keyUp, 0, "a")
                w.makeFirstResponder(nil)
            } else { check(false, "found a text field") }
            model.showExport(); try? await Task.sleep(for: .seconds(0.8)); await send(.keyDown, 0, "a"); check(model.export != nil && model.heldKeys.isEmpty, "nothing plays behind a sheet"); model.export = nil; try? await Task.sleep(for: .seconds(0.8))
            await send(.keyDown, 40, "k", .command); if !wasKey { model.showsTyping = false }; check(!model.showsTyping, "it closes")
            await send(.keyDown, 0, "a"); check(model.heldKeys.isEmpty, "then keys are only keys")
        // Musical Typing has a window of its own, which gets a picture of its own.
        case "typing":
            model.showsTyping = true; for c: UInt16 in [0, 2, 5] { _ = model.typing.take(c, down: true) }; model.typing.setModulation(51)
            try? await Task.sleep(for: .seconds(1))
            if let v = model.typing.picture, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds), let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] {
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                v.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); v.bounds.fill() }
                NSGraphicsContext.restoreGraphicsState()
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/typing-window.png"))
            }
        case "samples-new", "samples-all":
            model.workspace = .samples
            model.addFromLibrary((0..<9).map { i in var z = Zone(name: "Recording \(i)", sampleRate: 44100, channels: [(0..<44100).map { Float(sin(Double($0) * 0.03)) * 0.3 }]); z.root = 40 + i * 5; return z }, AddRequest(place: .newMultisample, name: "Nine recordings"))
            if name == "samples-all" { try? await Task.sleep(for: .seconds(1)); while model.busy { try? await Task.sleep(for: .seconds(0.1)) }; model.selectNew() }
        case "own-samples", "own-styles", "own-checklist":
            model.endWelcome()
            func sound(_ name: String, _ keys: [(String, Int, Int)]) -> Multisample {
                var m = Multisample(name: name, zones: keys.map { k in var z = Zone(name: k.0, sampleRate: 44100, channels: [(0..<22050).map { Float(sin(Double($0) * 0.02 * Double(1 + k.1 % 5))) * 0.3 }]); z.root = k.1; z.low = k.1; z.high = k.2; return z })
                m.soundID = UUID(); m.soundVersion = UUID(); return m
            }
            if model.own.entries.isEmpty {
                let kit = sound("Darbuka Kit", [("Dum", 36, 36), ("Tek", 38, 38), ("Ka", 42, 42)]), oud = sound("Oud", [("Oud Low", 36, 59), ("Oud High", 60, 96)]), flute = sound("Flute", [("Flute", 0, 127)])
                for m in [kit, oud, flute] { _ = try? model.shelf?.write(m, over: nil) }
                model.loadShelf(); try? await Task.sleep(for: .seconds(1))
                model.useSound(kit.soundID!, on: .drum); try? await Task.sleep(for: .seconds(0.6)); model.useSound(oud.soundID!, on: .acc1); try? await Task.sleep(for: .seconds(0.6)); model.openSound(oud.soundID!, ofStyle: true)
                model.editStyle("t") { $0.parts[model.part]!.tracks[StyleTrack.drum.rawValue].notes = (0..<16).map { StyleNote(tick: $0 * 240, length: 120, key: [36, 42, 38, 40][$0 % 4], velocity: 100) }; $0.parts[model.part]!.tracks[StyleTrack.acc1.rawValue].notes = [StyleNote(tick: 0, length: 960, key: 60, velocity: 90)] }
                model.track = .drum
            }
            model.workspace = name == "own-samples" ? .samples : .styles; UserDefaults.standard.set(name == "own-checklist", forKey: "showChecklist")
        case "test-kit": model.endWelcome(); model.showTestKit(); try? await Task.sleep(for: .seconds(6))
        case "proposal-drums", "proposal-doubts":
            model.endWelcome(); model.workspace = .library; try? await Task.sleep(for: .seconds(0.5))
            let r = (0..<8).map { Recording(left: SampleRef(bank: 0, sample: $0), name: "Hit \($0)", rate: 44100, frames: 4000) }
            let clips = Dictionary(uniqueKeysWithValues: r.enumerated().map { i, r -> (SampleRef, LibraryProposal.Clip) in
                let z = Zone(name: r.name, sampleRate: 44100, channels: [(0..<4000).map { name == "proposal-drums" ? Float.random(in: -0.3...0.3) : Float(sin(Double($0) * 0.03)) * 0.3 }])
                return (r.id, .init(zone: z, standing: nil, root: RootGuess(z, note: name == "proposal-drums" ? nil : i < 4 ? 60 : i < 6 ? nil : 50 + i)))
            })
            model.library.proposal = LibraryProposal(place: .newMultisample, catalog: Catalog(), group: nil, clips: clips, failures: [], bankNames: ["A"], marked: { $0.left.sample % 3 == 0 }, order: r)
        case "styles": model.workspace = .styles
        case "checklist": model.endWelcome(); model.workspace = .styles; UserDefaults.standard.setVolatileDomain([AppModel.playOnSelectKey: false, "showChecklist": true], forName: UserDefaults.argumentDomain)
        case "numbers": model.workspace = .styles; model.numbersFor = .acc1
        case "guitar":
            model.endWelcome(); model.workspace = .styles
            if let p = model.checks.first(where: { $0.kind == .guitar })?.places.first { model.select(p.part); if let t = p.track { model.track = t } }
        case "event-list", "job-copy", "job-copy-track", "job-bars", "job-table", "job-track", "save-warning", "save-warning-empty":
            // The jobs of the style editor, on the style that is open.
            model.endWelcome(); model.workspace = .styles; model.select(model.style.exportedParts.first ?? model.part); model.track = .bass
            switch name {
            case "event-list":
                UserDefaults.standard.setVolatileDomain([AppModel.playOnSelectKey: false, "showEvents": true], forName: UserDefaults.argumentDomain)
            case "save-warning": model.editPart("t") { $0.bars = 40 }; try? await Task.sleep(for: .seconds(4))
            case "save-warning-empty": model.editStyle("t") { $0.parts[model.part] = nil }; try? await Task.sleep(for: .seconds(4))
            case "job-copy-track":
                NSApp.windows.first { $0.isVisible }?.contentView = NSHostingView(rootView: StyleCopySheet(other: model.style, entries: ["Slow Waltz", "Pop Ballad"].enumerated().map { .init(url: URL(fileURLWithPath: "/STYLE/BANK01.STY"), index: $0, name: $1) }, what: .track).environmentObject(model))
            default: model.styleJob = StyleJob(rawValue: String(name.dropFirst(4)))
            }
            try? await Task.sleep(for: .seconds(1))
        case "set-sounds":
            // The first style in the chooser that plays with the set's recordings. A snapshot makes no sound.
            guard let c = model.styleChoice else { break }
            model.styleChoice = nil; try? await Task.sleep(for: .seconds(0.6))
            for e in c.entries.prefix(40) where model.setTracks.isEmpty {
                model.openStyle(e, set: c.set); repeat { try? await Task.sleep(for: .seconds(0.05)) } while model.busy
                for p in model.style.parts.keys.sorted() where model.setTracks.isEmpty { model.stop(); model.select(p); model.togglePlay(); try? await Task.sleep(for: .seconds(0.1)) }
            }
        // What the files opened to, with the notice that came with it.
        case "opened": break
        case "export-samples": model.workspace = .samples; model.export = .samples
        case "export-style": model.workspace = .styles; model.export = .style
        case "export-many":
            // A long list: samples too loud and at a rate no keyboard loads, some of them on keys that are taken.
            model.workspace = .samples
            model.addFromLibrary((0..<14).map { i in var z = Zone(name: "Loud \(i)", sampleRate: 96000, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 1.5 }]); z.root = 40 + i / 2 * 5; return z }, AddRequest(place: .newMultisample, name: "Loud"))
            try? await Task.sleep(for: .seconds(1)); model.export = .samples
        case "export-names":
            model.workspace = .samples
            model.editSamples("t") { $0 = Multisample(name: "חליל", zones: [Zone(name: "חליל", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 1.5 }])]) }
            model.export = .samples
        case "export-overlap", "export-opening":
            // Two velocity layers that sound together, and a style with music before its first section marker.
            model.endWelcome(); model.workspace = name == "export-overlap" ? .samples : .styles
            model.editSamples("t") { $0.zones = [1...80, 60...127].map { v in var z = Zone(name: "Layer \(v.lowerBound)", sampleRate: 44100, channels: [(0..<4000).map { Float(sin(Double($0) * 0.03)) * 0.3 }]); z.low = 0; z.high = 127; z.velLow = v.lowerBound; z.velHigh = v.upperBound; return z } }
            var f = MIDIFile(); f.endTick = 9600
            f.events = [(0, "Opening"), (7680, "v1cv1")].flatMap { t, s in [MIDIEvent(t, .meta(type: 6, data: Array(s.utf8))), MIDIEvent(t, .channel(status: 0x99, d1: 36, d2: 90)), MIDIEvent(t + 60, .channel(status: 0x89, d1: 36, d2: 0))] }
            if let r = try? Style.read(f.data(), name: "Opening") { model.editStyle("t") { $0 = r.style; $0.fileNotes = r.notes } }
            model.export = name == "export-overlap" ? .samples : .style
        case "mixer-settings", "mixer-none", "export-full", "export-more", "export-steps":
            // Every kind of setting and note a Korg style can come with.
            model.endWelcome(); model.workspace = .styles; model.track = name == "mixer-none" ? .drum : .acc1
            model.editStyle("t") { s in
                var p = s.parts[PartID(.variation, 1)]!
                for (n, ntt) in [3, nil, nil, 0, 1, 2, 32, 35].enumerated() {
                    p.tracks[n].notes = [StyleNote(tick: n * 480, length: 480, key: 48 + n, velocity: 90)]; p.tracks[n].ntt = ntt
                    if ntt != nil { p.tracks[n].lowKey = 28; p.tracks[n].highKey = 51; p.tracks[n].source = SourceChord(root: 0, type: "Maj"); if n != 4 { p.tracks[n].unknownSettings = true } }
                }
                p.tracks[5].isGuitar = true; p.tracks[6].isDrumPattern = true; p.tracks[7].bankMSB = 121; p.tracks[7].bankLSB = 64; p.tracks[7].program = 5; p.chords = ["m", "m7"]; p.changesTempo = true; p.bars = 40
                s.parts[PartID(.variation, 1)] = p; s.parts[PartID(.variation, 1, 2)] = p
                s.fileNotes = ["Left out, because Korg styles have no such section: Fill In BA.", "Ignored other markers: fn:x."]
            }
            // More notes than the smallest window has room for.
            if name == "export-more" { model.editStyle("t") { $0.fileNotes! += ["Ignored MIDI channels 1, 2: styles use channels 9–16 only.", "Only the first tempo, 90 BPM, was kept. A style has one tempo.", "The time signature changes inside the file. Only the first, 4/4, was kept."] + (1...6).map { "Variation \($0): no free track for the extra layer Pad." } } }
            if !name.hasPrefix("mixer") { model.export = .style }
            if name == "export-steps" { NSApp.windows.first { $0.isVisible }?.contentView = NSHostingView(rootView: ExportSheet(kind: .style, showsSteps: true).environmentObject(model)); model.export = nil }
        case "export-bank", "export-bank-refused":
            // For a .STY bank given on the command line: its first style, with a new tempo and one note moved, and a section too long.
            model.editStyle("t") { s in
                s.bpm = 104.5
                if let p = s.exportedParts.first, let t = s.parts[p]!.tracks.firstIndex(where: { !$0.notes.isEmpty }) { s.parts[p]!.tracks[t].notes[0].key = 60; if name != "export-bank" { s.parts[p]!.bars = 40 } }
            }
            model.workspace = .styles
            NSApp.windows.first { $0.isVisible }?.contentView = NSHostingView(rootView: ExportSheet(kind: .style, asBank: true).environmentObject(model))
            // A Pa5X style takes a debug build some seconds.
            if model.style.stage != nil { try? await Task.sleep(for: .seconds(12)) }
        case "chooser":
            var f = AppModel.Found(); f.korg.banks = (1...231).map { URL(fileURLWithPath: "/PCM/RAM\($0).PCM") }
            let a = URL(fileURLWithPath: "/STYLE/BANK01.STY"), b = URL(fileURLWithPath: "/PAD/BANK01.PAD")
            model.styleChoice = .init(entries: ["Slow Waltz", "Pop Ballad", "Bossa"].enumerated().map { .init(url: a, index: $0, name: $1) } + [.init(url: b, index: 0, name: "Shaker", isPad: true)], skipped: [], set: f)
        case "settings":
            // The Settings window opens only for a click in the menu, so its content is shown in the main window.
            NSApp.windows.first { $0.isVisible }?.contentView = NSHostingView(rootView: SettingsView().environmentObject(model).frame(maxWidth: .infinity, maxHeight: .infinity))
        default: print("unknown state", name)
        }
    }

    /// Answers the questions that come up while `act` runs, by the real buttons, and does `during` while each is on screen.
    @MainActor private static func answering(_ buttons: [Int], during: @escaping @MainActor () -> Void = {}, _ act: () -> Void) async -> [String] {
        var left = buttons, asked: [String] = []
        let t = Timer(timeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated {
            guard let w = NSApp.modalWindow, !left.isEmpty else { return }
            var texts: [String] = []
            func walk(_ v: NSView) { if let f = v as? NSTextField, !f.stringValue.isEmpty { texts.append(f.stringValue) }; v.subviews.forEach(walk) }
            if let c = w.contentView { walk(c) }
            asked.append(texts.first ?? "?")
            during()
            NSApp.stopModal(withCode: .init(NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + left.removeFirst()))
        } }
        RunLoop.main.add(t, forMode: .common)
        act()
        for _ in 0..<60 where !left.isEmpty { try? await Task.sleep(for: .seconds(0.1)) }
        try? await Task.sleep(for: .seconds(1.2))
        t.invalidate()
        return asked
    }

    /// Drives the app through sequences that once lost work. Plays no sound.
    @MainActor private static func checks(_ model: AppModel, _ dir: String) async {
        func pause(_ s: Double = 0.4) async { try? await Task.sleep(for: .seconds(s)) }
        func idle() async { await pause(0.05); while model.busy { await pause(0.05) }; await pause(0.1) }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what) }
        /// The topmost, leftmost editable field showing this text.
        func field(_ shown: String) -> NSTextField? {
            var all: [NSTextField] = []
            func walk(_ v: NSView) { if let t = v as? NSTextField, t.isEditable, t.stringValue == shown { all.append(t) }; v.subviews.forEach(walk) }
            // The popover of the bank and program numbers is a window of its own.
            for w in NSApp.windows where w.isVisible { if let c = w.contentView { walk(c) }; if !all.isEmpty { break } }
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
        _ = try? Project(banks: [Multisample(name: "Small", zones: [zone(9, 1)])], style: .template(), model: .pa1000).save(to: small)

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
        model.numbersFor = .bass; await pause(0.8)
        check(await type("38", "33"), "found the program field beside the sound"); model.commitEdits()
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

        // Files that arrive while a question is on screen. The questions are the real ones, answered by their buttons.
        await idle()
        func work(_ n: String) { model.workspace = .samples; model.editSamples("t") { $0.name = n } }
        func shown() -> String { model.banks[0].name }
        work("Precious")
        var q = await answering([2], during: { model.open([small]); check(shown() == "Precious", "nothing opens while Save Changes is on screen") }) { model.newProject() }
        await idle()
        check(q.first?.contains("Save the changes") == true && shown() == "Small", "the waiting file opens after Don't Save")
        work("Precious")
        var sent = false
        q = await answering([1, 1], during: { if !sent { sent = true; model.open([small]) } }) { model.newProject() }
        await idle()
        check(q.count == 2 && shown() == "Precious" && model.isDirty, "Cancel keeps the work, and the waiting file asks again")

        func orphan(_ n: String, damaged: Bool) {
            let f = URL(fileURLWithPath: dir).appendingPathComponent("Recovery/dead-\(n)")
            try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
            let p = Project(banks: [Multisample(name: n, zones: [zone(1, 1), zone(2, 2)])], style: .template(), model: .pa5x), u = f.appendingPathComponent("Recovery.abench")
            _ = try? p.save(to: u)
            if damaged, let a = try? FileManager.default.contentsOfDirectory(at: u.appendingPathComponent("Audio"), includingPropertiesForKeys: nil).first { try? FileManager.default.removeItem(at: a) }
        }
        _ = await answering([2]) { model.newProject() }; await idle()
        orphan("Rescued", damaged: false)
        sent = false
        q = await answering([0, 1], during: { if !sent { sent = true; model.open([small]) } }) { model.offerRecovery() }
        await idle()
        check(q.count == 2 && q[0].contains("Restore") && q[1].contains("Save the changes") && shown() == "Rescued" && model.isDirty, "a file sent during the restore question cannot replace the restored work")
        _ = await answering([2]) { model.newProject() }; await idle()
        orphan("Torn", damaged: true)
        q = await answering([0]) { model.offerRecovery() }; await idle()
        check(shown() == "Torn" && model.current.zones.count == 1 && model.notice?.reveal != nil, "a damaged recovery opens what is left and keeps the original")
        q = await answering([1]) { model.offerRecovery() }
        check(q.isEmpty, "and is not offered again")
        _ = await answering([2]) { model.newProject() }; await idle()

        // A project from an older version carries no mark, so nothing on disk said that another copy saved it.
        let old = URL(fileURLWithPath: "\(dir)/old.abench")
        try? FileManager.default.removeItem(at: old)
        _ = try? Project(banks: [Multisample(name: "Old", zones: [zone(1, 1)])], style: .template(), model: .pa5x).save(to: old)
        let j = old.appendingPathComponent("project.json")
        if let t = try? String(contentsOf: j, encoding: .utf8) { try? t.replacingOccurrences(of: #""saved":"[^"]*""#, with: #""saved":null"#, options: .regularExpression).write(to: j, atomically: true, encoding: .utf8) }
        model.open([old]); await idle(); await idle()
        _ = try? Project(banks: [Multisample(name: "Theirs", zones: [zone(1, 1)])], style: .template(), model: .pa5x).save(to: old)
        work("Mine")
        q = await answering([1]) { model.save() }; await idle()
        check(q.first?.contains("changed by another copy") == true && (try? Project.open(old).project.banks[0].name) == "Theirs", "a project without a mark is not overwritten silently")
        _ = await answering([2]) { model.newProject() }; await idle()

        // Only notes past the last bar: silent, but still somebody's work.
        model.editPart("t") { $0.bars = 1; $0.tracks[0].notes = [StyleNote(tick: 480 * 40, length: 100, key: 40, velocity: 90)] }
        let mid = URL(fileURLWithPath: "\(dir)/other.mid")
        try? other.midi(for: .pa5x).data().write(to: mid)
        q = await answering([1]) { model.open([mid]) }; await idle()
        check(q.first?.contains("Save the changes") == true && model.style.hasNotes && model.style.name != "other", "a style with only hidden notes is not replaced without asking")
        model.workspace = .styles; model.exportPart()
        check(model.notice?.title.contains("not exported") == true, "a silent chord variation is not exported")
    }
}
#endif
