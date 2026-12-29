import BenchCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(AppModel.playOnSelectKey) private var playOnSelect = !NSWorkspace.shared.isVoiceOverEnabled

    var body: some View {
        Form {
            Picker("Keyboard", selection: Binding(get: { model.keyboard }, set: { model.choose($0) })) { ForEach(KeyboardModel.allCases) { Text($0.rawValue).tag($0) } }
            Text("Exports and their steps are made for this keyboard. A project keeps the one it was saved with.").settingsNote()
            Divider().padding(.vertical, 6)
            Toggle("Play a recording when it is chosen in the Library", isOn: $playOnSelect)
            Text("Off at first when VoiceOver is on, so that speech and sound do not mix.").settingsNote()
            Divider().padding(.vertical, 6)
            Toggle("Play and record from MIDI keyboards", isOn: $model.midiOn)
            Text(model.devices.isEmpty ? "No MIDI keyboard is connected." : "Connected: \(model.devices.joined(separator: ", "))").settingsNote()
        }.padding(24).frame(width: 460)
    }
}

private extension Text {
    func settingsNote() -> some View { font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
