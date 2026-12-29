import BenchCore
import SwiftUI

enum SampleFormat: String, CaseIterable, Identifiable {
    case korg = "Korg multisamples (KMP)", soundFont = "SoundFont (SF2)", wav = "WAV files", kit = "Drum kit samples"
    case sound = "Pa5X Sound (TX16Wx), experimental"
    var id: Self { self }
    var about: String {
        switch self {
        case .korg: "The most dependable way into any Pa, KRONOS or Triton."
        case .soundFont: "One file. Works in most software, and on every Pa except the Pa3X."
        case .wav: "Plain samples with root key and loop stored inside."
        case .kit: "One WAV per key and velocity layer, named by both, for building a Drum Kit on the keyboard."
        case .sound: "Arrives as a finished Sound, with key map and velocity layers. For system 1.3 or later. Not yet tried on a keyboard."
        }
    }
    static func offered(for m: KeyboardModel) -> [SampleFormat] { allCases.filter { $0 != .sound || m.readsTXPrograms } }
}

/// A multisample whose name the keyboard shows differently, in plain letters, cut short, or with a mark for its side or layer.
struct ListedName: Equatable, Sendable {
    var name: String, shown: [String]
    var line: String { "“\(name)” should appear as \(shown.map { "“\($0)”" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))." }
    /// A name that is still there in full says less than one with other letters.
    var isWhole: Bool { shown.allSatisfy { $0.hasPrefix(name) } }
    static func notes(_ all: [ListedName]) -> [SheetNote] {
        guard let first = all.first(where: { !$0.isWhole }) ?? all.first else { return [] }
        let weight: SheetNote.Weight = first.isWhole ? .note : .loss
        // A long list of layers would hide the name itself.
        if all.count == 1, first.shown.count <= 2 { return [.init(weight, "On the keyboard, " + first.line)] }
        let head = "On the keyboard, “\(first.name)” should appear as “\(first.shown[0])”\(first.shown.count > 1 ? " and so on" : "")\(all.count > 1 ? ", and \(all.count - 1) more names differ" : "")."
        var n = SheetNote(weight, head); n.full = all.map(\.line)
        return [n]
    }
}

/// Everything a sample export will write, worked out before a folder is chosen.
struct SamplePlan: Sendable {
    var files: [(path: String, data: Data)] = []
    /// What will be missing, changed or refused.
    var notes: [String] = []
    /// Facts about how the export is arranged.
    var info: [String] = []
    var steps: [String] = []
    var items: [String] = []
    /// What the keyboard will list, where that is not the name used here.
    var listed: [ListedName] = []

    static func make(_ list: [Multisample], _ format: SampleFormat, _ model: KeyboardModel, name: String) throws -> SamplePlan {
        var p = SamplePlan(), list = list.filter { !$0.zones.isEmpty }
        guard !list.isEmpty else { throw FormatError("There are no samples to export.") }
        // Every file meant for a Korg must respect its limits, whatever the format.
        if format == .kit || format == .soundFont && model.isPa {
            list = try list.map { m in Multisample(name: m.name, zones: try m.zones.map { try Korg.prepare($0, &p.notes) }) }
        } else if format == .wav, list.contains(where: { $0.zones.contains { !KeyboardModel.sampleRates.contains($0.sampleRate) || $0.frames > KeyboardModel.maxSampleFrames } }) {
            p.notes.append("Some files are outside what Korg keyboards load: 11,025–48,000 Hz and about a million frames. They are exported unchanged.")
        }
        if format != .korg, format != .sound, list.contains(where: { $0.zones.contains { $0.korgLevel != 0 } }) {
            p.notes.append("Korg's level offsets are not included in this format, so the balance between samples may differ.")
        }
        if format == .wav || format == .soundFont && !model.isPa {
            for z in list.flatMap(\.zones) where z.peak > 1 { p.notes.append("“\(z.name)” is louder than full scale and will distort. Use Process > Normalize.") }
        }
        if format != .wav, format != .kit, list.contains(where: { $0.name == Multisample.unnamed }) {
            p.notes.append("The multisample still has no name of its own. Give it one first, because the keyboard lists it by name.")
        }
        let stereo = list.contains { $0.zones.contains(where: \.isStereo) }, layered = list.contains { $0.layers().count > 1 }
        switch format {
        case .korg:
            let e = try Korg.export(list, named: name, for: model)
            p.files = e.files; p.notes += e.notes; p.info = e.info; p.listed = (e.names + e.samples).map { .init(name: $0.name, shown: $0.listed) }; p.steps = model.sampleSteps(stereo: stereo, layered: layered)
            p.items = e.items.map { "\($0.file)  (\($0.about))" }
        case .sound:
            // Each Sound is imported on its own, so each has its own folder.
            let top = clean(name)
            var used = Set<String>()
            for m in list {
                let e = try TXProgram.export(m), own = e.files[0].path.split(separator: "/").first.map(String.init) ?? "Sound"
                var folder = own, n = 2
                while !used.insert(folder.lowercased()).inserted { folder = "\(own) \(n)"; n += 1 }
                func place(_ path: String) -> String { (list.count > 1 ? top + "/" : "") + folder + path.dropFirst(own.count) }
                p.files += e.files.map { (place($0.path), $0.data) }
                p.items += e.items.map { "\(place($0.file))  (\($0.about))" }
                p.listed += e.names.map { .init(name: $0.name, shown: $0.listed) }
                p.notes += e.notes; p.info += e.info.map { list.count > 1 ? "“\(m.name)”: \($0)" : $0 }
            }
            p.steps = model.txSoundSteps()
        case .soundFont:
            var out: [Multisample] = [], names = Set<String>()
            for m in list {
                let layers = m.layers(), faults = m.velocityFaults()
                p.notes += [faults.silent, faults.doubled].compactMap { $0 }
                if model.isPa, layers.contains(where: { l in
                    var taken = Set<Int>()
                    return l.indices.contains { i in let z = m.zones[i], keys = z.low...max(z.low, z.high); defer { taken.formUnion(keys) }; return !taken.isDisjoint(with: keys) }
                }) { p.notes.append("In “\(m.name)”, some samples share keys. Korg says that the keyboard may refuse such a SoundFont. Use Map > Auto Map, or export Korg multisamples.") }
                p.notes += Korg.oscillatorNote(m.name, layers: layers.count, sides: 1, for: model).map { [$0] } ?? []
                // Velocity layers overlap on the same keys too.
                let split = layers.count > 1 && model.isPa
                // The names are cut short, and the keyboard lists instruments by them, so each must stay different.
                var tag = "", again = 2
                func titles() -> [String] {
                    let marks: [String] = split ? layers.indices.map { tag + " v\($0 + 1)" } : [tag]
                    return marks.map { SoundFont.instrumentName(m.name, $0) }
                }
                while !names.isDisjoint(with: titles().map { $0.lowercased() }) { tag = " \(again)"; again += 1 }
                let own = titles(), full = own[0].hasPrefix(m.name) && tag.isEmpty ? "" : "“\(m.name)”"
                names.formUnion(own.map { $0.lowercased() })
                p.listed.append(.init(name: m.name, shown: own))
                if split {
                    for (title, l) in zip(own, layers) {
                        out.append(Multisample(name: title, zones: l.indices.map { m.zones[$0] }))
                        p.items.append("\(title)  (\(full.isEmpty ? "" : full + ", ")velocity \(l.range.lowerBound)–\(l.range.upperBound))")
                    }
                    p.info.append("“\(m.name)” was split into \(layers.count) instruments, one per velocity layer, because Korg keyboards may refuse overlapping zones.")
                } else { out.append(Multisample(name: own[0], zones: m.zones)); p.items.append(own[0] + (full.isEmpty ? "" : "  (\(full))")) }
            }
            // Korg's Pa5X manual lists SoundFonts as mono or stereo. The older ones do not say.
            if model.isPa, model != .pa5x, stereo {
                p.notes.append("Stereo samples overlap inside a SoundFont. If the keyboard refuses the file, export Korg multisamples instead.")
            }
            if !model.readsSoundFonts { p.notes.append("The \(model.rawValue) manual does not list SoundFont import. Choose Korg multisamples.") }
            p.files = [("\(clean(name)).sf2", try SoundFont.write(out, name: name))]
            p.steps = model.soundFontSteps(stereo: stereo, layered: layered)
        case .wav, .kit:
            // Two kits can use the same keys, so each has its own folder and is built on its own.
            let apart = format == .kit && list.count > 1
            var used = Set<String>(), folders = Set<String>(), unknown = 0
            for m in list {
                var kit = clean(m.name), n = 2
                while !folders.insert(kit.lowercased()).inserted { kit = "\(clean(m.name)) \(n)"; n += 1 }
                let folder = clean(name) + (apart ? "/" + kit : "")
                if apart { used = [] }
                for z in format == .kit ? m.zones.sorted(by: { ($0.low, $0.velLow, $0.velHigh) < ($1.low, $1.velLow, $1.velHigh) }) : m.zones {
                    var base = clean(z.name)
                    if format == .kit, !z.name.allSatisfy(\.isASCII) { p.notes.append("“\(z.name)” has letters outside plain English. Nobody has tried how the keyboard shows them in a file name. To be sure, rename the sample in plain letters.") }
                    if format == .kit {
                        // Key and velocity come before the name, because the keyboard may cut long names at the end.
                        let family = DrumFamily.named(in: z.name)
                        if model == .pa5x {
                            if family == nil { unknown += 1 }
                            if let family, base.uppercased().hasPrefix(family.rawValue), base.count > 2 { base.removeFirst(2) }
                        }
                        let wide = z.high > z.low
                        base = (model == .pa5x ? (family ?? .effect).rawValue : "") + String(format: wide ? "%03d-%03d " : "%03d ", z.low, z.high) + noteName(z.low) + (wide ? "-" + noteName(z.high) : "")
                            + String(format: " v%03d-%03d ", z.velLow, max(z.velLow, z.velHigh)) + base
                    }
                    var file = base, n = 2
                    while !used.insert(file.lowercased()).inserted { file = "\(base) \(n)"; n += 1 }
                    p.files.append(("\(folder)/\(file).wav", AudioFiles.wav(z)))
                    if format == .kit { p.items.append("\(apart ? "Folder “\(kit)”, " : "")\(noteName(z.low))\(z.high > z.low ? "–" + noteName(z.high) : ""), velocity \(z.velLow)–\(max(z.velLow, z.velHigh)): \(file).wav") }
                }
            }
            guard format == .kit else { break }
            p.steps = model.drumKitSteps(layered: layered, wide: list.contains { $0.zones.contains { $0.high > $0.low } }, several: apart)
            if model == .pa5x {
                p.info.append("The first letter of each file name files the sample under a drum family: B_ bass drum, S_ snare, H_ hi-hat, T_ tom, C_ cymbal, L_ Latin, E_ ethnic, X_ special effects.")
                if unknown > 0 { p.info.append("\(unknown) name\(unknown == 1 ? " does" : "s do") not say which kind of drum it is, so \(unknown == 1 ? "it goes" : "they go") under special effects. To change that, put a word such as Kick, Snare or Conga in the sample's name.") }
            }
            if let most = model.maxDrumLayers { for m in list {
                var on = [Int](repeating: 0, count: 128)
                for z in m.zones { for k in z.low...max(z.low, z.high) { on[k] += 1 } }
                let full = (0..<128).filter { on[$0] > most }
                if let k = full.first { p.notes.append("\(apart ? "In “\(m.name)”, " : "")\(noteName(k))\(full.count > 1 ? " and \(full.count - 1) more keys have" : " has") more than \(most) samples, the most velocity layers a Drum Kit key of the \(model.rawValue) can hold.") }
            } }
        }
        if format == .kit || format == .soundFont, model.isPa {
            let zones = list.flatMap(\.zones)
            p.notes += Korg.limitNotes(samples: format == .kit ? zones.count : zones.reduce(0) { $0 + $1.channels.count },
                                       bytes: list.reduce(0) { $0 + $1.sampleBytes }, shortLoops: zones.filter(\.hasShortLoop).map(\.name), for: model)
        }
        var seen = Set<String>()
        p.notes = p.notes.filter { seen.insert($0).inserted }
        p.listed.removeAll { $0.shown == [$0.name] }
        // A multisample and its sample often share a name.
        p.listed = p.listed.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        return p
    }
    /// One line that says what will be written.
    func summary(_ multisamples: Int) -> String {
        let bytes = files.reduce(0) { $0 + $1.data.count }
        return "\(files.count.formatted()) file\(files.count == 1 ? "" : "s"), \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)), \(multisamples) multisample\(multisamples == 1 ? "" : "s")"
    }
    static func clean(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/:\\*?\"<>|").union(.controlCharacters)).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        var cut = String(t.prefix(80))
        // A file name holds 255 bytes, and some letters take many. The rest is room for a number and an ending.
        while cut.utf8.count > 200 { cut.removeLast() }
        cut = cut.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return cut.isEmpty ? "Untitled" : cut
    }
    func sheet(_ name: String, _ model: KeyboardModel) -> String {
        var s = ["\(name): keyboard notes for \(model.rawValue)", "Written by Arranger Bench"]
        if !notes.isEmpty { s += ["", "CHECK FIRST"] + notes.map { "- " + $0 } }
        s += ["", "IMPORT"] + steps.enumerated().map { "\($0 + 1). \($1)" }
        if !listed.isEmpty { s += ["", "NAMES ON THE KEYBOARD"] + listed.map { "- " + $0.line } }
        s += ["", "CONTENTS"] + items.map { "- " + $0 }
        if !info.isEmpty { s += ["", "GOOD TO KNOW"] + info.map { "- " + $0 } }
        return s.joined(separator: "\n") + "\n"
    }
}

extension KorgStyleWriter.Output {
    /// Without a place in a .SET folder it is a Pa5X style, which is a file of its own.
    var files: [(path: String, data: Data)] { [(path.isEmpty ? "\(SamplePlan.clean(name)).STG" : "\(SamplePlan.clean(name)).SET/\(path)", bank)] }
}

extension Style {
    /// The sections an export will hold, in the words used on screen: "Variation 1 (3 chord variations), Break".
    var exportedSections: [String] {
        var out: [(String, Int)] = []
        for p in exportedParts { if out.last?.0 == p.title { out[out.count - 1].1 += 1 } else { out.append((p.title, 1)) } }
        return out.map { $1 > 1 ? "\($0) (\($1) chord variations)" : $0 }
    }
}

struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    let kind: AppModel.ExportKind
    @AppStorage("sampleFormat") private var format = SampleFormat.korg
    @State private var everything = true
    @State private var plan: Result<SamplePlan, Error>?
    @State private var showsContents = false
    /// The steps on the keyboard, in place of what to check first.
    @State var showsSteps = false
    @State private var showsSettings = false
    @State private var showsFacts = false
    /// Off, the style goes out as a MIDI file. Only a style from a .STY bank, or from a .STG file for a Pa5X, has the choice.
    @State var asBank = false
    @State private var bank: Result<KorgStyleWriter.Output, Error>?

    private var isStage: Bool { model.style.stage != nil }
    private var hasOwnFormat: Bool { kind == .style && (isStage ? target == .pa5x : model.style.korg != nil) }
    private var ownFormat: Bool { asBank && hasOwnFormat }
    private var target: KeyboardModel { kind == .style && !model.keyboard.isPa ? .pa5x : model.keyboard }
    /// The chosen format, or the usual one where this keyboard cannot read it. The choice itself is kept.
    private var active: SampleFormat { SampleFormat.offered(for: target).contains(format) ? format : .korg }
    private var list: [Multisample] { everything ? model.banks : [model.current] }
    private var name: String { everything && model.banks.count > 1 ? model.projectURL?.deletingPathExtension().lastPathComponent ?? model.current.name : model.current.name }

    var body: some View {
        FitSheet(page: showsSteps ? 1 : 0) {
            Text(kind == .style ? "Export Style" : "Export Samples").font(.title2.bold())
            Form {
                Picker("Keyboard", selection: Binding(get: { target }, set: { model.choose($0) })) {
                    ForEach(KeyboardModel.allCases.filter { kind == .samples || $0.isPa }) { Text($0.rawValue).tag($0) }
                }
                if hasOwnFormat {
                    Picker("Format", selection: $asBank) { Text("MIDI file").tag(false); Text(isStage ? "Pa5X style (.STG), experimental" : "Korg style bank, experimental").tag(true) }
                }
                if kind == .samples {
                    Picker("Format", selection: Binding(get: { active }, set: { format = $0 })) { ForEach(SampleFormat.offered(for: target)) { Text($0.rawValue).tag($0) } }
                    if model.banks.count > 1 {
                        Picker("Export", selection: $everything) {
                            Text("All \(model.banks.count) multisamples").tag(true)
                            Text("Only “\(model.current.name)”").tag(false)
                        }
                    }
                }
            }
            if kind == .samples { Text(active.about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Divider()
            if hasSteps {
                Picker("Show", selection: $showsSteps) { Text("Before You Export").tag(false); Text("\(steps.count) Steps on the Keyboard").tag(true) }.pickerStyle(.segmented).labelsHidden()
            }
        } content: {
            if hasSteps, showsSteps {
                SheetLines(steps.enumerated().map { "\($0 + 1). \($1)" })
                Text("The steps appear again after the export, and are saved as a text file beside it.").font(.callout).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            } else { details }
        } bottom: {
            Button("Cancel") { model.export = nil }.keyboardShortcut(.cancelAction)
            Button("Export…") { go() }.keyboardShortcut(.defaultAction).disabled(!ready)
        }
        .task(id: choice) { await prepare() }
        // Another choice has warnings of its own, so they come first again.
        .onChange(of: choice) { showsSteps = false }
    }

    private var choice: String { "\(target.rawValue)\(active.rawValue)\(everything)\(ownFormat)" }
    private var ready: Bool {
        if ownFormat { return (try? bank?.get())?.isReady == true }
        if kind == .style { return !model.style.exportedParts.isEmpty }
        if case .success = plan { return true }
        return false
    }
    private var checks: [String] {
        if kind == .style { return model.style.exportNotes(for: target) }
        if case .success(let p) = plan { return p.notes }
        return []
    }

    private var hasSteps: Bool { ready && !steps.isEmpty }
    private var steps: [String] { ownFormat && isStage ? KorgStageWriter.steps() : ownFormat ? target.styleBankSteps(file: model.style.korg?.file ?? "") : kind == .style ? model.style.exportedParts.isEmpty ? [] : model.style.importSteps(for: target) : (try? plan?.get())?.steps ?? [] }

    /// What an import can do to what is already in the keyboard. Always in sight.
    static func cautions(_ kind: AppModel.ExportKind, _ m: KeyboardModel) -> [SheetNote] {
        guard m.isPa else { return [.init(.danger, "Not yet tried on a real keyboard."), .init(.danger, "If it asks where the samples go, choose Append. Clear deletes the samples now in memory."), .init(.loss, KeyboardModel.powerOffWarning)] }
        return [.init(.danger, "Not yet tried on a real \(m.rawValue). Make a backup first."),
                .init(.danger, kind == .style ? "The import replaces these sections in the style you import into." : "Save to an empty location. Anything already there is deleted.")]
    }
    static func bankCautions(isStage: Bool) -> [SheetNote] {
        [.init(.danger, "Experimental: not yet tried on a keyboard. Make a backup first."),
         isStage ? .init(.danger, "Save to an empty User location. A style already there is replaced.") : .init(.danger, "Load only this style, into an empty location. A whole set replaces the styles in memory.")]
    }
    /// Notes from opening the file that tell of nothing lost, or that repeat a warning of the export. Any other note stays in sight, also one with new words.
    static func canWait(_ note: String, beside checks: [String]) -> Bool {
        ["The style has no channel table (CASM)", "The Chord Table gives some chords to chord variations that have no notes here"].contains { note.hasPrefix($0) }
            || note.contains(" is longer than 32 bars") && checks.contains { $0.hasPrefix("Longer than the 32 bars allowed") }
    }

    /// What is written, then a line for every danger and every loss. Only the full texts, settings, facts and lists wait behind a click.
    @ViewBuilder private var details: some View {
        if ownFormat { bankDetails } else if kind == .samples, plan == nil {
            ProgressView("Preparing…").controlSize(.small)
        } else if case .failure(let e) = plan, kind == .samples {
            Label(e.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        } else {
            let done = try? plan?.get(), list = kind == .style ? model.checks : [], sections = kind == .style ? model.style.exportedSections : []
            let checks = checks, opened = kind == .style ? model.style.fileNotes ?? [] : [], byHand = list.filter { $0.kind.group == .byHand && $0.kind != .sounds && $0.kind != .own }
            // Sounds that are missing and what the export leaves out are more than a setting.
            let differs = list.filter { $0.kind == .sounds || $0.kind.group == .lost && $0.kind != .neverChosen }
            let facts = (done?.info ?? []) + list.filter { $0.kind == .neverChosen }.map { "\($0.title). \($0.advice)" } + opened.filter { Self.canWait($0, beside: checks) }
            let lost = opened.filter { !Self.canWait($0, beside: checks) }, isFine = checks.isEmpty && differs.isEmpty && lost.isEmpty && done?.listed.allSatisfy(\.isWhole) != false
            if let done { summary(done.summary(self.list.filter { !$0.zones.isEmpty }.count) + ".", isFine) } else if !sections.isEmpty {
                summary("1 MIDI file and a text file, with \(sections.count) section\(sections.count == 1 ? "" : "s").", isFine)
            }
            let notes = (hasSteps ? Self.cautions(kind, target) : []) + SheetNote.list(checks) + SheetNote.list(differs.map { "\($0.title). \($0.advice)" }) + SheetNote.list(lost, unknown: .loss) + (done.map { ListedName.notes($0.listed) } ?? [])
            lines(notes)
            if !sections.isEmpty {
                let volumes = model.style.exportedParts.contains { model.style.parts[$0]!.tracks.contains { $0.volume != nil && !$0.notes.isEmpty } }
                fold("Set by hand on the keyboard: \((["tempo"] + (volumes ? ["track volumes"] : []) + byHand.map(Self.short)).joined(separator: ", "))", $showsSettings) {
                    Text("The import leaves these out. The text file lists them for every section and track.").foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    ForEach(byHand) { c in (Text(c.title).fontWeight(.medium) + Text("  \(c.advice)").foregroundStyle(Color.quiet)).fixedSize(horizontal: false, vertical: true) }
                }
                fold("Sections (\(sections.count))", $showsContents) {
                    Text("\(sections.joined(separator: ", ")). Any other section already in the style on the keyboard stays as it is.").fixedSize(horizontal: false, vertical: true)
                }
            }
            if !facts.isEmpty { fold("Good to know (\(facts.count))", $showsFacts) { SheetLines(facts) } }
            let items = done?.items ?? []
            if !items.isEmpty {
                fold("Contents (\(items.count.formatted()))", $showsContents) {
                    SheetLines(items.prefix(40).map { $0 })
                    if items.count > 40 { Text("and \(items.count - 40) more, listed in the text file").foregroundStyle(Color.quiet) }
                }
            }
        }
    }
    /// Dangers first, whatever they are about.
    private func lines(_ notes: [SheetNote]) -> some View {
        let all = notes.enumerated().sorted { ($0.element.weight.rawValue, $0.offset) < ($1.element.weight.rawValue, $1.offset) }.map(\.element)
        return VStack(alignment: .leading, spacing: 8) { ForEach(Array(all.enumerated()), id: \.element.id) { NoteLine($0.element) } }
    }
    @ViewBuilder private var bankDetails: some View {
        switch bank {
        case nil: ProgressView("Preparing…").controlSize(.small)
        case .failure(let e): Label(e.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        case .success(let b):
            ForEach(b.problems, id: \.self) { Label($0, systemImage: "xmark.octagon").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            if b.isReady { summary(isStage ? "A new .STG file and a text file. The file you opened is not touched." : "A new .SET folder with only this style, and a text file.", false) }
            lines(Self.bankCautions(isStage: isStage) + (isStage ? [] : SheetNote.list([target.styleBankFacts(model.style.korg).joined(separator: " ")])) + SheetNote.list(b.notes)
                + (b.isReady ? [.init(.note, b.changed.isEmpty ? "Nothing was changed, so it is the original style, byte for byte." : "Everything not changed here stays as it was in the original file.")] : []))
            if b.isReady, !b.changed.isEmpty { fold("Changed (\(b.changed.count))", $showsContents) { SheetLines(b.changed) } }
        }
    }
    private func summary(_ text: String, _ isFine: Bool) -> some View {
        Label { Text(text + (isFine ? " No problems found for the \(target.rawValue)." : "")).fontWeight(.medium).fixedSize(horizontal: false, vertical: true) }
            icon: { Image(systemName: isFine ? "checkmark.circle" : "square.and.arrow.up").symbolRenderingMode(.multicolor) }
    }
    private static func short(_ c: StyleCheck) -> String {
        switch c.kind { case .keyChord: "Key/Chord"; case .trackType: "Track Type"; case .chordTable: "Chord Table"; case .ntt: "NTT"; case .keyRange: "key range"; default: c.title }
    }
    private func fold(_ title: String, _ open: Binding<Bool>, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        DisclosureGroup(isExpanded: open) { VStack(alignment: .leading, spacing: 6, content: content).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4) }
            label: { Text(title).fixedSize(horizontal: false, vertical: true) }
    }

    private func prepare() async {
        if ownFormat {
            let s = model.style
            let r = await Task.detached(priority: .userInitiated) { Result { try s.stage != nil ? KorgStageWriter.write(s) : KorgStyleWriter.write(s) } }.value
            if !Task.isCancelled { bank = r }
        }
        guard kind == .samples else { return }
        plan = nil
        let list = list, format = active, keyboard = target, name = name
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
            if ownFormat, let b = try bank?.get() {
                written = try Exporter.write(b.files, sheet: isStage ? KorgStageWriter.sheet(b, for: model.style) : KorgStyleWriter.sheet(b, for: model.style, target), into: folder)
            } else if kind == .style {
                let s = model.style
                written = try Exporter.write([("\(SamplePlan.clean(s.name)).mid", s.midi(for: target).data())], sheet: s.sheet(for: target), into: folder)
            } else {
                let plan = try self.plan!.get()
                written = try Exporter.write(plan.files, sheet: plan.steps.isEmpty ? nil : plan.sheet(name, target), into: folder)
            }
            let steps = steps
            model.export = nil
            // The sheet must close before another can open.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                model.announce("Exported “\(written.lastPathComponent)”", steps.enumerated().map { "\($0 + 1). \($1)" }, reveal: written)
            }
        } catch { model.export = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.fail("Export failed", error) } }
    }
}

enum Exporter {
    /// Writes files whose paths share one top-level name. If that name is taken, a number is added, so nothing is replaced.
    static func write(_ files: [(path: String, data: Data)], sheet: String?, into folder: URL) throws -> URL {
        let fm = FileManager.default
        // A link that leads nowhere is somebody's too, so the name itself is looked up, not what it points to.
        func isTaken(_ u: URL) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 }
        // Only the first name is checked against what is there, so no path may climb out from under it.
        guard files.allSatisfy({ f in let p = f.path.split(separator: "/"); return !p.isEmpty && !p.contains { $0 == ".." || $0 == "." } }) else { throw FormatError("A file name in this export is not safe, so nothing was written.") }
        let tops = Set(files.map { $0.path.split(separator: "/").first.map(String.init) ?? $0.path })
        func stem(_ t: String) -> String { (t as NSString).deletingPathExtension }
        func ext(_ t: String) -> String { let e = (t as NSString).pathExtension; return e.isEmpty ? "" : "." + e }
        var mark = "", n = 2
        func renamed(_ t: String) -> String {
            // Korg names are limited to eight characters.
            let isKorg = stem(t) == stem(t).uppercased() && stem(t).count <= 8
            return (isKorg && !mark.isEmpty ? String(stem(t).prefix(8 - mark.count)) + mark : stem(t) + (mark.isEmpty ? "" : " " + mark)) + ext(t)
        }
        while tops.contains(where: { isTaken(folder.appendingPathComponent(renamed($0))) }) { mark = "\(n)"; n += 1 }
        var main = folder, made: [URL] = [], tried = Set<String>(), folders = Set<String>()
        // Half an export must not pass for a whole one. Only what was made here is taken away again: a name joins the list once it is ours.
        do {
        for f in files {
            var parts = f.path.split(separator: "/").map(String.init)
            parts[0] = renamed(parts[0])
            let top = folder.appendingPathComponent(parts[0])
            if parts.count > 1, tried.insert(parts[0]).inserted {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                // Fails if something of that name came in between.
                try fm.createDirectory(at: top, withIntermediateDirectories: false); made.append(top)
            }
            let u = folder.appendingPathComponent(parts.joined(separator: "/"))
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            for i in parts.indices.dropLast() { let d = parts[...i].joined(separator: "/"); if folders.insert(d).inserted { Companion.remove(for: folder.appendingPathComponent(d)) } }
            try f.data.write(to: u, options: .atomic)
            if parts.count == 1 { made.append(top) }
            Companion.remove(for: u)
            main = folder.appendingPathComponent(parts[0])
        }
        if let sheet {
            var u = folder.appendingPathComponent("\(stem(main.lastPathComponent)) - keyboard notes.txt"), k = 2
            while isTaken(u) { u = folder.appendingPathComponent("\(stem(main.lastPathComponent)) - keyboard notes \(k).txt"); k += 1 }
            // A changed folder name has to be right in the notes too.
            let text = tops.reduce(sheet) { $0.replacingOccurrences(of: "- \($1)/", with: "- \(renamed($1))/") }
            try Data(text.utf8).write(to: u, options: .atomic)
            made.append(u)
            Companion.remove(for: u)
        }
        } catch { for u in made { try? fm.removeItem(at: u); Companion.remove(for: u) }; throw error }
        return main
    }
}
