import BenchCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var waiting: [URL] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        // Space plays the style, unless someone is typing or has moved to a button. The Library and Samples have their own.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                guard let m = self?.model, e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      m.workspace == .styles, !m.welcoming, !m.busy, m.export == nil, m.styleChoice == nil, m.styleJob == nil, let w = e.window, w.identifier?.rawValue == "main", w.sheetParent == nil,
                      !(w.firstResponder is NSText), !(w.firstResponder is NSButton) else { return e }
                if !e.isARepeat { m.togglePlay() }
                return nil
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = model else { return .terminateNow }
            // A second question on top of the first would be about work that is still being decided on.
            if m.isAsking { a.requestUserAttention(.criticalRequest); return .terminateCancel }
            guard m.mayEndExport() else { return .terminateCancel }
            // Nothing that only reads is worth waiting for, and nobody can answer a sheet while the app waits to quit.
            m.progress?.cancel?(); m.styleChoice = nil; m.styleJob = nil; m.export = nil
            m.commitEdits()
            guard m.busy || m.isDirty else { m.finish(); return .terminateNow }
            // The answer may come at once, or later if something still has to be written.
            var answer: Bool?, late = false
            m.afterWork {
                m.whenSafe { ok in
                    if ok { m.finish() }
                    if late { a.reply(toApplicationShouldTerminate: ok) } else { answer = ok }
                }
            }
            if let answer { return answer ? .terminateNow : .terminateCancel }
            late = true
            return .terminateLater
        }
    }
    func application(_ a: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { if let m = model { m.open(urls) } else { waiting += urls } }
    }
    @MainActor func attach(_ m: AppModel) {
        model = m
        // Closing the only window ends the app, so it must ask first, while the window is still there.
        let w = NSApp.windows.first { $0.isVisible && !($0 is NSPanel) }
        w?.identifier = .init("main")
        if let b = w?.standardWindowButton(.closeButton) {
            b.target = NSApp; b.action = #selector(NSApplication.terminate(_:))
        }
        m.launch()
        if !waiting.isEmpty { m.open(waiting); waiting = [] }
    }
}

@main
struct ArrangerBenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    // Read by the views of the Styles workspace.
    @AppStorage("showMixer") private var showMixer = true
    @AppStorage("showVelocity") private var showVelocity = true
    @AppStorage("showChecklist") private var showChecklist = false

    var body: some Scene {
        Window("Arranger Bench", id: "main") {
            ContentView().environmentObject(model).frame(minWidth: 1000, minHeight: 680)
                .onAppear {
                    DispatchQueue.main.async { delegate.attach(model) }
                    #if DEBUG
                    DebugSnapshot.runIfAsked(model)
                    #endif
                }
        }
        .defaultSize(width: 1280, height: 840)
        .commands { commands }
        Settings { SettingsView().environmentObject(model) }
    }

    private var isBusy: Bool { model.busy || model.export != nil || model.styleChoice != nil || model.styleJob != nil }
    private var inStyle: Bool { !isBusy && !model.welcoming && model.workspace == .styles && model.cv != nil }

    @CommandsBuilder private var commands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project") { model.newProject() }.keyboardShortcut("n").disabled(isBusy)
            Button("Open…") { model.openPanel() }.keyboardShortcut("o").disabled(isBusy)
            Menu("Open Recent") {
                ForEach(NSDocumentController.shared.recentDocumentURLs, id: \.self) { u in
                    Button(u.deletingPathExtension().lastPathComponent) { model.open([u]) }
                }
                Divider()
                Button("Clear Menu") { NSDocumentController.shared.clearRecentDocuments(nil) }
            }
        }
        CommandGroup(replacing: .saveItem) {
            // Closing the only window ends the app. Settings and other small windows just close.
            Button("Close") {
                guard let w = NSApp.keyWindow, w.sheetParent == nil else { return }
                if w.identifier?.rawValue == "main" { NSApp.terminate(nil) } else { w.performClose(nil) }
            }.keyboardShortcut("w")
            Button("Save") { model.save() }.keyboardShortcut("s").disabled(isBusy)
            Button("Save As…") { model.save(as: true) }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(isBusy)
            Divider()
            Button("Export…") { model.showExport() }.keyboardShortcut("e")
                .disabled(isBusy || !model.canExport)
            Button("Export This Chord Variation…") { model.exportPart() }.disabled(!inStyle || model.cv?.isEmpty != false)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitle) { model.undo() }.keyboardShortcut("z").disabled(isBusy || model.libraryUndo == nil && !model.canUndo && model.pendingEdit == nil)
            Button(model.redoTitle) { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(isBusy || !model.canRedo)
        }
        CommandGroup(after: .pasteboard) {
            // The list with the keyboard focus answers, in the Library as in Samples.
            Button("Deselect All") { NSApp.sendAction(#selector(NSTableView.deselectAll(_:)), to: nil, from: nil) }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(isBusy || model.workspace == .styles)
        }
        CommandGroup(after: .toolbar) {
            Button("Library") { model.workspace = .library }.keyboardShortcut("1")
            Button("Samples") { model.workspace = .samples }.keyboardShortcut("2")
            Button("Styles") { model.workspace = .styles }.keyboardShortcut("3")
            Divider()
            Toggle("Musical Typing", isOn: $model.showsTyping).keyboardShortcut("k")
            Divider()
            Toggle("Show Mixer", isOn: $showMixer).disabled(model.workspace != .styles)
            Toggle("Show Checklist", isOn: $showChecklist).disabled(model.workspace != .styles)
            Toggle("Show Velocity", isOn: $showVelocity).disabled(model.workspace != .styles)
            Divider()
        }
        CommandMenu("Sample") {
            Group {
                Button("Play or Stop") { model.playChosenSample() }.disabled(model.selectedZones.isEmpty)
                Button("Select New Samples") { model.selectNew() }.disabled(model.newIDs.isEmpty)
                Divider()
                Button("Detect Pitch") { model.detect() }.keyboardShortcut("d").disabled(model.targetIDs.isEmpty)
                Button("Auto Map") { model.editSamples("Auto Map") { $0.autoMap() } }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Drum Map") { model.drumMap() }
                Button("Velocity Layers") { model.layerByLoudness() }
                Divider()
                ProcessItems(model: model)
            }.disabled(isBusy || model.workspace != .samples || model.current.zones.isEmpty)
        }
        CommandMenu("Style") {
            Group {
                Button(model.playing ? "Stop" : "Play") { model.togglePlay() }
                Button(model.recording ? "Stop Recording" : "Record") { model.toggleRecord() }.keyboardShortcut("r").disabled(!model.canRecord)
                Toggle("Metronome", isOn: $model.click).keyboardShortcut("k", modifiers: [.command, .shift])
                Divider()
                Button("Transpose Track Up") { model.transposeTrack(1) }.keyboardShortcut(.upArrow, modifiers: .option).disabled(model.isGuitarTrack)
                Button("Transpose Track Down") { model.transposeTrack(-1) }.keyboardShortcut(.downArrow, modifiers: .option).disabled(model.isGuitarTrack)
                Divider()
                StyleJobItems(model: model)
            }.disabled(!inStyle)
            Divider()
            Group {
                Button("Next Section") { model.stepSection(1) }.keyboardShortcut("]")
                Button("Previous Section") { model.stepSection(-1) }.keyboardShortcut("[")
            }.disabled(isBusy || model.welcoming || model.workspace != .styles)
        }
        CommandGroup(replacing: .help) {
            Button("Welcome to Arranger Bench") { model.showWelcome() }.disabled(isBusy)
            Button("Try It on Your Keyboard…") { model.showTestKit() }.disabled(isBusy)
            Link("Arranger Bench Help", destination: URL(string: "https://github.com/idangmalka/arranger-bench#readme")!)
            Link("Report a Problem", destination: URL(string: "https://github.com/idangmalka/arranger-bench/issues")!)
        }
    }
}

struct ProcessItems: View {
    let model: AppModel
    /// The samples a right-click was on. They are selected first, because every command works on the selection.
    var clicked: Set<UUID>?
    var body: some View { Group { items }.disabled(clicked?.isEmpty ?? model.targetIDs.isEmpty) }
    private func choose() { if let clicked { model.selection = clicked } }
    @ViewBuilder private var items: some View {
        Button("Normalize") { choose(); model.process("Normalize", "Normalizing…") { $0.normalize(); return nil } }
        Button("Match Loudness") { choose(); model.matchLoudness() }
        Divider()
        Button("Trim Silence Before Attack") { choose(); model.process("Trim Attack", "Trimming…") { $0.trimAttack(); return nil } }
        Button("Soften Attack (5 ms)") { choose(); model.process("Soften Attack", "Working…") { $0.fadeIn(ms: 5); return nil } }
        Button("Fade Out (50 ms)") { choose(); model.fadeOut() }
        Divider()
        Button("Find Loop") { choose(); model.autoLoop() }
        Button("Crossfade Loop (20 ms)") {
            choose()
            model.process("Crossfade Loop", "Working…") { z in guard z.validLoop != nil else { return "“\(z.name)” has no loop." }; return z.crossfadeLoop() ? nil : "“\(z.name)” loops from its very start, so there is no audio before the loop to blend in." }
        }
        Button("Remove Loop") { choose(); model.process("Remove Loop", "Working…") { $0.loop = nil; return nil } }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var drop: String?
    @State private var height: CGFloat = 680

    private var title: String { model.projectURL?.deletingPathExtension().lastPathComponent ?? "Untitled" }

    var body: some View {
        // Samples gives up its keyboard while the details are open in a small window.
        NewsArea(least: model.workspace == .samples ? 475 : 500) {
            Group {
                if model.welcoming { WelcomeView() } else {
                    switch model.workspace {
                    case .library: LibraryView(library: model.library)
                    case .samples: SamplesView()
                    case .styles: StylesView()
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(title)
        .navigationSubtitle(model.isDirty ? "Edited" : "")
        .background(GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { height = g.size.height } })
        .background(WindowMark(edited: model.isDirty, url: model.projectURL))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Workspace", selection: $model.workspace) { ForEach(Workspace.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.midiOn, !model.devices.isEmpty {
                    Image(systemName: "pianokeys").foregroundStyle(model.heldKeys.isEmpty ? .secondary : Color.accentColor)
                        .help("Listening to \(model.devices.joined(separator: ", "))").accessibilityLabel("MIDI connected")
                }
                Toggle(isOn: $model.showsTyping) { Label("Musical Typing", systemImage: "keyboard") }
                    .help("Play with the Mac's keyboard (⌘K)")
                Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }.help("Open samples, banks, styles or a project")
                Button { model.showExport() } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export for your keyboard").disabled(!model.canExport || model.welcoming)
            }
        }
        .onDrop(of: [.fileURL], delegate: FileDrop(model: model, text: $drop))
        .overlay {
            if let drop {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(4)
                    .overlay { Text(drop).font(.title2.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 12).background(.regularMaterial, in: Capsule()) }
                    .allowsHitTesting(false)
            }
        }
        .disabled(model.busy)
        .overlay { if let p = model.progress { ProgressCard(progress: p) } }
        .sheet(item: $model.export) { k in Group { if k == .testKit { KeyboardTestKitSheet() } else { ExportSheet(kind: k) } }.environmentObject(model).environment(\.sheetRoom, height) }
        .sheet(item: $model.styleJob) { j in StyleJobSheet(job: j).environmentObject(model).environment(\.sheetRoom, height) }
        .sheet(item: $model.styleChoice) { StyleChooser(choice: $0).environmentObject(model) }
    }
}

/// Says what a drop would do, and refuses files the app cannot open.
struct FileDrop: DropDelegate {
    let model: AppModel
    @Binding var text: String?

    /// Nil if none of the files can be opened. Looks at names only, because it runs while the pointer moves.
    static func promise(_ urls: [URL]) -> String? {
        // These only name sounds, or cannot be read yet, so alone they open nothing.
        let types = Set(urls.map { $0.pathExtension.lowercased() }).subtracting(["pcg", "pdc"])
        func has(_ l: [String]) -> Bool { !types.isDisjoint(with: l) }
        func holdsBanks(_ u: URL) -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: u.path))?.contains { $0.uppercased() == "PCM" || $0.lowercased().hasSuffix(".pcm") } ?? false }
        if has([Project.fileExtension]) { return "Drop to open the project" }
        if has(["pcm"]) { return "Drop to show in Library" }
        if has(AppModel.styleTypes) { return "Drop to open the style" }
        if has(AppModel.audioTypes + AppModel.bankTypes) { return "Drop to open in Samples" }
        let folders = urls.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        return folders.isEmpty ? nil : folders.contains(where: holdsBanks) && !types.contains("set") && !types.contains("kst") ? "Drop to show in Library" : "Drop to open the folder"
    }
    private var dragged: [URL] { NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }

    func validateDrop(info: DropInfo) -> Bool { let u = dragged; return !model.busy && info.hasItemsConforming(to: [.fileURL]) && (u.isEmpty || Self.promise(u) != nil) }
    func dropEntered(info: DropInfo) { text = Self.promise(dragged) ?? "Drop to open" }
    func dropExited(info: DropInfo) { text = nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
    func performDrop(info: DropInfo) -> Bool {
        text = nil
        let urls = dragged
        if !urls.isEmpty { model.open(urls); return true }
        // Some apps hand over their files only after the drop.
        let items = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            var got: [URL] = []
            for i in items { if let u = await withCheckedContinuation({ c in _ = i.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }) { got.append(u) } }
            model.open(got)
        }
        return !items.isEmpty
    }
}

/// Picks one style from a Korg bank, a .SET folder or several files.
struct StyleChooser: View {
    @EnvironmentObject var model: AppModel
    let choice: AppModel.StyleChoice
    @State private var search = ""
    @State private var picked: AppModel.StyleChoice.Entry?

    private var shown: [AppModel.StyleChoice.Entry] { search.isEmpty ? choice.entries : choice.entries.filter { $0.name.localizedCaseInsensitiveContains(search) } }
    private func open(_ e: AppModel.StyleChoice.Entry?) {
        guard let e else { return }
        // Busy until then, so that nothing else starts in between. The sheet must close before a question can open.
        model.progress = .init(text: "Opening “\(e.name)”…")
        model.styleChoice = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.progress = nil; model.openStyle(e, set: choice.set) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let pads = choice.entries.filter(\.isPad).count, styles = choice.entries.count - pads
            Text(styles == 0 ? "Choose a Pad" : "Choose a Style").font(.title2.bold())
            TextField("Search \(styles == 0 ? "" : "\(styles) style\(styles == 1 ? "" : "s")")\(styles > 0 && pads > 0 ? " and " : "")\(pads == 0 ? "" : "\(pads) pad\(pads == 1 ? "" : "s")")", text: $search).textFieldStyle(.roundedBorder)
            List(selection: $picked) {
                ForEach(choice.files, id: \.self) { u in
                    let here = shown.filter { $0.url == u }
                    // A Pa5X style holds pads of its own.
                    ForEach([false, true], id: \.self) { pad in
                        let list = here.filter { $0.isPad == pad }
                        if !list.isEmpty { Section(pad ? "\(u.lastPathComponent), pads" : u.lastPathComponent) { ForEach(list) { Text($0.name).tag($0) } } }
                    }
                }
            }
            .contextMenu(forSelectionType: AppModel.StyleChoice.Entry.self) { _ in } primaryAction: { open($0.first) }
            if let s = choice.set {
                HStack {
                    Text("This set also holds \(s.bankCount).")
                    Spacer()
                    Button("Show in Library") { model.styleChoice = nil; model.showInLibrary(s) }
                }
            }
            if !choice.skipped.isEmpty { Text(choice.skipped.count == 1 ? choice.skipped[0] : "\(choice.skipped.count) things are not listed. Point here to see why.").lineLimit(3).font(.callout).foregroundStyle(.secondary).help(choice.skipped.joined(separator: "\n")) }
            HStack {
                Spacer()
                Button("Cancel") { model.styleChoice = nil }.keyboardShortcut(.cancelAction)
                Button("Open") { open(picked) }.keyboardShortcut(.defaultAction).disabled(picked == nil)
            }
        }.padding(20).frame(width: 420, height: 520)
    }
}

/// Puts the unsaved dot in the close button and the project's icon in the title bar.
private struct WindowMark: NSViewRepresentable {
    var edited: Bool, url: URL?
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { v.window?.isDocumentEdited = edited; v.window?.representedURL = url }
    }
}
