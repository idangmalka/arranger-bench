import AppKit
import BenchCore
import SwiftUI

/// A folder of the app's own sounds and a short style, made by the same exporters as anything else, with a page that says what
/// must be seen and heard. It is for trying a keyboard that nobody has tried yet.
struct KeyboardTestKit: Sendable {
    struct Item: Sendable {
        var title: String, folder: String
        /// What to do in one line. The steps in full are in the keyboard notes beside the files.
        var task: String, see: String, hear: String
        var files: [(path: String, data: Data)], sheet: String
    }
    static let folderName = "Arranger Bench Test Kit", checklistName = "Checklist.pdf"
    let model: KeyboardModel, items: [Item]

    init(for model: KeyboardModel) throws {
        self.model = model
        func item(_ m: Multisample, _ f: SampleFormat, _ title: String, _ folder: String, task: String, see: String, hear: String) throws -> Item {
            let p = try SamplePlan.make([m], f, model, name: m.name)
            return Item(title: title, folder: folder, task: task, see: see, hear: hear, files: p.files, sheet: p.sheet(m.name, model))
        }
        let scale = "White keys C3 to C5 play a rising scale with no jump and no sour note.", sides = " Each key sounds left, then right, then on both sides for as long as you hold it."
        let sfx = model.stereoSuffixes
        items = [
            try item(Multisample(name: "Bench Scale", zones: Self.scale(stereo: true)), .korg, "Korg multisamples (KMP)", "Multisample",
                     task: model.isPa ? "Import both KMP files, then build a Sound with two oscillators, one for each side." : "Load the KSC file with Append, then build a Program with two oscillators, one for each side.",
                     see: "The multisamples “Bench Scale\(sfx[0])” and “Bench Scale\(sfx[1])”\(model == .pa5x ? ", or one that the keyboard shows as stereo" : "").", hear: scale + sides),
            !model.isPa || !model.readsSoundFonts ? nil : try item(Multisample(name: "Bench Font", zones: Self.scale(stereo: model == .pa5x)), .soundFont, "SoundFont (SF2)", "SoundFont",
                     task: "Import the SF2 file, then build a Sound with one oscillator.", see: "The multisample “Bench Font”\(model == .pa5x ? ", as stereo" : "").",
                     hear: scale + (model == .pa5x ? sides : " Each key sounds for as long as you hold it.")),
            try item(Multisample(name: "Bench Kit", zones: Self.drums()), .kit, "Drum kit samples", "Drum Kit",
                     task: model == .pa5x ? "Import the folder of samples, then give each key of a new Drum Kit its sample." : "Load the seven samples, then give each key of a new Drum Kit its sample.",
                     see: model == .pa5x ? "Seven samples, each in its family: Kick in Bass Drums, two Snares in Snare Drums, Hat in HiHat, Tom in Toms, Crash in Cymbals, Conga in Latin Percussions." : "Seven new samples: Kick, Snare Soft, Snare Hard, Closed Hat, Low Tom, Crash and Conga.",
                     hear: "C2 thumps. D2 is dull when played softly and sharp when played hard. F#2 ticks, A2 is a low tom, C#3 hisses for two seconds, D#4 is a high drum."),
            !model.readsTXPrograms ? nil : try item(Multisample(name: "Bench Sound", zones: Self.scale(stereo: true, layered: true)), .sound, "Finished Sound (TX16Wx), experimental", "TX Sound",
                     task: "Import the TXPROG file to an empty User location. It needs system 1.3 or later.", see: "A finished Sound named “Bench Sound”, with two oscillators.",
                     hear: scale + sides + " Soft playing is mellow, hard playing is bright."),
            !model.isPa ? nil : { let s = Self.style()
                return Item(title: "Style (MIDI file)", folder: "Style",
                    task: "Import the MIDI file into a new Style, never into one of yours: \(model == .pa5x ? "touch New Style" : "choose Record New Style") first.",
                    see: "Notes in Intro 1, Variation 1, Variation 2 and Ending 1. The other sections are empty.",
                    hear: "Hold a C chord. Intro 1: four ticks. Variation 1: the bass climbs C, E, G, C over a drum beat. Variation 2: the same, and a chord on every beat. Ending 1: one long chord. Hold F: all but the drums moves to F.",
                    files: [("\(SamplePlan.clean(s.name)).mid", s.midi(for: model).data())], sheet: s.sheet(for: model)) }(),
        ].compactMap { $0 }
    }

    /// Writes a new folder. Nothing that is there already is touched, and half a kit is taken away again.
    func write(into parent: URL) throws -> URL {
        let top = try LibraryExport.newFolder(Self.folderName, in: parent)
        do {
            for (n, i) in items.enumerated() {
                let u = try LibraryExport.newFolder("\(n + 1) \(i.folder)", in: top)
                _ = try Exporter.write(i.files, sheet: i.sheet, into: u)
            }
            let page = top.appendingPathComponent(Self.checklistName)
            try checklist().write(to: page, options: .atomic)
            Companion.remove(for: page)
        } catch { try? FileManager.default.removeItem(at: top); Companion.remove(for: top); throw error }
        return top
    }

    // MARK: The page

    /// Each line with its look. Kept apart from the drawing, so that the words can be checked.
    enum Look { case title, heading, text, form }
    var lines: [(text: String, look: Look)] {
        var l: [(String, Look)] = [("Try It on Your \(model.rawValue)", .title),
            ("Made by Arranger Bench. \(model.isPa ? "The sounds and the style are its own." : "The sounds are its own.") The steps add new things and change none of yours. Always save to an empty location, and stop if the keyboard asks whether it may replace or delete anything.", .text),
            ("System version: ______________      Date: ______________", .form), ("First, back up", .heading)]
        l += model.backupSteps().enumerated().map { ("\($0 + 1). \($1)", .text) }
        l += [("\(model.backupSteps().count + 1). Save whatever you are editing on the keyboard, because opening an edit page can drop unsaved changes. Copy this whole folder to a USB stick formatted as FAT32.", .text)]
        if model.losesSamplesAtPowerOff { l += [("Leave the keyboard on until you have finished a test. It forgets loaded samples when you switch it off, and a Program built from them then has nothing to play. To go on later, load the files again.", .text)] }
        for (n, i) in items.enumerated() {
            l += [("\(n + 1). \(i.title)", .heading), ("Do: \(i.task) The steps are in the keyboard notes in the folder “\(n + 1) \(i.folder)”.", .text),
                  ("See: \(i.see)", .text), ("Hear: \(i.hear)", .text), ("[   ] Pass     [   ] Fail     What was different: ________________________________________", .form)]
        }
        return l + [("Afterwards", .heading), ("Tell us how it went, also if all is well: github.com/idangmalka/arranger-bench/issues. \(model.losesSamplesAtPowerOff ? "The test samples are gone when you switch the keyboard off. A Program or Drum Kit that you saved stays until you remove it." : "The test sounds stay in the keyboard until you remove them.")", .text)]
    }
    private func text(_ size: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (s, look) in lines {
            let p = NSMutableParagraphStyle(), scale = size / 10
            (p.paragraphSpacingBefore, p.paragraphSpacing) = look == .heading ? (7 * scale, 1.5 * scale) : look == .form ? (4 * scale, 3 * scale) : (0, 1.5 * scale)
            let font = look == .title ? NSFont.boldSystemFont(ofSize: size * 1.8) : look == .heading ? .boldSystemFont(ofSize: size * 1.15) : .systemFont(ofSize: size)
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: p]))
        }
        return out
    }
    /// One page that fits both A4 and Letter paper, in the largest type that leaves room for all of it.
    func checklist() throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 792)
        let room = page.insetBy(dx: 46, dy: 40)
        guard let to = CGDataConsumer(data: data), let c = CGContext(consumer: to, mediaBox: &page, nil) else { throw FormatError("The checklist could not be made.") }
        for size in stride(from: 11.0, through: 7.5, by: -0.25) {
            let s = text(size), f = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(s), CFRange(), CGPath(rect: room, transform: nil), nil)
            guard CTFrameGetVisibleStringRange(f).length == s.length else { continue }
            c.beginPDFPage(nil); CTFrameDraw(f, c); c.endPDFPage(); c.closePDF()
            return data as Data
        }
        throw FormatError("The checklist does not fit on one page.")
    }

    // MARK: The sounds

    private static let rate = 44_100
    /// Five roots from C3 to C5, spread over the whole keyboard. Stereo ones sound left, right, then both, and hold in a loop.
    static func scale(stereo: Bool, layered: Bool = false) -> [Zone] {
        var m = Multisample(name: "")
        for soft in layered ? [true, false] : [false] {
            for root in [48, 55, 60, 67, 72] {
                // G3 is recorded 30 cents sharp and says so. It is only in tune if the keyboard reads the tuning.
                let sharp = root == 55 ? 30 : 0, hz = 440 * pow(2, (Double(root - 69) + Double(sharp) / 100) / 12)
                // A loop of whole waves joins without a click.
                let waves = (0.4 * hz).rounded(), length = Int((waves * Double(rate) / hz).rounded()), step = 2 * Double.pi * waves / Double(length)
                let burst = rate * 3 / 10, start = stereo ? burst * 2 + rate / 5 : rate / 5
                var tone = [Float](repeating: 0, count: start + length)
                for k in soft ? 1...1 : 1...6 { for i in tone.indices { tone[i] += Float(sin(step * Double(i * k)) / Double(k) * (soft ? 0.3 : 0.22)) } }
                /// Five milliseconds in and out, so that no burst clicks.
                func side(_ silent: Range<Int>) -> [Float] {
                    var x = tone
                    let edge = rate / 200
                    for i in 0..<edge { x[i] *= Float(i) / Float(edge) }
                    guard !silent.isEmpty else { return x }
                    for i in silent { x[i] = 0 }
                    for i in 1...edge { x[silent.upperBound + i - 1] *= Float(i - 1) / Float(edge); if silent.lowerBound > 0 { x[silent.lowerBound - i] *= Float(i - 1) / Float(edge) } }
                    return x
                }
                var z = Zone(name: "\(noteName(root))\(layered ? soft ? " Soft" : " Hard" : "")", sampleRate: rate, channels: stereo ? [side(burst..<burst * 2), side(0..<burst)] : [side(0..<0)])
                z.root = root; z.tune = -sharp; z.rootFromFile = true; z.loop = SampleLoop(start: start, end: start + length)
                if layered { (z.velLow, z.velHigh) = soft ? (1, 80) : (81, 127) }
                m.zones.append(z)
            }
        }
        m.autoMap()
        return m.zones
    }
    static func drums() -> [Zone] {
        var seed: UInt32 = 1
        /// The same noise every time, so that every kit is the same.
        func noise() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed >> 8) / Double(1 << 23) - 1 }
        func hit(_ name: String, _ key: Int, _ seconds: Double, velocity: ClosedRange<Int> = 1...127, _ f: (Double) -> Double) -> Zone {
            let n = Int(seconds * Double(rate))
            var z = Zone(name: name, sampleRate: rate, channels: [(0..<n).map { i in Float(0.7 * f(Double(i) / Double(rate)) * min(1, Double(n - i) / 400)) }])
            z.root = key; z.low = key; z.high = key; z.fixedPitch = true; z.rootFromFile = true; z.velLow = velocity.lowerBound; z.velHigh = velocity.upperBound
            return z
        }
        /// A tone that falls towards `hz`, as a drum skin does.
        func skin(_ hz: Double, _ fall: Double) -> (Double) -> Double { { t in sin(2 * .pi * (hz * t + fall * (1 - exp(-t * 30)) / 30)) * exp(-t * 9) } }
        var low = 0.0
        return [hit("Kick", 36, 0.4, skin(50, 120)),
                hit("Snare Soft", 38, 0.25, velocity: 1...80) { t in low += (noise() - low) * 0.08; return (low * 1.5 + sin(2 * .pi * 180 * t) * 0.2) * exp(-t * 18) },
                hit("Snare Hard", 38, 0.25, velocity: 81...127) { t in (noise() * 0.8 + sin(2 * .pi * 180 * t) * 0.2) * exp(-t * 18) },
                hit("Closed Hat", 42, 0.08) { t in noise() * exp(-t * 60) }, hit("Low Tom", 45, 0.6, skin(90, 60)),
                hit("Crash", 49, 2) { t in noise() * exp(-t * 2) }, hit("Conga", 63, 0.35, skin(330, 40))]
    }

    // MARK: The style

    /// Four sections that cannot be mistaken for each other, on General MIDI sounds. It is written in C major.
    static func style() -> Style {
        var s = Style(name: "Bench Style"); s.bpm = 100
        let beat = s.ppq
        func section(_ bars: Int, _ add: (_ play: (StyleTrack, Int, Int, Int) -> Void) -> Void) -> ChordVariation {
            var cv = ChordVariation(bars: bars)
            cv.setDefaultSounds()
            add { t, at, length, key in cv.tracks[t.rawValue].notes.append(StyleNote(tick: at, length: length, key: key, velocity: 100)) }
            return cv
        }
        func beats(_ play: (StyleTrack, Int, Int, Int) -> Void) {
            for b in 0..<8 { play(.drum, b * beat, beat / 4, b % 2 == 0 ? 36 : 38); play(.drum, b * beat, beat / 4, 42); play(.bass, b * beat, beat * 3 / 4, [36, 40, 43, 48][b % 4]) }
        }
        s.parts[PartID(.intro, 1)] = section(1) { play in for b in 0..<4 { play(.drum, b * beat, beat / 4, 37) } }
        s.parts[PartID(.variation, 1)] = section(2, beats)
        s.parts[PartID(.variation, 2)] = section(2) { play in beats(play); for b in 0..<8 { for k in [60, 64, 67] { play(.acc1, b * beat, beat / 2, k) } } }
        s.parts[PartID(.ending, 1)] = section(1) { play in play(.drum, 0, beat, 49); play(.bass, 0, beat * 4, 36); for k in [60, 64, 67] { play(.acc1, 0, beat * 4, k) } }
        // Tracks without notes must not claim a sound.
        for p in s.parts.keys { for t in StyleTrack.allCases where s.parts[p]!.tracks[t.rawValue].notes.isEmpty { s.parts[p]!.tracks[t.rawValue] = TrackData() } }
        return s
    }
}

/// Help > Try It on Your Keyboard.
struct KeyboardTestKitSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var kit: Result<KeyboardTestKit, Error>?

    var body: some View {
        FitSheet {
            Text("Try It on Your Keyboard").font(.title2.bold())
            Text("No export of this app has been tried on a real keyboard yet. This makes a small folder with sounds\(model.keyboard.isPa ? " and a style" : "") of its own, and a one-page checklist that says what you should see and hear.").fixedSize(horizontal: false, vertical: true)
            Picker("Keyboard", selection: Binding(get: { model.keyboard }, set: { model.choose($0) })) { ForEach(KeyboardModel.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
            Divider()
            NoteLine(.init(.danger, "Back up the keyboard first, and save only to empty locations.", "The checklist says how to make the backup. Its steps only add new things, as long as you save to empty locations."))
        } content: {
            switch kit {
            case .success(let k):
                ForEach(Array(zip(k.items, Self.heard(k.items.map(\.hear))).enumerated()), id: \.offset) { n, i in
                    VStack(alignment: .leading, spacing: 2) { Text("\(n + 1). \(i.0.title)").fontWeight(.semibold); Text(i.1).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
                }
            case .failure(let e): Label(e.localizedDescription, systemImage: "xmark.octagon").foregroundStyle(.red)
            case nil: ProgressView("Preparing…").controlSize(.small)
            }
        } bottom: {
            Button("Cancel") { model.export = nil }.keyboardShortcut(.cancelAction)
            Button("Make the Test Kit…") { go() }.keyboardShortcut(.defaultAction).disabled((try? kit?.get()) == nil)
        }
        .task(id: model.keyboard) {
            kit = nil
            let m = model.keyboard, r = await Task.detached(priority: .userInitiated) { Result { try KeyboardTestKit(for: m) } }.value
            if !Task.isCancelled { kit = r }
        }
    }
    /// What a test repeats from an earlier one is said once.
    static func heard(_ all: [String]) -> [String] {
        all.enumerated().map { n, s in
            guard let same = all[..<n].firstIndex(where: s.hasPrefix) else { return s }
            return "The same as test \(same + 1)." + s.dropFirst(all[same].count)
        }
    }
    private func go() {
        guard let k = try? kit?.get() else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Make Here"; p.message = "Choose a folder, such as a USB stick. The kit goes into a new folder there, and nothing is replaced."
        guard p.runModal() == .OK, let u = p.url else { return }
        model.export = nil
        // The sheet must close before anything else can be shown.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.make(k, in: u) }
    }
}

extension AppModel {
    func make(_ k: KeyboardTestKit, in folder: URL) {
        do {
            let u = try k.write(into: folder)
            announce("Made “\(u.lastPathComponent)”", ["1. Open \(KeyboardTestKit.checklistName) in the folder, and print it or take it along.", "2. Back up the keyboard, as the page says.", "3. Go through the \(k.items.count) tests, and tell us how they went."], reveal: u.appendingPathComponent(KeyboardTestKit.checklistName))
        } catch { fail("The test kit could not be made", error) }
    }
}
