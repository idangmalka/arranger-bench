import SwiftUI

/// One line of an export sheet, with everything it stands for behind a click.
struct SheetNote: Equatable, Identifiable {
    /// A danger deletes something, or is refused or comes out wrong on the keyboard. A loss is left out or changed. A note is only good to know.
    enum Weight: Int { case danger, loss, note }
    var weight: Weight, head: String
    /// The texts in full. Empty where the line says it all.
    var full: [String] = []
    var id: String { "\(weight.rawValue)\(head)\(full.first ?? "")" }

    init(_ weight: Weight, _ head: String, _ full: String...) { self.weight = weight; self.head = head; self.full = full }

    /// Dangers first, and lines that say the same as one. Words that nobody foresaw are shown in full, with the weight in `unknown`.
    static func list(_ texts: [String], unknown: Weight = .danger) -> [SheetNote] {
        var all: [SheetNote] = []
        for n in WarningGroup.together(texts).map({ SheetNote($0, unknown) }) {
            // One line for all that it stands for: two sections that lost a layer are not two lines.
            if let i = all.firstIndex(where: { $0.weight == n.weight && $0.head == n.head && !$0.full.isEmpty }) { all[i].full += n.full } else { all.append(n) }
        }
        return all.enumerated().sorted { ($0.element.weight.rawValue, $0.offset) < ($1.element.weight.rawValue, $1.offset) }.map(\.element)
    }
    private init(_ g: WarningGroup, _ unknown: Weight) {
        let text = g.all[0]
        guard let (rule, found) = Self.rules.lazy.compactMap({ r in r.expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).map { (r, $0) } }).first else {
            weight = unknown; head = g.text; full = g.all.count > 1 ? g.all : []
            return
        }
        weight = rule.weight
        guard let words = rule.head else {
            head = g.all.count > 1 ? g.text : Self.firstSentence(text); full = head == text ? [] : g.all
            return
        }
        // “Kick” is, or “Kick” and 3 more are. Settled before the name goes in, because a name can hold any of these marks.
        let many = g.all.count > 1
        var template = words.replacingOccurrences(of: #"\{([^|}]*)\|([^}]*)\}"#, with: many ? "$2" : "$1", options: .regularExpression)
        if many, rule.isNamed, let i = template.range(of: "$1") { template.insert(contentsOf: " and \(g.all.count - 1) more", at: i.upperBound) }
        head = rule.expression.replacementString(for: found, in: text, offset: 0, template: template)
        full = head == text ? [] : g.all
    }
    static func firstSentence(_ s: String) -> String { s.range(of: #"^.*?[.!?](?= [A-Z“])"#, options: .regularExpression).map { String(s[$0]) } ?? s }

    private struct Rule {
        var expression: NSRegularExpression, weight: Weight, head: String?
        /// Its first part is a “name”, which stands for others too.
        var isNamed: Bool { expression.pattern.contains("(“") }
        init(_ pattern: String, _ weight: Weight, _ head: String? = nil) { expression = try! NSRegularExpression(pattern: pattern); self.weight = weight; self.head = head }
    }
    /// How each known text begins, its weight and its short form. Without one, the first sentence stands for it. `{is|are}` goes by the number of samples.
    private static let rules: [Rule] = [
        // Samples.
        Rule("^(“.*?”) is louder than full scale", .danger, "$1 {is|are} too loud and will distort."),
        Rule("^(“.*?”) needs [0-9]+ oscillators", .danger, "$1 {has|have} too many velocity layers for one Sound."),
        Rule("^This holds [0-9.,]+ samples, more than", .danger, "Too many samples for this keyboard."),
        Rule("^This needs ([0-9.,]+ MB), more than the ([0-9.,]+ MB)", .danger, "Too big: $1, and the keyboard has $2 of sample memory."),
        Rule("^Some files are outside what Korg keyboards load", .danger, "Korg keyboards can't load some of these files."),
        Rule("^In (“.*?”), some samples share keys", .danger, "The keyboard may refuse $1."),
        Rule("^Stereo samples overlap inside a SoundFont", .danger, "The keyboard may refuse stereo samples in a SoundFont."),
        Rule("manual does not list SoundFont import", .danger, "This keyboard may not load SoundFonts."),
        Rule("ha(?:s|ve) more than ([0-9]+) samples, the most velocity layers", .danger, "Some keys have more than the $1 layers the keyboard can hold."),
        Rule("^(“.*?”) plays nothing at velocity", .loss, "$1 {is|are} silent at some velocities."),
        Rule("^(“.*?”) plays more than one velocity layer at once", .loss, "$1 {plays|play} more than one velocity layer at once."),
        Rule("^(“.*?”) overlaps another sample", .loss, "$1 {does|do} not play on some keys."),
        Rule("^(“.*?”) was shortened to .* loop lay beyond", .loss, "$1 {is|are} cut to the longest length Korg allows, and {its loop is|their loops are} removed."),
        Rule("^(“.*?”) was shortened to", .loss, "$1 {is|are} cut to the longest length Korg allows."),
        Rule("^(“.*?”) has letters outside", .loss, "$1 {has|have} letters the keyboard may show differently."),
        Rule("shorter than [0-9]+ samples\\. The keyboard cannot compress", .loss, "Leave Compression off. It fails on very short loops."),
        Rule("^Korg's level offsets", .loss, "The balance between samples may differ."),
        Rule("^The multisample still has no name", .loss, "A multisample has no name yet."),
        Rule("^(“.*?”) was converted from", .note, "$1 {is|are} converted to a sample rate Korg accepts."),
        // Styles as MIDI files.
        Rule("^Longer than the 32 bars allowed", .danger),
        Rule("^(.*) is longer than 32 bars", .danger, "Longer than the 32 bars allowed: $1."),
        Rule("^Sections have different time signatures", .danger, "The keyboard uses one time signature for the whole style."),
        Rule("^Some notes lie below C0", .danger, "Notes below C0 may be read as chord changes."),
        Rule("^(.*): Set the Track Type to Guitar", .danger, "Set the Track Type of $1 to Guitar, or wrong notes play."),
        Rule("uses Yamaha's guitar mode", .danger, "Expect wrong notes from Yamaha guitar tracks."),
        Rule("ignores them in styles: ", .loss, "Some controllers are left out."),
        Rule("^Korg's manual is unclear on whether", .loss, "Some sections may not be imported."),
        Rule("^Notes past the last bar are left out", .loss, "Notes past the last bar are left out."),
        Rule("^No sound is chosen for (.*) in at least one section", .loss, "No sound is chosen for $1."),
        Rule("^Sounds from the original set: ([^.]*)\\.", .loss, "Needs sounds from the original set: $1."),
        Rule("^Tempo changes\\. ", .loss, "Tempo changes are left out."),
        Rule("^Track settings this app can't read", .loss, "Some track settings can't be read. Compare with the original."),
        // What was said when the file was opened.
        Rule("^Left out, because Korg styles have no such section: (.{1,60})\\.$", .loss, "Left out: $1."),
        Rule("^Left out, because Korg styles have no such section", .loss, "Some sections of the file are left out."),
        Rule("before the first section marker (?:was|were) left out", .loss),
        Rule("were left out, because Korg allows", .loss, "Patterns for some chords are left out."),
        Rule("no free track for the extra layer", .loss, "Some layers are left out."),
        Rule("^Only the first tempo", .loss), Rule("^Ignored MIDI channels", .loss), Rule("^Yamaha sounds were replaced", .loss),
        Rule("^Removed Mega Voice", .loss, "Mega Voice string noises are left out."),
        Rule("^The time signature changes inside", .loss, "Time signature changes are left out."),
        Rule("^Opening Pa5X styles is experimental", .loss),
        Rule("^No style markers were found", .loss, "The whole file went into Variation 1."),
        Rule("^In these sections some tracks are shorter", .loss, "Some tracks are shorter than their section."),
        Rule("^In these sections the tracks combine", .loss, "On some chords the keyboard plays another mix."),
        Rule("^Some tracks have no Chord Table", .loss, "Some tracks may play chord variation 1 on every chord."),
        Rule("^On the keyboard these sections follow a chord progression", .loss, "Some sections follow chords of their own on the keyboard."),
        Rule("^Ignored other markers", .note), Rule("^The style has no channel table", .note),
        Rule("^The Chord Table gives some chords to", .note, "Some chords play a chord variation without notes."),
        Rule("^Each track has a Chord Table of its own, and some tracks play one pattern", .note, "Some tracks play one pattern in several chord variations."),
        // Korg's own formats.
        Rule("^The keyboard has to convert|does not load a \\.SET folder directly", .danger, "This keyboard can't load the folder directly. Convert it there first."),
        Rule("this style may not load|from any other model may not load", .danger, "This style may not load on this keyboard."),
        Rule("^These are empty now, and some chords still choose them", .danger, "On some chords the keyboard is silent."),
        Rule("^The style is named (“.*”) in the (?:bank|file)", .loss, "The style is saved under the name $1."),
        Rule("^The new tempo is not saved", .loss, "The new tempo is not saved. Set it on the keyboard."),
        Rule("^Some tracks play sounds that (?:were loaded|a user loaded)", .loss, "Some tracks need user sounds that are not included."),
        Rule("^The (?:bank|file) keeps its own Track Type", .loss, "Set the Track Type of some tracks on the keyboard."),
        Rule("^[0-9]+ (?:note|event)s? past the last bar", .loss), Rule("^Mixer volumes are not saved", .loss, "Mixer volumes are not saved."),
        Rule("^The original key and chord stays", .loss, "The original key and chord stays on some tracks."),
        Rule("^The key and chord chosen here is not saved", .loss, "The key and chord of some tracks is not saved."),
        Rule("^The original sound or expression stays", .loss, "The original sound or expression stays on some tracks."),
        Rule("^Not saved is the sound, volume or expression", .loss, "The sound, volume or expression of some tracks is not saved."),
        Rule("^Guitar Mode tracks keep their original strumming", .loss, "Guitar tracks keep their original strumming."),
        Rule("^The guitar is missing on", .loss, "The guitar is missing in some places."),
        Rule("^Only the ordinary notes are saved on", .loss, "Some strumming is not saved."),
        Rule("^The original part is no longer in the bank on", .loss, "Strumming replaced some original parts."),
        Rule("^Controllers that .* styles do not use were left out", .loss, "Some controllers are left out."),
        Rule("controllers? of the original in patterns without notes", .loss, "Some hidden controllers are replaced."),
        Rule("that this app does not know lay beyond the new end", .loss, "Some unknown events are left out."),
        Rule("^(.*) is new\\. On the keyboard, choose the chords", .loss, "$1 may stay silent until you choose its chords."),
        Rule("^New: .* or they may stay silent", .loss, "New chord variations may stay silent until you choose their chords."),
        Rule("^The bank's Chord Table may never choose", .loss, "Some chord variations may stay silent."),
        Rule("^The bank keeps its own Chord Table", .loss, "The Chord Table differs from what is shown here."),
        Rule("^Tempo changes inside a section are not all saved", .loss, "Some tempo changes are not saved."),
        Rule("^The bank keeps the original tempo changes|^Some patterns of the original hold a tempo of their own", .loss, "Some original tempo changes stay."),
        Rule("^On some chords the original plays another pattern", .loss, "Your edits also change chords that are not shown here."),
        Rule("^In .* the tracks had different Chord Tables", .loss, "Some tracks follow another Chord Table than before."),
        Rule("^The file has no Chord Table this app can read", .loss, "Some edits may not be heard on the keyboard."),
        Rule("^The chord progression of .* is not copied", .loss, "A chord progression is not copied."),
        Rule("^The chord progression in the Chords track", .loss, "The original chord progression stays. Check that it still fits."),
        Rule("^The new .* goes to all chord variations of", .note, "Some changes apply to a whole section."),
        Rule("^The tempo is saved as ([0-9]+) BPM", .note, "The tempo is rounded to $1 BPM."),
        Rule("overlaps? another note of the same key, so", .note, "Some overlapping notes end at other times."),
        Rule("rings? past the last bar and", .note, "Some notes end with the last bar."),
        Rule("is new in .* Its other settings", .note, "A new track takes its settings from another section."),
        Rule("^Effects that the original adds", .note, "The original effects stay, also under new sounds."),
        Rule("^Besides its own, Korg's|manual covers loading its own styles", .note, "Korg's manual says that this keyboard loads such styles."),
    ]
}

/// A danger has a mark and bold words, a loss plain words, a note quiet ones. What it stands for folds open.
struct NoteLine: View {
    let note: SheetNote
    @State private var open = false
    init(_ note: SheetNote) { self.note = note }
    private var isDanger: Bool { note.weight == .danger }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group { if isDanger { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) } else { Text("•").foregroundStyle(Color.quiet) } }
                .frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if note.full.isEmpty { head.textSelection(.enabled).accessibilityElement(children: .ignore).accessibilityLabel(spoken).accessibilityAddTraits(.isStaticText) } else {
                    Button { open.toggle() } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) { head; Image(systemName: open ? "chevron.down" : "chevron.right").imageScale(.small).foregroundStyle(Color.quiet) }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(open ? "Hide the details" : "Show the details").accessibilityLabel(spoken).accessibilityValue(open ? "Details shown" : "Details hidden")
                    if open { SheetLines(note.full).font(.callout).foregroundStyle(Color.quiet) }
                }
            }
        }
    }
    private var spoken: String { (isDanger ? "Warning: " : "") + note.head }
    private var head: some View {
        // Bold is for a short line. Text that nobody foresaw can be long.
        Text(note.head.leftToRight).fontWeight(isDanger && note.head.count < 110 ? .semibold : .regular).foregroundStyle(note.weight == .note ? Color.quiet : .primary)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}
