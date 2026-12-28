import BenchCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.activate(ignoringOtherApps: true) }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = model, m.samplesDirty || m.styleDirty else { return .terminateNow }
            return m.confirm("Quit without exporting?", "Your latest changes have not been exported and will be lost.", "Quit") ? .terminateNow : .terminateCancel
        }
    }
    func application(_ a: NSApplication, open urls: [URL]) { MainActor.assumeIsolated { model?.open(urls) } }
}

@main
struct ArrangerBenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Arranger Bench", id: "main") {
            ContentView().environmentObject(model).frame(minWidth: 980, minHeight: 640)
                .onAppear {
                    delegate.model = model
                    #if DEBUG
                    DebugSnapshot.runIfAsked(model)
                    #endif
                }
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Style") { model.newStyle() }.keyboardShortcut("n")
                Button("Open…") { model.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Export Style for Korg (MIDI)…") { model.exportStyle() }.keyboardShortcut("e")
                Button("Export This Chord Variation…") { model.exportPart() }.disabled(model.cv == nil)
                Divider()
                Button("Export Korg Bank (KSC, KMP, KSF)…") { model.exportKorg() }.keyboardShortcut("k").disabled(model.current.zones.isEmpty)
                Button("Export SoundFont…") { model.exportSoundFont() }.disabled(model.current.zones.isEmpty)
                Button("Export WAV Files…") { model.exportWavs() }.disabled(model.current.zones.isEmpty)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z").disabled(!model.canUndo)
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            CommandGroup(after: .toolbar) {
                Button("Samples") { model.workspace = .samples }.keyboardShortcut("1")
                Button("Styles") { model.workspace = .styles }.keyboardShortcut("2")
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropping = false

    var body: some View {
        Group {
            switch model.workspace {
            case .samples: SamplesView()
            case .styles: StylesView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Workspace", selection: $model.workspace) {
                    ForEach(Workspace.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }.help("Open samples, banks or styles")
                if model.workspace == .samples {
                    Menu {
                        Button("Korg bank (KSC, KMP, KSF)…") { model.exportKorg() }
                        Button("SoundFont (SF2)…") { model.exportSoundFont() }
                        Button("WAV files…") { model.exportWavs() }
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .disabled(model.current.zones.isEmpty)
                } else {
                    Button { model.exportStyle() } label: { Label("Export for Korg", systemImage: "square.and.arrow.up") }
                        .help("Export the whole style as a MIDI file the keyboard can import")
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in model.open(urls); return true } isTargeted: { dropping = $0 }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(4).allowsHitTesting(false) } }
        .overlay {
            if let b = model.busy {
                ProgressView(b).padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .disabled(model.busy != nil)
        .sheet(item: $model.notice) { n in
            VStack(alignment: .leading, spacing: 12) {
                Text(n.title).font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(n.lines.enumerated()), id: \.offset) { Text($0.element).fixedSize(horizontal: false, vertical: true) }
                    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("OK") { model.notice = nil }.keyboardShortcut(.defaultAction) }
            }.padding(20).frame(width: 460)
        }
    }
}
