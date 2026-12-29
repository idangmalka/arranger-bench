import BenchCore
import SwiftUI

/// The first screen of the first start. It asks for the keyboard once and shows the three ways to begin.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Welcome to Arranger Bench").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Picker("Your keyboard", selection: Binding(get: { model.keyboard }, set: { model.choose($0) })) { ForEach(KeyboardModel.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                Text("Exports are made to fit it. You can change it later in Settings.").foregroundStyle(.secondary)
            }
            VStack(spacing: 10) {
                row("Browse sample banks", "Open a SET or KST folder, or its PCM folder. Listen, and pick what you need.", "square.stack.3d.up")
                row("Make a multisample", "Open or drop recordings. The app finds their root keys.", "pianokeys")
                row("Edit a style", "Open a style file, a SET or KST folder, or a MIDI file.", "music.note.list")
            }
            Button(model.hasWork ? "Back to My Project" : "Start with an Empty Project") { model.endWelcome() }.buttonStyle(.link)
        }.frame(width: 520).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func row(_ title: String, _ about: String, _ symbol: String) -> some View {
        Button { model.openPanel() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).frame(width: 32).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
            }.padding(12).contentShape(Rectangle())
        }.buttonStyle(.plain).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
    }
}
