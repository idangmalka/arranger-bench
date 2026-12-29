import BenchCore
import SwiftUI

struct StylesView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("showChecklist") private var showsChecklist = false

    var body: some View {
        HSplitView {
            PartList().frame(minWidth: 180, idealWidth: 200, maxWidth: 260)
            VStack(spacing: 0) {
                transport
                Divider()
                // Also over an empty place, because taking a chord variation away can be what a file can't hold.
                SaveWarning()
                if model.cv != nil {
                    MixerView()
                    Divider()
                    TrackNotes()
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

    /// What the preview plays with, and the same in full.
    static func heardWith(_ model: AppModel) -> (text: String, help: String) {
        let from = model.fromSet, n = model.setTracks.count, all = model.cv?.tracks.count { !$0.notes.isEmpty } ?? 0, mac = "Plays with the Mac's built-in sounds"
        let heard = model.ownTracks, mine = model.cv?.tracks.enumerated().count { heard[$0.offset] != nil && !$0.element.notes.isEmpty } ?? 0
        if model.isPreparingSound { return ("Preparing your sound…", "Your own sound is being prepared. Until then the Mac's sound plays.") }
        if mine > 0 {
            let rest = all - mine - n
            return ("\(mine) of \(all) tracks with your own sounds", "\(mine) of \(all) tracks play your own sounds." + (n > 0 ? " \(n) play with recordings from the set, roughly." : "") + (rest > 0 ? " The others play with the Mac's built-in sounds." : ""))
        }
        guard model.playsSet, model.setSounds != nil else { return (mac, mac + ".") }
        if let t = from.trouble { return ("The set's recordings could not be read", "The set's recordings could not be read, so the Mac's sounds play instead. \(t)") }
        let unread = from.unread.tracks.count, why = "saved in a format that this app cannot read yet, or damaged. The Mac's sounds play instead."
        if n == 0, unread > 0 || from.unread.isAll { return ("The set's sounds can't be read yet", "The set's sounds \(from.unread.isAll ? "" : "for this section ")are \(why)") }
        if n == 0 { return (mac, mac + ".") }
        return ("\(n) of \(all) tracks from the set, roughly", "\(n) of \(all) tracks play with recordings from the set, roughly. The others play with the Mac's built-in sounds." + (unread > 0 ? " The sound\(unread == 1 ? " of 1 track is" : "s of \(unread) tracks are") \(why)" : ""))
    }
    private var transport: some View {
        VStack(spacing: 8) {
            let heard = Self.heardWith(model), plays = Text(heard.text).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize().help(heard.help)
            // Two rows in a small window, so that every word can be read.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons; Divider().frame(height: 18); hearing; Spacer(minLength: 0); plays }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 10) { buttons; Spacer(minLength: 0); plays }; HStack(spacing: 10) { hearing; Spacer(minLength: 0) } }
            }.disabled(model.cv == nil)
            HStack(spacing: 14) {
                NameField(label: "Style name", value: model.style.name) { n in model.editStyle("Rename Style") { $0.name = n } }.frame(minWidth: 90, idealWidth: 180, maxWidth: 180)
                HStack(spacing: 4) {
                    EntryField(label: "Tempo", shown: model.style.bpm.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) { t in
                        guard let v = Double(t.replacingOccurrences(of: ",", with: ".")) else { return }
                        model.editStyle("Change Tempo") { $0.bpm = min(max(v, 30), 300); $0.tempoUnknown = nil }
                    }.frame(width: 56)
                    if model.style.tempoUnknown == true { WarningMark() }
                    Text(model.style.tempoUnknown == true ? "BPM ?" : "BPM").fixedSize().foregroundStyle(model.style.tempoUnknown == true ? .primary : .secondary)
                        .accessibilityLabel(model.style.tempoUnknown == true ? "Tempo not known. The file named none." : "Beats per minute")
                        .help(model.style.tempoUnknown == true ? "The file named no tempo. Type the real one." : "Beats per minute")
                }
                if let cv = model.cv {
                    // Notes past the end are kept, so shortening and lengthening again loses nothing.
                    Stepper("\(cv.bars) bar\(cv.bars == 1 ? "" : "s")", value: Binding(get: { cv.bars }, set: { v in model.editPart("Change Length", merge: "bars") { $0.bars = v } }), in: 1...max(32, cv.bars))
                        .fixedSize().accessibilityLabel("Length").accessibilityValue("\(cv.bars) bar\(cv.bars == 1 ? "" : "s")")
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
                        // The first to go where there is little room. The checklist has the chords as well.
                        ViewThatFits(in: .horizontal) {
                            Text("For \(cv.chords.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(minWidth: 0, idealWidth: 60, alignment: .leading).help("Chords this variation was written for: \(cv.chords.joined(separator: ", "))")
                            Color.clear.frame(width: 0, height: 0)
                        }.layoutPriority(-1)
                    }
                }
                Spacer(minLength: 0)
                Toggle(isOn: $showsChecklist) {
                    HStack(spacing: 4) { Image(systemName: "checklist"); Text("Checklist"); if model.checks.count + model.exportNotes.count > 0 { Text("\(model.checks.count + model.exportNotes.count)").monospacedDigit().foregroundStyle(.secondary) } }
                }.toggleStyle(.button).fixedSize().help("What to set on the keyboard, and what differs from the original").accessibilityLabel("Checklist, \(model.checks.count + model.exportNotes.count) entries")
            }
        }.padding(10)
    }
    @ViewBuilder private var buttons: some View {
        Button { model.togglePlay() } label: { Image(systemName: model.playing ? "stop.fill" : "play.fill").frame(width: 18) }
            .help("Play or stop (Space)").accessibilityLabel(model.playing ? "Stop" : "Play")
        Button { model.toggleRecord() } label: {
            // A colour set here would stay when the button is disabled, so there is one only while recording.
            if model.recording { Image(systemName: "record.circle").foregroundStyle(.red).frame(width: 18) } else { Image(systemName: "record.circle").frame(width: 18) }
        }
            .help(model.canRecord ? "Record from \(((model.showsTyping ? ["the Mac's keyboard"] : []) + (model.midiOn ? model.devices : [])).joined(separator: ", ")) into \(model.track.title)" : "Connect a MIDI keyboard to record, or turn on Musical Typing (⌘K)")
            .disabled(!model.canRecord).accessibilityLabel("Record").accessibilityValue(model.recording ? "On" : "Off")
        Toggle(isOn: $model.click) { Image(systemName: "metronome") }.toggleStyle(.button).help("Metronome").accessibilityLabel("Metronome")
    }
    @ViewBuilder private var hearing: some View {
        Picker("Hear on chord", selection: $model.chordType) { ForEach(Style.previewChords, id: \.self) { Text($0).tag($0) } }.fixedSize().accessibilityLabel("Hear on chord")
            .help("A rough preview of how the style follows chords. The keyboard's own chord tables will differ.")
        if model.chordType != Style.previewChords[0] {
            Picker("Root", selection: $model.chordRoot) { ForEach(0..<12, id: \.self) { Text(String(noteName($0 + 60).dropLast())).tag($0) } }.labelsHidden().fixedSize()
        }
        if model.hasStrumming {
            Toggle("Strum", isOn: $model.strums).toggleStyle(.checkbox).fixedSize()
                .help("Plays the strumming commands of Guitar Mode tracks as plain chords. Only a guess: the keyboard's virtual guitar fingers and times them in its own way. Nothing of it is saved or exported.")
        }
        if model.setSounds != nil {
            Toggle("Set's sounds", isOn: $model.playsSet).toggleStyle(.checkbox).fixedSize().disabled(model.fromSet.unread.isAll)
                .help("Plays the set's user sounds with its own recordings, if all their samples are in its banks. Filters, envelopes, effects and pan are missing, so the keyboard will sound different. Sounds that are built into the keyboard, and those saved in a format that this app cannot read yet, stay with the Mac. Nothing of it is saved or exported.")
        }
        if model.chordType != Style.previewChords[0] || model.hasStrumming && model.strums { Text("approximate").font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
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
            var first = s.parts[PartID(part.element, part.number)] ?? Style.template().parts[PartID(part.element, part.number)]!
            // Its chords stay with the first one until the Chord Table gives it some.
            if part.cv > 1 { first.chords = []; first.neverChosen = nil }
            s.parts[part] = first
        }
    }
    func copyPart(to dest: PartID) {
        commitEdits()
        guard let c = cv else { return }
        // An empty one only sets a length and a time signature.
        if c.isEmpty { editStyle("Copy Section") { $0.parts[dest] = c } } else { guard take(StyleCopy(.variation, from: part, to: dest), from: nil) else { return } }
        select(dest)
    }
    /// Changes the notes of the current track, here or in every section.
    /// Without `commands`, sections where it holds Guitar Mode commands are left out.
    func editTrack(_ name: String, everywhere: Bool, commands: Bool = true, _ change: (inout [StyleNote]) -> Void) {
        editStyle(name) { s in
            var guitars: [PartID: Set<StyleTrack>]?
            for p in everywhere ? Array(s.parts.keys) : [part] {
                guard let d = s.parts[p]?.tracks[track.rawValue], commands || !d.isGuitar else { continue }
                change(&s.parts[p]!.tracks[track.rawValue].notes)
                // With its strumming a track loses the mark, unless it is a guitar track in the bank it came from.
                if d.isGuitar, !d.notes.isEmpty, s.parts[p]!.tracks[track.rawValue].notes.isEmpty {
                    if guitars == nil { guitars = s.korg?.guitarTracks ?? [:] }
                    s.parts[p]!.tracks[track.rawValue].isGuitar = guitars![p]?.contains(track) == true
                }
            }
        }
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
                                Text(PartID(e, n).title).fixedSize().accessibilityLabel(PartID(e, n).title + (used > 1 ? ", \(used) chord variations" : ""))
                                Spacer()
                                SectionMarks(checks: SectionMarks.marking(model.checks) { $0.element == e && $0.number == n })
                                if used == 0 { Text("empty").font(.caption).foregroundStyle(.secondary) } else if used > 1 {
                                    ViewThatFits(in: .horizontal) { Text("\(used) chord variations").fixedSize(); Text("\(used) variations").fixedSize(); Color.clear.frame(width: 0, height: 0) }
                                        .font(.caption).foregroundStyle(.secondary).help("\(used) chord variations").accessibilityHidden(true)
                                }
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
                                    Button("\(id.title)\(e.chordVariations > 1 ? ", chord variation \(c)" : "")\(model.style.parts[id]?.isEmpty == false ? " (replace)" : "")") { model.copyPart(to: id) }.disabled(id == model.part)
                                }
                            }
                        }
                    }
                }.disabled(model.cv == nil)
                Menu("Edit Section") { StyleJobItems(model: model) }.help("Copy from another style, change bars, and choose which chords play each variation")
                Button("Delete This Variation") { model.editStyle("Delete Section") { $0.parts[model.part] = nil } }.disabled(model.cv == nil)
            }.controlSize(.small).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MixerView: View {
    @EnvironmentObject var model: AppModel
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
                if hasVolumes { Text("Volume").help(Self.volumeHelp) }
                Text("Expression"); Text("")
                if hasTypes { Text("Track Type").help(Self.settingsHelp) }
            }.font(.caption).foregroundStyle(.secondary)
            ForEach(StyleTrack.allCases.filter { open || $0 == model.track }) { row($0) }
            if hasSettings || !hasVolumes {
                TrackSettings(track: model.track, data: model.cv?.tracks[model.track.rawValue] ?? TrackData(), hasSettings: hasSettings, asksVolume: !hasVolumes)
                    .gridCellColumns(7 + (hasVolumes ? 1 : 0) + (hasTypes ? 1 : 0))
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var hasSettings: Bool { model.cv?.tracks.contains { !Self.explained($0).isEmpty } == true }
    private var hasTypes: Bool { model.cv?.tracks.contains { Self.type($0) != nil } == true }
    /// Few files name a volume. Without one there is no column of empty fields, only one for the selected track.
    private var hasVolumes: Bool { model.style.parts.values.contains { $0.tracks.contains { $0.volume != nil } } }
    static let volumeHelp = "Heard here and listed in the keyboard notes. Set it by hand on the keyboard."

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
            sourceMenu(t, d, on).frame(width: 80)
            if hasVolumes { NumberEntry(label: "Volume", value: d.volume, track: t, key: \.volume).frame(width: 40) }
            ExpressionSlider(track: t, value: d.expression ?? 127)
            if hasTypes { typeMark(t, d) }
        }
        .controlSize(.small).opacity(model.effectiveMutes.contains(t.rawValue) ? 0.5 : 1)
    }

    static let settingsHelp = "Track settings of the original that a MIDI file cannot carry: the Track Type, the Note Transposition Table (NTT) and the key range. Set them on the keyboard."
    /// The Track Type in a word, where it is not the usual one. The selected track shows the rest.
    static func type(_ d: TrackData) -> String? { d.isGuitar ? d.notes.isEmpty ? "Guitar, empty" : "Guitar" : d.isDrumPattern && !d.notes.isEmpty ? "Drum" : nil }
    /// What to set on the keyboard for a track, each with what it means.
    static func explained(_ d: TrackData) -> [(text: String, help: String)] {
        guard !d.notes.isEmpty else { return d.isGuitar ? [("Track Type Guitar, no notes", "Track Type Guitar: the keyboard would play notes here as strumming commands for its virtual guitar.")] : [] }
        return [d.trackType.map { ("Track Type \($0)", d.isGuitar ? "Track Type Guitar: the notes are strumming commands for the keyboard's virtual guitar." : "Track Type Drum: the track plays a drum pattern, which must not follow the chords.") },
                d.nttName.map { ("NTT \($0)", nttHelp(d.ntt)) },
                d.keyRange.map { ("keys \($0)", "Key range: the keyboard moves notes that would fall outside these keys back into the range.") },
                d.unknownSettings == true ? ("more this app can't read", "The file holds more settings of this track, and nobody has worked out what they are. Compare it with the original.") : nil].compactMap { $0 }
    }
    /// After the table in the Pa5X manual, in plain words.
    static func nttHelp(_ n: Int?) -> String {
        let made = "Parallel: all notes move with the chord. "
        let what = switch n {
        case 0: made + "Root: a note the pattern lacks, such as the 7th of C7, is made from the root."
        case 1: made + "Fifth: a note the pattern lacks, such as the 7th of C7, is made from the fifth."
        case 2: made + "i-Series: for patterns recorded on a Maj7 or min7 chord, as in old Korg i-Series styles."
        case 3: made + "No Transpose: the pattern keeps its shape and moves to the new key as it is. Usual for Intro 1 and Ending 1."
        case 32: "Fixed/Chord: notes move as little as possible when the chord changes. Meant for chord parts, such as piano and strings."
        case 35: "Fixed/No Transpose: the notes stay as they are when the chord changes."
        default: "This one is not known. Compare the track with the original."
        }
        return "Note Transposition Table (NTT): how the notes follow the chord you play. " + what
    }
    private func typeMark(_ t: StyleTrack, _ d: TrackData) -> some View {
        let text = Self.type(d)
        return HStack(spacing: 4) {
            if d.isGuitar { Image(systemName: "guitars.fill").accessibilityHidden(true) }
            Text(text ?? "").lineLimit(1).fixedSize()
        }.font(.caption).frame(minWidth: 76, maxWidth: .infinity, alignment: .leading)
            .help(Self.settingsHelp).accessibilityElement(children: .ignore).accessibilityLabel(text.map { "\(t.title), Track Type \($0)" } ?? "").accessibilityHidden(text == nil)
    }

    @ViewBuilder private func sourceMenu(_ t: StyleTrack, _ d: TrackData, _ on: Bool) -> some View {
        // Where no chord is known, only the selected track asks for one.
        if t.isDrums || d.source == nil && !on { Text("") } else {
            Menu(d.source?.name ?? "Choose…") {
                Button("Not Known") { model.editPart("Key/Chord") { $0.tracks[t.rawValue].source = nil } }
                ForEach(0..<12, id: \.self) { r in
                    Menu(SourceChord(root: r, type: "Maj").name) {
                        ForEach(chords, id: \.self) { c in Button(SourceChord(root: r, type: c).name) { model.editPart("Key/Chord") { $0.tracks[t.rawValue].source = SourceChord(root: r, type: c) } } }
                    }
                }
            }.accessibilityLabel("\(t.title) recorded in").accessibilityValue(d.source?.name ?? "Not known")
        }
    }

    private func soundMenu(_ t: StyleTrack, _ d: TrackData) -> some View {
        let sound = model.style.soundLabel(t, d, on: model.keyboard)
        return Menu {
            Menu("My Sounds") {
                let all = model.soundChoices
                if all.isEmpty { Text("Nothing here yet. Import samples first.") }
                ForEach(all, id: \.id) { c in Button { model.useSound(c.id, on: t) } label: { if c.id == d.own?.id { Label(c.name, systemImage: "checkmark") } else { Text(c.name) } } }
            }
            Button("Import Samples…") { model.importSounds(for: t) }
            if let o = d.own {
                Button("Show “\(o.name)” in Samples") { model.openSound(o.id, ofStyle: true) }
                Button("Stop Using “\(o.name)”") { model.stopUsingSound(on: t) }
            }
            Divider()
            if t.isDrums {
                ForEach(GM.kits, id: \.0) { k in Button(k.1) { set(t, 120, k.0) } }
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
                    for p in s.parts.keys where !(d.own?.isKit == true && s.parts[p]!.tracks[t.rawValue].isGuitar) { s.parts[p]!.tracks[t.rawValue].takeSound(from: d) }
                }
            }
        } label: { if d.own != nil { Label(sound.title, systemImage: "waveform").labelStyle(.titleAndIcon) } else { Text(sound.title) } }
        .help([sound.title, sound.about, sound.hint, "The menu holds your own sounds and those of General MIDI. For a Korg sound, choose Bank and Program Numbers."].compactMap { $0 }.joined(separator: "\n"))
        .popover(isPresented: Binding(get: { model.numbersFor == t }, set: { if !$0, model.numbersFor == t { model.numbersFor = nil } }), arrowEdge: .bottom) { SoundNumbers(track: t).environmentObject(model) }
        .accessibilityLabel("\(t.title) sound").accessibilityValue(sound.title).accessibilityHint(sound.hint ?? "")
    }
    private func set(_ t: StyleTrack, _ msb: Int, _ p: Int) {
        model.editPart("Choose Sound") { $0.tracks[t.rawValue].bankMSB = msb; $0.tracks[t.rawValue].bankLSB = 0; $0.tracks[t.rawValue].program = p; $0.tracks[t.rawValue].own = nil }
    }
}

/// What the selected track needs on the keyboard, and its volume where the mixer has no column for that.
struct TrackSettings: View {
    @EnvironmentObject var model: AppModel
    let track: StyleTrack, data: TrackData
    var hasSettings = true, asksVolume = false
    /// Volume and Key/Chord are set by hand too. They have places of their own.
    private static let none = "no special settings"
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { settings; volume }
            VStack(alignment: .leading, spacing: 4) { settings; volume }
        }.font(.caption).lineLimit(1).controlSize(.small).padding(.leading, 6).padding(.top, 4)
    }
    @ViewBuilder private var settings: some View {
        let all = MixerView.explained(data)
        if hasSettings {
            HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("On the keyboard:").foregroundStyle(Color.quiet)
                if all.isEmpty { Text(Self.none) }
                ForEach(all, id: \.text) { i in Text(i.text + (i.text == all.last?.text ? "" : ",")).help(i.help) }
                if !all.isEmpty { Image(systemName: "info.circle").foregroundStyle(Color.quiet).help(all.map(\.help).joined(separator: "\n\n")) }
            }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("Selected track, \(track.title): \(all.isEmpty ? "\(Self.none) on the keyboard" : all.map(\.text).joined(separator: ", "))").accessibilityHint(all.map(\.help).joined(separator: " "))
                if !track.isDrums, !data.isGuitar, !data.isDrumPattern, !data.notes.isEmpty { Button("Change…") { model.styleJob = .track }.buttonStyle(.link).help("Change the NTT and the key range") }
            }.fixedSize()
        }
    }
    @ViewBuilder private var volume: some View {
        if asksVolume {
            HStack(spacing: 6) {
                Text(hasSettings ? "Volume" : "\(track.title) volume").foregroundStyle(Color.quiet).accessibilityHidden(true)
                NumberEntry(label: "Volume", value: data.volume, track: track, key: \.volume).frame(width: 40)
                    // A field of its own for each track, or what is being typed would go on in the next one.
                    .id(track)
            }.fixedSize().help("No track has a volume yet. " + MixerView.volumeHelp)
        }
    }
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
            let v = Int(text).map { min(max($0, 0), 127) }
            // The number of an own sound is the same wherever the track plays it.
            guard let o = model.cv?.tracks[t.rawValue].own, [\.bankMSB, \.bankLSB, \.program].contains(key) else { return model.editPart("Change \(label)") { $0.tracks[t.rawValue][keyPath: key] = v } }
            model.editStyle("Change \(label)") { s in for p in s.parts.keys where s.parts[p]!.tracks[t.rawValue].own?.id == o.id { s.parts[p]!.tracks[t.rawValue][keyPath: key] = v } }
        }.multilineTextAlignment(.trailing)
    }
}

/// The numbers Korg's sound lists give, and what is known about them.
struct SoundNumbers: View {
    @EnvironmentObject var model: AppModel
    let track: StyleTrack
    var body: some View {
        let d = model.cv?.tracks[track.rawValue] ?? TrackData(), sound = model.style.soundLabel(track, d, on: model.keyboard)
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            Text("\(track.title) sound").font(.headline).gridCellColumns(2)
            GridRow { Text("Bank (CC 0)"); NumberEntry(label: "Bank", value: d.bankMSB, track: track, key: \.bankMSB).frame(width: 56) }
            GridRow { Text("Bank LSB (CC 32)"); NumberEntry(label: "Bank LSB", value: d.bankLSB, track: track, key: \.bankLSB).frame(width: 56) }
            GridRow { Text("Program"); NumberEntry(label: "Program", value: d.program, track: track, key: \.program).frame(width: 56) }
            VStack(alignment: .leading, spacing: 4) {
                Text(sound.title).fontWeight(.medium)
                Text(d.own != nil ? "The number your sound has on the keyboard, once you have put it there. It is written for this track in every section that plays the sound." : sound.hint ?? (sound.origin == .list ? "The name comes from Korg's sound list for the \(KorgSounds.listed(for: model.keyboard).rawValue)." : "The numbers are in the sound list of your keyboard's manual.")).font(.caption).foregroundStyle(.secondary)
            }.frame(width: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true).gridCellColumns(2)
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
