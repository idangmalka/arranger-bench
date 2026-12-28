import AppKit
import BenchCore
import SwiftUI
import UniformTypeIdentifiers

enum Workspace: String, CaseIterable { case samples = "Samples", styles = "Styles" }

@MainActor
final class AppModel: ObservableObject {
    struct Notice: Identifiable { let id = UUID(); var title: String; var lines: [String] }
    private struct Snapshot { var banks: [Multisample]; var bank: Int; var style: Style; var part: PartID; var name: String }

    @Published var workspace = Workspace.samples
    @Published var banks = [Multisample(name: "New Multisample")]
    @Published var bank = 0
    @Published var selection = Set<UUID>()
    @Published var style = Style.template()
    @Published var part = PartID(.variation, 1)
    @Published var track = StyleTrack.drum
    @Published var muted = Set<Int>()
    @Published var solo: Int?
    @Published var playing = false
    @Published var busy: String?
    @Published var notice: Notice?
    @Published private var undoStack: [Snapshot] = []
    @Published private var redoStack: [Snapshot] = []
    private(set) var samplesDirty = false, styleDirty = false
    private var audioWaiting = 0, audioAnswered = 0
    private var lastEdit = (name: "", at: Date.distantPast)

    let samplePlayer = SamplePlayer(), stylePlayer = StylePlayer()

    var current: Multisample { banks[bank] }
    var cv: ChordVariation? { style.parts[part] }
    /// The selected samples, or all of them when nothing is selected.
    var targets: [Int] {
        let i = current.zones.indices.filter { selection.contains(current.zones[$0].id) }
        return i.isEmpty ? Array(current.zones.indices) : i
    }
    var focused: Int? { current.zones.firstIndex { selection.contains($0.id) } }

    // MARK: Undo

    private var now: Snapshot { Snapshot(banks: banks, bank: bank, style: style, part: part, name: lastEdit.name) }

    /// Repeated edits with one name within a second (a dragged slider) form a single undo step.
    private func remember(_ name: String) {
        if name != lastEdit.name || Date().timeIntervalSince(lastEdit.at) > 1 {
            undoStack.append(now)
            if undoStack.count > 60 { undoStack.removeFirst() }
        }
        redoStack = []
        lastEdit = (name, Date())
    }
    func editSamples(_ name: String, _ change: (inout Multisample) -> Void) {
        remember(name); samplesDirty = true
        change(&banks[bank])
    }
    func editZones(_ name: String, _ change: (inout Zone) -> Void) {
        let t = targets
        editSamples(name) { m in for i in t { change(&m.zones[i]) } }
    }
    func editStyle(_ name: String, _ change: (inout Style) -> Void) {
        remember(name); styleDirty = true
        change(&style)
        refreshPlayback()
    }
    func editPart(_ name: String, _ change: (inout ChordVariation) -> Void) {
        guard style.parts[part] != nil else { return }
        editStyle(name) { change(&$0.parts[part]!) }
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() { if let s = undoStack.popLast() { redoStack.append(now); restore(s) } }
    func redo() { if let s = redoStack.popLast() { undoStack.append(now); restore(s) } }
    private func restore(_ s: Snapshot) {
        banks = s.banks; bank = s.bank; style = s.style; part = s.part
        samplesDirty = true; styleDirty = true
        lastEdit = ("", .distantPast)
        refreshPlayback()
    }

    // MARK: Opening

    static let audioTypes = ["wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "mp3", "m4a"]
    static let bankTypes = ["ksc", "kmp", "ksf", "sf2"]
    static let styleTypes = ["mid", "midi", "sty", "prs", "sst", "bcs", "pcs", "fps"]

    func openPanel() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = (Self.audioTypes + Self.bankTypes + Self.styleTypes).compactMap { UTType(filenameExtension: $0) }
        p.message = "Choose samples, Korg KSC, KMP or KSF files, SoundFonts, MIDI files or Yamaha styles."
        if p.runModal() == .OK { open(p.urls) }
    }

    func open(_ urls: [URL]) {
        func pick(_ t: [String]) -> [URL] { urls.filter { t.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }
        let audio = pick(Self.audioTypes + ["ksf"]), bankFiles = pick(["ksc", "kmp", "sf2"]), styles = pick(Self.styleTypes)
        if let s = styles.first {
            guard !styleDirty || confirm("Replace the current style?", "Changes you have not exported will be lost.", "Replace") else { return }
            openStyle(s)
        }
        if !audio.isEmpty || !bankFiles.isEmpty { openSamples(audio, bankFiles) }
        if audio.isEmpty, bankFiles.isEmpty, styles.isEmpty {
            notice = Notice(title: "Nothing to open", lines: ["None of those files are a supported format."])
        }
    }

    private func openStyle(_ url: URL) {
        do {
            let head = try FileHandle(forReadingFrom: url).read(upToCount: 4)
            guard head == Data("MThd".utf8) else {
                notice = Notice(title: "“\(url.lastPathComponent)” can't be opened", lines: [
                    "This is not a MIDI-based style. Korg's own STY format is not published, so this app cannot read it.",
                    "On the keyboard, use Style Record > Export SMF and hold SHIFT while touching Execute. Then open the MIDI file here."])
                return
            }
            let r = try Style.read(try Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            guard let first = r.style.parts.keys.sorted().first else { throw FormatError("No style sections were found.") }
            remember("open style"); stop()
            style = r.style; part = first; styleDirty = false; workspace = .styles
            track = StyleTrack.allCases.first { !r.style.parts[first]!.tracks[$0.rawValue].notes.isEmpty } ?? .drum
            if !r.notes.isEmpty { notice = Notice(title: "Style opened", lines: r.notes) }
        } catch { fail("“\(url.lastPathComponent)” can't be opened", error) }
    }

    private func openSamples(_ audio: [URL], _ bankFiles: [URL]) {
        workspace = .samples
        busy = "Reading and detecting pitch…"
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> ([Zone], [Multisample], [String]) in
                var warnings: [String] = [], sets: [Multisample] = []
                for u in bankFiles {
                    do {
                        switch u.pathExtension.lowercased() {
                        case "ksc": let x = try Korg.readKSC(u); sets += x.multisamples; warnings += x.warnings
                        case "kmp": let x = try Korg.readKMP(u); sets.append(x.multisample); warnings += x.warnings
                        default: sets += try SoundFont.read(try Data(contentsOf: u))
                        }
                    } catch { warnings.append(error.localizedDescription) }
                }
                var zones = [Zone?](repeating: nil, count: audio.count)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: audio.count) { i in
                    do {
                        var z = audio[i].pathExtension.lowercased() == "ksf" ? try Korg.readKSF(audio[i]) : try AudioFiles.read(audio[i])
                        z.detected = PitchDetector.detect(z.mono, sampleRate: z.sampleRate)
                        if !z.rootFromFile { z.applyDetectedPitch() }
                        lock.withLock { zones[i] = z }
                    } catch { lock.withLock { warnings.append(error.localizedDescription) } }
                }
                return (zones.compactMap { $0 }, sets.filter { !$0.zones.isEmpty }, warnings)
            }.value
            busy = nil
            var lines = r.2
            if !r.0.isEmpty || !r.1.isEmpty { remember("open samples") }
            if !r.0.isEmpty {
                samplesDirty = true
                banks[bank].zones += r.0
                let mystery = r.0.filter { $0.detected == nil && !$0.rootFromFile }
                if !mystery.isEmpty { lines.append("No clear pitch in \(mystery.map(\.name).joined(separator: ", ")). Set the root by hand, or use Drum map.") }
                if mystery.count == r.0.count { banks[bank].mapDrums() } else { banks[bank].autoMap() }
                selection = [r.0[0].id]
            }
            if !r.1.isEmpty {
                if banks.count == 1, banks[0].zones.isEmpty { banks = [] }
                bank = banks.count
                banks += r.1
                selection = [banks[bank].zones[0].id]
            }
            if !lines.isEmpty { notice = Notice(title: r.0.isEmpty && r.1.isEmpty ? "Nothing was opened" : "Opened, with notes", lines: lines) }
        }
    }

    // MARK: Sample actions

    func detect() {
        let t = targets, zones = t.map { current.zones[$0] }, target = bank
        busy = "Detecting pitch…"
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [PitchEstimate?] in
                var out = [PitchEstimate?](repeating: nil, count: zones.count)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: zones.count) { i in
                    let e = PitchDetector.detect(zones[i].mono, sampleRate: zones[i].sampleRate)
                    lock.withLock { out[i] = e }
                }
                return out
            }.value
            busy = nil
            guard target == bank else { return }
            let byID = Dictionary(uniqueKeysWithValues: zip(zones.map(\.id), found))
            editSamples("detect") { m in
                for i in m.zones.indices { if let e = byID[m.zones[i].id] { m.zones[i].detected = e; m.zones[i].applyDetectedPitch() } }
            }
            let none = zip(zones, found).filter { $0.1 == nil }.map(\.0.name)
            if !none.isEmpty { notice = Notice(title: "Some samples have no clear pitch", lines: ["Left unchanged: \(none.joined(separator: ", "))."]) }
        }
    }
    func matchLoudness() {
        let t = targets, levels = t.map { current.zones[$0].loudnessDb }.filter(\.isFinite)
        guard !levels.isEmpty else { return }
        let mean = levels.reduce(0, +) / Double(levels.count)
        // One shared target that never pushes any sample into clipping.
        let room = t.map { i -> Double in
            let z = current.zones[i]
            return z.peak > 0 ? -0.1 - 20 * log10(Double(z.peak)) + z.loudnessDb : .infinity
        }.min() ?? mean
        let goal = min(mean, room)
        editZones("match loudness") { if $0.loudnessDb.isFinite { $0.gain(db: goal - $0.loudnessDb) } }
    }
    func autoLoop() {
        var failed: [String] = []
        editZones("auto loop") { if !$0.autoLoop() { failed.append($0.name) } }
        if !failed.isEmpty { notice = Notice(title: "No good loop found", lines: ["Unchanged: \(failed.joined(separator: ", ")). These are too short, or change too much to loop cleanly."]) }
    }
    func removeSelected() {
        guard !selection.isEmpty else { return }
        editSamples("remove") { $0.zones.removeAll { selection.contains($0.id) } }
        selection = []
    }
    func noteOn(_ key: Int, velocity: Int = 100) {
        samplePlayer.on(key, velocity: velocity, in: current, done: audioReply { _ in })
    }

    // MARK: Style actions

    func newStyle() {
        guard !styleDirty || confirm("Start a new style?", "Changes you have not exported will be lost.", "New Style") else { return }
        remember("new style"); stop()
        style = .template(); part = PartID(.variation, 1); styleDirty = false; workspace = .styles
    }
    func select(_ p: PartID) { part = p; refreshPlayback() }
    var effectiveMutes: Set<Int> { solo.map { s in Set(0..<8).subtracting([s]) } ?? muted }
    func togglePlay() {
        if playing { stop(); return }
        guard cv != nil else { return }
        playing = true
        startStyle()
    }
    func stop() { stylePlayer.stop(); playing = false }
    func refreshPlayback() {
        guard playing else { return }
        guard cv != nil else { stop(); return }
        startStyle()
    }
    private func startStyle() {
        stylePlayer.play(style, part: part, muted: effectiveMutes, done: audioReply { $0.playing = false })
    }

    /// Reports an audio error, or says so if the sound device has not answered after five seconds.
    private func audioReply(onError: @escaping @MainActor (AppModel) -> Void) -> @Sendable (Error?) -> Void {
        audioWaiting += 1
        let ticket = audioWaiting
        Task {
            try? await Task.sleep(for: .seconds(5))
            guard audioAnswered < ticket, notice == nil else { return }
            onError(self)
            notice = Notice(title: "The sound device isn't responding", lines: [
                "Editing and exporting still work. Pick another output in System Settings > Sound, or unplug and reconnect the device, then reopen the app."])
        }
        return { error in
            Task { @MainActor in
                self.audioAnswered = max(self.audioAnswered, ticket)
                if let error { onError(self); self.fail("Can't play", error) }
            }
        }
    }

    // MARK: Export

    func exportKorg() {
        do {
            let e = try Korg.bank(current, named: current.name)
            guard let folder = chooseFolder("Choose a folder, such as a USB stick. A KSC file and its sample folder will be written there.") else { return }
            let clash = e.files.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.path).path) }
            guard clash.isEmpty || confirm("Replace \(clash.count) existing file\(clash.count == 1 ? "" : "s")?", "“\(folder.lastPathComponent)” already has a bank with this name.", "Replace") else { return }
            for f in e.files {
                let u = folder.appendingPathComponent(f.path)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try f.data.write(to: u, options: .atomic)
            }
            if banks.count == 1 { samplesDirty = false }
            notice = Notice(title: "Korg bank exported", lines: ["Wrote \(e.files.last!.path) to “\(folder.lastPathComponent)”."] + e.notes)
        } catch { fail("Export failed", error) }
    }
    func exportSoundFont() {
        do {
            let d = try SoundFont.write(current)
            if save(d, "\(current.name).sf2"), banks.count == 1 { samplesDirty = false }
        } catch { fail("Export failed", error) }
    }
    func exportWavs() {
        guard !current.zones.isEmpty, let folder = chooseFolder("Choose a folder for the WAV files.") else { return }
        do {
            var used = Set<String>()
            for i in targets {
                let z = current.zones[i], base = z.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
                var name = base, n = 2
                while !used.insert(name.lowercased()).inserted || FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".wav").path) {
                    name = "\(base) \(n)"; n += 1
                }
                try AudioFiles.wav(z).write(to: folder.appendingPathComponent(name + ".wav"), options: .atomic)
            }
            notice = Notice(title: "Samples exported", lines: ["Wrote \(targets.count) WAV files, with root keys and loops, to “\(folder.lastPathComponent)”."])
        } catch { fail("Export failed", error) }
    }
    func exportStyle() {
        if save(style.midi().data(), "\(style.name).mid") {
            styleDirty = false
            notice = Notice(title: "Style exported", lines: [
                "On the keyboard, open Style Record > Import > Import SMF and select the file.",
                "Hold SHIFT while touching Execute, so that every section is imported.",
                "Tick Initialize for a new style. Leave it off if the file came from a style already on the keyboard.",
                "Set Key/Chord, tempo and track volumes on the keyboard. A MIDI import does not carry them."])
        }
    }
    func exportPart() { _ = save(style.midi(only: part).data(), "\(style.name) \(part.marker).mid") }

    private func save(_ d: Data, _ name: String) -> Bool {
        let p = NSSavePanel()
        p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
        guard p.runModal() == .OK, let u = p.url else { return false }
        do { try d.write(to: u, options: .atomic); return true } catch { fail("Export failed", error); return false }
    }
    private func chooseFolder(_ message: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Export Here"; p.message = message
        return p.runModal() == .OK ? p.url : nil
    }
    func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        a.addButton(withTitle: button); a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }
    private func fail(_ title: String, _ error: Error) { notice = Notice(title: title, lines: [error.localizedDescription]) }
}
