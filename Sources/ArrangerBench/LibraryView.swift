import BenchCore
import SwiftUI

struct LibraryView: View {
    @Environment(\.isShort) private var isShort
    @ObservedObject var library: LibraryModel
    @AppStorage("librarySidebar") private var sidebar = LibrarySidebar.widths.lowerBound

    var body: some View {
        Group {
            if library.state == .empty {
                ContentUnavailableView {
                    Label("Browse a whole sample library", systemImage: "square.stack.3d.up")
                } description: { Text("Open a .KST or .SET folder, or its PCM folder.\nNothing on the disk is changed.").foregroundStyle(Color.quiet) } actions: { Button("Open Folder…") { library.chooseFolder() } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    LibrarySidebar(side: library.side, library: library).frame(width: LibrarySidebar.width(sidebar))
                    SidebarEdge(width: $sidebar)
                    VStack(spacing: 0) {
                        LibraryBars(library: library, side: library.side)
                        filters
                        Divider()
                        // Message details and the explanation of the list to check can both be open.
                        LibraryListHost(list: library.list).overlay { if library.shownCount == 0 { nothing } }.frame(minHeight: isShort ? 110 : 200)
                        Divider()
                        LibraryPreview(library: library, auditioner: library.auditioner).frame(height: 128)
                        Divider()
                        actions
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: $library.proposal) { LibraryProposalSheet(library: library, proposal: $0) }
        .sheet(item: $library.export) { LibraryExportSheet(library: library, request: $0) }
        .onDisappear { library.auditioner.stop() }
    }

    private var filters: some View {
        let f = library.filter
        return HStack(spacing: 8) {
            LibrarySearchField(library: library, text: library.search).frame(minWidth: 130, maxWidth: 280)
            pill(f.lengths.isEmpty ? "Any Length" : LibraryFilter.Length.allCases.filter(f.lengths.contains).map(\.title).joined(separator: ", "), on: !f.lengths.isEmpty) {
                Button("Any Length") { library.filter.lengths = [] }
                Divider()
                ForEach(LibraryFilter.Length.allCases, id: \.self) { x in
                    Toggle(x.title, isOn: Binding(get: { f.lengths.contains(x) }, set: { on in if on { library.filter.lengths.insert(x) } else { library.filter.lengths.remove(x) } }))
                }
            }.accessibilityLabel("Length")
            pill(f.loop.rawValue, on: f.loop != .any) {
                Picker("Loop", selection: $library.filter.loop) { ForEach(LibraryFilter.Loop.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.inline).labelsHidden()
            }.accessibilityLabel("Loop")
            pill(f.channels.rawValue, on: f.channels != .any) {
                Picker("Channels", selection: $library.filter.channels) { ForEach(LibraryFilter.Channels.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.inline).labelsHidden()
                Divider()
                Toggle("Hide Doubtful Sound", isOn: $library.filter.soundOnly)
            }.accessibilityLabel("Channels and sound")
            if f.isOn { Button("Clear") { library.filter = LibraryFilter() }.buttonStyle(.link).fixedSize() }
            Spacer(minLength: 4)
            Text(library.countText).font(.callout).foregroundStyle(Color.quiet).monospacedDigit().lineLimit(1).fixedSize()
        }.padding(.horizontal, 12).frame(height: 40)
            .background { Button("Find") { library.list.focusSearch(nil) }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
    }
    private func pill(_ text: String, on: Bool, @ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { Text(text).foregroundStyle(on ? Color.accentColor : .primary).fontWeight(on ? .semibold : .regular).lineLimit(1) }.controlSize(.small).frame(maxWidth: 140).fixedSize()
    }

    @ViewBuilder private var nothing: some View {
        let reading = { if case .reading = library.state { return library.rows.count == 0 }; return false }()
        ZStack {
            Color(nsColor: .textBackgroundColor)
            if reading {
                VStack(spacing: 10) { ProgressView(); Text("Reading “\(library.title)”…").foregroundStyle(Color.quiet) }
            } else {
                ContentUnavailableView {
                    Label(library.search.isEmpty ? "No recordings here" : "No recordings match “\(library.search)”", systemImage: "magnifyingglass")
                } description: { Text(library.search.isEmpty && !library.filter.isOn ? "Choose another place in the sidebar." : "Check the spelling, or clear the search and filters.").foregroundStyle(Color.quiet) } actions: { Button("Clear Search and Filters") { library.clearFilters() } }
            }
        }
    }

    private var actions: some View {
        let group = library.shownGroup, ready = library.isConnected && library.work == nil, none = library.chosenCount == 0
        return HStack(spacing: 8) {
            if let w = library.work {
                ProgressView(value: Double(min(w.done, w.total)), total: Double(max(w.total, 1))).frame(width: 120).accessibilityHidden(true)
                Text("\(w.text) \(w.done.formatted()) of \(w.total.formatted())").monospacedDigit().foregroundStyle(Color.quiet).lineLimit(1)
                Button("Stop") { library.stopWork() }.controlSize(.small).disabled(w.isStopping)
            } else {
                Text(none ? group.map { "“\($0.name)”: \($0.kind == .keyMap ? "from the key map" : "a suggestion")" } ?? "Nothing selected" : "\(library.chosenCount.formatted()) selected, \(seconds(library.chosenSeconds))")
                    .monospacedDigit().foregroundStyle(Color.quiet).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let group, library.rows.catalog.canRebuild(group) { Button("Rebuild Loop") { library.rebuildLoop() }.disabled(!ready).help("Join the slices into one recording").fixedSize() }
            Button(none ? "Export All as WAV…" : "Export WAV…") { library.askExport() }.keyboardShortcut("e").disabled(!ready || library.shownCount == 0).fixedSize()
                .help(none ? "Export every recording in the list" : "Export the selected recordings")
            Button("Add to Current") { library.make(.currentMultisample) }.keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(!ready || none && group == nil).fixedSize()
                .help("Add to the multisample that is open in Samples")
            Button("New Drum Kit") { library.make(.newDrumKit) }.disabled(!ready || none && group == nil).fixedSize().help("One recording per key")
            Button("New Multisample") { library.make(.newMultisample) }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command).disabled(!ready || none && group == nil).fixedSize()
        }.padding(.horizontal, 12).frame(height: 44)
    }
}

/// One line above the list at most: what is wrong, what the list is, or what is missing. Both objects decide which.
private struct LibraryBars: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var side: LibrarySide
    @ViewBuilder var body: some View {
        if case .unavailable(let name) = library.state {
            bar("exclamationmark.triangle.fill", "“\(name)” is not connected. Reconnect it to listen or export.") {
                Button("Try Again") { library.reconnect() }
                Button("Locate…") { library.chooseFolder() }
            }
        } else if library.isChecking, side.checks > 0 {
            LibraryCheckIntro(library: library, side: side)
        } else if library.asksForSet {
            bar("info.circle", "Open the whole .KST or .SET folder, not only its samples: it also holds the exact sound of compressed recordings and the real key maps.") {
                Button("Open Folder…") { library.chooseFolder() }
                Button { library.stopAsking() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Dismiss").accessibilityLabel("Dismiss")
            }
        }
    }
    private func bar(_ symbol: String, _ text: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).accessibilityHidden(true)
                // Not a free height: asked for its narrowest shape the text would be a thousand points high, and the window would grow to that.
                Text(text).lineLimit(2).frame(minWidth: 400, maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                HStack(spacing: 8) { buttons() }.fixedSize().layoutPriority(2)
            }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 7).background(Color.secondary.opacity(0.1))
            Divider()
        }
    }
}

private extension Text { func room() -> some View { lineLimit(3).frame(minWidth: 400, maxWidth: .infinity, alignment: .leading) } }
/// What the list to check is, before anyone starts on thousands of recordings.
struct LibraryCheckIntro: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var side: LibrarySide
    /// The numbers are from made-up sounds, see `testWhatABestGuessIsWorth`.
    static func worth(byDoubt: Bool) -> String { "Sound 1 is the best guess.\(byDoubt ? " The most doubtful come first." : "") With made-up sounds it was right about 2 times in 3: 4 in 10 of the most doubtful fifth, 9 in 10 of the least doubtful two fifths." }
    static func lead(_ n: Int, more: Bool) -> String { "\(many(n, "recording"))\(more ? " so far" : "") \(n == 1 ? "plays" : "play") with a best guess, \(n == 1 ? "which can be wrong" : n < 10 ? "and any of them can be wrong" : "and some will be wrong")." }
    static func settling(_ s: LibraryModel.KeyMapState) -> String {
        switch s {
        case .missing: "To settle them without listening, open the whole set with its RAM.KMP, which holds the exact numbers. Not yet tried with one from a real keyboard."
        case .waiting: "The key map of this set is still being read."
        case .read: "The key map of this set does not settle these."
        case .broken: "This set's RAM.KMP, which holds the exact numbers, could not be read. These sounds are worked out from the audio alone."
        }
    }
    var body: some View {
        let map = library.keyMapState, goesOn = side.work != nil || side.paused
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle").accessibilityHidden(true)
                    Text(Self.lead(side.checks, more: goesOn)).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 8)
                    Button { library.explainsChecks.toggle() } label: {
                        HStack(spacing: 4) { Text("How sure is this?"); Image(systemName: library.explainsChecks ? "chevron.down" : "chevron.right").imageScale(.small) }
                    }.buttonStyle(.link).fixedSize().accessibilityLabel("How sure is this?").accessibilityValue(library.explainsChecks ? "Open" : "Closed")
                }
                if library.explainsChecks {
                    // No free height here either, see `bar`.
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.worth(byDoubt: library.isByDoubt)).room()
                        Text("You can use them all without checking. The list beside an export marks them. An answer settles that recording and its exact copies, no others.").room()
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(Self.settling(map)).room()
                            if map == .missing { Button("Open Whole Set…") { library.chooseFolder() }.fixedSize() }
                        }
                    }.padding(.leading, 21)
                }
            }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(Color.secondary.opacity(0.1))
            Divider()
        }
    }
}

// MARK: - Sidebar

/// A split view gives the sidebar all it can take, which leaves too little for the columns of the list.
private struct SidebarEdge: View {
    @Binding var width: Double
    @State private var origin: Double?
    var body: some View {
        Divider().overlay {
            Color.clear.frame(width: 9).contentShape(Rectangle())
                .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
                    if origin == nil { origin = LibrarySidebar.width(width) }
                    width = LibrarySidebar.width(origin! + v.translation.width)
                }.onEnded { _ in origin = nil })
        }.accessibilityHidden(true)
    }
}

/// What goes on in the background, under the sidebar.
struct LibraryProgress: View {
    @ObservedObject var side: LibrarySide
    @ObservedObject var library: LibraryModel
    private func bar(_ text: String, _ done: Int, _ total: Int, left: Double? = nil, pause: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    ProgressView(value: Double(min(done, total)), total: Double(max(total, 1))).controlSize(.small).accessibilityHidden(true)
                    if let pause { Button(action: pause) { Image(systemName: "pause.circle.fill") }.buttonStyle(.borderless).help("Pause").accessibilityLabel("Pause") }
                }
                Text(text).font(.caption).foregroundStyle(Color.quiet).lineLimit(2)
                Text("\(done.formatted()) of \(total.formatted())").font(.caption).foregroundStyle(Color.quiet).monospacedDigit()
                if let left { Text(TimeLeft.text(left)).font(.caption).foregroundStyle(Color.quiet).monospacedDigit() }
            }.padding(.horizontal, 12).padding(.bottom, 8)
        }.accessibilityElement(children: .combine)
    }
    var body: some View {
        if case .reading(let done, let total) = library.state {
            bar("Reading banks", done, total, pause: nil)
        } else if let w = side.work {
            bar(w.text, w.done, w.total, left: w.left) { library.pauseSecondPass() }
        } else if side.paused, library.isConnected {
            VStack(spacing: 6) { Divider(); Button("Continue Checking") { library.resumeSecondPass() }.controlSize(.small).help("Goes on with the recordings that were not looked at yet.").padding(.bottom, 8) }
        }
    }
}
func many(_ n: Int, _ one: String, _ more: String) -> String { "\(n.formatted()) \(n == 1 ? one : more)" }

// MARK: - Preview

struct LibraryPreview: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var auditioner: Auditioner

    var body: some View {
        if let f = library.focus {
            HStack(alignment: .top, spacing: 14) {
                facts(f).frame(width: 190, alignment: .topLeading)
                VStack(spacing: 6) {
                    LibraryWave(library: library, auditioner: auditioner, focus: f)
                    choices(f)
                }
            }.padding(12)
        } else {
            VStack(spacing: 10) {
                Text(library.chosenCount > 1 ? "\(library.chosenCount.formatted()) recordings selected." : library.isChecking && library.shownCount == 0 ? "Nothing is left to check." : "Select a recording to see and hear it.").foregroundStyle(Color.quiet)
                HStack(spacing: 8) { if library.chosenDoubts > 0 { keepAll }; undo }.controlSize(.small)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func facts(_ f: LibraryModel.Focus) -> some View {
        let r = f.recording, banks = library.rows.bankNames, bank = banks.indices.contains(r.left.bank) ? banks[r.left.bank] : "", copies = r.copies.filter { $0 != r.left && $0 != r.right }
        return VStack(alignment: .leading, spacing: 6) {
            Text(r.name).font(.headline).lineLimit(1).help(r.name)
            VStack(alignment: .leading, spacing: 1) {
                Text(([bank, seconds(r.duration), r.isStereo ? r.pairing == .probablePair ? "Probably stereo" : "Stereo" : "Mono", r.note.map { "named \(noteName($0))" }] as [String?]).compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                if let (text, help) = Self.sound(f.standing, copies: copies.map { banks.indices.contains($0.bank) ? banks[$0.bank] : "" }) { Text(text).lineLimit(1).help(help) }
            }.font(.callout).foregroundStyle(Color.quiet)
            HStack(spacing: 6) {
                Button { library.togglePlay() } label: { Image(systemName: library.isPlaying ? "stop.fill" : "play.fill").frame(width: 16) }
                    .help("Play or stop (Space)").accessibilityLabel(library.isPlaying ? "Stop" : "Play").disabled(!library.isConnected || f.problem != nil && f.zone == nil)
                if f.recording.hasLoop { Toggle("Loop", isOn: $library.loopOn).toggleStyle(.button).keyboardShortcut("l").help("Repeat the loop while playing") } else { Text("No loop stored").font(.callout).foregroundStyle(Color.quiet) }
            }
            Toggle("Play on select", isOn: Binding(get: { library.playOnSelect }, set: { library.playOnSelect = $0 })).controlSize(.small)
        }
    }
    /// How sure the sound is comes first, so that a long list of copies never pushes it out.
    static func sound(_ s: LibraryAudio.Standing?, copies: [String]) -> (text: String, help: String)? {
        var text: [String] = [], help: [String] = []
        if let s { let (t, h) = words(s); text.append(t); help.append(h) }
        if !copies.isEmpty { text.append("Also in \(copies.prefix(2).joined(separator: ", "))\(copies.count > 2 ? " and \(copies.count - 2) more" : "")"); help.append("The same audio is in \(copies.joined(separator: ", ")).") }
        return text.isEmpty ? nil : (text.joined(separator: " · "), help.joined(separator: "\n"))
    }
    static func words(_ s: LibraryAudio.Standing) -> (String, String) {
        switch s.certainty {
        case .exact: ("Exact sound", "Decoded with the numbers from the set's own key map.")
        case .proved: ("Sound confirmed", "Decoded from the audio alone. Silence in the recording, or an uncompressed copy of it, confirms the result.")
        case .recovered where s.pick == .byEar: ("Chosen by ear", "You chose this sound.")
        case .recovered where s.pick == .unheard: ("Best guess kept", "You kept the best guess without listening. It can be wrong.")
        case .recovered: ("Recovered sound", "Decoded from the audio alone. One answer fits. It is seldom wrong, but nothing proves it. Listen before you rely on it.")
        case .check: ("Check by ear", "Decoded from the audio alone, and not certain. It is right more often than not. You can use it as it is, but it can be wrong. Listen first where it matters.")
        }
    }
    private var keepAll: some View {
        Button("Keep Best Guess for \(library.chosenDoubts.formatted())") { library.keepBestGuesses() }.fixedSize().help("Keeps the likeliest sound of each selected recording that is not certain, left and right. Undo brings them back.")
    }
    private var keep: some View {
        Button(library.isChecking ? "Keep and Next" : library.focus?.answers.count ?? 0 > 1 ? "Keep This One" : "Keep It") { library.keepAnswer() }.fixedSize()
            .help(library.isChecking ? "Keeps this sound and goes on to the next (Return)" : "Takes it off the list to check")
    }
    @ViewBuilder private var undo: some View {
        if let t = library.undoTitle { Button("Undo") { library.undoDecision() }.fixedSize().help(t) }
    }
    @ViewBuilder private func choices(_ f: LibraryModel.Focus) -> some View {
        if library.chosenCount > 1, library.chosenDoubts > 0 {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle").accessibilityHidden(true)
                Text("\(library.chosenDoubts.formatted()) of \(library.chosenCount.formatted()) selected are not certain.").lineLimit(1).fixedSize()
                keepAll
                Spacer(minLength: 0)
                undo
            }.controlSize(.small)
        } else if f.problem == nil, library.needsCheck(f.recording) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle").accessibilityHidden(true)
                Text(f.answers.count > 1 ? "Which one sounds right?" : "Not certain. Does it sound right?").lineLimit(1).fixedSize()
                if f.answers.count > 1 {
                    Picker("Sound", selection: Binding(get: { f.answer }, set: { library.hear(answer: $0) })) { ForEach(f.answers.indices, id: \.self) { Text("Sound \($0 + 1)").tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        .help(library.isChecking ? "Sound 1 fits best. The keys 1 to \(f.answers.count) play them." : "Sound 1 fits best.")
                }
                keep
                Spacer(minLength: 0)
                undo
            }.controlSize(.small)
        } else if f.recording.pairing == .probablePair {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle").accessibilityHidden(true)
                Text("Left and right are a guess.").lineLimit(1).fixedSize().help("Two recordings of the same length that look like left and right. Their names do not prove it.")
                Button("Swap Sides") { library.swapSides() }.help("Left becomes right")
                Button("Separate") { library.separateSides() }.help("Show them as two mono recordings")
                Spacer(minLength: 0)
            }.controlSize(.small)
        } else if f.recording.pairing == .otherSideMissing {
            HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true); Text("Other side missing. The name says left or right, but no matching recording is in this folder.").lineLimit(1); Spacer(minLength: 0) }.font(.callout)
        } else if f.mayBeDamaged {
            HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true); Text("May be damaged. Listen for crackle.").lineLimit(1).help("Some frames look as if a single bit had been flipped. Short clicks can look the same."); Spacer(minLength: 0) }.font(.callout)
        } else if f.isRateMended {
            HStack(spacing: 6) { Image(systemName: "info.circle").accessibilityHidden(true); Text("The bank held a damaged sample rate. \(f.recording.rate.formatted()) Hz is used instead.").lineLimit(1); Spacer(minLength: 0) }.font(.callout)
        }
    }
}

/// The waveform of the recording in the preview. A click plays from there.
private struct LibraryWave: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var auditioner: Auditioner
    let focus: LibraryModel.Focus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Color(nsColor: .textBackgroundColor)
                if let p = focus.problem {
                    Label(p, systemImage: "speaker.slash").multilineTextAlignment(.leading).padding(12).frame(maxWidth: .infinity)
                } else if let z = focus.zone, !focus.peaks.isEmpty {
                    LibraryWaveShape(zone: z, peaks: focus.peaks, version: focus.version).equatable()
                    if library.isPlaying {
                        TimelineView(.periodic(from: .now, by: reduceMotion ? 0.1 : 1.0 / 30)) { _ in
                            Rectangle().fill(Color.primary).frame(width: 1).offset(x: g.size.width * min(1, (auditioner.position ?? 0) / max(z.duration, 0.001)))
                        }
                    }
                } else { WaitingWave() }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in if let z = focus.zone { library.play(from: z.duration * p.x / max(g.size.width, 1)) } }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)) }
        .help(focus.problem == nil ? "Click to play from there" : "")
        .accessibilityElement(children: .ignore).accessibilityLabel(focus.problem ?? (focus.peaks.isEmpty ? "Waveform, still being read" : nil) ?? "Waveform\(focus.zone?.validLoop == nil ? "" : ", with a loop")")
    }
}
/// Not a line, which would look like silence.
private struct WaitingWave: View {
    var body: some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the sound…").foregroundStyle(Color.quiet) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
}
/// AppKit, because a SwiftUI canvas keeps some 200 MB of graphics memory while recordings change quickly.
private struct LibraryWaveShape: NSViewRepresentable, Equatable {
    let zone: Zone, peaks: [WaveformPeaks], version: Int
    nonisolated static func == (a: Self, b: Self) -> Bool { a.version == b.version && a.zone.id == b.zone.id }
    func makeNSView(context: Context) -> Shape { Shape() }
    func updateNSView(_ v: Shape, context: Context) { v.wave = self; v.needsDisplay = true }

    final class Shape: NSView {
        var wave: LibraryWaveShape?
        override var isFlipped: Bool { true }
        /// Clicks go to the view around it.
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) {
            guard let zone = wave?.zone, let peaks = wave?.peaks, zone.frames > 0 else { return }
            let size = bounds.size, n = max(1, Int(size.width / 3)), lane = size.height / CGFloat(max(1, peaks.count)), total = zone.frames
            if let l = zone.validLoop {
                let a = size.width * CGFloat(l.start) / CGFloat(total), b = size.width * CGFloat(l.end) / CGFloat(total)
                NSColor.systemOrange.withAlphaComponent(0.14).setFill(); NSRect(x: a, y: 0, width: b - a, height: size.height).fill(using: .sourceOver)
                NSColor.systemOrange.setFill()
                for x in [a, b] { NSRect(x: min(max(0, x - 1), size.width - 2), y: 0, width: 2, height: size.height).fill() }
            }
            NSColor.controlAccentColor.setFill()
            for (c, p) in peaks.enumerated() where c < zone.channels.count {
                let mid = lane * (CGFloat(c) + 0.5)
                (0..<n).map { i in
                    let a = total * i / n, r = p.range(a..<max(a + 1, total * (i + 1) / n), of: zone.channels[c]), hi = CGFloat(min(1, max(0, r.high))) * lane * 0.47, lo = CGFloat(max(-1, min(0, r.low))) * lane * 0.47
                    return NSRect(x: CGFloat(i) * 3, y: mid - hi, width: 2, height: max(1, hi - lo))
                }.fill()
            }
        }
    }
}
