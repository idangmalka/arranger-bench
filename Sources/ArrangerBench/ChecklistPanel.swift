import BenchCore
import SwiftUI

/// What differs here or has to be set on the keyboard, beside the editor. Every entry opens to its places, and a place opens its section.
struct ChecklistPanel: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("showChecklist") private var shown = false
    /// The entries that show their places.
    @State var open = Set<StyleCheck.Kind>()

    var body: some View {
        let checks = model.checks, notes = model.style.fileNotes ?? [], export = SheetNote.list(model.exportNotes)
        VStack(spacing: 0) {
            HStack {
                Text("Checklist").font(.headline)
                Spacer()
                Button { shown = false } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close the checklist").accessibilityLabel("Close checklist")
            }.padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(StyleCheck.Group.allCases, id: \.self) { g in
                        let here = checks.filter { $0.kind.group == g }
                        if !here.isEmpty { group(g.rawValue) { ForEach(here) { entry($0) } } }
                    }
                    if !notes.isEmpty { group("From the original file") { ForEach(notes, id: \.self) { Text($0).font(.callout).fixedSize(horizontal: false, vertical: true) } } }
                    if !export.isEmpty { group("When you export for the \(model.keyboard.rawValue)") { ForEach(export) { NoteLine($0).font(.callout) } } }
                    if checks.isEmpty, notes.isEmpty, export.isEmpty { Text(model.style.exportedParts.isEmpty ? "The style has no notes yet." : "Nothing to check. The export steps say how to bring the style to your keyboard.").foregroundStyle(.secondary) }
                    if !checks.isEmpty { Text("Saved as a text file when you export the whole style.").font(.caption).foregroundStyle(.secondary) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.background(Color(nsColor: .windowBackgroundColor))
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            content()
        }
    }
    private func entry(_ c: StyleCheck) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) { if c.kind.needsALook { WarningMark() }; Text(c.title).fontWeight(.medium) }
            Text(c.advice).font(.callout).foregroundStyle(.secondary)
            if c.kind == .own { Button("Export Your Sounds…") { model.exportOwnSounds() }.controlSize(.small).help("Shows them in Samples and opens the export there, to put them on the keyboard") }
            DisclosureGroup(isExpanded: Binding(get: { open.contains(c.kind) }, set: { if $0 { open.insert(c.kind) } else { open.remove(c.kind) } })) {
                if open.contains(c.kind) { places(c) }
            } label: { Text(Self.count(c)).font(.callout) }
        }.fixedSize(horizontal: false, vertical: true)
    }
    static func count(_ c: StyleCheck) -> String {
        let n = Set(c.places.map { PartID($0.part.element, $0.part.number) }).count
        return "In \(n) section\(n == 1 ? "" : "s")"
    }
    private func places(_ c: StyleCheck) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(c.table(), id: \.section) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.section.title).font(.callout.weight(.medium))
                    ForEach(s.rows, id: \.cvs) { r in
                        let cvs = "Chord variation\(r.cvs.count == 1 ? "" : "s") " + r.cvs.map(String.init).joined(separator: ", ")
                        Button { show(c, PartID(s.section.element, s.section.number, r.cvs[0])) } label: {
                            Text(cvs + (r.text.isEmpty ? "" : ": " + r.text)).font(.callout).multilineTextAlignment(.leading).contentShape(Rectangle())
                        }.buttonStyle(.link).help("Go to \(s.section.title)").accessibilityLabel("\(s.section.title), \(cvs)\(r.text.isEmpty ? "" : ": " + r.text)")
                    }
                }
            }
        }.padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func show(_ c: StyleCheck, _ part: PartID) {
        model.select(part)
        // The track on screen stays if the entry is about it too.
        let tracks = c.places.filter { $0.part == part }.compactMap(\.track)
        if let t = tracks.first, !tracks.contains(model.track) { model.track = t }
    }
}

/// Shows at a glance that something in a section is silent or missing here, or has a setting of its own on the keyboard.
struct SectionMarks: View {
    let checks: [StyleCheck]
    /// Settings that most tracks of a style share are left out, or every section would be marked.
    static func marking(_ checks: [StyleCheck], _ here: (PartID) -> Bool) -> [StyleCheck] {
        checks.filter { c in (c.kind.needsALook || [.trackType, .ntt, .keyRange, .unknown].contains(c.kind)) && c.places.contains { here($0.part) } }
    }
    static func symbols(_ checks: [StyleCheck]) -> [String] {
        (checks.contains { $0.kind == .guitar } ? ["guitars.fill"] : []) + (checks.contains { $0.kind.needsALook && $0.kind != .guitar } ? ["exclamationmark.triangle.fill"] : [])
            + (checks.contains { !$0.kind.needsALook } ? ["slider.horizontal.3"] : [])
    }
    static func text(_ checks: [StyleCheck]) -> String { checks.map(\.title).joined(separator: ". ") }
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.symbols(checks), id: \.self) { Image(systemName: $0).foregroundStyle($0.hasPrefix("exclamation") ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)) }
        }.font(.caption).help(Self.text(checks)).accessibilityElement(children: .ignore).accessibilityLabel(Self.text(checks))
    }
}
