import BenchCore
import SwiftUI

enum SampleFormat: String, CaseIterable, Identifiable {
    case korg = "Korg multisamples (KMP)", soundFont = "SoundFont (SF2)", wav = "WAV files", kit = "Drum kit samples"
    var id: Self { self }
    var about: String {
        switch self {
        case .korg: "The most dependable way into any Pa, KRONOS or Triton."
        case .soundFont: "One file. Works in most software, and on every Pa except the Pa3X."
        case .wav: "Plain samples with root key and loop stored inside."
        case .kit: "One WAV per key, named by key, for building a Drum Kit on the keyboard."
        }
    }
}

/// Everything a sample export will write, worked out before a folder is chosen.
struct SamplePlan: Sendable {
    var files: [(path: String, data: Data)] = []
    var notes: [String] = []
    var steps: [String] = []
    var items: [String] = []

    static func make(_ list: [Multisample], _ format: SampleFormat, _ model: KeyboardModel, name: String) throws -> SamplePlan {
        var p = SamplePlan(), list = list
        // Every file meant for a Korg must respect its limits, whatever the format.
        if format == .kit || format == .soundFont && model.isPa {
            list = try list.map { m in Multisample(name: m.name, zones: try m.zones.map { try Korg.prepare($0, &p.notes) }) }
        } else if format == .wav, list.contains(where: { $0.zones.contains { !KeyboardModel.sampleRates.contains($0.sampleRate) || $0.frames > KeyboardModel.maxSampleFrames } }) {
            p.notes.append("Some files are outside what Korg keyboards load: 11,025–48,000 Hz and about a million frames. They are exported unchanged.")
        }
        if format != .korg, list.contains(where: { $0.zones.contains { $0.korgLevel != 0 } }) {
            p.notes.append("Korg's level offsets are not included in this format, so the balance between samples may differ.")
        }
        if format == .korg || format == .soundFont, list.contains(where: { $0.name == Multisample.unnamed && !$0.zones.isEmpty }) {
            p.notes.append("The multisample still has no name of its own. Give it one first, because the keyboard lists it by name.")
        }
        switch format {
        case .korg:
            let e = try Korg.export(list, named: name, for: model)
            p.files = e.files; p.notes += e.notes; p.steps = model.sampleSteps(stereo: list.contains { $0.zones.contains(where: \.isStereo) }, layered: list.contains { $0.layers().count > 1 })
            p.items = e.items.map { "\($0.file)  (\($0.about))" }
        case .soundFont:
            var out: [Multisample] = []
            for m in list where !m.zones.isEmpty {
                let layers = m.layers()
                // Korg warns that instruments with overlapping zones may not import.
                if layers.count > 1, model.isPa {
                    for (i, l) in layers.enumerated() { out.append(Multisample(name: "\(m.name.prefix(16)) v\(i + 1)", zones: l.indices.map { m.zones[$0] })) }
                    p.notes.append("“\(m.name)” was split into \(layers.count) instruments, one per velocity layer. Korg keyboards may refuse overlapping zones.")
                } else { out.append(m) }
            }
            if model.isPa, out.contains(where: { $0.zones.contains(where: \.isStereo) }) {
                p.notes.append("Stereo samples overlap inside a SoundFont. If the keyboard refuses the file, export Korg multisamples instead.")
            }
            if !model.readsSoundFonts { p.notes.append("The \(model.rawValue) manual does not list SoundFont import. Choose Korg multisamples.") }
            p.files = [("\(clean(name)).sf2", try SoundFont.write(out, name: name))]
            p.items = out.map(\.name)
            p.steps = model.isPa ? ["Copy the file to a USB stick and plug it into the keyboard.", "Open the Import page as for a KMP file, and select the SF2 file."] : []
        case .wav, .kit:
            var used = Set<String>()
            for m in list {
                for z in format == .kit ? m.zones.sorted(by: { $0.low < $1.low }) : m.zones {
                    let base = format == .kit ? String(format: "%03d ", z.low) + "\(noteName(z.low)) \(clean(z.name))" : clean(z.name)
                    var file = base, n = 2
                    while !used.insert(file.lowercased()).inserted { file = "\(base) \(n)"; n += 1 }
                    p.files.append(("\(clean(name))/\(file).wav", AudioFiles.wav(z)))
                    if format == .kit { p.items.append("\(noteName(z.low))\(z.high > z.low ? "–" + noteName(z.high) : ""): \(file).wav") }
                }
            }
            if p.files.isEmpty { throw FormatError("There are no samples to export.") }
            p.steps = format == .kit ? ["Copy the folder to a USB stick and load the WAV files in Sampling mode.", "Create a Drum Kit, and give each key below its sample."] : []
        }
        return p
    }
    static func clean(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/:\\*?\"<>|").union(.controlCharacters)).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return t.isEmpty ? "Untitled" : String(t.prefix(80))
    }
    func sheet(_ name: String, _ model: KeyboardModel) -> String {
        var s = ["\(name): keyboard notes for \(model.rawValue)", "Written by Arranger Bench", "", "IMPORT"]
        s += steps.enumerated().map { "\($0 + 1). \($1)" }
        s += ["", "CONTENTS"] + items.map { "- " + $0 }
        if !notes.isEmpty { s += ["", "CHECK"] + notes.map { "- " + $0 } }
        return s.joined(separator: "\n") + "\n"
    }
}

struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    let kind: AppModel.ExportKind
    @AppStorage("sampleFormat") private var format = SampleFormat.korg
    @State private var everything = true
    @State private var plan: Result<SamplePlan, Error>?

    private var target: KeyboardModel { kind == .style && !model.keyboard.isPa ? .pa4x : model.keyboard }
    private var list: [Multisample] { everything ? model.banks : [model.current] }
    private var name: String { everything && model.banks.count > 1 ? model.projectURL?.deletingPathExtension().lastPathComponent ?? model.current.name : model.current.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(kind == .style ? "Export Style" : "Export Samples").font(.title2.bold())
            Form {
                Picker("Keyboard", selection: Binding(get: { target }, set: { model.choose($0) })) {
                    ForEach(KeyboardModel.allCases.filter { kind == .samples || $0.isPa }) { Text($0.rawValue).tag($0) }
                }
                if kind == .samples {
                    Picker("Format", selection: $format) { ForEach(SampleFormat.allCases) { Text($0.rawValue).tag($0) } }
                    if model.banks.count > 1 {
                        Picker("Export", selection: $everything) {
                            Text("All \(model.banks.count) multisamples").tag(true)
                            Text("Only “\(model.current.name)”").tag(false)
                        }
                    }
                }
            }
            if kind == .samples { Text(format.about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Divider()
            ScrollView { VStack(alignment: .leading, spacing: 10) { details }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 230)
            HStack {
                Spacer()
                Button("Cancel") { model.export = nil }.keyboardShortcut(.cancelAction)
                Button("Export…") { go() }.keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .padding(20).frame(width: 540)
        .task(id: "\(target.rawValue)\(format.rawValue)\(everything)") { await prepare() }
    }

    private var ready: Bool {
        if kind == .style { return !model.style.exportedParts.isEmpty }
        if case .success = plan { return true }
        return false
    }
    private var checks: [String] {
        if kind == .style { return model.style.exportNotes(for: target) }
        if case .success(let p) = plan { return p.notes }
        return []
    }

    @ViewBuilder private var details: some View {
        if kind == .samples, plan == nil {
            ProgressView("Preparing…").controlSize(.small)
        } else if case .failure(let e) = plan, kind == .samples {
            Label(e.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red)
        } else {
            if kind == .style {
                let parts = model.style.exportedParts
                if !parts.isEmpty { Text("Sections: \(parts.map(\.marker).joined(separator: ", ")). Any other section already in the style on the keyboard stays as it is.").fixedSize(horizontal: false, vertical: true) }
            } else if case .success(let p) = plan {
                let bytes = p.files.reduce(0) { $0 + $1.data.count }
                Text("\(p.files.count) file\(p.files.count == 1 ? "" : "s"), \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))")
            }
            ForEach(checks, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").symbolRenderingMode(.multicolor).fixedSize(horizontal: false, vertical: true) }
            let fileNotes = kind == .style ? model.style.fileNotes ?? [] : []
            if !fileNotes.isEmpty {
                Text("From the original file").font(.headline).padding(.top, 4)
                ForEach(fileNotes, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
            if checks.isEmpty, fileNotes.isEmpty { Label("Ready for the \(target.rawValue).", systemImage: "checkmark.circle").symbolRenderingMode(.multicolor) }
            let steps = kind == .style ? model.style.importSteps(for: target) : (try? plan?.get())?.steps ?? []
            let items = kind == .style ? [] : (try? plan?.get())?.items ?? []
            if !items.isEmpty {
                Text("Contents").font(.headline).padding(.top, 4)
                ForEach(Array(items.prefix(40).enumerated()), id: \.offset) { Text($0.element).font(.callout).textSelection(.enabled) }
                if items.count > 40 { Text("and \(items.count - 40) more, listed in the text file").font(.caption).foregroundStyle(.secondary) }
            }
            if !steps.isEmpty {
                Text("On the keyboard").font(.headline).padding(.top, 4)
                ForEach(Array(steps.enumerated()), id: \.offset) { Text("\($0.offset + 1). \($0.element)").fixedSize(horizontal: false, vertical: true) }
                Text("These steps are also saved as a text file beside the export.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func prepare() async {
        guard kind == .samples else { return }
        plan = nil
        let list = list, format = format, keyboard = target, name = name
        let r = await Task.detached(priority: .userInitiated) { Result { try SamplePlan.make(list, format, keyboard, name: name) } }.value
        if !Task.isCancelled { plan = r }
    }

    private func go() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Export Here"; p.message = "Choose a folder, such as a USB stick. Existing files are never replaced."
        guard p.runModal() == .OK, let folder = p.url else { return }
        do {
            let written: URL
            if kind == .style {
                let s = model.style
                written = try Exporter.write([("\(SamplePlan.clean(s.name)).mid", s.midi(for: target).data())], sheet: s.sheet(for: target), into: folder)
            } else {
                let plan = try self.plan!.get()
                written = try Exporter.write(plan.files, sheet: plan.steps.isEmpty ? nil : plan.sheet(name, target), into: folder)
            }
            model.export = nil
            let steps = kind == .style ? model.style.importSteps(for: target) : (try? plan?.get())?.steps ?? []
            // The sheet must close before another can open.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                model.notice = .init(title: "Exported “\(written.lastPathComponent)”", lines: steps.enumerated().map { "\($0 + 1). \($1)" }, reveal: written)
            }
        } catch { model.export = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.fail("Export failed", error) } }
    }
}

enum Exporter {
    /// Writes files whose paths share one top-level name. If that name is taken, a number is added, so nothing is replaced.
    static func write(_ files: [(path: String, data: Data)], sheet: String?, into folder: URL) throws -> URL {
        let fm = FileManager.default
        let tops = Set(files.map { $0.path.split(separator: "/").first.map(String.init) ?? $0.path })
        func stem(_ t: String) -> String { (t as NSString).deletingPathExtension }
        func ext(_ t: String) -> String { let e = (t as NSString).pathExtension; return e.isEmpty ? "" : "." + e }
        var mark = "", n = 2
        func renamed(_ t: String) -> String {
            // Korg names are limited to eight characters.
            let isKorg = stem(t) == stem(t).uppercased() && stem(t).count <= 8
            return (isKorg && !mark.isEmpty ? String(stem(t).prefix(8 - mark.count)) + mark : stem(t) + (mark.isEmpty ? "" : " " + mark)) + ext(t)
        }
        while tops.contains(where: { fm.fileExists(atPath: folder.appendingPathComponent(renamed($0)).path) }) { mark = "\(n)"; n += 1 }
        var main = folder
        for f in files {
            var parts = f.path.split(separator: "/").map(String.init)
            parts[0] = renamed(parts[0])
            let u = folder.appendingPathComponent(parts.joined(separator: "/"))
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try f.data.write(to: u, options: .atomic)
            main = folder.appendingPathComponent(parts[0])
        }
        if let sheet {
            var u = folder.appendingPathComponent("\(stem(main.lastPathComponent)) - keyboard notes.txt"), k = 2
            while fm.fileExists(atPath: u.path) { u = folder.appendingPathComponent("\(stem(main.lastPathComponent)) - keyboard notes \(k).txt"); k += 1 }
            try Data(sheet.utf8).write(to: u, options: .atomic)
        }
        return main
    }
}
