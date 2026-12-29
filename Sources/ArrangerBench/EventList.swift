import BenchCore
import SwiftUI

/// The notes of the current track, as a piano roll or as a list.
struct TrackNotes: View {
    @AppStorage("showEvents") private var showsEvents = false
    var body: some View { if showsEvents { EventList() } else { PianoRoll() } }
}
struct EventListToggle: View {
    @AppStorage("showEvents") private var showsEvents = false
    var body: some View {
        Toggle(isOn: $showsEvents) { Image(systemName: "list.bullet") }.toggleStyle(.button).help(showsEvents ? "Show the piano roll" : "Show the events as a list, with controllers").accessibilityLabel("Event list")
    }
}

/// Every event of a track with its exact numbers. The chosen one is edited in the row of fields above the list.
struct EventList: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: Set<StyleEvent.ID>
    @State private var filter = Filter.all
    enum Filter: String, CaseIterable { case all = "All", notes = "Notes", controllers = "Controllers" }
    init(selected: Set<StyleEvent.ID> = []) { _selected = State(initialValue: selected) }

    private var cv: ChordVariation { model.cv ?? ChordVariation() }
    private var data: TrackData { cv.tracks[model.track.rawValue] }
    private var ppq: Int { model.style.ppq }

    var body: some View {
        let all = data.events, rows = all.filter { filter == .all || (($0.key != nil) == (filter == .notes)) }
        let end = cv.length(ppq)
        VStack(spacing: 0) {
            tools
            Divider()
            editor(all)
            Divider()
            Table(rows, selection: $selected) {
                TableColumn("Position") { e in Text(cv.position(e.tick, ppq)).monospacedDigit().foregroundStyle(e.tick >= end ? .secondary : .primary).help(e.tick >= end ? "Past the last bar. It is kept here, but does not play and is not exported." : "") }.width(min: 70, ideal: 90)
                TableColumn("Event") { Text($0.name) }.width(min: 90, ideal: 150)
                TableColumn("Note") { e in Text(e.key.map(name) ?? "") }.width(min: 60, ideal: 150)
                TableColumn("Length") { e in Text(e.length.map { cv.span($0, ppq) } ?? "").monospacedDigit() }.width(min: 50, ideal: 70)
                TableColumn("Velocity or value") { e in Text(e.value.map(String.init) ?? "").monospacedDigit() }.width(min: 60, ideal: 110)
            }
            .overlay { if rows.isEmpty { Text(all.isEmpty ? "\(model.track.title) has no events here." : "Nothing of this kind here.").foregroundStyle(.secondary) } }
            .onDeleteCommand { delete() }
            .accessibilityLabel("Events of \(model.track.title)")
        }
        .onChange(of: model.track) { selected = [] }
        .onChange(of: model.part) { selected = [] }
        .onChange(of: model.opened) { selected = [] }
        // Undo can take events away or bring them back. A controller is known by its place, which holds only while the others stay where they are.
        .onChange(of: data.notes.map(\.id)) { _, ids in let there = Set(ids); selected = selected.filter { if case .note(let u) = $0 { there.contains(u) } else { true } } }
        .onChange(of: data.controls) { was, now in
            let holds = now.starts(with: was) || now.count == was.count && zip(was, now).count { $0 != $1 } < 2
            if !holds { selected = selected.filter { if case .control = $0 { false } else { true } } }
        }
    }

    private func name(_ k: Int) -> String {
        let extra = model.showsDrums ? model.drumName(k) : data.isDrumPattern ? GM.drums[k] : data.isGuitar ? GuitarMode.name(k) : nil
        return extra.map { "\(noteName(k)), \($0)" } ?? noteName(k)
    }

    private var tools: some View {
        HStack(spacing: 12) {
            Text(model.track.title).fontWeight(.semibold)
            Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Menu("Add") {
                Button("Note") { addNote() }
                Divider()
                ForEach(StyleEvent.controllers, id: \.self) { n in Button(StyleEvent.controllerName(n)) { add(.controller(n), n == 64 ? 127 : n == 10 ? 64 : 100) } }
                Divider()
                Button("Pitch bend") { add(.bend, 0) }
                Button("Pressure") { add(.pressure, 0) }
            }.fixedSize().help("Adds an event where the chosen one is, or at the beginning")
            Button("Delete") { delete() }.disabled(selected.isEmpty)
            Spacer(minLength: 0)
            Text("Position: bar.beat.tick, with \(cv.barTicks(ppq) / cv.beats) ticks to a beat").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            EventListToggle()
        }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 6)
    }

    @ViewBuilder private func editor(_ all: [StyleEvent]) -> some View {
        HStack(spacing: 12) {
            if selected.count == 1, let e = all.first(where: { $0.id == selected.first }) {
                Text(e.name).frame(minWidth: 90, alignment: .leading)
                field("Position", cv.position(e.tick, ppq), 80) { t in cv.tick(t, ppq).map { v in { $0.update(e.id, tick: v) } } }
                if let k = e.key {
                    ValueFieldLabel("Note") { ValueField(label: "Note", value: k, range: 0...127, isKey: true, step: { change(e, "Change Note", key: k + $0) }) { change(e, "Change Note", key: $0) } }
                }
                if let l = e.length { field("Length", cv.span(l, ppq), 64) { t in cv.ticks(t, ppq).map { v in { $0.update(e.id, length: v) } } } }
                if let v = e.value {
                    let label = e.key == nil ? "Value" : "Velocity"
                    ValueFieldLabel(label) { ValueField(label: label, value: v, range: e.values, step: { change(e, "Change \(label)", value: v + $0) }) { change(e, "Change \(label)", value: $0) } }
                }
            } else { Text(selected.isEmpty ? "Choose an event to change it." : "\(selected.count) events chosen.").foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }.controlSize(.small).padding(.horizontal, 12).frame(height: 34)
    }
    private struct ValueFieldLabel<C: View>: View {
        let text: String, content: C
        init(_ text: String, @ViewBuilder _ content: () -> C) { self.text = text; self.content = content() }
        var body: some View { HStack(spacing: 5) { Text(text).foregroundStyle(.secondary); content } }
    }
    /// Text that means nothing is ignored, and the field shows the old value again.
    private func field(_ label: String, _ shown: String, _ width: CGFloat, _ read: @escaping (String) -> ((inout TrackData) -> Void)?) -> some View {
        ValueFieldLabel(label) {
            EntryField(label: label, shown: shown) { t in
                guard let f = read(t) else { return }
                edit("Change \(label)", f)
            }.monospacedDigit().frame(width: width)
        }
    }
    private func edit(_ name: String, merge: String? = nil, _ f: @escaping (inout TrackData) -> Void) {
        let t = model.track.rawValue
        model.editPart(name, merge: merge) { f(&$0.tracks[t]) }
    }
    private func change(_ e: StyleEvent, _ name: String, key: Int? = nil, value: Int? = nil) {
        edit(name, merge: "\(name) \(e.id.hashValue)") { $0.update(e.id, key: key, value: value) }
    }
    private func delete() { let ids = selected; selected = []; edit("Delete Events") { $0.remove(ids) } }
    private var place: Int { data.events.first { selected.contains($0.id) }?.tick ?? 0 }
    private func add(_ kind: StyleEvent.Kind, _ value: Int) {
        let at = min(place, cv.length(ppq) - 1), t = model.track, id = StyleEvent.ID.control(data.controls.count)
        filter = filter == .notes ? .all : filter
        edit("Add \(kind == .bend ? "Pitch Bend" : kind == .pressure ? "Pressure" : "Controller")") { $0.add(kind, value: value, at: at, on: t) }
        selected = [id]
    }
    private func addNote() {
        let n = StyleNote(tick: min(place, cv.length(ppq) - 1), length: max(1, ppq / 4), key: data.notes.first { selected.contains(.note($0.id)) }?.key ?? (model.track.isDrums ? 36 : model.track == .bass ? 36 : 60), velocity: 100)
        filter = filter == .controllers ? .all : filter
        edit("Add Note") { $0.notes.append(n) }
        selected = [.note(n.id)]
    }
}
