import BenchCore
import SwiftUI

struct StylesView: View {
    @EnvironmentObject var model: AppModel
    /// Names the sounds of an opened Korg set. Without it the mixer shows their numbers.
    var soundName: (KorgSetIndex.Address) -> String? = { _ in nil }
    @AppStorage("showChecklist") private var showsChecklist = false

    var body: some View {
        HSplitView {
            PartList().frame(minWidth: 180, idealWidth: 200, maxWidth: 260)
            VStack(spacing: 0) {
                transport
                Divider()
                if model.cv != nil {
                    MixerView(soundName: soundName)
                    Divider()
                    PianoRoll()
                } else {
                    ContentUnavailableView {
                        Label("\(model.part.title), chord variation \(model.part.cv) is empty", systemImage: "pianokeys")
                    } description: {
                        if model.part.cv > 1 { Text("It starts as a copy of chord variation 1.") }
                    } actions: { Button("Create") { model.createPart() } }.frame(maxHeight: .infinity)
                }
            }.frame(minWidth: showsChecklist ? 580 : 780, maxWidth: .infinity, maxHeight: .infinity)
            if showsChecklist { ChecklistPanel().frame(minWidth: 230, idealWidth: 280, maxWidth: 360, maxHeight: .infinity) }
        }
    }

    private var transport: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { model.togglePlay() } label: { Image(systemName: model.playing ? "stop.fill" : "play.fill").frame(width: 18) }
                    .help("Play or stop (Space)").accessibilityLabel(model.playing ? "Stop" : "Play")
                Button { model.toggleRecord() } label: {
                    // A colour set here would stay when the button is disabled, so there is one only while recording.
                    if model.recording { Image(systemName: "record.circle").foregroundStyle(.red).frame(width: 18) } else { Image(systemName: "record.circle").frame(width: 18) }
                }
                    .help(model.devices.isEmpty ? "Connect a MIDI keyboard to record" : "Record from \(model.devices.joined(separator: ", ")) into \(model.track.title)")
                    .disabled(model.devices.isEmpty).accessibilityLabel("Record").accessibilityValue(model.recording ? "On" : "Off")
                Toggle(isOn: $model.click) { Image(systemName: "metronome") }.toggleStyle(.button).help("Metronome").accessibilityLabel("Metronome")
                Divider().frame(height: 18)
                Picker("Hear on chord", selection: $model.chordType) { ForEach(Style.previewChords, id: \.self) { Text($0).tag($0) } }.fixedSize().accessibilityLabel("Hear on chord")
                    .help("A rough preview of how the style follows chords. The keyboard's own chord tables will differ.")
                if model.chordType != Style.previewChords[0] {
                    Picker("Root", selection: $model.chordRoot) { ForEach(0..<12, id: \.self) { Text(String(noteName($0 + 60).dropLast())).tag($0) } }.labelsHidden().fixedSize()
                    Text("approximate").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Plays with the Mac's built-in sounds").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.disabled(model.cv == nil)
            HStack(spacing: 14) {
                NameField(label: "Style name", value: model.style.name) { n in model.editStyle("Rename Style") { $0.name = n } }.frame(minWidth: 90, idealWidth: 180, maxWidth: 180)
                HStack(spacing: 4) {
                    EntryField(label: "Tempo", shown: model.style.bpm.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) { t in
                        guard let v = Double(t.replacingOccurrences(of: ",", with: ".")) else { return }
                        model.editStyle("Change Tempo") { $0.bpm = min(max(v, 30), 300); $0.tempoUnknown = nil }
                    }.frame(width: 56)
                    if model.style.tempoUnknown == true { WarningMark() }
                    Text(model.style.tempoUnknown == true ? "BPM ?" : "BPM").foregroundStyle(model.style.tempoUnknown == true ? .primary : .secondary)
                        .accessibilityLabel(model.style.tempoUnknown == true ? "Tempo not known. The file named none." : "Beats per minute")
                        .help(model.style.tempoUnknown == true ? "The file named no tempo. Type the real one." : "Beats per minute")
                }
                if let cv = model.cv {
                    // Notes past the end are kept, so shortening and lengthening again loses nothing.
                    Stepper("\(cv.bars) bar\(cv.bars == 1 ? "" : "s")", value: Binding(get: { cv.bars }, set: { v in model.editPart("Change Length", merge: "bars") { $0.bars = v } }), in: 1...max(32, cv.bars))
                        .accessibilityLabel("Length").accessibilityValue("\(cv.bars) bar\(cv.bars == 1 ? "" : "s")")
                    let hidden = hiddenNotes(cv)
                    if hidden > 0 { HStack(spacing: 3) { WarningMark(); Text("\(hidden) past the end").font(.caption) }.fixedSize().accessibilityElement(children: .combine).help("These notes are kept here but will not play or export. Add bars to bring them back.") }
                    Picker("Time", selection: Binding(get: { "\(cv.beats)/\(cv.beatUnit)" }, set: { s in
                        let p = s.split(separator: "/").compactMap { Int($0) }
                        model.editPart("Change Time Signature") { $0.beats = p[0]; $0.beatUnit = p[1] }
                    })) {
                        let common = ["2/4", "3/4", "4/4", "5/4", "5/8", "6/8", "7/8", "9/8", "12/8"], now = "\(cv.beats)/\(cv.beatUnit)"
                        ForEach(common.contains(now) ? common : common + [now], id: \.self) { Text($0).tag($0) }
                    }.fixedSize().accessibilityLabel("Time signature")
                    if !cv.chords.isEmpty {
                        Text("For \(cv.chords.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary).lineLimit(1).help("Chords this variation was written for: \(cv.chords.joined(separator: ", "))")
                    }
                }
                Spacer(minLength: 0)
                Toggle(isOn: $showsChecklist) {
                    HStack(spacing: 4) { Image(systemName: "checklist"); Text("Checklist"); if !model.checks.isEmpty { Text("\(model.checks.count)").monospacedDigit().foregroundStyle(.secondary) } }
                }.toggleStyle(.button).fixedSize().help("What to set on the keyboard, and what differs from the original").accessibilityLabel("Checklist, \(model.checks.count) entries")
            }
        }.padding(10)
    }
    private func hiddenNotes(_ cv: ChordVariation) -> Int {
        let end = cv.length(model.style.ppq)
        return cv.tracks.reduce(0) { $0 + $1.notes.count { $0.tick >= end } }
    }
}

extension AppModel {
    func createPart() {
        editStyle("Create Section") { s in
            // A new chord variation starts as a copy of the first one, which is usually what gets varied.
            s.parts[part] = s.parts[PartID(part.element, part.number)] ?? Style.template().parts[PartID(part.element, part.number)]!
        }
    }
    func copyPart(to dest: PartID) {
        commitEdits()
        guard let c = cv else { return }
        editStyle("Copy Section") { $0.parts[dest] = c }
        select(dest)
    }
    /// Changes the notes of the current track, here or in every section.
    /// Without `commands`, sections where it holds Guitar Mode commands are left out.
    func editTrack(_ name: String, everywhere: Bool, commands: Bool = true, _ change: (inout [StyleNote]) -> Void) {
        editStyle(name) { s in for p in everywhere ? Array(s.parts.keys) : [part] { if let d = s.parts[p]?.tracks[track.rawValue], commands || !d.isGuitar { change(&s.parts[p]!.tracks[track.rawValue].notes) } } }
    }
}

private struct PartList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { PartID(model.part.element, model.part.number) }, set: { if let p = $0 { model.select(p) } })) {
                ForEach(PartID.Element.allCases, id: \.self) { e in
                    Section(e.title) {
                        ForEach(1...e.count, id: \.self) { n in
                            let used = (1...e.chordVariations).filter { model.style.parts[PartID(e, n, $0)]?.isEmpty == false }.count
                            HStack {
                                Text(PartID(e, n).title)
                                Spacer()
                                SectionMarks(checks: SectionMarks.marking(model.checks) { $0.element == e && $0.number == n })
                                Text(used == 0 ? "empty" : "\(used) CV").font(.caption).foregroundStyle(.secondary)
                            }.tag(PartID(e, n))
                        }
                    }
                }
            }.listStyle(.sidebar)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Chord variation").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(1...model.part.element.chordVariations, id: \.self) { n in
                        let id = PartID(model.part.element, model.part.number, n), on = id == model.part, empty = model.style.parts[id]?.isEmpty != false, marks = SectionMarks.marking(model.checks) { $0 == id }
                        Button { model.select(id) } label: {
                            Text("\(n)").frame(width: 24, height: 22)
                                .background(on ? Color.accentColor : Color.secondary.opacity(empty ? 0.08 : 0.25), in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(on ? Color.white : empty ? Color.secondary : Color.primary)
                                .overlay(alignment: .topTrailing) { if marks.contains(where: \.kind.needsALook) { Circle().fill(.orange).frame(width: 6, height: 6).padding(2) } }
                        }.buttonStyle(.plain).help(SectionMarks.text(marks)).accessibilityLabel("Chord variation \(n)").accessibilityValue(empty ? "empty" : SectionMarks.text(marks)).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                Menu("Copy This To") {
                    ForEach(PartID.Element.allCases, id: \.self) { e in
                        Menu(e.title) {
                            ForEach(1...e.count, id: \.self) { n in
                                ForEach(1...e.chordVariations, id: \.self) { c in
                                    let id = PartID(e, n, c)
                                    Button("\(id.title), CV \(c)\(model.style.parts[id]?.isEmpty == false ? " (replace)" : "")") { model.copyPart(to: id) }.disabled(id == model.part)
                                }
                            }
                        }
                    }
                }.disabled(model.cv == nil)
                Button("Delete This Variation") { model.editStyle("Delete Section") { $0.parts[model.part] = nil } }.disabled(model.cv == nil)
            }.controlSize(.small).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MixerView: View {
    @EnvironmentObject var model: AppModel
    /// The name of a Korg sound, when a set with that sound is open.
    var soundName: (KorgSetIndex.Address) -> String? = { _ in nil }
    @AppStorage("showMixer") private var open = true
    private let chords = ["Maj", "m", "7", "m7", "Maj7", "dim", "sus4"]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow {
                Button { open.toggle() } label: {
                    HStack(spacing: 4) { Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 10); Text("Track") }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(open ? "Show only the current track, to make room for the notes" : "Show all tracks")
                    .accessibilityLabel(open ? "Collapse the mixer" : "Expand the mixer")
                Text("").gridCellColumns(2); Text("Sound"); Text("Recorded in").help("The key and chord this track was played in. Set the same Key/Chord on the keyboard.")
                Text("Volume").help("Heard here and listed in the keyboard notes. Set it by hand on the keyboard."); Text("Expression"); Text(""); Text(model.cv?.tracks.contains { !Self.settings($0).isEmpty } == true ? "On the keyboard" : "").help(Self.settingsHelp)
            }.font(.caption).foregroundStyle(.secondary)
            ForEach(StyleTrack.allCases.filter { open || $0 == model.track }) { row($0) }
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ t: StyleTrack) -> some View {
        let d = model.cv?.tracks[t.rawValue] ?? TrackData(), on = model.track == t
        return GridRow {
            Button { model.track = t } label: {
                HStack {
                    Text(t.title).fontWeight(on ? .semibold : .regular)
                    Spacer()
                    Text(d.notes.isEmpty ? "" : "\(d.notes.count)").font(.caption).opacity(0.7)
                }.padding(.horizontal, 6).padding(.vertical, 2).contentShape(Rectangle())
                    .background(on ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).frame(minWidth: 84, maxWidth: 100).accessibilityLabel("\(t.title), \(d.notes.count) notes").accessibilityAddTraits(on ? .isSelected : [])
            TogglePad(text: "M", label: "Mute \(t.title)", on: model.muted.contains(t.rawValue), color: .accentColor) { model.muted.formSymmetricDifference([t.rawValue]); model.refreshPlayback() }
            TogglePad(text: "S", label: "Solo \(t.title)", on: model.solo == t.rawValue, color: .yellow) { model.solo = model.solo == t.rawValue ? nil : t.rawValue; model.refreshPlayback() }
            soundMenu(t, d).frame(minWidth: 94, maxWidth: 190)
            sourceMenu(t, d).frame(width: 80)
            number("Volume", d.volume, t, \.volume)
            ExpressionSlider(track: t, value: d.expression ?? 127)
            settings(t, d)
        }
        .controlSize(.small).opacity(model.effectiveMutes.contains(t.rawValue) ? 0.5 : 1)
    }

    static let settingsHelp = "Track settings of the original that a MIDI file cannot carry: the Track Type, the Note Transposition Table (NTT) and the key range. Set them on the keyboard."
    /// What stands out comes first, because the column may be narrow.
    static func settings(_ d: TrackData) -> [String] {
        guard !d.notes.isEmpty else { return [] }
        let usual = d.ntt == TrackData.usualNTT
        return [d.trackType.map { "\($0) track" }, usual ? nil : d.nttName, d.keyRange, d.unknownSettings == true ? "unknown settings" : nil, usual ? d.nttName : nil].compactMap { $0 }
    }
    private func settings(_ t: StyleTrack, _ d: TrackData) -> some View {
        let all = Self.settings(d), plain = all == [d.nttName] && d.ntt == TrackData.usualNTT, text = all.joined(separator: ", ")
        return HStack(spacing: 4) {
            if d.isGuitar, !d.notes.isEmpty { Image(systemName: "guitars.fill").accessibilityHidden(true) }
            Text(text).lineLimit(1).truncationMode(.tail)
        }.font(.caption).foregroundStyle(plain ? .secondary : .primary).frame(minWidth: 88, maxWidth: .infinity, alignment: .leading)
            .help(text.isEmpty ? Self.settingsHelp : "\(t.title): \(text)").accessibilityElement(children: .ignore).accessibilityLabel(text.isEmpty ? "" : "\(t.title) on the keyboard: \(text)").accessibilityHidden(text.isEmpty)
    }

    @ViewBuilder private func sourceMenu(_ t: StyleTrack, _ d: TrackData) -> some View {
        if t.isDrums { Text("") } else {
            Menu(d.source?.name ?? "Not set") {
                Button("Not set") { model.editPart("Key/Chord") { $0.tracks[t.rawValue].source = nil } }
                ForEach(0..<12, id: \.self) { r in
                    Menu(SourceChord(root: r, type: "Maj").name) {
                        ForEach(chords, id: \.self) { c in Button(SourceChord(root: r, type: c).name) { model.editPart("Key/Chord") { $0.tracks[t.rawValue].source = SourceChord(root: r, type: c) } } }
                    }
                }
            }.accessibilityLabel("\(t.title) recorded in").accessibilityValue(d.source?.name ?? "Not set")
        }
    }

    private static let kits = [(0, "Standard"), (8, "Room"), (16, "Power"), (24, "Electronic"), (25, "Analog"), (32, "Jazz"), (40, "Brush"), (48, "Orchestra")]
    static func title(_ t: StyleTrack, _ d: TrackData, _ soundName: (KorgSetIndex.Address) -> String?) -> String {
        guard let p = d.program else { return "Not set" }
        if let m = d.bankMSB, let l = d.bankLSB, let name = soundName(.init(msb: m, lsb: l, program: p)) { return name }
        let gm = d.bankMSB == nil || d.bankMSB == (t.isDrums ? 120 : 121)
        // From 64 up, the second bank number points to sounds a user loaded, whose names are not in the file.
        if gm, (d.bankLSB ?? 0) >= 64 { return "User sound" }
        if !gm { return "Korg \(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\(p)" }
        return t.isDrums ? (kits.first { $0.0 == p }?.1).map { "\($0) kit" } ?? "Drum kit \(p)" : GM.programs[min(127, max(0, p))]
    }
    private func soundMenu(_ t: StyleTrack, _ d: TrackData) -> some View {
        let title = Self.title(t, d, soundName)
        return Menu(title) {
            if t.isDrums {
                ForEach(Self.kits, id: \.0) { k in Button(k.1) { set(t, 120, k.0) } }
            } else {
                let families = ["Piano", "Chromatic", "Organ", "Guitar", "Bass", "Strings", "Ensemble", "Brass", "Reed", "Pipe", "Lead", "Pad", "Effects", "World", "Percussive", "Noises"]
                ForEach(families.indices, id: \.self) { f in
                    Menu(families[f]) { ForEach(f * 8..<f * 8 + 8, id: \.self) { p in Button(GM.programs[p]) { set(t, 121, p) } } }
                }
            }
            Divider()
            Button("Bank and Program Numbers…") { model.numbersFor = t }
            Button("Use This Sound in Every Section") {
                model.editStyle("Set Sound Everywhere") { s in
                    guard let d = s.parts[model.part]?.tracks[t.rawValue] else { return }
                    for p in s.parts.keys { s.parts[p]!.tracks[t.rawValue].bankMSB = d.bankMSB; s.parts[p]!.tracks[t.rawValue].bankLSB = d.bankLSB; s.parts[p]!.tracks[t.rawValue].program = d.program }
                }
            }
        }
        .help((d.program.map { "Bank \(d.bankMSB ?? 0).\(d.bankLSB ?? 0), program \($0). " } ?? "") + "The menu lists General MIDI sounds. For a Korg sound, choose Bank and Program Numbers.")
        .popover(isPresented: Binding(get: { model.numbersFor == t }, set: { if !$0, model.numbersFor == t { model.numbersFor = nil } }), arrowEdge: .bottom) { SoundNumbers(track: t).environmentObject(model) }
        .accessibilityLabel("\(t.title) sound").accessibilityValue(title)
    }
    private func set(_ t: StyleTrack, _ msb: Int, _ p: Int) {
        model.editPart("Choose Sound") { $0.tracks[t.rawValue].bankMSB = msb; $0.tracks[t.rawValue].bankLSB = 0; $0.tracks[t.rawValue].program = p }
    }
    private func number(_ label: String, _ v: Int?, _ t: StyleTrack, _ key: WritableKeyPath<TrackData, Int?>) -> some View { NumberEntry(label: label, value: v, track: t, key: key).frame(width: 40) }
}

/// One number of a track, from 0 to 127, or none.
private struct NumberEntry: View {
    @EnvironmentObject var model: AppModel
    let label: String, value: Int?, track: StyleTrack, key: WritableKeyPath<TrackData, Int?>
    var body: some View {
        let t = track, key = key
        EntryField(label: "\(t.title) \(label)", shown: value.map(String.init) ?? "", placeholder: "–") { text in
            let text = text.trimmingCharacters(in: .whitespaces)
            guard text.isEmpty || Int(text) != nil else { return }
            model.editPart("Change \(label)") { $0.tracks[t.rawValue][keyPath: key] = Int(text).map { min(max($0, 0), 127) } }
        }.multilineTextAlignment(.trailing)
    }
}

/// The numbers Korg's sound lists give, for a sound that has no name here.
struct SoundNumbers: View {
    @EnvironmentObject var model: AppModel
    let track: StyleTrack
    var body: some View {
        let d = model.cv?.tracks[track.rawValue] ?? TrackData()
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            Text("\(track.title) sound").font(.headline).gridCellColumns(2)
            GridRow { Text("Bank (CC 0)"); NumberEntry(label: "Bank", value: d.bankMSB, track: track, key: \.bankMSB).frame(width: 56) }
            GridRow { Text("Bank LSB (CC 32)"); NumberEntry(label: "Bank LSB", value: d.bankLSB, track: track, key: \.bankLSB).frame(width: 56) }
            GridRow { Text("Program"); NumberEntry(label: "Program", value: d.program, track: track, key: \.program).frame(width: 56) }
            Text("From the sound list in your keyboard's manual.").font(.caption).foregroundStyle(.secondary).gridCellColumns(2)
        }.padding(14)
    }
}

/// Heard at once while dragging; stored as one edit when released.
private struct ExpressionSlider: View {
    @EnvironmentObject var model: AppModel
    let track: StyleTrack, value: Int
    @State private var draft: Double?
    var body: some View {
        Slider(value: Binding(get: { draft ?? Double(value) }, set: { v in
            if draft == nil { commit(Int(v)) } else { draft = v; model.stylePlayer.setExpression(Int(v), track: track) }
        }), in: 0...127) { editing in
            if editing { draft = Double(value) } else if let d = draft { draft = nil; commit(Int(d)) }
        }.frame(minWidth: 34, maxWidth: 120).accessibilityLabel("\(track.title) expression")
        Text("\(Int(draft ?? Double(value)))").monospacedDigit().frame(width: 28, alignment: .trailing)
    }
    private func commit(_ v: Int) { model.editPart("Change Expression", merge: "expression\(track.id)") { $0.tracks[track.rawValue].expression = v } }
}
