import BenchCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var waiting: [URL] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        // Space plays the style, unless someone is typing.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                guard let m = self?.model, e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      m.workspace == .styles, m.export == nil, m.notice == nil, m.styleChoice == nil, let w = e.window, w.sheetParent == nil, !(w is NSPanel),
                      !(w.firstResponder is NSText) else { return e }
                if !e.isARepeat { m.togglePlay() }
                return nil
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = model else { return .terminateNow }
            m.commitEdits()
            guard m.busy != nil || m.isDirty else { m.finish(); return .terminateNow }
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
        if let b = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })?.standardWindowButton(.closeButton) {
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
    }

    private var isBusy: Bool { model.busy != nil || model.export != nil || model.styleChoice != nil }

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
            Button("Close") { NSApp.keyWindow?.sheetParent == nil ? NSApp.terminate(nil) : () }.keyboardShortcut("w")
            Button("Save") { model.save() }.keyboardShortcut("s").disabled(isBusy)
            Button("Save As…") { model.save(as: true) }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(isBusy)
            Divider()
            Button("Export…") { model.showExport() }.keyboardShortcut("e")
                .disabled(isBusy || model.workspace == .samples ? isBusy || !model.hasSamples : model.style.exportedParts.isEmpty)
            Button("Export This Chord Variation…") { exportPart() }.disabled(isBusy || model.workspace == .samples || model.cv?.isEmpty != false)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitle) { model.undo() }.keyboardShortcut("z").disabled(isBusy || !model.canUndo && model.pendingEdit == nil)
            Button(model.redoTitle) { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(isBusy || !model.canRedo)
        }
        CommandGroup(after: .toolbar) {
            Button("Samples") { model.workspace = .samples }.keyboardShortcut("1")
            Button("Styles") { model.workspace = .styles }.keyboardShortcut("2")
            Divider()
        }
        CommandMenu("Sample") {
            Group {
                Button("Detect Pitch") { model.detect() }.keyboardShortcut("d")
                Button("Auto Map") { model.editSamples("Auto Map") { $0.autoMap() } }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Drum Map") { model.drumMap() }
                Button("Velocity Layers") { model.layerByLoudness() }
                Divider()
                ProcessItems(model: model)
            }.disabled(isBusy || model.workspace != .samples || model.current.zones.isEmpty)
        }
        CommandGroup(replacing: .help) {
            Link("Arranger Bench Help", destination: URL(string: "https://github.com/idangmalka/arranger-bench#readme")!)
            Link("Report a Problem", destination: URL(string: "https://github.com/idangmalka/arranger-bench/issues")!)
        }
    }

    private func exportPart() {
        model.commitEdits()
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(SamplePlan.clean(model.style.name)) \(model.part.marker).mid"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try model.style.midi(only: model.part, for: model.keyboard).data().write(to: u, options: .atomic)
            model.notice = .init(title: "Exported “\(u.lastPathComponent)”", lines: model.keyboard.singleSteps(model.part).enumerated().map { "\($0 + 1). \($1)" }, reveal: u)
        } catch { model.fail("Export failed", error) }
    }
}

struct ProcessItems: View {
    let model: AppModel
    var body: some View {
        Button("Normalize") { model.process("Normalize", "Normalizing…") { $0.normalize(); return nil } }
        Button("Match Loudness") { model.matchLoudness() }
        Divider()
        Button("Trim Silence Before Attack") { model.process("Trim Attack", "Trimming…") { $0.trimAttack(); return nil } }
        Button("Soften Attack (5 ms)") { model.process("Soften Attack", "Working…") { $0.fadeIn(ms: 5); return nil } }
        Button("Fade Out (50 ms)") { model.process("Fade Out", "Working…") { $0.fadeOut(ms: 50); return nil } }
        Divider()
        Button("Find Loop") { model.autoLoop() }
        Button("Crossfade Loop (20 ms)") {
            model.process("Crossfade Loop", "Working…") { z in guard z.validLoop != nil else { return "“\(z.name)” has no loop." }; z.crossfadeLoop(); return nil }
        }
        Button("Remove Loop") { model.process("Remove Loop", "Working…") { $0.loop = nil; return nil } }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false

    private var title: String { model.projectURL?.deletingPathExtension().lastPathComponent ?? "Untitled" }

    var body: some View {
        Group {
            switch model.workspace {
            case .samples: SamplesView()
            case .styles: StylesView()
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(model.isDirty ? "Edited" : "")
        .background(WindowMark(edited: model.isDirty, url: model.projectURL))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Workspace", selection: $model.workspace) { ForEach(Workspace.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !model.devices.isEmpty {
                    Image(systemName: "pianokeys").foregroundStyle(model.heldKeys.isEmpty ? .secondary : Color.accentColor)
                        .help("Listening to \(model.devices.joined(separator: ", "))").accessibilityLabel("MIDI connected")
                }
                Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }.help("Open samples, banks, styles or a project")
                Button { model.showExport() } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export for your keyboard")
                    .disabled(model.workspace == .samples ? !model.hasSamples : model.style.exportedParts.isEmpty)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.open(urls); return true } isTargeted: { dropping = $0 }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(4).allowsHitTesting(false) } }
        .disabled(model.busy != nil)
        .overlay { if let b = model.busy { ProgressView(b).padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)) } }
        .sheet(item: $model.export) { ExportSheet(kind: $0).environmentObject(model) }
        .sheet(item: $model.styleChoice) { StyleChooser(choice: $0).environmentObject(model) }
        .sheet(item: $model.notice) { NoticeView(notice: $0).environmentObject(model) }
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
        // Busy until then, so that nothing else starts in between. The sheet must close before a notice can open.
        model.busy = "Opening “\(e.name)”…"
        model.styleChoice = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.busy = nil; model.openStyle(e, choice.skipped) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a Style").font(.title2.bold())
            TextField("Search \(choice.entries.count) styles", text: $search).textFieldStyle(.roundedBorder)
            List(selection: $picked) {
                ForEach(Array(Set(choice.entries.map(\.url))).sorted { $0.path < $1.path }, id: \.self) { u in
                    let here = shown.filter { $0.url == u }
                    if !here.isEmpty { Section(u.lastPathComponent) { ForEach(here) { Text($0.name).tag($0) } } }
                }
            }
            .contextMenu(forSelectionType: AppModel.StyleChoice.Entry.self) { _ in } primaryAction: { open($0.first) }
            if !choice.skipped.isEmpty { Text("\(choice.skipped.count) file\(choice.skipped.count == 1 ? "" : "s") could not be read.").font(.caption).foregroundStyle(.secondary).help(choice.skipped.joined(separator: "\n")) }
            HStack {
                Spacer()
                Button("Cancel") { model.styleChoice = nil }.keyboardShortcut(.cancelAction)
                Button("Open") { open(picked) }.keyboardShortcut(.defaultAction).disabled(picked == nil)
            }
        }.padding(20).frame(width: 420, height: 520)
    }
}

struct NoticeView: View {
    @EnvironmentObject var model: AppModel
    let notice: AppModel.Notice
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(notice.title).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(notice.lines.enumerated()), id: \.offset) { Text($0.element).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let u = notice.reveal { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]); model.notice = nil } }
                Spacer()
                Button("OK") { model.notice = nil }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 480)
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
